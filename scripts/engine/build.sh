#!/bin/bash
# Builds Rise's Chromium fork for Apple silicon (release, no symbols): Chromium.app, whose
# framework Rise links against and carries. Run checkout.sh first.
source "$(dirname "$0")/common.sh"

# Leave memory for the desktop. Autoninja otherwise schedules a job per CPU,
# which can push a local Chromium build deep into swap on a shared Mac.
jobs="${RISE_CHROMIUM_JOBS:-4}"
[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { echo "RISE_CHROMIUM_JOBS must be a positive integer" >&2; exit 1; }

# Chromium's graphics layer compiles Metal shaders; Xcode 26 ships without the compiler.
if ! xcrun -f metal >/dev/null 2>&1; then
  echo "Missing the Metal toolchain. Install it with: xcodebuild -downloadComponent MetalToolchain" >&2
  exit 1
fi

"$(dirname "$0")/patch.sh"

# Chromium compiles against the installed Xcode's SDK and stamps that Xcode's build into every
# compile command, so any Xcode update, minor ones too, recompiles all of Chromium the next time its
# build files are generated: hours, with nothing changed for the engine. So the engine compiles
# against its own copy of the SDK, the version pinned in chromium.json (mac_sdk), kept beside the
# checkout, and patch 0059 leaves out the stamp for it. Changing the pin is the one time a full
# rebuild is due.
sdk_version="$(pin mac_sdk)"
SDK="$ENGINE_ROOT/sdk/MacOSX$sdk_version.sdk"
if [[ ! -f "$SDK/SDKSettings.plist" ]]; then
  installed="$(xcrun --sdk macosx --show-sdk-path)"
  installed_version="$(xcrun --sdk macosx --show-sdk-version)"
  if [[ "$installed_version" != "$sdk_version" ]]; then
    echo "The engine compiles against the macOS $sdk_version SDK (mac_sdk in Engine/chromium.json), which isn't at $SDK, and Xcode has $installed_version. Put the $sdk_version SDK there, or change mac_sdk to $installed_version, which recompiles all of the engine." >&2
    exit 1
  fi
  mkdir -p "$ENGINE_ROOT/sdk"
  rm -rf "$SDK.partial"
  ditto "$(cd "$installed" && pwd -P)" "$SDK.partial" && mv "$SDK.partial" "$SDK"
fi
# Chromium wants the SDK inside the build directory, as its own links to Xcode's are (gn lists a
# few of its files as outputs there), so a link there names the copy. In `xcode_links` at the top,
# where V8's metagen looks for an embedder's SDK to carry into the scratch build directory it asks
# gn about, or it fails.
mkdir -p "$OUT_DIR/xcode_links"
ln -sfn "$SDK" "$OUT_DIR/xcode_links/MacOSX$sdk_version.sdk"
sdk_arg="mac_sdk_path = \"//${OUT_DIR#"$CHROMIUM_SRC"/}/xcode_links/MacOSX$sdk_version.sdk\""
if [[ ! -f "$OUT_DIR/args.gn" ]]; then
  (cd "$CHROMIUM_SRC" && gn gen "$OUT_DIR" --args="$(gn_args) $sdk_arg")
elif ! grep -qxF "$sdk_arg" "$OUT_DIR/args.gn"; then
  # Autoninja generates the build files again for the new argument.
  { grep -v '^mac_sdk_path' "$OUT_DIR/args.gn"; echo "$sdk_arg"; } > "$OUT_DIR/args.gn.new"
  mv "$OUT_DIR/args.gn.new" "$OUT_DIR/args.gn"
fi
# From Chromium 159, Blink's bindings come from about ten separate steps, and each one starts a
# Python worker per CPU and loads the whole IDL database into every worker. Several at once ran to
# about a hundred Python processes and 20 GB of swap. So those steps go first, one at a time.
autoninja -C "$OUT_DIR" -j 1 phony/third_party/blink/renderer/bindings/generate_bindings_all "$@"
autoninja -C "$OUT_DIR" -j "$jobs" chrome "$@"
echo "Engine built: $OUT_DIR/Chromium.app"
