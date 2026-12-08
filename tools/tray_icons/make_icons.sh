#!/bin/zsh
# Draws the tray icons: Windows' go into windows/runner/resources/tray, and
# Linux's, whose panel could be any colour, into assets/tray. Needs a Mac; what
# it makes is committed.
set -e
here=${0:A:h}; root=$here/../..; tmp=$(mktemp -d)
swiftc -o $tmp/draw $here/draw.swift
$tmp/draw $tmp
python3 - $tmp $root/windows/runner/resources/tray <<'PY'
import struct, sys
src, out = sys.argv[1:]
sizes = [16, 20, 24, 32, 40, 48, 64]
for mood in ('awake', 'asleep', 'wary'):
    for bar in ('dark', 'light'):
        images = [open(f'{src}/{mood}_{bar}_{px}.png', 'rb').read() for px in sizes]
        at = 6 + 16 * len(sizes)
        head = struct.pack('<HHH', 0, 1, len(sizes))
        for px, data in zip(sizes, images):
            head += struct.pack('<BBBBHHII', px, px, 0, 0, 1, 32, len(data), at)
            at += len(data)
        open(f'{out}/{mood}_{bar}.ico', 'wb').write(head + b''.join(images))
PY
mkdir -p $root/assets/tray
for mood in awake asleep wary; do
  for px in 24 32 48 64; do
    cp $tmp/${mood}_dark_$px.png $root/assets/tray/${mood}_$px.png
  done
done
rm -rf $tmp
