# IzzyMap native — design brief and design language (2026-11-03)

Companion to `NATIVE_PLAN.md` (§4 interface, milestone 7). Drafted at the end
of milestone 1 so every later milestone builds to it; the M1 screenshots it
critiques are functional placeholders, not designs.

## 1. Brief

**Subject.** Tasmania's mapped vegetation: 156 TASVEG communities over LIST
topo, aerial and paper maps, with the plants that make each community up.

**Audience.** Above all, a landscape architect. She reads cartography,
planting plans and printed keys professionally, writes botanical names
correctly, and sees a muddy tint or lazy line weight before the feature.
Secondary: Leo, the household iPad.

**Primary job.** *"Which plant community am I standing in — and what grows
in it?"* Everything else (search, trees, plant ID, downloads) serves that
question or the walk to it.

**Contexts.**

- iPhone 16e outdoors: sun glare, one hand, sometimes gloves, often offline,
  battery matters. Glances, not sessions.
- iPad Pro 12.9" at home, landscape, keyboard and trackpad: planning a walk,
  comparing communities side by side, reading F2F descriptions.

**Design principles.**

1. **Colour is data; chrome is ink.** The TASVEG palette is fixed and loud
   (29 saturated fills, 1990s-GIS acid greens). It looks considered only if
   nothing competes with it: no brand hue in the chrome. Every colour on
   screen means something — a community, a photo, the GPS dot, a delete.
2. **The map is a printed sheet.** It never goes dark, never animates its
   fills, and is annotated as a cartographer would: cased ink lines,
   keylined key boxes, codes on polygons, a checkered scale bar.
3. **Names are typeset.** Living things (communities, plants, trees) are
   set in New York with botanical italics; everything else is SF — a rule
   mechanical enough to implement, visible enough that she'll notice.
4. **The answer fits in a glance.** The smallest tapped-feature detent
   (key box, code, name) answers the primary job, and the map stays
   tappable for the next comparison.
5. **Honest states.** Uncertainty, offline and "still downloading" are said
   plainly with the next step; no shimmer, no reward for an unsure answer.

## 2. Tokens

### Colour roles

Chrome uses system materials and system label colours throughout; Liquid
Glass, Increase Contrast and Reduce Transparency are the system's.

**System glass everywhere** (Leo, 2026-11-03). The bottom sheet is the
system's default Liquid Glass sheet — no `presentationBackground`
override — and the iPad floating card is one `.glassEffect(.regular)` slab,
its equivalent. The modal sheets over the panel (Layers, attribution,
plant ID) and the iPad Layers popover are the system's own sheet and
popover glass too. Content sits directly on the glass in explicit,
non-vibrant label colours (`label`, `secondaryInk`; the hierarchical
`.primary`/`.secondary` styles turn vibrant on glass and pick up the map's
hue); no inner glass or material groups — never glass on glass.

**Storage is the one dense list of figures**, and no label colour holds
4.5:1 on glass over every map (white on dark glass over aerial measured
~3.6:1, 2026-11-03). So it opens where the system's sheet is opaque: on
iPhone it is pushed in the Layers sheet and raises it to the **large
detent**; on iPad it opens from the popover as its own **system form
sheet** (`presentationSizing(.form)`), never pushed onto the popover's
glass.

**No solid plate** anywhere in the shipping app. The near-opaque plate
(`systemBackground` @ 94 % over thick material) survives only as a DEBUG
fallback for comparison (`-sheetStyle plate`).

The custom roles are few:

| Role | Light | Dark | Use |
|---|---|---|---|
| `ink` | `label` (#000000) | `label` (#FFFFFF) | app tint: glyphs, links, prominent buttons (ink fill, inverse text), progress |
| `secondaryInk` | `label` @ 70 % (#4D4D4D on white, 8.4:1; 7.4–7.6:1 on glass over the map) | `label` @ 80 % (≈ 10:1 on #1C1C1E; 3.1:1 on dark glass over the light map — see below) | ALL secondary text: common names, row labels (Group, Structure), captions, distances, storage sizes, list headers/footers, placeholders — never `secondaryLabel` (decided 2026-11-04, see below) |
| `codeInk` | `label` @ 75 % | `label` @ 75 % | community/unit codes in small caps |
| `mapInk` | #000000 | #000000 (map is always light) | map code labels, same-community dashes |
| `selection` | #FF3B30 | same (the map is always light) | the tapped feature: polygon line, tap ring, tree ring, pin ring (3 pt) — decided 2026-11-03 |
| `mapHalo` | #FFFFFF @ 85 % | same | halo under every map ink line/label |
| `keyline` | #000000 @ 50 % (= #808080 on white, 3.98:1) | #FFFFFF @ 45 % (≥ 4.2:1 on #1C1C1E/#2C2C2E) | 0.5 pt border on key boxes, flowering cells, scale bar |
| `keyPlate` | #FFFFFF | #FFFFFF | opaque ground under every key box on glass |
| `treeGreen` | #1F5130 (9.2:1 on white) | same | Hobart significant trees on the map only |
| `location` | system blue | system blue | the user dot — a platform convention, not ours |
| `destructive` | system red | system red | Remove, Delete |

- **`secondaryInk`, not `secondaryLabel` (outdoor legibility, 2026-11-04).**
  `secondaryLabel` measured 3.2–3.4:1 on white and on the light glass over
  the brightest TASVEG fills — too faint in sunlight for 13–15 pt text.
  `label` @ 70 % is 8.4:1 on white and measured **7.4–7.6:1** on the sheet's
  glass over the map (iPhone 16e simulator, the plant list over DCO at
  default strength: summary line, common names, counts); hierarchy stays in
  size, weight and the 30 % step. **Dark mode is limited by the glass, not
  the ink:** the always-light map makes the dark glass mid-grey (sampled
  ground ≈ #79866E), where pure white measures only **3.85:1** and
  `label` @ 80 % **3.1:1** (`secondaryLabel` ≈ 2.1:1 there); on the opaque
  dark surfaces (large detent, Storage, form sheets) @ 80 % is ≈ 10:1.
  Reaching 4.5:1 for secondary text in dark mode over the map would need a
  darker ground (a tinted card glass / sheet background), which the
  "system glass, no plate" decision rules out — open question for Leo.
  UIKit text uses `DesignColor.secondaryInkUI`.
- **No accent hue.** App tint = `ink`; prominent buttons are ink capsules
  (21:1). **No `Toggle`s** — an ink toggle in dark mode is a white knob on a
  white track; binary choices are checkmark rows, like a key's tick-boxes.
- **Key boxes are opaque.** Glass tints whatever sits on it (the M1 card's
  RPW swatch floats on a rainbow of refracted map), so every key box sits on
  `keyPlate` and is judged against white, as on paper.
- **Key box colour — two rules (open question 4, resolved 2026-11):**
  - *The Layers key (and the strength picker) blends:* the official fill
    composited at the current strength over white (RPW #3232FE at 0.55 →
    #8E8EFE), because the key's job is matching what she sees. In Outlines
    it shows an edge band in the map's band colour (`StyleBuilder.bandColor`
    — dark fills lightened to luminance ≥ 0.4, so no band reads as ink — at
    the band's 70 % opacity).
  - *The feature card's swatch is the official fill*, full strength, at
    every strength and in Outlines: it names the unit. Blended, dark fills
    washed out to near-white (WDR #326565 at aerial-light 0.20 is #D6E0E0)
    and Outlines left a white box with a thin band. (No "Map colour #hex"
    row: the box is the colour.)
- **Habitat key boxes — decided by the user (2026-11-04).** On the plant
  sheet each Understorey Network habitat class gets a key box (3:2 at text
  size, keyline, white plate) in the colour the map gives the matching
  TASVEG group, with the class name beside it — the legend's language, so
  "Wet Eucalypt Forest" reads as the teal on the map. Full-strength
  official fill, like the card's swatch (it names a unit). The mapping is
  derived from the bundled data (`IzzyKit/HabitatKey.swift`, re-derived by
  `HabitatKeyTests`): ALA site records of the plants carrying each class,
  summed per VEG_GROUP against all plants (lift); a class maps to the group
  its name and ecology point to when the records put that group in its top
  two at lift ≥ 1.4. Colour = the fill of the namesake community with the
  highest lift (DAM, GTL, RMT, WRE, SSC, ASS, ASF, AHF), else the group's
  largest fill by area (SHW for Heath; Highland treeless has one fill).
  **Riparian has no group** — none is named for it and none stands out
  (best lift 1.46, Modified land): its box is **hatched ink at 45°**, the
  printed-key sign for "no fill of its own" (also the box for any class UN
  adds later, until the table learns it). Aquatic, Saltmarsh and Sedgeland
  and Wetland share one blue because TASVEG draws them in one.
- **Red selection — decided by the user (2026-11-03).** The proposal was a
  cased ink line (ink on a white halo, ≥ 7.5:1 on every composited fill),
  because #FF3B30 on SMM #CB6565 at 0.5 is 1.9:1, on SHS #FE9898 2.5:1, and
  topo roads are red-brown. Shown both, she chose today's red: the
  selection is #FF3B30, 3 pt, no casing — the one hue that says "this one"
  at a glance. Known weak spots stay the salmon heaths (SMM, SHS) and
  red-brown topo roads. A selected pin (2026-11-24) is redrawn on top as a
  13 pt disc of its colour — larger than the location dot, so a band of
  the colour shows round it where she pinned where she stands — with the
  red ring just outside.

### Typography

SF everywhere in chrome; **New York (`design: .serif`) for names of living
things**; every style is a system text style. Scope: **private app: no VoiceOver/extended accessibility work; legibility at default sizes + iPad keyboard usability matter (Leo, 2026-11-04)** —
type is judged at the default size, outdoors.

| Element | Style |
|---|---|
| Community name (card title) | `.title3` NY semibold; taxa italic |
| Community code ("DOB") | `.footnote` SF semibold `.uppercaseSmallCaps()`, tracking +0.5 |
| Card facts (group, structure, weeds) | `LabeledContent`: label `.subheadline` secondary, value `.body` |
| Section headers ("Plants", "Base map") | `.headline`, sentence case |
| Plant row | botanical `.body` NY italic; common name `.subheadline` SF secondary |
| Plant sheet title | botanical `.title2` NY italic; common `.title3` SF regular below; family `.subheadline` SF upright |
| Field-guide prose (habitat, notes) | `.body` SF, line spacing +3, measure ≤ 70 ch |
| Photo credit | `.caption2` SF secondary, under the photo |
| Search result | name `.body`; locality `.subheadline` secondary; distance trailing `.subheadline` monospaced digits |
| Grid readout | `.footnote` SF medium, `.monospacedDigit()` |
| Scale bar labels | `.caption2` monospaced digits |
| Sizes, percentages, counts | `.monospacedDigit()` wherever they update or align |

- **Botanical convention.** Genus and epithets italic; rank words
  (`subsp.`, `var.`, `f.`, `sp.`, `aff.`) and hybrid `×` upright. Community
  names contain taxa and get the same treatment: "*Eucalyptus obliqua* dry
  forest", "*Nothofagus*–*Atherosperma* rainforest" (the table's " - "
  becomes a closed-up en dash in the UI, never on the map — Latin-1). An
  IzzyKit formatter returns an `AttributedString` from the genus set in
  `plants.json` plus TASVEG names; unit-tested.
- **Codes: SF small caps, not SF Mono.** "DOB" is a reference mark, like the
  code beside a box on a printed TASVEG sheet. Small caps sit at x-height,
  so it doesn't shout over the name; monospace reads as computer output.
  In the key the code column gets a fixed width measured from "WWW".
- **Numerals.** Proportional in prose; monospaced digits wherever figures
  tick or stack. MGA grouped by thin spaces, as surveyors write it. Units
  after a no-break space ("3.2 GB").
- **Map labels** (Latin-1 glyph PBFs): Noto Sans Bold for codes and
  clusters, Regular for tree names and pin titles (pins without a real
  title get no label). SF's licence doesn't cover re-encoding
  it as glyph PBFs.

### Space, corners, elevation

- Spacing scale 4 / 8 / 12 / 16 / 24 / 32. Card and sheet content inset 16
  (20 on iPad); rows 12 vertical; between sections 24.
- **Two shape families.** *Chrome* is concentric: radii come from the
  sheet/card via `ConcentricRectangle` / `.containerShape` (inner = outer −
  inset); buttons are capsules. *Data* is square: key boxes, flowering
  cells, scale bar, photos and thumbnails have 0 radius — printed matter.
  No 8 pt "friendly" radius anywhere in between.
- **Elevation is the system's.** Glass only on the navigation layer
  (controls, sheet/card, grid cluster, framing bar); never on content, never
  glass on glass, no custom shadows.
- **Touch.** Map controls 48 pt (gloves); everything else ≥ 44 pt. No
  swipe-only actions.

### Iconography (SF Symbols, monochrome ink, regular weight)

- Map: Layers `square.2.layers.3d`; Location `location` → `location.fill`
  → `location.north.line.fill`; Attribution `info.circle` in an ink glass
  button (replaces MapLibre's blue (i)).
- Sheet: `magnifyingglass`; Identify a plant = custom `leaf.viewfinder`
  (`viewfinder` corners round `leaf`; fallback `camera.macro`).
- Content: Key `list.bullet.rectangle`, Read the description `book.pages`,
  data sheet `doc.text`, Relief `mountain.2`, trees `tree`, seasons
  `photo.stack`, Storage `internaldrive`, area `square.dashed`; download /
  on device / remove `arrow.down.circle` / `checkmark.circle` / `trash`.
- Result types: `mappin`, `road.lanes`, `house`, `mountain.2`, `drop`,
  `building.2`, `tree`.

### Haptics (`.sensoryFeedback`)

- `.selection`: a feature is selected; a season slider detent; key-row tap;
  a step through "Show on map"'s patches (‹ ›).
- `.success`: plant ID names a **species**; an area download finishes in
  the foreground; a pack finishes installing (core or one-tap; never the
  launch lookup finding what is already there). Both "finished" taps live
  in the always-present `MapStatusStack`, so they play once whatever is
  on screen. A genus answer gets `.selection`; "Not sure" gets nothing
  — a success buzz for an unsure answer would be a lie.
- `.impact(weight: .light)`: location mode changes.
- `.error`: only when a user-started action fails (download, PDF fetch).
- Never on pan/zoom, async data arriving, or detent snaps (system). All
  through SwiftUI `.sensoryFeedback`, so the system's haptics setting rules.

### Motion

- **Moves:** camera flights after a search (duration ∝ log distance, capped
  1.2 s); sheet detents (system springs); list → plant sheet as a zoom
  transition from the thumbnail (`navigationTransition(.zoom)`); framing
  frame follows the finger 1:1.
- **Never moves:** the selection line (appears instantly — no pulse, no
  draw-on), fills on strength change, season swaps (fades already off),
  progress numbers, the key.
- **Reduce Motion:** flights become a cut (every programmatic camera move
  goes through `MapCamera.move`; tracking start, the launch fix, cluster
  zooms, framing's turn to north and the content-inset shift with the sheet
  also cut); the zoom transition becomes the system cross-fade; banners and
  the setup card fade instead of sliding; panel and Storage scrolls jump;
  following keeps north-up.

## 3. Layout

Size class decides, never device: **compact width with regular height** →
bottom sheet; **regular width or compact height** → floating leading card
(so iPhone landscape behaves like the iPad, as Apple Maps does).

Sheet detents (iPhone portrait): **bar** (search field only, ~76 pt) ·
**peek** (bar + card header, ~176 pt — the glance) · **medium** (~45 %) ·
**large**. Tapping a feature raises the sheet to *peek*, never higher.

```
iPhone portrait — map idle          iPhone — tapped, peek detent
┌──────────────────────────┐        ┌──────────────────────────┐
│                     ┌──┐ │        │                     ┌──┐ │
│                     │▤ │ │ Layers │      ╭──────╮       │▤ │ │
│      map (paper)    │➤ │ │ Locate │     ╱ ▓▓▓▓▓▓ ╲ 3 pt │➤ │ │
│                     └──┘ │        │     ╲▓▓RPW▓▓╱ red   └──┘ │
│                          │        │      ╰──────╯            │
│ ▮▯▮▯ 10 km               │        │ ▮▯▮▯ 10 km               │
│ ┌E 526 340  N 5 252 210┐ │        │ ┌E 526 340  N 5 252 210┐ │
│╭────────────────────────╮│        │╭────────────────────────╮│
││ 🔍 Search places    ⌖🍃││        ││ 🔍 Search places    ⌖🍃││
│╰────────────────────────╯│        ││┌──┐ rpw              ✕ ││
└──────────────────────────┘        │││▓▓│ Athrotaxis       ││
                                    ││└──┘ cupressoides open  ││
 ⌖🍃 = leaf.viewfinder              ││     woodland           ││
                                    ││ Plants  22 named  ⌄    ││
                                    │╰────────────────────────╯│
                                    └──────────────────────────┘
TASVEG card, medium → large         Tree card (medium)
╭────────────────────────╮          ╭────────────────────────╮
│ 🔍 Search places    ⌖🍃│          │ 🔍 Search places    ⌖🍃│
│┌──┐ rpw               ✕│          │ ● Hobart significant ✕ │
││▓▓│ Athrotaxis cupres- │          │ English oak            │  NY roman
│└──┘ soides open woodland│          │ Quercus robur          │  NY italic
│ Group      Rainforest… │          │ 18 Davey St, Hobart    │
│ Structure  Open wood…  │          │ Trees      3           │
│ Weeds      —           │          │ Accuracy   ±5 m        │
│ Map colour #3232FE     │          │ Register note …        │
│ [📖 Read the description]          │ [📄 Open the data sheet]│
│ Plants                 │          ╰────────────────────────╯
│  Named in the description (14)
│  ┌──┐ Athrotaxis cupressoides     ┌──┐ = square UN thumb
│  └──┘ pencil pine                  │
│  ┌──┐ Richea scoparia             │
│  └──┘ scoparia                     │
│  Often recorded here (40) ›        │
│  Recorded near here (31) ›         │
╰────────────────────────╯
```

Plant sheet (pushed; large detent on iPhone, card on iPad):

```
╭──────────────────────────╮
│ ‹ Plants             ✕   │
│██████████████████████████│  photo plate, full width, 4:3,
│██████████████████████████│  contain on paper, square corners,
│█████████ 1 / 3 ██████████│  paged; no text on the photo
│ Photo: J. Smith, with permission    caption2, under the plate
│                          │
│ Richea scoparia          │  title2 NY italic
│ scoparia                 │  title3 SF
│ Ericaceae                │  subheadline, upright
│                          │
│ Flowering                │
│ J F M │A M J│J A S│O N D │  January-first bloom chart:
│ ■ ■ □ │□ □ □│□ □ □│□ ■ ■ │  ■ ink, □ keyline; this
│ Flowers November to March│  month framed in ink
│ Height (elevation 1:50)  │  see "Plant sheet graphics"
│ Form     Shrub to 2 m    │
│ Flowers  Pink, white…    │
│ Habitat  Subalpine…      │
│ Notes    …               │
│ [View on Understorey Network]
╰──────────────────────────╯
```

The bloom chart starts in **January** — decided by the user (2026-11-03),
over the proposed spring-first September start (which kept Tasmania's
summer flowering in one run). Months sit in contiguous threes with a gap
between them, like a planting-plan bloom chart; the runs are also said in
words under it ("Flowers November to March"), so a run split across the
ends of the strip still reads as one. (`Flowering.startMonth` is the one
switch; a season-aligned start brings back season names under the threes.)

**Plant sheet graphics (milestone 3).** One family of plant silhouettes
(front elevations: eucalypt with a clear bole and open lumpy crown, dense
broadleaf crown, tiered conifer, tree fern/pandani rosette, multi-stemmed
shrub mound, leafy herb, cushion, mat, tussock grass, sedge, rush, pinnate
fern, orchid scape, climber on a support) serves both the list pictograms
and the **height elevation**: linear, at a stated ratio from a ladder of
standard scales (2:1, 1:1, 1:2, 1:5 … 1:500 on a nominal sheet where
1 pt ≙ 2 mm), the largest at which the maximum height fills ≤ 80 % of a
140 pt (phone) / 180 pt (regular width) plot; a hatched ground line; the
1.7 m filled-grey scale figure 1 m (to scale) from the plant, or — at 1:5
and larger, where a person would dwarf the plant — a 30 cm boot cut by a
break line; maximum silhouette in 0.75 pt ink over a 12 % fill, minimum as
a dashed copy; a dimension string with 45° ticks and a hatched band between
the two levels; faint level lines at 1:200 (5 m) and 1:500 (10 m); the
ratio and a checkered scale bar under it. No height recorded → no drawing.
Mini-maps (a plant's records, a community's "where else") are printed
plates in both appearances: paper land #F6F5F0, a 0.5 pt grey coast, data
in ink — record squares of 5 km in three steps (1, 2–4, 5+ sites), presence
cells in four steps — a 100 km tick, a ringed "you are here", and the
credit line under each. List bars always show the measure the list is
ranked by ("Characteristic" for the indicator ranking, "Sites" with the
count elsewhere), under a column heading. **Show on map** solos the
community (others' fill at 10 %, the soloed one at 85 % from z9) and
steps through its ten largest patches from a glass pill ("DCO everywhere
‹ › ✕"); × or Escape flies back, a map tap ends it in place.
- *Overview = the core distribution:* the smallest box holding 90 % of
  the community's area (outliers framed out — DAM no longer frames nearly
  the whole state), unless showing every cell costs ≤ 0.4 of a zoom level
  (DOB keeps Bruny and the Huon); never closer than z12; framed whole
  inside the map area no chrome covers (measured card, sheet, pills,
  controls, ornaments), per the view's aspect.
- *Below z9* the community is drawn from `where.bin`, not the
  dominant-class tiles (which drop small stands): presence cells with
  ≥ 5 % of their area dissolved into regions — one white-haloed graphite
  casing per region, never a keyline per cell — and traces as a pale tint
  without a line. From z9 its own TASVEG polygons take over.
- *Rare communities* (≤ 40 cells): their patches are ringed dots (a 3.5 ha
  patch drawn as a 1.7 km square would be a 30× exaggeration), on each
  patch's label point when all patches are known, at every zoom up to z14.
- *Patch steps* frame the patch whole (no closer than z15, no lower bound:
  a huge patch is framed whole even below z11); below z11 a red ring marks
  it, from z11 the selection's red line by polygon id.

```
iPhone landscape (compact height)       iPad landscape (regular width)
┌───────────────────────────────────┐   ┌──────────────────────────────────────────┐
│╭──────────╮                 ┌──┐  │   │╭────────────╮                       ┌──┐ │
││🔍 Search ⌖│                │▤ │  │   ││🔍 Search  ⌖🍃│                     │▤ │ │
││┌─┐ dob   ✕│      map       │➤ │  │   ││┌──┐ dob    ✕│        map          │➤ │ │
│││▓│ E. obl- │                └──┘  │   │││▓▓│ Euca-   │   (live beside the   └──┘ │
││└─┘ iqua…  │                      │   ││└──┘ lyptus… │    card: tap another      │
││ Plants ⌄  │▮▯▮▯ 1 km  E…  N…     │   ││ facts…      │    polygon to compare)    │
│╰──────────╯                       │   ││ Plants …    │                           │
└───────────────────────────────────┘   │╰────────────╯ ▮▯▮▯ 1 km  E 526… N 5 252… │
 card 320 pt, full height − margins     └──────────────────────────────────────────┘
                                         card 380 pt; content-sized, max full height
iPad portrait: same card; Layers is a popover from the button.
```

Card widths (RootView): a community card 300–380 pt (42 % of the
window); a pushed plant sheet or group list on a regular-size iPad
window 380–500 pt (40 %). The Layers popover follows the roomy rule,
400–500 pt (40 % of the window: 410 on a 12.9" in portrait, 500 in
landscape), so its thumbnails and key rows aren't a phone column.

Search results (sheet at medium/large, card on iPad):

```
╭──────────────────────────╮
│ 🔍 mount wel│          ✕ │
│ ▲ Mount Wellington       │  .body
│   Wellington Park   18 km│  locality secondary, distance trailing
│ ▲ Wellington Range       │
│   Wellington Park   21 km│
│ ⌂ 12 Wellington St       │
│   Launceston       190 km│
╰──────────────────────────╯
selected → sheet header: "Mount Wellington  ✕" and an ink pin on the map
```

Layers and the key:

```
Layers (sheet / iPad popover)           Key (pushed)
╭──────────────────────────╮            ╭──────────────────────────╮
│ Layers               ✓   │            │ ‹ Layers    Vegetation   │
│ Base map                 │            │ Dry eucalypt forest     A│
│ ✓ Topographic  on iPhone │            │ ┌──┐ dac  E. amygdalina  D│
│   Aerial    Download 1.9 GB           │ │  │      coastal …      G│
│   Paper map Download 3.2 GB           │ │  │ dad  E. amygdalina  H│
│   Photos by season       │            │ │  │      on dolerite    M│
│   ├──●───────┤ 2023–24   │            │ └──┘ … (9 codes, one box) N│
│   Showing 2023–24 photos here         │ ┌──┐ dde  E. delegatensis R│
│ Overlay                  │            │ └──┘ …                   S│
│ [Veg|Pre-1750|Geology|Off]            ╰──────────────────────────╯
│   TASVEG 5.0 communities │
│ Strength  [Full|Light|Outlines]       one box per colour run, spanning
│ Also show                │            every code that shares the fill;
│ ✓ Relief    ✓ Hobart trees            native section index trailing
│ Key ›          Storage › │
╰──────────────────────────╯
```

### Layer thumbnails

Every choice in the Layers sheet is a picture first (a layer picker in the
manner of Google Maps), so base, overlay and "Also show" are recognisable
without reading:

- **Tiles in a grid**, four to a row on a phone: a 4:3 thumbnail with **square corners and a 0.5 pt keyline** (data
  is square), a one-line label (`.footnote`) and the on-device status
  (`.caption2`, secondary). The selected tile gets a **2.5 pt ink frame and a
  small ink checkmark disc** — the selection idiom in chrome, no accent hue.
  The chosen item's
  one-line hint sits in the section footer.
- **One fixed place for every thumbnail**, so the differences read:
  Adventure Bay on Bruny Island at z11.6 (since 2026-12-26: beach, sea,
  village and bush in one frame, and a LIST flying-project edge in the bay
  so "By season" shows its patchwork; before, Mt Arthur — bare topo, a
  nearly black photo). "None" is no tile: a word beside the Overlay heading. Hobart trees use the Queens Domain at
  z15.3 instead (single discs, not a cluster count). Base tiles show the bare
  base; overlay tiles the current base with that overlay at the current
  strength; Relief and trees the bare current base with that layer.
- **Rendered on the device** from the local packs with `MLNMapSnapshotter`,
  exactly as the map draws them — never bundled (the aerial and Tasmap
  rasters are CC BY-NC-ND: drawing them on the device is fine, shipping
  re-encoded copies is not). A tile whose pack is missing renders from live
  LIST tiles only while online (kept in memory, not on disk); offline it
  keeps its placeholder: the tile's SF Symbol on a quiet fill — never a
  broken image.
- Lazy and cached: the sheet opens at once with placeholders; images render
  one at a time and fade in (0.2 s), then live on disk keyed by the tile's
  layer state, every pack's size and date, size and scale (the map is always
  light, so appearance is not in the key). A new strength re-renders the
  overlay tiles while the old image stays up.

Plant ID:

```
1 capture            2 frame                     3 result ladder
system camera  →  ┌────────────────────┐  →  ╭──────────────────────────╮
or PhotosPicker   │ photo, full bleed  │     │┌────┐ Eucalyptus          │
                  │   ┌ ─ ─ ─ ─ ┐      │     ││crop│ amygdalina          │ species: NY italic title
                  │     square        │     │└────┘ black peppermint    │
                  │   └ ─ ─ ─ ─ ┘      │     │ Recorded within 5 km      │
                  │ (drag / pinch;     │     │ ▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬ 71 %    │ ink bar, mono digits
                  │  outside dimmed)   │     │ Other possibilities       │
                  │╭──────────────────╮│     │┌──┐ E. pulchella  12 %    │
                  ││Frame one plant   ││     │└──┘ white peppermint      │
                  ││       [Identify] ││     │┌──┐ E. viminalis   6 %    │
                  │╰──────────────────╯│     │└──┘ …                     │
                  └────────────────────┘     ╰──────────────────────────╯
 Genus verdict: "A Eucalyptus — species unsure". No verdict: "Not sure.
 These are the closest matches." Her crop stays top-left so every row can
 be compared against it. No traffic-light colours.
```

Storage (reordered 2026-11-04 after Leo's first real-device pass):

```
╭──────────────────────────────╮
│ ‹ Storage                  ✓ │
│ IzzyMap uses 4.46 GB         │
│ 378 GB free on this iPhone   │
│ ███▨▨⁙⁙≡≡                    │ ONE bar: 4 fills + empty free space
│ ■ Core maps 3.73 GB  ▨ Extra │ key swatches = the bar's own fills
│ ⁙ Plant identification 727 MB│
│ Detailed areas               │ what she comes back for, first
│ [ ⬚ Download an area… ]      │ ink capsule (same words/glyph as Layers)
│ ▣ Mount Field  ✓ On this     │ locator plate · state · Show on map ›
│   iPhone · 410 MB      🗑    │
│ Core maps & plant ID         │
│ ▣ Vegetation, topographic,   │ all four here: ONE folded row …
│   relief, plant ID           │
│   ✓ On this iPhone · 4.46 GB ⌄│ … tap → the four rows
│ Extra maps                   │
│ ▣ Aerial photos              │
│   Downloading 62 % · 1.20 of │ words + a bar ONLY while it arrives
│   1.93 GB            [Stop]  │
│   ▬▬▬▬▬▬▬▬▬▬▬───────         │
│ ▣ Paper map  3.24 GB  [Get]  │ a size is a figure, never a bar
│ Photos by season …           │
│ Field guide …                │
╰──────────────────────────────╯
```

- **Order = what she comes back for.** Once the core packs are in, the
  reason to open Storage is a *detailed area* (Leo: "probably the one
  feature you'd want to come for on this page"), so they sit right under
  the gauge with a prominent ink "Download an area…" capsule — the same
  words and `square.dashed` glyph as the Layers row, which stays as the
  entry from the map. Then the core packs, extra maps, seasons, field
  guide. The empty areas state stays the drawing of a dashed frame on
  Mount Field.
- **Core packs fold.** Vegetation/geology/pre-1750, topo, relief and plant
  identification arrive with the app (plant ID is a core row like the
  others — it was missing from the screen until 2026-11-04, so the chip
  opened Storage and the model wasn't there). While ALL four are simply on
  the device they fold into one row ("✓ On this iPhone · 4.46 GB", a
  chevron unfolds them); while any is arriving, updating, stuck or not
  published the four rows show by themselves. Footer: "These arrive with
  the app and stay up to date by themselves — plant identification too."
- **Every element means one thing.** (The first version drew each pack's
  size as a bar on one shared scale — the paper map the giant — filled ink
  when on the device. Leo read them as stuck progress bars: "They don't
  move, so are the downloads done or not?" And light grey meant "rest of
  the scale" on the rows but "Field guide" in the gauge key.) Now:
  - a row's **status line** says its state in words, with the state's
    glyph in front where it has one (`StateSymbol`: ✓ on the device,
    didn't finish, needs reception): "On this iPhone · 2.04 GB",
    "1.93 GB" + Get, "Downloading 62 % · 1.20 of 1.93 GB", "On this
    iPhone · updating 40 %", "Waiting for a connection · …", "Paused by
    iOS · …" + Resume, "Didn't finish · …" + Retry, "Not published yet ·
    …" (no button: "It downloads by itself once it's published").
  - a **progress bar** (system linear, ink tint) appears ONLY while bytes
    arrive (download or update, fraction known) and goes when they stop.
    Nothing else on the screen is a bar; sizes are figures.
  - the **right-hand slot holds only real controls** — Get / Retry /
    Stop / Resume capsules, the trash; a core pack downloading has none
    (the system owns it). No disabled rings, no still rings: a ring that
    doesn't move reads as stuck progress. Detailed areas and field-guide
    batches follow the same rules (Stop capsule + bar while running).
  - the **gauge is the one picture of space**: IzzyMap's categories then
    free space as the empty remainder, everything else on the device left
    out (capacity in words). Four fills told apart by FORM as well as tone,
    all in ink so they hold in light and dark: solid = core maps, diagonal
    hatch = extra maps (incl. seasons), dots = plant identification,
    horizontal rules = field guide, detailed areas & pins (one segment,
    named for what's in it: "Field guide & pins"). Each filled block keeps a
    1 pt ink edge; each is at least 16 pt wide so its fill can be read (on a
    512 GB phone IzzyMap is a sliver — the figures carry the exact sizes).
    The key's swatches are the same view as the segments. No grey anywhere
    means a category.
  - coverage thumbnails (seasons) stay printed plates: ink = on the
    device, grey = not yet — a state of the map, never progress.
- **Targets.** `AppModel.openStorage(at:)` takes a section (`core`,
  `areas`) or a pack row (`StorageTarget.row`): the plant-ID chip opens
  Storage on the Plant identification row (unfolding the core section),
  centred and washed in ink @ 10 % for ~1.6 s.
- **Diagnostics (hidden, Release too):** long-press the gauge (or "Model &
  training photos" on Identify): per pack, the system's view
  (`assetPackIsAvailableLocally`, `localStatus`, local version), ours,
  the raw errors (domain, code), catalogue refreshes, whether every
  expected file opens, which way its files were reached (clone, `url(for:)`, copy) and why another failed; Copy Diagnostics.

**Wording (Leo, 2026-12-27).** Write every message as a technical writer
would for someone who has never heard of the app's insides:
- Say what happened, then what to do. If nothing can be done, say what still
  works. No codes, no raw system errors: those go to the log or Diagnostics.
- No internals: model, chip, pack, tile, encoder, published, catalogue. Say
  "plant identification", "the map", "this iPhone". Data sources and map
  scales are fine where she would look for them (map keys, credits).
- Short, whole sentences. No dash joining two of them, no wordplay
  ("arriving", "carries on by itself"), no "not X, but Y".
- One word per thing: download, internet connection / online, open, delete.
- Before telling her to delete the app, say what else that deletes. Those
  steps are written once, in Storage (`StorageModel.unusableNote`).

States (copy is the design; designed end to end in M7, 2026-11-04 —
screenshots of each in `StatesTests.testStateShots`):

- **One icon language** (`StateSymbol`, App/FirstLaunch.swift), the same
  glyph wherever the state appears: *needs reception*
  `antenna.radiowaves.left.and.right.slash`; *not on the device, one tap
  gets it* `arrow.down.circle`; *on the device* `checkmark.circle`; *didn't
  finish — the line says what to do* `exclamationmark.arrow.circlepath`.
  One phrase too: "needs an internet connection". Quiet
  one-liners share one view (`StateLine`: glyph, sentence, optional action).
- **First launch.** The vector pack installs with the app; topo, relief and
  plant ID prefetch after. The map never looks broken: online, topo streams
  live from theLIST at every zoom; offline, the vegetation sits on plain
  paper with **the coast in a 0.5 pt grey hairline** (the mini-map plates'
  convention; statewide zooms only, to z9 — the outline is a union of
  locality areas that run out to mid-river in estuaries, a jagged line
  across the Derwent by z11, where the vegetation's own edges draw the land). One glass chip
  at the top, **"Maps downloading · 62 %"** with an ink ring (bytes-weighted
  over the core packs that are DOWNLOADING and report progress — never
  installed, waiting, failed or unpublished ones: on 2026-11-04 "Plant ID
  arriving · 83 %" was the maps already here over maps + a model that
  wasn't on the server), opens Storage (only the model missing: on its
  row); "Plant ID waiting to download" while asked for and not started (a tap
  asks again); a pack the App Store doesn't offer raises no chip; "Maps will download when online" /
  "Maps download paused" while nothing moves; "Maps didn’t download · Retry"
  retries, then opens Storage. It goes when the last core pack is in (a
  `.success` tap). No banner, no sentence about gigabytes.
- **Welcome** (once, dismissible): one glass card that *shows* the three
  gestures — a scrap of map with a community outlined in the selection red
  and a fingertip ring, the Layers control, the Identify button — each with
  a two-word caption, and the real Layers and Identify buttons ringed in
  ink while it is up. OK, or doing any of the three, puts it away for good
  (`welcomeSeen`). No pages, no carousel, nothing pulses. Location is still
  asked on the first Locate tap.
- **Not known yet is not missing.** Until the launch's pack lookup is done
  nothing calls a pack missing: Storage says "Checking…", Identify's first
  screen says nothing (the photo comes first anyway) and its framing step
  "Getting ready…" beside the dimmed button.
- **Finished is not "100 %".** From 99.5 %, or once iOS says a download has
  finished, until its files open: Storage "Downloaded, getting ready · 2.04
  GB" (no bar), the chip "Maps downloaded, getting ready", a Layers tile
  "Getting ready", Identify "Getting plant identification ready…". The
  one-time preparation of plant ID afterwards: "Plant ID is getting ready" on
  the chip, a line on Identify; photos can be taken meanwhile.
- **Downloaded, but it doesn't open.** Never "didn't download", and never a
  new download as the fix: "Can’t be opened yet · 275 MB" with **Try
  Again** (only looks again). If that lasts: "Can’t be opened" and the steps at
  the top of Storage. Without room to open it: "Needs more free space" and how
  much to free up.
- **Loading.** Plants section: "Loading plants…" with a small spinner in the
  summary row. No skeletons.
- **Offline.** No global banner — offline is normal. Only what needs the
  network says so, in place, with the glyph: a plant photo plate ("You’re offline, and this photo isn’t on your
  iPhone yet.", over the growth-form pictogram, never a broken image); "Read
  the description" / the data sheet ("needs an internet connection"); a base map not downloaded ("Needs internet" on its Layers
  tile instead of "Online only"); plant ID's model (download glyph and
  size, or the reception glyph while paused offline; "isn’t available yet" + Check Again — never a Get — while the App Store
  doesn't offer the pack).
- **Empty.** Search: "No places match "Mt Welington". Try a street, suburb
  or peak name." A community with no plant lists: one line by group ("No
  plant lists for cleared or built land", "… water, sand or bare rock") —
  today every one of the 156 codes has a named or recorded list, so this is
  a guard, not a common sight. Recorded near here, nothing within the 3 × 3
  cells: the heading stays with "No plant records within about 1.5 km of
  this spot — unrecorded, not necessarily bare." No detailed areas yet: the
  state's silhouette with a dashed frame on Mount Field, and "Frame a place
  you know you'll walk, and it stays sharp offline down to 0.4 m."
- **Errors: direction, not apology.** A pack: "Didn't finish · 2.04 GB" and
  Retry on its row (and the chip). An area: "No connection — tap Resume
  when there's reception". A document: offline → "open it once while
  online, or get all … in Storage"; gone → "no longer published"; a login
  page → "a Wi-Fi login page may be in the way". Plant lists unreadable →
  "Reinstalling IzzyMap restores them."
- **No location.** One pill per session (NATIVE_PLAN §3); denied adds
  "Open Settings". The pill shares the top slot with the chip and welcome
  (`MapStatusStack`), below them.
- **Unmapped tap** (sea outside TASVEG): no card; nothing happens.

Accessibility sizes, VoiceOver: out of scope — private app: no VoiceOver/extended accessibility work; legibility at default sizes + iPad keyboard usability matter (Leo, 2026-11-04). What exists
(card headers reflowing, chrome capped at `.accessibility1`, labels) stays
but is not a requirement or a test target.

**iPad keyboard and trackpad** (in scope; `App/MapCommands.swift`, all in
the Map menu and the ⌘-hold overlay): ⌘F search, **⌘L** the Location
button's cycle (show → follow with heading → stop), **⌘1–4** the base
map (Topographic, Aerial photos, Paper map, Photos by season), Escape back
one level. Inside a modal Escape pops ONE level first — Storage or Key →
Layers (the iPad's Storage form sheet included), plant sheet or credits →
the suggestions — and only then closes it (`EscapeStep.modalBack`, the
modal reports its depth with `.modalEscape`). Every tappable row and tile
has the pointer's `.hoverEffect(.highlight)`: layer tiles, strength boxes,
key rows, plant rows and the Plants toggle, plant-ID candidates and photos,
Storage controls. No explicit `.focusable()` yet (2026-11-04): arrow-key
focus on the plant list and tiles would need checking on a real iPad
keyboard against the search field's focus (XCUITest's synthesized keys
don't reach the app's commands); Full Keyboard Access covers them meanwhile.

## 4. Cartography

**Overlay strength defaults** (per base; names unchanged). The default
strength is **Light** — decided by the user (2026-11-03): the topo or photo
reads through the tint. A saved choice always wins.

| Base | Full | Light | Outlines |
|---|---|---|---|
| Topographic | 0.55 | 0.30 (default) | band (below) |
| Paper map (Tasmap) | 0.50 | 0.25 | band |
| Aerial / seasons | 0.40 | 0.20 | band + boundaries always on |

**Community boundaries** (Full and Light): none ≤ z10, then 0.25 pt z11 →
0.5 z13 → 0.75 z15 → 1.0 z17+. Graphite (#000000 @ 20 %) on topo and
Tasmap, paper (#FFFFFF @ 45 %) on aerial. The QML outlines #ECE9D8 and
#D4D0C8 are the Windows XP and 2000 button-face greys — ArcMap defaults,
not cartographic intent — so replacing them recolours nothing the provider
designed. Fills stay exactly official.

**Outlines mode = edge band.** A 2.5 pt band of the official colour just
*inside* each polygon (`line-offset` inward, 70 %; dark fills lightened by
`StyleBuilder.bandColor` to luminance ≥ 0.4 so no band reads as ink)
plus a 0.5 pt graphite boundary — the hand-tinted boundary ribbon of old printed maps: ground
readable, sides unambiguous. If tile-clip edges show as seams on device,
fall back to a centred 2 pt line.

**Selection (decided by the user, 2026-11-03: red).**

- Tapped polygon: **3 pt #FF3B30** from z14, thinning to 1.5 pt at z11.5 and
  below (Izzy, 2026-12-26: a unit in many pieces drowned in red), drawn per feature id over the
  polygon's own vector tiles (never a tile-clipped copy). A tapped tree
  gets it as an 11 pt ring; a polygon too big to see whole gets a small
  6 pt tap ring in the same red. (The cased-ink proposal — 2.5 pt ink on a
  6 pt white halo — was shown and declined.)
- Other polygons of the **same community**: 0.75 pt ink @ 55 %, dashed
  [2, 2], from z11 — "where else is this?" without a second colour.

**Labels.**

- TASVEG codes on polygons from z14 (Noto Sans Bold 10 → 12 pt, tracking
  0.1 em, ink @ 85 %, 1.5 pt halo), as on the official TASVEG mapsheets.
  It matters because **156 codes share only 29 fills**: colour names a
  family (nine dry-forest codes are #98FE00); the code names the community.
- Needs a pipeline label-point layer (polylabel, area threshold per zoom).
  Geology's unit symbols get the same if `SYMB` is Latin-1. Topo lettering
  is in the raster, so ours stays small.

**The key as a printed map key.**

- Boxes 28 × 18 pt (3:2), 0.5 pt `keyline`, on `keyPlate`; small-caps code
  column; NY names with italic taxa; sections = the 11 VEG_GROUPs (curated
  short names).
- One box per run of codes sharing a fill, spanning those rows, as printed
  keys bracket a shared symbol. The box mirrors the mode (composited fill,
  or an edge-band box in the map's `bandColor` in Outlines); the card's
  swatch does not (official fill — §2).
- Tapping a row draws the same-community line for it and, on iPhone,
  returns to the map.

**Scale bar** (own SwiftUI view, not MapLibre's ornament): alternating
ink/paper segments 4 pt tall, 0.5 pt keyline, 1–2–5 steps, ≤ 120 pt (phone)
/ 160 pt (iPad), labels `0  10  20 km` with the unit on the last figure. It
shares one glass cluster with the grid readout: `E 526 340  N 5 252 210`
plus a small-caps `mga55`; tap → `42.88060° S  147.32500° E`.

**Trees:** 7 pt `treeGreen` disc with a 1.5 pt white ring; areas a 1.25 pt
line over a 15 % fill; clusters a 22 pt disc with a white count. A second
dataset, so the one non-ink map colour is spent here.

**Fix before polish.** The M1 shots (iPhone card, iPad landscape) show
rectangular tile-shaped blocks of differing density in the TASVEG fill at
z6–9 — per-tile feature dropping or mixed-zoom tiles, not styling. She
will read it as a broken map; investigate in M2.

## 5. App icon (iOS 27 layered, Icon Composer)

Concept: **a eucalypt leaf cut into vegetation communities.** It shows the
same thing the app does: a plant, read through the map.

- **Background** (1024 canvas): pure #FFFFFF; three 6 px contour lines in
  LIST-topo brown #B8946A @ 55 %, running lower-left to upper-right.
- **Group 1, leaf patches** (glass: specular on, translucency off, faint
  shadow). An adult *falcate* eucalypt leaf (sickle-curved, asymmetric
  base, drip tip), 780 px long, axis rotated 35°, petiole at lower left.
  Two boundary curves cross the blade into four patches, each an official
  TASVEG fill:
  - base: buttongrass MBS #FEFE32;
  - lower: *E. amygdalina* DAM #98FE00;
  - upper: *E. regnans* WRE #00CBCB;
  - tip: rainforest RMT #0065CB.

  The leaf runs from moorland to rainforest, the state's own gradient.
- **Group 2, ink** (flat, no glass): leaf outline and boundaries #000000,
  8 px; the WRE patch carries the selection idiom (14 px ink on a 10 px
  white casing).
- **Dark:** background #000000, contours #FFFFFF @ 18 %, lines #FFFFFF.
  **Tinted:** patches as greys at 30/50/70/90 % luminance, so the tint
  reads as four tones. **Clear:** patches frosted white @ 40 %.
- **No** map pin, no Tasmania outline, no lettering.

## 6. Review against the brief

Where the first plan drifted to defaults, and what changed:

1. **Accent.** First draft: forest green plus wattle gold — the nature-app
   default and the web app's pine/wattle, and greens collide with 52 of 156
   communities. Now: no accent; ink.
2. **Swatches.** M1's rounded squircles → square, keylined, opaque key
   boxes. A rounded swatch is a UI chip; and M1's white FUR swatch vanishes
   without a keyline.
3. **Selection.** "A stronger red" → a cased ink line (measured 1.9:1 on the
   salmon heaths; clashes with topo roads) → shown to her, she kept the
   red (2026-11-03).
4. **Data type.** SF Mono for codes and coordinates (the "monospace data
   label" tell) → SF small caps and monospaced *digits*.
5. **Plant sheet.** Photo hero with the name on a gradient → a book plate
   with the credit as a caption: legible in sun, honest attribution.
6. **Plant ID.** Green/amber/red confidence badges → words, ink bars and
   percentages; traffic lights add three hues and imply a safety verdict.
7. **Loading.** Shimmer skeletons → one line of plain status text.
8. **Meta strings.** "Kingston · 12 km" → locality with trailing distance.
9. **Dark mode.** A dark map style → the map stays a light printed sheet.
10. **Icon.** A generic leaf or pin → one specific leaf in the data's own
    colours, carrying the selection mark.

## 7. Open questions for her — decided by the user (2026-11-03)

She answered the design-choices page; every answer below is a decision.


1. ~~In lists and on the plant sheet, botanical name first (planting-schedule
   order) or common name first?~~ **Decided (2026-11-03): botanical first.**
2. ~~Bloom chart: spring-first (Sep → Aug, as proposed) or calendar Jan →
   Dec?~~ **Decided by the user (2026-11-03): January first.**
3. ~~Overlay strength: at 0.55 / 0.40 / 0.30, how much topo or photo should
   show through?~~ **Decided (2026-11-03): Light is the default.**
4. ~~Key boxes: blended as they appear on the map, or the official
   full-strength colour?~~ Resolved: both — the Layers key blends (matches
   the map), the card's swatch is the official fill (names the unit); §2.
5. ~~Community codes on the map from z14: a help in the field, or clutter
   over the topo's own lettering?~~ **Decided (2026-11-03): keep them, on
   the larger patches only** (the inscribed-radius filter, as built).
6. ~~The dashed "same community elsewhere" line on selection: useful, or
   noise when tapping around to compare?~~ **Decided (2026-11-03): keep
   the dashes.**
7. **Decided (2026-11-03): the selection is red** (#FF3B30, 3 pt), not the
   cased ink line (§2, §4). Key boxes: as on the map (blended at the
   current strength) in the Layers key; the card's swatch stays the
   official fill (q4).

## 8. Round-2 decisions — decided by the user (2026-11-04)

She answered the round-2 page (UX_VISUAL_REVIEW.md §7 and the mocks):

1. **Relief shading is on by default** — decided by the user (2026-11-04).
   `LayerState.relief` defaults to true. Existing installs get it turned on
   ONCE: a stored state without the `reliefTouched` marker (written before
   this decision, when off was the default and a stored off can't be told
   from "never looked") decodes with relief on; every save writes the
   marker, so from then on her choice — on or off — always wins
   (`LayerStateTests.reliefMigratesOnceAndNeverOverridesHerChoice`).
2. **Plant lists stay lists** — decided by the user (2026-11-04). No photo
   grid / "Palette" view; the rows' photo, name, bloom strip and evidence
   bar are the design.
3. **"Places to wander": later** — decided by the user (2026-11-04).
   Recorded in NATIVE_PLAN.md "Future ideas" with the mock concepts and
   the data each needs.
4. **Habitats as colour boxes** — decided by the user (2026-11-04); §2
   "Habitat key boxes".
5. **Dark mode: the map stays light** — decided by the user (2026-11-04).
   No dim or dark map style; only the chrome follows the system (§1
   principle 2). No dim-map experiment exists in the code.
6. **The elevation drawings are approved** — decided by the user
   (2026-11-04), as built (§3 "Plant sheet graphics").

