#!/usr/bin/env bash
# loop-state-audit — asserts run-state.json agrees with the append-only
# records beside it (gates.jsonl, wave-N.jsonl); logs are the oracle. A
# field the logs can't settle reports NOT EVALUABLE, never guessed.
# Usage: loop-state-audit.sh [--repo P] [--branch B] [--dir P] [--pr]
set -euo pipefail

REPO_FLAG=""
BRANCH=""
DIR=""
CHECK_PR=0

# exit 2 for usage errors: 1 is reserved for "drift found"
needs_value() { [ "$2" -ge 2 ] || { echo "$1 needs a value" >&2; exit 2; }; }

while [ $# -gt 0 ]; do
  case "$1" in
    --repo)   needs_value --repo   "$#"; [ -n "$2" ] || { echo "--repo needs a value" >&2; exit 2; }; REPO_FLAG="$2"; shift 2;;
    --branch) needs_value --branch "$#"; BRANCH="$2"; shift 2;;
    --dir)    needs_value --dir    "$#"; DIR="$2";    shift 2;;
    --pr)     CHECK_PR=1; shift;;
    -h|--help)
      echo "usage: $0 [--repo PATH] [--branch NAME] [--dir PATH] [--pr]" >&2
      echo "  asserts run-state.json agrees with gates.jsonl + wave-N.jsonl" >&2
      echo "  repo: --repo, else env REPO_ROOT, else the cwd's git toplevel" >&2
      exit 0;;
    --*) echo "unknown flag: $1" >&2; exit 2;;
    *)   echo "unexpected arg: $1" >&2; exit 2;;
  esac
done
default_repo_root() { git rev-parse --show-toplevel 2>/dev/null || (cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd); }
REPO_ROOT="${REPO_FLAG:-${REPO_ROOT:-$(default_repo_root)}}"

[ -n "$BRANCH" ] || BRANCH=$(git -C "$REPO_ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
[ -n "$DIR" ] || DIR="$REPO_ROOT/local/loops/$BRANCH"
STATE="$DIR/run-state.json"

drift=0
compared=0
skipped_arms=0
notes=()

echo "loop-state-audit — $BRANCH"
echo "  ASSERTS SNAPSHOT AGAINST LOCAL RECORDS ONLY, never run health"
echo

[ -d "$DIR" ] || { echo "no run dir: $DIR" >&2; echo "NOTHING CHECKED"; exit 2; }
[ -s "$STATE" ] || { echo "empty or missing snapshot: $STATE" >&2; echo "NOTHING CHECKED"; exit 2; }
jq -e . "$STATE" >/dev/null 2>&1 \
  || { echo "unparseable snapshot: $STATE" >&2; echo "NOTHING CHECKED"; exit 2; }

# oracle 1: shipped = a done commit in the live segment, or a skipped one
claimed=$(jq -c '[.queue[]? | select(.read_only == true) | .wave] | unique' "$STATE" 2>/dev/null || echo '[]')
read_only='[]'
ro_unsettled='[]'
ro_late=()
ro_backfilled=()
shipped_waves=()
declared_waves=()
retry_dispatches=0
unevaluable=()
journals=0
for j in "$DIR"/wave-*.jsonl; do
  [ -e "$j" ] || continue
  journals=$((journals + 1))
  n=$(basename "$j" .jsonl); n="${n#wave-}"
  if grep -qv '^[[:space:]]*$' "$j" && ! jq -e . "$j" >/dev/null 2>&1; then
    unevaluable+=("$n")
    # a torn claimed journal settles neither way: crew and sha arms skip it
    jq -e --arg n "$n" 'index($n | tonumber) != null' <<<"$claimed" >/dev/null \
      && ro_unsettled=$(jq -c --argjson n "$n" '. + [$n]' <<<"$ro_unsettled")
    continue
  fi
  declared_waves+=("$n")
  retry_dispatches=$(( retry_dispatches + $(jq -s '[.[] | select(.step == "_declared" and .reason == "retry")] | length' "$j") ))
  # read-only needs the live declaration, or a backfill that gets printed
  ro=false
  if jq -e --arg n "$n" 'index($n | tonumber) != null' <<<"$claimed" >/dev/null; then
    ro_class=$(jq -rs '
      (map(select(.step == "_declared")) | last) as $l
      | if $l.read_only == true and ($l | has("backfilled") | not) then "on-time"
      else (map(select(.step == "_backfill")) + [$l | select(. != null and has("backfilled")) | .reason = .backfill_reason]
        | map(select(.read_only == true
          and ((.backfilled // "") | type == "string" and test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$"))
          and ((.reason // "") | type == "string" and length > 0))) | last) as $b
        | if $b == null then "late" else "backfilled \($b.backfilled): \($b.reason)" end
      end' "$j")
    case "$ro_class" in
      on-time) ro=true;;
      backfilled*) ro=true; ro_backfilled+=("wave $n, ${ro_class#backfilled }");;
      *) ro_late+=("$n");;
    esac
    [ "$ro" = true ] && read_only=$(jq -c --argjson n "$n" '. + [$n]' <<<"$read_only")
  fi
  # `last` over the declaration index, then any done commit below it
  if jq -es --argjson ro "$ro" '
      (map(.step == "_declared") | index(true)) as $_
      | (to_entries | map(select(.value.step == "_declared")) | last | .key // -1) as $d
      | [.[($d + 1):][] | select(.step == "commit"
          and (.status == "done" or ($ro and .status == "skipped")))] | length > 0
    ' "$j" >/dev/null 2>&1; then
    shipped_waves+=("$n")
  fi
done

# oracle 2: gates.jsonl for the crew cadence
gates="$DIR/gates.jsonl"
gates_last_crew=""
if [ -s "$gates" ] && jq -e . "$gates" >/dev/null 2>&1; then
  # a crew that did not run on a read-only wave reviewed no diff
  gates_last_crew=$(jq -s --argjson r "$read_only" --argjson u "$ro_unsettled" '[.[] | select(.kind == "crew")
    | select((.ran == false and ((.wave as $w | $r + $u | index($w)) != null)) | not)
    # numbers only: max() over mixed types could rank a string above real
    | .wave | numbers] | max // empty' "$gates")
  # every crew line was one of those: the records say no crew ran, so 0
  if [ -z "$gates_last_crew" ] && jq -se --argjson r "$read_only" '[.[] | select(.kind == "crew"
      and .ran == false and ((.wave as $w | $r | index($w)) != null))] | length > 0' "$gates" >/dev/null 2>&1; then
    gates_last_crew=0
  fi
fi

# schema probe: a legacy snapshot must not read as drift on every arm
queue_len=$(jq -r '.queue | if type == "array" then length else 0 end' "$STATE")
queue_modern=$(jq -r '[.queue[]? | select(has("wave"))] | length' "$STATE")
legacy_queue=0
[ "$queue_len" -gt 0 ] && [ "$queue_modern" -eq 0 ] && legacy_queue=1
has_lcw=$(jq -r 'has("last_crew_wave")' "$STATE")

# each arm prints even on agreement: silence looks like it never ran
cmp_field() { # label, snapshot value, oracle value, oracle name
  compared=$((compared + 1))
  if [ "$2" = "$3" ]; then
    printf '  ok     %-24s snapshot %s · %s %s\n' "$1" "$2" "$4" "$3"
  else
    printf '  DRIFT  %-24s snapshot %s · %s %s\n' "$1" "$2" "$4" "$3"
    drift=$((drift + 1))
  fi
}

# a claimed wave with no journal at all never declared anything
for n in $(jq -r '.[]' <<<"$claimed"); do
  [ -e "$DIR/wave-$n.jsonl" ] || ro_late+=("$n")
done
if [ "$claimed" != "[]" ]; then
  cmp_field "read_only declared late" "${#ro_late[@]}" "0" "journals"
  [ ${#ro_late[@]} -eq 0 ] \
    || notes+=("LATE  read-only wave(s) ${ro_late[*]}: the queue claims read_only but no journal declaration or marked backfill backs it")
fi
if [ "$ro_unsettled" != "[]" ]; then
  notes+=("NOT EVALUABLE  read-only wave(s) $(jq -r 'join(" ")' <<<"$ro_unsettled"): journal unparseable, so the crew and sha arms leave it out")
fi
if [ "$read_only" != "[]" ]; then
  notes+=("READ-ONLY  wave(s) $(jq -r 'sort | join(" ")' <<<"$read_only"): a skipped commit ships them and they carry no sha")
fi
for b in ${ro_backfilled+"${ro_backfilled[@]}"}; do
  notes+=("BACKFILLED read-only $b")
done

if [ ${#unevaluable[@]} -gt 0 ]; then
  notes+=("NOT EVALUABLE  wave(s) ${unevaluable[*]}: journal carries an unparseable line, so the wave cannot be typed — excluded from every count below")
fi

# compared only if every journal is typeable, else the floor reads as drift
if [ "$journals" -eq 0 ]; then
  # absent journals aren't zero waves: a mute oracle at 0 would fake drift
  notes+=("NOT EVALUABLE  the four journal-derived arms: no wave-N.jsonl in this dir, so the journals cannot settle position — a run predating the journal contract, or one that lost them")
  skipped_arms=$((skipped_arms + 4))
elif [ ${#unevaluable[@]} -eq 0 ]; then
  cmp_field "waves_shipped" \
    "$(jq -r '.counters.waves_shipped // "absent"' "$STATE")" \
    "${#shipped_waves[@]}" "journals"
  cmp_field "queue shipped entries" \
    "$(jq -r '[.queue[]? | select(.status == "shipped")] | length' "$STATE")" \
    "${#shipped_waves[@]}" "journals"
  cmp_field "total_waves" \
    "$(jq -r '.counters.total_waves // "absent"' "$STATE")" \
    "$(( ${#declared_waves[@]} + retry_dispatches ))" "journals"
  cmp_field "wave_retries" \
    "$(jq -r '.counters.wave_retries // "absent"' "$STATE")" \
    "$retry_dispatches" "journals"
else
  notes+=("SKIPPED  the four journal-derived arms: see NOT EVALUABLE above")
  skipped_arms=$((skipped_arms + 4))
fi

if [ "$has_lcw" != "true" ]; then
  notes+=("NOT EVALUABLE  last_crew_wave: the snapshot carries no such key, so there is no claim to check against gates.jsonl")
  skipped_arms=$((skipped_arms + 1))
elif [ -n "$gates_last_crew" ]; then
  cmp_field "last_crew_wave" \
    "$(jq -r '.last_crew_wave // "absent"' "$STATE")" \
    "$gates_last_crew" "gates.jsonl"
else
  notes+=("NOT EVALUABLE  last_crew_wave: gates.jsonl is absent, empty, unparseable, or logs no crew line carrying a numeric wave")
  skipped_arms=$((skipped_arms + 1))
fi

# a shipped entry's commit must resolve, or it's drift the counters miss
# REPO_ROOT may not own this dir (a sweep over other checkouts, e.g. A)
# check it's a repo first, or a misconfigured root fabricates five drifts
if [ "$legacy_queue" -eq 1 ]; then
  # a legacy queue's prose status matches nothing; sha arms vacuously pass
  notes+=("NOT EVALUABLE  the two sha arms: $queue_len queue entry(s), none carrying a \`wave\` key — a snapshot predating the documented queue shape, so its shipped entries cannot be selected")
  skipped_arms=$((skipped_arms + 2))
elif git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  bad_sha=0
  while read -r sha; do
    [ -n "$sha" ] || continue
    git -C "$REPO_ROOT" rev-parse --verify --quiet "${sha}^{commit}" >/dev/null 2>&1 \
      || bad_sha=$((bad_sha + 1))
  done < <(jq -r '.queue[]? | select(.status == "shipped") | .commit // empty' "$STATE")
  cmp_field "shipped commits resolve" "$bad_sha" "0" "git"
else
  notes+=("NOT EVALUABLE  shipped commits resolve: repo root $REPO_ROOT is not a git repo — pass --repo for the repo owning this run dir")
  skipped_arms=$((skipped_arms + 1))
fi

if [ "$legacy_queue" -eq 0 ]; then
  # a declared read-only entry must carry no sha, any other one must
  missing_sha=$(jq -r --argjson r "$read_only" --argjson u "$ro_unsettled" '[.queue[]? | select(.status == "shipped")
    | select((.wave as $w | $u | index($w)) == null)
    | select((.wave as $w | $r | index($w) != null) != (.commit == null or .commit == ""))] | length' "$STATE")
  cmp_field "shipped entries have sha" "$missing_sha" "0" "snapshot"
fi

# an answered question keeps its answer, date and outcome checkable
if [ "$(jq -r 'has("answered_questions")' "$STATE")" = "true" ]; then
  bad_answers=$(jq -r '
    [.goal_contract? | objects | .asks? | arrays | .[] | objects | .id | strings] as $ids
    | def day: try (strptime("%Y-%m-%d") | mktime | strftime("%Y-%m-%d")) catch null;
    if (.answered_questions | type) != "array" then "is not an array"
    else .answered_questions | to_entries[] | "entry \(.key + 1)" as $n | .value
      | if type != "object" then "\($n) is not an object"
        elif (.question | type) != "string" or (.question | test("\\S") | not) then "\($n) has no question"
        elif (.answer | type) != "string" or (.answer | test("\\S") | not) then "\($n) has no answer"
        elif (.answered | type) != "string" or (.answered | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") | not)
          or (.answered | day) != .answered then "\($n) answered is not a real YYYY-MM-DD date"
        elif (.outcome | IN("new-ask", "dropped", "resolved") | not) then "\($n) outcome is not new-ask|dropped|resolved"
        elif .outcome == "new-ask" and (.ask as $a | any($ids[]; . == $a) | not)
          then "\($n) is a new-ask whose ask is not a goal_contract id"
        else empty end
    end' "$STATE") || bad_answers="could not be read"
  bad_count=$(printf '%s' "$bad_answers" | grep -c . || true)
  cmp_field "answered questions valid" "$bad_count" "0" "schema"
  while IFS= read -r why; do
    if [ -n "$why" ]; then notes+=("INVALID  answered_questions $why"); fi
  done <<< "$bad_answers"
fi

# PR arm is opt-in (only one leaving the machine): ask GitHub, don't guess
if [ "$CHECK_PR" -eq 1 ]; then
  if live=$(gh pr list --head "$BRANCH" --state all --json number --jq '.[0].number // "none"' 2>/dev/null); then
    cmp_field "pr.number" "$(jq -r '.pr.number // "none"' "$STATE")" "$live" "gh"
  else
    notes+=("NOT EVALUABLE  pr.number: gh could not be reached")
    skipped_arms=$((skipped_arms + 1))
  fi
fi

echo
for note in ${notes+"${notes[@]}"}; do echo "  $note"; done
[ ${#notes[@]} -eq 0 ] || echo

if [ "$compared" -eq 0 ]; then
  echo "NOTHING CHECKED — no field could be settled against a record"
  exit 2
fi

# exit 0 means fully checked and clean; resume trusts the snapshot on it
if [ "$drift" -gt 0 ]; then
  echo "STATE DRIFT: $drift of $compared field(s) disagree with the records"
  exit 1
fi
if [ "$skipped_arms" -gt 0 ]; then
  echo "STATE DRIFT: 0 of $compared field(s) disagree — INCOMPLETE, $skipped_arms arm(s) could not be settled"
  exit 2
fi
echo "STATE DRIFT: 0 of $compared field(s) disagree with the records"
exit 0
