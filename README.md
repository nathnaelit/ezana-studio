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
