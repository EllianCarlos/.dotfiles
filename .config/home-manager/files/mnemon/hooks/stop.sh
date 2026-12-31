#!/usr/bin/env bash
# mnemon Stop hook -- CAPTURE REMINDER.
#
# Plain stdout reminders get ignored (audit 2026-08-15: 7 recalls, 0 remembers
# in a day). hookSpecificOutput.additionalContext makes Claude continue and act
# on the text, and unlike exit 2 it is not reported as a hook error.
#
# Fires at most once per user message. Silent when stop_hook_active is set,
# when this turn already saved a memory, when the turn was started by a
# background-task notification, or when jq is missing.
set -uo pipefail

INPUT="$(cat)"

# Token-cost proxy logging (bytes, ~/4 = rough tokens) -- see `mnemon-metrics`.
METRICS_LOG="${HOME}/.mnemon/metrics.log"
log_metric() {
  mkdir -p "${HOME}/.mnemon" 2>/dev/null
  printf '%s\t%s\t%s\n' "$(date -u +%FT%TZ)" "$1" "${2:-0}" >>"$METRICS_LOG" 2>/dev/null
}

# No jq -> cannot read stop_hook_active -> must not block. Degrade to a
# plain (ignorable) reminder rather than risk an infinite stop loop.
if ! command -v jq >/dev/null 2>&1; then
  echo "[mnemon] Before ending: if this turn produced a durable fact, decision, preference, or correction, store it -- mnemon remember (global) or engram mem_save (project-scoped)."
  exit 0
fi

STOP_ACTIVE="$(printf '%s' "$INPUT" | jq -r '.stop_hook_active // false' 2>/dev/null)"
if [ "$STOP_ACTIVE" = "true" ]; then
  log_metric "mnemon:gate_pass_reentry" 0
  exit 0
fi

# Look only at this turn: everything after the last thing that started one.
# Match real tool calls, not words -- the memory instructions themselves
# mention "mnemon remember" and "mem_save", so a text grep always matches.
TRANSCRIPT="$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)"
VERDICT=ask
if [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ]; then
  VERDICT="$(tail -n 2000 "$TRANSCRIPT" 2>/dev/null | jq -Rrn '
    def turn_start: .type == "user" and (.isSidechain | not)
      and ((.isMeta | not) or .origin.kind == "peer")
      and (.message.content | type == "string"
           or (type == "array" and all(.[]; .type != "tool_result")));
    def saves: .type == "assistant" and (.isSidechain | not)
      and any(.message.content[]? | select(.type == "tool_use");
        (.name | test("mem_save$|mem_update$|mem_session_summary$"))
        or (.name == "Agent" and .input.subagent_type == "memory-scribe")
        or (.name == "Bash" and ((.input.command // "")
            | test("(^|[;&|\n] *)(mnemon remember|engram save)"))));
    reduce (inputs | fromjson? | objects) as $e ({auto: false, saved: false};
      if ($e | turn_start) then
        {auto: ($e.origin.kind == "task-notification" or $e.origin.kind == "peer"), saved: false}
      elif ($e | saves) then .saved = true
      else . end)
    | if .saved then "saved" elif .auto then "auto" else "ask" end
  ' 2>/dev/null)"
fi
case "$VERDICT" in
  saved | auto)
    log_metric "mnemon:gate_pass_$VERDICT" 0
    exit 0
    ;;
esac

GATE_MSG='[mnemon] Before ending this turn, decide whether it produced something worth remembering:
  - Durable USER / cross-project fact, preference, decision, or correction
    -> mnemon (global memory), through the memory-scribe sub-agent.
  - Fact, bugfix, or decision scoped to THIS repo/codebase
    -> engram (project memory), through the memory-scribe sub-agent.
If nothing is worth storing, reply with exactly: nts'
log_metric "mnemon:gate_block" "${#GATE_MSG}"
jq -n --arg m "$GATE_MSG" \
  '{hookSpecificOutput: {hookEventName: "Stop", additionalContext: $m}}'
