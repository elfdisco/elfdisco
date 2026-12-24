# IconAuto — design notes & recipe spec

Not deployed (`icon-auto/design/` is in the root `.vercelignore`). The chat history, design
references and scratch renders are private and live in `~/Projects/elfdisco/assets/icon-auto/`
(linked here as `CHAT-LOG.md`, `HANDOVER.md`, `references/`, `scratch/`, not in git).

IconAuto fits an app icon onto its own canvas, adds a soft inner **edge light** and a
grounding **drop shadow**, and (in macOS mode) sizes it to the dock grid. The web tool
(`../index.html`) is the reference implementation. The Mac (Swift) and Android (Kotlin)
apps must reproduce the same pipeline so output matches across all three.

## Pipeline (per output canvas of side S)
1. **Fit**: find the artwork's **box** in the source: the bounding box of pixels with alpha ≥ 128
   (so transparent margins, and faint shadows from an icon already through IconAuto, don't count).
   Scale the whole source by `s = min(cw/box.w, cw/box.h)` with `cw = round(size × S)`, placed at
   `x = round(S/2 − (box.x + box.w/2)·s)`, `y` likewise, `w = round(srcW·s)`, `h = round(srcH·s)`
   (halves round up, as JavaScript's `Math.round`).
   **Zoom** (> 1): draw the source again with `s × zoom` about the same centre and keep it only
   inside the unzoomed outline: alpha = outline α × zoomed α (premultiplied: every channel × outline α).
   The outline, edge light and shadow stay where they were; only the picture grows.
   **Apple shape** (`apple`, on by default): multiply alpha by Apple's icon outline,
   `shape/apple-shape.png` (1024 grey, taken from Apple's own icons; iOS and macOS share it),
   stretched over the square `cw × cw` at `round((S − cw)/2)`, read with bilinear sampling:
   `u = (x + 0.5 − o)/cw · 1024 − 0.5`, `v` likewise, 0 outside. A square or Android-shaped source
   comes out as an Apple icon; off keeps the picture's own outline.
2. **Shape**: alpha channel A of the fitted art.
3. **Erode**: A eroded by `round(thick × S)` px (separable min filter, square element).
4. **Band**: `max(0, A − eroded)` — a ring hugging the inside edge. (Earlier bug: this
   must be `A − eroded`, not the reverse, or the ring is empty.)
5. **Soften**: box-blur the band by `round(soft × S)` px, twice (≈ gaussian).
6. **Light** per edge pixel. The outward direction `n` is the slope of the shape blurred with
   `gaussBlur(A, σ = max(1.5, thick × S))`: `gx = G[x−1] − G[x+1]`, `gy = G[y−1] − G[y+1]` (edge pixels
   repeat), normalised; if its length is under 0.001, use the direction from the canvas centre.
   The light comes from `angle` degrees (0 top, −45 top-left, +90 right): `L = (sin a, −cos a)`.
   With `d = n·L` (clamped to −1…1; rounding can push it past, and a negative to a fractional power is NaN): `f = max(((1+d)/2)^focus, far · ((1−d)/2)^(3·focus))` (the opposite highlight is a
   tighter glint, as on Apple's icons) and
   `inten = floor + (bright − floor) · f`, `floor = bright × even`.
   A flat side is lit evenly and the corners pick up the angle, as on Apple's icons. `focus` gathers
   the light toward where it lands; `far` adds the second highlight on the opposite edge.
   At the defaults (0°, focus 1, far 0) this matches the earlier top-to-bottom gradient within
   0.08%. (Replaced a top/diagonal switch on 24 Dec 2026.)
7. **Rim**: paint white over the art with opacity `(band/255) · inten` using normal
   source-over (NOT screen — screen ignores the opacity and the floor control stops working).
8. **Shadow**: take the fitted alpha A (step 2), gaussian-blur it with
   `sigma = shbl × S / 2` (the canvas `shadowBlur` definition) done as **three box blurs** with the
   standard box sizes for that sigma (`gaussBoxes` in `index.html`), shift it down by
   `round(shoff × S)` px, scale by `shop`, and composite it as black **under** the lit icon
   (`out_a = a + s(1 − a)`, colour = icon colour × a / out_a). Every app uses this exact
   calculation, rather than its platform's own shadow, so outputs match.

All sizes are fractions of S so preview (low-res) and export (hi-res) match.

**Colour:** work in the source's colour space. A PNG tagged Display P3 (Icon Composer, Figma, Mac
screenshots) is processed and saved as Display P3; anything else as sRGB.

## Presets
| param | meaning | web | macOS |
|---|---|---|---|
| size  | art's box as fraction of canvas | 0.95 | 824/1024 (Apple grid) |
| zoom  | picture inside the outline | 1 | 1 |
| apple | cut to Apple's icon outline | on | on |
| angle | light direction, degrees | 0 | 0 |
| focus | how tightly the light gathers | 1 | 1 |
| far   | opposite-edge highlight | 0 | 0 |
| bright| peak rim opacity | 0.30 | 0.26 |
| even  | floor = even × bright (lit corners) | 0.70 | 0.75 |
| thick | rim thickness (×S) | 0.006 | 0.006 |
| soft  | rim blur (×S) | 0.004 | 0.004 |
| shop  | shadow opacity | 0.30 | 0.30 |
| shbl  | shadow blur (×S, = 2σ) | 0.016 | 20/1024 (σ 10 px) |
| shoff | shadow drop (×S) | 0.005 | 10/1024 |

**Android size:** launchers draw other apps' icons edge to edge, so the Android preset is as big as
the shadow allows: about 25 px of margin at 1024, which holds the shadow's drop plus 2.5σ, so it
fades out before the canvas edge instead of ending in a straight line. (Until 24 Dec 2026 it was
0.92 with a larger shadow.)

**Previews** default to a half-dark, half-light background: the edge light only shows on dark, a
black shadow only on light.

## macOS sizing
Apple's macOS icon grid: on a 1024 canvas the icon body is 824 × 824 with a 100 px transparent
margin, and the template's drop shadow is black 30%, gaussian σ 10 px, 10 px down. Icon Composer
exports that fill the frame therefore look oversized in the Dock; macOS mode reproduces the grid
and shadow (confirmed 23 Dec 2026). The Mac app also writes a full `.icns` (iconset 16→512
@1x/@2x via `iconutil`).

## Test images
`test/fixture-dark.png` is a made-up dark icon (no third-party logos in the public repo).
`test/expected-web-1024.png` and `test/expected-mac-1024.png` are the web tool's output for it,
exported from the page; `test/expected-web-light-1024.png` is Android/Web with the light turned
(angle −45, focus 3, far 0.8, evenness 0.15, brightness 0.45). The Mac and Android apps are checked against these, laid on a dark
background: they pass at RMS difference ≤ 0.3% and ≤ 0.5% of pixels more than 2% off. The only
differences are the outline's anti-aliasing, where each platform scales the artwork its own way.

## Files
- `rim_prototype.sh` — the original ImageMagick proof of the recipe (args: src out floor peak rim blur dir).
- `test/` — the fixture and expected outputs above.
- `scratch/` (link, private) — throwaway comparison renders. `scratch/mz_subtle_cmp.png` is the approved look.
- Native ports of this recipe: `apps/iconauto/mac/IconAuto/Core/Renderer.swift` (checked by `apps/iconauto/mac/test.sh`) and `apps/iconauto/android/app/src/main/java/com/elfdisco/iconauto/core/Renderer.kt` (checked by `./gradlew :app:testDebugUnitTest`). Change all three together and re-run both checks.
