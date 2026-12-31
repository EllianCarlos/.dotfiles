#!/usr/bin/env bash
# Toggle waybar on all outputs. Waybar only repaints an unfocused output after
# it receives a pointer event, so the bar on the other monitor stays stale until
# the cursor enters it. Briefly warp the cursor to every monitor and back to
# force the redraw.
pkill -SIGUSR1 waybar

read -r cx cy < <(hyprctl cursorpos | tr -d ',')
hyprctl -j monitors | jq -r '.[] | "\(.x + 5) \(.y + 5)"' | while read -r x y; do
  hyprctl dispatch movecursor "$x" "$y" >/dev/null
  sleep 0.05
done
hyprctl dispatch movecursor "$cx" "$cy" >/dev/null
