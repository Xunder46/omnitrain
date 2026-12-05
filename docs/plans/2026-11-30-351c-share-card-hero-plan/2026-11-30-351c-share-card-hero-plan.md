# Plan 351c — the readout share card gets a hero figure, a centred header and the themed logo

> Status: built, verified, uncommitted (lead built it directly, no crew), 2026-11-30. Owner device check open. Series: `docs/plans/2026-11-29-351-session-share-card-plan/2026-11-29-351-session-share-card-plan.md`.
> Binding conventions: docs/global_conventions.md. Phone track only (`lib/`); no model, repository or schema change.

## Goal

Owner saw card A on a phone (2026-11-30) and found it too plain to post: half the card empty, nothing
stands out. Owner picked the hybrid of two mock-ups: V1's structure (hero, small figures, ruled rows)
with V2's centred top half and accent bar. Same data, same colours (theme tokens only).

## Ledger (owner decisions in chat 2026-11-30)

- D-35301 Layout (360 x 450, unchanged size): a 6 px `primary` bar at the top; title and date line centred;
  one hero figure centred, big, in `primary`, with its label under it (`textMuted`, letter-spaced);
  the other figures (at most two) side by side below, centred, value `textDominant`, label `textMuted`;
  the exercise rows unchanged (name over its logged work, ruled by dividers), left-aligned; a footer with
  the themed logo and `OmniTrain`, centred.
- D-35302 Same figures as before (at most three, same order and spare-slot rules, `S-35110..S-35155`
  unchanged). The hero is ONE of those figures, chosen by the session's preferred group:
  strength -> `VOLUME`, else the count (`SETS`); cardio -> `DISTANCE`, else `TIME`, else the count;
  rounds -> the count; isometric -> `HOLD TIME`; no group -> `TIME`. If the wanted figure is not in the
  list the first figure is the hero; with no figures there is no hero.
- D-35303 The footer logo follows the theme exactly as `HomeLogoButton` does: the artwork untouched on
  Abyssal Neon, otherwise tinted to the theme's `primary` (`ColorFiltered`, `srcATop`).
- D-35304 The New best card (351b) is NOT changed in this plan; its footer stays text-only.
- D-35305 The hero value is one string (`0.50 mi`, `3700 lbs`, `12m 0s`), scaled down to fit one line.

## Scenarios (fail without the change)

- S-35160 content: the hero index per group (lifting with volume -> VOLUME; lifting, volume 0 -> SETS;
  cardio with distance -> DISTANCE; cardio without -> TIME; cardio rolling without distance -> count;
  sports -> count; isometric -> HOLD TIME; free training timed only -> TIME). Fixtures: the S-35110..S-35121 inputs.
- S-35161 card: the hero value is `primary` and the biggest text; the two other values are `textDominant`;
  labels `textMuted`; title and date centred; a `primary` bar of height 6 at the top; on all six themes.
- S-35162 card: the footer has the logo image and `OmniTrain`, centred; the logo is tinted to `primary` on
  every theme but Abyssal Neon and untinted on it.
- S-35163 card: worst-case content (4 rows of 12 sets, 62-char names, `+3 more`, long hero `99999.9 lbs`)
  fits without overflow on every theme, at text scale 2.0 (the card ignores it).
- S-35164 sheet/summary: the shared PNG is still 1080 x 1350 (existing S-35144) and the sheet still fits 280 x 653.

## Phases and Predicted Files (one phase, lead builds)

`lib/core/utils/share_card_content.dart` (hero index), `lib/widgets/share/session_share_card.dart` (layout),
tests `test/share_card_content_test.dart`, `test/session_share_card_test.dart`, docs `docs/session_summary.md`,
`docs/widget_catalog/session_widgets.md`. Done: the share suites, analyze at baseline 174, standards checks.

## Evidence (2026-11-30)

- Built: hero index in the content builder; new card layout with accent bar, centred header, hero + small figures, themed logo footer.
- Tests: S-35160 (7 content tests), S-35161, S-35162, S-35163 added; S-35130 and the two PNG pixel checks (S-35144, S-35232) updated for the accent bar (top-left pixel is now `primary`; a new body pixel proves the surface).
- Observed: share suites + docs, standards and palette contract tests `+148 All tests passed`; `flutter analyze` 174 = baseline.
- Mutation pass: 12 of 12 mutants killed (hero rule x5, bar colour, logo tint, stat colour, hero size, title alignment, footer alignment, hero label).
- Rendered the real card to PNG in 4 themes (walk, lift, worst case): no overflow, logo tints as designed.
- Not verified: real phone look, the other two themes, Roboto stands in for the app font in the renders.
- Open: the New best card's footer is still text-only (D-35304); the series index still says 351b only.
