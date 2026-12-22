# The iPhone's logs, and installing it from anywhere

Holding the space between New Page and More, in the iPhone's bottom bar, opens a menu with **Send Logs**. It sends everything Rise has kept about how it's been running to a server of your own, to be read with the phone nowhere near the Mac.

Only builds made with `scripts/ios-ota.py` have it. The server's address and token are put in their Info.plist as they're built (`RiseLogsURL`, `RiseLogsToken`); without them, as in the App Store's builds and any other, there's no log, nothing is watched and the menu isn't there (`LogDestination`).

## What's in them

| File | From | What |
| --- | --- | --- |
| `info.json` | `BrowserLogs.swift` | The phone, build and settings; how big Rise's files are; each tab's site, whether its page is live, and how much state it keeps |
| `app/*.jsonl` | `RiseLog.swift` | What happened, a JSON object a line, for about a week or 24 MB: launch steps, page loads and their own timings, tabs, panels, sync, downloads, network |
| | `MainThreadWatch.swift` | Every freeze of 100 ms or more, with the main thread's stack read every 20 ms while it lasts |
| | `PerformanceWatch.swift` | Each touch: how long the app took to hear of it, and the frames dropped until what it set off settled. Every five seconds in front: memory, processor by thread, heat, power, live pages, and how long the main thread takes to answer |
| | `WorkMeter` | Work too frequent to list, such as saving the session: how often, how long in all and at most |
| `metrics/` | `MetricReports.swift` | iOS's own MetricKit reports, crashes and hangs included |
| `system.log` | `LogSender.swift` | This run's last hour in the system's log, WebKit's and UIKit's lines too |
| `popups/`, `summarise/`, `panels/` | | The logs those already kept |

Private tabs' addresses are never written. Others lose their queries' values, credentials, fragments and anything that looks like a secret, as in the popup log (`PopupLogURL`). `info.json` has only each tab's site.

## Reading them

```sh
python3 scripts/ios-logs.py list
python3 scripts/ios-logs.py report            # the latest
python3 scripts/ios-logs.py report 20261222 --run 3A58 --top 20
python3 scripts/ios-logs.py report --tree 25     # the freezes alone, as the calls that led to them, down to 25 ms
```

They're fetched over ssh into `build/ios-logs`. The report names functions in the freezes from the symbols `ios-ota.py` keeps for each build in `build/ios-ota/symbols`, and the system's from Xcode's copy of that iOS, if it has one.

## Publishing a build

```sh
python3 scripts/ios-ota.py "What changed" "Something else that changed"
```

The install page's link stays the same; each run replaces the build behind it, with the notes and when. Builds are Release, signed for development with the iPhone in the profile (ad hoc signing can't carry the default-browser entitlement), and use the Production iCloud data, as the Mac does.

## The server

`~/.config/rise/ios.env` says where it is, kept out of the repository:

```
RISE_IOS_HOST=<ssh host>
RISE_IOS_SITE=https://<site>/rise
RISE_IOS_DEVICE=<the iPhone's UDID>
```

On it, `scripts/ios-logs/server.py` runs as `rise-logs.service` on port 8640, keeping the last 40 sets of logs in `/srv/rise-logs`. It only takes logs, and nothing can be read back over HTTP, so the token inside an installed build is no use for seeing them. Its token is `RISE_LOGS_TOKEN` in `/etc/rise-logs.env`, which `ios-ota.py` reads over ssh as it builds. The web server passes `/rise/logs` on to it, without `/rise`, and serves `/srv/rise` at `/rise/`, with `.plist` as `text/xml` and `.ipa` as `application/octet-stream`.
