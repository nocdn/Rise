#!/bin/zsh
# Rebuilds Rise and relaunches it. Builds are signed with a stable identity (see
# sign-app.py), so macOS keeps folder permissions instead of asking after every restart.
set -euo pipefail
builtin cd "${0:A:h:h}"
if [[ "${1:-}" == "--ios" ]]; then
    shift
    exec python3 scripts/ios.py run "$@"
fi
./scripts/build.sh
# Rise comes back in front only if it was: otherwise behind, leaving whoever's typing elsewhere be.
IN_FRONT=0
[[ "$(lsappinfo info -only bundleid "$(lsappinfo front)" 2>/dev/null)" == *"\"dev.bartosz.Rise\""* ]] && IN_FRONT=1
APP="$PWD/build/Rise.app"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")"
if pgrep -xq Rise; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    # Let Rise save its session and exit before the new build opens: opening it while the old one
    # is still closing hands the open to that one, and no new Rise starts. Closing can take seconds.
    for _ in {1..300}; do pgrep -xq Rise || break; sleep 0.1; done
fi
# `open` hands Rise this shell's environment. Run by an agent in T3 Code, that has the mark T3 Code
# finds an agent's leftover processes by, and it force-quits them once the agent goes idle.
unset -m 'T3*' 'CLAUDE*'
if (( IN_FRONT )); then open "$APP"; else open -g --env RISE_OPENS_BEHIND=1 "$APP"; fi
echo "Restarted $APP"
