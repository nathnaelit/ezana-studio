# Ezana Labs Studio

Private team workspace for Ezana Solutions LLC, served at https://studio.ezanalabs.com.

This repository holds **code only**. All work data (people, recordings, translations, checks) lives in the
"Ezana Labs Studio" Supabase project behind row-level security; invited members see only their own work.
The publishable key in index.html is safe to be public: every table and storage bucket is protected by RLS
(schema.sql).

## Contributor isolation test
`tests/isolation_test.sql` — paste into the Supabase SQL editor and Run (confirm the "destructive" prompt; every row is rolled back).
The result appears as an error message listing PASS/FAIL lines. Last run 2026-12-29: 26 passed, 0 failed.
Rerun after any change to `schema.sql`, `orders.sql` or storage policies.

## Quality and anti-AI checks (schema section 11)

- Pasting into answer boxes is blocked, and typing time and key presses are saved with each answer.
- The Review screen shows ⚠ warnings (paste attempts, little typing, very fast, machine-translation match, trap or known-answer result). It has a **🚩 AI** reject button, a *Flagged by checks* filter and a *Random spot-check (5%)* view. **Accept all** skips flagged items.
- Contributors cannot change their own `flags` or `reviewed_at` (trigger `guard_review_fields`), cannot see the `gold` table, and cannot clear themselves for datasets (`members.export_ok`). All of this is covered by `tests/isolation_test.sql` (29 checks).
- The Mac's nightly `studio_sync.py mtcheck` fills in the machine-translation and known-answer flags. Export takes only cleared people's unflagged, accepted work. See `engine/studio/README.md` on the Mac.

## Pay levels (2026-12-30)

- **Starter (level 1)** for everyone new. **Level 2** after 200 accepted translations with 90%+ accepted; **Level 3** after 1,000 with 95%+. The Team page shows each person's count and a *ready for…* tag; you move them up with the *Pay level* menu. Members can't change their own level.
- Birr rates per accepted unit: translate 12 / 15 / 18; check and pair 4 / 5 / 6; reading 1 per sentence (300 birr per 300-sentence set) at every level. Rates live in the `rates` table (`etb`, `etb_l2`, `etb_l3`; `usd_l2`/`usd_l3` empty = same as level 1).
- **Checkers must be Level 2 or higher** (the database refuses the checker role below that).
- **Nobody checks their own translation:** when you build a check or pair set from translations, put the translator's code in each item as `"by_code":"E-007"`. The database then refuses a check answer from that person. Give one person at most 3 reading sets.
- Contributors see their level and their progress to the next one on the *My pay* card.
