# EliteStocks Phase 1 migration and verification runbook

## Scope and current status

This package contains five complete migrations for the existing EliteStocks Supabase project. It is designed for manual application in dependency order. It does not create a second Supabase project or Vercel deployment.

The migrations have been applied only to a disposable local PostgreSQL test cluster. No production database, Auth account, financial record, or deployment has been accessed or changed. Production application of the SQL, live account tests, and production verification remain outstanding. Do not call Phase 1 production-complete until the manual steps and acceptance checks below pass.

The five SQL files are each below the 64,000-character limit:

| Order | Migration                                                                                                                                    | Characters | Purpose                                                                                                                                               |
| ----- | -------------------------------------------------------------------------------------------------------------------------------------------- | ---------: | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
| 1     | [`20261208150000_authenticated_investment_configuration.sql`](supabase/migrations/20261208150000_authenticated_investment_configuration.sql) |      1,093 | Authenticated configuration getter used by the current app.                                                                                           |
| 2     | [`20261208160000_harden_workspace_access_identity.sql`](supabase/migrations/20261208160000_harden_workspace_access_identity.sql)             |      1,744 | Prevents authenticated callers from checking access as another identity.                                                                              |
| 3     | [`20261209090000_phase1_workspace_control.sql`](supabase/migrations/20261209090000_phase1_workspace_control.sql)                             |     28,916 | Platform super-admins, workspace roles, WS-000 protection, administration RPCs, registration claims, Auth bootstrap, and the settlement cutover gate. |
| 4     | [`20261209100000_phase1_workspace_finance.sql`](supabase/migrations/20261209100000_phase1_workspace_finance.sql)                             |     52,231 | Per-workspace financial configuration and tenant-aware financial RPCs, RLS, data backfill, and settlement replacement.                                |
| 5     | [`20261209110000_phase1_workspace_support.sql`](supabase/migrations/20261209110000_phase1_workspace_support.sql)                             |     13,256 | Tenant-scoped support conversations, messages, policies, and attachment access.                                                                       |

The full package, including read-only diagnostics and this guide, is available as [`elitestocks-phase1-sql-package.zip`](/home/ubuntu/elitestocks-phase1-sql-package.zip). The SQL files are also individually available at the links above.

## Preconditions and migration assumptions

Run this only against the owner-confirmed project `https://itpqcpztlxboetngiewm.supabase.co` (project reference `itpqcpztlxboetngiewm`). Check the project URL in the Supabase dashboard before opening SQL Editor. Stop if the dashboard is showing a different project.

These migrations assume the existing EliteStocks schema and the earlier workspace/finance foundation are already installed and compatible. The repository baseline includes the in-app support tables, investment engine, financial security hardening, workspace foundation, workspace-function privileges, remaining tenant columns, SECURITY DEFINER privilege repair, and Phase 1 Auth/profile/wallet completion. Relevant migration files include `20260905013000_in_app_support.sql`, `20261112190000_investment_engine.sql`, `20261119210000_auth_financial_security_hardening.sql`, `20261123230000_phase1_workspace_foundation.sql`, `20261124031000_phase1_workspace_function_privileges.sql`, `20261124032000_phase1_remaining_user_tables.sql`, `20261124044500_phase2_security_definer_privilege_repair.sql`, and `20261125010000_phase1_completion.sql`.

Do not rerun an old migration merely because its file appears in the repository. SQL Editor execution may not update Supabase migration history. Verify the actual schema, functions, triggers, grants, and prior migration records. Stop if the preflight output does not match the required foundation; do not try to repair drift by improvising SQL.

The package expects a permanent active workspace with ID `00000000-0000-0000-0000-000000000001` and slug `elitestocks-primary`. It also expects at least one existing `public.user_roles` row with `role = 'admin'`. Those existing global-admin identities become platform super-admins. Confirm every identity returned by preflight is intended before continuing. No new person is elevated by this migration.

The finance migration expects the existing wallet primary key to be `(user_id, asset)` or already migrated to `(workspace_id, user_id, asset)`. It expects every finance and support table, referenced enum, constraint, index, and function to match the repository's prerequisite migrations. It expects `auth.role()` to be available. The configuration getter must be compatible with `get_investment_configuration() RETURNS jsonb`; PostgreSQL cannot replace a same-signature function with a different return type. The workspace access helper must use the expected two-UUID signature. Review all overloads, owners, function ACLs, table grants, columns, constraints, and RLS state in the preflight before continuing.

Existing financial and support rows must already have their intended workspace assignment. The package does not infer or move financial records between workspaces. The finance migration aborts if any wallet, transaction, investment, copy trade, trader, audit, or performance row has a NULL or nonexistent workspace. Support messages must match the workspace of their parent conversation. RLS is enabled by the package on workspace, finance, and support tables, but unexpected existing policies can remain permissive because PostgreSQL ORs permissive policies together. Stop if you find any policy or explicit function/table grant not accounted for by the checked-in migration history. Pay particular attention to public/anonymous policies and policies that could read or write objects in the `support-attachments` bucket. Stop if FORCE ROW LEVEL SECURITY could block a SECURITY DEFINER function owner.

## Before running SQL

1. Schedule a maintenance window on the existing `https://elitestocks.vercel.app` deployment. Prevent customer financial writes and support activity during the database cutover and compatible application rollout. Keep the current deployment configuration and project identity; do not create a duplicate deployment.
2. Pause the external settlement scheduler or job runner that invokes `engine_process_jobs()`. The control migration deliberately revokes `service_role` execution of the legacy global settlement function. The finance migration installs the workspace-aware replacement and grants execution back. Keep the scheduler paused until migration 4 commits and postflight checks pass. A database grant is not a substitute for pausing any separate scheduler that may call with another database role.
3. Create and verify a recoverable backup using the project's configured Supabase backup/PITR procedure. Record the backup time and recovery contact. Do not start without an acceptable restore point.
4. Open the read-only [`workspace-migration-preflight.sql`](supabase/diagnostics/workspace-migration-preflight.sql) in the SQL Editor for the confirmed project. Run it before applying any package migration. Save its complete output, including exact baseline counts/totals and the global-admin identity list.
5. Confirm the prerequisite schema and functions exist and match the checked-in application contract. Confirm the reserved WS-000 row is active, its exact identity is expected, and each global admin listed is intended. Compare financial row counts and totals, support row counts, existing triggers, RLS policies, table grants, function owners/overloads/ACLs, and `auth.role()` availability. Stop on missing relations, mismatched identifiers, any NULL or invalid financial workspace key, unexpected global admins or privileges, extra policies that could widen access, an incompatible function return type, or any other schema drift.

The preflight is read-only. Its row estimates from PostgreSQL statistics are not exact totals; use the exact `count(*)` and `sum(...)` baseline results later in the output for comparisons. Do not treat a missing migration-history row alone as proof that the SQL was never run if the project has received manual SQL Editor changes. Compare the catalog objects as well.

## Exact execution order

Run one complete file at a time in the Supabase SQL Editor for the confirmed project. Paste or upload the entire file without editing it. Wait for a successful completion/`COMMIT` before starting the next file. Do not execute these files concurrently or reorder them.

1. `supabase/migrations/20261208150000_authenticated_investment_configuration.sql`
2. `supabase/migrations/20261208160000_harden_workspace_access_identity.sql`
3. `supabase/migrations/20261209090000_phase1_workspace_control.sql`
4. `supabase/migrations/20261209100000_phase1_workspace_finance.sql`
5. `supabase/migrations/20261209110000_phase1_workspace_support.sql`

The third and fourth migrations are a controlled cutover. Migration 3 commits with the legacy settlement execution grant revoked. Migration 4 replaces the global settlement behavior with workspace-qualified settlement and restores service-role execution only after installing the new implementation. Do not resume the scheduler between these two migrations. If migration 4 does not commit, leave the scheduler paused and the application in maintenance while investigating. Do not manually restore the old grant or edit balances.

Each file is complete and has its own explicit transaction boundary. Migrations 3–5 also set local lock and statement timeouts. Do not remove the transaction wrappers or split statements across SQL Editor submissions.

Keep a manual execution log containing the exact project reference, filename, start/end time, SQL Editor result, and any displayed error. Manual execution may not add the migration version to Supabase's migration-history table, so this log is important. Do not insert a row into the internal migration-history table by hand.

## Verification after migrations

Run the read-only [`workspace-post-migration-verification.sql`](supabase/diagnostics/workspace-post-migration-verification.sql) only after all five migrations report success. It queries the catalog, workspace invariants, role/member counts, exact financial data totals, tenant keys, support isolation, policies, indexes, function definitions, and expected grants.

Compare its exact financial counts and totals with the saved preflight output. With the stated maintenance window, unexpected changes to wallet totals, transaction counts/totals, investment principals, copy-trade principals, audit counts, or performance profits must be investigated before resuming writes. Do not change stored balances to make totals match.

Review the verification results and confirm at minimum:

- WS-000 exists under the reserved UUID and slug, remains active, and has its protection trigger.
- Every active workspace has financial settings, engine configuration, and an unrevoked, usable registration link.
- No legacy global admin lacks a platform super-admin row, and no super-admin refers to a missing Auth identity.
- Financial `workspace_id` columns contain no nulls and have no tenant defaults. Financial row totals match the preflight baseline.
- No finance row references a missing workspace. RLS is enabled on workspace, finance, and support tables; authenticated callers cannot directly insert or read support rows.
- Support message/conversation workspace mismatches are zero; the composite workspace foreign key and active-conversation unique index exist.
- Authenticated users can execute tenant-aware financial RPCs, cannot execute the legacy global financial write RPCs, and cannot read super-admin or raw registration-token tables. They can create workspaces only through the authenticated RPC. Anonymous users cannot call the investment configuration getter, `is_admin`, or `create_workspace`; anonymous users can resolve a registration link, while registration claims require authenticated execution.
- The service-role settlement function privilege is present only after the workspace-aware finance migration succeeds.

The verification query reports values; it does not make every possible live-data anomaly an automatic SQL exception. Treat any failed condition or unexpected count as a stop condition. Preserve the output with the migration execution log.

## Application smoke tests after the compatible code is deployed

SQL success alone does not verify the live application. Roll out the repository changes to the existing Vercel project and confirm its public client configuration still points to the confirmed Supabase project. Keep the deployment in maintenance until the production checks below pass.

Use a dedicated isolated test workspace and test accounts. Do not test by altering, deleting, or fabricating balances for genuine customers.

- Sign in with an existing customer account. Confirm the same Auth identity, profile, WS-000 membership, wallet rows, balance display, and financial history remain intact. Compare balances/history to the preserved pre-migration record; do not write to this account.
- Sign in with an existing approved global administrator account. Confirm platform-wide workspace listing, create a dedicated test workspace, appoint/revoke workspace-admin access, and retrieve/rotate its registration link. Verify WS-000 cannot be disabled, deleted, renamed, or stripped of its protected administrator authority through the UI/RPC path.
- Register a dedicated new test account through the test workspace's link. Verify the Auth account and profile are initialized once, the one-time claim is consumed, membership is assigned only to that workspace, and only the expected four zero-balance wallet rows are initialized for that test identity.
- Verify the original `/signup` path assigns a separate test registration to WS-000. Try an expired, revoked, replayed, and mismatched claim with test data; each must fail without creating an unintended membership.
- As each test role, attempt direct cross-workspace customer, settings, financial, support, and RPC reads/writes. Confirm the server/database rejects the operation even if a request parameter is changed.
- Exercise deposit review, withdrawal reservation/review, investment, cancellation, copy trade, verified performance, settlement, and support using only isolated test records. Confirm exact ledger and workspace IDs, immutable audit behavior, and no cross-workspace balances change.
- Confirm tenant-specific UI caches refresh when the signed-in user or active workspace changes. Confirm inactive workspaces deny access.

Only resume customer traffic and settlement processing after application checks and database postflight both pass. Keep a copy of the saved baseline, postflight output, isolated test results, and deployment commit. These steps have not been performed by this repository run.

## Failure and recovery guidance

If a migration returns an error, do not proceed to the next file. The transactional package files roll back their uncommitted statements on a normal SQL error. Capture the full error, filename, SQL Editor output, and current project reference. Do not copy only the failed statement or continue from a guessed line number.

If the editor times out or disconnects after submitting a file, the outcome is unknown. Do not immediately rerun it. Keep maintenance and the settlement scheduler paused. Reconnect to the same project, inspect the relevant catalog objects, function definitions and grants, and run the postflight only if all five migrations are present. Compare with the saved preflight and execution log. Manual SQL Editor execution may not record migration versions, so do not infer success from history alone.

If migration 3 committed but migration 4 failed or is uncertain, keep both the app and settlement worker paused. Do not re-enable the legacy global function. Have the failure corrected against the exact database error and schema, then apply a reviewed full replacement for migration 4. The files are designed as one-time migrations; `IF NOT EXISTS` and `CREATE OR REPLACE` clauses do not make the whole package safe to rerun blindly. Before any retry, inspect for committed DDL and determine whether the migration transaction committed.

If a migration reveals schema drift, mismatched role identities, unexpected financial totals, or partial completion, stop. Do not disable RLS, relax grants, edit historical records, manufacture missing wallet values, or restore a global workspace default. Preserve the evidence and use the verified backup/PITR procedure only with an explicit recovery plan that accounts for any legitimate activity since the backup. There is no destructive down-migration in this package.

## Production completion boundary

Repository implementation, typechecking, application tests, build, and isolated PostgreSQL tests are local evidence. They are not proof that SQL was manually executed, that the confirmed Supabase schema matches assumptions, or that production Auth and financial workflows pass. Phase 1 remains pending until the owner runs the SQL package, validates the outputs, deploys to the existing Vercel project, and verifies the isolated production acceptance tests.
