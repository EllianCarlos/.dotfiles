#!/usr/bin/env bash
# Show mako's notification history in a wofi list (waybar custom/notifications click).
# Newest first: "Summary - Body  (app)".

list="$(makoctl history -j 2>/dev/null | jq -r '.[] | "\(.summary)\(if .body != "" and .body != null then " - " + (.body | gsub("\n"; " ")) else "" end)  (\(.app_name))"')"

if [ -z "$list" ]; then
  list="No notifications in history"
fi

printf '%s\n' "$list" | wofi --dmenu --insensitive --prompt "notifications" >/dev/null
