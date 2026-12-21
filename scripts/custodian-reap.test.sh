#!/usr/bin/env bash
# both-directions test; background: docs/test-suites.md#custodian-reap
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
runner="$here/custodian-reap.sh"

die_temp() { echo "FATAL: $1; refusing to run" >&2; exit 2; }
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/looper-suite.XXXXXX") \
  || die_temp "mktemp -d exited nonzero (TMPDIR=${TMPDIR:-unset})"
[ -n "$temp_dir" ] \
  || die_temp "mktemp -d exited 0 with no path (TMPDIR=${TMPDIR:-unset})"
[ -d "$temp_dir" ] || die_temp "mktemp -d gave a non-directory: $temp_dir"
trap 'chmod -R u+w "$temp_dir" 2>/dev/null; rm -rf "$temp_dir"' EXIT
# macOS TMPDIR ends in /, which doubles the slash in every fixture path
temp_dir=$(cd "$temp_dir" && pwd -P) || die_temp "cannot resolve $temp_dir"

fails=0
checks=0
check() { # desc, condition-already-evaluated ($?)
  checks=$((checks + 1))
  if [ "$2" -eq 0 ]; then printf 'ok    %s\n' "$1"
  else printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); fi
}
has() { printf '%s\n' "$out" | grep -qxF -- "$1"; }

stub_bin="$temp_dir/bin"
mkdir -p "$stub_bin" || die_temp "cannot create $stub_bin"
cat > "$stub_bin/gh" <<'STUB'
#!/usr/bin/env bash
[ -z "${GH_STUB_FAIL:-}" ] || { echo "gh: network down" >&2; exit 1; }
if [ "$1" = api ]; then
  basehead=${2##*/compare/}
  status=$(awk -F'\t' -v b="${basehead%%...*}" -v h="${basehead#*...}" '$1 == b && $2 == h { print $3; exit }' \
    "${GH_STUB_COMPARE:-/dev/null}")
  [ -n "$status" ] || { echo '{"message":"Not Found","status":"404"}'; echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
  echo "$status"; exit 0
fi
state=""; head=""
while [ $# -gt 0 ]; do
  case "$1" in
    --state) state=$2; shift 2;;
    --head)  head=$2;  shift 2;;
    *) shift;;
  esac
done
row=$(awk -F'\t' -v s="$state" -v h="$head" '$1 == s && $2 == h { print $3 "\t" $4 "\t" ($5 == "" ? "main" : $5); exit }' "$GH_STUB_DB")
n=${row%%$'\t'*}; rest=${row#*$'\t'}; oid=${rest%%$'\t'*}; base=${rest#*$'\t'}
if [ -n "$n" ]; then printf '[{"number":%s,"headRefOid":"%s","baseRefName":"%s"}]\n' "$n" "$oid" "$base"; else echo '[]'; fi
STUB
chmod +x "$stub_bin/gh"

gitq() { git -C "$repo" -c user.email=fixture@test -c user.name=fixture "$@"; }
branch_commit() { # name — a branch off main carrying one commit
  gitq checkout -q -b "$1" main && echo "$1" > "$repo/$(echo "$1" | tr / -).txt" \
    && gitq add -A && gitq commit -q -m "$1" && gitq checkout -q main
}
gates() { # branch, line count — a gates.jsonl with n lines
  local i
  mkdir -p "$loops/$1"
  for i in $(seq 1 "$2"); do
    printf '{"wave":%d,"kind":"crew","agent":"the-stickler","ran":true,"blockers":0}\n' "$i"
  done > "$loops/$1/gates.jsonl"
}
index_upto() { # branch, n — index lines 1..n as ingest would: fields plus cite
  local i
  for i in $(seq 1 "$2"); do
    sed -n "${i}p" "$loops/$1/gates.jsonl" | jq -c --arg c "repo/local/loops/$1/gates.jsonl:$i" \
      '{wave, kind, agent, verdict, blockers: (.blockers // 0), ran: .ran,
        task_tool_available: .task_tool_available, summary: (.summary // ""), cite: $c}
        + (if has("verified_by") then {verified_by} else {} end)
        + (if has("outcome") then {outcome} else {} end)'
  done >> "$home/history-index.jsonl"
}
index_all() { index_upto "$1" "$(grep -c . "$loops/$1/gates.jsonl")"; }
record() { # dir, commit — a run-state.json naming one shipped commit
  mkdir -p "$loops/$1"
  jq -n --arg c "$2" '{queue: [{wave: 1, status: "shipped", commit: $c}]}' > "$loops/$1/run-state.json"
}
sha() { gitq rev-parse "$1"; }

build() { # builds $repo with the full branch roster
  repo="$temp_dir/$1/repo"; home="$temp_dir/$1/custodian"; loops="$repo/local/loops"
  mkdir -p "$repo" "$home"
  git init -q -b main "$repo" || die_temp "git init failed in $repo"
  echo seed > "$repo/seed.txt"
  gitq add -A && gitq commit -q -m seed || die_temp "seed commit failed"
  gitq remote add origin "$temp_dir/no-such-origin.git" && gitq update-ref refs/remotes/origin/main main \
    && gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || die_temp "origin/HEAD failed"
  for b in anc anc-open sq wip gone gonepr fix/slash ungated broken nest stray garbled tail reused; do
    branch_commit "$b" || die_temp "branch $b failed"
  done
  for b in anc anc-open fix/slash ungated broken nest stray garbled tail; do
    gitq merge -q --ff-only "$b" 2>/dev/null \
    || gitq merge -q --no-edit "$b" || die_temp "merge $b failed"; done
  gitq update-ref refs/remotes/origin/main main || die_temp "push origin/main failed"
  gitq branch -q fresh main || die_temp "branch fresh failed"
  for b in anc anc-open sq wip gone gonepr fix/slash ungated broken nest tail reused; do
    record "$b" "$(sha "$b")"
  done
  record stray "$(sha wip)"
  mkdir -p "$loops/fresh" "$loops/garbled"
  echo '{"queue":[{"wave":1,"status":"shipped-no-commit","commit":null}]}' > "$loops/fresh/run-state.json"
  echo '{not json' > "$loops/garbled/run-state.json"
  printf 'merged\tsq\t12\t%s\nmerged\treused\t30\t%s\nmerged\tgonepr\t31\t%s\n' \
    "$(sha sq)" "$(sha anc)" "$(sha gonepr)" > "$temp_dir/$1/gh.tsv"
  printf 'open\tanc-open\t7\t\nopen\twip\t\t\n' >> "$temp_dir/$1/gh.tsv"
  gitq branch -q -D gone gonepr || die_temp "delete gone failed"
  for b in anc anc-open sq fix/slash; do gates "$b" 2; index_all "$b"; done
  gates ungated 2; index_upto ungated 1
  # lines 2 and 3 identical, so only the line number tells them apart
  mkdir -p "$loops/tail"
  printf '{"wave":1,"kind":"crew","agent":"the-stickler","ran":true,"blockers":0}\n{"wave":2,"kind":"crew","agent":"the-stickler","ran":true,"blockers":0}\n{"wave":2,"kind":"crew","agent":"the-stickler","ran":true,"blockers":0}' \
    > "$loops/tail/gates.jsonl"
  index_upto tail 2
  printf '{"wave":1}\nnot json\n' > "$loops/broken/gates.jsonl"
  for b in main nest/inner; do mkdir -p "$loops/$b"; echo '{}' > "$loops/$b/run-state.json"; done
  mkdir -p "$loops/.claude/.cc-writes"; echo x > "$loops/.claude/.cc-writes/w"
  echo '{}' > "$loops/wip/run-state.json.tmp"
  echo '{}' > "$loops/anc/run-state.json.tmp"
}
run() { # command and args, run with the fixture env
  out=$(env REPO_ROOT="$repo" CUSTODIAN_HOME="$home" GH_STUB_DB="$temp_dir/$case/gh.tsv" \
    GH_STUB_COMPARE="$temp_dir/$case/compare.tsv" PATH="$stub_bin:$PATH" "$@" 2>&1); rc=$?
}
tree() { (cd "$loops" && find . | sort); }

# --- plan mode: every verdict, nothing deleted ---
case=plan; build "$case"
before=$(tree)
run "$runner"
[ "$rc" -eq 0 ]; check "PLAN: exits 0 (got $rc)" $?
has $'reap\tanc\tmerged (ancestry)'; check "PLAN: ancestry-merged branch reaps" $?
has $'reap\tsq\tmerged (PR #12)'; check "PLAN: squash-merged PR reaps without ancestry" $?
has $'keep\tanc-open\tkept (open PR #7)'; check "PLAN: an open PR keeps even a merged tip" $?
has $'keep\twip\tkept (unmerged)'; check "PLAN: unmerged branch is kept" $?
has $'keep\tgone\tkept (unmerged)'; check "PLAN: deleted unmerged branch is kept" $?
has $'reap\tfix/slash\tmerged (ancestry)'; check "PLAN: slash branch is one dir, reaped" $?
has $'keep\tungated\tkept (unindexed — ingest gap)'; check "PLAN: one unindexed gates line blocks the reap" $?
has $'keep\tbroken\tkept (unindexed — ingest gap)'; check "PLAN: unreadable gates.jsonl blocks the reap" $?
has $'keep\tmain\tkept (default branch)'; check "PLAN: the default branch's dir is kept" $?
has $'keep\tnest\tkept (nests dir nest/inner)'; check "PLAN: a dir nesting another branch dir is kept" $?
mkdir -p "$loops/anc/.cache" && echo x > "$loops/anc/.cache/x"
run "$runner"
has $'keep\tanc\tkept (nests dir anc/.cache)'; check "PLAN: a dir holding a skipped non-branch dir is kept" $?
rm -f "$loops/anc/.cache/x" && rmdir "$loops/anc/.cache"
run "$runner"
has $'clear\twip\trun-state.json.tmp'; check "PLAN: orphaned tmp on a kept dir is cleared" $?
has $'clear\tanc\trun-state.json.tmp'; check "PLAN: orphaned tmp on a reaped dir is cleared" $?
has $'keep\tfresh\tkept (merged tip, no recorded commit)'
check "PLAN: a branch with no commit of its own is not merged by ancestry" $?
has $'keep\tstray\tkept (recorded commit off origin/main)'; check "PLAN: a recorded commit off main blocks ancestry" $?
has $'keep\tgarbled\tkept (run-state.json unreadable)'; check "PLAN: an unreadable run-state blocks ancestry" $?
has $'keep\ttail\tkept (unindexed — ingest gap)'; check "PLAN: an unterminated last gates line is its own cite" $?
has $'keep\treused\tkept (unmerged)'; check "PLAN: a merged PR for another tip of the name does not count" $?
has $'reap\tgonepr\tmerged (PR #31)'; check "PLAN: a deleted branch's merged PR counts" $?
has $'skip\t.claude/.cc-writes\tnot a branch name'; check "PLAN: a dot-dir is skipped, not a branch dir" $?
! printf '%s\n' "$out" | grep -qE $'^(keep|reap)\t\\.claude'; check "PLAN: a dot-dir gets no verdict" $?
has $'summary\trepo\treap=4 keep=13 clear=2 failed=0 mode=plan'; check "PLAN: summary counts every dir" $?
[ "$(tree)" = "$before" ]; check "PLAN: deletes nothing without --apply" $?

run "$runner"; abs_out=$out
run sh -c 'cd "$1" && shift && exec "$@"' _ "$repo" "$runner" --repo .
[ "$out" = "$abs_out" ]; check "RELATIVE: --repo . gives the same plan as the absolute root" $?
has $'summary\trepo\treap=4 keep=13 clear=2 failed=0 mode=plan'
check "RELATIVE: --repo . names the repo, not ." $?

# --- --default spelled as a ref still guards the default branch's dir ---
gitq update-ref refs/remotes/origin/main main
for spelling in origin/main refs/heads/main refs/remotes/origin/main; do
  run "$runner" --default "$spelling"
  has $'keep\tmain\tkept (default branch)'; check "DEFAULT: --default $spelling keeps the main dir" $?
done

# --- a symbolic --default resolves to the branch it names, or refuses ---
gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
for spelling in origin/HEAD refs/remotes/origin/HEAD; do
  run "$runner" --default "$spelling"
  [ "$rc" -eq 0 ] && has $'keep\tmain\tkept (default branch)' \
    && has $'reap\tanc\tmerged (ancestry)'
  check "DEFAULT: --default $spelling resolves to main (got $rc)" $?
done
run "$runner"
has $'keep\tmain\tkept (default branch)'; check "DEFAULT: origin/HEAD, auto-detected, resolves to main" $?
gitq checkout -q wip
for spelling in HEAD head Head @ "$(sha main)" main~0 Main MAIN origin/head Origin/HEAD; do
  run "$runner" --default "$spelling"
  [ "$rc" -eq 2 ] && ! printf '%s\n' "$out" | grep -qE $'^(keep|reap)\t'
  check "DEFAULT: --default $spelling names no default branch, refused (got $rc)" $?
done
gitq checkout -q main

# --- a remote with a slash in its name strips to the branch it names ---
gitq remote add up/stream "$temp_dir/no-such-upstream.git"
gitq update-ref refs/remotes/up/stream/main main
for spelling in up/stream/main refs/remotes/up/stream/main; do
  run "$runner" --default "$spelling"
  [ "$rc" -eq 0 ] && has $'keep\tmain\tkept (default branch)'
  check "DEFAULT: --default $spelling, a slashed remote, keeps the main dir (got $rc)" $?
done
gitq update-ref refs/remotes/nowhere/main main
run "$runner" --default nowhere/main
[ "$rc" -eq 2 ]; check "DEFAULT: a remote ref under no configured remote is refused (got $rc)" $?
gitq update-ref -d refs/remotes/nowhere/main

# --- auto-detect measures merges against origin's ref, not local main ---
gitq branch -q unpushed main && gitq checkout -q unpushed && echo unpushed > "$repo/unpushed.txt" \
  && gitq add unpushed.txt && gitq commit -q -m unpushed && gitq checkout -q main \
  || die_temp "branch unpushed failed"
record unpushed "$(sha unpushed)"
pre_main=$(sha main)
gitq checkout -q wip && gitq update-ref refs/heads/main "$(sha unpushed)"
run "$runner"
[ "$rc" -eq 0 ] && has $'keep\tmain\tkept (default branch)' && ! has $'reap\tunpushed\tmerged (ancestry)'
check "DEFAULT: an unpushed merge into local main does not reap (got $rc)" $?
gitq update-ref refs/heads/main "$pre_main" && gitq checkout -q main

# --- a remote nested in origin's name never re-splits origin's ref ---
gitq config remote.origin/release.url "$temp_dir/no-such-release.git"
gitq update-ref refs/remotes/origin/release/main main
run "$runner"
[ "$rc" -eq 0 ] && has $'keep\tmain\tkept (default branch)'
check "DEFAULT: a nested remote leaves origin/HEAD on origin/main alone (got $rc)" $?
gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/release/main
run "$runner"
[ "$rc" -eq 0 ] && ! has $'keep\tmain\tkept (default branch)'
check "DEFAULT: auto-detect strips exactly origin from origin/release/main (got $rc)" $?
gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
run "$runner" --default origin/release/main
[ "$rc" -eq 2 ] && ! printf '%s\n' "$out" | grep -qE $'^(keep|reap)\t'
check "DEFAULT: a ref two remote names could split is refused (got $rc)" $?
gitq update-ref -d refs/remotes/origin/release/main
gitq config --remove-section remote.origin/release

# --- origin/HEAD under another remote splits that remote, not origin ---
gitq remote add upstream "$temp_dir/no-such-upstream2.git"
gitq update-ref refs/remotes/upstream/main main
gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/upstream/main
run "$runner"
[ "$rc" -eq 0 ] && has $'keep\tmain\tkept (default branch)' && ! has $'reap\tmain\tmerged (ancestry)'
check "DEFAULT: origin/HEAD under another remote keeps the main dir (got $rc)" $?
gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
gitq update-ref -d refs/remotes/upstream/main
gitq remote remove upstream

# --- an unset or dangling origin/HEAD is refused, never guessed ---
gitq branch master main
gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
run "$runner"
[ "$rc" -eq 2 ] && ! printf '%s\n' "$out" | grep -qE $'^(keep|reap)\t'
check "DEFAULT: a dangling origin/HEAD is refused, not guessed (got $rc)" $?
gitq symbolic-ref --delete refs/remotes/origin/HEAD
run "$runner"
[ "$rc" -eq 2 ] && ! printf '%s\n' "$out" | grep -qE $'^(keep|reap)\t'
check "DEFAULT: an unset origin/HEAD is refused, though a main exists (got $rc)" $?
gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
gitq branch -D -q master

# --- a merged PR behind the local tip is named, not called unmerged ---
gitq checkout -q -b ahead main && echo ahead > "$repo/ahead.txt" \
  && gitq add ahead.txt && gitq commit -q -m ahead || die_temp "branch ahead failed"
printf 'merged\tahead\t40\t%s\n' "$(sha ahead)" >> "$temp_dir/$case/gh.tsv"
echo more >> "$repo/ahead.txt" && gitq commit -q -am more && gitq checkout -q main \
  || die_temp "ahead tip failed"
record ahead "$(sha ahead)"
run "$runner"
has $'keep\tahead\tkept (merged PR #40, local tip ahead)'
check "AHEAD: a merged PR behind the local tip keeps, and says so" $?
has $'keep\treused\tkept (unmerged)'; check "AHEAD: another tip's merged PR is still not named" $?

# --- a PR merged into a branch other than the default is not merged ---
gitq checkout -q -b stacked main && echo stacked > "$repo/stacked.txt" \
  && gitq add stacked.txt && gitq commit -q -m stacked && gitq checkout -q main \
  || die_temp "branch stacked failed"
record stacked "$(sha stacked)"
printf 'merged\tstacked\t50\t%s\tfeature-base\n' "$(sha stacked)" >> "$temp_dir/$case/gh.tsv"
mkdir -p "$loops/gonestack" && record gonestack "$(sha stacked)"
printf 'merged\tgonestack\t51\t%s\tfeature-base\n' "$(sha stacked)" >> "$temp_dir/$case/gh.tsv"
run "$runner"
! has $'reap\tstacked\tmerged (PR #50)' && ! has $'reap\tgonestack\tmerged (PR #51)'
check "STACKED: a PR merged into another feature branch does not reap" $?
gitq checkout -q -b nonum main && echo nonum > "$repo/nonum.txt" \
  && gitq add nonum.txt && gitq commit -q -m nonum && gitq checkout -q main \
  || die_temp "branch nonum failed"
record nonum "$(sha nonum)"
printf 'merged\tnonum\tnull\t%s\n' "$(sha nonum)" >> "$temp_dir/$case/gh.tsv"
run "$runner"
! printf '%s\n' "$out" | grep -q $'^reap\tnonum\t'
check "NUMBERLESS: a merged PR with no number is not taken as a merge" $?

# --- gh absent or failing: never a guessed merge ---
run env GH_BIN="$temp_dir/no-such-gh" "$runner"
has $'keep\tsq\tkept (merge unverifiable — gh absent)'; check "GH ABSENT: squash merge is kept, not guessed" $?
has $'reap\tanc\tmerged (ancestry)'; check "GH ABSENT: recorded ancestry still reaps" $?
has $'keep\tfresh\tkept (merged tip, no recorded commit)'; check "GH ABSENT: a bare merged tip still keeps" $?
has $'keep\twip\tkept (merge unverifiable — gh absent)'; check "GH ABSENT: unmerged reads unverifiable" $?
run env GH_STUB_FAIL=1 "$runner"
has $'keep\tsq\tkept (merge unverifiable — gh absent)'; check "GH FAILING: squash merge is kept, not guessed" $?
[ "$rc" -eq 0 ]; check "GH FAILING: still exits 0 (got $rc)" $?

# --- ingest guard with no index at all ---
mv "$home/history-index.jsonl" "$home/held.jsonl"
run "$runner"
has $'keep\tanc\tkept (unindexed — ingest gap)'; check "NO INDEX: a gated merged dir is kept" $?
mv "$home/held.jsonl" "$home/history-index.jsonl"

# --- a merged PR whose head contains the local tip reaps ---
case=contain; mkdir -p "$temp_dir/$case"
repo="$temp_dir/$case/repo"; home="$temp_dir/$case/custodian"; loops="$repo/local/loops"
mkdir -p "$repo" "$home" && git init -q -b main "$repo" && gitq commit -q --allow-empty -m seed \
  && gitq remote add origin "$temp_dir/no-such-origin.git" && gitq update-ref refs/remotes/origin/main main \
  && gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || die_temp "contain repo failed"
for b in botfix split gone404 odd localhead localdiv same badhead; do branch_commit "$b" || die_temp "branch $b failed"; done
for b in botfix split gone404 odd localhead localdiv same badhead; do record "$b" "$(sha "$b")"; done
remote_head() { printf '%040d' "$1"; }
local_child() { gitq commit-tree -p "$1" -m bot "$(gitq rev-parse "$1^{tree}")"; }
lh=$(local_child "$(sha localhead)") && ld=$(local_child "$(sha main)") || die_temp "local heads failed"
{ printf 'merged\tbotfix\t60\t%s\n' "$(remote_head 1)"; printf 'merged\tsplit\t61\t%s\n' "$(remote_head 2)"
  printf 'merged\tgone404\t62\t%s\n' "$(remote_head 3)"; printf 'merged\todd\t63\t%s\n' "$(remote_head 4)"
  printf 'merged\tlocalhead\t64\t%s\nmerged\tlocaldiv\t65\t%s\n' "$lh" "$ld"
  printf 'merged\tsame\t68\t%s\nmerged\tbadhead\t69\tnot-a-sha\n' "$(remote_head 6)"; } > "$temp_dir/$case/gh.tsv"
{ printf '%s\t%s\tahead\n' "$(sha botfix)" "$(remote_head 1)"; printf '%s\t%s\tdiverged\n' "$(sha split)" "$(remote_head 2)"
  printf '%s\t%s\tbogus\n' "$(sha odd)" "$(remote_head 4)"; printf '%s\t%s\tidentical\n' "$(sha same)" "$(remote_head 6)"
  printf '%s\tnot-a-sha\tahead\n' "$(sha badhead)"; } > "$temp_dir/$case/compare.tsv"
run "$runner"
has $'reap\tbotfix\tmerged (PR #60)'; check "CONTAIN: a merged head ahead of the local tip reaps" $?
has $'keep\tsplit\tkept (unmerged)'; check "CONTAIN: a merged head diverged from the local tip keeps" $?
has $'keep\tgone404\tkept (merge unverifiable — PR #62 compare failed)'
check "CONTAIN: a compare that 404s keeps, and says so" $?
has $'keep\todd\tkept (merge unverifiable — PR #63 compare failed)'
check "CONTAIN: an unknown compare status keeps, and says so" $?
has $'reap\tlocalhead\tmerged (PR #64)'; check "CONTAIN: a local head is decided by local ancestry" $?
has $'keep\tlocaldiv\tkept (unmerged)'; check "CONTAIN: a local head not containing the tip keeps" $?
has $'reap\tsame\tmerged (PR #68)'; check "CONTAIN: a compare reporting identical reaps" $?
has $'keep\tbadhead\tkept (merge unverifiable — PR #69 head is not a commit id)'
check "CONTAIN: a head that is not a commit id keeps, and says why" $?
# a reused name restarted on older main: the old PR's head contains it
gitq commit -q --allow-empty -m newer && gitq update-ref refs/remotes/origin/main main \
  && gitq branch stale main~1 && gitq branch stalelocal main~1 || die_temp "stale branches failed"
for b in stale stalelocal; do mkdir -p "$loops/$b"; echo '{"queue":[{"wave":1,"status":"in_progress"}]}' > "$loops/$b/run-state.json"; done
{ printf 'merged\tstale\t66\t%s\n' "$(remote_head 5)"; printf 'merged\tstalelocal\t67\t%s\n' "$lh"; } >> "$temp_dir/$case/gh.tsv"
printf '%s\t%s\tahead\n' "$(sha stale)" "$(remote_head 5)" >> "$temp_dir/$case/compare.tsv"
run "$runner"
has $'keep\tstale\tkept (merged tip, no recorded commit)'
check "CONTAIN: a tip already on main is never reaped by containment" $?
has $'keep\tstalelocal\tkept (merged tip, no recorded commit)'
check "CONTAIN: a tip already on main stays kept on the local path too" $?
has $'reap\tbotfix\tmerged (PR #60)'; check "CONTAIN: the gate leaves a tip off main to containment" $?

# --- real ingest, then reap: a rewrite blocks the reap until ingested ---
case=e2e; mkdir -p "$temp_dir/$case"; : > "$temp_dir/$case/gh.tsv"
repo="$temp_dir/$case/rss-reader"; home="$temp_dir/$case/custodian"; loops="$repo/local/loops"
mkdir -p "$repo" "$home" && git init -q -b main "$repo" || die_temp "e2e init failed"
gitq commit -q --allow-empty -m seed && gitq checkout -q -b fix-ci \
  && gitq commit -q --allow-empty -m fix && gitq checkout -q main && gitq merge -q --ff-only fix-ci \
  && gitq remote add origin "$temp_dir/no-such-origin.git" && gitq update-ref refs/remotes/origin/main main \
  && gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || die_temp "e2e repo failed"
record fix-ci "$(sha fix-ci)"
for i in 1 2 3; do printf '{"wave":%d,"kind":"crew","agent":"the-stickler","blockers":0,"summary":"run1 line %d"}\n' "$i" "$i"; done \
  > "$loops/fix-ci/gates.jsonl"
ingest() { REPOS_ROOT="$temp_dir/$case" CUSTODIAN_HOME="$home" "$here/custodian-history.sh" ingest >/dev/null 2>&1; }
ingest || die_temp "e2e ingest failed"
run "$runner"
has $'reap\tfix-ci\tmerged (ancestry)'; check "E2E: lines the real ingest indexed let the merged dir reap" $?
for i in 1 2; do printf '{"wave":%d,"kind":"crew","agent":"the-stickler","blockers":1,"summary":"run2 line %d"}\n' "$i" "$i"; done \
  > "$loops/fix-ci/gates.jsonl"
run "$runner"
has $'keep\tfix-ci\tkept (unindexed — ingest gap)'
check "E2E: a gates.jsonl rewritten under reused cites is kept until ingested" $?
ingest || die_temp "e2e re-ingest failed"
run "$runner"
has $'reap\tfix-ci\tmerged (ancestry)'
check "E2E: ingest indexes the rewrite under its reused cites, and the dir reaps" $?
printf '{"wave":1,"kind":"crew","agent":"the-stickler","blockers":0,"ran":true,"verified_by":"executable","summary":""}\n' \
  > "$loops/fix-ci/gates.jsonl"
mv "$home/history-index.jsonl" "$home/held.jsonl"; ingest || die_temp "e2e fresh ingest failed"
run "$runner"
has $'reap\tfix-ci\tmerged (ancestry)'; check "E2E: a line ingest wrote with every field reaps" $?
printf '{"wave":1,"kind":"crew","agent":"the-stickler","blockers":2,"ran":false,"summary":""}\n' \
  > "$loops/fix-ci/gates.jsonl"
run "$runner"
has $'keep\tfix-ci\tkept (unindexed — ingest gap)'
check "E2E: a rewrite differing only in blockers, ran and verified_by is kept" $?
ingest || die_temp "e2e re-ingest failed"
run "$runner"
has $'reap\tfix-ci\tmerged (ancestry)'
check "E2E: ingest indexes that rewrite, and the dir reaps" $?

# --- each guard field alone: a rewrite of only it keeps, then indexes ---
base_line='{"wave":1,"kind":"crew","agent":"the-stickler","verdict":"ok","blockers":0,"ran":true,"task_tool_available":true,"verified_by":"executable","outcome":"fixed","summary":"s"}'
for change in '.wave = 2' '.kind = "k2"' '.agent = "a2"' '.verdict = "v2"' '.blockers = 3' '.ran = null' \
  '.task_tool_available = null' '.summary = "s2"' '.verified_by = "llm"' 'del(.verified_by)' '.outcome = "o2"' 'del(.outcome)' \
  '.dispositions = [{"finding":"gates.jsonl:1","disposition":"cleared"}]' '.gates = true' \
  '.gated_by = "security"' '.contract_ref = "A1"'; do
  : > "$home/history-index.jsonl"
  printf '%s\n' "$base_line" > "$loops/fix-ci/gates.jsonl"; ingest || die_temp "field ingest failed"
  printf '%s\n' "$base_line" | jq -c "$change" > "$loops/fix-ci/gates.jsonl"
  run "$runner"
  has $'keep\tfix-ci\tkept (unindexed — ingest gap)'
  check "FIELD: a rewrite changing only $change is kept" $?
  ingest || die_temp "field re-ingest failed"
  run "$runner"
  has $'reap\tfix-ci\tmerged (ancestry)'
  check "FIELD: ingest indexes a rewrite changing only $change, and it reaps" $?
done

: > "$home/history-index.jsonl"
printf '%s\n' "$base_line" > "$loops/fix-ci/gates.jsonl"; ingest || die_temp "null ingest failed"
printf '%s\n' "$base_line" | jq -c '.dispositions = null' > "$loops/fix-ci/gates.jsonl"
run "$runner"
has $'reap\tfix-ci\tmerged (ancestry)'
check "FIELD: a line given dispositions null still matches its record without them" $?

: > "$home/history-index.jsonl"
printf '%s\n' "$base_line" > "$loops/fix-ci/gates.jsonl"; ingest || die_temp "non-gating ingest failed"
printf '%s\n' "$base_line" | jq -c '.gates = false | .gated_by = null | .contract_ref = null' > "$loops/fix-ci/gates.jsonl"
run "$runner"
has $'reap\tfix-ci\tmerged (ancestry)'
check "FIELD: a line given gates false and null justification still matches its record without them" $?

# --- ingest keeps false; an index written before it did still matches ---
: > "$home/history-index.jsonl"
printf '%s\n' "$base_line" | jq -c '.ran = false | .task_tool_available = false' > "$loops/fix-ci/gates.jsonl"
ingest || die_temp "false ingest failed"
jq -e '.ran == false and .task_tool_available == false' "$home/history-index.jsonl" >/dev/null
check "INGEST: ran and task_tool_available false are indexed as false" $?
jq -c '.ran = null | .task_tool_available = null' "$home/history-index.jsonl" > "$home/old.jsonl" \
  && mv "$home/old.jsonl" "$home/history-index.jsonl" || die_temp "old index rewrite failed"
run "$runner"
has $'reap\tfix-ci\tmerged (ancestry)'
check "FIELD: an older index holding null for a false ran still matches" $?
mv "$home/held.jsonl" "$home/history-index.jsonl" 2>/dev/null || true
printf '{"wave":1,"kind":"crew","agent":"the-stickler","blockers":0,"ran":true,"verified_by":"executable","summary":""}\n' \
  > "$loops/fix-ci/gates.jsonl"; : > "$home/history-index.jsonl"; ingest || die_temp "field reset ingest failed"

# --- an archived dir is out of every later scan, ingest included ---
printf '{"wave":1,"kind":"crew","agent":"the-stickler","blockers":0,"ran":true,"verified_by":"executable","summary":""}\n' \
  > "$loops/fix-ci/gates.jsonl"
ingest || die_temp "e2e archive ingest failed"
run "$runner" --apply
has $'reap\tfix-ci\tmerged (ancestry)'; check "E2E: restored to its indexed content, the dir reaps" $?
before_idx=$(grep -c . "$home/history-index.jsonl")
ingest && [ "$(grep -c . "$home/history-index.jsonl")" -eq "$before_idx" ]
check "E2E: ingest does not re-index an archived gates.jsonl" $?
run "$runner"
! printf '%s\n' "$out" | grep -qE $'^(skip|keep|reap)\t.*archive'
check "E2E: reap does not enumerate its own archive" $?

# --- apply: archives exactly the reap set, deletes nothing ---
case=apply; build "$case"
run "$runner" --apply
[ "$rc" -eq 0 ]; check "APPLY: exits 0 (got $rc)" $?
has $'summary\trepo\treap=4 keep=13 clear=2 failed=0 mode=apply'; check "APPLY: summary names apply mode" $?
[ ! -e "$loops/anc" ] && [ ! -e "$loops/sq" ] && [ ! -e "$loops/gonepr" ]; check "APPLY: merged dirs leave local/loops" $?
arch="$loops/.archive/$(date +%Y-%m-%d)"
[ -f "$arch/anc/run-state.json" ] && [ -f "$arch/anc/gates.jsonl" ] && [ -f "$arch/sq/run-state.json" ] \
  && [ -f "$arch/gonepr/run-state.json" ] && [ -f "$arch/fix/slash/run-state.json" ]
check "APPLY: every reaped dir is archived whole, slash branch included" $?
has "$(printf 'archived\tanc\tlocal/loops/.archive/%s/anc' "$(date +%Y-%m-%d)")"
check "APPLY: each archive move is printed with its destination" $?
[ ! -e "$loops/fix" ]; check "APPLY: an emptied slash parent is pruned" $?
[ -d "$loops/anc-open" ] && [ -d "$loops/ungated" ] && [ -d "$loops/broken" ] \
  && [ -d "$loops/main" ] && [ -d "$loops/gone" ] && [ -d "$loops/nest/inner" ] \
  && [ -d "$loops/fresh" ] && [ -d "$loops/tail" ] && [ -d "$loops/reused" ] \
  && [ -d "$loops/.claude/.cc-writes" ]
check "APPLY: every kept dir survives" $?
[ ! -e "$loops/wip/run-state.json.tmp" ] && [ -e "$loops/wip/run-state.json" ]
check "APPLY: tmp cleared, the kept snapshot beside it untouched" $?
run "$runner" --apply
has $'summary\trepo\treap=0 keep=13 clear=0 failed=0 mode=apply'; check "APPLY: a second apply reaps nothing" $?
cp -R "$arch/anc" "$loops/anc"
run "$runner" --apply
[ -f "$arch/anc/run-state.json" ] && [ -f "$arch/anc.2/run-state.json" ]
check "APPLY: a second reap of one name archives beside the first, not over it" $?

# --- a glob character in the repo path does not unhide the archive ---
case='glob[1]'; build "$case"
run "$runner" --apply
run "$runner"
[ "$rc" -eq 0 ] && ! printf '%s\n' "$out" | grep -q 'archive'
check "GLOB PATH: a repo path with [ ] still keeps the archive out of the scan (got $rc)" $?

# --- a newline in a file name never yields a dir outside local/loops ---
case=newline; build "$case"
branch_commit bar && gitq merge -q --ff-only bar || die_temp "branch bar failed"
decoy="$temp_dir/$case/cwd"; mkdir -p "$decoy/bar"
jq -n --arg c "$(sha bar)" '{queue: [{commit: $c}]}' > "$decoy/bar/run-state.json"
echo x > "$loops/wip/x"$'\n'"bar"
out=$(cd "$decoy" && env REPO_ROOT="$repo" CUSTODIAN_HOME="$home" GH_STUB_DB="$temp_dir/$case/gh.tsv" \
  PATH="$stub_bin:$PATH" "$runner" --apply 2>&1)
[ -e "$decoy/bar/run-state.json" ]; check "NEWLINE: a dir named by a split path is never deleted" $?
! printf '%s\n' "$out" | grep -q $'\tbar\t'; check "NEWLINE: the split fragment gets no verdict" $?

# --- a deletion that fails exits 1 ---
if [ "$(id -u)" -ne 0 ]; then
  case=locked; build "$case"
  chmod a-w "$loops/fix"
  run "$runner" --apply
  [ "$rc" -eq 1 ]; check "LOCKED: a failed deletion exits 1 (got $rc)" $?
  has $'summary\trepo\treap=4 keep=13 clear=2 failed=1 mode=apply'; check "LOCKED: summary counts the failure" $?
  chmod u+w "$loops/fix"
fi

# --- unusable input exits 2 ---
case=usage; build "$case"
run "$runner" --bogus
[ "$rc" -eq 2 ]; check "USAGE: unknown flag exits 2 (got $rc)" $?
run "$runner" --default no-such-branch
[ "$rc" -eq 2 ]; check "USAGE: unresolvable default exits 2 (got $rc)" $?
mkdir -p "$temp_dir/notrepo"
out=$(GIT_CEILING_DIRECTORIES="$temp_dir" REPO_ROOT="$temp_dir/notrepo" CUSTODIAN_HOME="$home" "$runner" 2>&1); rc=$?
[ "$rc" -eq 2 ]; check "USAGE: a non-repo exits 2 (got $rc)" $?
run "$runner" --repo
[ "$rc" -eq 2 ]; check "USAGE: --repo with no value exits 2 (got $rc)" $?
run "$runner" --repo ""
[ "$rc" -eq 2 ]; check "USAGE: an empty --repo exits 2 (got $rc)" $?

out=$(env -u REPO_ROOT CUSTODIAN_HOME="$home" GH_STUB_DB="$temp_dir/$case/gh.tsv" \
  PATH="$stub_bin:$PATH" "$runner" --repo "$repo" 2>&1); rc=$?
[ "$rc" -eq 0 ] && has $'reap\tanc\tmerged (ancestry)'
check "REPO FLAG: alone, it selects the repo (got $rc)" $?
out=$(env REPO_ROOT="$temp_dir/notrepo" GIT_CEILING_DIRECTORIES="$temp_dir" CUSTODIAN_HOME="$home" \
  GH_STUB_DB="$temp_dir/$case/gh.tsv" PATH="$stub_bin:$PATH" "$runner" --repo "$repo" 2>&1); rc=$?
[ "$rc" -eq 0 ] && has $'reap\tanc\tmerged (ancestry)'
check "REPO FLAG: a real --repo beats a non-repo env REPO_ROOT (got $rc)" $?
run env GIT_CEILING_DIRECTORIES="$temp_dir" "$runner" --repo "$temp_dir/notrepo"
[ "$rc" -eq 2 ] && has "not a git repo: $temp_dir/notrepo"
check "REPO FLAG: a non-repo --repo beats a real env REPO_ROOT (got $rc)" $?

# --- read-only runs: a finished, journal-backed, audit-clean zero-commit
#     run reaps; drift, a partial flag, an unfinished wave, work the run
#     still owes or an open PR keeps ---
case=readonly; mkdir -p "$temp_dir/$case"; : > "$temp_dir/$case/gh.tsv"
repo="$temp_dir/$case/repo"; home="$temp_dir/$case/custodian"; loops="$repo/local/loops"
mkdir -p "$repo" "$home" && git init -q -b main "$repo" || die_temp "readonly init failed"
gitq commit -q --allow-empty -m seed || die_temp "readonly seed failed"
gitq remote add origin "$temp_dir/no-such-origin.git" && gitq update-ref refs/remotes/origin/main main \
  && gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || die_temp "readonly origin failed"
ro_run() { # branch, jq filter on two read-only shipped waves, [gate line]
  local i
  gitq branch -q "$1" main || die_temp "branch $1 failed"
  mkdir -p "$loops/$1"
  for i in 1 2; do
    printf '{"step":"_declared","wave":%d,"dispatch":1,"reason":"initial","steps":["commit"],"read_only":true}\n{"step":"commit","status":"skipped","artifact":null}\n' "$i" \
      > "$loops/$1/wave-$i.jsonl"
  done
  jq -n "{queue: [1, 2 | {wave: ., status: \"shipped\", commit: null, read_only: true}],
    counters: {waves_shipped: 2, total_waves: 2, wave_retries: 0}, last_crew_wave: 0} | $2" \
    > "$loops/$1/run-state.json"
  echo "${3:-$final_crew}" > "$loops/$1/gates.jsonl"
  index_all "$1"
}
final_crew='{"wave":2,"kind":"crew","pass":"final","agent":"the-stickler","ran":false}'
ro_run ro-clean '.'
ro_run ro-held '.cleanup_batch = [{wave: 2}] | .open_questions = ["q?"] | .usage.paused = true
  | .last_crew_wave = 2' \
  '{"wave":2,"kind":"crew","agent":"the-diamantaire","ran":true,"gates":true}'
ro_run ro-cleanup '.cleanup_batch = [{wave: 2}]'
ro_run ro-cleanup-ran '.cleanup_batch = [{wave: 2}] | .counters.cleanup_waves = 1'
ro_run ro-question '.open_questions = ["q?"]'
ro_run ro-paused '.usage.paused = true'
ro_run ro-answered '.answered_questions = [{question: "q?", answer: "a", answered: "2026-12-17", outcome: "resolved"}]'
ro_run ro-answered-bad '.answered_questions = [{question: "q?", answer: "", answered: "2026-12-17", outcome: "resolved"}]'
ro_run ro-no-final '.' '{"wave":2,"kind":"crew","pass":"interim","agent":"the-stickler","ran":false}'
ro_run ro-gating '.last_crew_wave = 2' \
  '{"wave":2,"kind":"crew","pass":"final","agent":"the-stickler","ran":true,"gates":true}'
ro_run ro-backfilled '.'
jq -c 'del(.read_only)' "$loops/ro-backfilled/wave-1.jsonl" > "$loops/ro-backfilled/w" \
  && echo '{"step":"_backfill","read_only":true,"backfilled":"2026-12-16","reason":"r"}' >> "$loops/ro-backfilled/w" \
  && mv "$loops/ro-backfilled/w" "$loops/ro-backfilled/wave-1.jsonl"
ro_run ro-drift '.counters.waves_shipped = 3'
ro_run ro-partial '.queue[1].read_only = false'
ro_run ro-pending '.queue[1].status = "pending" | .counters.waves_shipped = 1'
grep -v '"step":"commit"' "$loops/ro-pending/wave-2.jsonl" > "$loops/ro-pending/w" \
  && mv "$loops/ro-pending/w" "$loops/ro-pending/wave-2.jsonl"
ro_run ro-open '.'
printf 'open\tro-open\t9\t\n' >> "$temp_dir/$case/gh.tsv"
run "$runner"
has $'reap\tro-clean\tfinished read-only run (audit clean)'
check "READ-ONLY: a finished audit-clean read-only run reaps" $?
has $'keep\tro-held\tkept (read-only run not finished: cleanup batch not run, open questions unanswered, paused on the usage window, no final crew logged, gating finding open or gate log unreadable)'
check "READ-ONLY: a run still owing work names every hold" $?
has $'keep\tro-cleanup\tkept (read-only run not finished: cleanup batch not run)'
check "READ-ONLY: an unrun cleanup batch keeps" $?
has $'reap\tro-cleanup-ran\tfinished read-only run (audit clean)'
check "READ-ONLY: a cleanup batch whose wave ran does not keep" $?
has $'keep\tro-question\tkept (read-only run not finished: open questions unanswered)'
check "READ-ONLY: an unanswered open question keeps" $?
has $'keep\tro-paused\tkept (read-only run not finished: paused on the usage window)'
check "READ-ONLY: a run paused on the usage window keeps" $?
has $'reap\tro-answered\tfinished read-only run (audit clean)'
check "READ-ONLY: a question moved to answered_questions no longer keeps" $?
has $'keep\tro-answered-bad\tkept (merged tip, no recorded commit)'
check "READ-ONLY: an answered question with no answer fails the audit and keeps" $?
has $'keep\tro-no-final\tkept (read-only run not finished: no final crew logged)'
check "READ-ONLY: a run with no final crew line keeps" $?
has $'keep\tro-gating\tkept (read-only run not finished: gating finding open or gate log unreadable)'
check "READ-ONLY: an open gating finding keeps" $?
has $'reap\tro-backfilled\tfinished read-only run (audit clean, 1 backfilled)'
check "READ-ONLY: a reap passed by a backfill says how many waves" $?
has $'keep\tro-drift\tkept (merged tip, no recorded commit)'
check "READ-ONLY: a read-only run whose audit drifts stays kept" $?
has $'keep\tro-partial\tkept (merged tip, no recorded commit)'
check "READ-ONLY: a run with one wave not read-only stays kept" $?
has $'keep\tro-pending\tkept (merged tip, no recorded commit)'
check "READ-ONLY: an unfinished read-only run stays kept" $?
has $'keep\tro-open\tkept (open PR #9)'
check "READ-ONLY: an open PR still keeps a clean read-only run" $?
run "$runner" --apply
[ ! -e "$loops/ro-clean" ] && [ -f "$loops/.archive/$(date +%Y-%m-%d)/ro-clean/run-state.json" ]
check "READ-ONLY: --apply archives the clean run, never deletes it" $?

repo="$temp_dir/bare"; mkdir -p "$repo"; git init -q -b main "$repo"
gitq commit -q --allow-empty -m seed
gitq remote add origin "$temp_dir/no-such-origin.git"
gitq update-ref refs/remotes/origin/main main && gitq symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
run "$runner"
[ "$rc" -eq 0 ] && has $'summary\tbare\treap=0 keep=0 clear=0 failed=0 mode=plan (no local/loops)'
check "EMPTY: a repo with no local/loops reports zero and exits 0" $?

echo
if [ "$fails" -eq 0 ]; then echo "all $checks custodian-reap test(s) passed"; exit 0
else echo "$fails of $checks custodian-reap test(s) FAILED"; exit 1; fi
