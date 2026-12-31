# Website and browser context menus

Normal right-click keeps the website's context menu. **Shift–right-click** bypasses
the website menu and opens Rise's native menu for the actual clicked element, including
Download Video, Copy Link and the usual text-editing actions where applicable.

`NativeContextMenuOverride` is installed at document start in an isolated script world
on every Chromium page and frame, including cross-origin frames and popups. It stops
the website's trusted secondary-pointer/context-menu handlers for that gesture without
canceling Chromium's default action. Mouse-up remains covered if Shift is released
mid-click. Primary clicks, ordinary right-clicks and synthetic page events are unchanged.
The existing native context-menu/download bridge retains the clicked document's context.

Players such as X put transparent controls in front of their video. For this gesture,
Rise briefly lets hit testing pass through those controls within the clicked player,
including when the video itself has pointer events disabled. Chromium then builds its
real media menu. The original styles are restored as soon as the menu opens; ordinary
clicks and unrelated dialogs keep their usual behavior. The website's own menu, left open over
the video by an ordinary right-click, is looked past in the same way, along with the clear layer
it lays over the page.

X's MediaSource blobs cannot be saved as files. When a video is downloaded, opened in a new
tab, sent with AirDrop or has its address copied on X, `ContextMenuVideoSource` reads the
clicked player's own metadata: the highest-bitrate complete MP4 of its `variants`, or, since
X's redesign of late 2026, its `downloadUrl`, else its `progressiveSrc`. This runs only for
those actions, matches the original blob exactly, and accepts only HTTPS MP4s on
`video.twimg.com`. The download still uses Chromium's normal download list and animation, and
the page bar says so when no file is found, as when X changes its player again. Ordinary
file/blob downloads are unchanged.

This follows [Firefox's Shift–right-click convention](https://developer.mozilla.org/en-US/docs/Web/API/Element/contextmenu_event).

Validation: `python3 scripts/test-chromium-live.py Tests/Live/ChromiumContextMenuOverrideChecks.swift`.

Selected text also offers **Encode → Base64** near the end of the native menu on
desktop and iOS. Readable UTF-8 Base64 has a separate **Decode Base64** submenu,
with **Copy Decoded Value** and a disabled, shortened preview. Standard and URL-safe
Base64, omitted padding and wrapped lines are supported by the shared
`SelectionBase64` implementation. Encoding preserves the exact selected text,
including whitespace. Clipboard actions use the existing notice/toast with the QR
icon; conversion stays on-device. Inputs above 64 KiB and binary decoded payloads
are omitted from these text utilities.

**Encode → QR Code** puts the selection, without the spaces and line breaks around it,
in a QR code made on-device by the shared `SelectionQRCode` (CoreImage, medium
correction where the text leaves room, up to a code's 2,953 bytes; longer selections
offer Base64 alone). On the Mac the selection opens, where it is, into a small square
card holding nothing but the code, on Peek's springs: the card is centred over the
selection, moved only as far as it must to stay 10 points inside its page, and the text
stays put as the code grows out of its middle. Where the page can't say where the
selection is, as for one in a frame, the card opens where the menu did. The page behind
steps back a third as far as it does behind a Peek (0.994) under a lighter dimming;
Escape or a click anywhere outside the card shrinks it back into the selection, found
again in case the page has scrolled. On iOS the bar grows into **Encoded**, the code its
whole body, with its X on the right; the bar's own corners are the same as for every
other panel. A link's menu has **Encode** too, for the whole link, except `javascript:`
ones: on the Mac under **Share…** and **AirDrop**, its card growing out of the link; on
iOS, for a held link, right under Copy Link (or Copy Phone Number and the like).

On both, the code sits straight on its card or panel in Light, and on white in Dark, for a
camera to read it there. Corners are concentric: the Mac's card is rounded by 24, the white
6 points in by 18, and the code's three finder squares, 18 points in, by 6; on iOS the white
by 20 and the code, 14 points in, by 6. Each module is a whole number of pixels, and the
card or the white is as wide as that makes it, so the code is the same distance from its
edge all round.

Decode and Encode share one section on both platforms. On iOS, the decode copy
action is labeled **Copy Value**, and selection menus use Rise's translation glyph
while preserving the native Translate command and its responder routing. Desktop's
menus and URL-bar copy notice use the same lighter QR finder outlines as iOS menus.

Hovering a GitHub repository link shows a native mini spinner in the normal link
pill, then an outlined or filled star for the signed-in account's state. Shift's
Peek hint keeps its existing layout. An existing GitHub page can answer with a
read-only authenticated GET. Otherwise, or if raw HTML omits the current state,
the live offscreen repository page uses the same hydrated control recognition as
starring, without pressing it. It waits for a fresh document even at the same URL,
and records lookup diagnostics in `github-star.log`. It starts after a 150 ms dwell,
caches known states for 15 seconds, and ignores late results for departed links.
Signed-out, failed and unavailable lookups leave the pill plain; starring from
Rise updates its cached result immediately.

The desktop **Page** menu follows Edit and holds **Dismiss Cookie Banners**,
**Automatic PiP**, **Preload Links on Hover**, and **Autoplay YouTube Videos** as
checkable actions. Cookie dismissal and YouTube autoplay default off on desktop;
Automatic PiP and link preloading default on. Cookie dismissal and PiP follow the
current site, while preloading and YouTube autoplay are browser-wide (the latter
also in Settings → Tabs; see `docs/YouTubeAutoplay.md`).
Automatic PiP is the one switch for Rise's floating video and for a floating window
of the site's own, as Meet's call has: Rise keeps Chrome's automatic
picture-in-picture setting for the site in step with it (engine patch 0064). On, a
site let use the camera or microphone opens its call's window without Chrome's
question; a no in Chrome's settings, or to that question, shows as off.
Explicit choices persist. The site controls don't repeat these four; Developer Mode
remains in Develop. iOS keeps its existing cookie-dismissal default.

The **site controls**, the hexagon in the page bar and in developer mode's, are a menu
(`SiteControlsMenu.swift`), the same from either, that opens as the button's pressed:
**Share…** and **AirDrop**; **Capture Whole Page** (JPEG, PDF); **Block Ads and
Trackers**, checked while they're blocked on this site; **Extensions**, each of which
runs from there, with **Pinned** for which show in the page bar; the camera, microphone
and location once the site has been answered about one; and **Site Settings**. **More
Site Controls…** opens rise://settings.

Site Settings has **Use Security Key First**, for a site where a password manager's
extension gets in the way of a security key (see `docs/Passkeys.md`), then (`SiteData.swift`)
**Clear Cache**, **Clear Cookies** and **Clear Both**, each reloading the page after. Cookies are the site's alone: those on its
registered domain and everything under it, so clearing mail.google.com's clears
google.com's too, and those other sites' frames keep inside its pages. What the site
saved itself, such as local storage, stays. The cache is the whole browser's, as in
Chrome's Empty Cache and Hard Reload: Chromium keeps it by each file's own address, so
a site's files on other domains can't be told apart.

Validation: `python3 scripts/test-chromium-live.py Tests/Live/ChromiumSiteDataChecks.swift`.
