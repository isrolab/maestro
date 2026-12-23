#!/bin/bash
# Stand-in for `claude` in the documentation demo (see make-demo.py). It answers `claude auth …` with a
# made-up account, and otherwise plays a short scripted session in the pane while sending the same hook events
# and status-line data Claude Code sends, so Maestro shows real states: working, permission prompt, waiting,
# idle, shared file. The pane text only imitates a session; nothing talks to Claude.

DEMO_HOME="$HOME"
PLAN="$DEMO_HOME/.demo-plan.json"

if [ "$1" = "auth" ]; then
  case "$2" in
    status) printf '{"loggedIn":true,"authMethod":"claude.ai","email":"sam@example.com","orgName":"Acme Studio","subscriptionType":"max","planTier":"max_5x","loginExpiresAt":"%s"}\n' \
              "$(date -u -v+26d +%Y-%m-%dT%H:%M:%S.000Z)" ;;
    login) echo "Opening your browser to sign in…"; sleep 2; echo "Signed in as sam@example.com (demo)." ;;
    logout) echo "Signed out (demo)." ;;
  esac
  exit 0
fi

SID=""
while [ $# -gt 0 ]; do
  case "$1" in --session-id|--resume) SID="$2"; shift ;; esac
  shift
done
[ -z "$SID" ] && SID=$(uuidgen | tr 'A-Z' 'a-z')
CWD="$(pwd -P)"
SUPPORT="$DEMO_HOME/Library/Application Support/Maestro"
TRANSCRIPT="$DEMO_HOME/.claude/projects/$(printf '%s' "$CWD" | tr '/.' '--')/$SID.jsonl"
mkdir -p "$(dirname "$TRANSCRIPT")"

# Which part to play: the order instances start in this demo run.
LOCK="$DEMO_HOME/.demo-lock"
until mkdir "$LOCK" 2>/dev/null; do sleep 0.05; done
N=$(( $(cat "$DEMO_HOME/.demo-counter" 2>/dev/null || echo 0) + 1 ))
echo $N > "$DEMO_HOME/.demo-counter"
rmdir "$LOCK"

O=$'\e[38;5;208m'; G=$'\e[32m'; R=$'\e[31m'; D=$'\e[2m'; B=$'\e[1m'; X=$'\e[0m'

ev() {   # ev <event> [extra json fields]
  [ -n "$MAESTRO_EVENTS" ] && printf '{"hook_event_name":"%s","session_id":"%s","cwd":"%s"%s}\n' "$1" "$SID" "$CWD" "${2:+,$2}" >> "$MAESTRO_EVENTS"
}
status() {   # status <context %> <lines added> <lines removed>
  local wp wr fp fr
  wp=$(sed -n 's/.*"week_percent": *\([0-9]*\).*/\1/p' "$PLAN"); wr=$(sed -n 's/.*"week_reset": *\([0-9]*\).*/\1/p' "$PLAN")
  fp=$(sed -n 's/.*"five_hour_percent": *\([0-9]*\).*/\1/p' "$PLAN"); fr=$(sed -n 's/.*"five_hour_reset": *\([0-9]*\).*/\1/p' "$PLAN")
  local json
  json=$(printf '{"session_id":"%s","cwd":"%s","rate_limits":{"five_hour":{"used_percentage":%s,"resets_at":%s},"seven_day":{"used_percentage":%s,"resets_at":%s}},"context_window":{"used_percentage":%s},"cost":{"total_lines_added":%s,"total_lines_removed":%s}}' \
         "$SID" "$CWD" "$fp" "$fr" "$wp" "$wr" "$1" "$2" "$3")
  [ -n "$MAESTRO_EVENTS" ] && printf '%s' "$json" > "$MAESTRO_EVENTS.status"
  mkdir -p "$SUPPORT/sessions" && printf '%s' "$json" > "$SUPPORT/sessions/$SID.json"
}
title() { printf '{"type":"ai-title","sessionId":"%s","aiTitle":"%s"}\n' "$SID" "$1" >> "$TRANSCRIPT"; }
call() {   # call <output tokens> [edited file]
  local ts tool=""
  ts=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
  [ -n "$2" ] && tool=$(printf ',{"type":"tool_use","id":"toolu_%s","name":"Edit","input":{"file_path":"%s/%s"}}' "$RANDOM$RANDOM" "$CWD" "$2")
  printf '{"type":"assistant","sessionId":"%s","cwd":"%s","timestamp":"%s","uuid":"%s","message":{"id":"msg_%s%s","model":"claude-opus-5-6","content":[{"type":"text","text":"…"}%s],"usage":{"input_tokens":12,"output_tokens":%s,"cache_read_input_tokens":%s,"cache_creation_input_tokens":2400}}}\n' \
    "$SID" "$CWD" "$ts" "$(uuidgen)" "$RANDOM" "$RANDOM" "$tool" "$1" "$(( 60000 + RANDOM * 3 ))" >> "$TRANSCRIPT"
}
edit() {   # edit <file> <line to add>: the pane, the hooks, the transcript and the file itself
  ev PreToolUse "\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$CWD/$1\"}"
  printf "${O}●${X} ${B}Update${X}(%s)\n" "$1"; sleep 0.6
  printf "  ${D}⎿${X}  ${G}+ %s${X}\n" "$2"
  printf '%s\n' "$2" >> "$CWD/$1"
  call 900 "$1"
  ev PostToolUse "\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$CWD/$1\"}"
  sleep 0.8
}
banner() {
  printf "${O}✻${X} ${B}Claude Code${X} ${D}(demo session — no Claude involved)${X}\n"
  printf "  ${D}Opus 5.6 · Max · ~/Code/%s${X}\n\n" "$(basename "$CWD")"
}
prompt() { printf "${B}>${X} %s\n\n" "$1"; ev UserPromptSubmit "\"prompt\":\"$1\""; sleep 0.8; }
say() { printf "${O}●${X} %s\n" "$1"; call 400; sleep 0.7; }
idle_box() { printf "\n${D}────────────────────────────────────────────────${X}\n${B}>${X} \n${D}────────────────────────────────────────────────${X}\n"; }

# Instances start before their pane has a size: wait for it (the real claude redraws on resize).
sleep 2
banner
ev SessionStart "\"source\":\"startup\""
sleep 1

case $N in
  1)  # Working: discount codes, edits the shared cart total.
    title "Add discount codes to checkout"
    status 34 0 0
    prompt "Add a discount code field to the checkout page"
    say "I'll add a code field, check it against the API, and apply it to the total."
    printf "${O}●${X} ${B}Read${X}(src/checkout/CheckoutForm.tsx)\n"; ev PreToolUse '"tool_name":"Read"'; call 300; sleep 1
    edit src/checkout/CheckoutForm.tsx '<DiscountField onApply={setDiscount} />'
    edit src/cart/total.ts 'export const withDiscount = (t: number, d: number) => t * (1 - d)'
    status 41 46 3
    i=0
    while true; do   # keeps working: a tool call every few seconds
      i=$((i + 1))
      printf "${O}✻${X} ${D}Writing tests for the discount code… (%ss)${X}\r" $((i * 4))
      ev PreToolUse '"tool_name":"Bash","tool_input":{"command":"npx vitest run tests/discount.test.ts"}'
      call 250
      sleep 4
    done ;;
  2)  # Asks for permission to run the tests.
    title "Fix cart total rounding"
    status 22 12 4
    prompt "Totals like 19.999 show as 20.00 — round half up, two decimals"
    say "Found it: the total is rounded before tax. I'll round once, at the end."
    edit src/cart/Cart.tsx 'const display = formatPrice(roundHalfUp(total, 2))'
    status 27 18 6
    printf "${O}●${X} ${B}Bash${X}(npm test)\n"
    ev PreToolUse '"tool_name":"Bash","tool_input":{"command":"npm test"}'
    ev PermissionRequest '"tool_name":"Bash","tool_input":{"command":"npm test"}'
    printf "\n${O}╭─────────────────────────────────────────────╮${X}\n"
    printf "${O}│${X} ${B}Bash command${X}                                ${O}│${X}\n"
    printf "${O}│${X}   npm test                                  ${O}│${X}\n"
    printf "${O}│${X} Do you want to proceed?                     ${O}│${X}\n"
    printf "${O}│${X} ${B}❯ 1. Yes${X}                                    ${O}│${X}\n"
    printf "${O}│${X}   2. Yes, and don't ask again for npm test  ${O}│${X}\n"
    printf "${O}│${X}   3. No, and tell Claude what to do instead ${O}│${X}\n"
    printf "${O}╰─────────────────────────────────────────────╯${X}\n"
    sleep 0.5
    ev Notification '"message":"Claude needs your permission to use Bash","notification_type":"permission_prompt"'
    sleep 100000 ;;
  3)  # Finished its turn, waits for you; also edited the shared file.
    title "Refactor the cart total"
    status 58 64 31
    prompt "Move the tax logic out of cartTotal into its own function"
    say "Splitting cartTotal into subtotal() and tax()."
    edit src/cart/total.ts 'export const tax = (subtotal: number, rate = 0.2) => subtotal * rate'
    edit tests/cart.test.ts 'test("tax", () => expect(tax(100)).toBe(20))'
    printf "${O}●${X} ${B}Bash${X}(npx vitest run)\n  ${D}⎿${X}  ${G}✓ 6 tests passed${X}\n"
    ev PreToolUse '"tool_name":"Bash","tool_input":{"command":"npx vitest run"}'; call 300
    ev PostToolUse '"tool_name":"Bash","tool_input":{"command":"npx vitest run"}'
    sleep 0.6
    say "Done: tax() is separate, cartTotal() calls it, and the 6 tests pass. Want me to update the README too?"
    ev Stop
    idle_box
    sleep 100000 ;;
  *)  # A fresh instance, nothing asked yet.
    title "New session"
    status 4 0 0
    idle_box
    sleep 100000 ;;
esac
