#!/usr/bin/env python3
"""Helpers for tools/wear_store_shots.sh (Google Play's Wear OS screenshots).

  wear_store_shots.py projection <running|idle|stopped> --tz TZ --anchor-ms MS
      [--stop-id ID --stop-at MS]       a projection, as the phone writes it
  wear_store_shots.py png <raw> <out.png>   `screencap` raw -> 24-bit PNG, no alpha
  wear_store_shots.py find <ui.xml> <text>  centre "x y" of the node saying text
  wear_store_shots.py top <ui.xml> <text>   top edge of that node
  wear_store_shots.py stop <logcat.txt>     "id at" of the last Stop the watch logged

The data is fictional (Oakridge Electrical and its customers). Every time is
relative to --anchor-ms, the run's start, in the emulator's zone, so the
running session and the booking read like a morning's work. The words are
the phone app's English (assets/i18n), the keys its golden fixture carries.
"""
import argparse
import datetime
import json
import re
import struct
import sys
import zlib
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parent.parent
MIN = 60_000
HOUR = 60 * MIN


def english():
    keys = json.loads((ROOT / "test/fixtures/home_widgets/v1_watch.json").read_text())["strings"]
    en = json.loads((ROOT / "assets/i18n/en.json").read_text())
    pending = json.loads((ROOT / "assets/i18n/_app_pending.json").read_text())
    out = {}
    for key in keys:
        value = en.get(key) or pending.get(key)
        if not value:
            sys.exit(f"no English for {key}")
        out[key] = value
    return out


def projection(a):
    tz = ZoneInfo(a.tz)
    now = a.anchor_ms
    local_now = datetime.datetime.fromtimestamp(now / 1000, tz)

    def at_local(days, hh, mm):
        d = (local_now + datetime.timedelta(days=days)).replace(hour=hh, minute=mm, second=0, microsecond=0)
        return int(d.timestamp() * 1000)

    def floor(ms):
        return ms - ms % MIN

    # An 84-minute session, started off the minute as a real tap is, after
    # 70 minutes earlier today.
    running_since = floor(now - 84 * MIN) + 17_000
    today_done = 70 * 60
    first_today = running_since - today_done * 1000 - 20 * MIN
    wrist_until = floor(now + 30 * HOUR)
    valid_until = floor(now + 12 * HOUR)
    # A booking under way: from the top of this hour, 90 minutes.
    booking = dict(start=at_local(0, local_now.hour, 0), end=at_local(0, local_now.hour, 0) + 90 * MIN)

    kitchen = dict(companyId="co1", taskId="t1", title="Kitchen lighting install",
                   client="Maple Street Bakery", project="Renovation")

    def quick(task_id, title, client, last_worked):
        return dict(companyId="co1", taskId=task_id, title=title, client=client, project="",
                    quickStart=True, validUntil=valid_until, wristUntil=wrist_until, lastWorked=last_worked)

    booked = dict(companyId="co1", taskId="t4", title="Safety inspection", client="Northgate Storage",
                  project="", quickStart=False, booking=booking,
                  answers=[dict(answer="booking", startAt=booking["start"], wristUntil=booking["end"]),
                           dict(answer="now", wristUntil=booking["end"])])
    panel = quick("t2", "Panel upgrade", "Riverside Dental", at_local(-1, 15, 40))
    charger = quick("t3", "EV charger install", "Greenleaf Lofts", at_local(-2, 16, 10))
    marina = quick("t5", "Outdoor lighting repair", "Harbor Marina", at_local(-3, 11, 25))

    timers, results = [], []
    if a.scenario == "running":
        recent = [panel, charger, marina, booked]
        timers = [dict(kitchen, runningSince=running_since, workedSoFar=12600, estimate=28800, canStop=True,
                       inForm=False, stillOnItAt=running_since + 6 * HOUR)]
    else:
        stop_at = a.stop_at if a.scenario == "stopped" else floor(now - 2 * MIN)
        today_done += (stop_at - running_since) // 1000
        recent = [quick("t1", kitchen["title"], kitchen["client"], stop_at) | dict(project="Renovation"),
                  panel, booked, charger, marina]
        if a.scenario == "stopped":
            if not a.stop_id:
                sys.exit("stopped needs --stop-id")
            results = [{"id": a.stop_id, "kind": "stop", "outcome": "applied", "at": stop_at,
                        "companyId": "co1", "taskId": "t1", "from": running_since, "to": stop_at,
                        "handledAt": stop_at + 4000, "saved": True}]

    day = local_now.date().isoformat()
    written = max(now, a.stop_at or 0) + 5_000
    out = dict(
        v=1, writtenAt=written, signedIn=True, userId="u1", activeCompanyId="co1", rtl=False,
        names=True, faceNames=True, companies=[dict(id="co1", name="Oakridge Electrical")], strings=english(),
        timer=dict(v=1, enabled=True, watch=True, names=True, lockScreenNames=False, animate=True,
                   stillOnItAfter=21600, day=day, todayDone=today_done, todayStart=first_today,
                   lastStartDay=day, timers=timers, runningCount=len(timers), recent=recent),
        results=results,
    )
    json.dump(out, sys.stdout, ensure_ascii=False)


def png(a):
    """`screencap` without -p: a header (width, height, format[, colour space]) then RGBA rows."""
    raw = Path(a.raw).read_bytes()
    w, h, fmt = struct.unpack_from("<III", raw)
    size = w * h * 4
    header = len(raw) - size
    if fmt != 1 or header not in (12, 16):
        sys.exit(f"unexpected screencap: {w}x{h} format {fmt}, {len(raw)} bytes")
    pixels = raw[header:]
    rows = bytearray()
    for y in range(h):
        row = pixels[y * w * 4:(y + 1) * w * 4]
        rgb = bytearray(w * 3)
        rgb[0::3] = row[0::4]
        rgb[1::3] = row[1::4]
        rgb[2::3] = row[2::4]
        rows += b"\x00" + rgb

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    Path(a.out).write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))  # 8-bit RGB
        + chunk(b"IDAT", zlib.compress(bytes(rows), 9))
        + chunk(b"IEND", b"")
    )
    print(f"{w}x{h}")


def node(a):
    """The first node whose text is the text, else whose description starts with it, else either holding it."""
    xml = Path(a.xml).read_text(errors="replace")
    nodes = re.findall(r"<node [^>]*>", xml)

    def attr(n, k):
        m = re.search(rf' {k}="([^"]*)"', n)
        return (m.group(1) if m else "").replace("&amp;", "&").replace("&#39;", "'").replace("&quot;", '"')

    for match in (
        lambda n: attr(n, "text") == a.text,
        lambda n: attr(n, "content-desc").startswith(a.text),
        lambda n: a.text in attr(n, "text") or a.text in attr(n, "content-desc"),
    ):
        for n in nodes:
            if match(n):
                x1, y1, x2, y2 = map(int, re.findall(r"\d+", attr(n, "bounds")))
                print(f"{(x1 + x2) // 2} {(y1 + y2) // 2}" if a.cmd == "find" else y1)
                return
    sys.exit(1)


def stop(a):
    """The id and time of the last Stop the watch logged (DebugBridgeReceiver's dump)."""
    found = None
    for line in Path(a.log).read_text(errors="replace").splitlines():
        start = line.find("{")
        if "WristDebug" not in line or start < 0:
            continue
        try:
            command = json.loads(line[start:])
        except ValueError:
            continue
        if command.get("kind") == "stop":
            found = command
    if not found:
        sys.exit(1)
    print(found["id"], found["at"])


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    pr = sub.add_parser("projection")
    pr.add_argument("scenario", choices=["running", "idle", "stopped"])
    pr.add_argument("--tz", required=True)
    pr.add_argument("--anchor-ms", type=int, required=True)
    pr.add_argument("--stop-id")
    pr.add_argument("--stop-at", type=int)
    pr.set_defaults(run=projection)
    pg = sub.add_parser("png")
    pg.add_argument("raw")
    pg.add_argument("out")
    pg.set_defaults(run=png)
    for name in ("find", "top"):
        f = sub.add_parser(name)
        f.add_argument("xml")
        f.add_argument("text")
        f.set_defaults(run=node)
    st = sub.add_parser("stop")
    st.add_argument("log")
    st.set_defaults(run=stop)
    a = p.parse_args()
    a.run(a)


if __name__ == "__main__":
    main()
