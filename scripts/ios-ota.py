#!/usr/bin/env python3
"""Builds Rise for the iPhone and puts it on its install page, to install from anywhere:

    python3 scripts/ios-ota.py "What changed" "Something else that changed"

Each argument is a line of notes. The page and its link stay the same; each run replaces the build
behind them and says when, and what changed. Its place is RISE_IOS_HOST and RISE_IOS_SITE in
~/.config/rise/ios.env, and the iPhone's UDID RISE_IOS_DEVICE (docs/iOSLogs.md). Builds are Release, signed for development with the
iPhone in the profile, as ad hoc signing can't carry the default-browser entitlement, and use the
Production iCloud data the Mac does. They're the only builds with Send Logs: its token is read from
the server as they're made, and kept nowhere else. --local stops before publishing."""
import argparse
import datetime
import html
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import urllib.parse
import urllib.request
import importlib.util

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "build/ios-ota"
FOLDER = "/srv/rise"
BUNDLE = "dev.bartosz.Rise.iOS"
spec = importlib.util.spec_from_file_location("ios_logs", ROOT / "scripts/ios-logs.py")
logs = importlib.util.module_from_spec(spec)
spec.loader.exec_module(logs)


def run(*command, log=None):
    if not log:
        done = subprocess.run(command, capture_output=True, text=True)
        if done.returncode:
            sys.exit(f"{command[0]} failed: {(done.stderr or done.stdout).strip()}")
        return done.stdout
    with open(log, "w") as output:
        done = subprocess.run(command, cwd=ROOT, stdout=output, stderr=subprocess.STDOUT)
    if done.returncode:
        errors = [line for line in Path(log).read_text(errors="replace").splitlines() if "error:" in line]
        sys.exit("\n".join(errors[:20] or ["It failed."]) + f"\nAll of it is in {log}")


def make(build, site, device):
    token = logs.ssh("sudo sed -n 's/^RISE_LOGS_TOKEN=//p' /etc/rise-logs.env").strip() or sys.exit("The server has no token for logs.")
    archive = OUT / "Rise.xcarchive"
    for old in [archive, OUT / "export"]:
        shutil.rmtree(old, ignore_errors=True)
    print(f"Building {build}…", flush=True)
    run("xcodebuild", "-project", str(ROOT / "Apps/iOS/Rise.xcodeproj"), "-scheme", "RiseiOS", "-configuration", "Release",
        "-destination", "generic/platform=iOS", "-derivedDataPath", str(OUT / "DerivedData"), "-archivePath", str(archive), "-jobs", "8",
        "-allowProvisioningUpdates", "RISE_CLOUDKIT_ENVIRONMENT=Production", f"CURRENT_PROJECT_VERSION={build}",
        f"RISE_LOGS_URL={site}/logs", f"RISE_LOGS_TOKEN={token}", "archive", log=OUT / "archive.log")
    options = OUT / "ExportOptions.plist"
    options.write_bytes(plistlib.dumps({"method": "debugging", "signingStyle": "automatic", "teamID": "7CAU3XFRLQ",
                                        "iCloudContainerEnvironment": "Production", "compileBitcode": False, "thinning": "<none>"}))
    run("xcodebuild", "-exportArchive", "-archivePath", str(archive), "-exportOptionsPlist", str(options), "-exportPath", str(OUT / "export"),
        "-allowProvisioningUpdates", log=OUT / "export.log")
    package = next((OUT / "export").glob("*.ipa"))
    check(package, build, device)
    symbols = logs.SYMBOLS / f"{build}.dSYM"
    shutil.rmtree(symbols, ignore_errors=True)
    shutil.copytree(archive / "dSYMs/RiseiOS.app.dSYM", symbols)
    return package


def check(package, build, device):
    with tempfile.TemporaryDirectory(prefix="rise-ipa-") as folder:
        run("ditto", "-xk", str(package), folder)
        app = next(Path(folder, "Payload").glob("*.app"))
        info = plistlib.loads((app / "Info.plist").read_bytes())
        run("codesign", "--verify", "--deep", "--strict", str(app))
        rights = plistlib.loads(run("codesign", "-d", "--entitlements", "-", "--xml", str(app)).encode())
        profile = run("security", "cms", "-D", "-i", str(app / "embedded.mobileprovision"))
        for wrong, why in [(info["CFBundleVersion"] != build, "it has the wrong build number"), (info["CFBundleIdentifier"] != BUNDLE, "it isn't Rise"),
                           (device not in profile, "the iPhone isn't in its profile"), (not rights.get("com.apple.developer.web-browser"), "it can't be the default browser"),
                           (rights.get("com.apple.developer.icloud-container-environment") != "Production", "its iCloud data isn't Production's"),
                           (not info.get("RiseLogsToken"), "it has no Send Logs")]:
            if wrong:
                sys.exit(f"Not published: {why}.")


def page(history, site):
    def notes(entry):
        return "<ul>" + "".join(f"<li>{html.escape(note)}</li>" for note in entry["notes"]) + "</ul>" if entry["notes"] else ""

    def when(entry):
        return f'<b class="when" data-at="{entry["at"]}">{datetime.datetime.fromisoformat(entry["at"]).strftime("%A %-d %B, %H:%M")} UTC</b>'
    latest = history[0]
    manifest = urllib.parse.quote(f"{site}/manifest.plist?b={latest['build']}", safe="")
    earlier = "".join(f"<li>{when(entry)}{notes(entry)}</li>" for entry in history[1:])
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="color-scheme" content="light dark">
<meta name="robots" content="noindex">
<title>Rise</title>
<style>
  :root {{ --bg:#fff; --fg:#111; --dim:#6e6e73; --line:rgba(0,0,0,.08); --button:#111; --buttonfg:#fff; }}
  @media (prefers-color-scheme: dark) {{ :root {{ --bg:#1c1c1e; --fg:#f2f2f2; --dim:#9a9aa0; --line:rgba(255,255,255,.1); --button:#f2f2f2; --buttonfg:#111; }} }}
  * {{ box-sizing:border-box; }}
  body {{ margin:0 auto; background:var(--bg); color:var(--fg); font:17px/1.4 -apple-system, system-ui, sans-serif; padding:max(28px, env(safe-area-inset-top)) 22px 40px; max-width:560px; }}
  h1 {{ font-size:34px; letter-spacing:-.03em; margin:0 0 4px; }}
  h2 {{ font-size:15px; font-weight:600; color:var(--dim); margin:28px 0 8px; }}
  .updated {{ color:var(--dim); margin:0 0 26px; }}
  b {{ font-weight:600; color:var(--fg); }}
  a.install {{ display:block; text-align:center; background:var(--button); color:var(--buttonfg); text-decoration:none; font-weight:600; font-size:18px; padding:16px; border-radius:16px; }}
  a.install:active {{ opacity:.7; }}
  .meta {{ color:var(--dim); font-size:14px; text-align:center; margin:10px 0 30px; }}
  ul {{ margin:6px 0 0; padding-left:20px; }}
  li {{ margin:4px 0; }}
  ol {{ list-style:none; padding:0; margin:0; }}
  ol > li {{ border-top:1px solid var(--line); padding:12px 0; margin:0; }}
  .ago {{ color:var(--dim); font-weight:400; }}
</style>
</head>
<body>
<h1>Rise</h1>
<p class="updated">Last updated {when(latest)}</p>
<a class="install" href="itms-services://?action=download-manifest&url={manifest}">Install</a>
<p class="meta">Build {latest['build']} · {latest['bytes']/1e6:.0f} MB · open in Safari on the iPhone</p>
{f'<h2>What changed</h2>{notes(latest)}' if latest['notes'] else ''}
{f'<h2>Earlier</h2><ol>{earlier}</ol>' if earlier else ''}
<script>
  // In this phone's own time, with how long ago, kept current while the page is open.
  function ago(time) {{
    const m = Math.round(Math.max(0, Date.now() - time) / 60000);
    if (m < 1) return "just now";
    if (m < 60) return m + (m == 1 ? " minute ago" : " minutes ago");
    const h = Math.round(m / 60);
    if (h < 48) return h + (h == 1 ? " hour ago" : " hours ago");
    return Math.round(h / 24) + " days ago";
  }}
  function refresh() {{
    document.querySelectorAll("[data-at]").forEach(el => {{
      const time = new Date(el.dataset.at);
      el.textContent = time.toLocaleString("en-GB", {{ weekday: "long", day: "numeric", month: "long", hour: "2-digit", minute: "2-digit" }});
      const tag = document.createElement("span"); tag.className = "ago"; tag.textContent = " · " + ago(time); el.append(tag);
    }});
  }}
  refresh(); setInterval(refresh, 30000);
</script>
</body>
</html>
"""


def publish(package, build, notes, host, site):
    name, size = f"rise-{build}.ipa", package.stat().st_size
    history = json.loads(logs.ssh(f"cat {FOLDER}/history.json 2>/dev/null || echo '[]'"))
    history = [{"build": build, "at": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"), "bytes": size, "notes": notes}, *history][:15]
    staged = OUT / "site"
    shutil.rmtree(staged, ignore_errors=True)
    staged.mkdir(parents=True)
    (staged / "history.json").write_text(json.dumps(history, indent=1))
    (staged / "index.html").write_text(page(history, site))
    (staged / "manifest.plist").write_bytes(plistlib.dumps({"items": [{
        "assets": [{"kind": "software-package", "url": f"{site}/{name}"}],
        "metadata": {"bundle-identifier": BUNDLE, "bundle-version": build, "kind": "software", "title": "Rise"}}]}))
    print(f"Uploading {size/1e6:.0f} MB…", flush=True)
    # The build first, then where it is, then the page, so the page never points at a build that isn't all there.
    run("rsync", "-q", str(package), f"{host}:{FOLDER}/{name}")
    run("rsync", "-q", *[str(staged / file) for file in ["manifest.plist", "history.json"]], f"{host}:{FOLDER}/")
    run("rsync", "-q", str(staged / "index.html"), f"{host}:{FOLDER}/")
    logs.ssh(f"ls -1t {FOLDER}/rise-*.ipa | tail -n +3 | xargs -r rm -f")
    request = urllib.request.Request(f"{site}/{name}", method="HEAD")
    if int(urllib.request.urlopen(request).headers["Content-Length"]) != size or build not in urllib.request.urlopen(f"{site}/").read().decode():
        sys.exit("It was uploaded, but isn't being served.")
    print(f"Live: {site}/  (build {build})")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("notes", nargs="*")
    parser.add_argument("--local", action="store_true")
    args = parser.parse_args()
    settings = logs.settings()
    host, site = settings.get("RISE_IOS_HOST"), settings.get("RISE_IOS_SITE", "").rstrip("/")
    device = settings.get("RISE_IOS_DEVICE")
    if not host or not site or not device:
        sys.exit("RISE_IOS_HOST, RISE_IOS_SITE and RISE_IOS_DEVICE go in ~/.config/rise/ios.env")
    OUT.mkdir(parents=True, exist_ok=True)
    build = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d.%H%M")
    package = make(build, site, device)
    print(package) if args.local else publish(package, build, args.notes, host, site)


if __name__ == "__main__":
    main()
