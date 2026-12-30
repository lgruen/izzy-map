# IzzyMap — maintainer guide (written by Claude, for future Claude)

Offline Tasmania vegetation map for Leo's partner's iPhone, Leo's iPhone and
the household iPad — since 2026-11-03 a **native SwiftUI app** in `ios/`
(the PWA it replaces was deleted from the repo; see "Retired web app"). All
changes happen through Claude Code sessions with Leo. The native design plan
is `docs/NATIVE_PLAN.md` (decisions, data delivery, map, interface,
milestones, map-proof results); the design brief and language is
`docs/DESIGN.md`. The original PWA plan:
`~/.claude/plans/this-is-a-completely-vectorized-bee.md`.

## Non-negotiables

1. **docs/LICENSING.md first.** From Forest to Fjaeldmark content, the
   City of Hobart tree data sheets and Understorey Network plant photos
   must never be committed or served from our hosting (public repo!).
   **Apple-hosted Background Assets packs ARE our hosting** — never put F2F
   PDFs, UN photos or tree sheets into a pack or the app bundle; the device
   fetches them itself from the publisher. The LIST aerial/Tasmap rasters
   are CC BY-NC-ND: tiles stay BYTE-FOR-BYTE as served (no re-encoding, no
   merging across services — packs hold our PMTiles verbatim),
   non-commercial, attributed — the licence text governs, not the ArcGIS
   export flag. CC BY / CC BY-NC-ND attribution stays in the app.
2. **Fully offline is the product.** Everything must work in airplane mode
   once the packs are on the device: bundled tables + glyphs (no CDN, no
   remote style/sprite/glyph URL), local PMTiles packs, live LIST tiles only
   as a bonus layer above them. A failed live tile must never hide the
   local one underneath.
3. **Targets: iPhone 16e (partner) and iPad Pro 12.9" 4th gen (2020,
   Wi-Fi only — no GPS, iPadOS 27)**, plus Leo's iPhone. iOS 27 deployment
   target (raised from 26 on 2026-11-04: iOS 26's Background Assets pipeline
   failed the plantid pack with PipelineNotFound — only pack with a folder —
   while iOS 27 fetched it; Leo: require 27), iOS 27 SDK (Xcode 27.2). Layout by **size class**, never by
   device model (Split View / Slide Over give compact widths on the iPad).
   Wi-Fi-only iPads have no GPS: say so once, never spin silently. Surface
   storage sizes in the UI. Android is gone with the PWA (Leo, 2026-11).
4. **Design quality matters.** The main user is a landscape architect who
   reads cartography and printed map keys professionally — the bar is
   "looks amazing", not "follows the HIG" (`docs/DESIGN.md`, milestone 7).
   Map colours are data (official palettes, never restyled); chrome is
   quiet. Botanical names are set correctly (italics, "×", subsp./var.).
   Scope: **private app: no VoiceOver/extended accessibility work; legibility at default sizes + iPad keyboard usability matter (Leo, 2026-11-04)** — legible outdoors at the DEFAULT text size
   is the bar; no VoiceOver announcements/actions, AX-size layouts or
   Reduce-Motion polish rounds (existing small ones stay).
5. **Start from what a component is for, then use the supported native
   way** — never port a web workaround (`docs/NATIVE_PLAN.md` §10 lists the
   ones deliberately dropped).
6. **No web hosting of our own any more** (retired 2026-11-04, see
   "Retired hosting"): our data reaches devices only as Apple-hosted
   Background Assets packs, the licensed extras straight from their
   publishers. Uploads are LOCAL and deliberate (`upload_packs.sh`, Leo
   approves the pack + hash; Claude may run it on the Mac), never from CI.

## Key endpoints & data facts (verified 2026-08-29)

- Topo tiles: `https://services.thelist.tas.gov.au/arcgis/rest/services/Basemaps/Topographic/MapServer/tile/{z}/{y}/{x}`
  — EPSG:3857, 256px PNG, z0–18, CORS on. **Path is z/row/col — y before x!**
- Aerial photos (verified 2026-09-10): `Basemaps/Orthophoto` = statewide
  "best available" mosaic (MIXED/JPEG q75, z0–19; ocean = one constant
  1,652-byte JPEG `#1e525f`); `Basemaps/AerialPhoto2020…2026` = flying
  seasons 2019–20 … 2025–26, each a PATCHWORK (6–15 % of land tiles at z12),
  no-imagery = HTTP 404 or a fully transparent PNG (two encodings seen: 876
  and 889 bytes), project edges are PNG with alpha (up to ~130 KB — season
  packs are 200–1000 MB each, mostly edge tiles). All CC BY-NC-ND 3.0 AU (2026's badge is missing — see
  LICENSING.md). Coverage/footprint indexes: `Public/Indexes` layers 100
  ("Digital Imagery Mosaic Index": CAP_SEASON, dates, resolution per
  project) and 107 ("Tas Imagery and LiDAR Program": planned captures).
- Relief shading (verified 2026-10-03): `Basemaps/HillshadeGrey` = grey
  hillshade, JPEG, z0–18, **CC BY 3.0 AU** (not ND — re-encoding/adapting
  allowed), from the 30 m state grid + LiDAR where flown (LiDAR areas are a
  DSM: Hobart shows buildings). Flat land ≈ 235–246, sea ≈ 251–255
  (constant 1,651–1,658-byte white JPEGs = blank sentinels), slopes away
  from the NW light darker. `Basemaps/Hillshade` is a colour-tinted
  (hypsometric) variant, unused.
- Tasmap scans: `Basemaps/TasmapRaster` (MIXED, z0–16; 500K/250K low zoom,
  100K z13–14, 25K sheets at z15 byte-identical to `Tasmap25K`). CC BY-NC-ND.
  Because each zoom comes from a DIFFERENT scanned series, a blank z14 tile
  says nothing about its z15 children — top-down pruning is unsafe here
  (the build's validation caught it, 2026-09-10); `prune: "blank"` fetches
  every candidate and only drops blank tiles per tile. Result: 3.24 GB,
  144k tiles; at z15 the dropped tiles are all transparent beyond-sheet
  PNGs, at z13–14 uniform printed-sea JPEGs (#aae0fc = the Tasmap base
  background), at z≤12 #ccffff sea and white margins.
- Blank-tile facts the pipeline relies on: byte-identical sentinels are
  learned per level (≥ 8 identical tiles; non-image 200 bodies are rejected
  before they can become one); a tile that 404s or equals a sentinel has no
  descendants. `prune: blank@10` means z10 candidates are filtered by their
  z9 parents (~230 m/px), so a project smaller than a few z9 pixels could in
  principle vanish — hence two validations per build: 40 pruned z15 tiles
  (30 at project edges) re-fetched live, and `--check-footprints`, which
  re-fetches the z15 tile under every LIST mosaic-index project centroid.
- TASVEG 5.0: `https://listdata.thelist.tas.gov.au/opendata/data/LIST_TASVEG_50_STATEWIDE.zip`
  (1.79 GB; shapefile EPSG:28355, 482,138 polygons, 156 communities keyed by
  `VEGCODE`; official solid-fill colours in bundled `TASVEG_5_0.qml`).
  Unpacked dir also available: `.../opendata/data/LIST_TASVEG_50_STATEWIDE/`.
  All plain Polygons (no multis); area p10/50/90 = 0.14 / 1.7 / 20 ha.
- TASVEG archive (rebuilt 2026-11-03, `pipeline/build_tasveg.py`, 368 MB):
  layer `tasveg` z0–10 = **mode-raster bands** (VEGCODE rasterised in
  EPSG:3857 at 19.1 m, mode-resampled per zoom to one point of a 512-pt
  tile = 78271.5/2^z m, sea = class 0 voting like any community,
  polygonised 4-connected, VEGCODE only, fed to tippecanoe with
  `--projection=EPSG:3857` so cells sit exactly on the tile grid); z11–14
  = the source polygons with all six attributes and feature **id =
  shapefile FID + 1** (same id in every tile a polygon touches, stable
  across rebuilds of one release → outline a selection by id). Layer
  `tasveg_labels` z13–14 = one point per polygon at the maximum-inscribed-
  circle centre, `VEGCODE`, `area` (m², MGA55), `r` (inscribed radius, m),
  same id. Why: the old single run's `--coalesce-densest-as-needed` merged
  ACROSS communities at z5–10 (~35 % of land at z8 painted and tapped as
  the wrong community statewide; on three test tiles old z8 was only 19–32 %
  point-correct vs 86–90 % now, z10 84–91 % → 95–97 %). No zoom may coalesce/drop (strategies tripwire;
  only tiny_polygons ≈ 400–1,600 slivers per zoom ≥ 11, ids survive).
- F2F chapter PDFs: `https://nre.tas.gov.au/Documents/f2f_*.pdf` (~36 MB
  total; chapters map 1:1 to the 11 VEG_GROUPs).
- Attribute fields: VEGCODE, VEGCODE_D (name), VEG_GROUP, FOREST_STR,
  NOTABLE_TR/TD, WEED_TYPE/_D, SOURCE_*.
- Search datasets (verified 2026-09-12; all CC BY 3.0 AU © State of
  Tasmania, `pipeline/build_gazetteer.py`):
  - Nomenclature: WFS `https://services.thelist.tas.gov.au/arcgis/services/Public/OpenDataWFS/MapServer/WFSServer`,
    type `LIST_Nomenclature`, 35,835 points (NOM_REG_NO, FEAT_NAME,
    DUALNAME, FEAT_TYPE, FEAT_GROUP, STATUS, DISP_STAT, NAMETYPE, MUNY).
    Kept STATUS "Normal" + DISP_STAT "DISPLAYED", minus FEAT_TYPE
    Electorate / Municipal Area / Land District and 36 standalone
    Aboriginal names already present inside a dual name → 32,753 rows.
  - Transport Segments: REST `Public/TopographyAndRelief/MapServer/8`,
    273,376 polylines, 2000/page (~140 pages); only PRI_NOMREG/SEC_NOMREG
    (= register number) pulled → one bbox per road, 100 % of register roads
    covered. Routes like "C645" have no segment field → almost no bbox.
  - Named Feature Extents: `.../opendata/data/LIST_NAMED_FEATURE_EXTENT_STATEWIDE.zip`,
    7,344 polygons (MGA55) → bboxes for hills/bays/mountains/localities.
  - Locality and Postcode Areas: WFS, 777 polygons → suburb per row by
    point-in-polygon (93.5 % of rows get one).
  - Address Points: `.../opendata/data/LIST_ADDRESS_POINTS_STATEWIDE.zip`
    (92.9 MB, 301,619 points, MGA55) → 13,679 (street, locality) groups ×
    261,176 distinct house numbers (units collapsed to the building
    number); 10,727 property names kept after dropping lot/unit noise and
    names occurring in ≥ 5 localities; 96 address-derived roads added where
    the register has no same-named road nearby.
  - WFS gotchas: empty fields arrive as the STRING "null"; `count` is
    silently capped at 1000; with `srsName=EPSG:4326` coordinates are
    [lat, lon] (EPSG axis order) — omit srsName → [lon, lat] (the build
    detects the order from the data); `resultType=hits` returns an EMPTY
    body for GEOJSON output, so page until a short page. ArcGIS REST reports
    errors inside HTTP-200 bodies.
- Hobart significant trees (verified 2026-09-12; CC BY 4.0 © City of
  Hobart, `pipeline/build_trees.py`): ArcGIS Online hosted feature service
  `https://services1.arcgis.com/NHqdsnvwfSTg42I8/arcgis/rest/services/ENVIRON_Significant_Tree_Locations/FeatureServer`
  (portal item 9b31f3f6acb14bb2a5869b5e17707155 — `licenseInfo` links
  creativecommons.org/licenses/by/4.0/, `accessInformation` "City of
  Hobart", item modified 2025-08-11; maxRecordCount 1000). Layer 1 =
  points (460), layer 4 = areas (34 polygons: groups/hedges/avenues).
  Fields: Planning_Ref_No (letter+number = 2012/2020 register, plain
  numbers = March-2024 draft amendment PSA-22-4; 277 distinct refs),
  Botanical_ID (layer 1: smallint with a ~354-name coded-value domain in
  the layer definition; layer 4: the code AS A STRING plus Botanical_Name),
  Number_Trees, Object_Metadata (free text), Session_Key (13-code
  position-accuracy domain), Data_Sheet_URL (282 distinct PDF items,
  446 MB total, median 0.6 MB, 1–2 A4 pages each; NO licence — item
  licenseInfo null). Sheet fetch from the browser: ONLY
  `https://www.arcgis.com/sharing/rest/content/items/<id>/data` sends CORS
  headers on its 302 to signed S3 (the `hobartcc.maps.arcgis.com` form in
  Data_Sheet_URL does not); the preflight allow-list lacks `Range`, so the
  request must stay a simple GET. Council register PDF (common names +
  addresses; the service has neither): 76.5 MB, 465 pages, "Updated March
  2020", hobartcity.com.au answers scripts with 403 → browser-save it to
  `pipeline/cache/trees/register.pdf`; `pdftotext -layout`; 2012-era data
  sheets embed a subset font without ToUnicode → glyph codes = ASCII − 29.
- Understorey Network Tasmania plant database (verified 2026-10-25;
  `pipeline/build_plants.py`): WordPress at
  `https://database.understorey-network.org.au`. REST `/wp-json/wp/v2/plant`
  (1,884 posts, 100/page, `X-WP-Total`/`X-WP-TotalPages`, CORS on) exposes
  only id/slug/title + taxonomy term ids — `community` (11 habitat
  classes), `growth-form`, `plants-status`, `municipality` (29), months,
  `family-index`; REST `media` (~2,018) gives `media_details.file` + every
  size's file name and filesize. REST `acf` is EMPTY: common name, family,
  form, height, flowers, fruit, habitat/general notes and the flowering
  calendar (`class="month assigned"`) exist only in the HTML pages
  `/plant/<slug>` (~93 KB, ~13 KB gzip). The page's glide carousel is the
  authority for which photos, their order and credits ("Image Credit:
  <name> – with permission"; `<img>` via webp-express
  `…/webp-images/doc-root/wp-content/uploads/YYYY/MM/<file>.jpg.webp`).
  Pages and photo files send NO CORS. Footer: "© 2025 Understorey Network.
  All rights reserved". 997 UN-hosted photos on 724 plants, all credited
  (a few slides hotlink iNaturalist/AusGrass/VicFlora — skipped; carousel
  files with no REST media item are dropped — the ones seen 404 upstream,
  e.g. hibbertia-sericea-var-sericea). Descriptor fields mix in
  propagation sentences ("Propagate from seed…", "Stand pots in a saucer
  of water"), mostly in General Notes. Sizes:
  `<stem>-150x150` thumbnail, `<stem>-768xH` medium_large; images ≤ 768 px
  wide have none → the full copy, which WordPress may have renamed
  `<stem>-rotated` / `-scaled` (EXIF rotation / big-image) while the
  untouched original stays on disk. Server ~0.8 s/page.
- Atlas of Living Australia occurrences (verified 2026-10-25;
  `pipeline/build_records.py`): `https://biocache-ws.ala.org.au/ws/occurrences/search?q=*:*&fq=…&pageSize=0&facets=point-0.001,dataResourceUid,license&flimit=-1`
  — ONE facet request per species; no raw-record download, nothing
  email-gated. `point-0.001` is ROUNDED, not truncated (296/297 sampled =
  round(lat, 3), round(lon, 3)) → cell centres on multiples of 0.001°;
  `flimit=-1` returns every value (asserted: counts sum to `totalRecords`).
  ALA's `species` field is the species-rank parent (subsp./var. roll up,
  like the UN key); UN names missing from the statewide `species` facet go
  through `namematching-ws.ala.org.au/api/search?q=` (APC accepted name).
  `stateProvince:Tasmania` is coordinate-assigned and INCLUDES Macquarie
  Island (~10.5k records) → bbox fq lat −44…−39.2, lon 143.5…149 (also
  drops sign-flipped points; keeps King Island/Furneaux). Filters: ABSENT
  out (106,563 statewide — marine algal transects, a guard for UN species),
  generalised/sensitive out (threatened species snapped to 10 km = fake
  hotspots), coordinateUncertainty > 1 km out but MISSING kept (> ¼ of
  iNaturalist), fossils out; LIVING_SPECIMEN kept (seed-bank accessions
  georeferenced at their wild sites); no year cut-off (~41.8k records carry
  the "1599" unknown-year placeholder). Coarse georeferences (local, not
  an fq): ~8 % of (species, cell) pairs sit on the whole-arc-minute grid
  (≈ 0.36 % by chance — legacy/herbarium localities up to ~1 km off; one
  Hobart minute point dumped 212 species into HHE) → out of C1; 0.1°-grid
  points (~11 km) → out of C1 and C2. Kept: 1,729 UN species, 862k
  records, 127,635 ~100 m cells. Providers: NVA 564k, iNaturalist Australia
  137k, Tasmanian Herbarium (AVH) 100k, …; licences mostly CC BY 3.0 AU /
  4.0, plus CC BY-NC 106k, CC BY-NC-ND 1,452, unspecified 6.2k — hence
  aggregate counts only (LICENSING.md §1d).
- "Where else does this grow?" data (2026-11-03; `pipeline/build_where.py`,
  TASVEG 5.0 facts) → `ios/IzzyMap/Resources/Data/where.bin` (450 KB) +
  `where_patches.json` (141 KB). Grid: 0.02° lon × 0.015° lat (1.67 km
  square at 41.5° S — square on the ground AND in Web Mercator), 236 cols
  × 300 rows from 143.80° E / 39.18° S (north edge; rows run south); main
  island ~190 cells across. Levels = share of the CELL's area: 1 (0, 5 %),
  2 [5, 25 %), 3 [25, 50 %), 4 ≥ 50 %. Land = every polygon but OAQ
  (water, sea — so big lakes are holes); land level 4 = the ≥ 50 %
  outline (24,260 cells), level ≥ 1 keeps islets (26,204). where.bin, LE:
  `"WHR1"`, u16 version 1, u16 ncomm 156, u16 ncols, u16 nrows, i32
  lon0/lat0/lonStep/latStep in µdeg, u8 nlevels 4, u8 0, u16[4]
  thresholds ‰ (0, 50, 250, 500), u16 0, u32 land offset/length/cells,
  u32 file size, 8 × 0 (= 64 bytes); then 156 × {char[4] code + NUL,
  u32 offset, u32 length, u32 cells} in sorted-VEGCODE order (=
  tasveg_communities.json key order); then the streams. Stream = runs of
  (varint skip, varint count ≥ 1, u8 level), unsigned LEB128; cursor from
  0, cell = row·ncols + col. `read_where()` in the script is the
  reference parser. Shares come from ONE 52 m rasterisation (32 × 32 px
  per cell; TASVEG has no overlaps → one uint8 index per pixel), and every
  polygon's point-on-surface forces level ≥ 1 in its cell (4,039 pairs
  rescued — tiny patches still show; DMO = 3 cells, 5 ha: the app should
  draw a minimum-size marker, a cell is ~0.5 pt at 120 pt). Raster vs
  polygon area agrees within 0.2 % (tripwire 4 %). Patches = polygons of
  one community within 0.5 m (connected components; no dissolve): 412,817
  patches from 482,138 polygons — TASVEG is already ~dissolved per code.
  JSON: `{version, source, levels_permille, communities: {CODE: {ha,
  patches, top: [{ha, p: [lon, lat], bbox: [w, s, e, n]}] ≤ 10 largest}}}`;
  `p` = area-weighted centroid if inside the patch, else point-on-surface
  of its largest polygon (28 % of top patches — irregular shapes).
  Geography sanity-checked by rendered mini-maps (DOB east/north, DMO
  Hobart, HHE/HSE/RPP Central Plateau + Ben Lomond, DKW/SSZ King Island —
  211 of SSZ's 252 polygons really are there — DVF Flinders, SCH coasts).
- Soils (verified 2026-11-18; `pipeline/build_soils.py`; CC BY 3.0 AU ©
  State of Tasmania, custodian NRE Tas Natural & Cultural Heritage, not
  Land Tasmania): LISTdata zip
  `.../opendata/data/LIST_CORRELATED_RECONNAISSANCE_SOILS_SOIL_TYPES_STATEWIDE.zip`
  (11.26 MB, Last-Modified 2025-07-17; shapefile + FGDB + MapInfo, MGA55,
  NO symbology inside — LISTdata's separate `LIST_LAYER_FILES.zip` has
  binary .lyr only; the FGDB copy is identical row for row, OBJECTID =
  shapefile FID + 1). Same data as REST `Public/GeologicalAndSoils/
  MapServer/19` (copyrightText just "the LIST State of Tasmania"; licence
  evidence = the zip's readme.txt + opendata.js code `ccNotLT`). 2,478
  plain Polygons (5 self-intersecting rings → make_valid, area ±0), no
  overlaps, shared edges vertex-identical (pairwise boundary intersections
  = (Σ perimeters − outline) / 2 within 0.01 %), 12,337 km² over 11
  reconnaissance 1:100,000 sheets (145.5–148.0° E, 40.85–43.0° S). Nine
  sit on a 0.5° × 0.25° grid offset by ≈ +0.0014° (an AGD66 graticule):
  Quamby (overruns east to 147.0100° E), Longford, South Esk, Oatlands,
  Brighton, Ellendale, Hobart, Sorell, Buckland; Beaconsfield is off-grid
  (146.64–147.12° E, 41.00–41.46° S) and Burnie spans 0.5° × 0.40°. 23 kept
  polygons (~450 ha) lie mostly inside a NEIGHBOURING sheet's frame while
  carrying another sheet's REPORT (16 Quamby + 4 South Esk in Longford's,
  2 Brighton in Hobart's, 1 South Esk in Quamby's) and the Quamby/Longford
  bboxes overlap → take a polygon's report from its `sheet` tile property,
  never from a bbox lookup. 10 polygons are CODE 'Water'/'water' (845.6
  km²; Frederick Henry/Norfolk Bay 688 km² and the Derwent estuary 143 km²
  with REPORT null, plus inland lakes ≤ 10 km²) — LIST's renderer has no
  entry, so dropped → 2,468 polygons, 163 units, 11,491.5 km² (area
  p10/50/90 = 9 / 74 / 936 ha; slivers down to 8 m²). Fields CODE,
  MAP_UNIT_N (name; one en dash), MAP_UNIT_C (description, one to a few
  sentences), AUSTRALIAN (ASC order list; 'Insufficient Data', blank, typo
  'Chrmosol'), SOIL_PROF (soil profile class or 'Insufficient Data'/'No
  data available'), REPORT (one of 11 sheet PDFs,
  `nrmdatalibrary.dpipwe.tas.gov.au/FactSheets/WfW/SoilReports/<Sheet>_report.pdf`
  → 301 to `nrmdatalibrary.nre.tas.gov.au`; 0.2–20 MB, no stated licence —
  device-fetched only, LICENSING.md §2). TRUNCATED UPSTREAM (DBF/REST/FGDB
  widths MAP_UNIT_C 200, SOIL_PROF 58): descriptions of Bu, On, Ca-Ta (at
  200), Bgb "…rolling (", Lw "…depressions/", Vl "…low h", K "…With poorly
  drained soil" (judgement — no full stop, not mid-word), Lw's profile
  "…Solifluction Depo" (at 58) → pinned `TRUNCATED` table, shipped cut to
  the last whole word + "…"; the detector (field width, dangling
  punctuation/lone letter/function word) flags all but K, plus Bms1-Pss's
  NAME (exactly width 83, "…siliceous sands" — maybe "sandstone",
  ambiguous, left verbatim); anything new fails. Attributes are a function
  of CODE (asserted; Br-Ta lists its 3 orders in two sequences); 38 units
  span several sheets with identical attributes. CASE MATTERS: 'BL' (Brown
  soils on limestone) and 'Bl' (Blessington Association) are different
  units. Colours: LIST's renderer (uniqueValue on CODE, 162 solid fills,
  100 distinct colours, no default; colours by unit FAMILY) misses 6 data
  codes — LIST draws them uncoloured — and has 5 no polygon uses;
  `ALIASES`: Bde/Bde-Ps/BdeKp → BD/BD-Ps/BDKp (Breadalbane; #d6a7a8 is
  also the six southern Bd* "Brown soils on dolerite" units' colour — they
  never touch), Ea+K → Ea-F (all Eastfield codes share #7a9e9c), Mq-Bk →
  Mq+Bk, and OUR choice Blb1-Bb1 → Blb1 (50 of 52 renderer compounds take
  their first component's colour). Shared edges 12,832 km: 12,618 km
  between different units (4,904 polygon pairs), of which 211.8 km between
  34 unit pairs of the SAME colour (90 polygon pairs), and 213.8 km of
  same-unit seams (147 polygon pairs, mostly straight sheet edges). Archive
  (bundled in the app, 3.52 MB, 492 tiles, deterministic): `soils` z0–12
  (CODE, color, sheet; id = FID + 1 = FGDB OBJECTID — stable within a
  release, NOT guaranteed across republishes), `soils_labels` z9–12
  (max-inscribed-circle point, CODE, r in m; r p10/50/90 = 106/284/892 m;
  r ≥ 20 pt fits 19 polygons at z9, 143 at z10, 540 at z11, 1,248 at
  z12), `soils_extent` z0–12 (the mapped FRAME = kept polygons ∪ the 10
  dropped water polygons, holes < 1 ha filled — 5 digitising gaps of < 1 m²
  in all: 5 parts, no holes; so the line runs along sheet frames straight
  across the bays and only follows a shore where LIST mapped no water, e.g.
  the Tamar on Beaconsfield, the coast at Burnie),
  `soils_boundaries` z8–12 (property-free lines, ONLY different-CODE
  shared edges: same-colour neighbours stay distinguishable without
  outlining the same-unit seams; never the frame (`soils_extent`) nor a
  shoreline against dropped water (the base map draws those); 12,628 km at
  z12 = source + 0.08 %). LIST's own export
  of the same frames matches our decoded tiles in 100 % (Hobart) / 99.8 %
  (Longford) of interior pixels; the rest is LIST's 1-px outlines
  (including the same-unit seams we deliberately leave out).


## Architecture

- `ios/project.yml` — XcodeGen spec (`IzzyMap.xcodeproj` is generated and
  gitignored). Targets: **IzzyMap** (app, `org.gruenschloss.izzymap`,
  iPhone + iPad, team T4HS4UL2LT), **IzzyMapTests**, **IzzyMapUITests**;
  the Background Assets downloader extension **IzzyMapAssets** + App Group
  come with milestone 5. Swift 6, MainActor-by-default, Approachable
  Concurrency; `@Observable` models; heavy work `nonisolated`/`@concurrent`.
- MapLibre Native **7.0.0 pinned `exactVersion`** (the distribution repo's
  default branch is a globe pre-release) in one `UIViewRepresentable`
  (`Sources/Map/`); the style JSON is built in Swift (`StyleBuilder.swift`)
  from the bundled tables. Sources: `App/` (model, root view, commands),
  `Map/`, `Controls/` (layers sheet, map buttons, grid pill), `Panel/`
  (sheet/side card, feature card), `Data/` (archives, attribution,
  communities, `DataLocator`), `Location/`.
- `ios/IzzyKit/` — local Swift package for everything without UI: data-table
  decoding (communities, geology, pre-1750, trees, plants, records, NBY1
  grid, F2F index), plant-list ranking, MGA55 grid references; later
  search, plant-ID scoring, download rules. `swift test` on the Mac, no
  simulator. Its tests read the REAL bundled data in
  `ios/IzzyMap/Resources/Data` (tripwires: 156 communities, ≥ 1,800 plants,
  15 tallies, …) plus fixtures generated from the web app's own code
  (`Tests/Fixtures/make_*.{mjs,ts}`, provenance — re-run from a worktree of
  04ea5d9).
- **Bundled data** — `ios/IzzyMap/Resources/Data/` (a folder reference, so
  the bundle keeps `Data/…` and `Data/search/…`): `tasveg_communities.json`,
  `geology_units.json`, `pre1750_units.json`, `trees.json`, `plants.json`
  (1.45 MB), `records.json`, `nearby.bin` (NBY1 grid, 2.31 MB),
  `f2f_index.json`, `search/gazetteer.json` + `search/addresses.json`
  (~6 MB), `soil_units.json` + `soils.pmtiles` (3.5 MB — the ONE PMTiles
  archive that ships in the app bundle rather than a pack: tiles and unit
  table stay in lock-step and a refresh costs no pack re-download; its URL
  lives in `MapTables.soilsArchive`, not `Archive`/`Pack`; `.gitignore`
  has an explicit exception). `ios/IzzyMap/Resources/glyphs/` = `Noto Sans {Regular,Bold,Italic}/
  0-255.pbf` (`asset://glyphs/{fontstack}/{range}.pbf`). All committed,
  written by the pipeline (facts only — LICENSING.md §1).
- **Packs (milestone 5, NATIVE_PLAN §2)** — Apple-hosted Background Assets:
  `vector` (TASVEG, geology, pre-1750; essential), `topo` + `relief` +
  `plantid` (prefetch), `encoder-<chip>` (the app gets its own), `aerial`, `tasmap`, `season-2020…2026` (on demand).
  Built with `xcrun ba-package` (`pipeline/build_packs.py`), uploaded
  LOCALLY with `altool` (`pipeline/upload_packs.sh <ids>`), never from CI.
  In development the app reads the developer's `data/*.pmtiles` via
  `-dataDir` (DEBUG only);
  `Sources/Data/Archive.swift` mirrors the pipeline's file names by hand.
- Licensed extras (F2F chapters ~37 MB, plant photos ~152 MB, tree sheets
  ~446 MB, soil reports ~30 MB in 11 PDFs) — one-tap background `URLSession` downloads straight from the
  publisher (no CORS natively → no relay), into Application Support
  (excluded from backup).
- **Pins** (`docs/PINS_PLAN.md`; on in every build since 2026-11-24) —
  saved points (title, note, colour, project, photos) in `Sources/Pins/`:
  SwiftData models (`PinModels.swift`: `PinProject`, `SavedPin`,
  `PinPhoto`, `PinPhotoOriginal` — the full image in a model of its own,
  `.externalStorage`) behind one `PinStore`. In a device build SwiftData
  mirrors the store to the PRIVATE database of CloudKit container
  `iCloud.org.gruenschloss.izzymap` (`PinCloud`; `PinSync` only watches it
  for the status line — no sync code of ours); the simulator, tests,
  `-pinsStore` and `-pinsInMemory` run with CloudKit off. DEBUG builds keep
  `Application Support/Pins-dev/` and talk to CloudKit Development;
  TestFlight builds use `Pins/` and Production (no environment key in the
  entitlements: the signing decides). Soft delete (Recently deleted,
  purged after 30 days). Map marks are runtime layers (`PinPresenter`, the
  `SpotlightPresenter` pattern), never in the style JSON. Export
  (`Pins/Export/`): a .docx written by IzzyKit (`DocxWriter`, `StoredZip`)
  to the share sheet, or uploaded to Google Drive as a Doc (`drive.file`,
  PKCE, refresh token in the Keychain; client id from the
  `GOOGLE_OAUTH_CLIENT_ID` Actions secret / gitignored
  `Config/Google.xcconfig`, docs/CI.md — none: no Google button).
  `Features.pins` (`Pins/Features.swift`) is the one switch. What leaves
  the device: `docs/PRIVACY.md` (keep it true when pins change).
- **Plant log** (`docs/PLANT_LOG.md`; `Sources/PlantLog/`) — identified
  plants she chose to keep, in the pins' store as record types of their own
  (`LoggedPlant`, `LoggedPhoto`, `LoggedOriginal`; the pin records are
  untouched): diary by day, tags, a page per plant, an ink leaf square on
  the map (`PlantMarkPresenter`, runtime layers just below the pins).
  `Features.plantLog` is on in every build since 2026-12-26 (schema in
  CloudKit Production that day); off, the store's schema is exactly the
  pins'. The community at a spot is read
  from the TASVEG archive at display time (IzzyKit `VectorTile`), place
  names from the bundled search index (`NearestPlace`), once, at saving.
- `pipeline/` — data prep (bash/python via uv; tippecanoe/gdal/pmtiles
  from brew). PMTiles to `data/` (gitignored; packaged into
  `data/packs/<id>.aar` by `build_packs.py`); the small tables straight
  into `ios/IzzyMap/Resources/Data/`.
  Raster packs are declared in `pipeline/packs.json`, built by
  `build_raster.py`. `build_style.py` is misnamed: it writes
  `tasveg_communities.json` (QML colours), which the native app uses.
- `native/plantid-test/` — standalone Core ML plant-ID memory test
  (TestFlight, its own README); `pipeline/plantid/` — the evaluation
  pipeline (BioCLIP 2.5, iNat sets, cloud runs).
- CI: `.github/workflows/ci.yml` — `swift test` (IzzyKit) and
  `xcodebuild test` on a simulator, runner label `xcode-27`. TestFlight
  workflows (Trio-style, fastlane + match) come later (NATIVE_PLAN §6).

## Workflows

- **Adversarial review is the default ship gate.** Before committing any
  substantive change, run adversarial review rounds (fresh-eyes hunt for
  real failure modes in the diff, not style nits) and address findings
  autonomously until returns diminish. Don't wait to be asked. The web
  app's first two days of rounds caught ~40 real bugs.
- **Build and run on a simulator** (iPhone 16e (27.2) =
  `4B72EE3A-9DEA-4136-A217-1B25A8082A43`; also "iPad Pro 12.9 4th gen
  (27.2)"):
  ```bash
  export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$PATH"   # Apple's rsync first
  cd ios && xcodegen generate
  xcodebuild -scheme IzzyMap -destination 'id=<udid>' -derivedDataPath build/dd build
  xcrun simctl install <udid> build/dd/Build/Products/Debug-iphonesimulator/IzzyMap.app
  xcrun simctl launch <udid> org.gruenschloss.izzymap -dataDir /Users/leo/izzy-map/data
  ```
  `-dataDir` (DEBUG only) points the app at the main checkout's packs; the
  scheme's Run action passes `$(SRCROOT)/../data`. Without it the app runs
  with bundled data only (that is how CI's UI tests run; the data-dependent
  UI test skips itself).
- **Tests:** `cd ios/IzzyKit && swift test` (~2 s);
  `xcodebuild test -scheme IzzyMap -destination 'id=<udid>' -derivedDataPath
  build/dd` (~35 s incremental).
- **Homebrew rsync gotcha:** Xcode runs `rsync` from PATH with flags only
  Apple's openrsync accepts; Homebrew's rsync 3.x first in PATH fails
  copy/export steps ("Copy failed", `rsync error: syntax or usage error`).
  Put `/usr/bin` first for every xcodebuild.
- **Xcode device components must be current** (2026-11-02: "CoreSimulator
  is out of date" made `simctl`/`devicectl` hang) — open Xcode once or
  `sudo xcodebuild -runFirstLaunch`.
- **Publishing data = the pack workflow:** rebuild the PMTiles in `data/`
  → `python3 pipeline/build_packs.py <pack> --verify <pack>` (→
  `data/packs/<pack>.aar`; `--verify` hashes it against `data/` and only
  then writes `<pack>.aar.sha256` — no sidecar, no upload) →
  `pipeline/upload_packs.sh --show <pack>` (size, sha256, last upload) →
  Leo approves that pack + hash → `pipeline/upload_packs.sh
  <pack>@<sha256 ≥ 12 hex>` (LOCAL on the Mac). Each upload is a new pack version that
  EVERY device re-downloads in the background (no Update button), so
  upload only when the tiles actually changed. Pack ids ↔ files:
  `pipeline/asset_packs.json` (raster keys `aerial2020` … → `season-2020`
  …). Bundled tables (search, plants, trees, …) ship with the next app
  build instead (TestFlight), not as packs.
- **Refresh TASVEG (e.g. 6.0 release):** update URL/version in
  `pipeline/build_tasveg.sh` and the constants in `build_tasveg.py` (zip,
  `EXPECTED_FEATURES`, `OLD_BOUNDS`); `pipeline/build_tasveg.sh --clip
  8/232/160` first (densest NW z8 tile, ~2 min), then statewide (~13 min,
  uv only — no brew GDAL; rasterising is the slow step). It rewrites
  `ios/IzzyMap/Resources/Data/tasveg_communities.json` (`build_style.py`;
  IzzyKit's `communities()` test pins 156) and writes
  `data/tasveg_v2.pmtiles`. Tripwires: strategies (anything but
  tiny_polygons fails), every source polygon id present at z14, every
  label point at z13 AND z14 (`-r1`), table codes == tile codes, z11–14
  bounds ±0.01° of the previous archive. Then swap by hand
  (`tasveg.pmtiles` → `tasveg_v1.pmtiles`, `_v2` → `tasveg.pmtiles`), then
  `build_packs.py vector` → `upload_packs.sh vector` (the essential pack:
  new installs wait for it). Label
  fit filter for the style: a ~3-letter code at 10–12 pt needs `r` ≥
  ~12 pt = 43 m at z14, halving per zoom (233k polygons qualify at z14,
  365k at z15, 439k at z16).
- **Add an overlay map (e.g. geology):** pipeline variant → PMTiles +
  colour table in `ios/IzzyMap/Resources/Data/`; decoder in IzzyKit,
  source + layers in `StyleBuilder.swift`, a row in the Layers sheet, the
  pack entry, attribution. Hand-curated by design — one pattern to follow
  (TASVEG is the template). Tiny datasets (trees is the template) skip
  PMTiles and ship as a bundled GeoJSON-ish table; their layers go at the
  END of the style, before the selection highlight. Map text Latin-1 only.
  The soils variant (2026-11-18): archive bundled (`StyleBuilder.overlayURL`
  serves fill and selection outline from `MapTables.soilsArchive`); unit
  lines from the `soils_boundaries` tile layer, not polygon outlines (no
  same-unit seams; no Outlines band, no fill antialiasing for the same
  reason); a dash-dot `soils_extent` frame at every zoom and strength; an
  empty tap shows "No soil mapping here" only OFF every sheet bbox
  (`MapCoordinator.soilsNoteOnEmptyTap`).
- **Extend topo coverage (e.g. z16):** bump `maxzoom` in `packs.json`,
  re-run `build_raster.py --pack topo` (disk cache makes it incremental)
  → `build_packs.py topo` → `upload_packs.sh topo`. Re-validate the ocean-prune threshold first (the topo `size<1000@13`
  rule in build_raster.py).
- **Add a raster pack (base map or season):** add an entry to
  `pipeline/packs.json` → `build_raster.py --measure 1500 --pack <key>` (time
  it first; ~70 tiles/s at 8 concurrent in 2026-09) → `--pack <key>` (the
  licence guard reads the live copyrightText) → a pack entry in
  `asset_packs.json` (mirrored in `Packs.swift`) → mirror the file name in
  `Archive.swift` → `build_packs.py <id>` → `upload_packs.sh <id>`. Seasons
  are stacked chronologically. `pipeline/run_pulls.sh` chains build →
  `build_packs.py` for the seasons + aerial + Tasmap (no topo, no upload)
  and prints the `upload_packs.sh` command for the packs it rebuilt.
- **Refreshing a season (2025–26 is INCOMPLETE — still being flown and
  published as of 2026-09-10):** `python3 pipeline/build_raster.py --pack
  aerial2026 --fresh` (wipes that pack's tile cache incl. the cached
  "absent" markers, ~10–40k requests, minutes with keep-alive) →
  `build_raster.py --check-footprints --pack aerial2026` →
  `build_packs.py season-2026` → `upload_packs.sh season-2026` (devices
  update in the background, no Update button). When LIST adds the CC badge to the 2026 service, delete
  its `licence_override` (the guard would otherwise abort on the changed
  text). Check the season list yearly: a new `AerialPhotoYYYY` service =
  one new packs.json entry + a season in the app.
- **Relief shading pack:** `python3 pipeline/build_raster.py --pack
  hillshade` (z0–15, prune blank@13; 2026-10-03: ~20 min at ~200 tiles/s).
  The native app does not draw this pack — see the next entry.
- **Relief pack (native):** `uv run --with pillow --with numpy python3
  pipeline/build_relief.py` (`--measure 1500` first) reads
  `data/hillshade_tas.pmtiles` and writes `data/relief_tas.pmtiles`: every
  grey tile → RGBA black, alpha = round(255 × 0.4 × max(0, 1 − g/247))
  (exactly the web app's shadeTile; CC BY 3.0 AU allows the adaptation),
  AVIF q85 (Pillow ≥ 11.3 has libavif), PMTiles tile_type 5. Own PMTiles v3
  writer (no MBTiles detour): dedupes identical bytes, run-length encodes,
  verified by `pmtiles verify`. 2026-11-03: 198,727 tiles (1:1 with the
  source), 181,582 distinct, **1.29 GB**, 12 min on 10 cores (the
  `--measure` estimate said 7 — budget ~1.8×); 200-tile check: mean alpha
  error 0.44 levels, max 10, RGB always 0. Fully transparent tiles
  (16,524 + ~550 that quantise to it) are KEPT as one shared 523-byte
  tile, never omitted: MapLibre Native overzooms the PARENT into a
  missing tile (measured — a hole archive drew blurred z14 shading at
  z15). MapLibre Native 7.0.0 on iOS decodes AVIF-with-alpha from a
  `pmtiles://file://` source (simulator screenshots match a lossless PNG
  archive within 4/255; WebP alpha q50 within 6). Rebuild only when the
  hillshade pack changes (new bytes → every device re-downloads), then
  `build_packs.py relief` → `upload_packs.sh relief`.
- **Refresh "where else" data (with every TASVEG refresh):** `uv run
  --with geopandas --with pyogrio --with pyproj --with pyarrow --with
  rasterio --with scipy python3 pipeline/build_where.py [--tasveg ZIP]`
  (`--clip W,S,E,N --out-dir DIR` to measure a subset; ~25 s for Hobart).
  Reads the zip (default `pipeline/cache/`, else `data/`) via the SAME
  slim parquet cache as build_records (`pipeline/cache/records/
  tasveg_slim.parquet`, keyed on zip name + size + mtime). 2026-11-03:
  2 m 43 s warm (rasterise 27 s, patch graph ~2 min). Tripwires: 156
  codes in TASVEG and the communities JSON, every code ≥ 1 cell,
  22–27k ≥ 50 %-land cells, land at Hobart/Cape Grim/Currie/Whitemark and
  sea in Bass Strait/off Maria Island, file 50 KB–1.5 MB, both ≤ 2 MB,
  byte round-trip through the reference parser. A grid change = bump
  `version` (the Swift reader must check it).
- **Refresh soils (when LISTdata republishes the zip; the build prints a
  NOTE when its Last-Modified changed):** `uv run --with geopandas --with
  pyogrio --with shapely --with pyproj --with numpy --with
  mapbox-vector-tile python3 -I pipeline/build_soils.py --fresh` (cache
  `pipeline/cache/soils/`: zip read in place via `/vsizip/`, renderer
  `layer19.json`; work files `pipeline/work/soils/`; 2026-11-18: ~14 s
  cold, ~12 s warm, `--tiles-only` ~3 s; two runs give byte-identical
  outputs on the same day — `built` is the date). Writes
  `ios/IzzyMap/Resources/Data/soils.pmtiles` (bundled in the app — NOT a
  pack; a copy in `data/`; `.gitignore` has a `!` exception for it) +
  `soil_units.json` (`version: 1`; a breaking shape change bumps it with
  the Swift decoder in the same commit). Every full run re-reads the
  zip's readme.txt licence paragraph and the live LISTdata catalogue entry
  (`ccNotLT`) and aborts on any change, and fetches LIST's renderer (~55
  KB) and diffs it against the cache minus `authoringInfo`: a changed
  colour that the map uses FAILS (colours are data — rerun with `--fresh`
  to accept after review), other changes are a NOTE and update the cache.
  `--tiles-only` refuses when cached feature/table colours disagree with
  `ALIASES` + the cached renderer. Tripwires (pinned to the 2025-07 zip —
  they catch truncation, widen them for growth): 2,400–2,560 polygons,
  155–175 codes, 12,200–12,450 km² incl. water, 11 sheets, null/empty CODE
  → clean fail, every data code coloured by LIST's renderer or an
  `ALIASES` entry (a NEW uncoloured code fails; so does a stale alias once
  LIST colours it directly, a renderer `defaultSymbol`, or Breadalbane
  touching a same-colour Bd* unit), unknown ASC order → fail (add a gloss
  to `ASC_ORDERS`), a new spelling of water → fail, attributes not a
  function of CODE → fail, cut-looking text not in `TRUNCATED` (or a
  stale entry) → fail, ASCII CODEs, report URLs answer HEAD with a PDF
  (never downloaded), shared edges = implied internal length ± 0.1 % (else
  the coverage needs noding), no boundary line on the frame outline nor on
  a kept/water shoreline, the frame has no hole ≥ 1 ha and water doesn't
  overlap the kept polygons. On
  the FINAL joined archive: `vector_layers` exactly soils/soils_labels/
  soils_extent/soils_boundaries with their zooms and fields, only
  `tiny_polygons` may fire, every polygon id at z12, every label at z9–12,
  tile codes == table codes, boundary length at z12 within 1 % of the
  source (+0.08 % today), PMTiles tile count == checked mbtiles, bounds
  inside Tasmania, archive ≤ 12 MB, no local path in the metadata.
  Verification pattern: decode z12 tiles for a sheet and diff against
  LIST's `MapServer/export` of layer 19 with `dynamicLayers` `showLabels:
  false` (same 3857 frame) — expect ~100 % of interior pixels equal; LIST
  leaves Bde/BdeKp/Bde-Ps/Ea+K/Mq-Bk/Blb1-Bb1 transparent.
- **Claude runs pack uploads (2026-11-07)** through Remote Control on
  Leo's Mac, never from the cloud container or CI (altool is macOS-only and
  the packs live in `data/`). Credentials: a dedicated App Store Connect
  API key (revocable alone in Users and Access → Integrations), its
  `AuthKey_<id>.p8` in `~/.appstoreconnect/private_keys/` (600), the ids
  in `~/.config/izzymap/asc.env` (600; `APP_APPLE_ID`, `ASC_KEY_ID`,
  `ASC_ISSUER_ID`; the script parses only those three and refuses a
  group/world-readable file). Never read or print either file. Flow: post
  `upload_packs.sh --show <pack>` output in the thread, wait for Leo's OK
  on that hash, then `upload_packs.sh <pack>@<hash>`. The script refuses a
  hash mismatch, an archive changed after its `--verify`, bytes already in
  `data/packs/uploaded.log` (`ALLOW_REUPLOAD=1` only after a failed
  upstream upload) and a second concurrent upload (`.upload.lock`);
  `.claude/settings.json` keeps the command on the "ask" list.
- **Do not re-upload the topo pack unless its tiles changed:**
  `build_raster.py` writes extra metadata (`copyright_text`, `built`, …)
  into the archive, so a rebuild of identical tiles has different bytes →
  a new `topo` pack version that every device re-downloads (~2 GB).
  `run_pulls.sh` deliberately excludes topo. Same for `relief`/`hillshade`.
- **Refresh place names / addresses (yearly; address points are
  republished quarterly):** `uv run --with shapely --with pyshp --with
  pyproj python3 pipeline/build_gazetteer.py [--fresh]` → writes
  `ios/IzzyMap/Resources/Data/search/{gazetteer,addresses}.json` (cache
  `pipeline/cache/gazetteer/`, ~80 s cold / 9 s warm on 2026-09-12; the
  segments pull is cached one file per page → resumable; the two LISTdata
  zips can be dropped into the cache by hand). Count tripwires (31–34k kept
  names, 13–15k streets, 250–275k house numbers) are pinned to the 2026-09
  pull and WILL drift with LIST republishes — eyeball the stage output
  (dropped counts, samples, FEAT_TYPE histogram → new admin types into
  `DROP_TYPES`) and widen; they catch truncated pulls, not growth. Facts
  only (LICENSING.md §1). `version: 1`; the files now ship inside the app
  binary with the code that reads them, so the web app's "additive only"
  rule is gone — a breaking shape change bumps `version` and updates the
  IzzyKit decoder in the same commit (the search port, milestone 4, should
  carry the old build guard as a test: > 30k rows, > 13k streets).
- **Refresh significant trees:** `python3 pipeline/build_trees.py
  [--skip-enrich] [--fresh]` → `ios/IzzyMap/Resources/Data/trees.json`
  (stdlib only; cache `pipeline/cache/trees/`, ~50 s cold / 2 s warm;
  `--fresh` drops cached JSON/text but keeps the PDFs). Needs
  `pipeline/cache/trees/register.pdf` saved from a browser (403 to scripts)
  and `pdftotext` (poppler). The licence guard aborts unless the portal
  item names CC BY 4.0 AND "City of Hobart". Enrichment reads the register
  first (214 of 277 refs; asserts ≥ 200) and downloads data sheets ONLY for
  the remaining refs (63 on 2026-09-12; asserts ≤ 100 — never all 282).
  Read the run report: register/service conflicts (D7 Pinus vs Populus, H2
  Ulmus vs Fraxinus) drop the common name and fall back to the botanical
  one; A1's points carry A5's trees upstream. Result 2026-09-12: 275/277
  common names, 277/277 addresses, 233 KB. The tree-sheets download total
  (~446 MB) follows the `sheets` table. If the council republishes sheets
  under new item ids, devices keep the old files until Remove.
- **Refresh plants & records** (rerun plants when UN adds/edits profiles;
  records yearly — ALA grows — or after UN's species list changed). ORDER
  MATTERS: build_plants first — build_records reads plants.json `groups`
  to emit `members`. Both write into `ios/IzzyMap/Resources/Data/`.
  - `python3 pipeline/build_plants.py [--fresh] [--sample N]` (stdlib +
    `pdftotext`; cache `pipeline/cache/plants/`: REST pages, gzipped HTML
    one file per plant (resumable), `names/` ALA name matches, `f2f-text/`
    keyed on PDF size + mtime + extraction mode; F2F PDFs from
    `pipeline/cache/f2f/`, fetched if missing). Cold: HTML
    ~13.5 min at 3 workers + ~1,900 name lookups ~20 s; warm ~3 s.
    `--fresh` drops only the REST JSON — delete `html/` to re-pull pages,
    `names/` to re-resolve after an APC change. Tripwires (2026-10 pull):
    ≥ 1,800 plants, ≥ 650 with a photo, ≥ 1,000 common names, ≥ 140 F2F
    codes with species; every `SPLITS` member must be a UN key and the
    group key must NOT be (UN re-lumping → drop the entry). Read the
    report: unknown HTML labels (new UN fields → `P_FIELDS`/`H5_FIELDS` or
    the ignore lists — propagation prose stays ignored), skipped non-UN
    photos and dropped no-media photos, descriptor changes (propagation
    sentences dropped / 300-char caps), synonym mappings, ambiguous /
    fuzzy-dropped names, entries dropped as absent/contrast mentions
    (eyeball the context snippets), top unmatched (mostly
    weeds/introduced — not in UN by design). Result 2026-10-25: 3,210
    entries over 146/156 codes, median ~22 species (max 51), 571 distinct
    (incl. 1 group), 75 % of entries with a photo; 16 negated entries
    dropped.
  - `uv run --with geopandas --with pyogrio --with pyproj --with pyarrow
    python3 pipeline/build_records.py [--tasveg PATH] [--fresh] [--sample
    N]` (cache `pipeline/cache/records/`, one file per species tagged with
    the fq signature — editing a filter re-pulls everything; TASVEG zip
    default `data/LIST_TASVEG_50_STATEWIDE.zip`, read in place via
    `/vsizip/` into `tasveg_slim.parquet` keyed on the zip's name + size +
    mtime). In a worktree without `data/`, pass `--tasveg
    /Users/leo/izzy-map/data/LIST_TASVEG_50_STATEWIDE.zip`. Cold ~80 s,
    warm ~4 s, STRtree join ~1 s. Tripwires: 1,600–1,900 species,
    750k–1.1M records, 110–170k cells, ≥ 140 codes, `nearby.bin` ≤ 3.5 MB,
    and Nothofagus cunninghamii in RMT's top 5 (a lat/lon or CRS slip
    scrambles that first). Result 2026-10-25: 156 codes listed, 15 of them
    plain tallies; `members` for 123 codes; 33,819 grid cells, 510k pairs.
  - Both files are `version: 1`; IzzyKit refuses any other version (and a
    wrong NBY1 magic). Bump only for a breaking shape change, with the
    decoder in the same commit. Then `swift test` — PlantDataTests pin the
    tripwires again. Photos never pass through the pipeline; the plant
    photos download total (~152 MB for 997 large versions) is Σ `bytes`.
- **F2F page index:** `uv run --with pypdf python3 pipeline/build_f2f_index.py`
  → `ios/IzzyMap/Resources/Data/f2f_index.json` (reads
  `tasveg_communities.json` from the same folder; page numbers only — the
  PDFs are never committed).
- **Plant-ID evaluation:** `pipeline/plantid/README.md`; the UN species
  list comes from the bundled `ios/IzzyMap/Resources/Data/plants.json`
  (`--un-plants`).
- **Plant-ID pack (rebuild after a retrain / new encoder):** the shipped
  configuration is v3 (README "Final configuration (v3): shipping"; chosen
  by final_sweep.py on val: two multi-prototype heads averaged, the
  adaptive-bandwidth location prior everywhere, the Tasmania-box kNN bank
  with a soft floor): `V2DATA=…/data-final.npz <eval env>
  pipeline/plantid/build_ship.py v3` (every value read from final_sweep's
  refine/calib/test JSON; then a check of the WRITTEN files against the
  sweep's test numbers) → `ship/v3-head.bin`, `v3-prior.bin` (+ σ raster),
  `v2-labels.json`, `bank-int8.bin`, credits of every training photo,
  pipeline.json `v3` + `provenance` + the `model` identity the app shows
  (Diagnostics, Model & training photos) → `python3 pipeline/build_packs.py
  plantid --verify plantid` (sha256-checked; 0.84 GB) →
  `pipeline/upload_packs.sh plantid` (LOCAL, Leo approves; every device
  re-downloads it). The app's scorer is IzzyKit `PlantIDModel` (port of
  `build_ship.V2Ship`); regenerate the Swift fixtures (`build_ship.py
  fixture`) when its tables change shape. Reference photos are the
  separate `refphotos` prefetch pack (`RefPhotoFiles`): `uv run --with
  duckdb --with pyarrow --with pandas --with numpy --with scikit-learn
  --with 'pillow>=11.3' python3 -I pipeline/plantid/build_refphotos_v2.py
  build` (cached Opus picks → `pack-v2/refphotos/`, ~20 s warm: AVIFs
  already encoded are kept; species Opus rejected outright get their
  best herbarium-sheet / hand-held candidate with a `caption`, never a
  drawing plate, seed/lab image, venation scan or wood section — 211 on
  2026-11-06, 125 still without a photo) → `build_packs.py refphotos
  --verify refphotos` (staged into `data/packs/stage-refphotos/`, 0.41 GB)
  → `upload_packs.sh refphotos`. It never holds up the "Plant ID
  arriving" chip (`CoreArrival.core`). A device still holding the v1
  `plantid` pack shows "Model update on its way" (`PackStore.outdated`),
  never "couldn't be opened". Common names: `build_ship.py au-common`
  (iNat, cached per id) fills every class without a UN common name,
  Tasmanian rows included (886 on 2026-11-06), then `v2`.
- **Plant-ID encoder (one pack per chip):** `export_coreai.py` (its
  docstring has the uv line; ~20 s) → `ship/encoder/PlantEncoder-w8.aimodel`
  + hashes in `ship/pipeline.json` `encoder.files` (run it again after
  `build_ship.py data`) → `coreai_check.py` (~1.5 min; compiles it for the
  Mac like for the phones, notes the pass) → COMMIT (manifests record the
  commit; build_packs.py refuses a dirty one) → `uv run python3 -I
  pipeline/plantid/compile_coreai.py [chip …]` (~1 min; Metal Toolchain) →
  `build_packs.py encoder-h17p … --verify encoder-h17p,…` → upload.
  h17p, h18p, h19p = every iPhone since the 16e (2026-12). **A new chip:**
  its name in `CHIPS` (compile_coreai.py), a line in `asset_packs.json`, a
  `Pack` case (`Pack.encoders`, `StorageFacts` size), compile + upload, then
  the app build. No fallback model (Leo, 2026-12-27: compiling on the phone
  is horrible UX): on an unlisted chip Identify says it doesn't work there
  and names the chip (`PlantIDUnsupported`; `-chip h99p` in the simulator).
  That includes the 2020 iPad. The packs are `onDemand` in the manifest (the
  system would fetch every chip's); the app requests its own at launch.
  Tables and encoder update separately and nothing compares them yet: before
  shipping a RETRAINED encoder, give both manifests an embedding version and
  check it at load (old heads on new embeddings answer wrongly, silently).
- **Plant-ID provenance (Leo, 2026-11-05): no weights we can't regenerate.**
  Every script that produced data, embeddings, weights, thresholds or an
  evaluation number is committed (pipeline/plantid/, its notes/ folder and
  README) BEFORE its output ships; agents' one-off scratch scripts are
  moved into the repo, not left in a temp folder. Each shipped pack's
  pipeline.json records its provenance: the git commit of the scripts,
  the exact commands/arguments, the data snapshots (iNat open-data date,
  ALA pull date, name-map version), seeds, and the GCS paths of the
  embeddings — enough to rebuild the same files. Caches and embeddings
  stay out of git (pipeline/cache/ is ignored). The GCS bucket
  gs://leo-superresolution-izzy-plantid that held the embeddings was
  DELETED on 2026-12-02 (Leo: reconstructable from the committed scripts
  if ever needed; it cost storage every month) — the paths in the scripts,
  README and shipped provenance records name a bucket that no longer
  exists, so a rebuild starts by re-creating it and re-embedding.
- **Acknowledgements (licence texts of what ships):** `python3
  pipeline/build_acknowledgements.py [--fresh]` (stdlib, ~5 s cold) →
  `ios/IzzyMap/Resources/Data/acknowledgements.json`, shown by
  `Controls/Acknowledgements.swift` (Map Credits ▸ Acknowledgements;
  Identify ▸ Model & training photos ▸ Acknowledgements). Texts are the
  upstream files at pinned refs, never retyped: MapLibre Native (version
  read from project.yml; distribution LICENSE.md + maplibre-native
  platform/ios/LICENSE.md with the compiled-in third-party notices),
  BioCLIP 2.5 (HF card asserted MIT + its BibTeX; MIT notice from
  Imageomics/bioclip-2 v2.0.0 — the model repo has no LICENSE file), Noto
  Sans glyphs (PBFs byte-checked against maplibre/demotiles `font/`; OFL
  1.1 from openmaptiles/fonts, copyright from the TTF name table). Re-run
  after bumping MapLibre (an app test compares the linked framework's
  version), changing glyphs, or adding ANY shipped dependency — add a
  component to the script.
- **CloudKit schema change (pins):** the Production schema is
  ADDITIVE-ONLY — a deployed record type or field can never be removed or
  retyped. Never rename, retype or remove a stored property of the
  `@Model` types; add a new one (optional or defaulted, relationships
  optional with an inverse — CloudKit's rules). A new property or model =
  the schema step + Deploy BEFORE the TestFlight build that uses it
  (otherwise Production devices can't store it): a DEBUG device build
  signed in to iCloud, launched with `-pinsCreateSchema YES` (or
  Diagnostics → "Create iCloud schema", which asks for the next launch;
  DEBUG device builds only), runs `initializeCloudKitSchema` on a
  temporary store before the pin store opens and blocks while it talks to
  iCloud — so launch under Xcode (no launch watchdog). Expect "model: …"
  and "initializeCloudKitSchema: OK" in the console / Diagnostics "schema
  creation". Then Leo: CloudKit Console → Deploy Schema Changes to
  Production. First run 2026-11-23 on the Mac ("My Mac (Designed for
  iPad)"; for the plant log 2026-12-26 the same way, with `-pinsInMemory
  YES` added: nothing else mirrors then, so the step waits until the app is
  active and runs off the main thread — on a hotspot / in Low Data Mode the
  blocking form always hits its 30 s limit; `xcodebuild` found the existing
  profiles, no key needed; the result is in the unified log, "create iCloud
  schema"; 2026-11: `xcodebuild -allowProvisioningUpdates` with the App Store
  Connect API key — the exact command approved by Leo; macOS opens the
  iOS app only inside its wrapper bundle); deployed 2026-11-24
  (CD_PinProject, CD_SavedPin, CD_PinPhoto, CD_PinPhotoOriginal +
  indexes) and 2026-12-26 (CD_LoggedPlant, CD_LoggedPhoto,
  CD_LoggedOriginal).

## Native gotchas (map proof + milestone 1, 2026-11-03)

- **Plant ID's encoder is compiled ahead of time for the chip's Neural
  Engine and run by Core AI** (2026-12-27; Core ML before). Core ML compiled
  the whole network on the device (~30 s on the 16e in our 2026-11 test) and
  cached it under the model folder's PATH, so the app loaded from a copy of
  its own; on Izzy's 16e that step was 131 s of her last 143 s load. Core
  AI's cache goes by content, so the pack's file is loaded in place. A
  smaller preparation step stays on the device, once per model and iOS
  version, done when the pack arrives (`PlantIDPreparation`). M4: first load
  1.4–10 s, later 0.08 s (README "Load time"); iPhone 18 Pro Max: first
  load 13.2 s, later 0.07 s, 1.04 GB footprint while loaded; Izzy's 16e "almost instant" (Leo,
  2026-12-28; no figure). **The prepared copy can stop working, and Core AI
  then fails every load instead of making another** (Leo's iPhone, 27.3.1,
  build 32, 2026-12-30: `_GenericObjCError.nilError` while
  `AIModelCache.model(for:)` still returned the model; the same encoder had
  loaded there two days before). Another app met the same error after
  reinstalls and cures it by deleting the entry (ultralytics yolo-ios-app).
  So `PlantIDEncoder.loadNow` prepares it again, once, and
  `PlantIDPreparation` tries a load at launch after the app's folder moved
  (app update) or iOS changed. The trigger is UNKNOWN: moving the model, or
  the folder with the prepared copy, did not break it on the Mac; deleting
  the copy's delegates folder gives the same behaviour with another error,
  and the recovery works there. By hand: Diagnostics ▸ Benchmark identifier
  load deletes the copy; that cured Leo's iPhone (build 32: "as it is"
  failed in 35 ms, the next loads and Identify worked). Izzy's 16e (27.2.1, build 31, 2026-12-28) failed
  every load until she updated iOS: perhaps this (an iOS update discards
  prepared copies), perhaps 27.2.1 itself (apple/coreai-models#582); that
  error was never seen, and our encoders (Xcode 27.3) have not been seen to
  work below iOS 27.3. Try a new encoder on the oldest iOS in use BEFORE
  telling them to update. **Core AI ends the process, not throws, when the disk fills up
  while it prepares a model or the program's bytes are damaged** (macOS
  27.3), so a first load checks free space (model + 250 MB) and SHA-256
  first. No Core AI in the simulator: use `-plantIDFake` there, and
  `pipeline/plantid/coreai_check.py` for the real encoder on the Mac.
- **`url(for:)` can stop working for every pack at once; the files are
  reached without it** (`Data/PackFiles.swift`, NATIVE_PLAN "File access").
  Twice it began to throw for ALL packs ("no permission to save Staged
  Subpaths.plist" in each pack's folder, NSCocoaError 513 / EPERM):
  2026-11-08 (iPhone 16e, iOS 27.2, build 16), across restarts until a
  reinstall, and 2026-12-28 (Leo's iPhone, 27.3, build 30), right after a
  newly downloaded pack finished. We first blamed the automatic repair's
  `remove(assetPackWithID:)`; the second time nothing had been removed, so
  that is not the (only) trigger. The cause inside iOS is UNKNOWN.
  `descriptor(for:)` opened every file at full size both times. So: clone
  from the descriptor into our container, else `url(for:)`, else a copy.
  iOS 27.3 allows the clone (Leo's iPhone, build 31, 2026-12-28: every pack,
  reused on the next launch; lookup 74 ms instead of 12.2 s), and so
  does 27.2.1 (Izzy's 16e, same day). Diagnostics has "files by: clone / url(for:) / copy"
  and the errno, per pack. Never call
  `url(for:)` for a check or a report: it writes into the pack's folder and
  copies what it is asked for (Diagnostics used to stage all 18,000
  reference photos). `PackStore.unusable` = `.blocked` only when every way
  fails, `.noSpace` when only a copy is left and doesn't fit.
- **Never remove a downloaded pack from code — only her tap does**
  (2026-11-08): the automatic repair acted on a FALSE "missing photo". A
  photo that can't be read is never evidence of damage; only a file shorter
  than recorded is. Damaged packs are hidden from MapLibre/Core AI, never
  re-requested; Storage names the fix (reinstall; an on-demand map: Remove +
  Get by hand).
- **"100 %" is not "here"**: between the last byte and the first open iOS
  unpacks the pack (and we may copy it). `PackState.isFinishing` (≥ 0.995, or
  finished) says "getting ready"; `isUnreadable` (downloaded, doesn't open
  for now) offers Try Again (`openAgain`: another look, no download).
- **MapLibre Native picks a raster tile level by ROUNDING**
  (`util::coveringZoomLevel`: round(zoom + log2(512/tileSize))), so with
  the tiles' real 256 px size the coarser level is shown magnified up to
  1.41× just past each switch. The declared `tileSize` only moves the
  switch (the tile always fills its extent); per family: topo 181
  (print labels), Tasmap 128 (its zoom levels are different printed
  series — 1:25K sheets from z12.5), aerial + seasons 128 (photos: more
  resolution wins). No mipmaps/anisotropy in MapLibre Native 7.0.0
  (Metal textures are created un-mipmapped); `raster-resampling` linear
  is the only filter choice. `-rasterTileSize[Topo|Tasmap|Aerial]` and
  `-perfTour YES` are DEBUG tools.
- **MapLibre calls `didUpdate userLocation` for every compass heading**,
  with the location it already had (2026-11-23). With the heading arrow
  (`showsUserHeadingIndicator`, on whenever the dot shows) headings arrive
  constantly, so only a location with a NEW timestamp counts as a GPS fix
  — otherwise a turning phone hides the "no fix" notice. iOS's
  compass-calibration prompt is allowed only in heading-up mode
  (`displayHeadingCalibration`, re-set in `didChange mode`). The arrow
  needs a valid heading: none on the simulator, so only a device shows it.
- **"Not installed" before `PackStore.isResolved` means "not known yet"**
  (2026-12-26, Leo's iPhone): the launch's pack lookup runs off the main
  thread and lasts long enough on a device to open Identify and take a
  screenshot (0.2–0.3 s in the simulator); Identify then said "The
  identification model isn't on this iPhone yet · Get the model" about a
  model that was there. Anything that reports a pack as missing checks
  `isResolved` first (`PlantIDModelPresence`; Storage's `.checking`).
  Diagnostics has the lookup's time per pack ("launch lookup"). Reproduce:
  `-fakePacks … -fakePackLookup 3600`.
- **Identify is offline by construction** (audit 2026-12-26): packs are
  looked up locally before the server manifest is asked for, the model,
  tables and reference photos are files, the location is GPS (≤ 4 s wait,
  then without). Only the Understorey Network's own photos and web links
  need a network; without them the plant sheet and thumbnails show the
  reference photo with its credit (`PlantSheet.standIn`). Left to the
  system: a library photo whose original is only in iCloud, and an app
  update that needs a NEW `plantid` pack version (no identifier until it
  has downloaded).
- **Never do work on the main thread when Identify opens** (pack URL
  lookups, CLLocationManager creation, camera availability checks cost
  ~1 s on the device before build 12).
- **Never feed raw geometry into observable state — round to whole
  points** (2026-11-24 main-thread hang): with the keyboard up over the
  phone's panel sheet the root view's width alternated between
  390.0000000000001 and 390.00000000000006; compared exactly, each pass
  re-rendered the root, which laid the sheet out again, for ever (sample:
  `UISheetPresentationController _keyboardAboutToShow` →
  `_UIHostingView.layoutSubviews`). Fixed by `ScreenMetrics.wholePoints`
  (RootView) and a fit detent that ignores the keyboard
  (CompactPanelSheet). DEBUG `-hangWatchdog S` ends the app after an
  S-second stall, so a UI test fails fast instead of timing out.
  Known and left: `MapView.updateUIView` rebuilds and string-compares the
  whole style JSON on every root render (~1 ms in the simulator) — cheap
  alone, but it multiplied that loop.
- **A sheet's bottom safe area depends on the sheet's own height** (iOS 27,
  2026-11-24): a short sheet floats (inset 0), a taller one reaches the
  home indicator (34 on the 16e; the switch lies between detents 99 and
  105). A detent computed from that inset never settles (the glance with
  "No offline maps": 133 → 115 → 99 → 133, the system dropping the last
  change), and `restingLift` moved the map ~27 pt after a card. The
  fitted detent is content only (`CompactPanelSheet.fitHeight`).
  A card's content below its glance fades with the sheet's height
  (`belowGlance()`: opacity on those sections, published in 2-pt steps).
  A `.mask` over the panel content instead lost text typed into modals
  presented from the card (reproduced 2 of 2), and publishing every
  measured height was followed by UI runs that never went idle.
  UI tests: opacity-0 controls still EXIST for XCUITest, and its
  scroll-to-visible on a resting sheet resizes the sheet — raise it
  explicitly (`dragPanelUp`) before reaching below-glance controls.
- **After the location prompt MapLibre delivers Core Location's CACHED
  sample first** and drops later fixes at the same coordinate (see
  `SystemLocation`), so the pin button's "wait for a fresh fix" also
  listens to `CLLocationUpdate.liveUpdates()` (only while it waits) and
  accepts only samples taken at/after the press.
- **Circle layers take no part in label collision**: pin marks get an
  invisible placeholder symbol per mark (`pins-obstacle`) so labels avoid
  them; pin labels use variable anchors.
- **The map view's tint colours MapLibre's location dot**: the app-wide
  ink tint made it black; `MapCoordinator` sets `.systemBlue`.
- **Simulator scripting**: a tap within ~0.5 s of a pill/banner appearing
  lands on the map (it is still sliding in) — reviewers twice mis-reported
  "Undo doesn't take taps". `-openPins` / `-openLayers` wait for the map
  to go idle, so with LIST tiles stalling they never fire: add
  `-simulateOffline YES` for scripted screenshots.

- **A character outside Latin-1 drops the whole label** in MapLibre Native
  too (en dash seen) — glyphs ship as `0-255.pbf` only, so every
  `text-field` uses the Latin-1 `label` fields (trees.json, the community
  table), never the verbatim `name` (curly quotes, upstream typos; "×" is
  U+00D7, inside the range). IzzyKit's `MapText.isLatin1` is the guard.
  Verbatim names are for SwiftUI text.
- **LIST topo water has alpha 207**: the base needs an opaque background
  layer under topo, or water tints with whatever is below (magenta in the
  proof). Per-base backgrounds: aerial `#1e525f`, Tasmap `#aae0fc`.
- **256 px tiles**: MapLibre draws a 256 px source one level up, so a live
  LIST z16 layer above a maxzoom-15 pack already draws from map zoom
  15.5. Overzooming the packs to z18 leaves no holes; offline, failed live
  tiles are transparent and the stretched pack shows. ≤ 4 tries per URL,
  tied to camera moves (no retry storms), but each failure logs two lines
  — filter the log (`MapLogging.swift`).
- **MapLibre's offline packs are rejected for detailed areas**: they work,
  but LIST sends `max-age=0` / `Expires: 1970`, so every stored tile counts
  as stale and is re-requested on each view unless we rewrite response
  headers (a workaround), and their zoom range is map zoom, not tile zoom.
  Detailed areas = our own per-area PMTiles files (NATIVE_PLAN §3).
- **MapLibre Native pinned to 7.0.0 exactly** (`exactVersion` in
  project.yml) — the distribution package's default branch points at a
  globe pre-release; never a branch or `from:`.
- `visibleFeatures(at:)` returns VEGCODE and friends; `asset://` glyphs work
  offline; local PMTiles (vector, PNG, JPEG, MIXED PNG-alpha/JPEG) make no
  network requests.
- Full stack (topo + aerial + 7 seasons + TASVEG) = 60 fps in the
  simulator but texture memory 20 → ~145 MB: measure on the 16e; keep
  hidden seasons out of the style rather than merely invisible if needed.
- Offline-storage completions arrive on the main thread; never block it.
- `.gitignore` anchors `/data/`: unanchored, it also matched
  `ios/IzzyMap/Resources/Data/` (macOS filesystem is case-insensitive,
  `core.ignorecase`).
- UI tests: XCTestCase overrides are nonisolated → IzzyMapUITests builds
  with `SWIFT_DEFAULT_ACTOR_ISOLATION: nonisolated`, tests opt in with
  `@MainActor`. A camera can be injected with `-lastCamera <hex>`.

## Product rules carried over from the web app

(The behaviour is the spec; the web mechanics are not — NATIVE_PLAN §4/§10.)

- Stacking: topo stays under the season stack, and under aerial/Tasmap
  while that pack isn't installed (offline = the map, never a flat ocean
  colour). Seasons oldest → newest, "up to season X" = layer visibility,
  fades off for seasons; live seasons above z15 only where the season's
  z15 tile exists. A miss inside a local pack is authoritative (pruned sea).
- Paint order: overlay fills → relief → outlines/labels → trees layers →
  selection highlight (red ring) last, so a selected tree area isn't
  overpainted.
- Soils: an empty tap with Soils on shows the "No soil mapping here" note
  only outside every sheet's bbox, never while a search is up, and a
  second empty tap dismisses it; inside a frame a miss (water, a dropped
  sliver, a tile not drawn yet) is an ordinary empty tap. Unit codes are
  case-sensitive (`BL` ≠ `Bl`): never fold, upper- or small-cap them.
- Location: only a permission denial ends following; a temporary "no fix"
  never does. One honest message per session ("Wi-Fi-only iPads have no
  GPS"). Idle timer disabled only while following in the foreground.
- Cards stay compact so the map stays tappable — comparing communities is
  the core gesture; the Plants section starts collapsed ("n named · n in
  records · n nearby"). Rare communities (tallies, "few records") are
  shown, not hidden (Leo).
- Downloads of licensed extras: a 4xx (ArcGIS answers a REMOVED item with
  HTTP 400 + HTML) = gone, filed and skipped; a non-PDF/non-image 200 =
  captive portal (check `%PDF` / image magic before storing); n gone in a
  row = broken path or portal, stop; resume skips files present; a tap on
  one sheet/photo/chapter fetches just that one.
- Plant photos are stored by path with the size suffix left OUT (`large`
  is a suffix, never parsed: "-768x576", "" (original; 226 photos),
  "-rotated" (9) or "-scaled") — pixel size unknown, so a fixed 4:3 box
  with the photo fitted (thumbs 1:1, filled). Offline + not stored = a
  leaf placeholder, never a broken image.
- Cluster zoom for trees capped at 17 (a CBD cluster never jumps to street
  level).
- Plant log (Izzy, 2026-12-26 — don't undo): nothing is kept unless she
  taps "Keep in my plant log"; the log opens as a diary; plants have a map
  mark of their own; tags, no projects. The place is where the PHOTO was
  taken — the file's position, or the device's fix only for a photo just
  taken in Identify; a library photo without one is "Place unknown", never
  "where you are now" (which may still rank its suggestions). IzzyMap's
  answer and shares are stored as given and stay visible after she
  renames a plant. A plant's page is a specimen label over her photo, and
  the red outline halves its width when zoomed out (Izzy, 2026-12-26).
- Pins (`docs/PINS_PLAN.md` §4–6 + its "as built" notes; decided with
  Leo/critics 2026-11-24 — don't undo): a pin is labelled on the map only
  with a real title (Latin-1-folded, ≤ 40 chars); an untitled pin is
  "Untitled pin" everywhere a title shows, and a note is never a title.
  The selected pin's disc is 13 pt, so a ring of its colour shows round
  the location dot. The pin button with no fix waits for a FRESH fix only
  (at/after the press) and any other action cancels the wait — never a
  guess at the map centre. Delete and Move are undone by the Undo pill
  (8 s); no ⌘Z/UndoManager. Card order: header, project chip, photo strip
  (the Add tile alone while a pin has none), note, facts, colour, actions.
  Autocorrection stays on in notes. Sheets stacked on a sheet stay system
  white (no `presentationBackground`). Storage gauge: DESIGN.md's four
  fills, ≥ 16 pt each, pins counted in the fourth segment ("Field guide
  & pins") — a proportional gauge was built and reverted. Titling a
  new pin with the map in view isn't possible natively (the system sheet
  goes full height with the keyboard) — accepted.

## Pipeline and data gotchas

- Pipeline fetches use one keep-alive HTTPS connection per worker
  (`http.client`): urllib's per-tile TLS handshake capped the pull at ~55
  tiles/s (0.8 MB/s); keep-alive gives ~190 tiles/s with the same 8 workers.
- LIST ArcGIS tile path is `{z}/{y}/{x}` (row before column).
- The ArcGIS `drawingInfo` colours are wrong for 67 hatch-patterned
  communities (they give the hatch-line colour, often black) — always use
  the QML.
- TASVEG 5.0 is NOT in the LIST WFS (only 3.0/4.0); no GeoPackage/GeoJSON
  distribution — shapefile/FGDB/MapInfo only.
- GDA94 shapefile → EPSG:4326/3857 reprojection happens once in the
  pipeline; GPS (WGS84) vs GDA94 differ by ~1.8 m — irrelevant at this
  scale.
- LIST OpenDataWFS: empty text fields are the string "null" (not null, not
  ""); `count` above 1000 is silently truncated to 1000; `srsName=EPSG:4326`
  flips the axis order to [lat, lon] (omit it → [lon, lat]); `resultType=
  hits` with GEOJSON output returns an empty body. Page until a short page
  and sanity-check coordinates against Tasmania's bounds.
- F2F text must be pdftotext READING order, never `-layout`: the pages are
  two-column and `-layout` interleaves columns line by line, so a binomial
  wrapped across a line ("Acacia" / other column / "dealbata") vanished —
  ~160 species over 83 codes (2026-10-25 review). Page breaks survive
  either way, so f2f_index.json page numbers still delimit sections.
- F2F → UN join (build_plants.py): key = first two words of the UN title
  ("sp."/"x"/"×" → none). "E. amygdalina" expands from the last full genus
  with that initial when that resolves (exact, gender variant or ALA
  synonym — pass 2 queues "<last genus> <epithet>" for name matching:
  Ehrharta acuminata = Tetrarrhena acuminata), else from the ONE UN genus
  with that initial holding the epithet; gender-agreement swaps (us/a/um, is/e, er/ra) catch
  "Orites revoluta"/"revolutus"; ALA name matching maps a name only when it
  and exactly one UN key share an accepted species, and a fuzzy match only
  as a same-genus spelling fix (fuzzy-onto-synonym chains two guesses:
  "Eucalyptus glandulosus" ~> E. amygdalina). `SPLITS`: a broad F2F name
  UN only has segregates for (Leptecophylla juniperina "pinkberry" → 6)
  is listed as the group key, unless followed by "subsp. X" naming a UN
  segregate (then that species); the app ranks members by records in the
  community (`records.json` `members[code]` — full counts, since the ≤ 40
  C1 list may omit them), then nearby, then A–Z.
- Names mentioned only as ABSENT or as a contrast are not "in" the
  community: a cue (lacks/lacking, absence of/absent, instead of, rather
  than, rarely if ever, unlike) within ~60 chars before the name — cut at
  the last sentence end or clause break (", is/with/but/which…", "as is")
  — or "which/that rarely if ever / never / does not / is absent" right
  after it; the negation carries along "A, B and C" / "(e.g. …)" lists.
  A name also mentioned positively in the section stays (16 entries
  dropped, 2026-10-25; the report prints each with context).
- UN descriptors (form/flowers/fruit/habitat/notes) are cleaned: sentences
  about propagating, sowing/germinating, potting, watering, fertilising
  and pruning are dropped (propagation is out of scope); general gardening
  hints ("In cultivation needs a sheltered position") deliberately STAY.
  The regex is tuned so ecology survives (road cuttings, wind-pruned,
  self-sowing, "relies on birds to germinate its seed"); then each field is
  capped at 300 chars on a sentence boundary ("…").
- C1 ranking (build_records.py): IndVal (Dufrêne & Legendre 1997) with
  ~100 m cells as sites and the Wilson 95 % LOWER bound in place of the raw
  proportion (3 of 330 sites counts 0.3 %, not 0.9 %); sites ≥ 3, ≤ 40 per
  code. Codes with < 30 recorded sites (15, incl. threatened DMO/DBA/DPE/
  SMP) get a plain tally with score null — titled "Recorded in this
  community" and marked "few records", not hidden: rare communities are
  the interesting ones (Leo). Known quirk, left as is: GPL ranks riparian Acacia
  axillaris / Senecio squarrosus / Bedfordia above Poa labillardierei —
  genuine specificity in uneven survey data. Arc-minute-grid cells are
  excluded from sites_cs AND Sites_c (coarse herbarium georeferences
  dumped whole floras into whichever polygon the minute point hit).
  Counting distinct cells, not records, damps repeat surveys; C2 sums the
  tapped 0.01° cell + 8 neighbours (≈ 1–1.5 km).

## Retired web app (history: commit 04ea5d9)

The PWA (`app/`: Vite + TS + MapLibre GL JS 6, service worker, OPFS
PMTiles, pdf.js viewer, Playwright tests; `probe/` device + plant-ID Safari
test pages; `pipeline/f2f-proxy/` = the CORS relay Worker;
`.github/workflows/pages-deploy.yml`) was deleted on 2026-11-03. Its
hard-won web-only gotchas (SW precache globs, MapLibre GL's worker URL,
`raster://` resolver + 404-to-retain, OPFS part files, Safari keyboard /
Escape / late `input` quirks, pdf.js scroll anchoring, arcgis.com CORS +
no-Range preflight, relay refusals without CORS, Playwright route order)
live in that commit's CLAUDE.md and code: `git show 04ea5d9:CLAUDE.md`,
`git show 04ea5d9:app/src/<file>`, or `git worktree add /tmp/izzy-web
04ea5d9`. Later milestones port behaviour from there (search scoring,
plants UI, areas), never the workarounds.

## Future ideas (discussed, not planned)

- **Vector topo**: the raster topo (~3.4 GB z15) could in principle be
  rebuilt as vector tiles (~500 MB) from the individual LIST open datasets
  (contours, transport, hydro, …), but that means recreating TASMAP's entire
  cartography in MapLibre style JSON — weeks of design work. Cheaper hybrid
  if z15 raster ever feels soft: statewide 10 m contours as a small vector
  overlay (~100–300 MB) over a z14 raster base (~1 GB), keeping contours
  sharp at all zooms. Or extend raster to z16 (+~5 GB, resumable fetch).
- **Geology overlay — SHIPPED 2026-08-30** (kept for the dataset facts): Use MRT's own ArcGIS server (NOT LISTdata — geology isn't
  there; NOT LIST's Public/GeologicalAndSoils — grey renderer, no colours):
  `https://data.stategrowth.tas.gov.au/ags/rest/services/MRT/Geology_Tasmania/MapServer/16`
  = **1:500,000 GEOLOGY UNITS, statewide, 7,693 polygons, 107 legend units,
  CC BY 3.0 AU**. Official colour is the per-polygon `RGBHex` attribute
  (#RRGGBBAA — no QML parsing needed); render flat fills, ignore the
  `pattern` hatch codes. `description` = plain-English lithology sentence
  (popup headline), `strat_name` = ">"-hierarchy (legend bucketing),
  max_age/min_age = period. Acquire via REST query paging (f=geojson,
  outSR=4326, 2000/page ≈ 4 pages, ~26 MB raw → a few MB of PMTiles) — the
  mrt.tas.gov.au download page is Cloudflare-blocked to scripts. 250K (165
  units) and 25K (1,591 units, ~70% coverage) rejected as too complex for a
  non-geologist. `ga_strat_no` links to GA's ASUD pages for ~1/3 of units;
  richer per-unit prose would be ~107 hand-written blurbs (still open).
  Shipped as the Vegetation/Geology/Off switcher; tiles carry only
  SYMB+color, everything else comes from geology_units.json. NO tippecanoe
  coalescing flags for geology (cross-unit merges = wrong answers; the build
  fails loudly if a merge strategy fires). Feature ids (2026-11-03, for
  outline-by-id): top-level GeoJSON `id` = OBJECTID (cached pre-OBJECTID
  pulls: line number), same on every tile piece; `--tiles-only` re-tiles
  the cached `work/geology.geojsonl` (5.4 → 5.7 MB).

- **Pre-1750 vegetation overlay — SHIPPED 2026-08-30** (dataset facts):
  NVIS V7.0 "Estimated Pre-1750" Major Vegetation Subgroups, the only
  statewide pre-European reconstruction (Tasmania has NO state-published
  one — LIST/NRE have nothing; Tas content descends from RFA-era mapping,
  frozen since NVIS 6.0). Source: 112 MB national FileGDB (MVS + MVG 100 m
  rasters + RATs), ArcGIS Online item d82f6eab808542ee9d9a0ea09ea36567,
  CC BY 4.0 (DCCEEW). Official colours come from the NVIS_pre_mvs MapServer
  legend swatches on gis.environment.gov.au (the .lyr symbology in the zip
  is an unparseable binary). Tasmania: 37 MVS classes, 21 MVG groups.
  Parent groups come from a NATIONAL-raster majority vote plus same-name
  override — the Tasmanian MVG cells themselves file tussock grasslands
  under "Heathlands" (upstream inconsistency; a name/group assert guards it).
  Pipeline (`build_pre1750.py`) gotchas, hard-won: (1) an Albers envelope
  of a lat/lon box bulges north — the first crop pulled in VICTORIAN coast
  (Corner Inlet mangroves!); clip with a densified cutline at the real
  border, 39°12'S. (2) With a cutline, warp reads source-mask-invalid sea
  as value 0, not dstnodata. (3) MVS/MVG rasters disagree on ~1% of
  boundary cells (independent rasterisations) — parent group = majority
  vote. (4) Never let tippecanoe fix oversized low-zoom tiles itself (it
  kept 0.4% of features for the statewide view); generalise the RASTER
  per zoom band with mode resampling (100/200/400/800/1600 m -> z10-11/
  z9/z8/z7/z0-6), tippecanoe per band, tile-join. Tiles carry MVS+color
  only; names/groups/areas live in pre1750_units.json (geology pattern).
  Feature ids (2026-11-03): band_no × 10⁷ + polygon line number per band
  (1 = 100 m … 5 = 1600 m), identical on every tile piece; this stops
  `--coalesce` merging distinct polygons (+27 %: 19.0 → 24.1 MB).
  `--tiles-only` re-tiles cached `work/pre1750_<cell>.geojsonl` without GDAL.


## Retired hosting (2026-11-04)

Torn down with Leo's approval once the native app was on the devices: the
GitHub Pages site (the PWA + `/probe/` pages, last deployed from commit
04ea5d9) was unpublished; the Cloudflare R2 bucket `izzy-map` (the PMTiles
archives + `data-manifest.json`, and `plantid-test/v1/` for the Safari
plant-ID page) was emptied and deleted; the Cloudflare Worker `izzy-f2f`
(CORS relay for F2F PDFs and UN photos) was deleted. Their scripts went
too (`upload_r2.sh`, `r2-cors.json`, `r2-uploader/`,
`plantid/upload_test.sh`; history: `git show 04ea5d9:<path>`). Nothing
else depends on Cloudflare or Pages.

Where data lives now: `data/` on Leo's Mac (the master copies — R2 is
gone, so keep a backup), packaged as Apple-hosted Background Assets packs
(`data/packs/*.aar`, App Store Connect). The F2F chapters, UN photos and
tree data sheets are fetched by the device straight from their publishers
(no CORS natively, no relay). To publish data: the pack workflow
(`build_packs.py <pack>` → `upload_packs.sh <pack>`, see Workflows).

## Decisions revised during build (vs original plan)

- Region packs → ONE statewide topo pack z0–15 (probe showed 41 GB quota on
  the target phone; TASVEG stays sharp at all zooms as vector). z16 remains
  a documented extension (+~5 GB).
- No upload secrets in GitHub CI — data uploads always local (user
  decision; then R2, now `upload_packs.sh`).
- F2F PDFs render in an in-app pdf.js viewer with per-community page deep
  links (Safari ignores #page= on blob: URLs) — web only; natively PDFKit.
- Native app replaces the PWA (Leo, 2026-11-03): Apple-hosted Background
  Assets packs instead of R2 downloads, no relay, CI on GitHub Actions
  (simulator tests + TestFlight builds; local pack uploads only). Web
  hosting retired 2026-11-04.

## Status log

- 2026-12-30: Plant ID recovers from a prepared copy that no longer loads
  (Leo's iPhone, build 32; see Native gotchas). Recovery checked with the
  app's loader and real Core AI on the Mac. On the iPhone, deleting the copy
  by hand cured it; the app doing so by itself is NOT seen there yet.
- 2026-12-28 (build 32): an update that iOS stops part-way is asked for again
  (`PackStore.resumeStalledUpdate`), after Leo's `plantid` update stuck at
  76 %. NOT verified on an iPhone: his finished after a minor iOS update,
  which may have been what freed it. Diagnostics records why the plant ID
  model didn't load. Plant ID works on both phones, "almost instant" on
  Izzy's 16e after an iOS update (see Native gotchas).
- 2026-12-28: Packs open without `url(for:)`, after it threw for every pack
  on Leo's iPhone (see Native gotchas): `PackFiles` clones, else asks for the
  URL, else copies; reference photos are opened one by one (the launch
  lookup took 12.2 s, 11.8 s of it staging their folder). Finished downloads
  say "getting ready" instead of "100 %". Verified on
  that iPhone the same day (build 31, iOS 27.3): it opened every pack again
  without a reinstall, all by clone, lookup 74 ms; Izzy's 16e the same.
  Not seen yet: the plain copy.
- 2026-12-27: Plant ID's encoder moved from Core ML to Core AI, compiled
  ahead of time per chip in packs of its own (`encoder-h17p/h18p/h19p`), to
  cut load times Leo saw as minutes on the 16e (README "Load time"). No
  general model any more; an unlisted chip is told so. Works on both
  phones since 2026-12-28; NOT checked there: memory, sending the app to the
  background during a load. The slim `plantid` pack (tables only) goes out only once the new app
  build is on the phones: the older app needs the encoder in the old one.
- 2026-12-26: Plant log (`docs/PLANT_LOG.md`), Izzy's choices from an
  options sheet: keep an identified plant, a diary by day with tags, a page
  per plant, its own mark on the map; in the pins' store and iCloud. Also
  Identify no longer calls the model missing during the launch's pack
  lookup. Two adversarial reviews (Undo for a moved plant, shutter time and
  place, one entry per photo, …). NOT yet verified by anyone: a real camera
  photo, sync of the new records between two devices in Production.
- 2026-11-24: Pins on in TestFlight builds (`docs/PINS_PLAN.md`) — saved
  points with title, note, colour, project and photos (camera or
  library); projects, archive, Recently deleted (30 days); long-press or
  the pin button; Layers tile, Pins screen (⌘P), Storage row; SwiftData
  mirrored to her private iCloud (container + schema in Production since
  today); export of a project or selection as a Word file to the share
  sheet or straight into Google Docs (`GOOGLE_OAUTH_CLIENT_ID` secret
  set). Also the heading arrow on the location dot (2026-11-23). Polish:
  two UX critics on the running app (66 findings), two adversarial code
  reviews, second looks on both simulators — highlights: the keyboard-
  over-sheet main-thread hang (whole-point geometry), the pin button's
  silent first press after the permission prompt (cached sample), pin
  labels colliding with marks, the black location dot. NOT yet verified
  by anyone: sync between two real devices in Production, a real Google
  sign-in and upload (stub only — open: the refresh token's lifetime for
  an iOS client, Drive accepting the chunks, whether conversion keeps
  photos two-across), real camera capture, the iPad's hardware-keyboard
  paths (Escape chain, ⌘P/⌘N) and Split View. Leo tries sync and the
  first export from his phone with this build.
- 2026-11-18: Soils overlay — LIST Correlated Reconnaissance Soils (CC BY
  3.0 AU), 163 units / 2,468 polygons on 11 reconnaissance sheets ≈ 17 %
  of the state (Hobart–Sorell–Buckland–Brighton–Ellendale–Oatlands, the
  northern Midlands, Beaconsfield, Burnie). Bundled in the app (3.5 MB,
  `soils.pmtiles` + `soil_units.json`): too small for a pack, and table +
  tiles must change together. Unit lines from a `soils_boundaries` layer
  (different-CODE edges only) because 34 neighbouring unit pairs share a
  fill (212 km of edge) while outlining polygons would also draw 209 km of
  same-unit seams along sheet edges. Seven descriptions and one profile
  cut off mid-word upstream end in "…". Colours from LIST's renderer with
  `ALIASES` for the 6 codes it misses — Blb1-Bb1 → Blb1 is OUR choice.
  Card: code in its own case, description, ASC orders with glosses on a
  tap, profile class, the tapped polygon's sheet, mapped extent; key
  sectioned by main ASC order with two-letter order codes as the index.
  Sheet reports (~30 MB, 11 PDFs, no stated licence) are device-fetched
  extras (DocumentButton + Storage row). Review rounds caught: shoreline
  tracing by the extent (now the mapped frame), sheet-edge seams from fill
  antialiasing, boundaries too faint to split same-colour units, the
  unmapped note firing inside frames / mid-search / undismissable, a key
  note that hid colours recurring across sections, a bare-white Outlines
  swatch, and the report icon duplicating Layers' glyph.
- 2026-11-07/08: Plant ID r2 for rare species (pack `plantid@04548a8cd13f`,
  model `final-mpA01-adaptive-r2`). Encoder pilot (notes/encoder_pilot.md):
  DINOv3-L/H+ and Perception Encoder L, alone 7–13 pt worse per species than
  BioCLIP 2.5 and no gain combined once the location prior is on (rare
  classes −3) → BioCLIP stays. Rare species keep their photos by
  construction (`rare_heldout.py`, K = 10: held-out observers' observations
  move into training; every eval set drops them; `V2_NO_MOVE=1` = old sets):
  5,255 photos for 1,226 species; heads retrained on GCP
  (`cloud/hc_retrain.sh`, self-deleting VM). Herbarium sheets via GBIF
  (ALA's image server 504'd on sheets) give photo-less classes rows
  (`sheet_rows.py`: genus-shifted text + ¼ sheet prototype; 23 → 39 % top-1
  on held-out photo-less species, ≈ −0.2 pt on photographed ones): 2,636
  of 3,485 classes. Spend safety: pods/VMs cap themselves (RunPod watchdog
  self-removes; GCP `--max-run-duration` + DELETE); long chains run
  detached (`r2_ship.sh`, `hf_r2.sh`) so a session restart can't stall
  them. One RunPod pod idled 4.5 h after its job (~$5) before that fix.
- 2026-11-05/06: Australia-wide plant ID (TestFlight builds 9–13). One
  model over 22,122 labels on frozen BioCLIP 2.5: two multi-prototype
  heads (balanced softmax + class-balanced sampling, τ-norm), an
  adaptive-bandwidth location prior (iNat + ALA, leak-free for eval), a
  Tasmania-box kNN bank, ladder by training-photo count; trained on 3.9M
  photos (iNat K=1,000 incl. SA/ND, ALA incl. APII, Commons; RunPod for
  embedding). Chosen on a tail-reweighted val; AU-test 85.7 % per species
  (+1.2 vs v2, CI excludes 0), Tasmania level and better calibrated. Long
  ablation trail (heads, imbalance strategies, banks, pruning, encoder
  fine-tune pilot: no-go) in pipeline/plantid/README.md + notes/.
  Offline reference photos (refphotos pack, 18,373 species, Opus-picked).
  Published the heads + prior on Hugging Face (Leo's name, CC BY-NC 4.0):
  leonhard-gruenschloss/bioclip-2.5-vith14-australian-plants. Device
  fixes: model copy into the app container (Core ML cache), Neural
  Engine, release on close; sharper raster maps (per-family tileSize).
- 2026-11-04: Native TestFlight build 3 integration: search, Storage,
  Show on map, detailed areas (per-area PMTiles, background downloads),
  plant ID (BioCLIP 2.5 8-bit "w8" Core ML encoder + linear head ⊕ int8
  kNN bank + location prior, shipped as the `plantid` prefetch pack;
  common name capitalised only as a headline — `CommonName.headline`),
  Acknowledgements screen (MapLibre BSD-2 + its iOS third-party notices,
  BioCLIP 2.5 MIT + citation, Noto Sans OFL 1.1 — generated by
  `build_acknowledgements.py`). CI green (IzzyKit `swift test` + simulator
  `xcodebuild test`). Web hosting retired (Leo): Pages unpublished, R2
  bucket emptied + deleted, relay Worker deleted, their scripts removed;
  `run_pulls.sh` now packages instead of uploading.
- 2026-11-03: Native start (milestone 1, `docs/NATIVE_PLAN.md`). Map
  proof with MapLibre Native 7.0.0 (local vector/PNG/JPEG/MIXED PMTiles,
  overzoom, live LIST above packs, Latin-1 labels, water alpha 207,
  offline packs rejected); XcodeGen project `ios/` with IzzyKit (data
  tables, plant lists, MGA55 — 19 tests over the real bundled data) and an
  app shell (map, sheet/side card, glass controls, layers sheet, grid
  pill, location notice). Repo restructure: the bundled data moved with
  history (`git mv`) from `app/src/generated/` and `app/public/search/`
  into `ios/IzzyMap/Resources/Data/`; glyphs into `Resources/glyphs/`;
  pipeline outputs repointed; `app/`, `probe/`, `pipeline/f2f-proxy/`,
  `make_raster_fixtures.py` and the Pages workflow deleted (Pages, R2 and
  the Worker stayed live until 2026-11-04); new `ci.yml` (IzzyKit `swift test` + simulator
  `xcodebuild test` on the `xcode-27` runner). Plant ID: BioCLIP 2.5 at
  94.7 % top-1; the Safari test was memory-killed on the 16e → native Core
  ML test app (`native/plantid-test`, TestFlight).
- 2026-10-25: Plants section on TASVEG cards — three lists, each entry
  opening a plant sheet built from the Understorey Network Tasmania
  database (1,884 profiles: photos, common name, family, form, height,
  flowers/fruit, habitat, flowering months): B "Named in the description"
  (F2F binomials ∩ UN keys via abbreviations, gender endings, ALA
  synonyms and one split group, absent/contrast mentions dropped; 3,210
  entries over 146/156 codes, median ~22), C1 "Often recorded" (ALA
  records joined to TASVEG, Wilson-lower-bound IndVal, arc-minute
  georeferences out; tallies for 15 sparse codes), C2 "Recorded near
  here" (0.01° grid, 3 × 3 cells). Committed: plants.json + records.json
  (lazy chunks, prefetched on idle) + nearby.bin (precached asset).
  Licence decision (Leo): species lists and short factual descriptors are
  facts; photos © photographers, device-fetched only — online straight
  from UN, offline via the relay's new `/un/` allow-list into OPFS ("Plant
  photos" row, ~152 MB); propagation prose excluded (also scrubbed from
  the descriptors). Two adversarial review rounds. Hard-won: `-layout`
  pdftotext lost ~160 species to interleaved columns, REST `acf` empty
  (HTML scrape), `-rotated`/`-scaled` full copies, `stateProvince:Tasmania`
  includes Macquarie Island, ABSENT survey records, 10 km-generalised
  threatened species, arc-minute herbarium points, point-0.001 rounds,
  relay refusals carry no CORS (readable 404 vs network error) and must
  not follow redirects, lazy chunks purged by an SW update, double tap
  stacking two views, collapsed section so the map stays tappable. 11 new
  Playwright tests.
- 2026-10-03: Relief shading (LIST `HillshadeGrey`, CC BY 3.0 AU) as a
  statewide z0–15 raster pack + detailed-area layer, shown via an "Also
  show" toggle over any base/overlay; grey tiles become translucent-black
  "multiply" bitmaps at render time (`shadeTile`). Google-style terrain
  look; fixed NW light (movable sun judged a gimmick).
- 2026-09-12: Offline search + Hobart Significant Trees overlay. Search:
  five LIST datasets (Nomenclature, Transport Segments, Named Feature
  Extents, Locality areas, Address Points; CC BY 3.0 AU) → two committed
  indexes `app/public/search/gazetteer.json` (2.48 MB raw / 0.87 MB gzip,
  43,576 rows) + `addresses.json` (3.42 MB / 1.22 MB gzip, 13,679 streets ×
  261,176 house numbers), SW-precached app shell (`check-dist.mjs` guards
  them), no library — word-prefix scoring, abbreviations, house numbers /
  units / ranges / number words, distance tie-break; 5th toolbar button,
  full-height panel on phones, pin + pill, Escape chain. Trees: City of
  Hobart register (CC BY 4.0 — new LICENSING.md §1c), 460 points + 34 areas,
  277 refs, bundled 233 KB GeoJSON behind an independent "Also show"
  toggle (`LayerState.trees`), per-tree card (botanical/common name,
  address, count, register note, accuracy) + council data sheet fetched
  from www.arcgis.com into OPFS on tap, optional 446 MB bulk row; the new
  multi-file job registry gives the F2F row Cancel/Resume too. Pipeline
  enrichment from the council register PDF (glyph-shift decode for
  2012-era sheets) — 275/277 common names, 277/277 addresses. Adversarial
  review rounds — highlights: Safari clears `type=search` on Escape and
  fires a late `input`; only www.arcgis.com sends CORS on the 302 and its
  preflight lacks Range; captive-portal HTML stored as a "PDF" (%PDF magic
  check); version-mismatch re-fetching 6 MB per keystroke; iOS keyboard
  needs a synchronous focus(); WFS [lat, lon] axis flip; register vs
  service botanical-name conflicts (D7, H2) and A1's mis-tagged points;
  detached tree-card button after a second tap. 37 Playwright tests in
  app.spec.ts (Chromium; wide-layout subset on webkit-ipad).
- 2026-09-10 (evening): detailed-area downloads in the app (frame an area,
  pick layers + z16–18, device fetches from LIST into OPFS part files);
  sources now run to native max zoom with parent fallback above z15.
- 2026-09-10: Aerial photos (statewide compilation + seven seasons behind an
  "up to season" slider), Tasmap paper-scan base map, Layers sheet (base /
  overlay / strength incl. Outlines-only) replacing the cycling button,
  iPad support (side-card layout ≥ 700 px, Escape, hover, GPS-failure
  pill, `webkit-ipad` Playwright project). Licence re-analysis: NC-ND
  verbatim collections are fine, the export flag is not a licence term
  (docs/LICENSING.md rewritten). Pipeline generalised: `packs.json` +
  `build_raster.py` (licence guard, byte-identical blank sentinels,
  top-down pruning, `--measure`, `--fresh`), `run_pulls.sh`. Measured ~70
  tiles/s (55 with urllib, 190–375 with keep-alive); season packs 210 MB
  (2020–21) to 995 MB (2023–24) — edge tiles are big PNGs; aerial
  compilation 1.93 GB (223k tiles), Tasmap 3.24 GB; R2 now holds 13
  archives, 11.1 GB. maplibre-gl 5.24 → 6.4.1 (ESM-only; worker wiring +
  build guard, see gotchas). 2025–26 season is INCOMPLETE —
  refresh path documented above. Manifest gained `built`/`note`; the
  downloads panel offers Update when the server archive differs.
- 2026-08-29: repo created; plan approved; Phase 0 (setup) in progress.
- 2026-08-29 (night): pipeline + app MVP + design pass + tests + CI + R2/
  Worker infra done; tasveg.pmtiles (360 MB) on R2; statewide topo fetch +
  adversarial review round in flight. Xcode + iOS 26.5 simulator installed
  (Leo has no iPhone — simulator is the iOS test bed, partner's phone the
  target).
- 2026-08-30 (midday): Pre-1750 vegetation overlay shipped (NVIS V7.0 MVS,
  19 MB pmtiles, 4th switcher mode). FOUR adversarial review rounds (~40
  findings) — highlights: Victorian coast leaked into the crop (Albers
  envelope bulge), tussock grasslands mis-grouped as Heathlands by
  Tasmania's own MVG cells (fixed via national-raster vote), coarse-band
  coastline dilation (+8% fake land -> land-fraction mask), pmtiles caching
  a REJECTED header promise (online re-kick needs a fresh instance), R2
  manifest clobber/stale-merge, LICENSING.md 4th regime, 0 km² rounding.
  Declined: descriptor-table refactor (hand-curated overlay wiring is a
  deliberate repo decision), per-source error tracking (offline-first
  product; streaming is a bonus path). 23 tests green.
- 2026-08-30 (early): both archives live on R2 (topo_tas 2.04 GB z0-15 incl.
  Bass Strait islands, tasveg 360 MB); TWO adversarial review rounds (~40
  findings) fixed — highlights: SW precache missed the pdf.js worker,
  half-opaque-blue "blank" tile, downloads state machine, chunked resumable
  download redesign, F2F proxy made non-caching, GHC/NBA page anchors, R2
  CORS never actually applied. 15 Playwright tests green. Remaining known
  minors: no drag-to-dismiss on sheets (handle is decorative), F2F size
  hardcoded 37 MB, veg-state apply skipped if style mid-load (self-heals),
  px-fixed chrome text (no Dynamic Type).
