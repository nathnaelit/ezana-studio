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
