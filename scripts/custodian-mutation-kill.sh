#!/usr/bin/env bash
# custodian-mutation-kill — plants declared mutants, requires the paired
# suite go red. Mutants are hand-written, never generated (no LLM oracle).
# Rationale + perl gotchas: docs/decisions/looper-custodian.md decision 25.
# Usage: custodian-mutation-kill.sh [--target NAME] [--list]
set -uo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ONLY=""
LIST=0
TABLE=""
SHARD="1/1"

needs_value() { [ "$2" -ge 2 ] || { echo "$1 needs a value" >&2; exit 2; }; }
while [ $# -gt 0 ]; do
  case "$1" in
    --target) needs_value --target "$#"; ONLY="$2"; shift 2;;
    # --root/--table let the suite target fixtures instead of live rules
    --root)   needs_value --root "$#";   repo_root="$2"; shift 2;;
    --table)  needs_value --table "$#";  TABLE="$2"; shift 2;;
    --shard)  needs_value --shard "$#";  SHARD="$2"; shift 2;;
    --list)   LIST=1; shift;;
    -h|--help)
      echo "usage: $0 [--target NAME] [--shard I/N] [--root PATH] [--table PATH] [--list]" >&2
      echo "  plants declared mutants and requires each paired suite to go red" >&2
      echo "  --shard I/N runs every Nth mutant starting at the Ith" >&2
      exit 0;;
    --*) echo "unknown flag: $1" >&2; exit 2;;
    *)   echo "unexpected arg: $1" >&2; exit 2;;
  esac
done

case "$SHARD" in
  [1-9]*/[1-9]*) SHARD_I=${SHARD%/*}; SHARD_N=${SHARD#*/} ;;
  *) SHARD_I=""; SHARD_N="" ;;
esac
case "$SHARD_I$SHARD_N" in
  ''|*[!0-9]*) echo "--shard must be I/N with 1 <= I <= N: $SHARD" >&2; exit 2 ;;
esac
[ "$SHARD_I" -le "$SHARD_N" ] \
  || { echo "--shard must be I/N with 1 <= I <= N: $SHARD" >&2; exit 2; }

# Each mutant is: label | target | paired suite | perl expr. A target with
# no slash is taken as `scripts/<name>`; one with a slash is repo-relative,
# which is how hooks/ is reached.
# The perl expr runs with -0pi, so \Q..\E fixed strings are the norm and
# the pattern must be unique in the file.
#
# perl + equivalent-mutant gotchas: looper-custodian.md decision 25
# no mutant unpins char_len: GNU tr is byte-wise in any locale, so CI
# cannot tell the forms apart; only BSD tr needs the LC_ALL=C pin
# gotcha: the replacement side interpolates too, a stray `\{` breaks awk
# gotcha: inside \Q..\E a `\$` matches backslash-dollar, so hand-escape
# every dollar sign instead of trusting the quotemeta to cover it

# checked here, not in mutants(): exit 2 there ends only the subshell
# -s tests size, not readability; head -c1 catches a mode-000 table too
if [ -n "$TABLE" ]; then
  if [ ! -s "$TABLE" ] || ! head -c 1 "$TABLE" >/dev/null 2>&1; then
    echo "empty or unreadable table: $TABLE" >&2; exit 2
  fi
fi

mutants() {
  if [ -n "$TABLE" ]; then
    grep -v '^[[:space:]]*$' "$TABLE"
    return
  fi
  cat <<'TABLE'
g1-or-to-and|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q((.ran == false) or (.task_tool_available == false))\E/((.ran == false) and (.task_tool_available == false))/
g1-drop-tool-disjunct|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q((.ran == false) or (.task_tool_available == false))\E/(.ran == false)/
g1-drop-ran-disjunct|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q((.ran == false) or (.task_tool_available == false))\E/(.task_tool_available == false)/
g1-skip-exempts-nothing|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q.verdict == "not-applicable"\E/false/
g1-skip-any-verdict|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q.verdict == "not-applicable"\E/true/
g1-skip-without-tool|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q.ran == false and .task_tool_available == true\E/.ran == false/
g1-skip-without-reason|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q and .summary != ""\E//
g2-drop-outcome-arm|custodian-guardrails.sh|custodian-guardrails.test.sh|s/def g2_violation:\s+\(\.verified_by == null\s+or \(\.kind == "crew" and \.agent == "the-diamantaire" and \.outcome == null\)\);/def g2_violation:  (.verified_by == null);/
g3-drop-kind-evidence|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Qtest("crew|ship|review")\E/test("nomatchzzz")/
legacy-era-inverted|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Qdef legacy: (has("verified_by") | not);\E/def legacy: (has("verified_by"));/
recall-drop-trigger-exclusions|custodian-log-recall.sh|custodian-log-recall.test.sh|s/\Qtest("not run|NOT RUN|not invokable|not installed|not nestable|bars deep-research")\E/test("zzznomatch")/
recall-downgrade-violation-label|custodian-log-recall.sh|custodian-log-recall.test.sh|s/\QVIOLATION      action\E/noticed        action/
recall-drop-excl-notinstalled|custodian-log-recall.sh|custodian-log-recall.test.sh|s/\Qnot invokable|not installed|\E/not invokable|/
recall-drop-excl-notnestable|custodian-log-recall.sh|custodian-log-recall.test.sh|s/\Q|not nestable|\E/|/
recall-drop-excl-lowercase-notrun|custodian-log-recall.sh|custodian-log-recall.test.sh|s/\Qtest("not run|NOT RUN|\E/test("NOT RUN|/
recall-drop-phase-gate|custodian-log-recall.sh|custodian-log-recall.test.sh|s/\Q(.phase == "E")\E/(.phase != "zzz")/
recall-drop-references-harvest|custodian-log-recall.sh|custodian-log-recall.test.sh|s/-d "\$spec_dir\/references"/-d "\/nonexistent"/
g3-drop-sha-arm|custodian-guardrails.sh|custodian-guardrails.test.sh|s/or \(\(\.summary .. ""\) \| test\("[^"]+"\)\)\);/or false);/
g3-sha-regex-dead|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q[0-9a-f]{7,40}\E/[0-9a-f]{70,80}/
receipts-interrupted-ignored|loop-receipts.sh|loop-receipts.test.sh|s/\Q(.interrupted \/\/ false) != true\E/true/
docmirror-never-warns|validate-looper-config.sh|validate-looper-config.test.sh|s/grep -qF -- "\$invocation" "\$family_doc"/true/
docmirror-always-warns|validate-looper-config.sh|validate-looper-config.test.sh|s/grep -qF -- "\$invocation" "\$family_doc"/false/
ciwiring-accept-any-mention|validate-looper-config.sh|validate-looper-config.test.sh|s/run_cmds=\$\(run_commands "\$workflow"\)/run_cmds=\$\(cat "\$workflow"\)/
po-tail-counted-as-p2|custodian-phase-order.sh|custodian-phase-order.test.sh|s/\(\$nob \| map\(select\(\.priorb == 0\)\)\)/(\$nob)/
po-segment-marker-dead|custodian-phase-order.sh|custodian-phase-order.test.sh|s/if \$l\.obj\.phase == "resume" then \.seg \+= 1/if false then .seg += 1/
receipts-era-gate-off|loop-receipts.sh|loop-receipts.test.sh|s/if \[ ! -s "\$receipts" \]; then/if false; then/
hook-failure-arm-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\QPostToolUseFailure) outcome=failed ;;\E/PostToolUseFailure) outcome=ok ;;/
hook-event-gate-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\Q*) exit 0 ;;\E/*) outcome=ok ;;/
hook-error-digest-dropped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/error_sha=\$\(sha_of /error_sha=\$\(true /
hook-ok-only-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/if \$outcome == "ok" then \$v else null end/\$v/
hook-is-interrupt-ignored|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s#\Q // .is_interrupt\E##
hook-session-id-dropped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\Qsession_id: (.session_id | str_or_null)\E/session_id: null/
hook-agent-id-dropped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\Qagent_id: (.agent_id | str_or_null)\E/agent_id: null/
hook-cwd-dropped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/cwd: \$cwd,/cwd: null,/
hook-head-dropped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/head: \(\$head \| str_or_null\)/head: null/
hook-tree-dropped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/tree: \(\$tree \| str_or_null\)/tree: null/
hook-cap-default-200|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/default_keep=4096/default_keep=200/
hook-keep-syntax-check-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\Q''|*[!0-9]*) CMD_KEEP=\E/''|zzz) CMD_KEEP=/
hook-keep-zero-check-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\Q-gt 0 ] || CMD_KEEP=\E/-ge 0 ] || CMD_KEEP=/
receipts-failed-counted|loop-receipts.sh|loop-receipts.test.sh|s/\Q and (.outcome \/\/ "ok") != "failed"\E//
unanimity-failed-counted|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Q and (.outcome \/\/ "ok") != "failed"\E//
hook-nonbash-gate-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\[ "\$tool" = "Bash" \] \|\| exit 0/: /
hook-truncation-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/cmd=\$\{cmd:0:\$CMD_KEEP\}/:/
hook-truncation-per-line|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/cmd=\$\{cmd:0:\$CMD_KEEP\}/cmd=\$(printf \x27%s\x27 "\$cmd" | cut -c "1-\$CMD_KEEP")/
hook-cmd-newlines-stripped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/cmd=\$\(raw '\.tool_input\.command \/\/ ""'\); cmd=\$\{cmd%x\}/cmd=\$(printf '%s' "\$payload" | jq -r '.tool_input.command \/\/ ""')/
hook-empty-error-digested|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\[ -z "\$error_text" \] \|\| error_sha=/error_sha=/
hook-cmd-digest-dropped|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/cmd_sha=\$\(sha_of "\$cmd"\)/cmd_sha=""/
hook-interrupted-normalizer-off|hooks/record-execution-receipt.sh|loop-receipts.test.sh|s/\*\) interrupted=false ;;/*) interrupted=null ;;/
ceiling-comparison-never-fires|skill-body-ceiling.sh|skill-body-ceiling.test.sh|s/if \[ "\$actual" -gt "\$ceiling" \]; then/if false; then/
ceiling-slack-note-off|skill-body-ceiling.sh|skill-body-ceiling.test.sh|s/\$slack" -gt \$\(\(ceiling \/ 5\)\)/\$slack" -gt 999999/
ceiling-comment-skip-eats-rows|skill-body-ceiling.sh|skill-body-ceiling.test.sh|s/case "\$\{skill:-\}" in ''\|\\#\*\) continue ;; esac/continue/
g3-group-drop-wave|custodian-guardrails.sh|custodian-guardrails.test.sh|s/\Q[.repo, .branch, (.wave | tostring)]\E/[.repo, .branch]/
lexer-opener-gate-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (codestart[ln] && t ~ /^\{\E!if (t ~ /^\\{!
lexer-slash-gate-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (codestart[ln] && t ~ /^\/\E!if (t ~ /^\\/!
lexer-rail-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (lx_cmt || lx_sp > 0) for (i = 1; i <= nlines; i++) codestart[i] = 1\E!if (0) for (i = 1; i <= nlines; i++) codestart[i] = 1!
lexer-codestart-after-line|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s%\Qcodestart[i] = (!lx_cmt && (lx_sp == 0 || lx_expr[lx_sp] == 1))\E\n((?:[^\n]*#[^\n]*\n)?[ ]*if \(lx_cmt[^\n]*)%$1\n    codestart[i] = (!lx_cmt && (lx_sp == 0 || lx_expr[lx_sp] == 1))%
lexer-hole-not-code|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s%\Qcodestart[i] = (!lx_cmt && (lx_sp == 0 || lx_expr[lx_sp] == 1))\E%codestart[i] = (!lx_cmt && (lx_sp == 0))%
lexer-comment-never-opens|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (d == "*") { lx_cmt = 1\E!if (0) { lx_cmt = 1!
lexer-comment-never-closes|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (c == "*" && substr(line, i + 1, 1) == "/") { lx_cmt = 0\E!if (0) { lx_cmt = 0!
lexer-quote-never-opens|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qi = skip_quoted(line, i, c); continue\E!i++; continue!
lexer-quote-never-closes|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (c == q) return i + 1\E!if (0) return i + 1!
lexer-quote-escape-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (c == "\\") { i += 2; continue }\E!if (0) { i += 2; continue }!
lexer-template-never-closes|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (c == "`") { lx_sp--; i++; continue }\E!if (c == "`") { i++; continue }!
lexer-template-escape-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s%\Qif (!lx_raw && c == "\\") { i += 2; continue }\E%if (0) { i += 2; continue }%
lexer-go-raw-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qlx_raw = (f ~ \E!lx_raw = (0 && f ~ !
lexer-go-raw-always|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qlx_raw = (f ~ \E!lx_raw = (1 || f ~ !
lexer-tick-drop-tsx|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Q(ts|tsx|js|jsx|mjs|cjs|go)\E!(ts|js|jsx|mjs|cjs|go)!
lexer-tick-always|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qlx_tick = (f ~ \E!lx_tick = (1 || f ~ !
lexer-subst-enter-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qlx_expr[lx_sp] = 1; lx_brace[lx_sp] = 0; i += 2; continue\E!i += 2; continue!
lexer-subst-nesting-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (lx_brace[lx_sp] == 0) lx_expr[lx_sp] = 0; else lx_brace[lx_sp]--\E!lx_expr[lx_sp] = 0!
lexer-slash-body-lexed|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s!\Qif (d == "/") return\E!if (d == "/") { i += 2; continue }!
lexer-per-file-reset-off|doc-bloat-scan.sh|doc-bloat-scan.test.sh|s%\Qlx_cmt = 0; lx_sp = 0\E%lx_cmt = lx_cmt; lx_sp = lx_sp%
probe-five-hour-renamed|usage-window-probe.sh|usage-window-probe.test.sh|s/\Q"five_hour":window("5h")\E/"5h":window("5h")/
probe-unreadable-spaced|usage-window-probe.sh|usage-window-probe.test.sh|s/\Q{"read_ok":false,"reason":"%s"}\E/{"read_ok": false, "reason": "%s"}/
probe-reason-renamed|usage-window-probe.sh|usage-window-probe.test.sh|s/\Qemit_unreadable "probe_failed"\E/emit_unreadable "curl_failed"/
probe-status-from-bare-header|usage-window-probe.sh|usage-window-probe.test.sh|s/\Q"status":h.get(f"anthropic-ratelimit-unified-{prefix}-status")\E/"status":h.get("anthropic-ratelimit-unified-status")/
probe-representative-hardcoded|usage-window-probe.sh|usage-window-probe.test.sh|s/\Qh.get("anthropic-ratelimit-unified-representative-claim")\E/"five_hour"/
probe-expiry-skew-dropped|usage-window-probe.sh|usage-window-probe.test.sh|s/\Q+ 60000))\E/+ 0))/
unanimity-crew-exact-match|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Qtostring | test("crew")\E/tostring == "crew"/
unanimity-ran-gate-off|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Qselect(.ran == true)\E/select(.ran != false)/
unanimity-era-gate-off|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Qmap(select(.all_modern))\E/map(select(true))/
unanimity-rollup-slash-off|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s!\Qor ((.agent | tostring) | test("/"));\E!;!
unanimity-t1-accepts-executable|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Q(vb == null) or (vb == "llm")\E/(vb == null) or (vb == "llm") or (vb == "executable")/
unanimity-dedup-off|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s%\Qgroup_by(dedup_key)\E\n\s*\Q| map(first(.[] | select(.source == "live")) // .[0])\E%.%
unanimity-dedup-drops-live-row|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Qfirst(.[] | select(.source == "live"))\E/first(.[] | select(.source == "index"))/
unanimity-fallback-key-drops-summary|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\|\\\(\.agent\)\|\\\(\.summary\)"\);/|\\(.agent)");/
unanimity-rollup-null-agent-off|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Q(.agent == null)\E/(false)/
unanimity-mixed-era-counted-legacy|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Qmap(select(.any_modern | not))\E/map(select(.all_modern | not))/
unanimity-mixed-bucket-dead|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/\Q.any_modern and (.all_modern | not)\E/false/
unanimity-unreadable-census-silent|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/census_unreadable=\$\(grep[^)]*\)/census_unreadable=0/
unanimity-blockers-any-count|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s!\Qall_clean: all(.[]; (.blockers // 0) == 0)\E!all_clean: all(.[]; (.blockers // 0) >= 0)!
wq-contiguity-one-sided|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\(\(\$want - \$w\) \+ \(\$w - \$want\)\)%(\$want - \$w)%
wq-asks-nonarray-guard-off|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Qif type != "array" then 1\E%if false then 1%
wq-asks-type-guard-off|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Qelse [.[] | select(type != "object")] | length end\E%else 0 end%
wq-closes-type-guard-off|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%elif \[ "\$bad_closes" -gt 0 \]; then%elif false; then%
wq-ask-ids-comma-split|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Q[.[] | objects | .id | tostring] | unique\E%[.[] | objects | .id | tostring] | unique | join(",") | split(",")%
wq-shipped-sort-dropped|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Q| sort_by(.wave) | .[] | .commit\E%| .[] | .commit%
wq-depends-alias-dropped|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\. as \$t \| \(\.depends_on // \.dependsOn // \.depends // \.blocked_by // \[\]\)\[\]%. as \$t | (.depends_on // .dependsOn // .blocked_by // [])[]%
wq-first-edge-only|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\. as \$t \| \(\.depends_on // \.dependsOn // \.depends // \.blocked_by // \[\]\)\[\]%. as \$t | (.depends_on // .dependsOn // .depends // .blocked_by // [])[0:1][]%
wq-duplicate-arm-relabelled|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Qarm "no wave number used twice"\E%arm "no wave number reused"%
wq-closes-null-counted-bad|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Qselect(.closes != null and (.closes | type) != "array")\E%select(has("closes")) | select((.closes | type) != "array")%
wq-asks-container-noun-collapsed|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Qif type == "array" then "yes" else "no" end\E%"yes"%
wq-has-closes-null-uncounted|wave-queue-dag-audit.sh|wave-queue-dag-audit.test.sh|s%\Qselect(.closes != null)] | length\E%select(has("closes"))] | length%
unanimity-census-warns-always|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s/census_unreadable=\$\(grep[^)]*\)/census_unreadable=1/
lsa-total-ignores-retries|loop-state-audit.sh|loop-state-audit.test.sh|s/ \+ retry_dispatches \)\)"/ ))"/
lsa-ro-skipped-never-ships|loop-state-audit.sh|loop-state-audit.test.sh|s% or \(\$ro and \.status == "skipped"\)%%
lsa-ro-any-skipped-ships|loop-state-audit.sh|loop-state-audit.test.sh|s%\(\$ro and \.status == "skipped"\)%(.status == "skipped")%
lsa-ro-string-declares|loop-state-audit.sh|loop-state-audit.test.sh|s%select\(\.read_only == true\) \| \.wave%select(.read_only) | .wave%
lsa-ro-sha-ignores-declaration|loop-state-audit.sh|loop-state-audit.test.sh|s%select\(\(\.wave as \$w \| \$r \| index\(\$w\) != null\) != \(%select(false != (%
lsa-ro-sha-allowed-on-declared|loop-state-audit.sh|loop-state-audit.test.sh|s%select\(\(\.wave as \$w \| \$r \| index\(\$w\) != null\) != \(%select(((.wave as \$w | \$r | index(\$w) != null) | not) and (%
lsa-ro-late-accepted|loop-state-audit.sh|loop-state-audit.test.sh|s%if \$b == null then "late"%if \$b == null then "on-time"%
lsa-ro-late-arm-dropped|loop-state-audit.sh|loop-state-audit.test.sh|s%cmp_field "read_only declared late"%: "read_only declared late"%
lsa-ro-missing-journal-ok|loop-state-audit.sh|loop-state-audit.test.sh|s%\[ -e "\$DIR/wave-\$n\.jsonl" \] \|\| ro_late\+=\("\$n"\)%true%
lsa-ro-backfill-reason-unchecked|loop-state-audit.sh|loop-state-audit.test.sh|s%\n          and \(\(\.reason // ""\) \| type == "string" and length > 0\)%%
lsa-ro-backfill-date-unchecked|loop-state-audit.sh|loop-state-audit.test.sh|s%and test\("\^\[0-9\][^"]*"\)%and true%
lsa-ro-backfill-silent|loop-state-audit.sh|loop-state-audit.test.sh|s%notes\+=\("BACKFILLED read-only \$b"\)%:%
lsa-ro-backfill-not-accepted|loop-state-audit.sh|loop-state-audit.test.sh|s%backfilled\*\) ro=true;%backfilled*) ro=false;%
lsa-ro-torn-not-tracked|loop-state-audit.sh|loop-state-audit.test.sh|s%&& ro_unsettled=\$\(jq -c%&& true || ro_unsettled=\$(jq -c%
lsa-ro-torn-sha-counted|loop-state-audit.sh|loop-state-audit.test.sh|s%\n    \| select\(\(\.wave as \$w \| \$u \| index\(\$w\)\) == null\)%%
lsa-ro-torn-crew-counted|loop-state-audit.sh|loop-state-audit.test.sh|s%\$r \+ \$u \| index%\$r | index%
lsa-ro-torn-silent|loop-state-audit.sh|loop-state-audit.test.sh|s%notes\+=\("NOT EVALUABLE  read-only wave%true || notes+=("NOT EVALUABLE  read-only wave%
lsa-ro-date-type-unguarded|loop-state-audit.sh|loop-state-audit.test.sh|s%\(\.backfilled // ""\) \| type == "string" and test%(.backfilled // "") | test%
lsa-ro-claimed-not-unique|loop-state-audit.sh|loop-state-audit.test.sh|s%\| \.wave\] \| unique'%| .wave]'%
lsa-ro-backfilled-decl-on-time|loop-state-audit.sh|loop-state-audit.test.sh|s% and \(\$l \| has\("backfilled"\) \| not\)%%
lsa-ro-backfilled-decl-ignored|loop-state-audit.sh|loop-state-audit.test.sh|s% \+ \[\$l \| select\(\. != null and has\("backfilled"\)\) \| \.reason = \.backfill_reason\]%%
lsa-ro-backfill-reason-from-dispatch|loop-state-audit.sh|loop-state-audit.test.sh|s% \| \.reason = \.backfill_reason\]%]%
lsa-ro-crew-drops-every-norun|loop-state-audit.sh|loop-state-audit.test.sh|s%\(\.ran == false and \(\(\.wave as \$w \| \$r \+ \$u \| index\(\$w\)\) != null\)\) \| not%(.ran == false) | not%
lsa-ro-crew-zero-dropped|loop-state-audit.sh|loop-state-audit.test.sh|s%gates_last_crew=0\n%:\n%
lsa-answered-arm-off|loop-state-audit.sh|loop-state-audit.test.sh|s/has\("answered_questions"\)/has("zz")/
lsa-answered-uncounted|loop-state-audit.sh|loop-state-audit.test.sh|s/cmp_field "answered questions valid" "\$bad_count"/cmp_field "answered questions valid" "0"/
lsa-answered-not-array-ok|loop-state-audit.sh|loop-state-audit.test.sh|s/if \(\.answered_questions \| type\) != "array" then "is not an array"/if false then ""/
lsa-answered-question-unchecked|loop-state-audit.sh|loop-state-audit.test.sh|s/\(\.question \| type\) != "string" or/false and/
lsa-answered-answer-unchecked|loop-state-audit.sh|loop-state-audit.test.sh|s/\(\.answer \| type\) != "string" or/false and/
lsa-answered-date-shape-only|loop-state-audit.sh|loop-state-audit.test.sh|s/\n\s*or \(\.answered \| day\) != \.answered//
lsa-answered-outcome-open|loop-state-audit.sh|loop-state-audit.test.sh|s/IN\("new-ask", "dropped", "resolved"\)/true/
lsa-answered-ask-unchecked|loop-state-audit.sh|loop-state-audit.test.sh|s/elif \.outcome == "new-ask" and/elif false and/
lc-shipped-not-counted|loop-counters.sh|loop-counters.test.sh|s/waves_shipped"\) \+ 1/waves_shipped") + 0/
lc-since-crew-not-counted|loop-counters.sh|loop-counters.test.sh|s/waves_since_crew"\) \+ 1/waves_since_crew") + 0/
lc-files-not-summed|loop-counters.sh|loop-counters.test.sh|s/n\("cumulative_files_changed"\) \+ \$o\.files_changed/n("cumulative_files_changed")/
lc-crew-reset-off|loop-counters.sh|loop-counters.test.sh|s/then \.counters\.waves_since_crew = 0 \| \.counters\.cumulative_files_changed = 0 \| /then /
lc-last-crew-wave-dropped|loop-counters.sh|loop-counters.test.sh|s/ \| \.last_crew_wave = \$o\.wave//
lc-verdict-dropped|loop-counters.sh|loop-counters.test.sh|s/then \.counters\.last_review_verdict = \$o\.review_verdict else/then . else/
lc-total-not-counted|loop-counters.sh|loop-counters.test.sh|s/total_waves"\) \+ 1/total_waves") + 0/
lc-total-counts-direct-fix|loop-counters.sh|loop-counters.test.sh|s/IN\("queue","cleanup","corrective","retry"\)\) as/IN("queue","cleanup","corrective","retry","direct-fix")) as/
lc-corrective-not-counted|loop-counters.sh|loop-counters.test.sh|s/corrective_waves"\) \+ 1/corrective_waves") + 0/
lc-direct-fix-not-corrective|loop-counters.sh|loop-counters.test.sh|s/IN\("corrective","direct-fix"\)\) as/IN("corrective")) as/
lc-advance-reset-off|loop-counters.sh|loop-counters.test.sh|s/if \(\$o\.kind \| IN\("queue","cleanup"\)\) then/if false then/
lc-retry-resets-this-wave|loop-counters.sh|loop-counters.test.sh|s/if \(\$o\.kind \| IN\("queue","cleanup"\)\) then/if (\$o.kind | IN("queue","cleanup","retry")) then/
lc-cleanup-keeps-wave-correctives|loop-counters.sh|loop-counters.test.sh|s/if \(\$o\.kind \| IN\("queue","cleanup"\)\) then/if \$o.kind == "queue" then/
lc-cleanup-not-a-wave|loop-counters.sh|loop-counters.test.sh|s/IN\("queue","cleanup","corrective","retry"\)\) as/IN("queue","corrective","retry")) as/
lc-cleanup-not-marked|loop-counters.sh|loop-counters.test.sh|s/then \.counters\.cleanup_waves = n\("cleanup_waves"\) \+ 1 else/then . else/
lc-cleanup-empty-batch-dispatched|loop-counters.sh|loop-counters.test.sh|s/\$next == "cleanup" and \(\(\.cleanup_batch/false and ((.cleanup_batch/
lc-cleanup-rerun-dispatched|loop-counters.sh|loop-counters.test.sh|s/\$next == "cleanup" and at\("cleanup_waves"\) >= 1/false/
lc-counter-check-drops-cleanup|loop-counters.sh|loop-counters.test.sh|s/,"cleanup_waves"\)/)/
lc-scaffolding-ignores-gating|loop-counters.sh|loop-counters.test.sh|s/\$o\.gating == true and at\("scaffolding_only_correctives"\)/true and at("scaffolding_only_correctives")/
lc-crlf-not-stripped|loop-counters.sh|loop-counters.test.sh|s/\{ sub\(\/\\r\$\/, ""\) \}/{ }/
lc-this-wave-not-counted|loop-counters.sh|loop-counters.test.sh|s/correctives_this_wave"\) \+ 1/correctives_this_wave") + 0/
lc-no-progress-reset-off|loop-counters.sh|loop-counters.test.sh|s/if \$o\.net_new == true then/if false then/
lc-no-progress-not-counted|loop-counters.sh|loop-counters.test.sh|s/consecutive_no_progress"\) \+ 1/consecutive_no_progress") + 0/
lc-reopened-ignored|loop-counters.sh|loop-counters.test.sh|s/or \$o\.reopened == true\)/or false)/
lc-retries-not-counted|loop-counters.sh|loop-counters.test.sh|s/wave_retries"\) \+ 1/wave_retries") + 0/
lc-scaffolding-reset-off|loop-counters.sh|loop-counters.test.sh|s/if \$shipped and \$o\.touched_product == true then/if false then/
lc-scaffolding-not-counted|loop-counters.sh|loop-counters.test.sh|s/scaffolding_only_correctives"\) \+ 1/scaffolding_only_correctives") + 0/
lc-batched-not-derived|loop-counters.sh|loop-counters.test.sh|s/\| \.counters\.batched_findings = \(\(\.cleanup_batch \/\/ \[\]\) \| length\)/| ./
lc-per-wave-off-by-one|loop-counters.sh|loop-counters.test.sh|s/at\("correctives_this_wave"\) >= /at("correctives_this_wave") > /
lc-per-wave-ignores-gating|loop-counters.sh|loop-counters.test.sh|s/\$o\.gating == true and at\("correctives_this_wave"\)/true and at("correctives_this_wave")/
lc-corrective-ignores-gating|loop-counters.sh|loop-counters.test.sh|s/\$o\.gating == true and at\("corrective_waves"\)/true and at("corrective_waves")/
lc-total-gates-cleanup|loop-counters.sh|loop-counters.test.sh|s/IN\("queue","corrective","retry"\)\) and at/IN("queue","corrective","retry","cleanup")) and at/
lc-total-skips-corrective|loop-counters.sh|loop-counters.test.sh|s/IN\("queue","corrective","retry"\)\) and at/IN("queue","retry")) and at/
lc-open-read-for-every-kind|loop-counters.sh|loop-counters.test.sh|s/if \[ "\$NEXT" != corrective \] && \[ "\$NEXT" != retry \]; then/if true; then/
lc-open-final-unread|loop-counters.sh|loop-counters.test.sh|s/\[ "\$NEXT" != retry \]; then/[ "\$NEXT" != retry ] && [ "\$NEXT" != final ]; then/
lc-open-cleanup-unread|loop-counters.sh|loop-counters.test.sh|s/\[ "\$NEXT" != retry \]; then/[ "\$NEXT" != retry ] && [ "\$NEXT" != cleanup ]; then/
lc-open-earlier-entry-settles|loop-counters.sh|loop-counters.test.sh|s/select\(\.at > \$n and \.finding == \$cite\)/select(.finding == \$cite)/
lc-open-first-entry-wins|loop-counters.sh|loop-counters.test.sh|s/\] \| last \| \.disposition\)/] | first | .disposition)/
lc-open-open-token-settles|loop-counters.sh|loop-counters.test.sh|s/\QIN("cleared", "refuted", "waived", "dropped") | not)\E/IN("cleared", "refuted", "waived", "dropped", "open") | not)/
lc-open-unrun-recrew-settles|loop-counters.sh|loop-counters.test.sh|s/\Qselect(.pass == "re-crew" and .ran != false and\E/select(.pass == "re-crew" and/
lc-open-any-pass-settles|loop-counters.sh|loop-counters.test.sh|s/\Qselect(.pass == "re-crew" and .ran != false and\E/select(.ran != false and/
lc-open-gates-ignored|loop-counters.sh|loop-counters.test.sh|s/\Qselect(.kind == "crew" and .gates == true)\E/select(.kind == "crew")/
lc-open-kind-ignored|loop-counters.sh|loop-counters.test.sh|s/\Qselect(.kind == "crew" and .gates == true)\E/select(.gates == true)/
lc-open-torn-line-ignored|loop-counters.sh|loop-counters.test.sh|s/if \$torn then error/if false then error/
lc-open-blank-line-uncounted|loop-counters.sh|loop-counters.test.sh|s/\[inputs\] as \$raw/[inputs | select(length > 0)] as \$raw/
lc-open-missing-log-clears|loop-counters.sh|loop-counters.test.sh|s/elif \[ "\$\(jq -r '\.counters\.total_waves \/\/ 0' "\$STATE"\)" != 0 \]; then/elif false; then/
lc-open-missing-log-refuses|loop-counters.sh|loop-counters.test.sh|s/total_waves \/\/ 0' "\$STATE"\)" != 0 \]/total_waves \/\/ 0' "\$STATE")" != x ]/
lc-open-skip-outranks-stop|loop-counters.sh|loop-counters.test.sh|s/\[ "\$verdict" = STOP \] \|\| verdict="skip"/verdict="skip"/
lc-open-not-a-stop|loop-counters.sh|loop-counters.test.sh|s/  verdict="STOP"\ndone <<< "\$open"/  :\ndone <<< "\$open"/
lc-total-skips-retry|loop-counters.sh|loop-counters.test.sh|s/IN\("queue","corrective","retry"\)\) and at/IN("queue","corrective")) and at/
lc-retries-gate-any-dispatch|loop-counters.sh|loop-counters.test.sh|s/\$next == "retry" and at\("wave_retries"\)/true and at("wave_retries")/
lc-no-progress-never-retries|loop-counters.sh|loop-counters.test.sh|s/consecutive_no_progress\)  retry_or_stop "[^"]*";;/consecutive_no_progress)  action="STOP + escalate: retry spent, still thrashing"; verdict="STOP";;/
lc-no-progress-retry-unbounded|loop-counters.sh|loop-counters.test.sh|s/consecutive_no_progress\)  retry_or_stop "[^"]*";;/consecutive_no_progress)  action="rethink: one 2b-retry on the next ranked alternate, then STOP"; verdict="rethink";;/
lc-next-kind-unchecked|loop-counters.sh|loop-counters.test.sh|s/''\|queue\|corrective\|retry\|cleanup\|final\) ;;/*) ;;/
lc-next-outcome-not-exclusive|loop-counters.sh|loop-counters.test.sh|s/if \[ -n "\$OUTCOME" \] && \[ -n "\$NEXT" \]; then/if false; then/
lc-next-rails-failure-ignored|loop-counters.sh|loop-counters.test.sh|s/ \|\| refuse "could not evaluate the dispatch rails"/ || true/
lc-spec-thrash-wording|skills/loop-de-looper/SKILL.md|loop-counters.test.sh|s/then STOP \+ escalate: retry spent, still thrashing/then STOP + escalate: retry spent, still looping/
lc-total-off-by-one|loop-counters.sh|loop-counters.test.sh|s/at\("total_waves"\) >= /at("total_waves") > /
lc-corrective-off-by-one|loop-counters.sh|loop-counters.test.sh|s/at\("corrective_waves"\) >= /at("corrective_waves") > /
lc-no-progress-off-by-one|loop-counters.sh|loop-counters.test.sh|s/at\("consecutive_no_progress"\) >= /at("consecutive_no_progress") > /
lc-retries-off-by-one|loop-counters.sh|loop-counters.test.sh|s/at\("wave_retries"\) >= /at("wave_retries") > /
lc-scaffolding-off-by-one|loop-counters.sh|loop-counters.test.sh|s/at\("scaffolding_only_correctives"\) >= /at("scaffolding_only_correctives") > /
lc-rethink-outranks-stop|loop-counters.sh|loop-counters.test.sh|s/\[ "\$verdict" = "STOP" \] \|\| verdict="rethink"/verdict="rethink"/
lc-tripped-exits-zero|loop-counters.sh|loop-counters.test.sh|s/\[ "\$verdict" = "clear" \]/true/
lc-budget-line-ignored|loop-counters.sh|loop-counters.test.sh|s%in_loop && /\^- budget:/%in_loop && /^- zzz:/%
lc-budget-any-section|loop-counters.sh|loop-counters.test.sh|s%in_loop = \(\$0 ~ /\^## Loop de Looper\[\[:space:\]\]\*\$/\)%in_loop = 1%
lc-budget-key-crossed|loop-counters.sh|loop-counters.test.sh|s/max-waves\)( +)L_TOTAL=/max-waves)$1L_CORRECTIVE=/
lc-repo-claude-md-unread|loop-counters.sh|loop-counters.test.sh|s/\[ -n "\$top" \] && \[ -e "\$top\/CLAUDE\.md" \] && CLAUDE_MD="\$top\/CLAUDE\.md"/:/
lc-outcome-validation-off|loop-counters.sh|loop-counters.test.sh|s/\[ -z "\$problems" \] \|\| refuse/true || refuse/
lc-write-in-place|loop-counters.sh|loop-counters.test.sh|s/"\$STATE" > "\$tmp" 2>/"\$STATE" > "\$STATE" 2>/
lc-tmp-trap-off|loop-counters.sh|loop-counters.test.sh|s/trap 'rm -f "\$tmp"' EXIT/:/
lc-retry-spent-ignored|loop-counters.sh|loop-counters.test.sh|s/if \[ "\$wave_retried" -ge 1 \]; then/if false; then/
lc-wave-retry-not-counted|loop-counters.sh|loop-counters.test.sh|s/ \| \.counters\.retries_this_wave = n\("retries_this_wave"\) \+ 1//
lc-wave-retry-reset-off|loop-counters.sh|loop-counters.test.sh|s/ \| \.counters\.retries_this_wave = 0//
lc-counter-check-off|loop-counters.sh|loop-counters.test.sh|s/\[ -z "\$not_counts" \] \|\| refuse/true || refuse/
lc-cleanup-batch-shape-unchecked|loop-counters.sh|loop-counters.test.sh|s/\n       and \(\(\.cleanup_batch \/\/ \[\]\) \| type == "array"\)//
lc-counter-check-drops-retries|loop-counters.sh|loop-counters.test.sh|s/"wave_retries","retries_this_wave"/"retries_this_wave"/
lc-rails-failure-ignored|loop-counters.sh|loop-counters.test.sh|s/ \|\| refuse "could not evaluate the governor rails/ || true "could not evaluate the governor rails/
lc-fence-skip-off|loop-counters.sh|loop-counters.test.sh|s/ && run\(t, c\) >= 3\) \{/ \&\& run(t, c) >= 99) {/
lc-fence-closes-on-any-run|loop-counters.sh|loop-counters.test.sh|s/if \(c == fence_c && run\(t, c\) >= fence_n && /if (c == fence_c \&\& /
lc-second-budget-ignored|loop-counters.sh|loop-counters.test.sh|s/\| grep -c \.\)" -gt 1 \]/| grep -c .)" -gt 99 ]/
lc-zero-budget-accepted|loop-counters.sh|loop-counters.test.sh|s/\[ "\$val" -gt 0 \] \|\| refuse/true || refuse/
lc-spec-ceiling-wording|skills/loop-de-looper/SKILL.md|loop-counters.test.sh|s/dispatched waves reached the ceiling/queue + corrective waves reached the ceiling/
reap-ancestry-dead|custodian-reap.sh|custodian-reap.test.sh|s/grep -qxF -- "\$branch"; then/false; then/
reap-ancestry-without-record|custodian-reap.sh|custodian-reap.test.sh|s/\*\) tip_note="kept \(merged tip, no recorded commit\)";;/*) ancestry=1;;/
reap-record-off-default-counts|custodian-reap.sh|custodian-reap.test.sh|s/elif on_default "\$recorded"; then/elif true; then/
reap-ro-rule-off|custodian-reap.sh|custodian-reap.test.sh|s/0\) read_only_run=1; backfilled=\$ro;;/0) ;;/
reap-ro-audit-skipped|custodian-reap.sh|custodian-reap.test.sh|s/audit=\$\(bash "\$AUDIT" --repo "\$REPO_ROOT" --dir "\$1" 2>\/dev\/null\)/audit=""/
reap-ro-unfinished-accepted|custodian-reap.sh|custodian-reap.test.sh|s/all\(\.queue\[\]; \.status == "shipped"\)/true/
reap-ro-cleanup-ignored|custodian-reap.sh|custodian-reap.test.sh|s/\(\.cleanup_batch \/\/ \[\]\) != \[\]/false/
reap-ro-cleanup-wave-ignored|custodian-reap.sh|custodian-reap.test.sh|s/ and \(\.counters\.cleanup_waves \/\/ 0\) < 1//
reap-ro-questions-ignored|custodian-reap.sh|custodian-reap.test.sh|s/\(\.open_questions \/\/ \[\]\) != \[\]/false/
reap-ro-pause-ignored|custodian-reap.sh|custodian-reap.test.sh|s/\.usage\.paused == true/false/
reap-ro-final-crew-ignored|custodian-reap.sh|custodian-reap.test.sh|s/select\(\.kind == "crew" and \.pass == "final"\)/true/
reap-ro-gating-ignored|custodian-reap.sh|custodian-reap.test.sh|s/bash "\$COUNTERS" --state/true --state/
reap-ro-held-reaped|custodian-reap.sh|custodian-reap.test.sh|s/return 2; fi/return 0; fi/
reap-ro-backfill-unreported|custodian-reap.sh|custodian-reap.test.sh|s/\[ "\$backfilled" = 0 \] \|\| reason=/true || reason=/
reap-relative-root-kept|custodian-reap.sh|custodian-reap.test.sh|s/abs_root=\$\(cd "\$REPO_ROOT" 2>\/dev\/null && pwd\) && REPO_ROOT=\$abs_root/:/
reap-unreadable-run-state-ignored|custodian-reap.sh|custodian-reap.test.sh|s/("\$1\/run-state.json" 2>\/dev\/null) \|\| return 1/$1 || true/
reap-unterminated-line-uncounted|custodian-reap.sh|custodian-reap.test.sh|s/\Q|| echo; }; }\E/|| true; }; }/
history-unterminated-line-uncounted|custodian-history.sh|custodian-guardrails.test.sh|s/\Q|| echo; }; }\E/|| true; }; }/
reap-default-heads-prefix-kept|custodian-reap.sh|custodian-reap.test.sh|s/DEFAULT=\$\{DEFAULT_REF#refs\/heads\/\}/DEFAULT=\$DEFAULT_REF/
reap-default-head-accepted|custodian-reap.sh|custodian-reap.test.sh|s/  head\|@\) echo/  NOMATCHZZZ) echo/; s/grep -qxF -e "\$given"/true || grep -qxF -e "$given"/
reap-default-case-blind|custodian-reap.sh|custodian-reap.test.sh|s/grep -qxF -e "\$given"/grep -qixF -e "$given"/
reap-default-guesses-main|custodian-reap.sh|custodian-reap.test.sh|s/\[ -n "\$DEFAULT" \] \|\| \{ echo "origin\/HEAD is unset/[ -n "$DEFAULT" ] || DEFAULT=main; true || { echo "origin\/HEAD is unset/
reap-default-auto-uses-local|custodian-reap.sh|custodian-reap.test.sh|s/    DEFAULT=\$origin_head/    DEFAULT=\$\{origin_head#refs\/remotes\/origin\/\}/
reap-default-auto-resplits-origin|custodian-reap.sh|custodian-reap.test.sh|s/case "\$origin_head" in refs\/remotes\/origin\/\?\*\) remote=origin;; esac/:/
reap-default-origin-assumed|custodian-reap.sh|custodian-reap.test.sh|s/case "\$origin_head" in refs\/remotes\/origin\/\?\*\) remote=origin;; esac/remote=origin/; s/\[ "\$DEFAULT_REF" = "refs\/heads\/\$DEFAULT" \] \|\|/true ||/
reap-default-ambiguous-remote-accepted|custodian-reap.sh|custodian-reap.test.sh|s/\[ "\$\(printf '%s\\n' "\$remote" \| wc -l\)" -eq 1 \]/true/; s/\[ "\$DEFAULT_REF" = "refs\/heads\/\$DEFAULT" \] \|\|/true ||/
reap-default-slashed-remote-first-slash|custodian-reap.sh|custodian-reap.test.sh|s/remotes\/"\$remote"\/\};;/remotes\/}; DEFAULT=\$\{DEFAULT#*\/};;/
reap-default-unknown-remote-accepted|custodian-reap.sh|custodian-reap.test.sh|s/\[ -n "\$remote" \] \|\| \{ echo "--default \$DEFAULT names no configured remote" >&2; exit 2; \}/remote=\$\{DEFAULT_REF#refs\/remotes\/\}; remote=\$\{remote%%\/*\}/
reap-merged-behind-dead|custodian-reap.sh|custodian-reap.test.sh|s/behind=\$\(merged_behind "\$merged_raw" "\$tip"\) && \[ -n "\$behind" \]/false/
reap-merged-behind-any-tip|custodian-reap.sh|custodian-reap.test.sh|s/git -C "\$REPO_ROOT" merge-base --is-ancestor "\$oid" "\$2" 2>\/dev\/null && found/found/
reap-newline-split-unguarded|custodian-reap.sh|custodian-reap.test.sh|s/-print0 2>\/dev\/null/-print 2>\/dev\/null | tr "\\n" "\\0"/; s/case "\$dir" in "\$loops"\/\?\*\) ;; \*\) continue ;; esac/:/
reap-dot-dir-not-skipped|custodian-reap.sh|custodian-reap.test.sh|s/if ! git check-ref-format "refs\/heads\/\$branch"; then/if false; then/
reap-pr-tip-ignored|custodian-reap.sh|custodian-reap.test.sh|s/select\(\$tip == "" or \.headRefOid == \$tip\)/select(true)/
reap-pr-base-ignored|custodian-reap.sh|custodian-reap.test.sh|s/select\(\$state != "merged" or \.baseRefName == \$base\)/select(true)/
reap-pr-numberless-counted|custodian-reap.sh|custodian-reap.test.sh|s/map\(select\(\.number != null\) \| /map(/
reap-skipped-subdir-unnested|custodian-reap.sh|custodian-reap.test.sh|s/for other in "\$\{file_dirs\[\@\]\}"; do/for other in "\$\{branch_dirs[\@]}"; do/
reap-deleted-branch-pr-ignored|custodian-reap.sh|custodian-reap.test.sh|s/select\(\$tip == "" or \.headRefOid == \$tip\)/select(.headRefOid == \$tip)/
reap-merged-pr-dead|custodian-reap.sh|custodian-reap.test.sh|s/elif \[ "\$gh_ok" -eq 1 \] && \[ -n "\$merged_pr" \]; then/elif false; then/
reap-open-pr-ignored|custodian-reap.sh|custodian-reap.test.sh|s/if \[ "\$gh_ok" -eq 1 \] && \[ -n "\$open" \]; then/if false; then/
reap-unmerged-reaped|custodian-reap.sh|custodian-reap.test.sh|s/reason="kept \(unmerged\)"/verdict=reap; reason="kept (unmerged)"/
reap-gh-absent-guessed|custodian-reap.sh|custodian-reap.test.sh|s/reason="kept \(merge unverifiable/verdict=reap; reason="kept (merge unverifiable/
reap-ingest-guard-off|custodian-reap.sh|custodian-reap.test.sh|s/!\(\$0 in seen\)/0/
reap-guard-cite-only|custodian-reap.sh|custodian-reap.test.sh|s/\] \| tojson\)/] | tojson | "")/g
reap-guard-summary-fields-only|custodian-reap.sh|custodian-reap.test.sh|s/ \(\.blockers \/\/ 0\), \(\.ran \/\/ null\), \(\.task_tool_available \/\/ null\),//g; s/, \(if has\("verified_by"\) then \[\.verified_by\] else null end\), \(if has\("outcome"\) then \[\.outcome\] else null end\)//g
reap-guard-drops-wave|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-kind|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-agent|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-verdict|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .agent, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-blockers|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .agent, .verdict, (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-ran|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .agent, .verdict, (.blockers // 0), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-tta|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-summary|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-verified-by|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("outcome") then [.outcome] else null end)]}g
reap-guard-drops-outcome|custodian-reap.sh|custodian-reap.test.sh|s{\Q[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end), (if has("outcome") then [.outcome] else null end)]\E}{[.wave, .kind, .agent, .verdict, (.blockers // 0), (.ran // null), (.task_tool_available // null), (.summary // ""), (if has("verified_by") then [.verified_by] else null end)]}g
reap-unreadable-gates-reaps|custodian-reap.sh|custodian-reap.test.sh|s/\Q|| missing=unreadable\E/|| missing=0/
reap-tmp-clear-dead|custodian-reap.sh|custodian-reap.test.sh|s/if \[ -e "\$dir\/run-state.json.tmp" \]; then/if false; then/
reap-plan-mode-deletes|custodian-reap.sh|custodian-reap.test.sh|s/\[ "\$APPLY" -eq 1 \] \|\| continue/true || continue/
reap-apply-deletes|custodian-reap.sh|custodian-reap.test.sh|s/! mv -- "\$dir" "\$dest"/! rm -rf -- "$dir"/
reap-archive-overwrites|custodian-reap.sh|custodian-reap.test.sh|s/while \[ -e "\$dest" \] \|\| \[ -L "\$dest" \]; do/while false; do/
reap-archive-enumerated|custodian-reap.sh|custodian-reap.test.sh|s/-type d -name \.archive -prune -o //
history-ingests-archive|custodian-history.sh|custodian-reap.test.sh|s/-type d -name \.archive -prune -o //
history-false-ran-nulled|custodian-history.sh|custodian-guardrails.test.sh|s/ran: \.ran,/ran: (.ran \/\/ null),/
history-false-tta-nulled|custodian-history.sh|custodian-reap.test.sh|s/task_tool_available: \.task_tool_available,/task_tool_available: (.task_tool_available \/\/ null),/
reap-guard-splits-false-null|custodian-reap.sh|custodian-reap.test.sh|s{\Q(.ran // null), (.task_tool_available // null)\E}{.ran, .task_tool_available}g
history-archive-unwalked|custodian-history.sh|custodian-guardrails.test.sh|s/\[ "\$include_archive" -eq 1 \] \|\| continue/continue/
history-strips-any-suffix|custodian-history.sh|custodian-guardrails.test.sh|s/\[ -d "\$\{1%\.\*\}" \]/true/
history-key-cite-only|custodian-history.sh|custodian-history.test.sh|s/select\(\$cur\[\.cite\] != exact_key\)/select(\$cur[.cite] == null)/
history-key-cite-only-blocks-reap|custodian-history.sh|custodian-reap.test.sh|s/select\(\$cur\[\.cite\] != exact_key\)/select(\$cur[.cite] == null)/
history-changed-unreported|custodian-history.sh|custodian-history.test.sh|s/\Qthen "CHANGED \E/then "VANISHED /
history-vanished-unreported|custodian-history.sh|custodian-history.test.sh|s/\Q else "VANISHED \(.cite)" end\E/ else empty end/
history-changed-test-inverted|custodian-history.sh|custodian-history.test.sh|s/\+ \$now\[\.cite\]\] \| not\)/+ \$now[.cite]])/
history-reports-shifted|custodian-history.sh|custodian-history.test.sh|s/select\(\$kept\[log_path \+ "\\t" \+ exact_key\] \| not\)/select(\$now[.cite] != exact_key)/
history-reports-unchanged|custodian-history.sh|custodian-history.test.sh|s/select\(\$kept\[log_path \+ "\\t" \+ exact_key\] \| not\)/select(true)/
history-reports-unwalked|custodian-history.sh|custodian-history.test.sh|s/map\(select\(\$files\[log_path\] \/\/ false\)\)/map(.)/
history-reports-superseded|custodian-history.sh|custodian-history.test.sh|s/\(\$idx \| current \| map\(select/(\$idx | map(select/
history-index-overwritten|custodian-history.sh|custodian-history.test.sh|s/cat "\$new" >> "\$INDEX"/cat "\$new" > "\$INDEX"/
history-summary-counts-dropped|custodian-history.sh|custodian-history.test.sh|s/\$changed changed, \$vanished vanished/0 changed, 0 vanished/
history-query-by-cite|custodian-history.sh|custodian-history.test.sh|s/\[ \[inputs\] \| distinct\[\]/[ [inputs] | current[]/
history-temp-leak|custodian-history.sh|custodian-history.test.sh|s/  trap 'rm -f "\$\{cand:-\}"[^\n]*EXIT\n//
index-current-keeps-oldest|custodian-index.jq|custodian-history.test.sh|s/\.\[\$r\.cite \| tostring\] = \$r/.[\$r.cite | tostring] \/\/= \$r/
index-distinct-by-cite|custodian-index.jq|custodian-history.test.sh|s/\[\$r\.repo, \(\$r \| log_path\), \(\$r \| exact_key\)\]/[\$r.cite]/
index-distinct-drops-content|custodian-index.jq|custodian-history.test.sh|s/\[\$r\.repo, \(\$r \| log_path\), \(\$r \| exact_key\)\]/[\$r.repo, (\$r | log_path)]/
index-distinct-drops-path|custodian-index.jq|custodian-history.test.sh|s/\[\$r\.repo, \(\$r \| log_path\), \(\$r \| exact_key\)\]/[\$r.repo, (\$r | exact_key)]/
index-exact-key-folds-false|custodian-index.jq|custodian-history.test.sh|s/\Q.ran, .task_tool_available,\E/(.ran \/\/ null), (.task_tool_available \/\/ null),/
index-key-drops-wave|custodian-index.jq|custodian-reap.test.sh|s/\Q[.wave, .kind,\E/[.kind,/
index-key-drops-summary|custodian-index.jq|custodian-history.test.sh|s{\Q .summary,\E}{}
index-key-drops-dispositions|custodian-index.jq|custodian-history.test.sh|s/\Q + [.dispositions | select(. != null)]\E//
index-key-drops-dispositions-blocks-reap|custodian-index.jq|custodian-reap.test.sh|s/\Q + [.dispositions | select(. != null)]\E//
history-projection-drops-dispositions|custodian-history.sh|custodian-history.test.sh|s/\n\s*\+ \(if \.dispositions != null then \{dispositions\} else \{\} end\)//
reap-guard-drops-dispositions|custodian-reap.sh|custodian-reap.test.sh|s/\Q + [.dispositions | select(. != null)]\E//g
index-key-drops-gating|custodian-index.jq|custodian-history.test.sh|s/\Q + [{gates, gated_by, contract_ref} | with_entries(select(.value != null)) | select(. != {})]\E//
history-projection-drops-contract-ref|custodian-history.sh|custodian-history.test.sh|s/\n\s*\+ \(if \.contract_ref != null then \{contract_ref\} else \{\} end\)//
history-projection-drops-gated-by|custodian-history.sh|custodian-history.test.sh|s/\n\s*\+ \(if \.gated_by != null then \{gated_by\} else \{\} end\)//
history-projection-keeps-gates-false|custodian-history.sh|custodian-history.test.sh|s/\Q(if .gates == true then {gates}\E/(if .gates != null then {gates}/
reap-guard-drops-gating|custodian-reap.sh|custodian-reap.test.sh|s/\Q + [{gates: (if .gates == true then true else null end), gated_by, contract_ref} | with_entries(select(.value != null)) | select(. != {})]\E//g
reap-guard-keeps-gates-false|custodian-reap.sh|custodian-reap.test.sh|s/\Q{gates: (if .gates == true then true else null end),\E/{gates,/g
reap-guard-dispositions-null-differs|custodian-reap.sh|custodian-reap.test.sh|s/\Q[.dispositions | select(. != null)]\E/(if has("dispositions") then [[.dispositions]] else [] end)/g
guardrails-counts-by-cite|custodian-guardrails.sh|custodian-history.test.sh|s/ \| distinct\) as \$rows/ | current) as \$rows/
replay-counts-by-cite|scripts/correction-gates/format-scope/replay.sh|correction-gates/format-scope/gate.test.sh|s/ \| distinct\) as \$rows/ | current) as \$rows/
history-mismatch-exits-nonzero|custodian-history.sh|custodian-history.test.sh|s/\[ -z "\$report" \] \|\| printf '%s\\n' "\$report"/[ -z "\$report" ]/
guardrails-audits-archive|custodian-guardrails.sh|custodian-guardrails.test.sh|s{\Q | select((.cite // "") | tostring | contains("/local/loops/.archive/") | not)\E}{}
unanimity-audits-archive|loop-unanimity-audit.sh|loop-unanimity-audit.test.sh|s{\Q| select((.cite // "") | tostring | contains("/local/loops/.archive/") | not)\E}{}
format-scope-replay-audits-archive|scripts/correction-gates/format-scope/replay.sh|correction-gates/format-scope/gate.test.sh|s{\Q| select((.cite // "") | tostring | contains("/local/loops/.archive/") | not)\E}{}
reap-default-guard-off|custodian-reap.sh|custodian-reap.test.sh|s/if \[ "\$branch" = "\$DEFAULT" \]; then/if false; then/
reap-nested-guard-off|custodian-reap.sh|custodian-reap.test.sh|s/elif \[ -n "\$nested" \]; then/elif false; then/
reap-delete-failure-uncounted|custodian-reap.sh|custodian-reap.test.sh|s/>&2; failed=\$\(\(failed \+ 1\)\); continue/>&2; continue/
reap-contained-pr-dead|custodian-reap.sh|custodian-reap.test.sh|s/merged_containing "\$merged_raw" "\$tip" && \[ -n "\$contained_prs" \]/false/
reap-tip-on-default-contained|custodian-reap.sh|custodian-reap.test.sh|s/ && \[ -z "\$tip_note" \] && merged_containing/ \&\& merged_containing/
reap-compare-identical-refused|custodian-reap.sh|custodian-reap.test.sh|s/\Q      ahead|identical)\E/      ahead)/
reap-bad-head-compared|custodian-reap.sh|custodian-reap.test.sh|s/\Qif [[ ! "\E\$\Qoid" =~ ^[0-9a-f]{40}\E\$\Q ]]; then\E/if false; then/
reap-bad-head-reason-dead|custodian-reap.sh|custodian-reap.test.sh|s/elif \[ -n "\$badhead_prs" \]; then/elif false; then/
reap-compare-ahead-refused|custodian-reap.sh|custodian-reap.test.sh|s/\Q      ahead|identical)\E/      identical)/
reap-compare-diverged-contained|custodian-reap.sh|custodian-reap.test.sh|s/\Q      behind|diverged) ;;\E/      behind) ;;\n      diverged) contained_prs=\$n;;/
reap-compare-failure-contained|custodian-reap.sh|custodian-reap.test.sh|s/\*\) unverified_prs="\$unverified_prs\$\{unverified_prs:\+,\}\$n";;/*) contained_prs=\$n;;/
reap-local-head-ignored|custodian-reap.sh|custodian-reap.test.sh|s/if git -C "\$REPO_ROOT" cat-file -e "\$oid\^\{commit\}" 2>\/dev\/null; then/if false; then/
reap-unverified-reason-dead|custodian-reap.sh|custodian-reap.test.sh|s/elif \[ -n "\$unverified_prs" \]; then/elif false; then/
backup-copy-failure-ignored|custodian-backup.sh|custodian-backup.test.sh|s/\|\| \{ echo "copy failed: \$original" >&2; failed=\$\(\(failed \+ 1\)\); \}/|| true/
backup-manifest-despite-partial|custodian-backup.sh|custodian-backup.test.sh|s/if \[ "\$failed" -gt 0 \]; then/if false; then/
backup-seq-fixed|custodian-backup.sh|custodian-backup.test.sh|s/seq=\$\(\( \$\{seq:-0\} \+ 1 \)\)/seq=1/
backup-tags-first-only|custodian-backup.sh|custodian-backup.test.sh|s/\Qtags: (map(.tag) | unique)\E/tags: [.[0].tag]/
undo-picks-oldest|custodian-backup.sh|custodian-backup.test.sh|s/\Q-k2,2n | tail -1)\E/-k2,2n | head -1)/
undo-always-restores|custodian-backup.sh|custodian-backup.test.sh|s/if same "\$bdir\/\$backup" "\$original"; then/if false; then/
undo-other-issue-restored|custodian-backup.sh|custodian-backup.test.sh|s/\[ "\$newest" = "\$issue" \] \|\| die/true || die/
snapshot-zero-files-refused|custodian-backup.sh|custodian-backup.test.sh|s/(\n  \[\[ "\$day" =~ [^\n]*\n)/$1  [ -n "\$pairs" ] || die "nothing to snapshot"\n/
undo-empty-manifest-refused|custodian-backup.sh|custodian-backup.test.sh|s/\Q(.entries | type == "array")\E\n/(.entries | type == "array") and (.entries | length > 0)\n/
snapshot-dir-before-manifest|custodian-backup.sh|custodian-backup.test.sh|s/(  manifest=\$\(printf .*?\|\| die "cannot build manifest"\n)(  mkdir "\$bdir" \|\| die "cannot create \$bdir"\n)/$2$1/s
snapshot-odd-path-accepted|custodian-backup.sh|custodian-backup.test.sh|s/case "\$1\$f" in/case "" in/
snapshot-follows-link|custodian-backup.sh|custodian-backup.test.sh|s/cp -P -p "\$original"/cp -p "\$original"/
undo-link-compared-by-content|custodian-backup.sh|custodian-backup.test.sh|s/if \[ -L "\$1" \] \|\| \[ -L "\$2" \]; then/if false; then/
undo-restore-follows-link|custodian-backup.sh|custodian-backup.test.sh|s/cp -P -p "\$bdir\/\$backup" "\$tmp"/cp -p "\$bdir\/\$backup" "\$tmp"/
undo-incomplete-not-refused|custodian-backup.sh|custodian-backup.test.sh|s/\[ -s "\$manifest" \] \|\| die "newest snapshot is incomplete[^"]*"/true/
undo-shape-check-off|custodian-backup.sh|custodian-backup.test.sh|s/\Qjq -e '(.entries | type == "array")\E/jq -e 'true or (.entries | type == "array")/
undo-preflight-off|custodian-backup.sh|custodian-backup.test.sh|s/\[ -f "\$bdir\/\$backup" \] \|\| die/true || die/
undo-follows-dir-link|custodian-backup.sh|custodian-backup.test.sh|s/\[ ! -L "\$original" \] \|\| rm -f -- "\$original"/true/
undo-moves-into-real-dir|custodian-backup.sh|custodian-backup.test.sh|s/\{ \[ -L "\$original" \] \|\| \[ ! -d "\$original" \]; \}/true/
undo-follows-parent-link|custodian-backup.sh|custodian-backup.test.sh|s/if ! parent_unmoved "\$original"; then/if false; then/
undo-deletes-backup|custodian-backup.sh|custodian-backup.test.sh|s/(\n  \[ "\$failed" -eq 0 \] \|\| exit 1\n\})/\n  rm -rf "\$bdir"$1/
reap-repo-env-beats-flag|custodian-reap.sh|custodian-reap.test.sh|s/REPO_ROOT="\$\{REPO_FLAG:-\$\{REPO_ROOT:-/REPO_ROOT="\${REPO_ROOT:-\${REPO_FLAG:-/
lint-char-len-counts-bytes|custodian-skill-lint.sh|custodian-skill-lint.test.sh|s/char_len\(\) \{ printf '%s' "\$1" \| LC_ALL=C tr -d '[^']*' \| wc -c \| tr -d ' '; \}/char_len() { printf '%s' "\${#1}"; }/
lint-desc-len-off-by-one|custodian-skill-lint.sh|custodian-skill-lint.test.sh|s/\[ "\$desc_len" -le "\$DESC_MAX" \]/[ "\$desc_len" -lt "\$DESC_MAX" ]/
lint-desc-msg-reports-bytes|custodian-skill-lint.sh|custodian-skill-lint.test.sh|s/description is \$desc_len chars/description is \${#desc} chars/
lint-disc-tokens-bytes|custodian-skill-lint.sh|custodian-skill-lint.test.sh|s/est_str_tokens\(\) \{ echo \$\(\( \$\(char_len "\$1"\) \/ 4 \)\); \}/est_str_tokens() { echo \$(( \${#1} \/ 4 )); }/
lint-name-len-bytes|custodian-skill-lint.sh|custodian-skill-lint.test.sh|s/\[ "\$name_len" -le/[ "\${#name}" -le/
lint-compat-len-bytes|custodian-skill-lint.sh|custodian-skill-lint.test.sh|s/\[ "\$compat_len" -le/[ "\${#compat}" -le/
lsa-repo-env-beats-flag|loop-state-audit.sh|loop-state-audit.test.sh|s/REPO_ROOT="\$\{REPO_FLAG:-\$\{REPO_ROOT:-/REPO_ROOT="\${REPO_ROOT:-\${REPO_FLAG:-/
cite-gone-preferred-roots-only|custodian-cite-check.sh|custodian-cite-check.test.sh|s/every_root "\$\{roots\[/printf '%s\\n' "\${roots[/
cite-gone-errored-root-uncounted|custodian-cite-check.sh|custodian-cite-check.test.sh|s/\[ "\$note" = errored \] && errored=1/:/
cite-empty-repo-set-unguarded|custodian-cite-check.sh|custodian-cite-check.test.sh|s/\|\| \{ echo "no git repos under/|| true || { echo "no git repos under/
cite-outside-root-resolves|custodian-cite-check.sh|custodian-cite-check.test.sh|s/\[ -n "\$r" \] \|\| \{ emit UNRESOLVED/[ -n "\$r" ] || [ -e "\$abs" ] || { emit UNRESOLVED/
cite-route-extracted|custodian-cite-check.sh|custodian-cite-check.test.sh|s/\Q && seg[2] in top\E//
cite-absolute-one-letter-placeholder|custodian-cite-check.sh|custodian-cite-check.test.sh|s/\Q(t !~\E/(t ~/
cite-ignored-list-as-arg|custodian-cite-check.sh|custodian-cite-check.test.sh|s/grep -vxF -f <\(printf '%s\\n' "\$ignored"\)/grep -vxF -e "\$ignored"/
exp-duplicate-unguarded|custodian-experiments.sh|custodian-experiments.test.sh|s/die "already recorded: #\$issue \$item"/:/
exp-verdict-unchecked|custodian-experiments.sh|custodian-experiments.test.sh|s/\|\| die "--verdict must be one of: \$VERDICTS"//
exp-list-unfiltered|custodian-experiments.sh|custodian-experiments.test.sh|s/select\(\$i == "" or/select(true or/
exp-status-unrecorded-accepted|custodian-experiments.sh|custodian-experiments.test.sh|s/is_recorded "\$issue" "\$item" \|\| die "not recorded: #\$issue \$item"/true/
exp-status-oldest-wins|custodian-experiments.sh|custodian-experiments.test.sh|s/\Qvalue: .[-1]}\E/value: .[0]}/
exp-status-ignored-by-list|custodian-experiments.sh|custodian-experiments.test.sh|s/\| \$newest\["[^"]*"\] as \$s/| null as \$s/
exp-status-listed-as-record|custodian-experiments.sh|custodian-experiments.test.sh|s/\Q| .[] | select(.type != "status")\E/| .[] | select(true)/
exp-status-key-drops-issue|custodian-experiments.sh|custodian-experiments.test.sh|s/\Qgroup_by([.issue, .item])\E\n(\s+\| map\(\{key: )"[^"]*"/group_by(.item)\n$1"\\(.[0].item)"/
outcome-arm-accepts-any|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q| IN("refute", "batch", "promote") | not)\E/| IN("refute", "batch", "promote"))/
outcome-arm-drops-batch|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q"refute", "batch", "promote"\E/"refute", "promote"/
outcome-arm-strings-only|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q.outcome != null and\E/(.outcome | type) == "string" and/
outcome-arm-no-truncation|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\$v\[0:57\] \+ "\.\.\."/\$v/
outcome-arm-flags-as-skip|loop-finding-audit.sh|loop-finding-audit.test.sh|s/flag "\$bad_outcome/skip "\$bad_outcome/
outcome-arm-uncounted|loop-finding-audit.sh|loop-finding-audit.test.sh|s/(# arm 7:[^\n]*\n)checked=\$\(\(checked \+ 1\)\)/$1:/
disp-arm-drops-dropped|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q"waived", "dropped", "open")\E/"waived", "open")/
disp-arm-token-check-off|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q(.disposition | IN("cleared", "refuted", "waived", "dropped", "open") | not)\E/false/
disp-arm-any-finding|loop-finding-audit.sh|loop-finding-audit.test.sh|s/ or \(\.finding \| test\("\^gates[^)]*\) \| not\)//
disp-arm-line-zero|loop-finding-audit.sh|loop-finding-audit.test.sh|s/jsonl:\[1-9\]\[0-9\]\*/jsonl:[0-9][0-9]*/
disp-arm-no-type-guard|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q(.finding | type) != "string" or \E//
disp-arm-no-object-guard|loop-finding-audit.sh|loop-finding-audit.test.sh|s/if type != "object" then "is not an object"\s+elif/if/
disp-arm-allows-empty|loop-finding-audit.sh|loop-finding-audit.test.sh|s/ or \(\$d \| length\) == 0//
disp-arm-every-line|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Qselect(.pass == "re-crew" and .ran != false)\E/select(.ran != false)/
disp-arm-unrun-owes|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q.pass == "re-crew" and .ran != false\E/.pass == "re-crew"/
disp-arm-every-entry|loop-finding-audit.sh|loop-finding-audit.test.sh|s{\Q| first // empty\E}{| .[]}
disp-arm-flags-as-skip|loop-finding-audit.sh|loop-finding-audit.test.sh|s/flag "\$bad_recrew/skip "\$bad_recrew/
disp-arm-uncounted|loop-finding-audit.sh|loop-finding-audit.test.sh|s/(# arm 8:[^\n]*\n)checked=\$\(\(checked \+ 1\)\)/$1:/
open-arm-drops-open|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q"dropped", "open")\E/"dropped")/
open-arm-anywhere|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\.disposition == "open" and \(\$not_cleared \| not\)/false/
open-arm-contains|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Qstartswith("NOT-CLEARED")\E/contains("NOT-CLEARED")/
open-arm-no-type-guard|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q(.verdict | type) == "string" and \E//
open-arm-case-blind|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q(.verdict | startswith(\E/(.verdict | ascii_upcase | startswith(/
cite-arm-past-end-inclusive|loop-finding-audit.sh|loop-finding-audit.test.sh|s/ > \(\$log \| length\)$/ >= (\$log | length)/m
cite-arm-past-end-off|loop-finding-audit.sh|loop-finding-audit.test.sh|s/ > \(\$log \| length\)$/ > 1e9/m
cite-arm-line-off-by-one|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Qtonumber) - 1]\E/tonumber)]/
cite-arm-any-kind|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Qtype == "object" and .kind == "crew" and .gates == true\E/type == "object" and .gates == true/
cite-arm-any-gates|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q.kind == "crew" and .gates == true\E/.kind == "crew"/
cite-arm-twice-allowed|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\.finding == \$f\)/false)/
cite-arm-twice-counts-self|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\$d\[0:\$k\]/\$d/
cite-arm-split-line-blind|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q([.value | fromjson?] | length) == 0\E/false/
cite-arm-blank-line-flagged|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q(.value | test(\E"[^"]*"\Q) | not) and \E//
ran-false-disp-unchecked|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Qselect(.ran == false and .dispositions != null)\E/select(false)/
ran-false-disp-null-counts|loop-finding-audit.sh|loop-finding-audit.test.sh|s/\Q.ran == false and .dispositions != null\E/.ran == false and has("dispositions")/
TABLE
}

# round-robin, so one shard never holds a whole slow suite's mutants
chosen() {
  mutants | awk -F'|' -v only="$ONLY" -v i="$SHARD_I" -v n="$SHARD_N" '
    $1 == "" { next }
    only != "" && $1 != only { next }
    { k++; if ((k - 1) % n == i - 1) print }'
}

if [ "$LIST" -eq 1 ]; then
  chosen | while IFS='|' read -r label script suite _; do
    printf '%-28s %s -> %s\n' "$label" "$script" "$suite"
  done
  exit 0
fi

temp_root=$(mktemp -d "${TMPDIR:-/tmp}/looper-mutkill.XXXXXX") \
  || { echo "FATAL: mktemp -d failed; refusing to run" >&2; exit 2; }
[ -d "$temp_root" ] || { echo "FATAL: mktemp -d gave no directory" >&2; exit 2; }
trap 'rm -rf "$temp_root"' EXIT

# one pristine copy, made once; `cp -a` failures are silent, so assert it
pristine="$temp_root/pristine"
mkdir -p "$pristine"
/bin/cp -a "$repo_root/scripts" "$pristine/scripts" 2>/dev/null \
  || { echo "FATAL: could not copy scripts/ into the sandbox" >&2; exit 2; }
# an empty sandbox would make every suite pass and every mutant "killed"
copied=$(find "$pristine/scripts" -name '*.sh' -type f 2>/dev/null | grep -c . || true)
[ -d "$pristine/scripts" ] && [ "$copied" -gt 0 ] \
  || { echo "FATAL: sandbox copy landed no scripts; refusing to score" >&2; exit 2; }
/bin/cp -a "$repo_root/skills" "$pristine/skills" 2>/dev/null || true
[ -d "$repo_root/local" ] && /bin/cp -a "$repo_root/local" "$pristine/local" 2>/dev/null
# without hooks/ + git, loop-receipts/loop-state-audit baseline RED here
[ -d "$repo_root/hooks" ] && /bin/cp -a "$repo_root/hooks" "$pristine/hooks" 2>/dev/null
# agents/ too: a ceilings-tsv row naming a missing agents/*.md exits 2
[ -d "$repo_root/agents" ] && /bin/cp -a "$repo_root/agents" "$pristine/agents" 2>/dev/null
if [ ! -d "$pristine/.git" ] && command -v git >/dev/null; then
  ( cd "$pristine" && git init -q . \
      && git -c user.email=mutkill@local -c user.name=mutkill \
             commit -q --allow-empty -m sandbox ) 2>/dev/null || true
fi

run_suite() { # suite name, tree root — returns the suite's status
  # stdin is the table; a mutant reading it would end the sweep early
  ( cd "$2" && bash "scripts/$1" >/dev/null 2>&1 </dev/null )
}

echo "custodian-mutation-kill — declared mutants over the check suites"
echo

# every suite must pass unmutated first, or a later red proves nothing
baselined=""
while IFS='|' read -r _ _ suite _; do
  case " $baselined " in *" $suite "*) continue ;; esac
  baselined="$baselined $suite"
  if run_suite "$suite" "$pristine"; then
    echo "  baseline ok     $suite passes unmutated"
  else
    echo "  BASELINE RED    $suite fails before any mutation — nothing below is meaningful" >&2
    exit 2
  fi
done <<EOF
$(chosen)
EOF
echo

survived=0
noop=0
killed=0
while IFS='|' read -r label script suite expr; do
  [ -n "$label" ] || continue

  work="$temp_root/work"
  rm -rf "$work"; /bin/cp -a "$pristine" "$work"
  case "$script" in */*) rel="$script" ;; *) rel="scripts/$script" ;; esac
  target="$work/$rel"
  [ -e "$target" ] || { echo "  MISSING         $label: no $rel" >&2; exit 2; }

  perl -0pi -e "$expr" "$target" 2>/dev/null
  if cmp -s "$pristine/$rel" "$target"; then
    echo "  DID NOT APPLY   $label — pattern matched nothing, so the suite was never"
    echo "                  challenged. Scoring this as killed is the false green."
    noop=$((noop + 1))
    continue
  fi

  if run_suite "$suite" "$work"; then
    echo "  SURVIVED        $label — $suite still passes with the rule broken"
    survived=$((survived + 1))
  else
    echo "  killed          $label"
    killed=$((killed + 1))
  fi
done <<EOF
$(chosen)
EOF

echo
declared=$(chosen | grep -c . || true)
scored=$((killed + survived + noop))
if [ "$scored" -ne "$declared" ]; then
  echo "SHORT SWEEP      scored $scored of $declared declared mutant(s); the rest never ran."
  exit 2
fi
# exercising nothing isn't a pass: a bad --target once faked a clean sweep
if [ $((killed + survived + noop)) -eq 0 ]; then
  echo "NOTHING MUTATED  no declared mutant ran, so no suite was scored."
  [ -n "$ONLY" ] && echo "                 --target '$ONLY' matches no declared mutant."
  exit 2
fi
echo "killed $killed · SURVIVED $survived · did not apply $noop"
[ "$survived" -eq 0 ] && [ "$noop" -eq 0 ]
