# Plan 351d — the readout card grows to fit more exercises; the New best card takes the same look

> Status: built, verified, uncommitted (lead built it directly, no crew), 2026-11-30, on top of the uncommitted 351c. Owner device check open. Series: `docs/plans/2026-11-29-351-session-share-card-plan/2026-11-29-351-session-share-card-plan.md`.
> Phone track only (`lib/`). No model, repository or schema change.

## Goal

Owner (2026-11-30, after seeing 351c on a phone): a taller card could hold more exercises, so the height
should be dynamic; and the New best card must at least look like the readout card.

## Ledger

- D-35401 The readout card keeps 360 x 450 (1080 x 1350) up to four exercise rows. Each further row makes
  the card 43 logical px taller (the slot of one row: 38 for its two lines + 5 for its rule), up to eight
  rows: 360 x 622, still inside a 9:16 story shape. A session with more than eight exercises shows eight and
  `+N more`. The width never changes. (Owner chose "dynamic height"; the 9:16 ceiling and the eight rows
  are my defaults: owner to confirm. Feed posts crop anything taller than 4:5; a story or a message does not.)
- D-35402 The New best card stays 360 x 450 (it has no exercise rows) and takes the readout card's look from
  the same shared pieces: the accent bar, the centred title and date, the small figures (label over value,
  no outline boxes), and the footer with the themed logo. New file `lib/widgets/share/share_card_parts.dart`.
- D-35403 The sheet's preview follows each card's own ratio; switching cards may change the preview height.

## Scenarios (fail without the change)

- S-35401 card height: 0, 4 rows -> 450; 5 -> 493; 6 -> 536; 8 -> 622 (`SessionShareCard.heightFor`),
  and the rendered card has exactly that size.
- S-35402 content: nine exercises give eight rows and `+1 more`; eight give eight rows and no more-line.
- S-35403 eight rows with 62-char names and 12-set item lines fit without overflow on every theme (worst case).
- S-35404 captured PNG of a six-exercise session is 1080 x 1608.
- S-35405 New best card: accent bar, centred header, small figures with no outline box, footer with the logo
  (themed as the readout card's), on every theme.
- S-35406 the sheet's preview ratio follows the card on show (A at 6 rows, B).

## Predicted Files

`lib/widgets/share/share_card_parts.dart` (new), `lib/widgets/share/session_share_card.dart`,
`lib/widgets/share/session_new_best_card.dart`, `lib/widgets/share/session_share_sheet.dart`,
`lib/core/utils/share_card_content.dart` (row cap), tests `test/session_share_card_test.dart`,
`test/session_new_best_card_test.dart`, `test/share_card_content_test.dart`,
`test/session_summary_share_test.dart`, docs `docs/session_summary.md`, `docs/widget_catalog/session_widgets.md`.

## Evidence (2026-11-30)

- Built: `share_card_parts.dart` (accent bar, header, small figures, footer with logo) used by both cards; card A height = base + one 43-slot per row past four, rows capped at eight; sheet preview ratio per card; New best card restyled.
- Tests added: S-35401, S-35403, S-35404, S-35405, S-35406 (new file `test/session_share_sheet_height_test.dart`); S-35124 rewritten for the cap of eight; S-35232 pixel expectations updated (B now also starts with the accent bar).
- Observed: share suites + docs, standards and palette contract tests `+153 All tests passed`; `flutter analyze` 174 = baseline.
- Mutation pass: 12 of 12 killed (two sheet-ratio mutants survived the first S-35406 and were killed after it measured the preview box, not the scaled card).
- Rendered the real cards to PNG (6 rows, 8 worst-case rows, New best in two themes): no overflow.
- Not verified: the phone look; the sheet at 280 x 653 with an 8-row card (S-35147 still covers the 3-row card); Roboto stands in for the app font in the renders.
- Defaults to confirm (owner): the cap of eight rows and the 9:16 ceiling; feeds crop above 4:5.
