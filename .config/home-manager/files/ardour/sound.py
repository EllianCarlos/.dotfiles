"""Change the sound of a running Ardour (over OSC) and of a running `piano`.

Ardour needs its OSC control surface on, which `songs` takes care of, and
tracks that carry the "Keep Instrument" plugin.
"""

import json
import os
import random
import re
import socket
import struct
import subprocess
import sys

PORT = 3819

# Presets, instruments and kits. In a preset, each role has a General MIDI program
# (a kit number for Drums) and a tone: how far to shift the synth's low-pass
# filter in cents, 0 is bright and -3600 very dull.
with open(os.environ["SOUNDS"]) as f:
    SOUNDS = json.load(f)
PRESETS = {p["name"]: p for p in SOUNDS["presets"]}

# Track names that share another track's role.
ROLES = {"guitar": "Melody", "lead": "Melody", "percussion": "Drums"}

USAGE = """sound                         list the tracks
sound <preset>                change everything, in Ardour and in `piano`
sound random                  a preset picked for you
sound <track> <instrument>    change one track, by name or number: sound keys kalimba
sound list [text]             presets, instruments and kits
sound button <rec|play|stop>  what the keyboard's buttons do in Ardour"""

# Rec starts recording right away, and ends it when pressed again.
BUTTONS = {
    "rec": ("/rec_enable_toggle", "/transport_play"),
    "play": ("/transport_play",),
    "stop": ("/transport_stop",),
}


def slug(name):
    return re.sub("[^a-z0-9]+", "-", name.lower()).strip("-")


def find(name, drums):
    """Instrument or kit number for a number, a name or a part of one."""
    if name.isdigit() and int(name) < 128:
        return int(name)
    known = SOUNDS["kits"] if drums else {slug(n): i for i, n in enumerate(SOUNDS["instruments"])}
    wanted = slug(name)
    if wanted in known:
        return known[wanted]
    return next((i for n, i in known.items() if wanted and wanted in n), None)


def show(text):
    text = slug(text)
    for title, names in (
        ("presets", {n: p["about"] for n, p in PRESETS.items()}),
        ("instruments", {slug(n): i for i, n in enumerate(SOUNDS["instruments"])}),
        ("drum kits", SOUNDS["kits"]),
    ):
        lines = [f"  {n:<20} {v}" for n, v in names.items() if text in n]
        if lines:
            print(title, *lines, sep="\n")


def pad(data):
    return data + b"\0" * (4 - len(data) % 4)


def encode(path, args):
    kinds = {str: "s", int: "i", float: "f"}
    msg = pad(path.encode()) + pad(("," + "".join(kinds[type(a)] for a in args)).encode())
    for a in args:
        if isinstance(a, str):
            msg += pad(a.encode())
        else:
            msg += struct.pack(">i" if isinstance(a, int) else ">f", a)
    return msg


def decode(data):
    def string(i):
        end = data.index(b"\0", i)
        return data[i:end].decode(), (end // 4 + 1) * 4

    path, i = string(0)
    tags, i = string(i)
    values = []
    for tag in tags[1:]:
        if tag == "s":
            value, i = string(i)
        elif tag in "if":
            value = struct.unpack(">" + tag, data[i : i + 4])[0]
            i += 4
        else:
            value = None
        values.append(value)
    return path, values


class Ardour:
    def __init__(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.settimeout(0.2)

    def send(self, path, *args):
        self.sock.sendto(encode(path, args), ("127.0.0.1", PORT))

    def ask(self, path, *args):
        self.send(path, *args)
        replies = []
        try:
            while True:
                replies.append(decode(self.sock.recv(65536)))
        except (socket.timeout, ConnectionRefusedError):
            return replies

    def tracks(self):
        # Audio tracks, MIDI tracks and the master, no feedback messages.
        self.send("/set_surface", 0, 35, 0)
        # Replies: type, name, inputs, outputs, mute, solo, strip number, ...
        return {
            v[1]: v[6]
            for path, v in self.ask("/strip/list")
            if path == "#reply" and len(v) > 6 and v[0] in ("MT", "AT")
        }

    def set_sound(self, strip, program, tone=None):
        for path, v in self.ask("/strip/plugin/list", strip):
            if path == "/strip/plugin/list" and "Keep Instrument" in v:
                plugin = v[v.index("Keep Instrument") - 1]
                # Keep Instrument's parameters: 1 program, 2 channel, 3 tone.
                self.send("/strip/plugin/parameter", strip, plugin, 1, float(program))
                if tone is not None:
                    self.send("/strip/plugin/parameter", strip, plugin, 3, float(tone))
                return True
        return False


def piano(*args):
    return subprocess.run([os.environ["PIANO"], *map(str, args)], capture_output=True, text=True)


def piano_on():
    return piano("status").stdout.startswith("running")


def set_piano(preset):
    if not piano_on():
        return False
    (kit, drum_tone), (program, tone) = preset["Drums"], preset["Keys"]
    steps = (("set", program), ("kit", kit), ("tone", tone, drum_tone))
    return all(piano(*step).returncode == 0 for step in steps)


def main(argv):
    if argv and argv[0] in ("-h", "--help", "help"):
        return print(USAGE)
    ardour = Ardour()
    if len(argv) == 2 and argv[0] == "button" and argv[1] in BUTTONS:
        for path in BUTTONS[argv[1]]:
            ardour.send(path)
        return
    if argv and argv[0] == "list":
        return show(" ".join(argv[1:]))
    if argv == ["random"]:
        argv = [random.choice(list(PRESETS))]
    if len(argv) == 1 and argv[0] in PRESETS:
        preset = PRESETS[argv[0]]
        changed = [t for t, strip in ardour.tracks().items()
                   if (role := ROLES.get(t.lower(), t)) in preset
                   and ardour.set_sound(strip, *preset[role])]
        if changed:
            print(f"Ardour: {argv[0]} on {', '.join(changed)}")
        if set_piano(preset):
            print(f"piano: {argv[0]}")
        elif not changed:
            sys.exit("Nothing to change: open a song with `songs` or run `piano start`.")
        return
    if len(argv) == 1:
        sys.exit(f"No preset called {argv[0]}. See them with `sound list`.")
    if not argv:
        tracks = ardour.tracks()
        if not tracks:
            sys.exit("No answer from Ardour. Open a song with `songs`.")
        return print("\n".join(tracks))

    # One track. `piano` has two: keys and drums.
    track, name = argv[0].lower(), " ".join(argv[1:])
    drums = track in ("drums", "percussion")
    number = find(name, drums)
    if number is None:
        sys.exit(f"No {'kit' if drums else 'instrument'} called {name}. See them with `sound list`.")
    label = next((k for k, v in SOUNDS["kits"].items() if v == number), number) if drums else SOUNDS["instruments"][number]
    strip = next((s for t, s in ardour.tracks().items() if t.lower() == track), None)
    changed = strip is not None and ardour.set_sound(strip, number)
    if track in ("keys", "drums") and piano_on():
        changed = piano("kit" if drums else "set", number).returncode == 0 or changed
    if not changed:
        sys.exit(f"{argv[0]}: no such track, or it has no Keep Instrument plugin")
    print(f"{argv[0]}: {label}")


if __name__ == "__main__":
    main(sys.argv[1:])
