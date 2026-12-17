#!/usr/bin/env bash
# loop-state-audit.test.sh — both-directions test for the run-state
# drift audit.
#
# Every comparison arm both ways, plus the arm count and the exit code.
# Fixtures written by this suite; pure bash + jq.
# Background: docs/test-suites.md#loop-state-audit
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
runner="$here/loop-state-audit.sh"

# a failing mktemp returns empty, which makes every derived fixture path
# absolute and scatters the run outside the temp tree. Abort loudly
# rather than half-run against paths nobody intended.
die_temp() { echo "FATAL: $1; refusing to run" >&2; exit 2; }
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/looper-suite.XXXXXX") \
  || die_temp "mktemp -d exited nonzero (TMPDIR=${TMPDIR:-unset})"
[ -n "$temp_dir" ] \
  || die_temp "mktemp -d exited 0 with no path (TMPDIR=${TMPDIR:-unset})"
[ -d "$temp_dir" ] || die_temp "mktemp -d gave a non-directory: $temp_dir"
trap 'rm -rf "$temp_dir"' EXIT

fails=0
checks=0
check() { # desc, condition-already-evaluated ($?)
  checks=$((checks + 1))
  if [ "$2" -eq 0 ]; then printf 'ok    %s\n' "$1"
  else printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); fi
}

# re-derive the expected exit code from the report's own headline. A
# suite that hardcoded the number would keep agreeing after the report
# and the code drifted apart, which is the pair this arm exists to hold.
agree() { # desc — reads $out and $rc from the case just run
  local line want
  line=$(printf '%s\n' "$out" | grep -E '^(STATE DRIFT|NOTHING CHECKED)' | tail -1)
  case "$line" in
    'NOTHING CHECKED'*)  want=2;;
    *INCOMPLETE*)         want=2;;
    'STATE DRIFT: 0 of'*) want=0;;
    *)                    want=1;;
  esac
  [ "$rc" -eq "$want" ]
  check "AGREE: $1 exit code $rc matches its headline (want $want)" $?
}

# a real sha so the resolve arm has something that passes; the audit
# defaults to the cwd repo, so pin it to this checkout
export REPO_ROOT="$here/.."
real_sha=$(git -C "$REPO_ROOT" rev-parse --short HEAD)

# --- Fixture builder. A run dir with N shipped waves, all agreeing. ---
mkrun() { # dir, wave_count
  local d="$1" n="$2" i
  mkdir -p "$d"
  for i in $(seq 1 "$n"); do
    {
      printf '{"step":"_declared","wave":%d,"dispatch":1,"reason":"initial","steps":["build","commit"]}\n' "$i"
      echo '{"step":"build","status":"done","artifact":null}'
      echo '{"step":"commit","status":"done","artifact":null}'
    } > "$d/wave-$i.jsonl"
  done
  echo '{"wave":1,"kind":"crew","agent":"the-stickler","ran":true,"blockers":0}' > "$d/gates.jsonl"
  jq -n --argjson n "$n" --arg sha "$real_sha" '{
    goal: "fixture",
    queue: [range(1; $n + 1) | {wave: ., status: "shipped", commit: $sha}],
    counters: {waves_shipped: $n, total_waves: $n, wave_retries: 0},
    last_crew_wave: 1
  }' > "$d/run-state.json"
}

# --- GREEN: a snapshot that matches its records exactly. ---
g="$temp_dir/green"; mkrun "$g" 2
out=$("$runner" --dir "$g" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'STATE DRIFT: 0 of 7 field(s)'
check "GREEN: an agreeing snapshot reports zero drift over all 7 arms" $?
agree "GREEN:"
! printf '%s\n' "$out" | grep -q 'DRIFT  '
check "GREEN: no arm prints a DRIFT line" $?
printf '%s\n' "$out" | grep -q 'ASSERTS SNAPSHOT AGAINST LOCAL RECORDS ONLY'
check "GREEN: the disclaimer is printed on a clean run too" $?

# --- RED, one arm at a time. Each mutates the GREEN fixture in exactly
#     one field, so the arm that reddens names the field that moved. ---
red_one() { # desc, jq-mutation, expected-label
  local d="$temp_dir/red-$checks"
  cp -R "$g" "$d"
  jq "$2" "$g/run-state.json" > "$d/run-state.json"
  out=$("$runner" --dir "$d" 2>&1); rc=$?
  printf '%s\n' "$out" | grep -q "DRIFT  $3"
  check "RED: $1" $?
  agree "RED $3:"
}
red_one "an inflated waves_shipped reddens" \
  '.counters.waves_shipped = 5' 'waves_shipped'
red_one "a queue claiming more shipped entries than journals reddens" \
  '.queue += [{wave: 9, status: "shipped", commit: "'"$real_sha"'"}]' 'queue shipped entries'
red_one "a total_waves the journals do not support reddens" \
  '.counters.total_waves = 7' 'total_waves'
red_one "a wave_retries count with no retry declaration reddens" \
  '.counters.wave_retries = 2' 'wave_retries'
red_one "a last_crew_wave gates.jsonl does not support reddens" \
  '.last_crew_wave = 4' 'last_crew_wave'
red_one "a shipped entry naming an unresolvable sha reddens" \
  '.queue[0].commit = "deadbee"' 'shipped commits resolve'
red_one "a shipped entry with no sha at all reddens" \
  '.queue[0].commit = null' 'shipped entries have sha'

# --- THE OBSERVED FAILURE, end to end: two waves shipped, both journals
#     complete, snapshot still reading zeros and no PR. This is the
#     shape the audit was written for, so it gets its own arm rather
#     than living inside the generic counter cases. ---
z="$temp_dir/zeroed"; mkrun "$z" 2
jq '.counters.waves_shipped = 0 | .counters.total_waves = 0
    | .queue = [.queue[] | .status = "pending" | .commit = null]' \
  "$z/run-state.json" > "$z/tmp" && mv "$z/tmp" "$z/run-state.json"
out=$("$runner" --dir "$z" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  waves_shipped            snapshot 0 · journals 2'
check "ZEROED: the observed stale-snapshot shape reddens, citing both sides" $?
[ "$(printf '%s\n' "$out" | grep -c 'DRIFT  ')" -eq 3 ]
check "ZEROED: exactly the three position arms redden, not the sha arms" $?
agree "ZEROED:"

# --- THE LIVE SEGMENT, both directions on ONE fixture pair. A `commit`
#     above a later `_declared` is a superseded dispatch's audit trail,
#     so the wave is not shipped; append nothing else and the same lines
#     must flip. ---
s="$temp_dir/segment"; mkrun "$s" 1
printf '%s\n' '{"step":"_declared","wave":1,"dispatch":2,"reason":"retry","steps":["build","commit"]}' \
  >> "$s/wave-1.jsonl"
jq '.counters.wave_retries = 1 | .counters.total_waves = 1' "$s/run-state.json" > "$s/tmp" && mv "$s/tmp" "$s/run-state.json"
out=$("$runner" --dir "$s" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  total_waves              snapshot 1 · journals 2'
check "SEGMENT: a retry not added to total_waves reddens" $?
jq '.counters.total_waves = 2' "$s/run-state.json" > "$s/tmp" && mv "$s/tmp" "$s/run-state.json"
out=$("$runner" --dir "$s" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'ok     total_waves              snapshot 2 · journals 2'
check "SEGMENT: a retry adds a wave to total_waves" $?
printf '%s\n' "$out" | grep -q 'DRIFT  waves_shipped            snapshot 1 · journals 0'
check "SEGMENT: a commit above a later declaration does not ship the wave" $?
printf '%s\n' "$out" | grep -q 'ok     wave_retries             snapshot 1 · journals 1'
check "SEGMENT: and that declaration is counted as the retry it is" $?
agree "SEGMENT:"
printf '%s\n' '{"step":"commit","status":"done","artifact":null}' >> "$s/wave-1.jsonl"
out=$("$runner" --dir "$s" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'ok     waves_shipped            snapshot 1 · journals 1'
check "SEGMENT: a commit BELOW that declaration ships it again" $?
agree "SEGMENT-GREEN:"

# --- NOT EVALUABLE is not clean: a journal the audit cannot parse
#     removes the four journal arms rather than being counted as zero,
#     and the report names the wave and the reason. ---
u="$temp_dir/unevaluable"; mkrun "$u" 2
echo '{"step":"commit","status":"do' >> "$u/wave-2.jsonl"
out=$("$runner" --dir "$u" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  wave(s) 2'
check "UNEVALUABLE: the damaged journal is named" $?
printf '%s\n' "$out" | grep -q 'SKIPPED  the four journal-derived arms'
check "UNEVALUABLE: the four journal arms are skipped, not compared" $?
printf '%s\n' "$out" | grep -q 'STATE DRIFT: 0 of 3 field(s)'
check "UNEVALUABLE: the headline counts 3 arms, not 7" $?
# exit 0 would tell a resume the snapshot is fully vouched for when the
# four arms that vouch for its POSITION never ran — the one reading of
# this report that must not be available
printf '%s\n' "$out" | grep -q 'INCOMPLETE, 4 arm(s) could not be settled'
check "UNEVALUABLE: the headline says INCOMPLETE and counts the skipped arms" $?
[ "$rc" -eq 2 ]
check "UNEVALUABLE: a skipped arm exits 2, never 0" $?
agree "UNEVALUABLE:"

# drift the audit DID settle outranks the gap around it: a caller told
# only "incomplete" would go looking for the damage and miss the
# disagreement sitting in plain sight
jq '.queue[0].commit = "deadbee"' "$u/run-state.json" > "$u/tmp" && mv "$u/tmp" "$u/run-state.json"
out=$("$runner" --dir "$u" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  shipped commits resolve'
check "PRECEDENCE: a settled disagreement still reddens beside a skipped arm" $?
[ "$rc" -eq 1 ]
check "PRECEDENCE: and drift outranks INCOMPLETE at the exit code" $?
agree "PRECEDENCE:"

# --- A LEGACY snapshot must not read as a drifting one. Older runs key
#     queue entries `n` with a prose status, carry no `last_crew_wave`,
#     and have no journals at all; compared field-by-field every arm
#     reddens, turning a disagreement about SCHEMA into a fabricated
#     report of lost position. Each oracle has to decline instead. All
#     three shapes are real, taken from run dirs in sibling repos. ---
l="$temp_dir/legacy"; mkdir -p "$l"
echo '{"wave":null,"kind":"crew","agent":"the-stickler","ran":true}' > "$l/gates.jsonl"
jq -n '{
  goal: "legacy",
  queue: [{n: 1, title: "a", status: "shipped PR #120 (draft); crew running"},
          {n: 2, title: "b", status: "queued"}],
  counters: {waves_shipped: 9, total_waves: 12, wave_retries: 0}
}' > "$l/run-state.json"
out=$("$runner" --dir "$l" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  the four journal-derived arms: no wave-N.jsonl'
check "LEGACY: no journals at all declines rather than reading as zero waves" $?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  last_crew_wave: the snapshot carries no such key'
check "LEGACY: an absent last_crew_wave is no claim, so there is nothing to redden" $?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  the two sha arms: 2 queue entry(s), none carrying a `wave` key'
check "LEGACY: a prose-status queue declines the sha arms instead of passing vacuously" $?
! printf '%s\n' "$out" | grep -q 'DRIFT  '
check "LEGACY: not one arm reports drift on a purely schema-level mismatch" $?
printf '%s\n' "$out" | grep -q 'NOTHING CHECKED'
check "LEGACY: and a snapshot no oracle can speak to asserts nothing" $?
agree "LEGACY:"

# a crew line carrying `wave: null` must not become the oracle's max —
# jq's type ordering ranks a string above every number, so an unfiltered
# max returns whatever junk the field holds
n="$temp_dir/nullwave"; mkrun "$n" 1
printf '%s\n' '{"wave":null,"kind":"crew","agent":"the-improver","ran":true}' \
               '{"wave":"9d","kind":"crew","agent":"the-chemist","ran":true}' \
  >> "$n/gates.jsonl"
out=$("$runner" --dir "$n" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'ok     last_crew_wave           snapshot 1 · gates.jsonl 1'
check "NULLWAVE: non-numeric crew waves are filtered out of the oracle's max" $?
agree "NULLWAVE:"

# --- REPO_ROOT owns the sha arm. A caller sweeping other checkouts
#     (looper-custodian Phase A) sets it per run dir; pointed somewhere
#     that is not a repo, the arm must decline rather than report every
#     sha as unresolvable, which would be drift the run did not have. ---
out=$(REPO_ROOT="$temp_dir" "$runner" --dir "$g" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  shipped commits resolve'
check "REPO_ROOT: a non-repo root makes the sha arm decline, not redden" $?
! printf '%s\n' "$out" | grep -q 'DRIFT  shipped commits resolve'
check "REPO_ROOT: and it reports no fabricated sha drift" $?
! printf '%s\n' "$out" | grep -q 'not a git repository'
check "REPO_ROOT: git's own error does not leak into the report" $?
agree "REPO_ROOT:"

resolved='ok     shipped commits resolve'
out=$(env -u REPO_ROOT "$runner" --repo "$temp_dir" --dir "$g" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  shipped commits resolve'
check "REPO FLAG: alone, a non-repo root makes the sha arm decline" $?
out=$(REPO_ROOT="$temp_dir" "$runner" --repo "$here/.." --dir "$g" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q "$resolved"
check "REPO FLAG: a real --repo beats a non-repo env REPO_ROOT" $?
agree "REPO FLAG-over-env:"
out=$(REPO_ROOT="$here/.." "$runner" --repo "$temp_dir" --dir "$g" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  shipped commits resolve'
check "REPO FLAG: a non-repo --repo beats a real env REPO_ROOT" $?

# --- NOTHING CHECKED is not clean either, at both the headline and the
#     exit code, or an unreadable run dir greens the audit forever. ---
out=$("$runner" --dir "$temp_dir/absent" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'NOTHING CHECKED'
check "NOTHING: a missing run dir asserts nothing" $?
agree "NOTHING-dir:"
b="$temp_dir/broken"; mkrun "$b" 1; echo 'not json' > "$b/run-state.json"
out=$("$runner" --dir "$b" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'NOTHING CHECKED'
check "NOTHING: an unparseable snapshot asserts nothing" $?
agree "NOTHING-snapshot:"

# --- Read-only waves: a queue entry with read_only: true ships on a
#     skipped commit with no sha, but only when the journal backs it:
#     the live _declared line carries it, or a marked _backfill line does.
#     Anything else still drifts. ---
mkro() { # dir, queue read_only (jq literal or null), journal: on|none|backfill
  local d="$1" ro="$2" mode="$3" i decl
  mkdir -p "$d"
  for i in 1 2; do
    decl=$(printf '{"step":"_declared","wave":%d,"dispatch":1,"reason":"initial","steps":["build","commit"]}' "$i")
    [ "$mode" = on ] && decl=$(jq -c '.read_only = true' <<<"$decl")
    {
      echo "$decl"
      echo '{"step":"build","status":"done","artifact":null}'
      echo '{"step":"commit","status":"skipped","artifact":null}'
      [ "$mode" = backfill ] && echo '{"step":"_backfill","read_only":true,"backfilled":"2026-12-16","reason":"eval run, zero commits"}'
    } > "$d/wave-$i.jsonl"
  done
  echo '{"wave":2,"kind":"crew","agent":"the-stickler","ran":false}' > "$d/gates.jsonl"
  jq -n --argjson ro "$ro" '{
    goal: "fixture",
    queue: [1, 2 | {wave: ., status: "shipped", commit: null}
      | if $ro == null then . else .read_only = $ro end],
    counters: {waves_shipped: 2, total_waves: 2, wave_retries: 0},
    last_crew_wave: 0
  }' > "$d/run-state.json"
}

r="$temp_dir/ro-green"; mkro "$r" true on
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'STATE DRIFT: 0 of 8 field(s) disagree with the records'
check "READ-ONLY: declared on time, all 8 arms settle clean" $?
agree "READ-ONLY-green:"
printf '%s\n' "$out" | grep -q 'READ-ONLY  wave(s) 1 2: a skipped commit'
check "READ-ONLY: the accepted waves are named, not silently exempted" $?
! printf '%s\n' "$out" | grep -q 'BACKFILLED'
check "READ-ONLY: an on-time declaration is not reported as a backfill" $?

r="$temp_dir/ro-undeclared"; mkro "$r" null none
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  waves_shipped            snapshot 2 · journals 0'
check "READ-ONLY: an undeclared zero-commit wave still drifts on waves_shipped" $?
printf '%s\n' "$out" | grep -q 'DRIFT  shipped entries have sha snapshot 2'
check "READ-ONLY: an undeclared zero-commit wave still drifts on its missing sha" $?
printf '%s\n' "$out" | grep -q 'DRIFT  last_crew_wave           snapshot 0 · gates.jsonl 2'
check "READ-ONLY: a crew that did not run counts on an undeclared wave, as before" $?
agree "READ-ONLY-undeclared:"

r="$temp_dir/ro-late"; mkro "$r" true none
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  read_only declared late  snapshot 2 · journals 0'
check "LATE: a queue flag the journal never declared drifts as late" $?
printf '%s\n' "$out" | grep -q 'DRIFT  waves_shipped            snapshot 2 · journals 0'
check "LATE: a late flag ships nothing on a skipped commit" $?
agree "LATE:"

r="$temp_dir/ro-missing"; mkro "$r" true on; rm "$r/wave-2.jsonl"
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  read_only declared late  snapshot 1'
check "LATE: a flagged wave with no journal at all is late" $?

r="$temp_dir/ro-after"; mkro "$r" true none
for i in 1 2; do
  printf '{"step":"_declared","wave":%d,"dispatch":1,"reason":"initial","steps":["commit"],"read_only":true}\n' "$i" >> "$r/wave-$i.jsonl"
done
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  waves_shipped            snapshot 2 · journals 0'
check "LATE: a declaration appended after the commit opens a new segment and ships nothing" $?

r="$temp_dir/ro-backfill"; mkro "$r" true backfill
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'STATE DRIFT: 0 of 8 field(s) disagree with the records'
check "BACKFILL: a marked backfill line settles all 8 arms clean" $?
printf '%s\n' "$out" | grep -q '^  BACKFILLED read-only wave 1, 2026-12-16: eval run, zero commits$'
check "BACKFILL: each backfilled wave prints on its own line with date and reason" $?
agree "BACKFILL:"

r="$temp_dir/ro-backfill-bare"; mkro "$r" true backfill
for i in 1 2; do
  grep -v _backfill "$r/wave-$i.jsonl" > "$r/w" && mv "$r/w" "$r/wave-$i.jsonl"
  echo '{"step":"_backfill","read_only":true,"backfilled":"2026-12-16","reason":""}' >> "$r/wave-$i.jsonl"
done
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  read_only declared late  snapshot 2'
check "BACKFILL: a backfill with no reason is not a backfill" $?

r="$temp_dir/ro-backfill-nodate"; mkro "$r" true backfill
for i in 1 2; do
  grep -v _backfill "$r/wave-$i.jsonl" > "$r/w" && mv "$r/w" "$r/wave-$i.jsonl"
  echo '{"step":"_backfill","read_only":true,"backfilled":"soon","reason":"x"}' >> "$r/wave-$i.jsonl"
done
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  read_only declared late  snapshot 2'
check "BACKFILL: a backfill with no date is not a backfill" $?

r="$temp_dir/ro-string"; mkro "$r" '"true"' on
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  waves_shipped'
check "READ-ONLY: the string \"true\" in the queue is not a declaration" $?

r="$temp_dir/ro-sha"; mkro "$r" true on
jq --arg sha "$real_sha" '.queue[0].commit = $sha' "$r/run-state.json" > "$r/next.json"
mv "$r/next.json" "$r/run-state.json"
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  shipped entries have sha snapshot 1'
check "READ-ONLY: a declared read-only entry carrying a sha drifts" $?
agree "READ-ONLY-sha:"

r="$temp_dir/ro-halted"; mkro "$r" true on
grep -v '"step":"commit"' "$r/wave-2.jsonl" > "$r/w2" && mv "$r/w2" "$r/wave-2.jsonl"
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  waves_shipped            snapshot 2 · journals 1'
check "READ-ONLY: a declared wave with no commit line has not shipped" $?

r="$temp_dir/ro-crew-ran"; mkro "$r" true on
echo '{"wave":2,"kind":"crew","agent":"the-chemist","ran":true}' >> "$r/gates.jsonl"
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  last_crew_wave           snapshot 0 · gates.jsonl 2'
check "READ-ONLY: a crew that did run on a read-only wave still counts" $?

r="$temp_dir/ro-torn"; mkro "$r" true on
echo 'not json' >> "$r/wave-2.jsonl"
out=$("$runner" --dir "$r" 2>&1); rc=$?
! printf '%s\n' "$out" | grep -q 'DRIFT  '
check "TORN: a read-only wave with a torn journal drifts on no arm" $?
printf '%s\n' "$out" | grep -q 'NOT EVALUABLE  read-only wave(s) 2: journal unparseable'
check "TORN: the torn read-only wave is named as not evaluable" $?
agree "TORN:"

r="$temp_dir/ro-date-number"; mkro "$r" true backfill
for i in 1 2; do
  grep -v _backfill "$r/wave-$i.jsonl" > "$r/w" && mv "$r/w" "$r/wave-$i.jsonl"
  echo '{"step":"_backfill","read_only":true,"backfilled":20261216,"reason":"x"}' >> "$r/wave-$i.jsonl"
done
out=$("$runner" --dir "$r" 2>&1); rc=$?
[ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q 'DRIFT  read_only declared late  snapshot 2'
check "BACKFILL: a numeric date is late, inside the exit contract" $?

r="$temp_dir/ro-dup"; mkro "$r" true on; rm "$r/wave-2.jsonl"
jq '.queue += [.queue[1]]' "$r/run-state.json" > "$r/next.json" && mv "$r/next.json" "$r/run-state.json"
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  read_only declared late  snapshot 1 '
check "LATE: a wave listed twice in the queue is late once" $?

r="$temp_dir/ro-whole-backfill"; mkro "$r" true on
for i in 1 2; do
  {
    printf '{"step":"_declared","wave":%d,"dispatch":1,"reason":"initial","steps":["commit"],"read_only":true,"backfilled":"2026-12-17","backfill_reason":"no journal at the time"}\n' "$i"
    echo '{"step":"commit","status":"skipped","artifact":null}'
  } > "$r/wave-$i.jsonl"
done
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'STATE DRIFT: 0 of 8 field(s) disagree with the records'
check "BACKFILL: a whole journal written as a backfill settles clean" $?
printf '%s\n' "$out" | grep -q '^  BACKFILLED read-only wave 2, 2026-12-17: no journal at the time$'
check "BACKFILL: a backfilled declaration prints, never passes as on time" $?

r="$temp_dir/ro-whole-backfill-bare"; mkro "$r" true on
for i in 1 2; do
  {
    printf '{"step":"_declared","wave":%d,"dispatch":1,"reason":"initial","steps":["commit"],"read_only":true,"backfilled":"2026-12-17"}\n' "$i"
    echo '{"step":"commit","status":"skipped","artifact":null}'
  } > "$r/wave-$i.jsonl"
done
out=$("$runner" --dir "$r" 2>&1); rc=$?
printf '%s\n' "$out" | grep -q 'DRIFT  read_only declared late  snapshot 2'
check "BACKFILL: a backfilled declaration with no backfill_reason is late" $?

# --- ANSWERED: an answered open question carries its answer, a real date
#     and a closed outcome; a new-ask names an ask the contract holds. ---
ans_fixture() { # dir, jq filter over the valid answered set
  mkrun "$1" 2
  jq '.goal_contract = {asks: [{id: "A1"}, {id: "A2", added_by: "user, 2026-12-17"}]}
    | .open_questions = []
    | .answered_questions = [
        {question: "q1", answer: "yes, add it", answered: "2026-12-17", outcome: "new-ask", ask: "A2"},
        {question: "q2", answer: "not wanted", answered: "2026-12-16", outcome: "dropped"},
        {question: "q3", answer: "already done", answered: "2024-02-29", outcome: "resolved"}]
    | '"$2" "$1/run-state.json" > "$1/next.json" && mv "$1/next.json" "$1/run-state.json"
}
a="$temp_dir/answered-ok"; ans_fixture "$a" '.'
out=$("$runner" --dir "$a" 2>&1); rc=$?
[ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q '^  ok     answered questions valid snapshot 0 · schema 0$' \
  && printf '%s\n' "$out" | grep -q 'STATE DRIFT: 0 of 8 field(s) disagree with the records'
check "ANSWERED: a valid answered set is compared and settles clean" $?
ans_red() { # desc, jq filter, expected INVALID note tail
  local d="$temp_dir/answered-$checks"
  ans_fixture "$d" "$2"
  out=$("$runner" --dir "$d" 2>&1); rc=$?
  [ "$rc" -eq 1 ] && printf '%s\n' "$out" | grep -q 'DRIFT  answered questions valid snapshot 1 · schema 0' \
    && printf '%s\n' "$out" | grep -qxF "  INVALID  answered_questions $3"
  check "ANSWERED: $1" $?
}
ans_red "a blank answer reddens" '.answered_questions[1].answer = " "' 'entry 2 has no answer'
ans_red "a missing answer reddens" '.answered_questions[2] |= del(.answer)' 'entry 3 has no answer'
ans_red "a blank question reddens" '.answered_questions[0].question = ""' 'entry 1 has no question'
ans_red "an impossible date reddens" '.answered_questions[1].answered = "2026-02-30"' 'entry 2 answered is not a real YYYY-MM-DD date'
ans_red "a numeric date reddens" '.answered_questions[1].answered = 20261216' 'entry 2 answered is not a real YYYY-MM-DD date'
ans_red "an outcome outside the enum reddens" '.answered_questions[2].outcome = "done"' 'entry 3 outcome is not new-ask|dropped|resolved'
ans_red "a new-ask citing an undeclared ask reddens" '.answered_questions[0].ask = "A9"' 'entry 1 is a new-ask whose ask is not a goal_contract id'
ans_red "a new-ask with no ask reddens" '.answered_questions[0] |= del(.ask)' 'entry 1 is a new-ask whose ask is not a goal_contract id'
ans_red "an entry that is a bare string reddens" '.answered_questions[1] = "q2"' 'entry 2 is not an object'
ans_red "a non-array reddens" '.answered_questions = {}' 'is not an array'

# --- Usage errors exit 2, never 1: the contract reserves 1 for drift,
#     so a typo'd flag must not read as a clean-but-drifting run. ---
"$runner" --nope >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ]; check "USAGE: an unknown flag exits 2" $?
"$runner" --dir >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ]; check "USAGE: a value-taking flag with no value exits 2" $?
"$runner" --repo >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ]; check "USAGE: --repo with no value exits 2" $?
"$runner" --repo "" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ]; check "USAGE: an empty --repo exits 2" $?

echo
# an assertion floor: a suite that silently stopped asserting still
# prints "all tests passed" off a zero failure counter, so the count is
# verified too. Pegged at the exact number of arms, not a round number
# under it — slack here is arms that can be deleted in silence.
[ "$checks" -eq 103 ] || { printf 'FAIL  %d assertion(s) ran, expected exactly 103\n' "$checks"; fails=$((fails + 1)); }
if [ "$fails" -eq 0 ]; then echo "all loop-state-audit tests passed ($checks assertions)"; exit 0
else echo "$fails loop-state-audit test(s) FAILED"; exit 1; fi
