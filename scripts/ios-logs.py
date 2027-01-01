#!/usr/bin/env python3
"""Reads what Send Logs on the iPhone sent: how each launch went, what froze the app and in which
functions, how touches and animations kept up, page loads, memory and the rest.

    python3 scripts/ios-logs.py list
    python3 scripts/ios-logs.py report [name, or a part of it; the latest if none] [--run RUN] [--top 12]
    python3 scripts/ios-logs.py report --folder <folder with info.json and app/>

Logs are fetched once over ssh into build/ios-logs. The server is RISE_IOS_HOST in
~/.config/rise/ios.env (docs/iOSLogs.md). Functions are named from the symbols scripts/ios-ota.py
keeps for each build in build/ios-ota/symbols, or --symbols <a dSYM>."""
import argparse
from collections import Counter, defaultdict
import datetime
import json
import os
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
KEPT = ROOT / "build/ios-logs"
SYMBOLS = ROOT / "build/ios-ota/symbols"
REMOTE = "/srv/rise-logs"


def settings():
    file = Path(os.environ.get("RISE_IOS_ENV", Path.home() / ".config/rise/ios.env"))
    lines = file.read_text().splitlines() if file.exists() else []
    found = dict(line.split("=", 1) for line in lines if "=" in line and not line.startswith("#"))
    return {**found, **{key: value for key, value in os.environ.items() if key.startswith("RISE_IOS_")}}


def ssh(command):
    host = settings().get("RISE_IOS_HOST") or sys.exit("RISE_IOS_HOST isn't set in ~/.config/rise/ios.env")
    return subprocess.run(["ssh", host, command], capture_output=True, text=True, check=True).stdout


def names():
    return sorted(Path(line).stem for line in ssh(f"ls -1 {REMOTE}/*.zip 2>/dev/null || true").split())


def fetch(part):
    matching = [name for name in names() if part in name] or sys.exit("No logs like that have come.")
    name = matching[-1]
    folder = KEPT / name
    if not (folder / "info.json").exists():
        folder.mkdir(parents=True, exist_ok=True)
        subprocess.run(["rsync", "-qa", f"{settings()['RISE_IOS_HOST']}:{REMOTE}/{name}/", str(folder)], check=True)
    return folder


class Symbols:
    """Names functions: the app's own from its build's symbols, the system's from Xcode's copy of the phone's libraries."""
    def __init__(self, info, given):
        self.app, self.known, self.libraries = None, {}, None
        uuid = info.get("binaryUUID", "")
        for dsym in [Path(given)] if given else sorted(SYMBOLS.glob("*.dSYM")) + sorted((ROOT / "build").glob("ios*/Build/Products/*/RiseiOS.app.dSYM")):
            for binary in (dsym / "Contents/Resources/DWARF").glob("*"):
                if uuid in subprocess.run(["dwarfdump", "--uuid", str(binary)], capture_output=True, text=True).stdout:
                    self.app = binary
        build = re.search(r"Build (\w+)", info.get("systemBuild", ""))
        support = Path.home() / "Library/Developer/Xcode/iOS DeviceSupport"
        if build and support.exists():
            self.libraries = next((folder / "Symbols" for folder in support.iterdir() if build[1] in folder.name), None)

    def atos(self, binary, base, offsets):
        """`offsets`, 500 at a time, as one name each."""
        offsets, named = sorted(offsets), {}
        for start in range(0, len(offsets), 500):
            part = offsets[start:start+500]
            out = subprocess.run(["atos", "-arch", "arm64", "-o", str(binary), "-l", hex(base), *[hex(base+offset) for offset in part]],
                                 capture_output=True, text=True).stdout.splitlines()
            named.update((offset, line) for offset, line in zip(part, out) if line and not line.startswith("0x"))
        return named

    def learn(self, frames):
        wanted = defaultdict(set)
        for frame in frames:
            if match := re.match(r"(.+?)\+0x([0-9a-f]+)", frame):
                wanted[match[1]].add(int(match[2], 16))
        for image, offsets in wanted.items():
            if image.startswith("RiseiOS") and self.app:
                named = self.atos(self.app, 0x100000000, offsets)
            elif self.libraries and (binary := next(self.libraries.rglob(image), None)):
                header = subprocess.run(["otool", "-arch", "arm64e", "-l", str(binary)], capture_output=True, text=True).stdout
                base = re.search(r"segname __TEXT\s+vmaddr (0x[0-9a-f]+)", header)
                named = self.atos(binary, int(base[1], 16), offsets) if base else {}
            else:
                named = {}
            for offset in offsets:
                if offset in named:
                    self.known[f"{image}+{hex(offset)}"] = self.tidy(named[offset])

    @staticmethod
    def tidy(name):
        name = re.sub(r" \(in [^)]*\)", "", name)
        name = re.sub(r"^(specialized |closure #\d+ (in|\([^)]*\) in) |partial apply for |@objc |thunk for )+", "", name)
        return re.sub(r" \+ \d+$", "", name)

    def name(self, frame):
        place = frame.split(" ")[0]
        if place in self.known:
            return self.known[place]
        rest = frame[len(place):].strip()
        return re.sub(r" \+ \d+$", "", rest) if rest and "<redacted>" not in rest else place


def table(rows, header):
    rows = [[str(cell) for cell in row] for row in rows]
    widths = [max(len(row[index]) for row in [header, *rows]) for index in range(len(header))]
    for row in [header, *rows]:
        print("  " + "  ".join(cell.ljust(width) if index == 0 else cell.rjust(width) for index, (cell, width) in enumerate(zip(row, widths))))


def seconds(ms):
    return f"{ms/1000:.2f} s" if ms >= 1000 else f"{ms:.0f} ms"


def percentile(values, share):
    values = sorted(values)
    return values[min(len(values)-1, int(len(values)*share))] if values else 0


def heading(text):
    print(f"\n{text}\n{'-'*len(text)}")


def idle(frames):
    """Waiting with nothing to do, rather than working: the run loop at rest."""
    return any("CFRunLoopServiceMachPort" in frame for frame in frames[:8])


def freezes(events, symbols, top, tree=0):
    hangs = [event for event in events if event["area"] == "hang"]
    symbols.learn({frame for hang in hangs for frame in hang["frames"]})
    print(f"  {len(hangs)} of a tenth of a second or more, {seconds(sum(hang['took'] for hang in hangs))} in all")
    blame, leaves = Counter(), Counter()
    for hang in hangs:
        hang["named"] = [symbols.name(frame) for frame in hang["frames"]]
        share = hang["took"]/max(1, sum(count for count, _ in hang["stacks"]))
        for count, places in hang["stacks"]:
            own = [hang["named"][place] for place in places if hang["frames"][place].startswith("RiseiOS")]
            for function in dict.fromkeys(own):
                blame[function] += share*count
            leaves[hang["named"][places[0]] if places else "?"] += share*count
    if blame:
        print("\n  Rise's functions the main thread was in, by time frozen (one inside another counts for both):")
        table([[name[:110], seconds(ms)] for name, ms in blame.most_common(top*2)], ["function", "frozen"])
        print("\n  What it was doing right then:")
        table([[name[:110], seconds(ms)] for name, ms in leaves.most_common(top)], ["function", "frozen"])
    if tree:
        print("\n  Through Rise, from the outside in:")
        root = {}
        for hang in hangs:
            share = hang["took"]/max(1, sum(count for count, _ in hang["stacks"]))
            for count, places in hang["stacks"]:
                own = [hang["named"][place] for place in reversed(places) if hang["frames"][place].startswith("RiseiOS")]
                node = root
                for function in [name for index, name in enumerate(own) if index == 0 or own[index-1] != name]+["("+hang["named"][places[0]][:60]+")" if places else "?"]:
                    entry = node.setdefault(function, [0.0, {}])
                    entry[0] += share*count
                    node = entry[1]

        def outline(node, depth):
            for name, (ms, inner) in sorted(node.items(), key=lambda entry: -entry[1][0]):
                if ms >= tree:
                    print(f"  {seconds(ms):>8}  {'  '*depth}{name[:150]}")
                    outline(inner, depth+1)
        outline(root, 0)
        return
    print("\n  The longest:")
    for hang in sorted(hangs, key=lambda hang: -hang["took"])[:top]:
        print(f"\n  {seconds(hang['took'])}  run {hang['run']}, {hang['began']/1000:.2f} s in ({clock(hang)}), {hang['samples']} samples")
        for count, places in hang["stacks"][:3]:
            own = [place for place in places if hang["frames"][place].startswith("RiseiOS")]
            # Where it is, then the way there through Rise; or, with little of Rise in it, through the system.
            shown = places[:3] + [place for place in own if place not in places[:3]][:7] if len(own) > 2 else places[:14]
            print(f"    {count*100//max(1, hang['samples'])}%  " + "\n         < ".join(hang["named"][place][:120] for place in shown))


def clock(event):
    return datetime.datetime.fromtimestamp(event["t"]).strftime("%a %H:%M:%S")


def keyboards(events, top):
    """New Page's panel against the keyboard, an opening a line: the height it opened for, what the keyboard did, and how far that moved it."""
    openings, current = [], {}
    for event in events:
        if event["name"] == "keyboard expected":
            current[event["run"]] = {"first": event, "steps": [], "settled": None}
            openings.append(current[event["run"]])
        elif event["name"] == "closed":
            current.pop(event["run"], None)
        elif event["name"] in ("keyboard", "keyboard settled") and event["run"] in current and "after" in event:
            own = current[event["run"]]
            own["steps"].append(event)
            if event["name"] == "keyboard settled":
                own["settled"] = event
    if not openings:
        return print("  Not opened, or by a build from before this was noted.")
    moved = [opening for opening in openings if any(abs(step["moved"]) >= 1 for step in opening["steps"])]
    print(f"  Opened {len(openings)} times; the keyboard moved the panel after it opened in {len(moved)}.")
    rows = []
    for opening in openings[-top*2:]:
        first, steps = opening["first"], opening["steps"]
        path = []
        for step in steps:
            if step["name"] == "keyboard" and (not path or path[-1][0] != step["height"]):
                path.append((step["height"], step["after"]))
        rows.append([first["run"], clock(first), f"{first['height']:.0f}" if first["height"] else "not known yet",
                     " > ".join(f"{height:.0f} @{seconds(after)}" for height, after in path) or "none",
                     f"{opening['settled']['height']:.0f} @{seconds(opening['settled']['after'])}" if opening["settled"] else "closed first",
                     " ".join(f"{step['moved']:+.0f}" for step in steps if abs(step["moved"]) >= 1) or "0"])
    table(rows, ["run", "opened", "sized for", "keyboard", "settled", "panel moved, pt"])


def report(folder, args):
    info = json.loads((folder / "info.json").read_text()) if (folder / "info.json").exists() else {}
    events = []
    for file in sorted((folder / "app").glob("*.jsonl")):
        for line in file.read_text(errors="replace").splitlines():
            try:
                events.append(json.loads(line))
            except ValueError:
                continue
    events.sort(key=lambda event: event["t"])
    if args.run:
        events = [event for event in events if event["run"].startswith(args.run)]
    by = defaultdict(list)
    for event in events:
        by[event["area"]].append(event)
    tabs = info.get("tabs", [])
    print(folder)
    print(f"Rise {info.get('version')} ({info.get('build')}) on {info.get('model')}, iOS {info.get('systemBuild') or info.get('system')}, sent {info.get('sent')}")
    if tabs:
        states = sorted((tab["stateBytes"] for tab in tabs), reverse=True)
        print(f"{len(tabs)} tabs and {info.get('privateTabs', 0)} private; {sum(tab['live'] for tab in tabs)} with a live page, "
              f"{sum(tab['picture'] for tab in tabs)} with a picture; page states {sum(states)/1e6:.1f} MB, the largest {states[0]/1e6:.2f} MB")
    for place, sizes in info.get("files", {}).items():
        print(f"{place}: " + ", ".join(f"{name} {size/1e6:.1f} MB" for name, size in sorted(sizes.items(), key=lambda entry: -entry[1])[:8] if size > 50_000))
    symbols = Symbols(info, args.symbols)
    if info and not symbols.app:
        print("No symbols for this build: Rise's own functions show as addresses.")

    heading("Runs")
    runs = defaultdict(list)
    for event in events:
        runs[event["run"]].append(event)
    rows = []
    for run, own in sorted(runs.items(), key=lambda entry: entry[1][0]["t"]):
        ended = own[-1]
        gone = [event["name"] for event in own if event["area"] == "app" and event["name"] in ("active", "inactive", "background", "terminating")]
        frozen = sum(event["took"] for event in own if event["area"] == "hang")
        memory = max([event.get("memory", 0) for event in own if event["area"] == "sample"], default=0)
        # Ending in front, without going to the background first, is a crash, a force quit, or iOS taking the memory back.
        rows.append([run, clock(own[0]), seconds((ended["t"]-own[0]["t"])*1000), seconds(frozen), f"{memory:.0f} MB",
                     "in front" if gone and gone[-1] in ("active", "inactive") else gone[-1] if gone else "launching"])
    table(rows[-args.top*2:], ["run", "began", "lasted", "frozen", "most memory", "last seen"])

    heading("Launches")
    steps = ["Session read", "Tabs made", "Tabs tracked", "Browser init", "Scene connect", "Browser appeared", "active", "Keyboard shown"]
    rows = []
    for run, own in list(sorted(runs.items(), key=lambda entry: entry[1][0]["t"]))[-args.top:]:
        first = {}
        for event in own:
            if event["area"] in ("launch", "app"):
                first.setdefault(event["name"], event)
        rows.append([run, first.get("Tabs made", {}).get("tabs", "-")] + [
            "-" if step not in first else seconds(first[step]["took"]) if "took" in first[step] else f"@{seconds(first[step]['ms'])}" for step in steps])
    table(rows, ["run", "tabs"]+[step.lower() for step in steps])

    heading("Freezes: the main thread busy, so nothing answers a touch")
    freezes(events, symbols, args.top, args.tree)
    if args.tree:
        return

    heading("Touches")
    touches = by["touch"]
    if touches:
        groups = defaultdict(list)
        for touch in touches:
            groups[(touch["screen"], touch["name"])].append(touch)
        rows = []
        for (screen, name), own in sorted(groups.items(), key=lambda entry: -max(touch["longestDelay"] for touch in entry[1]))[:args.top*2]:
            frames, dropped = sum(touch["frames"] for touch in own), sum(touch["dropped"] for touch in own)
            rows.append([f"{name} on {screen}", len(own), seconds(percentile([touch["delay"] for touch in own], 0.5)), seconds(max(touch["longestDelay"] for touch in own)),
                         seconds(max(touch["handling"] for touch in own)), f"{100*dropped/max(1, frames+dropped):.0f}%", seconds(max(touch["worstFrame"] for touch in own))])
        table(rows, ["touched", "times", "usual wait", "longest wait", "longest handling", "frames dropped", "worst frame"])

    heading("Main thread work that's too frequent to list, added up")
    work = defaultdict(lambda: [0, 0.0, 0.0])
    for event in by["work"]:
        for name, entry in event["work"].items():
            work[name][0] += entry["count"]; work[name][1] += entry["total"]; work[name][2] = max(work[name][2], entry["longest"])
    table([[name, count, seconds(total), f"{total/max(1, count):.1f} ms", seconds(longest)] for name, (count, total, longest)
           in sorted(work.items(), key=lambda entry: -entry[1][1])], ["work", "times", "in all", "each", "longest"])

    heading("Tabs, panels and pictures")
    groups = defaultdict(list)
    for event in by["tabs"]+by["panel"]+by["previews"]+by["sync"]:
        if "took" in event:
            groups[f"{event['name']} {event.get('panel', '')}".strip()].append(event["took"])
    table([[name, len(took), seconds(percentile(took, 0.5)), seconds(max(took))] for name, took in sorted(groups.items(), key=lambda entry: -max(entry[1]))[:args.top*2]],
          ["what", "times", "usually", "longest"])

    heading("New Page's keyboard")
    keyboards(by["panel"], args.top)

    heading("Pages")
    finished = [event for event in by["page"] if event["name"] == "finished" and "took" in event]
    print(f"  {len(finished)} loaded, usually in {seconds(percentile([event['took'] for event in finished], 0.5))}; "
          + ", ".join(f"{count} {name}" for name, count in Counter(event["name"] for event in by["page"]).items() if name in ("failed", "process ended")))
    table([[event["url"][:90], seconds(event["took"])] for event in sorted(finished, key=lambda event: -event["took"])[:args.top]], ["slowest", "took"])

    heading("The phone")
    samples = by["sample"]
    if samples:
        print(f"  Memory {min(s['memory'] for s in samples):.0f} to {max(s['memory'] for s in samples):.0f} MB, least left {min(s['available'] for s in samples):.0f} MB; "
              f"processor usually {percentile([s['cpu'] for s in samples], 0.5):.0f}%, at most {max(s['cpu'] for s in samples):.0f}%; "
              f"heat {dict(Counter(s['thermal'] for s in samples))}; low power {sum(s['lowPower'] for s in samples)} of {len(samples)} samples")
        print(f"  The main thread took {seconds(percentile([s['mainWait'] for s in samples], 0.5))} to answer usually, {seconds(max(s['mainWait'] for s in samples))} at most")
    print("  " + (", ".join(f"{count}× {name}" for name, count in Counter(event["name"] for event in by["app"]).items()) or "nothing"))
    metrics = list((folder / "metrics").glob("*")) if (folder / "metrics").exists() else []
    print(f"  iOS's own reports: {sum('day' in file.name for file in metrics)} days, {sum('diagnostic' in file.name for file in metrics)} diagnostics")
    system = folder / "system.log"
    if system.exists():
        lines = system.read_text(errors="replace").splitlines()
        wrong = Counter(re.sub(r"0x[0-9a-f]+|\d+", "#", line.split(" ", 3)[-1])[:130] for line in lines if re.match(r"\S+ (error|fault) ", line))
        print(f"  System log: {len(lines)} lines, {sum(wrong.values())} errors")
        for line, count in wrong.most_common(6):
            print(f"    {count}× {line}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["list", "fetch", "report"])
    parser.add_argument("name", nargs="?", default="")
    parser.add_argument("--folder", type=Path)
    parser.add_argument("--symbols")
    parser.add_argument("--run")
    parser.add_argument("--top", type=int, default=10)
    parser.add_argument("--tree", type=int, default=0, metavar="MS", help="only the freezes, as the calls that led to them, down to this many ms")
    args = parser.parse_args()
    if args.action == "list":
        print("\n".join(names()) or "None have come yet.")
        return
    folder = args.folder or fetch(args.name)
    print(folder) if args.action == "fetch" else report(folder, args)


if __name__ == "__main__":
    main()
