"""Rise's features on Chromium pages in an actual Rise window.

    python3 scripts/test-chromium-live.py [peek|features|extensions|upgrade|profile|settings|passkeys|scripts|app|float|floatfilm|capture|tools|youtube|media|devtools|certificates|calls|permissions|access|securitykeys|path/to/Check.swift]

peek: Peek's motion, frame by frame (Tests/Live/ChromiumPeekBenchmarks.swift).
features: history after a relaunch, downloads, find, permissions, picture in picture and the
tab's media and sound (Tests/Live/ChromiumFeatureChecks.swift), with pages served from two local
sites so one can hold a frame of the other.
extensions: a test extension's background, content script, popup, buttons and shortcuts in Rise's
pages, and the Chrome Web Store: Rise's Add to Rise button in sight on a listing, opened directly or
reached through the store's own pages, and installing through Rise's sheet
(Tests/Live/ChromiumExtensionChecks.swift). It needs the network.
upgrade: a profile the previous release made opens intact in this build, with its cookies and an
extension it installed from the Web Store (Tests/Live/ChromiumUpgradeChecks.swift). The previous
release (RISE_UPGRADE_FROM=<version>, or the latest v* tag) makes it first, with its own engine and
its own code, from its tag and its disk image (build/releases, or its GitHub release), running
Tests/Live/ChromiumUpgradeSeed.swift. Run it on every engine update: a new engine can drop what an
older one kept, as Chromium 158 dropped the cookies and extensions of profiles outside its default
folder. It needs the network.
devtools: DevTools' menus, close button, device mode, downloads, saving and choosing files
(Tests/Live/ChromiumDevToolsChecks.swift).
certificates: a site asking for a client certificate gets macOS's chooser, on a local site and on
client.badssl.com (Tests/Live/ChromiumClientCertificateChecks.swift). It puts a test identity, and
badssl.com's public client certificate, in a keychain of its own for the run (not the login keychain),
granted to Rise's signing team so nothing asks for a password, and deletes that keychain after.
calls: a call's own floating window, as Meet's, opens by itself as its tab is left, and Rise's
Automatic PiP turns it off and on (Tests/Live/ChromiumCallChecks.swift), on a page served locally at
Meet's address, with Chromium's made-up camera.
permissions: a site's permission request, as a card under its icon in the page bar, answered with real
clicks, and what Chrome keeps of each answer, Allow This Time's until the site is left
(Tests/Live/ChromiumPermissionChecks.swift), on pages served and with a camera made up as calls' are.
access: the rest a site asks for on that card: several downloads, the clipboard (read, never shown or
changed), devices on the network and apps on this Mac, which are two servers of the check's own
(Tests/Live/ChromiumAccessChecks.swift).
scripts: Rise's page scripts and messages, in frames of both sites (Tests/Live/ChromiumScriptChecks.swift).
profile: a copy of the everyday profile (~/Library/Application Support/Rise, or RISE_PROFILE_SOURCE)
opens intact in this build (Tests/Live/ChromiumProfileCopyChecks.swift), with its key from Rise's
Keychain item, as Rise opens it, and offline: every site's address is a local server, which notes
only the names of the cookies it's sent, never their values. The cookies of the profile's sites
reach it, their pages still read their own cookies, local storage and IndexedDB, its Web Store
extensions stay installed, and its cookies, saved passwords, history, extension settings and site
settings are all still there once it quits. Run it on every engine update before the everyday Rise
opens on the new engine; RISE_PROFILE_RESULTS=<file> keeps the counts (no values), to compare two
engines' runs. The copy is deleted afterwards, whatever happens, as it holds the profile's
sign-ins. It needs Rise's signing identity, as the Keychain only gives Rise's key to Rise.
settings: Rise's sections, rows, menu items and About in rise://settings, and Chrome's pages Rise's
patches change: Search with site search, the top level, clearing browsing data and choosing a search
engine (Tests/Live/ChromiumSettingsPagesChecks.swift). Its settings-structure.json, in RISE_PEEK_OUT,
lists the menu, sections and row counts, to compare two engines. Run it on every engine update.
passkeys: Real provisioned-platform availability, relying-party isolation and cancellation, without
creating a passkey or completing biometric authentication (Tests/Live/ChromiumPasskeyChecks.swift).
securitykeys: a site's request for a security key on Rise's card, from being asked for to its PIN, the
accounts on it and cancelling, and Use Security Key First, with a stand-in for a password manager's
extension in the way (Tests/Live/ChromiumSecurityKeyChecks.swift), with a virtual key made through
DevTools, so none is needed.
app: Rise's menus, Dock, links from other apps and quitting (Tests/Live/ChromiumAppChecks.swift).
tools: Page Assistant, hover cards, Copy Text from Page Image, Share Page, the tab switcher and Smart
Rename (Tests/Live/ChromiumToolChecks.swift).
floatfilm: what's on the screen as a video floats and goes back, by recording Rise's own windows,
out of sight, while a clip whose every frame shows its number plays: the video never stops for
long enough to see, no old picture shows, and the page never turns black or blank
(Tests/Live/ChromiumFloatingVideoFilmChecks.swift). What runs it needs screen recording.
youtube: Rise's floating YouTube player (Tests/Live/ChromiumYouTubeChecks.swift), on a YouTube page
served locally. media: any site's floating video, the tab's media and sound buttons, page full
screen, Gmail's and Proton Mail's inbox readers, someone's calendar from Schedule 1:1 in their
Google profile card, pausing downloads, what Page Assistant reads, site search learning,
the swipe's page probe and hard reloads (Tests/Live/ChromiumMediaChecks.swift). Both are tests written for XCTest
(Tests/Live/LiveXCTest.swift), with pages at the addresses they name (scripts/live-fixture-server.py).

Nothing comes up on the screen: the checks' windows stay under the desktop picture, where they draw,
take the checks' clicks and can be photographed by number, and the app in front stays in front
(Tests/Offstage/Offstage.m). RISE_ONSCREEN=1 shows them, for what needs the real screen: native full
screen, pop-up menus, photographs of an area of the screen, and the pointer itself. Whoever's at the
Mac loses the keyboard to it, so ask them first.

Chromium only runs from an app bundle with its helpers, so the check runs as the main program of
a copy of build/Rise.app (made by ./scripts/build.sh with the engine built), or of the app at
RISE_LIVE_APP. Frames are kept in RISE_PEEK_OUT, or a temporary folder that's removed afterwards."""
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import socket
import tempfile
import time

checks = {"peek": "ChromiumPeekBenchmarks.swift", "features": "ChromiumFeatureChecks.swift", "extensions": "ChromiumExtensionChecks.swift",
          "upgrade": "ChromiumUpgradeChecks.swift", "passkeys": "ChromiumPasskeyChecks.swift",
          "float": "ChromiumFloatingVideoChecks.swift", "floatfilm": "ChromiumFloatingVideoFilmChecks.swift", "capture": "ChromiumCaptureChecks.swift", "tools": "ChromiumToolChecks.swift",
          "youtube": "ChromiumYouTubeChecks.swift", "media": "ChromiumMediaChecks.swift",
          "scripts": "ChromiumScriptChecks.swift", "app": "ChromiumAppChecks.swift", "devtools": "ChromiumDevToolsChecks.swift",
          "certificates": "ChromiumClientCertificateChecks.swift", "profile": "ChromiumProfileCopyChecks.swift",
          "settings": "ChromiumSettingsPagesChecks.swift", "calls": "ChromiumCallChecks.swift",
          "permissions": "ChromiumPermissionChecks.swift", "access": "ChromiumAccessChecks.swift",
          "securitykeys": "ChromiumSecurityKeyChecks.swift"}
check = sys.argv[1] if len(sys.argv) > 1 else "peek"
# Checks written as XCTest cases, with pages at the HTTPS addresses they name.
fixtures = check in ("youtube", "media")
# Those, and the others with pages at such addresses.
serves_fixtures = fixtures or check in ("calls", "permissions", "access")
fixture_hosts = ["www.youtube.com", "youtube.com", "videos.example", "other.example", "media.example",
                 "fullscreen.example", "example.com", "vimeo.com", "mail.google.com", "mail.proton.me", "calendar.google.com", "github.com", "lamps.example", "runs.example",
                 "chat.google.com", "contacts.google.com", "clients6.google.com", "meet.google.com"]
if check not in checks and not check.endswith(".swift"):
    raise SystemExit(f"Unknown check {check}; choose from {', '.join(checks)}.")

root = Path(__file__).resolve().parents[1]
app = Path(os.environ["RISE_LIVE_APP"]).resolve() if os.environ.get("RISE_LIVE_APP") else root / "build/Rise.app"
if not (app / "Contents/Frameworks/Chromium Framework.framework").exists():
    raise SystemExit(f"{app.name} has no Chromium; build the engine and run ./scripts/build.sh first.")
sdk = subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-version"], text=True).strip()
linker = ["-Xlinker", "-platform_version", "-Xlinker", "macos", "-Xlinker", "14.0", "-Xlinker", sdk]
# The probe links individual objects from SwiftPM's native layout. Keep that build separate
# from Xcode 27's default Swift Build layout used by the app and unit tests.
build_path = ".build/chromium-live"
subprocess.run(["swift", "build", "--build-system", "native", "--build-tests", "--jobs", os.environ.get("RISE_BUILD_JOBS", "4"), "--build-path", build_path, *linker], cwd=root, check=True)
debug = root / build_path / "debug"
sources = {path.name for path in (root / "Sources/Rise").glob("*.swift")} - {"RiseApp.swift"}
objects = [str(path) for path in (debug / "Rise.build").glob("*.swift.o")
           if path.name[:-2] in sources or path.name == "resource_bundle_accessor.swift.o"]
objects += [str(path) for path in (debug / "RiseCore.build").glob("*.o")]
# Only objects whose sources are still there: a build keeps those of files since removed.
engine_sources = {path.name for path in (root / "Sources/RiseChromium").glob("*.m")}
objects += [str(path) for path in (debug / "RiseChromium.build").glob("*.o") if path.name[:-2] in engine_sources]
# Keeps the check's windows under the desktop picture, and the app in front in front (Tests/Offstage/Offstage.m).
objects += [str(path) for path in (debug / "Offstage.build").glob("*.o")]
# The engine itself: the fork's framework, as the app has it.
engine_linking = ["-F", str(app / "Contents/Frameworks"), "-framework", "Chromium Framework", "-framework", "Sparkle",
                   "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]

keep = os.environ.get("RISE_PEEK_OUT")
folder = Path(keep) if keep else Path(tempfile.mkdtemp(prefix="rise-chromium-peek-"))
folder.mkdir(parents=True, exist_ok=True)
bundle_id = subprocess.run(["defaults", "read", str(app / "Contents/Info"), "CFBundleIdentifier"],
                           capture_output=True, text=True).stdout.strip() or "dev.bartosz.Rise"
if check == "upgrade":
    # The previous release makes a profile with its own engine and code, from its tag and its disk
    # image, in folder/previous; this build's check then opens it.
    previous = os.environ.get("RISE_UPGRADE_FROM") or subprocess.run(
        ["git", "describe", "--tags", "--abbrev=0", "--match", "v*"], cwd=root, capture_output=True, text=True, check=True).stdout.strip()
    previous = previous.removeprefix("v")
    release = Path(tempfile.mkdtemp(prefix=f"rise-upgrade-{previous}-"))
    source = release / "source"
    subprocess.run(["git", "worktree", "add", "--detach", str(source), f"v{previous}"], cwd=root, check=True, capture_output=True)
    try:
        image = root / f"build/releases/Rise-{previous}.dmg"
        if not image.exists():
            subprocess.run(["gh", "release", "download", f"v{previous}", "--pattern", image.name, "--dir", str(release)], cwd=root, check=True)
            image = release / image.name
        mount = release / "mount"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", "-nobrowse", "-readonly", "-mountpoint", str(mount), str(image)], check=True, capture_output=True)
        try:
            subprocess.run(["ditto", str(mount / "Rise.app"), str(source / "build/Rise.app")], check=True)
        finally:
            subprocess.run(["hdiutil", "detach", str(mount)], capture_output=True)
        # It goes by the name of the app being checked, so a throwaway copy's keeps it from the everyday
        # Rise's settings too, and stays as far out of sight as this checkout's checks do: releases up to
        # 0.1.14 open System Settings as they start.
        subprocess.run(["plutil", "-replace", "CFBundleIdentifier", "-string", bundle_id, str(source / "build/Rise.app/Contents/Info.plist")], check=True)
        if (source / "Tests/Offstage/Offstage.m").exists():
            shutil.copy(root / "Tests/Offstage/Offstage.m", source / "Tests/Offstage/Offstage.m")
        seed = source / "ChromiumUpgradeSeed.swift"
        shutil.copy(root / "Tests/Live/ChromiumUpgradeSeed.swift", seed)
        shutil.rmtree(folder / "previous", ignore_errors=True)
        # Its code links against its own engine, the one in its app, where Package.swift looks for one.
        engine = release / "engine/fork/src/out/Official/Chromium.app/Contents"
        engine.mkdir(parents=True)
        (engine / "Frameworks").symlink_to(source / "build/Rise.app/Contents/Frameworks")
        seeding = {key: value for key, value in os.environ.items() if key not in ("RISE_LIVE_APP", "RISE_PEEK_OUT")}
        seeding["RISE_CHROMIUM_ROOT"] = str(release / "engine")
        print(f"Rise {previous} makes the profile")
        if subprocess.run([sys.executable, str(source / "scripts/test-chromium-live.py"), str(seed)],
                          env=dict(seeding, RISE_PEEK_OUT=str(folder / "previous"))).returncode:
            sys.exit(f"Rise {previous} couldn't make its profile")
        (folder / "previous/version").write_text(previous)
    finally:
        subprocess.run(["git", "worktree", "remove", "--force", str(source)], cwd=root, capture_output=True)
        shutil.rmtree(release, ignore_errors=True)
probe = folder / "RiseProbe.app"
shutil.rmtree(probe, ignore_errors=True)
started = time.time()
subprocess.run(["ditto", str(app), str(probe)], check=True)
# The probe takes Rise's name, so Chromium finds the helpers as "Rise Helper".
executable = probe / "Contents/MacOS/Rise"
subprocess.run(["swiftc", "-target", f"{platform.machine()}-apple-macos14.0", "-parse-as-library", "-module-name", "ChromiumPeekCheck",
                str(Path(check) if check.endswith(".swift") else root / "Tests/Live" / checks[check]),
                *([str(root / "Tests/Live/LiveXCTest.swift")] if fixtures else []), "-I", str(debug / "Modules"),
                "-Xcc", f"-fmodule-map-file={debug / 'RiseChromium.build/module.modulemap'}",
                "-I", str(root / "Sources/RiseChromium/include"), *objects, *engine_linking,
                *linker, "-o", str(executable)], cwd=root, check=True)
# A check that needs it says so in its opening comment, as how to run it.
check_source = Path(check) if check.endswith(".swift") else root / "Tests/Live" / checks[check]
asks_stable = "RISE_LIVE_STABLE_SIGNING=1" in "".join(check_source.read_text().splitlines(keepends=True)[:8])
if check in ("passkeys", "certificates", "profile") or asks_stable or os.environ.get("RISE_LIVE_STABLE_SIGNING") == "1":
    # An ad-hoc probe cannot exercise macOS's real keychain entitlement checks. Use Rise's
    # normal certificate and provisioning profile, including RISE_SIGNING_* overrides.
    # For certificates, its team is what the test keychain grants its keys to: an ad-hoc
    # signature changes with every build, so macOS would ask for the password on each run.
    subprocess.run([sys.executable, str(root / "scripts/sign-app.py"), str(probe)], check=True)
else:
    subprocess.run(["codesign", "--force", "--sign", "-", str(executable)], check=True, capture_output=True)
    subprocess.run(["codesign", "--force", "--sign", "-", str(probe)], check=True, capture_output=True)
environment = dict(os.environ, RISE_PEEK_OUT=str(folder), PACKAGE_RESOURCE_BUNDLE_PATH=str(debug))
arguments, servers = [], []
if check in ("features", "float") or check.endswith(".swift"):
    # A short clip with sound.
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=30", "-f", "lavfi",
                    "-i", "sine=frequency=440", "-t", "30", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac",
                    "-shortest", str(folder / "clip.mp4")], check=True)
if check == "floatfilm":
    # Every frame shows its own number, at 60 fps: white, black, twelve bits, and two to check them by, in two rows of eight.
    block = "(X+8*Y)"
    number = (f"if(eq({block},0),1,if(eq({block},1),0,if(lt({block},14),mod(floor(N/pow(2,{block}-2)),2),"
              f"if(eq({block},14),1-mod(N,2),1-mod(floor(N/32),2)))))")
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i",
                    f"nullsrc=s=8x2:r=60,format=gray,geq=lum='20+215*{number}',scale=1280:720:flags=neighbor,setsar=1,format=yuv420p",
                    "-f", "lavfi", "-i", "sine=frequency=330", "-t", "30", "-c:v", "libx264", "-preset", "veryfast", "-c:a", "aac",
                    "-shortest", str(folder / "numbered.mp4")], check=True)
if check in ("features", "scripts", "float", "floatfilm", "capture", "tools", "passkeys", "devtools", "upgrade", "access", "securitykeys") or check.endswith(".swift"):
    # Two sites: localhost and 127.0.0.1 are different sites.
    ports = []
    for _ in range(2):
        with socket.socket() as probe_socket:
            probe_socket.bind(("127.0.0.1", 0)); ports.append(probe_socket.getsockname()[1])
    # Each server's requests go in a log the checks read, to see what was fetched.
    servers = [subprocess.Popen([sys.executable, "-u", "-m", "http.server", str(port), "--bind", "127.0.0.1", "--directory", str(folder)],
                                stdout=subprocess.DEVNULL, stderr=open(folder / f"server-{index}.log", "w"))
               for index, port in enumerate(ports)]
    environment["RISE_CHECK_PORTS"] = ",".join(map(str, ports))
if check == "upgrade":
    # The site's storage is its origin's, port and all: serve the seed's origin again for it.
    import json
    try:
        origin = json.loads((folder / "previous/seed.json").read_text()).get("origin")
    except (OSError, ValueError):
        origin = None
    if origin:
        servers.append(subprocess.Popen([sys.executable, "-u", "-m", "http.server", origin.rsplit(":", 1)[1], "--bind", "127.0.0.1",
                                         "--directory", str(folder)], stdout=subprocess.DEVNULL, stderr=open(folder / "server-origin.log", "w")))
        environment["RISE_UPGRADE_ORIGIN"] = origin
if check == "features" or check.endswith(".swift"):
    # Media plays without a click, and the camera is Chromium's made-up one, so no real camera is asked for.
    # rise-check.test is an ordinary site to the filter lists, which leave local addresses alone.
    arguments = ["--autoplay-policy=no-user-gesture-required", "--use-fake-device-for-media-stream",
                 "--host-resolver-rules=MAP rise-check.test 127.0.0.1, MAP *.rise-check.test 127.0.0.1, MAP other-check.test 127.0.0.1, MAP pagead2.googlesyndication.com 127.0.0.1"]
if serves_fixtures:
    # One HTTPS server for every fixture address, with a certificate made for the run.
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=rise-check",
                    "-keyout", str(folder / "fixture-key.pem"), "-out", str(folder / "fixture-cert.pem")], check=True, capture_output=True)
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0)); secure_port = probe_socket.getsockname()[1]
    servers.append(subprocess.Popen([sys.executable, "-u", str(root / "scripts/live-fixture-server.py"), str(folder), str(secure_port),
                                     str(folder / "fixture-cert.pem"), str(folder / "fixture-key.pem")],
                                    stdout=subprocess.DEVNULL, stderr=open(folder / "fixture-server.log", "w")))
    arguments = ["--autoplay-policy=no-user-gesture-required", "--ignore-certificate-errors",
                 "--host-resolver-rules=" + ", ".join(f"MAP {host} 127.0.0.1:{secure_port}" for host in fixture_hosts)]
    if check in ("calls", "permissions"):
        arguments.append("--use-fake-device-for-media-stream")
    if check == "access":
        # The sites are out on the web, the first of the two local servers is a device on the network,
        # and the second is this Mac's own.
        arguments.append(f"--ip-address-space-overrides=127.0.0.1:{secure_port}=public,127.0.0.1:{ports[0]}=local")
if check == "securitykeys":
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0)); devtools_port = probe_socket.getsockname()[1]
    environment["RISE_DEVTOOLS_PORT"] = str(devtools_port)
    # Stands in for a password manager's extension that's locked: on one page alone, it takes requests
    # for a passkey the way 1Password does, and holds on to them.
    manager = folder / "manager"
    manager.mkdir(exist_ok=True)
    (manager / "manifest.json").write_text("""{
      "manifest_version": 3, "name": "Rise Test Manager", "version": "1.0",
      "content_scripts": [{"matches": ["http://localhost/managed.html*"], "js": ["take.js"], "run_at": "document_start", "world": "MAIN", "all_frames": true}]
    }""")
    (manager / "take.js").write_text("""
    window.taken = [];
    for (const name of ['get', 'create']) {
      const take = options => { taken.push(name); return new Promise(() => {}); };
      try { Object.defineProperty(navigator.credentials, name, {configurable: false, enumerable: true, get: () => take, set() {}}); } catch {}
    }
    """)
    arguments = [f"--remote-debugging-port={devtools_port}", "--rise-virtual-key-pin=1234", f"--load-extension={manager}"]
if check == "tools":
    # A company's own GitLab server, on the local site.
    arguments = ["--host-resolver-rules=MAP gitlab.rise-check.test 127.0.0.1"]
if check == "extensions":
    # A test extension, unpacked: a background worker, a content script on every page and a popup.
    extension = folder / "extension"
    extension.mkdir(exist_ok=True)
    (extension / "manifest.json").write_text("""{
      "manifest_version": 3, "name": "Rise Test Extension", "version": "1.0",
      "permissions": ["tabs", "storage", "activeTab", "contextMenus", "nativeMessaging"], "host_permissions": ["<all_urls>"],
      "background": {"service_worker": "background.js"},
      "content_scripts": [{"matches": ["<all_urls>"], "js": ["content.js"], "run_at": "document_idle"}],
      "action": {"default_popup": "popup.html", "default_title": "Rise Test", "default_icon": "icon.png"},
      "commands": {"rise-test-command": {"suggested_key": {"default": "Ctrl+Shift+Y"}, "description": "Rise test"},
                   "_execute_action": {"suggested_key": {"default": "Ctrl+Shift+U"}}}
    }""")
    (extension / "background.js").write_text("""
    let activated = [], clicked = null, commanded = null;
    chrome.commands.onCommand.addListener((name, tab) => commanded = [name, tab?.id ?? null]);
    chrome.tabs.onActivated.addListener(info => activated.push(info.tabId));
    chrome.contextMenus.removeAll(() => chrome.contextMenus.create({id: 'rise-test', title: 'Rise Test “%s”', contexts: ['selection']}));
    chrome.contextMenus.onClicked.addListener((info, tab) => clicked = [info.menuItemId, info.selectionText, tab?.id ?? null]);
    chrome.runtime.onMessage.addListener((message, sender, reply) => {
      (async () => {
        if (message.cmd === 'create') return {id: (await chrome.tabs.create({url: message.url, active: true})).id};
        if (message.cmd === 'activate') return {id: (await chrome.tabs.update(message.id, {active: true})).id};
        if (message.cmd === 'remove') { await chrome.tabs.remove(message.id); return {removed: true}; }
        if (message.cmd === 'activated') return {activated};
        if (message.cmd === 'clicked') return {clicked};
        if (message.cmd === 'commanded') return {commanded};
        if (message.cmd === 'native') return chrome.runtime.sendNativeMessage('dev.bartosz.rise.test.echo', message.payload);
        if (message.cmd === 'popup') { await chrome.action.openPopup(); return {opened: true}; }
        const all = await chrome.tabs.query({});
        const active = await chrome.tabs.query({active: true, currentWindow: true});
        const windows = await chrome.windows.getAll({populate: true});
        return {tab: sender.tab?.id ?? null, window: sender.tab?.windowId ?? null, index: sender.tab?.index ?? null,
                all: all.map(t => [t.id, t.url, t.index, t.active]), active: active.map(t => t.id),
                windows: windows.map(w => [w.id, w.focused, w.tabs.length])};
      })().then(reply, error => reply({error: String(error)}));
      return true;
    });
    """)
    (extension / "content.js").write_text("""
    document.documentElement.dataset.riseExtensionId = chrome.runtime.id;
    const ask = (message, key) => chrome.runtime.sendMessage(message)
      .then(answer => document.documentElement.dataset[key] = JSON.stringify(answer))
      .catch(error => document.documentElement.dataset[key] = JSON.stringify({error: String(error)}));
    ask({}, 'riseExtension');
    addEventListener('message', event => { if (event.data?.riseTest) ask(event.data.riseTest, 'riseAnswer'); });
    """)
    # A 32 by 32 orange square for its button.
    import struct, zlib
    def chunk(kind, data): return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    pixels = b"".join(b"\0" + b"\xff\x80\x00\xff" * 32 for _ in range(32))
    (extension / "icon.png").write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 32, 32, 8, 6, 0, 0, 0))
                                         + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))
    (extension / "popup.html").write_text("<!doctype html><body style='margin:0;width:240px;height:120px'>Popup<script src=popup.js></script>")
    (extension / "popup.js").write_text("""
    chrome.tabs.query({active: true, currentWindow: true}).then(tabs => document.body.dataset.report = JSON.stringify(tabs.map(t => [t.id, t.url])))
      .catch(error => document.body.dataset.report = 'error ' + error);
    chrome.tabs.getCurrent().then(tab => document.body.dataset.kind =
      tab ? 'tab' : chrome.extension.getViews({type: 'popup'}).includes(window) ? 'popup' : 'neither');
    """)
    ports = []
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0)); ports.append(probe_socket.getsockname()[1])
    servers = [subprocess.Popen([sys.executable, "-u", "-m", "http.server", str(ports[0]), "--bind", "127.0.0.1", "--directory", str(folder)],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)]
    environment["RISE_CHECK_PORTS"] = str(ports[0])
    arguments = [f"--load-extension={extension}"]
identities = []
if check == "certificates":
    # A local site that asks for a certificate from a test CA, and that CA's identity in the keychain.
    fixture = root / "scripts/client-certificate-fixture.py"
    signature = subprocess.run(["codesign", "-dv", str(probe)], capture_output=True, text=True).stderr
    team = next((line.split("=", 1)[1] for line in signature.splitlines() if line.startswith("TeamIdentifier=")), "")
    if not team or team == "not set":
        sys.exit("The certificates check needs a signing identity with a team (scripts/sign-app.py), so the keychain can grant its key without asking.")
    subprocess.run([sys.executable, str(fixture), "setup", str(folder / "certs"), team], check=True)
    identities.append(lambda: subprocess.run([sys.executable, str(fixture), "teardown", str(folder / "certs")]))
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0)); port = probe_socket.getsockname()[1]
    servers = [subprocess.Popen([sys.executable, "-u", str(fixture), "serve", str(folder / "certs"), str(port)],
                                stdout=subprocess.DEVNULL, stderr=open(folder / "certificate-server.log", "w"))]
    environment["RISE_CHECK_PORTS"] = str(port)
    # client.badssl.com, a real site asking for badssl.com's public client certificate, when online.
    badssl = folder / "badssl" / "badssl.com-client.p12"
    badssl.parent.mkdir(exist_ok=True)
    if subprocess.run(["curl", "-sSfL", "-o", str(badssl), "https://badssl.com/certs/badssl.com-client.p12"], capture_output=True).returncode == 0 \
            and subprocess.run([sys.executable, str(fixture), "import", str(badssl), "badssl.com", team], capture_output=True).returncode == 0:
        environment["RISE_BADSSL"] = "1"
    # The local site's certificate is the test CA's; the site at rise-cert.test is the same one.
    arguments = ["--ignore-certificate-errors", "--host-resolver-rules=MAP rise-cert.test 127.0.0.1"]
profile_copy = folder / "profile"
profile_failures = []
if check == "profile":
    import json, sqlite3
    source = Path(os.environ.get("RISE_PROFILE_SOURCE") or Path.home() / "Library/Application Support/Rise")
    # Chromium's locks, caches it remakes, downloaded components, Rise's tab pictures, and the old
    # layout's link back to the profile, which would reach the real one.
    skipped = {"SingletonLock", "SingletonCookie", "SingletonSocket", "Cache", "Code Cache", "GPUCache", "DawnGraphiteCache",
               "DawnWebGPUCache", "GraphiteDawnCache", "GPUPersistentCache", "ShaderCache", "component_crx_cache",
               "extensions_crx_cache", "screen_ai", "WasmTtsEngine", "OptGuidePredictionModels", "Tab Pictures", "Chromium"}
    import atexit
    shutil.rmtree(profile_copy, ignore_errors=True)
    # The copy holds the profile's sign-ins: it goes when the check ends, however it ends.
    atexit.register(shutil.rmtree, profile_copy, True)
    shutil.copytree(source, profile_copy, symlinks=True, ignore=lambda directory, names: [
        name for name in names if name in skipped and (name != "Chromium" or os.path.islink(os.path.join(directory, name)))])

    def database(path):
        return sqlite3.connect(f"file:{path}?mode=ro", uri=True) if path.exists() else None

    def count(path, query):
        connection = database(path)
        if not connection:
            return None
        try:
            return connection.execute(query).fetchone()[0]
        except sqlite3.Error:
            return None
        finally:
            connection.close()

    def preferences(name):
        try:
            return json.loads((profile_copy / "Default" / name).read_text())
        except (OSError, ValueError):
            return {}

    def snapshot():
        # Chromium's time: microseconds since 1601. A cookie that runs out within the next hour is left out.
        soon = int((time.time() + 11644473600 + 3600) * 1_000_000)
        default = profile_copy / "Default"
        extensions = {}
        for name in ("Preferences", "Secure Preferences"):
            for key, entry in preferences(name).get("extensions", {}).get("settings", {}).items():
                extensions.setdefault(key, {}).update({field: entry[field] for field in ("location", "disable_reasons", "state") if field in entry})
        exceptions = preferences("Preferences").get("profile", {}).get("content_settings", {}).get("exceptions", {})
        return {"cookies": count(default / "Cookies", "select count(*) from cookies"),
                "lasting cookies": count(default / "Cookies", f"select count(*) from cookies where has_expires = 1 and expires_utc > {soon}"),
                "saved passwords": count(default / "Login Data", "select count(*) from logins"),
                "account passwords": count(default / "Login Data For Account", "select count(*) from logins"),
                "history": count(default / "History", "select count(*) from urls"),
                "autofill entries": count(default / "Web Data", "select count(*) from autofill"),
                "extensions": extensions,
                "site settings": {kind: len(rules) for kind, rules in exceptions.items() if isinstance(rules, dict) and rules}}

    before = snapshot()
    # The sites with the most lasting cookies the profile would send to their front page, and
    # which cookies those are (names only).
    soon = int((time.time() + 11644473600 + 3600) * 1_000_000)
    connection = database(profile_copy / "Default/Cookies")
    rows = connection.execute("select host_key, name, is_httponly from cookies where has_expires = 1 and expires_utc > ? "
                              "and top_frame_site_key = '' and path = '/' and is_secure = 1", (soon,)).fetchall() if connection else []
    if connection:
        connection.close()
    def sent(host):
        return {(name, httponly) for key, name, httponly in rows
                if key == host or (key.startswith(".") and (host == key[1:] or host.endswith(key)))}
    candidates = {key.lstrip(".") for key, _, _ in rows if "." in key.strip(".") and not key.strip(".").replace(".", "").isdigit()}
    hosts = sorted(candidates, key=lambda host: (-len(sent(host)), host))[:6]
    expected = {host: sent(host) for host in hosts}

    # One HTTPS server for every one of them; it notes which cookie names each request brought.
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-subj", "/CN=rise-profile-check",
                    "-keyout", str(folder / "profile-key.pem"), "-out", str(folder / "profile-cert.pem")], check=True, capture_output=True)
    (folder / "profile-server.py").write_text("""import http.server, json, ssl, sys
log = open(sys.argv[2], "a")
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        names = sorted(part.split("=", 1)[0].strip() for part in (self.headers.get("Cookie") or "").split(";") if part.strip())
        log.write(json.dumps({"host": (self.headers.get("Host") or "").split(":")[0], "path": self.path, "cookies": names}) + "\\n"); log.flush()
        body = b"<!doctype html><title>Rise profile check</title><h1>Check</h1>" if self.path == "/" else b""
        self.send_response(200 if self.path == "/" else 404)
        self.send_header("Content-Type", "text/html"); self.send_header("Content-Length", str(len(body))); self.end_headers()
        self.wfile.write(body)
    def log_message(self, *arguments): pass
server = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); context.load_cert_chain(sys.argv[3], sys.argv[4])
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
""")
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0)); profile_port = probe_socket.getsockname()[1]
    servers = [subprocess.Popen([sys.executable, "-I", str(folder / "profile-server.py"), str(profile_port), str(folder / "profile-requests.jsonl"),
                                 str(folder / "profile-cert.pem"), str(folder / "profile-key.pem")], stdout=subprocess.DEVNULL,
                                stderr=open(folder / "profile-server.log", "w"))]
    environment["RISE_PROFILE_HOSTS"] = ",".join(hosts)
    environment["RISE_PROFILE_EXTENSIONS"] = ",".join(key for key, entry in before["extensions"].items()
                                                      if entry.get("location") == 1 and not entry.get("disable_reasons"))
    # Offline: the chosen sites are the local server, and every other address is nowhere.
    arguments = ["--ignore-certificate-errors", "--host-resolver-rules=" + ", ".join(
        [f"MAP {host} 127.0.0.1:{profile_port}" for host in hosts] + ["MAP * ~NOTFOUND"])]
    print(f"Profile copy: {before['cookies']} cookies ({before['lasting cookies']} lasting), {before['history']} history entries, "
          f"{len(before['extensions'])} extension entries, {len(hosts)} sites to visit")
# The probe shares Rise's bundle identifier, so its window would replace the frame Rise remembers.
frame_key = "NSWindow Frame RiseBrowser"
saved_frame = subprocess.run(["defaults", "read", bundle_id, frame_key], capture_output=True, text=True).stdout.strip()
try:
    # RISE_LLDB=1 runs the check under lldb, which prints where it crashed.
    # RISE_LLDB_BREAK=<function> also prints where that function is called from, each time.
    breaks = [arg for name in filter(None, os.environ.get("RISE_LLDB_BREAK", "").split(","))
              for arg in ("-o", f"breakpoint set -n '{name}'", "-o", "breakpoint command add -o 'bt 25' -o continue 1")]
    debugger = ["lldb", "--batch", *breaks, "-o", "process launch -X false", "-k", "bt 40", "-k", "quit 1", "--"] if os.environ.get("RISE_LLDB") else []
    result = subprocess.run([*debugger, str(executable), *arguments], env=environment)
finally:
    for server in servers:
        server.terminate()
    for remove in identities:
        remove()
    if saved_frame:
        subprocess.run(["defaults", "write", bundle_id, frame_key, saved_frame])
if check == "profile":
    try:
        after = snapshot()
        def compare(what, ok, detail):
            print("PASS" if ok else "FAIL", what, detail)
            if not ok:
                profile_failures.append(what)
        probe = json.loads((folder / "profile-probe.json").read_text()) if (folder / "profile-probe.json").exists() else {}
        compare("The probe finished its checks", probe.get("failures") == 0, f"({probe.get('failures', 'no result')} failed)")
        received = {}
        for line in (folder / "profile-requests.jsonl").read_text().splitlines() if (folder / "profile-requests.jsonl").exists() else []:
            request = json.loads(line)
            received.setdefault(request["host"], set()).update(request["cookies"])
        sites = {site["host"]: site for site in probe.get("sites", [])}
        for index, host in enumerate(hosts):
            names = {name for name, _ in expected[host]}
            readable = {name for name, httponly in expected[host] if not httponly}
            arrived = received.get(host, set())
            compare(f"Site {index+1}'s lasting cookies reach it", names <= arrived, f"({len(names & arrived)} of {len(names)})")
            seen = set(sites.get(host, {}).get("scriptCookies", []))
            compare(f"Site {index+1}'s page reads the cookies it may", readable <= seen, f"({len(readable & seen)} of {len(readable)})")
        for what in ("saved passwords", "account passwords", "autofill entries"):
            compare(f"Its {what} are all still there", after[what] == before[what], f"({before[what]} before, {after[what]} after)")
        compare("Its history is all still there", (after["history"] or 0) >= (before["history"] or 0), f"({before['history']} before, {after['history']} after)")
        compare("Its lasting cookies are all still there", (after["lasting cookies"] or 0) >= (before["lasting cookies"] or 0),
                f"({before['lasting cookies']} before, {after['lasting cookies']} after; {before['cookies']} and {after['cookies']} in all)")
        lost = [key for key in before["extensions"] if key not in after["extensions"]]
        compare("Its extensions are all still installed", not lost, f"({len(before['extensions'])} before, {len(lost)} gone)")
        changed = [key for key, entry in before["extensions"].items()
                   if key in after["extensions"] and after["extensions"][key].get("disable_reasons", []) != entry.get("disable_reasons", [])]
        compare("Its extensions are as enabled or disabled as they were", not changed, f"({len(changed)} changed)")
        # Engagement and the like come and go with use; the rest are what someone chose.
        volatile = {"site_engagement", "media_engagement", "important_site_info", "app_banner", "client_hints", "cookie_controls_metadata",
                    "https_enforced", "formfill_metadata", "permission_autorevocation_data", "abusive_notification_permissions",
                    "unused_site_permissions", "revoked_unused_site_permissions", "notification_interactions", "intent_picker_auto_display",
                    "safe_browsing_url_check_data", "site_engagement", "anti_abuse", "third_party_storage_partitioning", "tracking_protection"}
        fewer = {kind: (number, after["site settings"].get(kind, 0)) for kind, number in before["site settings"].items()
                 if kind not in volatile and after["site settings"].get(kind, 0) < number}
        compare("Its site settings are all still there", not fewer, f"({sum(before['site settings'].values())} rules before; fewer of: {sorted(fewer) or 'none'})")
        if os.environ.get("RISE_PROFILE_RESULTS"):
            Path(os.environ["RISE_PROFILE_RESULTS"]).write_text(json.dumps({"before": before, "after": after, "probe": probe,
                "received": {host: sorted(names) for host, names in received.items()}}, indent=1, sort_keys=True, default=list))
        print("PROFILE CHECK PASSED" if not profile_failures and result.returncode == 0 else f"PROFILE CHECK: {len(profile_failures)} FAILED")
    finally:
        # The copy holds the profile's sign-ins: never left behind.
        shutil.rmtree(profile_copy, ignore_errors=True)
if not keep:
    shutil.rmtree(folder, ignore_errors=True)
# macOS keeps a copy of each app it launches, to check its signature against, which takes the
# probe's full size once its folder is gone; copies from this run go too, unless another run's
# probe is still going.
clones = Path(tempfile.gettempdir()).parent / "X" / f"{bundle_id}.code_sign_clone"
if clones.is_dir() and subprocess.run(["pgrep", "-f", "RiseProbe.app/Contents/MacOS"], capture_output=True).returncode != 0:
    for clone in clones.glob("code_sign_clone.*"):
        if clone.stat().st_mtime >= started - 5 and (clone / "RiseProbe.app.bundle").exists():
            shutil.rmtree(clone, ignore_errors=True)
sys.exit(result.returncode or (1 if profile_failures else 0))
