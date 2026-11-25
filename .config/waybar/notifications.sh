#!/usr/bin/env bash
# Notification state for waybar's custom/notifications module (mako).
# Prints JSON with the glyph in "text" (so there is no stray spacing) and a
# class for colour: "none", "pending" (shows the count), "dnd", "off".
# Glyphs are Font Awesome via JSON escapes: f0f3 bell, f1f6 bell-slash.

if ! command -v makoctl >/dev/null || ! makoctl mode >/dev/null 2>&1; then
  printf '{"text":"\\uf1f6","class":"off","tooltip":"mako is not running"}\n'
  exit 0
fi

count="$(makoctl list 2>/dev/null | grep -c '^Notification')"

if makoctl mode | grep -qx 'do-not-disturb'; then
  printf '{"text":"\\uf1f6","class":"dnd","tooltip":"Do not disturb (%s waiting)"}\n' "$count"
elif [ "$count" -gt 0 ]; then
  printf '{"text":"\\uf0f3 %s","class":"pending","tooltip":"%s notification(s)"}\n' "$count" "$count"
else
  printf '{"text":"\\uf0f3","class":"none","tooltip":"No notifications"}\n'
fi
