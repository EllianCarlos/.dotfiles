# voice-type: push-to-talk dictation (SUPER+SHIFT+V, waybar REC dot).
#
# First press records, second press stops. The text goes to the window or
# terminal pane that was focused at the FIRST press, wherever you are by then.
# Recordings queue: you can start the next one while others are transcribed.
#
#   $dir/pid          recorder pid while recording (read by waybar)
#   $dir/current      job being recorded
#   $dir/queue/<job>  rec.wav + target.json; `ready` once recording stopped

dir="${XDG_RUNTIME_DIR:-/tmp}/voice-type"
model_dir="/mnt/nixdata/Projects/whisper"
model="$model_dir/ggml-small.bin"
mkdir -p "$dir/queue"

say() { notify-send -t "${2:-2000}" "Voice typing" "$1" || true; }
active() { hyprctl activewindow -j | jq -r '.address // empty'; }
focus() { hyprctl dispatch "hl.dsp.focus({ $1 })" >/dev/null; }

wez() { # wez <gui pid> <args...>
  local sock="${XDG_RUNTIME_DIR:-}/wezterm/gui-sock-$1"
  shift
  WEZTERM_UNIX_SOCKET="$sock" wezterm cli --no-auto-start "$@" 2>/dev/null
}

# Prints the focused window, plus the exact terminal pane when there is one.
find_target() {
  local win pid pane tty procs herdr_pane
  win="$(hyprctl activewindow -j)"
  pane="" herdr_pane=""
  if [ "$(jq -r '.class // empty' <<<"$win")" = "org.wezfurlong.wezterm" ]; then
    pid="$(jq -r .pid <<<"$win")"
    pane="$(wez "$pid" list-clients --format json | jq -r --argjson p "$pid" \
      '[.[] | select(.pid == $p)][0].focused_pane_id // empty')" || pane=""
    if [ -n "$pane" ]; then
      tty="$(wez "$pid" list --format json | jq -r --argjson p "$pane" \
        '.[] | select(.pane_id == $p).tty_name // empty')" || tty=""
      # A "+" in STAT marks the terminal's foreground program.
      procs=""
      [ -z "$tty" ] || procs="$(ps -t "${tty#/dev/}" -o stat=,args=)" || procs=""
      if grep -qE '^[^ ]*\+ +([^ ]*/)?herdr( |$)' <<<"$procs"; then
        herdr_pane="$(herdr pane current | jq -r '.result.pane.pane_id // empty')" || herdr_pane=""
      fi
    fi
  fi
  jq -c --arg pane "$pane" --arg herdr "$herdr_pane" \
    '{address, class, pid, pane: $pane, herdr: $herdr}' <<<"$win"
}

# Puts the clipboard back after a paste.
clip_type="" clip_file="$dir/clipboard"
clip_save() {
  local types
  types="$(wl-paste -l 2>/dev/null)" || types=""
  clip_type="$(grep -m1 -E '^(image/png|text/plain;charset=utf-8|text/plain)$' <<<"$types")" || clip_type=""
  [ -z "$clip_type" ] || wl-paste -n -t "$clip_type" >"$clip_file" 2>/dev/null || clip_type=""
}
clip_restore() {
  if [ -n "$clip_type" ]; then
    wl-copy -t "$clip_type" <"$clip_file"
  else
    wl-copy -c
  fi
  rm -f "$clip_file"
}

# Apps ignore a paste while unfocused, so switch there, paste, switch back.
paste_into() { # paste_into <address> <class> <text>
  local back mods="CTRL" monitors ok=1 name ws
  back="$(active)"
  monitors="$(hyprctl monitors -j)"
  case "$2" in kitty | foot | Alacritty) mods="CTRL SHIFT" ;; esac
  clip_save
  printf '%s' "$3" | wl-copy
  focus "window = 'address:$1'"
  sleep 0.1
  if [ "$(active)" = "$1" ]; then
    hyprctl dispatch "hl.dsp.send_shortcut({ mods = '$mods', key = 'V', window = 'address:$1' })" >/dev/null && ok=0
    sleep 0.15
  fi
  # Show again whatever workspace each monitor had, then refocus.
  while IFS=$'\t' read -r name ws; do
    if [ "$(hyprctl monitors -j | jq -r --arg n "$name" '.[] | select(.name == $n).activeWorkspace.name')" != "$ws" ]; then
      focus "workspace = '$ws'"
    fi
  done < <(jq -r '.[] | [.name, .activeWorkspace.name] | @tsv' <<<"$monitors")
  if [ -n "$back" ]; then
    focus "window = 'address:$back'"
  else
    focus "monitor = '$(jq -r '.[] | select(.focused).name' <<<"$monitors")'"
  fi
  sleep 0.3
  clip_restore
  return "$ok"
}

deliver() { # deliver <target json> <text>
  local t="$1" text="$2" addr class pid pane herdr_pane
  addr="$(jq -r '.address // empty' <<<"$t")"
  class="$(jq -r '.class // empty' <<<"$t")"
  pid="$(jq -r '.pid // empty' <<<"$t")"
  pane="$(jq -r .pane <<<"$t")"
  herdr_pane="$(jq -r .herdr <<<"$t")"

  # Terminal panes take text directly, focused or not. If the pane is gone,
  # fail instead of typing into whichever pane replaced it.
  if [ -n "$herdr_pane" ]; then
    herdr pane send-text "$herdr_pane" "$text" >/dev/null 2>&1
    return
  fi
  if [ -n "$pane" ]; then
    printf '%s' "$text" | wez "$pid" send-text --pane-id "$pane"
    return
  fi
  [ -n "$addr" ] || return 1
  hyprctl clients -j | jq -e --arg a "$addr" 'any(.[]; .address == $a)' >/dev/null || return 1
  if [ "$(active)" = "$addr" ]; then
    wtype -- "$text"
  else
    paste_into "$addr" "$class" "$text"
  fi
}

# One worker at a time, oldest recording first.
work() {
  local job text
  exec 9>"$dir/worker.lock"
  flock 9
  for job in "$dir"/queue/*/; do
    [ -f "$job/ready" ] || continue
    text="$(whisper-cli -m "$model" -f "$job/rec.wav" -l auto -nt -np 2>/dev/null 9>&- \
      | tr '\n' ' ' | sed 's/^ *//; s/ *$//')" || text=""
    if [ -z "$text" ]; then
      say "Nothing heard"
    elif ! deliver "$(cat "$job/target.json")" "$text" 9>&-; then
      printf '%s' "$text" | wl-copy 9>&-
      say "The original window is gone. Text copied to the clipboard." 6000
    fi
    rm -rf "$job"
  done
}

if [ "${1:-}" = "--target" ]; then # for debugging: where would text go?
  find_target
  exit 0
fi

exec 8>"$dir/toggle.lock"
flock 8

# Second press: stop recording and queue it.
if [ -f "$dir/pid" ] && kill -0 "$(cat "$dir/pid")" 2>/dev/null; then
  pid="$(cat "$dir/pid")"
  job="$(cat "$dir/current")"
  kill -INT "$pid"
  for _ in $(seq 40); do kill -0 "$pid" 2>/dev/null || break; sleep 0.05; done
  rm -f "$dir/pid" "$dir/current"
  touch "$job/ready"
  exec 8>&-
  waiting="$(find "$dir/queue" -name ready | wc -l)"
  if [ "$waiting" -gt 1 ]; then say "Queued ($waiting waiting)"; else say "Transcribing..."; fi
  work
  exit 0
fi

# First press: note the target before anything else can take the focus.
target="$(find_target)"
if [ ! -f "$model" ]; then
  say "Downloading model (~470MB) to $model_dir" 6000
  mkdir -p "$model_dir"
  curl -fL -o "$model.part" \
    "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin"
  mv "$model.part" "$model"
fi
job="$dir/queue/$(date +%s%N)"
mkdir -p "$job"
printf '%s\n' "$target" >"$job/target.json"
pw-record --rate 16000 --channels 1 "$job/rec.wav" 8>&- &
echo $! >"$dir/pid"
echo "$job" >"$dir/current"
say "Recording... press again to stop"
