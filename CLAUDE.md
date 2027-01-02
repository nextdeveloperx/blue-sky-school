# CLAUDE.md

Guidance for Claude Code (or any agent) working in this repository.

## What this project is

Blue Sky School's public marketing site plus a School Management System
(SMS): admin dashboards for principal/accountant/teacher at `/admin/*`, a
parent-facing "Family Dashboard" at `/portal/*`, and a unified `/login`.
Backend is Supabase (Postgres + Auth + Row Level Security). See `README.md`
for the user-facing structure.

## Hard rules — read before touching the database

- **This project's Supabase project is a live production instance with a
  real principal account**, not a disposable dev sandbox. Treat every
  migration and every direct SQL call accordingly.
- **Never apply a migration to production without the user's explicit
  go-ahead.** Write new migrations as new files in `supabase/migrations/`
  with a comment block explaining what they do and how to roll them back,
  and leave them unapplied until told otherwise.
- **Never run a destructive or write query directly against production**
  during testing. The established safe pattern in this repo: wrap test SQL
  in `BEGIN; ... ROLLBACK;`, impersonate a user with
  `set_config('request.jwt.claim.sub', '<uuid>', true); set_config('role', 'authenticated', true);`,
  and log intermediate results into a `create temp table test_log (...)`
  (the SQL execution tool only returns the *last* statement's result set).
  **Always include the `ROLLBACK;` explicitly** — do not rely on an
  unclosed transaction being rolled back implicitly when the connection
  closes; verify it's clean with a row-count check afterward regardless.
- Financial, academic-integrity, and role-management writes go through
  **security-definer RPCs**, never raw table inserts from the client, even
  when RLS would technically allow it. Follow this pattern for new features.
- A fresh `CREATE FUNCTION` gets default PUBLIC-visible grants in Postgres.
  Every new function must end with
  `revoke execute ... from public, anon; grant execute ... to authenticated;`
  — revoking from `anon` alone is **not** sufficient (`anon` inherits
  through `PUBLIC`).
- `CREATE OR REPLACE FUNCTION` cannot change a parameter list — adding or
  removing a parameter silently creates a second overload instead of
  replacing the function. Use `DROP FUNCTION` (exact old signature) then
  `CREATE FUNCTION`, and re-apply the revoke/grant pair, since a dropped +
  recreated function does not inherit the old one's privileges.
- A deactivated account gets no school data: policies that test ownership
  (`profile_id = auth.uid()`) must also call `is_account_active()`, and
  `current_staff_id()` returns null for it (migration 37).
- `revoke update (column)` does nothing while the role holds table-wide
  `UPDATE`. Revoke on the table, then grant the allowed columns (migration
  36). A new editable column on `profiles` needs its own grant.
- `auth_has_role()` and `is_verified_parent_of()` are the two central
  trust-boundary helpers — nearly every RLS policy in the schema calls one
  of them. Both also now check `profiles.is_active`. If you need to change
  what "has access" means system-wide, change these two functions, not each
  individual policy.
- Supabase grants `SELECT` on every new `public` table to `anon`/
  `authenticated` by default. If a table needs an RLS policy that calls a
  function already revoked from `anon` (like the two helpers above), an
  anon `SELECT` attempt fails with a *permission-denied-for-function* error
  rather than silently returning zero rows — functionally equivalent (no
  data leaks either way) but worth knowing when writing tests, and worth
  adding an explicit `revoke all on table ... from anon;` anyway so the
  boundary is declared in the table's own migration rather than depending
  on this incidental interaction (see migration 30).
- `admission_enquiries` is the first (and so far only) table with a
  function granted to `anon` at all (`submit_admission_enquiry`) — every
  other RPC in this schema is authenticated-only. If you add another
  genuinely-public write path, follow that migration's pattern: no RLS
  write policy for anyone, full validation + rate limiting inside the
  function itself, and nothing in its signature that could ever set a
  staff-only column.
- **`20261019_27_refund_concurrency_guard.sql` must never be applied.** The
  principal decided refunds are not a feature of this system at all (the
  refund UI/RPC-call has been removed from the frontend). Migrations are
  append-only history, so this already-committed file is intentionally
  left in place rather than deleted or rewritten — deleting a committed
  migration breaks the ability to reconstruct what the repo looked like at
  any past commit, and silently renumbering/skipping files risks a future
  migration runner applying the wrong set. The refunds/refund_allocations
  tables and the issue_refund RPC from migration 12 remain in production
  (a prior, already-applied migration) — this rule only blocks migration 27
  specifically, which would have added a concurrency guard to a feature
  that's no longer in use. If refunds are ever revived, re-evaluate 27 on
  its own merits rather than reflexively applying it.

## Roles and auth model

- Five roles: `principal`, `accountant`, `teacher`, `parent`, `student` —
  enforced by a `CHECK` constraint on `user_roles.role` (migration 35).
- The `student` role grants **no** table access: no RLS policy names it, and
  none should. A student reads data only through `get_my_student_record()`,
  which returns their own record once the principal has linked the login in
  `student_accounts` (`link_student_account`, Staff & Roles).
- Granting `teacher` by any path creates the `staff` record if there is none
  (trigger, migration 38). Revoking the role keeps it and any assignments, so
  a policy that grants teacher access must match them against
  `current_teacher_staff_id()`, not `current_staff_id()` (migration 39).
- Students are admitted through `admit_student()` (migration 40). Teachers may
  admit only into `admissible_section_ids()`; they have no insert policy on
  `students` and none should be added.
- Teachers change a student's date of birth only through `set_student_dob()`
  (migration 42), limited to `admissible_section_ids()`.
- A class teacher reads and enters marks for every subject of their own section
  (migration 41); a subject assignment gives that one section + subject only.
- A new signup is granted a role by the `handle_new_user` trigger:
  1. `/register` (parent self-signup) — hardcoded `signup_source: "portal"`,
     grants `parent`.
  2. A principal-created `staff_invitations` row grants `teacher`/`accountant`
     with a principal-chosen designation. Never trust client-supplied metadata
     for this — the trigger reads only the invitation row.
  3. Anything else gets `student`, the default. Accounts created before
     migration 35 with no role still have none.
- `assign_role` / `revoke_role` (principal-only RPCs; granting any other role
  replaces `student`) are the only way
  `user_roles` is ever written outside of the signup trigger above — there is no
  insert/update/delete RLS policy on `user_roles` at all, by design.
- `/login` is the one public entry point. `/admin/login` and `/portal/login`
  still exist only as redirects to `/login`, for old links.

## Conventions

- Money is integer minor units (paise) everywhere — see
  `src/lib/finance/money.ts`. Never introduce a float dollars/rupees field.
- Tables that are financial or audit-sensitive ledgers (`payments`,
  `refunds`, `salary_adjustments`, `parent_student_links`, ...) are
  append-only or correction-only — a "fix" is a new row or a status
  transition, never a delete or an in-place overwrite of history.
- `src/lib/supabase/types.ts` is hand-maintained, not generated — if you add
  or change a table/RPC signature in a migration, update this file in the
  same change, matching the existing style exactly.
- CSV export (`src/lib/export/csv.ts`) must keep neutralizing
  formula-injection trigger characters (`=+-@`, including after leading
  whitespace) — see the comments there before touching it.

## Before reporting a task done

Discover the actual npm scripts rather than assuming names (`npm run lint`,
`npm test -- --run`, `npx tsc --noEmit -p tsconfig.app.json`, `npm run
build`). A passing build does not mean a feature is secure or correct —
state explicitly which claims are verified (tested, read in the actual RLS
policy) versus assumed.
