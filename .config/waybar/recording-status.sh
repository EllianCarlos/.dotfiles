#!/usr/bin/env bash
# Show a blinking red dot while voice-type is recording (waybar custom/recording).
# Prints empty text when idle, so the module hides and takes no space.

pidfile="${XDG_RUNTIME_DIR:-/tmp}/voice-type/pid"

if [ -f "$pidfile" ] && kill -0 "$(cat "$pidfile")" 2>/dev/null; then
  printf '{"text":"\\udb81\\udc4a REC","class":"recording","tooltip":"Voice typing: recording (click to stop)"}\n'
else
  printf '{"text":"","class":"idle"}\n'
fi
