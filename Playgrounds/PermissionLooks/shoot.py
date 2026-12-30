"""Photographs the permission looks: python3 Playgrounds/PermissionLooks/shoot.py <folder>

Runs PermissionLooks.swift as scripts/test-chromium-live.py runs its `calls` check, in a hidden Rise
window with pages served locally. RISE_LIVE_APP names the app whose engine it uses.
"""
import os, sys
from pathlib import Path

here = Path(__file__).resolve().parent
live = here.parents[1] / "scripts/test-chromium-live.py"
out = Path(sys.argv[1]).resolve(); out.mkdir(parents=True, exist_ok=True)
os.environ["RISE_PEEK_OUT"] = str(out)
source = live.read_text()
swapped = source.replace('"calls": "ChromiumCallChecks.swift"', f'"calls": {str(here / "PermissionLooks.swift")!r}')
assert swapped != source
sys.argv = [str(live), "calls"]
exec(compile(swapped, str(live), "exec"), {"__file__": str(live), "__name__": "__main__"})
