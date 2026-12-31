# MIDI keyboard (SINCO SMK25) played through FluidSynth, driven by `piano`.
{ pkgs, ... }:
let
  soundfont = "${pkgs.soundfont-fluid}/share/soundfonts/FluidR3_GM2-2.sf2";

  piano = pkgs.writeShellApplication {
    name = "piano";
    runtimeInputs = with pkgs; [
      fluidsynth
      alsa-utils # aconnect, arecordmidi, aplaymidi
      coreutils
      gawk
      gnugrep
      libnotify
      util-linux # setsid
    ];
    text = ''
      run="''${XDG_RUNTIME_DIR:-/tmp}/piano"
      rec_dir="''${PIANO_RECORDINGS:-$HOME/Music/piano}"
      mkdir -p "$run"

      usage() {
        cat <<'EOF'
      piano start [instrument]   start the synth in the background
      piano stop                 stop it
      piano status               running state and connections
      piano set <instrument>     change instrument while playing
      piano dj                   synth lead keys + TR-808 drums
      piano kit <number>         drum kit (0 standard, 24 electronic, 25 TR-808)
      piano tone <keys> [drums]  soften the sound, 0 bright to -6000 dull
      piano list [filter]        all instruments in the soundfont
      piano volume <0.0-5.0>     change volume (default 0.8)
      piano devices              MIDI ports
      piano connect              reconnect keyboards (after replugging)
      piano record [name]        record what you play (Ctrl+C to finish)
      piano play <name>          play a recording
      piano loop [name]          repeat a recording (default: the last one)
      piano recordings           list recordings
      (keyboard buttons: Rec starts/stops recording, Play loops the last one, Stop stops)
      piano export <name>        render a recording to WAV

      <instrument> is a number 0-127 or one of:
        piano bright epiano harpsichord musicbox vibes marimba organ church
        accordion guitar electric bass violin cello strings choir trumpet
        sax clarinet flute lead pad
      EOF
      }

      die() { echo "piano: $*" >&2; exit 1; }

      program() {
        case "$1" in
          piano) echo 0 ;;       bright) echo 1 ;;    epiano) echo 4 ;;
          harpsichord) echo 6 ;; musicbox) echo 10 ;; vibes) echo 11 ;;
          marimba) echo 12 ;;    organ) echo 16 ;;    church) echo 19 ;;
          accordion) echo 21 ;;  guitar) echo 24 ;;   electric) echo 27 ;;
          bass) echo 33 ;;       violin) echo 40 ;;   cello) echo 42 ;;
          strings) echo 48 ;;    choir) echo 52 ;;    trumpet) echo 56 ;;
          sax) echo 65 ;;        clarinet) echo 71 ;; flute) echo 73 ;;
          lead) echo 80 ;;       pad) echo 88 ;;
          *)
            [[ "$1" =~ ^[0-9]+$ ]] && [ "$1" -le 127 ] || die "unknown instrument: $1"
            echo "$1" ;;
        esac
      }

      running() { [ -f "$run/pid" ] && kill -0 "$(cat "$run/pid")" 2>/dev/null; }

      # Send one command to the running synth's shell.
      send() {
        running || die "not running (piano start)"
        echo "$*" > "$run/cmd"
      }

      # ALSA client names of everything that can send notes, except the dummy port.
      keyboards() {
        aconnect -i | awk -F"'" '/^client/ && !/Midi Through|System|FLUID/ { print $2 }'
      }

      # Note ports of one client. SINCO's "-Private" duplicates "-Master", and
      # its port 2 carries only the transport buttons.
      note_ports() {
        aconnect -i | awk -v n="'$1'" '
          /^client/ { on = index($0, n) > 0; sinco = /SINCO/; id = $2; next }
          on && /^ +[0-9]+ / && !/-Private/ && !(sinco && $1 == 2) { print id $1 }
        '
      }

      button_port() { aconnect -i | awk '/^client/ { if (/SINCO/) { sub(":", "", $2); print $2 ":2"; exit } }'; }

      alive() { [ -f "$run/$1" ] && kill -0 "$(cat "$run/$1")" 2>/dev/null; }

      # Stop a background job by pid file, waiting so a recording gets written.
      halt() {
        local pid
        alive "$1" || { rm -f "$run/$1"; return 0; }
        pid="$(cat "$run/$1")"
        kill "$pid" 2>/dev/null || true
        while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
        rm -f "$run/$1"
      }

      say() { notify-send -t 2000 -h string:x-canonical-private-synchronous:piano piano "$1" 2>/dev/null || true; }

      last_recording() {
        find "$rec_dir" -name '*.mid' -printf '%T@ %p\n' 2>/dev/null | sort -rn | awk 'NR == 1' | cut -d' ' -f2-
      }

      # Save a button recording, noting the Rec-to-Rec time as its loop length.
      finish_rec() {
        alive rec.pid || return 1
        halt rec.pid
        awk -v a="$(cat "$run/rec.start")" -v b="$(date +%s.%N)" 'BEGIN { printf "%.3f\n", b - a }' \
          >"$rec_dir/$(cat "$run/rec.name").len"
      }

      stop_buttons() {
        if alive buttons.pid; then kill -- "-$(cat "$run/buttons.pid")" 2>/dev/null || true; fi
        rm -f "$run/buttons.pid" "$run/rec.pid" "$run/play.pid"
      }

      start_buttons() {
        alive buttons.pid && return 0
        [ -n "$(button_port)" ] || return 0
        setsid nohup "$0" buttons >"$run/buttons.log" 2>&1 &
        echo $! > "$run/buttons.pid"
      }

      synth_port() { aconnect -o | awk '/^client.*FLUID/ { sub(":", "", $2); print $2 ":0" }'; }

      connect() {
        local dest src p
        dest="$(synth_port)"
        [ -n "$dest" ] || die "synth has no MIDI port (piano start)"
        keyboards | while read -r src; do
          note_ports "$src" | while read -r p; do
            aconnect "$p" "$dest" 2>/dev/null || true # already connected
          done
        done
        # Drop the button port if an older version wired it to the synth.
        p="$(button_port)"
        [ -z "$p" ] || aconnect -d "$p" "$dest" 2>/dev/null || true
        start_buttons
      }

      recording() {
        [ -n "''${1:-}" ] || die "which recording? (piano recordings)"
        local f="$rec_dir/''${1%.mid}.mid"
        [ -f "$f" ] || die "no such recording: $f"
        echo "$f"
      }

      cmd="''${1:-help}"
      [ $# -gt 0 ] && shift

      case "$cmd" in
        start)
          prog="$(program "''${1:-piano}")"
          if running; then send "prog 0 $prog"; exit 0; fi
          rm -f "$run/cmd"
          mkfifo "$run/cmd"
          # Opened read-write so the synth never sees EOF between commands.
          nohup fluidsynth -q -a pipewire -m alsa_seq -g 0.8 \
            ${soundfont} <>"$run/cmd" >"$run/log" 2>&1 &
          echo $! > "$run/pid"
          for _ in $(seq 50); do
            [ -n "$(synth_port)" ] && break
            sleep 0.1
          done
          running || die "synth failed to start, see $run/log"
          connect
          send "prog 0 $prog"
          echo "ready"
          ;;
        stop)
          stop_buttons
          running || exit 0
          pid="$(cat "$run/pid")"
          kill "$pid"
          # Wait, or an immediate `start` picks up the dying synth's MIDI port.
          while kill -0 "$pid" 2>/dev/null; do sleep 0.1; done
          rm -f "$run/pid" "$run/cmd"
          ;;
        status)
          if running; then echo "running"; else echo "stopped"; fi
          aconnect -l
          ;;
        set) send "prog 0 $(program "''${1:?instrument}")" ;;
        kit) send "prog 9 ''${1:?kit number}" ;;
        dj)
          send "prog 0 81" # saw lead
          send "prog 9 25" # TR-808
          ;;
        tone)
          # SoundFont NRPN 120/8 shifts the low-pass filter, in 2-cent steps.
          soften() {
            local v
            [[ "$2" =~ ^(0|-[0-9]+)$ ]] && [ "$2" -ge -6000 ] || die "tone goes from 0 to -6000"
            v=$((8192 + $2 / 2))
            send "cc $1 99 120"
            send "cc $1 98 8"
            send "cc $1 38 $((v % 128))"
            send "cc $1 6 $((v / 128))"
          }
          soften 0 "''${1:?0 to -6000}"
          soften 9 "''${2:-0}"
          ;;
        volume) send "gain ''${1:?0.0-5.0}" ;;
        list)
          printf 'inst 1\nquit\n' | fluidsynth -q -a pipewire ${soundfont} 2>/dev/null \
            | grep -o '000-.*' | grep -i -- "''${1:-}" || die "no match"
          ;;
        devices) aconnect -l ;;
        connect) connect ;;
        buttons)
          stdbuf -oL aseqdump -p "$(button_port)" | while read -r line; do
            case "$line" in
              *"Note on"*"velocity 0"*) ;;
              *"Note on"*"note 95,"*) "$0" button rec || true ;;
              *"Note on"*"note 94,"*) "$0" button play || true ;;
              *"Note on"*"note 93,"*) "$0" button stop || true ;;
              *"Note on"*"note 9"[6-9],* | *"Note on"*"note 10"[0-3],*)
                # pads after pad-b, same sounds as in keep_instrument.lua
                n="''${line##*note }"
                pads=(70 69 54 64 63 60 75 81)
                send "noteon 9 ''${pads[''${n%%,*} - 96]} 90" || true
                ;;
            esac
          done
          ;;
        button)
          all_off() { if running; then send "cc 0 123 0"; send "cc 9 123 0"; fi; }
          case "''${1:-}" in
            rec)
              if finish_rec; then
                say "recording saved"
              else
                name="$(date +%Y-%m-%d_%H%M%S)"
                echo "$name" >"$run/rec.name"
                date +%s.%N >"$run/rec.start"
                "$0" record "$name" </dev/null >"$run/rec.log" 2>&1 &
                echo $! > "$run/rec.pid"
                say "recording, press Rec or Stop to finish"
              fi
              ;;
            play)
              finish_rec || true
              halt play.pid
              all_off
              last="$(last_recording)"
              [ -n "$last" ] || { say "nothing recorded yet"; exit 0; }
              "$0" loop </dev/null >"$run/play.log" 2>&1 &
              echo $! > "$run/play.pid"
              say "looping $(basename "$last")"
              ;;
            stop)
              if finish_rec; then say "recording saved"; else say "stopped"; fi
              halt play.pid
              all_off
              ;;
            *) die "button rec|play|stop" ;;
          esac
          ;;
        record)
          src="$(keyboards | head -n1)"
          [ -n "$src" ] || die "no MIDI keyboard found"
          mkdir -p "$rec_dir"
          f="$rec_dir/''${1:-$(date +%Y-%m-%d_%H%M%S)}.mid"
          [ ! -e "$f" ] || die "already exists: $f"
          ports="$(note_ports "$src" | paste -sd,)"
          echo "recording to $f, Ctrl+C to finish"
          exec arecordmidi -p "$ports" "$f"
          ;;
        play)
          f="$(recording "''${1:-}")"
          running || die "not running (piano start)"
          exec aplaymidi -p "$(synth_port)" "$f"
          ;;
        loop)
          if [ -n "''${1:-}" ]; then f="$(recording "$1")"; else f="$(last_recording)"; fi
          [ -n "$f" ] || die "nothing recorded yet"
          running || die "not running (piano start)"
          len=1
          [ ! -f "''${f%.mid}.len" ] || len="$(cat "''${f%.mid}.len")"
          port="$(synth_port)"
          child="" nap=""
          trap 'kill $child $nap 2>/dev/null || true; send "cc 0 123 0"; send "cc 9 123 0"; exit 0' TERM INT
          while :; do
            sleep "$len" & nap=$!
            aplaymidi -d 0 -p "$port" "$f" & child=$!
            wait "$nap"
            wait "$child"
          done
          ;;
        recordings) find "$rec_dir" -name '*.mid' -printf '%f\n' 2>/dev/null | sort ;;
        export)
          f="$(recording "''${1:-}")"
          fluidsynth -q -ni -g 0.8 -F "''${f%.mid}.wav" ${soundfont} "$f"
          echo "''${f%.mid}.wav"
          ;;
        help | -h | --help) usage ;;
        *) usage >&2; exit 1 ;;
      esac
    '';
  };

  # Ardour with only its JACK backend. ALSA fights PipeWire for the sound card
  # and Ardour offers it first.
  ardourJack = pkgs.runCommand "ardour-jack" { } ''
    mkdir -p $out/bin $out/lib/backends
    for f in ${pkgs.ardour}/lib/ardour9/*; do
      [ "''${f##*/}" = backends ] || ln -s "$f" $out/lib/
    done
    ln -s ${pkgs.ardour}/lib/ardour9/backends/libjack_audiobackend.so $out/lib/backends/
    sed "s|^export ARDOUR_DLL_PATH=.*|export ARDOUR_DLL_PATH=$out/lib|" \
      ${pkgs.ardour}/bin/.ardour9-wrapped > $out/bin/ardour9
    sed "s|^export ARDOUR_DLL_PATH=.*|export ARDOUR_DLL_PATH=$out/lib|" \
      ${pkgs.ardour}/bin/ardour9-lua > $out/bin/ardour9-lua
    chmod +x $out/bin/*
  '';

  # Songs in Ardour. Frees the keyboard from `piano` first, then plugs it into the
  # tracks once the song has loaded.
  songs = pkgs.writeShellApplication {
    name = "songs";
    runtimeInputs = with pkgs; [
      alsa-utils # aconnect, aseqdump
      coreutils
      gawk
      gnugrep
      gnused
      pipewire
    ];
    text = ''
      dir=$HOME/Music/songs

      if [ $# -eq 0 ]; then
        echo "songs new <name>   start an empty song"
        echo "songs <name>       open one of these:"
        find "$dir" -mindepth 2 -maxdepth 2 -name '*.ardour' -printf '  %f\n' | sed 's/\.ardour$//' | sort
        exit 0
      fi

      if [ "$1" = new ]; then
        name=''${2:?songs new <name>}
        [[ "$name" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]*$ ]] || { echo "songs: use letters, numbers, - and _" >&2; exit 1; }
        [ ! -e "$dir/$name" ] || { echo "songs: $name already exists" >&2; exit 1; }
        mkdir -p "$dir"
        echo "creating $name..."
        if ! log=$(SONG_DIR="$dir/$name" SONG_NAME="$name" SF2="${soundfont}" \
          ${pkgs.pipewire.jack}/bin/pw-jack ${ardourJack}/bin/ardour9-lua ${../../files/ardour/new_song.lua} 2>&1); then
          echo "$log" >&2
          exit 1
        fi
        # Stack takes on a track. By default a new take silences the one below it.
        sed -i '/name="record-mode"/s/RecLayered/RecSoundOnSound/' "$dir/$name/$name.ardour"
        set -- "$name"
      fi

      session=$1
      [ -f "$session" ] || session=$dir/$1/$1.ardour
      [ -f "$session" ] || { echo "songs: no song called $1" >&2; exit 1; }
      ${piano}/bin/piano stop || true

      connect_keyboard() {
        local keys="Midi-Bridge:SINCO: SMK25-Master (capture)" buttons="Midi-Bridge:SINCO:  (capture)" port
        for _ in $(seq 600); do
          if pw-link -i | grep -q '^\(ardour\)\?:.*/midi_in 1$'; then
            sleep 3
            pw-link -i | grep '^\(ardour\)\?:.*/midi_in 1$' | while read -r port; do
              case "$port" in
                # pads after pad-b come out of the buttons' port
                *:Percussion/*) pw-link "$buttons" "$port" 2>/dev/null || true ;;
                *) pw-link "$keys" "$port" 2>/dev/null || true ;;
              esac
            done
            # Tempo for the arpeggiator's SYNC
            pw-link "ardour:MIDI Clock out" "Midi-Bridge:SINCO: SMK25-Master (playback)" 2>/dev/null || true
            return
          fi
          sleep 1
        done
      }
      connect_keyboard &

      # The keyboard's Rec, Play and Stop, until Ardour (this process) exits.
      transport() {
        local port line
        port=$(aconnect -i | awk '/^client/ && /SINCO/ { sub(":", "", $2); print $2 ":2"; exit }')
        [ -n "$port" ] || return 0
        while read -r line; do
          case "$line" in
            *"velocity 0"*) ;;
            *"Note on"*"note 95,"*) ${sound}/bin/sound button rec ;;
            *"Note on"*"note 94,"*) ${sound}/bin/sound button play ;;
            *"Note on"*"note 93,"*) ${sound}/bin/sound button stop ;;
          esac
        done < <(stdbuf -oL aseqdump -p "$port" & tail --pid=$$ -f /dev/null; kill $!)
      }
      transport &

      # `sound` and the buttons talk to Ardour over OSC, which is off by default.
      # The song's own entry overrides the global one. Ardour skips entries without
      # `config`, and address-only makes it answer on port 8000, not the sender.
      osc='<Protocol name="Open Sound Control (OSC)" config="" address-only="0" active="1"/>'
      for f in "$session" "''${XDG_CONFIG_HOME:-$HOME/.config}/ardour9/config"; do
        [ ! -f "$f" ] || sed -i "s|<Protocol name=\"Open Sound Control (OSC)\"[^>]*/>|$osc|" "$f"
      done

      # Ardour only sends its tempo out when told to.
      config=''${XDG_CONFIG_HOME:-$HOME/.config}/ardour9/config
      if [ -f "$config" ]; then
        sed -i -e '/<Option name="send-midi-clock"/d' \
          -e 's|<Config>|&\n    <Option name="send-midi-clock" value="1"/>|' "$config"
      fi

      exec ${pkgs.pipewire.jack}/bin/pw-jack ${ardourJack}/bin/ardour9 "$session"
    '';
  };

  # Swap the sound of Ardour and `piano` while playing.
  sound = pkgs.writeShellScriptBin "sound" ''
    export PIANO=${piano}/bin/piano SOUNDS=${../../files/ardour/sounds.json}
    exec ${pkgs.python3}/bin/python3 -I ${../../files/ardour/sound.py} "$@"
  '';
in
{
  home.packages = [
    piano
    songs
    sound
    pkgs.ardour
  ];

  # Keeps each track on its instrument, see the script's description.
  xdg.configFile."ardour9/scripts/keep_instrument.lua".source =
    ../../files/ardour/keep_instrument.lua;
}
