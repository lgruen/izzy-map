# Plant log — design (2026-12-26)

Izzy wants to come back to earlier identifications, review them and learn
more. Leo asked for time, place, image and result at least, reusing the
pins' storage and sync, and for options with mock-ups before building.

## Izzy's choices (options sheet, 2026-12-26)

| Question | Chosen | Declined |
|---|---|---|
| What is kept? | only what she saves | everything, automatically |
| The log opens with | a diary, day by day | a photo wall; one entry per plant |
| On the map | a mark of its own | as ordinary pins; only when asked |
| Sorting | tags | projects; both |
| The plant's page | as drawn; then, from three layouts, **a specimen label** | the first page; one with a larger map |

Tags instead of projects left the mark without a colour: the mock-up used
the project's. It is an **ink square with a white leaf** — pins are round
and coloured, so shape and tone both tell them apart, and no new hue joins
the map's data colours. Selected: larger, in the selection's red frame.

## What it does

- **Identify** → "Keep in my plant log" under the answer (also under a
  genus or "Not sure"). Identify's first screen lists the last two plants
  and "See all"; Layers ▸ Plant log opens the whole log.
- **Diary**: a section per day with the day's locality when its plants
  agree; search over names, places, notes and tags; tag chips narrow it.
- **Page**: laid out like a pressed plant on its sheet. Her photo, and over
  its foot a ruled, square-cornered label: name, how often she logged it,
  the TASVEG community mapped there, place and how the position is known,
  date, who named it ("IzzyMap, 97 % sure" / "You and IzzyMap" / "You.
  IzzyMap said …"), and a small map of the vegetation round the spot (tap:
  the big map; without a place, "Set place"). Under it "Yes, that's it /
  Something else", About this plant, note, tags, the other matches as they
  were offered. Move and Delete are in the … menu.
- **Map**: marks (Layers ▸ Also show ▸ Plant log), a card, Move / Set on the
  map by one tap.
- **Recently deleted**: 30 days, as for pins.

## Rules

- Place = where the photo was taken. The file's position, or the device's
  fix (≤ 500 m, within two minutes of the shutter) for a photo taken in
  Identify. Otherwise unknown: said, and
  she can set it. Never "where you are now" for a library photo.
- Move and Set have Undo: a stray tap must not cost a GPS position.
- One entry per photo: framed and identified again, it updates its entry
  (note, tags, place and a name she gave or confirmed stay).
- A position rougher than 50 m says the community may be the one next door.
- Date = the photo's; without one the entry says when it was logged.
- IzzyMap's answer, share and matches are stored as given, with the model's
  id, and never recomputed.
- The community is looked up when shown (it speaks for the TASVEG on the
  device), not stored. Place names are stored at saving.

## Records

`LoggedPlant` → `LoggedPhoto` (the framed square, 400 px JPEG) →
`LoggedOriginal` (the whole photo, external storage). CloudKit's rules as in
PINS_PLAN §3. Own entities rather than fields on the pin records, so that
the deployed schema is untouched while the log is switched off.

## Before it reached TestFlight (all done 2026-12-26)

1. The CloudKit schema step (CLAUDE.md, "CloudKit schema change"): a DEBUG
   device build with `-pinsCreateSchema YES`; expect LoggedPlant,
   LoggedPhoto and LoggedOriginal in the "model:" line. *Done 2026-12-26 on
   the Mac (Development environment).*
2. Leo: CloudKit Console → Deploy Schema Changes to Production.
3. `Features.plantLog = true` for every build.

## Not in it

Exporting the log; tags on pins; projects for plants; filing earlier
identifications (they were never kept — an old photo can be identified
again and keeps its date and place).
