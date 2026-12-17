#!/usr/bin/env bash
# custodian-reap — Phase A verdict per local/loops dir; --apply archives
set -uo pipefail

REPO_FLAG=""
REPOS_ROOT="${REPOS_ROOT:-$HOME/Developer/Repos}"
CUSTODIAN_HOME="${CUSTODIAN_HOME:-$REPOS_ROOT/agents-of-shield-if-shield-is-ai/local/custodian}"
INDEX="$CUSTODIAN_HOME/history-index.jsonl"
GH_BIN="${GH_BIN:-gh}"
scripts_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AUDIT="$scripts_dir/loop-state-audit.sh"
COUNTERS="$scripts_dir/loop-counters.sh"
DEFAULT=""
remote=""
APPLY=0

usage() {
  echo "usage: $0 [--repo PATH] [--default BRANCH] [--apply]" >&2
  echo "  --repo wins over env REPO_ROOT; default is this script's repo" >&2
  echo "  prints reap/keep/clear per local/loops dir; --apply archives reaped dirs" >&2
}
needs_value() { [ "$2" -ge 2 ] || { echo "$1 needs a value" >&2; exit 2; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    --repo)    needs_value --repo "$#"; [ -n "$2" ] || { echo "--repo needs a value" >&2; exit 2; }; REPO_FLAG="$2"; shift 2;;
    --default) needs_value --default "$#"; DEFAULT="$2"; shift 2;;
    --apply)   APPLY=1; shift;;
    -h|--help) usage; exit 0;;
    --*) echo "unknown flag: $1" >&2; exit 2;;
    *)   echo "unexpected arg: $1" >&2; exit 2;;
  esac
done
REPO_ROOT="${REPO_FLAG:-${REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}}"
# a relative root names the repo ".", and index cites key on that name
abs_root=$(cd "$REPO_ROOT" 2>/dev/null && pwd) && REPO_ROOT=$abs_root

git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1 \
  || { echo "not a git repo: $REPO_ROOT" >&2; exit 2; }
if [ -z "$DEFAULT" ]; then
  origin_head=$(git -C "$REPO_ROOT" symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null)
  # a dangling origin/HEAD, left by a rename and prune, names nothing
  if [ -n "$origin_head" ] && git -C "$REPO_ROOT" show-ref --verify --quiet "$origin_head"; then
    DEFAULT=$origin_head
    case "$origin_head" in refs/remotes/origin/?*) remote=origin;; esac
  fi
fi
[ -n "$DEFAULT" ] || { echo "origin/HEAD is unset or dangling; pass --default or run git remote set-head origin --auto" >&2; exit 2; }
case "$(printf '%s' "$DEFAULT" | tr '[:upper:]' '[:lower:]')" in
  head|@) echo "--default $DEFAULT names the checkout, not the default branch" >&2; exit 2;;
esac
given=$DEFAULT
git -C "$REPO_ROOT" rev-parse --verify --quiet "$DEFAULT^{commit}" >/dev/null \
  || { echo "default branch does not resolve: $DEFAULT" >&2; exit 2; }
DEFAULT_REF=$(git -C "$REPO_ROOT" rev-parse --symbolic-full-name "$DEFAULT" 2>/dev/null)
case "$DEFAULT_REF" in
  refs/heads/?*)          DEFAULT=${DEFAULT_REF#refs/heads/};;
  refs/remotes/?*/?*)
    if [ -z "${remote:-}" ]; then
      remote=$(git -C "$REPO_ROOT" remote | awk -v r="${DEFAULT_REF#refs/remotes/}" 'index(r, $0 "/") == 1')
      [ -n "$remote" ] || { echo "--default $DEFAULT names no configured remote" >&2; exit 2; }
      [ "$(printf '%s\n' "$remote" | wc -l)" -eq 1 ] \
        || { echo "--default $DEFAULT matches more than one remote name; pass refs/heads/<branch>" >&2; exit 2; }
    fi
    DEFAULT=${DEFAULT_REF#refs/remotes/"$remote"/};;
  *) echo "--default $DEFAULT does not name a branch" >&2; exit 2;;
esac
[ "$DEFAULT_REF" = "refs/heads/$DEFAULT" ] || [ "$DEFAULT_REF" = "refs/remotes/$remote/$DEFAULT" ] \
  || { echo "default $DEFAULT does not name the branch $DEFAULT_REF names" >&2; exit 2; }
# case-blind filesystems resolve a misspelled ref; only git's own spelling counts
refnames=$(git -C "$REPO_ROOT" for-each-ref --format='%(refname)')
printf '%s\n' "$refnames" | grep -qxF -e "$DEFAULT_REF" \
  && printf '%s\n' "$refnames" | grep -qxF -e "$given" -e "refs/heads/$given" -e "refs/remotes/$given" \
  || { echo "--default $given does not match a ref's exact spelling" >&2; exit 2; }

mode=plan
[ "$APPLY" -eq 1 ] && mode=apply
repo_name=$(basename "$REPO_ROOT")
loops="$REPO_ROOT/local/loops"
if [ ! -d "$loops" ]; then
  printf 'summary\t%s\treap=0 keep=0 clear=0 failed=0 mode=%s (no local/loops)\n' "$repo_name" "$mode"
  exit 0
fi

merged_branches=$(git -C "$REPO_ROOT" branch --merged "$DEFAULT_REF" --format='%(refname:short)') \
  || { echo "git branch --merged $DEFAULT_REF failed" >&2; exit 2; }

# unreadable index reads as empty, so the guard keeps rather than reaps
indexed=""
if [ -s "$INDEX" ]; then
  # cite plus every field ingest stores; // null keeps old false-as-null rows
  indexed=$(jq -r 'select(.cite != null)
    | .cite + "\t" + ([.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)] + [.dispositions | select(. != null)] + [{gates: (if .gates == true then true else null end), gated_by, contract_ref} | with_entries(select(.value != null)) | select(. != {})] | tojson)' "$INDEX" 2>/dev/null) \
    || indexed=""
fi

gh_list() { # branch, state -> PR list JSON; fails if gh can't
  command -v "$GH_BIN" >/dev/null 2>&1 || return 1
  (cd "$REPO_ROOT" && "$GH_BIN" pr list --state "$2" --head "$1" --json number,headRefOid,baseRefName 2>/dev/null)
}

gh_prs() { # PR list JSON, state, tip ('' = any) -> PR numbers
  # a merge only counts into the default; a stacked PR's base is not it
  printf '%s' "$1" | jq -er --arg tip "$3" --arg state "$2" --arg base "$DEFAULT" 'if type == "array"
    then map(select(.number != null) | select($tip == "" or .headRefOid == $tip)
      | select($state != "merged" or .baseRefName == $base) | .number | tostring) | join(",")
    else error end' 2>/dev/null
}

merged_behind() { # merged PR list JSON, tip -> PRs whose head the tip has moved past
  local n oid found=""
  [ -n "$2" ] || return 0
  while IFS=$'\t' read -r n oid; do
    [ -n "$n" ] || continue
    git -C "$REPO_ROOT" merge-base --is-ancestor "$oid" "$2" 2>/dev/null && found="$found${found:+,}$n"
  done < <(printf '%s' "$1" | jq -r --arg base "$DEFAULT" '.[]? | select(.baseRefName == $base) | [.number, .headRefOid] | @tsv' 2>/dev/null)
  printf '%s' "$found"
}

merged_containing() { # PR list JSON, tip -> sets contained_prs, unverified_prs, badhead_prs
  local n oid status
  contained_prs=""; unverified_prs=""; badhead_prs=""
  [ -n "$2" ] || return 0
  while IFS=$'\t' read -r n oid; do
    [ -n "$n" ] || continue
    if [[ ! "$oid" =~ ^[0-9a-f]{40}$ ]]; then
      badhead_prs="$badhead_prs${badhead_prs:+,}$n"; continue
    fi
    if git -C "$REPO_ROOT" cat-file -e "$oid^{commit}" 2>/dev/null; then
      git -C "$REPO_ROOT" merge-base --is-ancestor "$2" "$oid" 2>/dev/null \
        && contained_prs="$contained_prs${contained_prs:+,}$n"
      continue
    fi
    # gh prints the error body to stdout, so only an exact token counts
    status=$(cd "$REPO_ROOT" && "$GH_BIN" api "repos/{owner}/{repo}/compare/$2...$oid" --jq .status 2>/dev/null) \
      || status=""
    case "$status" in
      ahead|identical) contained_prs="$contained_prs${contained_prs:+,}$n";;
      behind|diverged) ;;
      *) unverified_prs="$unverified_prs${unverified_prs:+,}$n";;
    esac
  done < <(printf '%s' "$1" | jq -r --arg base "$DEFAULT" '.[]? | select(.baseRefName == $base) | [.number, .headRefOid] | @tsv' 2>/dev/null)
}

terminated() { cat -- "$1" && { [ -z "$(tail -c 1 -- "$1")" ] || echo; }; }

uncited_count() { # gates path, branch -> lines whose cite is not indexed
  local cites
  cites=$(terminated "$1" | jq -r --arg cbase "$repo_name/local/loops/$2/gates.jsonl" \
    '$cbase + ":" + (input_line_number | tostring) + "\t"
      + ([.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)] + [.dispositions | select(. != null)] + [{gates: (if .gates == true then true else null end), gated_by, contract_ref} | with_entries(select(.value != null)) | select(. != {})] | tojson)' 2>/dev/null) || return 1
  [ -n "$cites" ] || { echo 0; return 0; }
  awk 'NR == FNR { seen[$0] = 1; next } !($0 in seen)' \
    <(printf '%s\n' "$indexed") <(printf '%s\n' "$cites") | grep -c . || true
}

recorded_commits() { # dir -> commits its records say the run shipped
  if [ -e "$1/run-state.json" ]; then
    jq -r '.queue[]? | objects | .commit | strings' "$1/run-state.json" 2>/dev/null || return 1
  fi
  if [ -e "$1/gates.jsonl" ]; then
    jq -rR 'fromjson? | objects | .commit | strings' "$1/gates.jsonl" 2>/dev/null
  fi
  return 0
}

# a shipped entry with no sha drifts unless read-only, so exit 0 implies it
read_only_done() { # dir -> 0 and the backfill count when finished, else what holds it
  local audit held
  jq -e '(.queue | type == "array" and length > 0)
    and all(.queue[]; .status == "shipped")' "$1/run-state.json" >/dev/null 2>&1 \
    && audit=$(bash "$AUDIT" --repo "$REPO_ROOT" --dir "$1" 2>/dev/null) || return 1
  held=$(jq -r '[(if (.cleanup_batch // []) != [] and (.counters.cleanup_waves // 0) < 1
      then "cleanup batch not run" else empty end),
    (if (.open_questions // []) != [] then "open questions unanswered" else empty end),
    (if .usage.paused == true then "paused on the usage window" else empty end)]
    | join(", ")' "$1/run-state.json" 2>/dev/null) || held="run-state.json unreadable"
  jq -e 'select(.kind == "crew" and .pass == "final")' "$1/gates.jsonl" >/dev/null 2>&1 \
    || held="${held:+$held, }no final crew logged"
  bash "$COUNTERS" --state "$1/run-state.json" --next final >/dev/null 2>&1 \
    || held="${held:+$held, }gating finding open or gate log unreadable"
  if [ -n "$held" ]; then printf '%s\n' "$held"; return 2; fi
  printf '%s\n' "$audit" | grep -c '^  BACKFILLED ' || true
}

on_default() { # commits, one per line -> 0 when every one is in the default
  local c
  while IFS= read -r c; do
    [[ "$c" =~ ^[0-9a-f]{4,40}$ ]] || return 1
    git -C "$REPO_ROOT" merge-base --is-ancestor "$c" "$DEFAULT_REF" 2>/dev/null || return 1
  done <<< "$1"
}

branch_dirs=(); file_dirs=()
while IFS= read -r -d '' dir; do
  case "$dir" in "$loops"/?*) ;; *) continue ;; esac
  file_dirs+=("$dir")
  branch=${dir#"$loops/"}
  if ! git check-ref-format "refs/heads/$branch"; then
    printf 'skip\t%q\tnot a branch name\n' "$branch"; continue
  fi
  branch_dirs+=("$dir")
done < <(find "$loops" -type d -name .archive -prune -o -type f ! -name .DS_Store -print0 2>/dev/null \
  | while IFS= read -r -d '' f; do printf '%s\0' "${f%/*}"; done | sort -zu)

reaped=0; kept=0; cleared=0; failed=0
archive="$loops/.archive/$(date +%Y-%m-%d)"
for dir in ${branch_dirs[@]+"${branch_dirs[@]}"}; do
  branch=${dir#"$loops/"}

  if [ -e "$dir/run-state.json.tmp" ]; then
    printf 'clear\t%s\trun-state.json.tmp\n' "$branch"
    cleared=$((cleared + 1))
    if [ "$APPLY" -eq 1 ]; then
      rm -f -- "$dir/run-state.json.tmp"
      [ ! -e "$dir/run-state.json.tmp" ] || failed=$((failed + 1))
    fi
  fi

  nested=""
  # a skipped dir inside this one would go with it, so it nests too
  for other in "${file_dirs[@]}"; do
    case "$other" in "$dir"/*) nested=$other; break ;; esac
  done
  verdict=keep
  if [ "$branch" = "$DEFAULT" ]; then
    reason="kept (default branch)"
  elif [ -n "$nested" ]; then
    reason="kept (nests dir ${nested#"$loops/"})"
  else
    tip=$(git -C "$REPO_ROOT" rev-parse --verify --quiet "refs/heads/$branch") || tip=""
    gh_ok=1; open=""; merged_raw=""; merged_pr=""; contained_prs=""; unverified_prs=""; badhead_prs=""
    open_raw=$(gh_list "$branch" open) && open=$(gh_prs "$open_raw" open "") || gh_ok=0
    if [ "$gh_ok" -eq 1 ]; then
      merged_raw=$(gh_list "$branch" merged) && merged_pr=$(gh_prs "$merged_raw" merged "$tip") || gh_ok=0
    fi
    ancestry=0; tip_note=""; read_only_run=0
    if printf '%s\n' "$merged_branches" | grep -qxF -- "$branch"; then
      if ! recorded=$(recorded_commits "$dir"); then
        tip_note="kept (run-state.json unreadable)"
      elif [ -z "$recorded" ]; then
        ro=$(read_only_done "$dir"); rc=$?
        case $rc in
          0) read_only_run=1; backfilled=$ro;;
          2) tip_note="kept (read-only run not finished: $ro)";;
          *) tip_note="kept (merged tip, no recorded commit)";;
        esac
      elif on_default "$recorded"; then
        ancestry=1
      else
        tip_note="kept (recorded commit off ${DEFAULT_REF#refs/*/})"
      fi
    fi
    if [ "$gh_ok" -eq 1 ] && [ -n "$open" ]; then
      reason="kept (open PR #$open)"
    elif [ "$ancestry" -eq 1 ]; then
      verdict=reap; reason="merged (ancestry)"
    elif [ "$read_only_run" -eq 1 ]; then
      verdict=reap; reason="finished read-only run (audit clean)"
      [ "$backfilled" = 0 ] || reason="finished read-only run (audit clean, $backfilled backfilled)"
    elif [ "$gh_ok" -eq 1 ] && [ -n "$merged_pr" ]; then
      verdict=reap; reason="merged (PR #$merged_pr)"
    elif [ "$gh_ok" -eq 1 ] && [ -z "$tip_note" ] && merged_containing "$merged_raw" "$tip" && [ -n "$contained_prs" ]; then
      verdict=reap; reason="merged (PR #$contained_prs)"
    elif [ "$gh_ok" -eq 1 ] && behind=$(merged_behind "$merged_raw" "$tip") && [ -n "$behind" ]; then
      reason="kept (merged PR #$behind, local tip ahead)"
    elif [ -n "$unverified_prs" ]; then
      reason="kept (merge unverifiable — PR #$unverified_prs compare failed)"
    elif [ -n "$badhead_prs" ]; then
      reason="kept (merge unverifiable — PR #$badhead_prs head is not a commit id)"
    elif [ -n "$tip_note" ]; then
      reason=$tip_note
    elif [ "$gh_ok" -eq 0 ]; then
      reason="kept (merge unverifiable — gh absent)"
    else
      reason="kept (unmerged)"
    fi
  fi

  if [ "$verdict" = reap ] && [ -e "$dir/gates.jsonl" ]; then
    missing=$(uncited_count "$dir/gates.jsonl" "$branch") || missing=unreadable
    if [ "$missing" != 0 ]; then
      verdict=keep; reason="kept (unindexed — ingest gap)"
    fi
  fi

  printf '%s\t%s\t%s\n' "$verdict" "$branch" "$reason"
  if [ "$verdict" = keep ]; then kept=$((kept + 1)); continue; fi
  reaped=$((reaped + 1))
  [ "$APPLY" -eq 1 ] || continue
  # archived, never deleted: a wrong verdict costs clutter, not data
  dest="$archive/$branch"; n=1
  while [ -e "$dest" ] || [ -L "$dest" ]; do n=$((n + 1)); dest="$archive/$branch.$n"; done
  if ! mkdir -p -- "$(dirname "$dest")" || ! mv -- "$dir" "$dest" || [ -e "$dir" ] || [ ! -d "$dest" ]; then
    echo "could not archive $dir" >&2; failed=$((failed + 1)); continue
  fi
  printf 'archived\t%s\t%s\n' "$branch" "${dest#"$REPO_ROOT/"}"
  parent=$(dirname "$dir")
  while [ "$parent" != "$loops" ] && rmdir "$parent" 2>/dev/null; do
    parent=$(dirname "$parent")
  done
done

printf 'summary\t%s\treap=%d keep=%d clear=%d failed=%d mode=%s\n' \
  "$repo_name" "$reaped" "$kept" "$cleared" "$failed" "$mode"
[ "$failed" -eq 0 ] || exit 1
