# Plan 335 evidence

Observed 2026-11-28 on the Mac.

- **Production** (`crew-builder-watch` from exact text, 7 min): `wear_app.dart` (catch-up on the edge to reachable, Sync asks for everything, the link line outranks the no-answer line, a `link_problem` log note), `wear_watch_transport.dart` (`isLinkUnavailable` from `supported: false`, a link change redraws), `watch_phone_status.dart` (the Apple sentence), `watch_sync_orchestrator.dart` (the Syncing window opens only for a sync that asks for everything).
- **Decision stated, not asked:** the plan said the link problem blocks starting from the phone's routine; Apple only draws the sentence (`ContentView.swift` 139-141), so the port draws it only.
- **Tests (lead):** new `test/wear_connection_parity_test.dart` (13 tests, S-33501..S-33506) and a transport group `S-33504` in `test/wear_watch_transport_test.dart`. No existing test needed adapting.
- **Full suite:** +10154 ~4 all passed after the review fix; analyze 174 (baseline), 0 errors.
- **Mutation pass (lead, `mutate_335.py`):** 12 mutants; 10 killed first time; U09 (a state event ignoring `supported`) and U10 (a link change alone not redrawing) survived and were killed by the transport tests; U12 (any notify catches up) added after the review and killed.
- **Review:** `...plan.review.md`: APPROVE, 0 blockers, 0 majors, 1 minor (a link-problem change alone with the phone in reach also caught up): fixed by gating the catch-up on the edge to reachable, with its own test.
- **Not proven here:** how a real Wear radio reports the phone coming and going (owner checks 51 and 52).
