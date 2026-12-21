#!/usr/bin/env bash
# custodian-fingerprint-cache.test.sh — both-directions test for the sha256
# pre-filter: each of new/unchanged/changed/gone must be reported correctly,
# and record must refuse to fingerprint a citation that doesn't resolve,
# one pair or a stdin batch.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
runner="$here/custodian-fingerprint-cache.sh"

die_temp() { echo "FATAL: $1; refusing to run" >&2; exit 2; }
temp_dir=$(mktemp -d "${TMPDIR:-/tmp}/looper-suite.XXXXXX") \
  || die_temp "mktemp -d exited nonzero (TMPDIR=${TMPDIR:-unset})"
[ -n "$temp_dir" ] \
  || die_temp "mktemp -d exited 0 with no path (TMPDIR=${TMPDIR:-unset})"
[ -d "$temp_dir" ] || die_temp "mktemp -d gave a non-directory: $temp_dir"
trap 'rm -rf "$temp_dir"' EXIT

export CACHE="$temp_dir/fingerprint-cache.json"

fails=0
check() { # desc, condition-already-evaluated ($?)
  if [ "$2" -eq 0 ]; then printf 'ok    %s\n' "$1"
  else printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); fi
}

stable="$temp_dir/stable.md"
mover="$temp_dir/mover.md"
ghost="$temp_dir/ghost.md"
echo "unchanged content" > "$stable"
echo "will change" > "$mover"
echo "about to vanish" > "$ghost"

# --- record refuses a citation that doesn't resolve yet ---
"$runner" record memory-a.md "$temp_dir/never-existed.md" >/dev/null 2>&1
refuse_rc=$?
[ "$refuse_rc" -ne 0 ]
check "record refuses a missing file (exit $refuse_rc)" $?
[ ! -f "$CACHE" ] || jq -e '. == {}' "$CACHE" >/dev/null 2>&1
check "record left no entry for the refused citation" $?

# --- seed the cache with three confirmed-resolved citations ---
"$runner" record memory-a.md "$stable" >/dev/null
"$runner" record memory-a.md "$mover" >/dev/null
"$runner" record memory-a.md "$ghost" >/dev/null

# now mutate the world: one file edited, one deleted, one left alone,
# plus a citation the cache has never seen
echo "changed content" > "$mover"
rm -f "$ghost"
fresh="$temp_dir/fresh.md"
echo "brand new" > "$fresh"

pairs="$temp_dir/pairs.tsv"
{
  printf 'memory-a.md\t%s\n' "$stable"
  printf 'memory-a.md\t%s\n' "$mover"
  printf 'memory-a.md\t%s\n' "$ghost"
  printf 'memory-a.md\t%s\n' "$fresh"
} > "$pairs"

out="$temp_dir/out.tsv"
err="$temp_dir/out.err"
"$runner" diff < "$pairs" > "$out" 2> "$err"
check "diff exits clean" $?

grep -qF "$(printf 'UNCHANGED\tmemory-a.md\t%s' "$stable")" "$out"
check "unchanged file reported UNCHANGED" $?

grep -qF "$(printf 'CHANGED\tmemory-a.md\t%s' "$mover")" "$out"
check "edited file reported CHANGED" $?

grep -qF "$(printf 'GONE\tmemory-a.md\t%s' "$ghost")" "$out"
check "deleted file reported GONE" $?

grep -qF "$(printf 'NEW\tmemory-a.md\t%s' "$fresh")" "$out"
check "never-cached file reported NEW" $?

grep -q 'new=1 unchanged=1 changed=1 gone=1' "$err"
check "summary counts match all four states" $?

# --- record from stdin: all-or-nothing, then the batch reads UNCHANGED ---
batch="$temp_dir/batch.tsv"
{
  printf 'memory-a.md\t%s\n' "$mover"
  printf 'memory-a.md\t%s\n' "$fresh"
} > "$batch"

before=$(shasum -a 256 "$CACHE")
{ cat "$batch"; printf 'memory-a.md\t%s\n' "$ghost"; } \
  | "$runner" record >/dev/null 2>&1
batch_refuse_rc=$?
[ "$batch_refuse_rc" -ne 0 ]
check "record from stdin refuses a batch holding a missing file (exit $batch_refuse_rc)" $?
[ "$(shasum -a 256 "$CACHE")" = "$before" ]
check "refused batch left the cache untouched" $?

"$runner" record < "$batch"
check "record from stdin exits clean" $?

"$runner" diff < "$batch" > "$out" 2> "$err"
grep -q 'new=0 unchanged=2 changed=0 gone=0' "$err"
check "batch-recorded pairs (one CHANGED, one NEW) now read UNCHANGED" $?

# --- an unterminated last line is still read, so its missing file refuses ---
before=$(shasum -a 256 "$CACHE")
{ printf 'memory-b.md\t%s\n' "$stable"; printf 'memory-b.md\t%s' "$ghost"; } \
  > "$temp_dir/unterminated.tsv"
"$runner" record < "$temp_dir/unterminated.tsv" >/dev/null 2>&1
unterminated_rc=$?
[ "$unterminated_rc" -ne 0 ]
check "missing file on an unterminated last line refuses (exit $unterminated_rc)" $?
[ "$(shasum -a 256 "$CACHE")" = "$before" ]
check "refused unterminated batch left the cache untouched" $?

# --- a file that exists but cannot be hashed fails, never stores "" ---
locked="$temp_dir/locked.md"
echo "unreadable" > "$locked"
chmod 000 "$locked"
if [ -r "$locked" ]; then
  echo "skip  unreadable-file checks: running as a user who can read mode 000"
else
  before=$(shasum -a 256 "$CACHE")
  "$runner" record memory-c.md "$locked" >/dev/null 2>&1
  locked_rc=$?
  [ "$locked_rc" -ne 0 ]
  check "record fails on an unreadable file (exit $locked_rc)" $?
  printf 'memory-c.md\t%s\n' "$locked" > "$temp_dir/locked.tsv"
  "$runner" record < "$temp_dir/locked.tsv" >/dev/null 2>&1
  locked_batch_rc=$?
  [ "$locked_batch_rc" -ne 0 ]
  check "record from stdin fails on an unreadable file (exit $locked_batch_rc)" $?
  [ "$(shasum -a 256 "$CACHE")" = "$before" ]
  check "failed unreadable records left the cache untouched" $?
fi
chmod 600 "$locked"

# --- no temp file survives a refused or failed record ---
leak_dir="$temp_dir/leak"
mkdir -p "$leak_dir"
TMPDIR="$leak_dir" "$runner" record < "$temp_dir/unterminated.tsv" >/dev/null 2>&1
TMPDIR="$leak_dir" "$runner" record < "$batch" >/dev/null 2>&1
[ -z "$(ls -A "$leak_dir")" ]
check "record leaves no temp files behind" $?

# --- a bare `init` is idempotent and never clobbers existing entries ---
"$runner" init
"$runner" init
still_there=$(jq -r --arg k "memory-a.md|$stable" '.[$k].hash // empty' "$CACHE")
[ -n "$still_there" ]
check "init does not clobber an existing cache" $?

echo
if [ "$fails" -eq 0 ]; then
  echo "PASS ($0)"
else
  echo "FAIL: $fails check(s) failed ($0)"
fi
exit "$fails"
