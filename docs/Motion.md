# Motion in Rise for iOS: Summarise and the tab switcher

This is everything learned while building the iOS app's Summarise interaction, a remake of
Arc Search's, and then carrying its motion over to the tab switcher. It covers what was measured,
what was tried and thrown away, the numbers in use now, the physics behind them, the performance
lessons, the tools for checking motion, and Bartosz's preferences, which drove almost every
decision. Read it before touching either animation.

The code it describes:

- `Apps/iOS/Rise/Summarise.swift`: `SummariseMotion` (every constant), `SummariseSpring` (the spring
  maths), `SummariseView` (the scene), the summary's model request and its SwiftUI text.
- `Apps/iOS/Rise/TabSwitcher.swift`: `TabSwitcherView`, which flies its moving page on
  the shared spring maths, with its own tab-specific tuning.
- `Apps/iOS/Rise/BrowserViewController.swift`: the gestures (the pinch, the swipe up the bar), and
  how both scenes sit over the page.
- `Apps/iOS/Rise/SummariseLog.swift` and `scripts/summarise-log.py`: the on-device frame log.
- `Apps/iOS/Rise/SummariseReplay.swift` (DEBUG only): scripted replays and timing runs.
- `Playgrounds/summarise.html` and `Playgrounds/summarise-reference.mp4`: the web playground with
  dials, and the Arc recording it was measured from.

The deck uses the same `SummariseSpring` maths with separate `TabDeckMotion` constants.
Changing Summarise must not silently change the tab switcher.

---

## 1. Bartosz's preferences

These came out of many rounds of trying things on the phone. Follow them by default.

### How he works

- **He tunes by feel, on the device, and says so in plain words.** Expect feedback like "it's a
  bit hitchy", "make it a tiny bit slower", "it kinda skips the animation". Turn that into
  numbers, change one thing at a time, and say what each change will feel like.
- **Playground first for big new motion.** For Summarise he asked for a web playground with dials
  before anything went native. He scrubbed it against the reference video, tuned dials, and pasted
  back only what he changed (Copy values gave `{"barExit": 0.18, "contentsOut": 0.1}`). Then the
  port had to match the playground exactly.
- **Verify before claiming.** He wants changes checked (replays, frame strips, device timing) and
  the result reported honestly, including what couldn't be checked. Haptics and how a gesture
  feels in the hand can only be judged on the phone; say so.
- **Rebuild and relaunch on the iPhone after every change** with
  `./scripts/restart.sh --ios --device A0008B8F-939F-5363-85C4-9027E8AA261D`.
- **Commits only when asked**, straight to `main`, as the repo's history does, and pushed when he
  says "push". Never touch the desktop Chromium migration branch (`origin/chromium-engine`).

### What he likes in motion

- **Physical and continuous, never on rails.** "It's not like a rigid linear line that it always
  follows. It goes from wherever I choose to pinch it." Things start from wherever they are, carry
  on at the speed they were going, and curve round to where they belong.
- **Follows the fingers exactly.** The spot under the fingers stays under them. A hard pinch or
  flick should feel harder: it shrinks more and dips past its resting size before springing back.
  A gentle one glides.
- **Momentum through the release.** After letting go, the page keeps going the way the fingers
  were going "for a tiny bit", then changes direction smoothly. Sharp direction changes read as
  wrong.
- **Interruptible everywhere, as in Safari.** Any move can be caught or turned around partway: a
  pinch catches the card as it grows back; Tabs again, a tap on the landing card, or a swipe up
  catches the tab page. He noticed straight away when the reopening Summarise couldn't be pinched
  again for a second or two.
- **Slightly slower and softer rather than snappy.** He twice asked for the pinching and
  placing to be "a tiny bit slower", and for the flight from a far corner to be "smoother" as it
  changes direction.
- **120 Hz, no hitches.** His phone is ProMotion and he notices 60 Hz and single dropped frames,
  especially at the start of a gesture and at release.
- **Rounded corners early.** At the start of a pinch the corners should round almost at once, and
  generously.
- **Gradual progress.** A small pinch should move the page only a little; it shouldn't take "a
  very small amount to make it move quickly".
- **Text materialises with the motion it belongs to.** In the horizontal Arc-style deck
  requested on 15 October, titles sit above their cards. Older tabs and their titles rise as
  one from the bottom-left stack; the active page's own title rides above it as it shrinks.
  Only the centred card shows title text; neighbouring favicons remain visible.
  There is no delayed grid fade after the page has landed. Going back, the other cards fade
  quickly. The incoming cards fly smoothly into place without any bounce. This supersedes
  the earlier two-column grid's stationary-title behaviour.
- **Plain, immediate backgrounds.** The tab switcher sits on a solid grey from the first frame,
  not a blur of the page fading in.
- **Only what moves should move.** When the summary closes, only the summary text sinks back; the
  backdrop stays put.
- **Scroll everything together.** The card and the summary scroll as one page, not a text box.

### What he removed (don't bring these back unasked)

- **The 3D fold** in the pinch (built, flipped to a mountain fold at his request, then dropped:
  "i dont like the folding"). The pinch now takes the same path as Summarise in More, under the
  fingers.
- **The unfold** of the page below the card on close (built, sped up twice, then dropped once the
  fold was gone: "there's no need for it to unfold").
- **Haptics during the pinch** and **a click at the commit threshold** (he asked for them, tried
  them, then: "no haptics during the pinch, and no click").
- **The page title above the card** (added, made to tilt with the card, weight raised from regular
  to medium to semibold, colour to 70% black, then removed: "I already know what it is").
- **"Summarising for you…"**, the footer ("Summarised for you by Rise" and its X), and the
  backdrop shrinking on close.
- **Titles on More's four tiles** (symbols only now, tiles 85% as tall as wide).

### Haptics he wants

- **While summarising:** the same soft hum as holding New Page (continuous, intensity 0.22,
  sharpness 0, looped). It starts when the pinch commits or Summarise is tapped.
- **At the reveal:** "one fairly short, strong but dull (not the sharp) haptic" (transient,
  intensity 1, sharpness 0.12). It ends the hum.
- **Nothing while pinching.**
- **Follow-ups:** asking one hums as summarising does, and its answer ends in the same thud.
  (Pulling past the end to focus the field, with its ticks and click, was removed on
  20 October on request.)
- **Nothing when releasing a swipe into the tab switcher.** Its rigid commit impact was removed
  after he asked for a silent release.

---

## 2. The physics

### Springs

Every spring is `SummariseSpring(ω, ζ, v₀)`: angular frequency in rad/s, damping ratio, and a
starting velocity in whole distances per second, as in the playground. 2π/ω is roughly the
perceived duration, and 1 − ζ the bounce.

It's used two ways:

- **Progress** (`spring(t)`, from 0 to 1): for moves that start from rest, or whose start speed
  is part of the design (`v₀`). Every value is a `lerp(from, to, progress)`.
- **Released** (`spring.value(from:to:velocity:at:)`): a physical spring started at `from` and
  moving at `velocity` in the value's own units per second. Use this whenever something is let go
  or turned around, so it carries on at the speed it had. Its closed form (ζ < 1):
  `to + e^(−ζωt)·(d·cos(ω_d t) + (v + ζωd)/ω_d · sin(ω_d t))`, with `d = from − to` and
  `ω_d = ω√(1−ζ²)`; for ζ = 1, `to + e^(−ωt)·(d + (v + ωd)t)`.

**Separate springs for size and place.** This is the key to a smooth curved path. A release gives
the scale and the position their own springs, each starting at the velocity the fingers left it.
Position on a softer spring than size means the page reaches its size first and then glides into
place along a curve set by where it was going. A single spring for everything gives a straight,
abrupt path.

### The springs in use

| Constant | (ω, ζ, v₀) | ≈ 2π/ω | Used for |
|---|---|---|---|
| `releaseScale` | (11, 0.8) | 0.57 s | Size after a pinch or swipe is let go. Soft enough for a hard pinch to dip well under the card. |
| `releaseMove` | (9, 0.9) | 0.70 s | Place after release. About half a second from across the screen, peaking around 1000 pt/s. |
| `placeCrop` | (20, 0.9) | 0.31 s | Crop, corners and tilt settling after release. |
| `cancel` | (2π/0.36, 1) | 0.36 s | Springing back to the page from a short pinch or swipe, carrying its speed. |
| `close` | (9.5, 1, 11.5) | 0.66 s | Card growing back into the page. Matches Arc: 47% at +0.05 s, 86% at +0.16 s, 96% at +0.25 s. Settles by 7/(ωζ) ≈ 0.74 s. |
| `menuShrink` | (9.5, 0.95, 7) | 0.66 s | Summarise in More: the page shrinking into the card from rest. |
| `menuCrop` | (24.5, 0.9) | 0.26 s | The crop on that path. |
| `reveal` | (13, 1, 1) | 0.48 s | The card growing a little as the summary appears. |
| `grabBlend` | (2π/0.3, 1) | 0.30 s | A caught card's crop, corners and tilt coming to the pinch's own. |
| Bar return | ω = 2π/0.27, ζ = 1 − 0.25 | 0.27 s | The bottom bar springing back, bounce 0.25. |

How they got here:

- **The release spring went from (15, 0.8)** (about 0.3 s, Safari's settle) to separate scale
  (11, 0.8) and move (9, 0.9). He asked for slower placing, a smoother turn from a far corner, and
  a deeper dip on hard pinches.
- **The unfold** went from ω 9 to 16 with v₀ 8 in the playground and ω 18 in the app before it was
  removed.

### Measuring the fingers' speed

- **Sampling:** the page's own `(scale, x, top)` are sampled at each touch event, on the touch
  clock (`CACurrentMediaTime()` when the event is handled), not the animation clock. The
  animation clock runs a frame ahead and bunched the samples, giving spiky speeds and a jolt at
  release.
- **Speed:** taken over the last `velocityWindow` = 0.06 s, from the first sample to the last;
  0.1 s blunted quick flicks. It needs at least 8 ms of samples.
- **Clamps:** `maxScaleSpeed` 5 per second and `maxMoveSpeed` 4000 pt/s, which also caps the
  overshoot.
- **Dip on a hard pinch:** with these values it bottoms out around 0.28–0.38 of the page's size
  before growing to the card's 0.526. With the old (15, 0.8) and a cap of 4 it was 0.36–0.46.

### Following the fingers (the anchor model)

This comes from Safari's pinch into its tabs. When the gesture takes over, the point on the page
under the fingers becomes the **anchor**. At scale `s`, the page is placed so the anchor stays
under the fingers' centroid:

```
x      = centroid.x − (anchor.x − width/2)·s − width/2        (offset of the page's middle)
middle = centroid.y − (anchor.y − cropTop − cropH/2)·s
top    = middle − cropH·s·cos(tilt)/2
```

As it shrinks, the page takes on the card's look by `k = clamp((1 − s)/(1 − loadScale))^1.3`:

- **Crop:** the top crops to `cropTop` 47 pt, and the height goes to `cardHeight`.
- **Tilt:** it tips to `restTilt` −6°.
- **Corners:** they round to `pinchRadius` 40 pt within the first 5% of the way (`pinchRounding`),
  then ease to `cardRadius` 15.

The 1.3 power ("pinchEasing") is what made progress gradual, as he asked.

**Rubber banding past the limits.** Below `pinchMinScale` 0.3 the scale gives exponentially:
`0.3·e^(−(0.3 − f)/0.3)`. Above 1 it approaches `pinchMaxScale` 1.06.

**Committing.** It summarises if let go below `commitScale` 0.85 while not growing faster than
0.6 per second, or while shrinking faster than `commitSpeed` 0.6 per second. Otherwise it springs
back to the page on `cancel`, carrying its speed.

**Interrupting a move.** To catch something mid-flight, read where it is, and how fast it's
going if the new move needs it, then start the new move from there. The tab switcher's flight
gets its speed by finite difference over 1/240 s. Never restart from a fixed pose.

---

## 3. Summarise, phase by phase

### Starting

- **Pinch:** a `UIPinchGestureRecognizer` on the page's container, recognised alongside WebKit's.
  - **Taking over:** only when the page is at its smallest zoom and the fingers have closed below
    0.99. Pinching to zoom in still works.
  - **When:** the take-over happens on that first move, so the first frame is already under the
    fingers.
  - **Inputs:** the centroid updates only while two fingers are down. The anchor is where the
    pinch began.
- **When Summarise takes the pinch:**
  - `bouncesZoom` goes off.
  - WebKit's own pinch and pan recognisers are turned off and on again to end them (they moved the
    page underneath and cost frames).
  - The page's scroll offset and zoom are saved, and put back before the real page shows again.
- **Summarise in More:** the page comes back from behind the panel at once (Summarise starts
  from a picture of it) and shrinks to the card on `menuShrink` and `menuCrop` from rest. The
  panel shrinks back into the bar on a normal close's spring as the bar slides off on `barExit`,
  its contents fading to the bar's: about 130 ms in sight. It used to snap shut into the bar
  first, which Bartosz noticed (9 November).

### The card while the model works

**Place:**
- **Loading:** `loadScale` 0.526 of the screen width, top at `loadTop` 149 pt.
- **Shape:** aspect `cardAspect` 0.975 (height ÷ width); the crop shows the page from 47 pt down.
- **Corners and tilt:** `cardRadius` 15 (unscaled), `restTilt` −6° (top towards you), perspective
  2000.

**Shadow:** two layers:
- wide: radius 17, offset 10;
- near: radius 1.5, offset 1, at 0.8 of the wide one's strength.

Both use Rise's charcoal (#343232) and a `shadowPath`. Their strength is `shadow` 0.16 ×
`(1 − s)/(1 − revealScale)`, so the shadow comes in as the page leaves the screen's edges.

**Back card:** a grey (#C7C7CB) card peeks `backPeek` 12 pt above, inset `backInset` 6 pt. It
fades in `backDelay` 0.38 s after the card starts settling, over `backDuration` 0.2 s.

**Swing:**
- **Motion:** period `swingPeriod` 2.04 s, tilt ±2.1°, sway ±6.7 pt, and a 2 pt bob at twice the
  frequency (lowest in the middle).
- **Formulas:** `x = 6.7·sin φ·dir`, `rz = 2.1·sin φ·dir`, `y = 2·cos 2φ`.
- **Direction:** random per run.
- **Ending:** it dies away on the reveal spring after the reveal, and on the close spring when
  closing.

**Bottom bar:**
- **Leaving:** it slides off as the page takes off (on release, or at once from More). It
  uses the background glows' quadratic ease-out (`1 − (1 − k)²`) over `barExit` 0.18 s,
  moving by its height + 4. It starts promptly and slows throughout the exit; Bartosz asked
  to replace the previous accelerating `k²` curve on 16 October.
- **Coming back:** it springs back as the card grows back, with response 0.27 s and bounce 0.25.
  Arc's bar actually leaves in 0.07 s; he chose 0.18.
- **Background coverage:** a non-interactive sibling continues the bar's opaque background
  down to the screen edge, behind the bar and above Summarise. It follows the existing
  per-frame transform with a one-point overlap, covering the upward rebound without changing
  the bar's bounds, clipping, spring, timing or bounce.

**Status bar:** dark over the backdrop. It counts as over the page while the card's top is above
20 pt, and again 0.15 s into the close.

**The request:**
- **Timing:** it waits `requestDelay` 0.35 s after the commit, until the card has about landed,
  because reading the page's text from WebKit costs about a frame.
- **Model:** the shared OpenRouter model, asked for JSON `{overview, sections[{symbol, heading,
  text}]}` with three to five sections. Unknown SF Symbols fall back to a fixed set.

### The backdrop

- **Palette:** Bartosz asked for Rise's app icon colours, with a subtler background while loading
  and after the reveal. The palette is sampled from `Assets/AppIcon/Rise.icon/Assets/Light.png`.
- **Wash:** a 100° linear gradient #FFF8EC → #F1FCFB → #F9F4FE (cream, mint and lilac softened
  towards white). It lightens towards the bottom with #F9FAFD from 68% down.
- **Dark mode** (Bartosz asked on 25 October, finding the light backdrop jarring there): the same
  hues taken down to the bar's dark grey, #282017 → #13272A → #251B32 (umber, deep teal, plum),
  settling to #18181B at the bottom. The glows are deeper and more saturated: cool mint (56, 172,
  160) / blue (66, 112, 204), warm amber (204, 138, 58) / plum (194, 70, 142), at the same 0.55.
  The summary's ink goes near white (236, 236, 241), the question bubble light, (236, 236, 241) with
  #1C1C1E text (dark blue #1E3252 with #A0CAFF until 8 November, when Bartosz asked for light
  bubbles in dark mode and dark ones in light), the card's back #3A3A3C, and the status bar light. The appearance is fixed as
  Summarise opens.
- **Glows:** a cool one (460 pt; mint inner (197, 242, 239), blue outer (206, 231, 251)) and a
  warm one (480 pt; cream inner (254, 234, 202), blush outer (254, 208, 232)). Bartosz asked for
  slightly larger orbs, allowing them to overlap; these are about 20% wider than the original
  380/400 pt sizes. Their baked-in opacity is 0.55, keeping both backgrounds gentle.
  - **Shape:** elliptical (0.85 tall), radial stops at 0, 0.28, 0.62 and 1, blurred σ 40.
  - **Pre-rendered:** drawn once at launch (`prepareGlows`), because blurring them at the start
    stalled frames.
- **Orbit:** they circle each other every `orbitPeriod` 4 s:
  - cool at `(0.5 + 0.34 cos a)·W, (0.41 + 0.22 sin a)·H`;
  - warm opposite at `(0.5 + 0.31 cos(a+π))·W, (0.44 + 0.11 sin(a+π))·H`.
- **After the reveal:** the orbit eases (cubic) to a stop on the left over `settle` 1.8 s. The cool
  glow dims to `coolGlowRest` 0.25 and the warm one fades out over `warmGlowFade` 1.1 s.
- The original Arc wash (#D8D4F5 → #E9D7EE → #FBDAE1), purple/pink glows and violet shadows were
  replaced visually, and the glows enlarged at Bartosz's request; paths and timings remain as measured.

### The reveal

- **Timing:** the summary arrives at a random time, but the reveal waits for the swing to pass
  its middle (every half period, 1.02 s), unless it passed within `syncTolerance` 0.12 s. Arc did
  this in both recorded runs.
- **The card:** it grows to `revealScale` 0.659, with its top at 134 pt, on the `reveal` spring;
  the swing dies away.
- **Haptics:** the hum stops and the dull thud plays.
- **The text:** each block (each of the summary's two paragraphs) starts `textDelay` 0.12 s +
  `stagger` 0.08 s × its index. Its opacity is `1 − e^(−t/0.12)` and its blur `20·e^(−t/0.15)`.
  The blur is dropped below 0.05.
- **The summary itself:** two short plain paragraphs covering the page's important information.
  The overview plus three to five symbol-headed sections was dropped on 20 October: "it kind of
  throws off the visual design".
- **Typography:**
  - Body: 17 pt system on 22 pt lines, #1C1C1E at 85%.
  - Spacing: 24 pt side padding, 18 pt between paragraphs, 64 at the bottom.
  - Placement: a "Summary" heading (15 pt semibold, ink at 55%, centred) sits `headingGap` 10 pt
    under the card in a `headingHeight` 30 pt row, with the summary's ⋯ menu just to its right;
    the first paragraph comes `headingSpacing` 14 pt below that row (asked for on 8 November).
    Before, the first paragraph sat `textGap` 38 pt under the card. The heading reveals with the
    paragraphs, as their first block; the menu fades in with it.
  - The ⋯ menu (`PanelListMenu.button`, Liquid Glass on iOS 26) offers Re-generate
    (`arrow.clockwise`) and Clear conversation (`eraser`, off without follow-ups). Re-generate
    forgets the kept summary, fades the text over `clearFade` 0.2 s, and sends the card back to
    its loading size and swing, with the glows and hum, for a summary made from scratch; the old
    one is cleared after `clearHold` 0.4 s or when the new one comes. Clear conversation
    cross-dissolves every follow-up away and keeps the summary.
- **Scrolling:** everything (card and summary) scrolls together over the fixed backdrop.

### Closing (tapping the card)

- **The card:** every key goes back to the page on the `close` spring: scale 1, x 0, top 0, crop
  0, full height, corners 0, tilt 0. There's no unfold; it simply uncrops as it grows.
- **The summary:** it fades out over `contentsOut` 0.1 s. It also sinks back by `closeRecede` 10%,
  scaled about the middle of the screen. Only the text does this; the backdrop stays.
- **Other parts:** the shadow fades over 0.2 s, and the bar springs back.
- **Scrolling:** a scrolled summary first folds its scroll into the card's position, so nothing
  jumps.
- **The end:** it's done at 7/(ωζ) ≈ 0.74 s. Then the page's saved scroll and zoom are restored,
  and the overlay is removed in the same frame.
- **Touches:** while closing (and while springing back from a short pinch), the overlay lets
  touches through to the page (`hitTest` returns nil), so a pinch can start on it.
- **Catching it again** (`grab(at:)`):
  - **Anchor:** taken from where the card is now. The fingers' scale multiplies the card's
    current scale.
  - **Look:** the gap between its crop, corners and tilt and the pinch's own for that size fades
    on `grabBlend`, re-applied every frame even while the fingers rest.
  - **Continuity:** the glows carry on from their angle, and the swing stops.
  - **Summary:** if it had one, it isn't asked for again. Let go, it comes forward at once, as a
    recalled summary does (below). A failed or missing summary is asked for again.

### Recalling a summary (20 October 2026)

- **Memory:** each tab keeps its last successful summary in memory, while the page is the one
  summarised: the same web view, address and history entry, with no navigation or reload
  committed since. It's lost when the app is killed.
- **Re-summarising** (a pinch, or Summarise in More) an unchanged page doesn't ask the model.
  Unchanged means, in memory, the same web view, address and history entry with nothing
  committed since; across launches (`SummaryCache`, on disk in Caches, the newest 300), the same
  address and text, fingerprinted as Summarise would send it: half a second and three seconds
  after a page loads, and again as a pinch starts, in time for letting go (the load's can be of
  text still landing: on the iPhone the Mercury 3 post's differed from what was sent, so going
  Back and Forward summarised it again). A summary is kept under the text sent and the load's
  fingerprint; failing every lookup, the request itself looks on disk by the text as it is
  before asking the model (a normal reveal, with no wait). The log's "summary cache" events say
  which found it. Not in private browsing. Before 21 October it was memory only.
  The card flies straight to the revealed card's place (`revealScale`, `revealTop`) on the same
  release or More springs, with no swing, hum or thud, and the glows settle as after a reveal.
- **The text** is there from the start and comes forward: the close's sinking back, the other
  way. It grows from 90% to full size about the middle of the screen on the `close` spring,
  as it fades in over `recallFade` 0.15 s, sharpening very slightly as it comes: the whole
  summary from a `recallBlur` 3 pt blur to none, on the same spring (tried on 21 October at 3 pt,
  then 7, then back to 3; it was sharp throughout before). The follow-up field comes with it.
- Laying out the recalled text happens at the release; its time is in the log's "summary
  recalled" event.

### The follow-up field (20 October 2026, being tuned)

- **Always there, at the bottom:** once the summary shows, a borderless, unfilled field is held
  `followUpBottomGap` 12 pt above the keyboard when it opens, and `followUpRestLift` 12 pt
  higher again over the bottom of the screen when it's down, 24 pt in all (both asked for on
  20 October, over resting it under the last paragraph; 12 pt over the bottom was a little low).
  The keyboard picks it up once it reaches it. The keyboard layout guide doesn't use the bottom safe area: the browser raises that
  over its bar, which held the field about 75 pt too high. Its
  text is on the paragraphs' 24 pt edge, unfocused, with "Ask follow up about page" in 35% grey.
  It used to fade in as one more block after the last paragraph; since 26 November it fades in
  with the page as it shrinks into the card (its opacity following the card's scale from where
  the page was let go, or from full size for Summarise in More, to the loading size), and takes
  a press from then, before the summary comes (asked for on 26 November). What's typed stays as
  the summary is revealed. Sent before the summary shows, the summary is dropped: its request is
  cancelled (or, come already but not shown, it's forgotten), the card settles where a summary
  leaves it, and the question goes first, with no "Summary" heading or menu, answered from the
  page alone (`PageSummary.questionPrompt`). Such a conversation isn't kept, so summarising the
  page again asks for a summary afresh. It focuses, and the keyboard starts
  up, the moment a finger lands on it (a zero-duration press), not when the finger lifts; he
  asked for that over telling taps from scrolls.
  The old pull-out ("Keep pulling to ask follow-up", rising and growing from the bottom of the
  screen) was replaced on 20 October on request, and so was pulling past the end to focus it.
- **Focused,** the field moves right by `followUpAccessory` 36 pt for a plus on its left (it does
  nothing yet) and leaves as much on its right for a microphone, both ChatGPT's own
  (`plus-lg-light-20` and `microphone-light-20` from its web app's icon sprite, in the `Plus` and
  `Microphone` assets, at 22 pt), so their lines match: 1.33 of 20, about 1.46 pt. SF Symbols'
  regular plus was about 1.6 pt beside it.
  Both are #1C1C1E at 55% (the placeholder is 35%). They come in `followUpRowDelay` 0.08 s after
  the field is focused, as the keyboard starts up, and go at once unfocused, as Find's Ask button
  does: the move on a spring of 0.3 s with bounce 0.25, the two fading, growing from 25% and
  sharpening from a 4 pt blur (`BlurCrossfade` `.symbol`), together. Pressed, they shrink to
  `AddressBar.pressedScale` with the bar's light rigid tap (intensity 0.5), as the bar's
  buttons do. Asked for on 21 October.
- **Dictating:** holding the microphone (0.15 s) listens exactly as holding New Page does, with
  the same `VoiceInput`, hum and on-device transcription, the microphone swapped for the red
  waveform following the voice (`BlurCrossfade` `.symbol`, as New Page's plus). Letting go swaps
  it back and puts what was said in the field after anything typed, ready to send.
- **The summary under it** scrolls behind the field and fades out over `followUpFade`: 140 pt, the
  text's opacity going as (1 − u)², so it's gone quickly and then a long faint tail. It was 24 pt
  linear at first, then 60; on 20 October it was picked from fifteen tried side by side over a
  first summary's paragraph (the `fades` replay: linear, smoothstep, (1 − u)² and 1 − u² curves,
  60 to 160 pt, some held wholly gone over 16 to 40 pt above the field). It ends
  `followUpFadeInto` 10 pt into the field's empty top, just above its text (a gradient mask on the summary, moved each frame with the field and the scroll).
- **How far it scrolls:** to the last line 130 pt above the field, where the fade starts, and no
  further, with the keyboard open or not. The inset is kept each frame from the first summary on;
  set only when the keyboard moved, it left a long first summary's end under the field. It used to grow the content by the keyboard's height
  as well, which let a swipe take everything off the screen (asked to go on
  20 October).
- **The keyboard:** the field rides on it by `keyboardLayoutGuide`, so it rises, falls and is
  dragged away exactly with it. The summary's bottom inset follows, but the summary itself stays
  where it is as the keyboard comes up, or, scrolled to its end, stays at its end, the last line
  rising with the field. The inset grows before the content gives up an answer's room: the other
  way round, UIKit clamped the scroll in between and it jumped up, hiding the end (reported
  20 October, after asking a question and pressing into the field again). Moving it with the
  field wherever it was scrolled went too, also asked for on 20 October (it was there for when
  the field sat in the content). As the keyboard goes, it comes back only as far as its end
  needs, inside the keyboard's own animation: a UIView animation with the notification's duration
  and curve (curve 7 shifted into the options). A `followUpScroll` spring, before that, ran
  behind the keyboard and let it cover the field for a moment. The keyboard dismisses interactively, and a tap anywhere but the field lets
  it go (only that: a tap on the card with the keyboard up doesn't also return to the page).
- **Asking (Return):** the question flies up as in the ChatGPT app (see "The send" below) as the
  keyboard goes, into a bubble on the right, the last `contextLines` 4 lines before it left
  in sight above (asked for on 20 October, over the bubble going to the very top). It shimmers there
  with Find's Ask shimmer (an 80 pt band sweeping its glyphs over a second, then resting 0.5 s
  before the next, asked for on 8 November)
  while the summary's hum plays and the model answers. `PageSummary.answer` sends the page, the
  summary as the model's first reply, and the earlier questions and answers.
- **The answer:** the shimmer fades over 0.15 s, its opacity alone (`animation(_:body:)`): an
  `.animation(value:)` on the whole overlay also eased it along with the answer's layout landing
  under the bubble, so a clipped copy of the question, the band's, slid up there as it faded
  (reported 20 October). The answer streams in under the bubble token by token, with Find's
  Ask entrance (`TokenStream`: each word fades in, unblurs and goes from a tint to the ink; Find's slide in from the right was taken out on 8 November),
  asked for on 8 November; the first words' thud ends the hum. Before, the whole answer
  revealed at once as the summary's paragraphs do. The bubble is already where it goes, so nothing scrolls (the old
  scroll on to keep the question 110 pt down went). The field stays at the bottom throughout,
  empty, and takes taps again once the answer has come.
- **Closing:** the field fades and sinks back with the summary, and a pending question is
  cancelled. The fade over the text stays as it was, sinking back with them; it used to be
  dropped at the close, so the text under the field showed in full at once (reported 21 October). Caught and revealed again, the summary comes back with its questions and answers, which are
  kept with it on the tab and on disk (`SummaryCache`).

### The send (20 October 2026)

He asked for the ChatGPT app's send, from his recording of it (`chat-sending-animation.mp4`,
720 × 720, 30 fps content at 60), first recreated in Stratus's Agent Lee sidebar, where it
matched within 0.4% sideways and 0.65% up. Measured by tracking an emoji frame by frame over two
sends and fitting springs (under 0.5% RMS; the second send agreed):

- **Path:** the text lifts off where it sat in the field and sweeps up and right into its bubble.
  Sideways and up have their own springs, and sideways finishing first bends the path. It's
  `SendMotion` in `SendFlight.swift`:
  - across: stiffness 7225, damping 357 (mass 1), leaving at 112 widths a second, i.e.
    `SummariseSpring(85, 2.1, 112)`: 55% at +17 ms, 77% at 50, 95% at 117;
  - up: stiffness 441, damping 48.3, from rest, i.e. `SummariseSpring(21, 1.15)`: 28% at 50 ms,
    66% at 117, 93% at 250.
- **Surface:** the text stays the same size. The bubble's fill fades in at full size, and the
  text goes from the field's ink to the bubble's blue, together, after `surfaceDelay` 0.09 s
  over `surfaceDuration` 0.35 s, ease-out cubic (0.33, 1, 0.68, 1).
- **Sent from further up:** the question is always the last thing, what it follows never under
  it. With the summary's end below the field, the flight starts from where that end sits just
  above the field (a jump, as in ChatGPT), and the scroll alone carries the text up, held in its
  place in the content, so the end of the last answer rises with it. Before, the scroll's long
  way left the end of the answer behind and the bubble flew over it (reported 20 October).
- **Checking it:** window snapshots (`drawHierarchy`) show the summary's model scroll but the
  fade placed from the presentation, so mid-flight frames from the replays look wrong (the
  bubble missing, text near the top dimmed). Record the Simulator's screen instead
  (`simctl io … recordVideo`) and take frames with ffmpeg.
- **Where it lands:** the bubble's top under the last `contextLines` 4 lines before it (22 pt
  each, after the 18 pt paragraph gap), the top of those `topGap` 12 pt under the status bar. In
  ChatGPT it goes to the very top; here what it answers stays in sight, as asked. The summary scrolls
  it there on the same upward spring, so on screen the text rises exactly on that curve. The
  content keeps a screen's room under the latest bubble, so the answer generates in empty space,
  as in ChatGPT, and the summary doesn't jump back when a short answer comes.
- **Around the bubble:** 24 pt under the text before it (a paragraph's 18 and `questionLead` 6)
  and `questionSpacing` 30 pt over its answer; 18 and 24 until 21 October, when a little more was
  asked for.
- **The bubble:** right-aligned 16 pt from the screen's edge, at most 72% of its width; 18 by
  14 pt padding (16 by 10 measured from ChatGPT; a little more was asked for on 20 and 21 October, to 18 by 14), continuous corners of half a one-line bubble's height, so one line is a full pill (20 pt until 8 November); in light mode fill #1C1C1E and white text (8 November; the
  blue #E6F3FF with #2D5B9F text before, sampled from ChatGPT's recording). Summary type, 17 pt on 22 pt lines.
- **How it runs:** the copy (the text drawn once by `ImageRenderer` as a mask over a colour, and
  the fill) and the scroll fly on Core Animation keyframes sampled at 120 a second, flushed
  before the keyboard's teardown, which holds the main thread about 47 ms. The bubble lays its
  text out in the size the copy was drawn at, so they land on the same lines. It waits hidden
  and takes over once the copy is within `settled` 0.25 pt and the fade is done (about 0.6 s).
  A drag takes the scroll from the flight; closing drops it.
- **Reduce Motion:** the bubble shows in place and the summary jumps to it.
- **`SummariseSpring` fix:** its overdamped branch (ζ > 1) had a sign wrong and started at the
  wrong speed (−69 per second for a v₀ of 112). Nothing used ζ > 1 before these two springs.

---

## 4. The horizontal tab switcher (15 October 2026)

Bartosz supplied `ScreenRecording_10-15-2026 19-51-35_1.MP4` and asked to replace the
previous two-column Safari-style grid with Arc Search's overlapping horizontal deck.
The reference is 1180 × 2556, approximately 59.94 fps, 16.76 s long. Frame strips and
full-size samples live in the ignored `build/arc-switcher-reference` folder.

### Measured reference

- The first button entry starts near 0.89 s; the page moves towards the right, while older
  cards rise out of the toolbar stack near the lower left. Most movement finishes in
  0.3–0.4 s. The second entry at about 2.77 s repeats that path.
- Settled cards are approximately 70% of screen width. Their height is approximately
  70% of the screen below the status strip, placing their top near 19% and bottom near
  84% of screen height. This preserves the page's proportions instead of squashing it.
- The most recent active page becomes the right-hand card; the preceding tab is in front
  of the deck. Older cards compress behind its left edge, dim slightly, and overlap.
  There is no rotation or 3D tilt once settled.
- Horizontal swipes bring each card forward, with momentum and snapping. Favicons and
  truncated titles sit above each card. Near 12 s, swiping a card upwards closes it and
  lets the remaining cards settle into the gap.
- These are measurements of the supplied video, not a claim that Arc's private spring
  constants are known. Rise uses the same geometry and comparable timing with its own
  subtle spring response.

### Geometry and order

`TabDeckLayout.swift` owns the geometry. Native horizontal `UIScrollView` movement
supplies tracking, rubber banding and deceleration; the deck lays out its visible cards
from the fractional scroll position. The next card is 57% of a screen width to the right;
older cards compress into the left stack, reducing by 2% per step left of focus, capped
at 8%, shrinking equally at the top and bottom. The centred card and every card to its
right remain at full size; moving farther right must never shrink a card. Left-side pages
also gain a black overlay continuously with depth: 14% per step, capped at 36%. Centred
and right-side pages remain undimmed. At the last card (20 October) the deck centres and the
stack behind takes the shape measured from an Arc Search screenshot he supplied: the card
behind is 97.2% tall with its left edge about 1.7% of the width in (7 pt), the next 91.6%
with its left edge about 3% off screen (−13 pt), showing much less of itself, and the rest
wholly off screen with their favicons. He first asked for equal slivers, then for Arc's
shape instead. Between the last two cards the two layouts blend with the scroll position. A
favicon whose card is just off the left edge stays 4 pt in, tucked under the next one's, as
in Arc; further off, it goes with its card.
Captions sit 6 pt to the right of the page’s left
edge, including the favicon when its title is hidden. Only the centred card shows its
title text: it fades out before the next title fades in, while neighbouring favicons remain
visible, except where one would sit over a shown title: it fades with that title's opacity
over 12 pt as the title reaches under it. Hidden cards outside the nearby stack do not lay out every frame, and slot lookup
is constant time.

The switcher retains a local most-recently-used display order by tab identity, with the
active page last. It never reorders the browser's shared tab list or changes selection
merely because someone swipes through previews. It opens focused on the preceding tab,
leaving the current page visible on the right; a single tab is centred.

Cards have 26-point continuous corners (22 until 20 October, when he asked for a little more). Their subtle shadow retains opacity 0.10,
radius 6 pt and a 2 pt downward offset, using an explicit rounded path. The moving page
shares bounds, position, corner-path and opacity keyframes with its shadow, so the shadow
forms during movement and hands over at landing. There are no close buttons (removed on
20 October); cards close by swiping up, or with VoiceOver's Close Tab action. The last tab
cannot be removed. An upward
close keeps the whole tab opaque under the finger and throughout its offscreen flight.
`TabDeckDismissal` captures the displayed cards when the drag begins. The tab behind the
focused one moves right, grows to full size and loses its depth shading as the finger
goes up. Progress is `0.85 × (1 − e^(−rise / (0.5 × cell height)))`: it starts gently (he
found the old `rise / (rise + 0.22 × cell height)` far too quick, nearly arrived by 75% of
the way up) and never passes 0.85 under the finger, so release finishes the last part.
Reversing the finger reverses that progress. A card can also be pulled down, even the last
one: it follows UIScrollView's rubber band (`150 × (1 − 1/(0.55 × pull/150 + 1))`), and the
others lean the opposite way, progress `−0.45 × offset / (offset + 0.1 × cell height)`,
before springing back on release. Closing the first
card instead pulls its successor left. Cancelling springs the survivors back to their
original layout. Release carries the drag's speed into a 0.36-second spring with 0.06
bounce, matching the app's soft settles; this does not change the bounce-free entrance.

Closed tabs are kept in memory (up to 50, gone when the app is killed). Shaking the phone
reopens the last one, and the one before on each shake after: in the switcher its card
drops back in from above, focused in its old place, as the others spring (0.42 s, bounce
0.08) from where they were; on a page it opens. A medium impact confirms it. `RiseWindow`
takes shakes nothing else used and calls the front browser; if it has nothing to reopen,
the system's shake to undo runs.

The discarded view is removed offscreen, without a second animation back towards the
deck. The release spring already runs while that tab flies away, and deleting the tab
does not restart it. Content offset and viewport anchoring update together so shrinking
the scroll range cannot shift the deck abruptly. The reflow commits before live-page
WebKit work; a new close or horizontal swipe can catch its displayed pose and size. A
close from VoiceOver's action keeps a small shrink/fade. Each tab is one VoiceOver target,
with horizontal accessibility scrolling and the Close Tab custom action.

### Springs and entry

Tab-specific values are in `TabDeckMotion`, independent of Summarise:

| Phase | Angular frequency, damping, initial progress velocity |
|---|---|
| Button size | (26, 1, 8) |
| Button position | (25, 1, 9) |
| Crop and corners | (28, 1, 0) |
| Older tabs rising | (22, 1, 0), at most 48 ms of depth delay |
| Swipe release size | (18, 0.86, 0), with the finger's measured velocity |
| Swipe release position | (16, 0.92, 0), with the finger's measured velocity |
| Opening a settled card | (21, 0.96, 7) |
| Cancellation/reversal | (22, 1, 0), carrying the current velocity |

The current page uses a quick `snapshotView` replica. Its flight commits before drawing
its saved bitmap. `TabDeckEntrance` then commits the other tabs' position, transform,
rounded corners and shadow paths before that deferred bitmap work starts. They rise from
18% of their resting size near the toolbar's Tabs button, gently fanned, with captions
already attached to them. Entry springs are critically damped: the cards approach their
positions and size without overshooting or bouncing. The stack’s 0.46-second keyframes
normalise the spring’s final sample to its resting pose, avoiding a small endpoint snap.
Most movement finishes within 0.3 seconds. The deck background is opaque from the first
frame; no global fade delays the tabs until the current page has finished moving.

Every explicit keyframe animation requests 80–120 Hz, preferring 120. A rate-holding
display link covers finger tracking, flights, horizontal scrolling, and close gestures.
During flights, no page/layout/snapshot work runs once per animation frame on the main
thread. Finger-driven horizontal scrolling lays out only the nearby visible cards. Both resting
cards and the page still in flight belong to the native scroll view’s gesture ancestry.
The close pan uses a separate gesture delegate: UIKit also calls UIView’s similarly named
gesture-admission method before movement has supplied velocity. A vertical-only override
on the card can reject the horizontal scroll pan. The card is a UIControl with explicit
8-point tap tolerance, rather than a UIButton with competing selection recognizers.
Leaving that tolerance permanently cancels activation for the touch, even if it returns
to its starting point; ordinary taps retain the 97% press scale and quick opening flight.

### Corners and interruption: do not regress

- **The full page starts with the device's own corner radius, all four corners, in its
  very first moving frame.** It eases towards the card's radius. Older cards likewise
  start with generous device-like rounding before they grow out of the small stack.
  As of 21 October this comes from public iOS 26 container-concentric corner geometry,
  resolved on an invisible, noninteractive view behind the window's root content.
  It measures 55 pt on the physical iPhone 14 Pro. Resolve its initial layout before
  querying, and keep it outside the shrinking page's transform so the measurement
  cannot change with the animation. Older iOS and detached views use the 32 pt fallback.
  A returning full-size page clears its temporary clipping explicitly at completion.
- A bottom-bar swipe uses the same early rounding and finger anchor as before. Progress
  remains `rise / (0.45 × screen height)`; scale now reaches the deck's 0.70, rather than
  the old grid's 0.50, at full travel, and gives exponentially beyond that.
- The bottom edge stays under the finger. A caught page blends under it over 120 pt.
  Release carries size, position, height, crop and corner velocity onto separate springs.
  It starts from the last *displayed* pose, including the crop, so a final unrendered
  touch update cannot produce a one-frame jump. There is still no release haptic.
- Tabs again reverses the current flight from its position and velocity. Opening a card
  starts at its actual pressed presentation frame, including depth scale. Horizontal
  swiping can catch an entry: the entering page follows the deck continuously, and other
  cards shed their remaining entry offsets over 90 pt of travel before settling.
- Settling occurs within 0.5 pt of the destination, with less than 0.1 pt of movement per
  sample. Keyframes share a clock set after their arrays have been built. Completion
  tokens prevent an interrupted flight from later hiding or landing a newer one.

### Verification

`-RiseTabDeckAudit` uses an isolated four-tab session with local fixtures and a live WebKit
page. It records positions/timing, verifies the first corner keyframes for *all* entering
cards, horizontal snapping, session-order preservation, reversals, horizontal catches,
strong flicks, swipe-to-close and its cancellation, dark mode and the last remaining tab.
The first complete simulator run passed 32 checks: button flight 0.308 s and approximately
17 ms from action to the first render-server commit. The first radius was 62 pt (that
simulator's screen), easing to 22 pt. These are simulator measurements, not a physical
120 Hz capture. Record the simulator replay separately to inspect the real displayed
frames; `drawHierarchy` can return a stale snapshot while a scroll view's layers animate.

The physical iPhone 14 Pro also passed all 37 motion checks. Its button flight was
0.308 s, with approximately 15 ms from action to the render-server commit. This verifies
the real device paths and timing; it does not measure physical display scan-out or certify
an uninterrupted 120 Hz refresh rate.

The 16 October follow-up adds title isolation, left-stack depth scaling, full-size right
cards and vertical centring checks. Verify real left/right finger drags in Device Hub
as well: programmatically changing scroll offsets or invoking scroll delegates cannot
detect touch-routing regressions.

The initial closing follow-up passed 71 deck checks and 108 interaction checks on Simulator.
It checks opacity throughout the committed offscreen flight, cancellation, reflow from
the neighbour's displayed position, closing the rightmost slot as the scroll range
shrinks, and closing during the incoming stack's animation. A caught entrance restores
its surviving cards' full size and final corners during reflow. The test target also
builds successfully; the recorded replay was inspected for the closing handoff.

The subsequent interactive-close pass passed 83 deck checks and 108 interaction checks
on Simulator. It additionally verifies that the predecessor moves right during the drag,
grows and brightens with progress, follows a reversed finger, returns on cancellation,
and becomes focused after the close. Release starts from its displayed position and its
spring is not replaced when the discarded view is removed. The replay also covers catching
a cancellation with a new close or a horizontal swipe, and the first card's successor
moving left when no predecessor exists.

---

## 5. Performance: what was measured and why it matters

Measured on the iPhone (ProMotion, iOS 27.2) unless noted.

- **120 Hz needs opting in.** iPhone apps run at 60 Hz unless the Info.plist has
  `CADisableMinimumFrameDurationOnPhone` = YES. Display links ask for 60–120 Hz, preferring 120.
- **Drive frames from the display link, on its `targetTimestamp`.** Compute every value as a pure
  function of time, which also makes it replayable.
- **But a display link stops whenever the main thread does.** Anything that has to keep moving
  through other work, such as the tab switcher's flight while New Page brings the keyboard up,
  should be precomputed from the same function and handed to Core Animation as keyframes, which
  run on the render server.
- **A fast pinch is over in about 0.1 s.** Any stall at its start loses the whole gesture: the
  page sat still, then appeared as an already-small card ("it kinda skips the animation").
  - `drawHierarchy` of the page cost 26–34 ms.
  - Creating `CHHapticEngine` on the main thread also stalled it.
  - Starting cost 40–88 ms in total.
  - Fixes:
    - The card is a `snapshotView(afterScreenUpdates: false)` replica, at 4–5 ms. It's static and
      renders inside 3D transform layers.
    - The haptics engine is made and started on a detached task.
  - Starting now costs about 8 ms, at most one dropped frame.
  - Stalls of 105–125 ms at the start on heavy pages (Wikipedia's Popemobile), by pinch or from
    More, measured on 8 November with a System Trace; Time Profiler alone missed the worst, as
    the main thread was blocked rather than busy:
    - The page's top-edge colour (`PageEdgeTint`) sampled as Summarise moved the page: a
      `takeSnapshot` that waits for WebKit's next paint and then the render server, on the main
      thread, 118 ms on that page. Sampling is paused while Summarise is open and catches up as
      it closes.
    - The bar slid off by `UIView.transform`, which has everything in it recompute its safe
      area: the search panel, its rows and the settings panels laid out again, about 50 ms in
      the first frames. It slides by its layer's transform instead.
    - The browser's view was laid out in every Summarise frame: Core Animation lays a layer out
      again when a sublayer's geometry changes, and the bar and its underfill move every frame.
      Each pass set the tab switcher's insets, which laid its deck out again, and updated safe
      areas across the window (14 ms of an opening's first 0.75 s, now 3). While Summarise is
      up, `viewDidLayoutSubviews` returns early unless the bounds, safe area or keyboard changed.
    - A recalled conversation drew each question to an image to measure its bubble; the sizes
      are now kept for the session.
    - Left as measured with Animation Hitches on 9 November: a warm reopen of Popemobile (2159 pt
      with three follow-ups) misses 0–2 single frames at its start, flagged as an expensive app
      update (laying the summary out, about 9 ms) and an expensive render (the page's replica);
      the first after launch about 21 ms, paging in SwiftUI and fonts. Moving the summary's host
      in a plain container, or out of view controller containment, changed nothing measurable.
    - Haptics were suspected first, as "haptics ready" was logged as each stall ended, but it was
      only held up by them. Each Summarise did start its own engine; one is now kept for the app
      (`SummariseHaptics`).
- **Keep work out of the release.** The model request waits 0.35 s; the haptic engine is already
  running.
- **Measuring the summary** (SwiftUI `sizeThatFits` for a 1355 pt summary) took about 40 ms.
  It happens while the card swings slowly, so the card moves under a point; left as is.
- **The reveal's blur** needs about 11 offscreen passes in one frame (seen in an Animation Hitches
  trace); work per frame peaks around 6 ms.
- **The live-page handoff must stay cheap too.** A close on apple.com had 88 steady 120 Hz
  callbacks, then gaps of 19, 14 and 33 ms just after it finished. Three real-device replays
  reproduced 21–33 ms gaps there, despite the log's cleanup block taking only 1–4 ms.
  - Time Profiler caught `CHHapticEngine`/`CHMetrics` destruction and the audio session's
    synchronous XPC in the display-link autorelease pool, outside that cleanup measurement.
    Engine shutdown and release now run on a worker, also when a scene ends during preparation.
  - SwiftUI also updated its environment and bridges, then destroyed the hosting view after
    the Core Animation commit. Retaining the host alone still left a first-close hitch.
  - Each browser now keeps one light summary hosting controller as a child. Its hidden view
    moves directly between the attached scene and the browser, so it never leaves the window
    at a handoff. Each new scene still has a fresh reveal model and request; the model is
    installed when its summary arrives. The page replica and scene are released normally.
  - Three long-summary closes on the iPhone then had 88 close and 61 post-close callbacks
    each, with no dropped callbacks and a worst gap of 8.4 ms; cleanup was about 1.1 ms.
    Animation Hitches also reported no rendered hitches in that capture, with the closing
    frames at 120 Hz. Device regressions cover fresh text on successive summaries, release of
    old scenes, and catching a close without losing its summary or the page's scroll position.
- **Real pinches dropped single frames** with Rise's own work at 0.1 ms. WebKit was busy following
  the same fingers, which is why its pinch and pan are now ended when Summarise takes over.
- **The close itself** runs at a steady 120 Hz: 88 of 88 frames on a real close.
- **Tabs, then New Page within 100 ms** hitched (he noticed; it was real). Measured with the
  `tabsNew` replay and Time Profiler:
  - The Tabs press held the main thread 45–75 ms: `drawHierarchy` for the card (about 27 ms) and
    blurred copies for the grid's crossfade.
  - New Page held it about 90 ms, then dropped about 160 ms more. Of that, about 37 ms was
    `BlurCrossfade` drawing the bar's contents at 3× and blurring them on Core Image, and the
    rest was the keyboard: `becomeFirstResponder` and `UIKeyboardSceneDelegate` reloading the
    input views. That's system code that can't be moved off the main thread.
  - New Page alone did the same; together it showed because the switcher's display-link flight
    froze through it.
  - Fixes:
    - The switcher's flight moved to Core Animation keyframes.
    - The panel's spring is flushed to the render server before the field is focused
      (`SearchPanel.focus()`).
    - Blurred copies are drawn at 1.5 px per point of blur (1.5× for the panels' 1 pt), so
      about 4× fewer pixels to draw and blur.
    - The moving page is a replica, and its card's picture is drawn after takeoff.
  - After the fixes, an Animation Hitches trace of all six rounds shows no Tabs+New Page or New
    Page frame later than 8 ms. Tabs alone still has a late first frame (about 30 ms of work
    before its first commit, from rest), with a steady 120 Hz after it.
- **Delayed button/card takeoff (14 October 2026):** the grid's blurred snapshot still ran
  before `settle`/`grow`, and selecting another tab did WebKit/tint/session setup before
  `dismiss`. The native `InteractionAudit` measured action-to-render-server commit at
  50–57 ms on the simulator. `fly` now explicitly flushes its keyframes before preparing
  the grid crossfade; selecting the live page happens after `dismiss` starts its flight.
  The same audit measured about 13–28 ms for button entry and 1–3 ms for opening cards.
  These are simulator commit timings, not physical display latency. Springs, durations,
  120 Hz requests, and catching/turnaround remain the same. Subsequent feedback asked for the
  other cards to be waiting behind the shrinking page. Button entry now sets the grid fully
  visible before committing the flight and makes no incoming blurred copy. The outgoing
  grid crossfade when choosing a tab still runs after the flight's first commit.
- **The panels' own blur went (22 December 2026):** the user asked for the large blurs to go, as
  the bar's contents swapping behind an expanding panel hardly showed theirs, and to keep the
  icons' and other small ones. `BlurCrossfade`'s `.surface` has no radius now, so opening a panel
  copies nothing; its fades, scale and timing are as they were. The small blurs are drawn and
  softened in one go on the processor (`ScreenBitmap`) rather than on Core Image.
- **Taps on a moving deck (22 December 2026):** "when I'm swiping and I see a tab I tap it and it
  doesn't open". The scroll view took the first touch to stop itself, and the card under the
  finger had usually moved on by the second. `TabDeckTap` opens the card *drawn* under the
  finger, however fast it's going: within 0.4 s, 10 pt of where it began, and slower than
  200 pt/s once it's more than 6 pt away. Anything longer or further still catches, drags or
  flings the deck. Its card shows the press after 70 ms, so a swipe never flashes one.
- **Pictures crossfade into their pages (22 December 2026):** "could it be done with a quick but
  smooth crossfade instead of an immediate switch?" A card grown to fill the window used to be
  taken away in one frame, and a tab that had yet to load went from its picture to white and a
  spinner, then the page. Its picture now stays as the page's cover (`coverPage`, `landOnPage`),
  the same one a cold launch has. A page that's there fades in over 0.2 s; one that isn't, over
  0.25 s, 0.3 s after it has loaded or 1.5 s after it first paints, whichever's first. Touching the
  page shows it at once (0.15 s) if it has painted. Turning a flight round, or letting a swipe go
  short, still ends on the replica, which is the page as it is.
  - Checked by recording it with inverted pictures: brightness went from 17 to 235 over 0.23 s at
    a launch, and from 64 to 188 over 0.24 s in a tab, on an even S-curve.
  - The keyboard's warming began as a page finished loading and held a fade up for a second, so
    `isQuiet` now waits for the cover to have gone.
- **Sideways swiping through the deck (8 November 2026),** with `tabsSwipe` on the iPhone 14
  Pro: an update (the deck's layout and its commit) costs about 1.8 ms, and Animation Hitches
  traces found no hitches across the sweeps. The worst updates are the first time a card comes
  into view after a relaunch: its cached JPEG is decoded inside the commit, 7–9 ms (12–20 ms on
  the Simulator). Drawing cached pictures off the main thread first removed those, but traces
  showed no hitches from them either way, and it would hold every restored tab's picture
  decoded, so it was left out. `byPreparingForDisplay()` didn't remove them on the Simulator.
- **Core Animation keyframes play at 60 Hz unless asked.** Measured with the `tabsPress` replay
  (nothing else asking for frames): the switcher's flights ran at 60 Hz except while the grid's
  UIKit crossfade ran alongside. With `preferredFrameRateRange` 80–120 on each keyframe animation
  they ran at 120 Hz for the first 0.35–0.45 s, then iOS still dropped to 60 for the slow end of
  the flight (0.75 s into the card, 0.52 s back). A display link that does nothing, asking for
  120 Hz, held from the flight's start to its landing, keeps every frame at 120 Hz. The replays
  that record frames with a display link hide this, as their own link holds the screen at 120.
- **Finger tracking needed the same rate request.** An Animation Hitches trace of `tabsDrag`
  showed the slow drag and reversal at 60 Hz, then 120 only after letting go. Holding the
  switcher's own rate link from `prepare` through dragging, catching and landing changes both
  of those tracking phases to 120 Hz on the iPhone. The replay polls the presentation layers
  without a display link so its measurement cannot make the screen faster itself.
- **The follow-up field's keyboard (21 October 2026),** measured on the Simulator with the
  `keyboardTiming` replay, which forces the software keyboard as WebDriverAgent does (a headless
  Simulator otherwise acts as if a hardware keyboard is attached and shows none). From the press:
  - Cold, the launch's first keyboard: `becomeFirstResponder` held the main thread 60–110 ms, the
    keyboard's will-show came at 140–210 ms and the field (riding on the keyboard) moved at
    160–230 ms, with a 90–120 ms frame.
  - Warm, every later one: 15–30 ms held, will-show at 60–85 ms, moving at 75–115 ms, with a
    45–50 ms frame right after focusing.
  - Between focusing and will-show the main thread is idle (a `sample` showed it in the run
    loop): it waits on the keyboard, which iOS hosts in another process. Nothing in Rise can
    shorten that.
  - The plus and microphone coming in make no difference (`noAccessories` measures without them).
  - Warming at launch (`KeyboardWarmer`: an off-screen field with the follow-up field's traits,
    focused and let go in one turn of the run loop, nothing shown) brought the cold case to
    115–135 ms for will-show and 140–180 ms for moving. A warmer without the field's traits
    (no suggestions, a plain return key) helped less. Rise now warms it a second after the browser
    first shows, unless New Page opens at launch or anything else is under way.
  - The on-device Summarise log now records each press: "follow-up pressed" (warmed or not),
    "follow-up focused" (how long it held the main thread), "keyboard will show" and "field
    moving", each in milliseconds after the press.
- **Follow-up keyboard on the physical iPhone (21 October 2026):** Time Profiler with waiting
  threads and context-switch samples on the iPhone 14 Pro, iOS 27.2 (24B5084k), using the normal
  signed Debug build and `keyboardTiming`. All four openings were in the foreground. The first
  focus of the launch held the main thread 110 ms, will-show came at 214 ms, and the field moved
  at 241 ms. Later focuses held it 68–74 ms, will-show came at 145–151 ms, and the field moved
  at 159–162 ms. The first focus of a launch is not necessarily a cold keyboard process.
  - Most sampled focus time was inside `UIKeyboardSceneDelegate` reloading input views and the
    keyboard state manager configuring its delegate, layout, predictions and input traits.
  - Unlike the Simulator measurement above, the interval after focus returned was largely more
    main-thread UIKit work: its deferred `setInputViews:` and `UIInputWindowController` placement
    and layout. It was not simply an idle wait for the keyboard process.
  - A substantial recurring stack was `_UIKBHTVerifyFrameworkDepth` → `dladdr` → dyld symbol
    lookup. Its sampling weight before will-show was approximately 50–61 ms on the three later
    openings; sampling weights are estimates, not exact independently timed subintervals.
  - Rise's editing callbacks and `BlurCrossfade` were absent from the later focus-to-will-show
    samples; the 5 ms sampling interval cannot rule out smaller costs.
  - The same Debug build with `noAccessories` (bypassing the plus/microphone transition and its
    focus-time haptic preparation) still took 158–163 ms to start moving on later openings,
    averaging 160 ms versus 161 ms normally. Focus averaged 72 ms versus 71 ms, and will-show
    averaged 147 ms in both. Three later openings per condition show no material saving from
    removing the accessory transition; this is not a claim that its cost is exactly zero.
  - Captures and exported stacks are in `build/profiles/follow-up-iphone-20261021/`, with the
    clean normal-build baseline in `debug-clean-baseline.trace`. Interrupted captures and
    background-only openings were discarded. The debug replay now keeps the phone awake for
    its measurement, restores the previous idle-timer setting afterwards, and creates its output
    directory before writing `keyboard.txt`.
- **Opening the panel's keyboard** still costs the main thread about 160 ms, and closing it
  (`resignFirstResponder`) about 47 ms. Only what runs on Core Animation stays smooth through
  that.
- **Search and Downloads panel tracking (16 October 2026):** the panel pan did not hold a
  high-refresh display link, unlike the tab switcher. `PanelMotion` now requests the screen's
  maximum rate (up to 120 Hz) throughout tracking and the release spring, then invalidates its
  link. It also stops when the scene becomes inactive. This includes both Downloads detents.
  A focused Simulator replay found repeated search closes doing 36–40 ms of synchronous work
  before the first commit, with a cold first close at 317 ms. A symbolicated `sample` capture
  attributed release work to keyboard resignation and `BlurCrossfade` snapshot/blur preparation.
  Closing now flushes the sheet and page-return animations before that work. The first fixed
  replay committed them in 2.1–4.9 ms; total synchronous release work still took about 40 ms,
  but now runs after the render server can start moving. Drag updates averaged 0.5–0.6 ms.
  These are Simulator CPU/commit measurements, not a physical iPhone 120 Hz verification.
  The Simulator reports a 60 Hz maximum, which the request respects.
  `-RisePanelMotionAudit` replays slow tracking and release without an extra measuring display
  link; `-RiseWaitForProfiler` pauses at `Library/Caches/PanelMotionAudit/ready.txt` until a
  sibling `go` file exists. Search and Downloads drags also retain the last 20 frame/work logs
  in `Library/Caches/Panels/log.jsonl`, written on a utility task after settling. Read them with
  `scripts/panel-motion-log.py --simulator <UDID>` or `--device <ID>`. Long display-link callback
  gaps identify main-thread stalls; they do not establish a rendered hitch while Core Animation
  is running independently.

---

## 6. Bugs and pitfalls that were hit

- **The page moved underneath while hidden.**
  - Cause: two fingers pan a `UIScrollView` while pinching, one finger lifting early drags it, and
    touches pass through while closing. The live page then reappeared a little scrolled.
  - Fix: save and restore its offset and zoom, and stop WebKit's recognisers.
  - The log notes "page moved" whenever this happens.
- **Depth sorting in `CATransformLayer`.** The tipped card sorted behind the summary's layers. It
  needs `zPosition` 2000 and to be added last.
- **Measuring SwiftUI too early.** The summary measured 0 tall on arrival. Reset `rootView`, then
  `layoutIfNeeded`, then `sizeThatFits`.
- **Blur clipped by a container** left a hard line mid-reveal (in the playground). Don't put
  blurred text in a clipping scroll box.
- **Crease hairline** (from the old unfold). The backdrop showed through a 1 px seam; overlap
  layers by a point.
- **A caught gesture.** `gestureRecognizerShouldBegin` must allow the pinch while the card can be
  caught, not only when no Summarise is running.
- **Stale `summary` task on catch.** The close cancels the request; the catch must clear the task
  so a new one (or the reuse path) can start.
- **A Core Animation flight's model is already at the end.** Read `layer.presentation()` for where
  it shows, or the flight's own function of time. Finishing must check the flight is still the
  current one, as removed animations call their completion too.

---

## 7. Tools for checking motion

- **The playground:** `Playgrounds/summarise.html`.
  - **Serving:** with a server that supports Range requests, so the video can seek (Python's
    `http.server` doesn't).
  - **Controls:** dials grouped by phase; a scrubber that moves the simulation and the Arc video
    together; replays "as in video" for the pinch and menu runs; Copy values.
  - **Out of date:** its pinch dials describe the old fold and unfold, which the app no longer
    has. It keeps Arc's original backdrop palette for reference; the app uses Rise's softer
    icon palette. Its backdrop's purple/pink names correspond to the app's cool/warm glow names,
    with the same paths and timings. Its other card, swing, reveal, bar and close dials still match
    `SummariseMotion` by name.
  - **Headless check:** `--headless=new --virtual-time-budget`, with a unique `--user-data-dir`
    per run.
- **In-app replays (DEBUG):**
  `xcrun simctl launch … dev.bartosz.Rise.iOS -RiseSummariseReplay <folder> [kind]`. On a device,
  `xcrun devicectl device process launch --console … -- -RiseSummariseReplay <folder> [kind]`.
  - Default (a hard pinch from the right edge), `gentle`, `menu`, `live` (real model): run on
    Summarise's manual clock, saving frames at set moments and `result.txt`.
  - `regrab`: closes the card, catches it with a pinch 0.12 s in, and checks the summary comes
    back and the page is restored after being nudged 40 pt.
  - `timing`: on a real page in real time, pinches, closes once revealed, catches and closes again,
    printing the frame gaps by phase.
  - `close`: on Apple's homepage, opens and closes a settled 1026 pt fixture summary three
    times in real time, using only the scene's own frame log. Nothing holds the old scene alive
    after the handoff. Check both the close and the following half-second in the on-device log.
  - `tabs`: swipes up the bar in real time (a hard flick, the card tapped back, a short swipe that
    springs back) and writes the moving page's frame and its title's opacity and place each frame
    to `tabs.csv`, as shown (the presentation layers), since the flight's model values jump to the
    end.
  - `tabsDrag`: adds a 1.2 s slow drag, a reversal and cancellation, then catches a page growing
    back and drags it into its card again. It records presentation layers by polling, with no
    recording display link to mask the real refresh rate. For a device, a destination such as
    `caches:tabs-drag` saves under the app's `Library/Caches`, which `devicectl device copy from`
    can fetch; absolute paths still work for Simulator replays.
  - `tabsFlick`: adds three short, strong flicks, each with a final touch update immediately
    followed by release, before its new pose can display. This checks the drag-to-flight
    handoff rather than only a long drag whose last pose has already reached the screen.
  - `more`: opens More over Hacker News and leaves it open, to look at the receded page's corners
    (concentric with the screen's: its corner radius, read from UIKit, less the page's inset).
  - `recall`: summarises the stand-in page, closes it, and pinches the unchanged page again,
    saving `r-<t>.png` frames of the recalled card and text coming forward; `finished` reports
    that no summary was asked for.
  - `diskRecall`: keeps a summary of the stand-in page on disk by its fingerprint, reloads the
    page (forgetting the one in memory) and summarises it from More; `finished` reports it came
    back from disk without asking for one. `diskRecallPinch` does it with a pinch and a stale
    load fingerprint, so only the one taken as the pinch starts can find it.
  - `cacheProbe`: on the real Mercury 3 post, writes its text's fingerprint over five seconds and
    after Back and Forward, and the tab's, to `cache.txt`.
  - `keyboardTiming [prewarm] [noAccessories]`: forces the software keyboard and focuses the
    follow-up field four times, writing to `keyboard.txt` how long focusing held the main thread,
    when will-show came, when the field moved and the long frames, each from the press.
  - `followUpKeyboard`: in real time, recalls a summary from More, focuses the follow-up field,
    and lets the keyboard go 1.5 s later, for a screen recording. It needs a software keyboard:
    a headless Simulator with a hardware keyboard shows none.
  - `fades`: recalls a long first summary from More and saves it under each of `fadeTrials`
    (`fade-<n>.png`), its first paragraph running on behind the follow-up field, then closes it,
    for a screen recording of the fade sinking back with it.
  - `send`: in real time, recalls a summary from More and sends two questions from the field with
    a stand-in answer, saving `s<round>-<t>.png` frames through each flight, then the summary
    scrolled as far as it goes (`end.png`) and 520 pt back from there (`under-field.png`, the
    fade over the field).
  - `tabsPress`: presses Tabs and taps the card back three times on Hacker News with nothing else
    asking for frames, for an Animation Hitches trace of the rate the flights really run at.
  - `tabsSwipe [fresh]`: opens twelve real sites in tabs, opens the switcher and sweeps the deck
    sideways in real time (a steady drag across eight cards and back, then four card-by-card
    flicks, three rounds), printing each drag's update cost, every update over 6 ms split into
    the deck's layout and Core Animation's commit, and dropped frames. Pictures go through the
    cache's JPEG, as after a relaunch; `fresh` keeps this launch's bitmaps. A replay starts with
    no session, hence opening its own tabs. It sets the scroll offset on its own display link, so
    it shows the deck's own costs, not a real finger's (the pan, or the refresh rate it gets).
  - `tabsNew`: on a real page, six rounds of Tabs and then New Page 100 ms later, New Page alone
    and Tabs alone, printing each press's main-thread cost and every frame the main thread
    dropped. Its drops show the main thread, not the screen: check what showed with an Animation
    Hitches trace of the same replay.
- **The on-device log:** every Summarise is recorded (the last 40, in the app's caches).
  - **Contents:** its events with times, every frame during the pinch, flight, reveal and close
    (otherwise only dropped ones), and half a second of the page's frames after it ends.
  - **Reading it:** `python3 scripts/summarise-log.py --device A0008B8F-939F-5363-85C4-9027E8AA261D
    --last 1` reports the phases' frame rates and each dropped frame with what happened near it.
  - **When to use it:** when he says "the last one was choppy", read that record.
- **Animation Hitches traces:** `xcrun xctrace record --template 'Animation Hitches' --device
  <UDID> --time-limit 30s --launch -- dev.bartosz.Rise.iOS …`. xctrace knows the
  iPhone by that UDID, not devicectl's.
- **Frame strips from recordings:** `ffmpeg` at 60–120 fps, tiled with Python (zsh trips over
  filter strings). Write each strip to a new filename; image viewers cache by path.
- **XCTest can't reach the Simulator here** ("failed to bless service hub"). Tests compile with
  `xcodebuild build-for-testing`; behaviour is verified with the replays instead.

---

## 8. Arc Search, as measured from the recording

These came from `Playgrounds/summarise-reference.mp4`, frame by frame. The values still in use
are in sections 2–3; the rest is kept for reference.

- **Pinch:** the page snapped to 97.6% when the pinch was recognised and followed the fingers to
  about 89%. The fold began around 92.7%.
- **Fold (dropped):** the page creased in the middle as a mountain fold, about 204°/s, easing in,
  flattening at about 87.5%. It held edge-on for 0.09 s, while Arc's bar slid away in 0.07 s.
- **Flip up (dropped):** turned upright in 0.2 s. Scale on (10.5, 0.95, 6), rise on
  (20.5, 0.75, 16), perspective 2000.
- **Card, swing, reveal, glows and close:** as in section 3; those are Arc's numbers apart from
  `textGap` and `barExit`.
- **Close:** about 0.3 s to fill the screen, with the page below the card unfolding (dropped in
  Rise).
- **Safari's pinch into its tabs** (from his recordings): it follows the fingers at their scale,
  settles in about 0.3 s, overshoots smaller on a hard pinch, and always flies from wherever the
  pinch left it to the one right place. Rise's settle is a little slower, by his choice.
