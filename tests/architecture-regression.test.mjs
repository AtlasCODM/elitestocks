import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";

const source = (file) => fs.readFileSync(file, "utf8");

test("every new financial and admin write retains authenticated middleware", () => {
  for (const file of [
    "invest",
    "deposit",
    "withdraw",
    "copy",
    "investments",
    "financial-config",
    "admin",
  ]) {
    const content = source(`src/lib/${file}.functions.ts`);
    assert.match(content, /requireSupabaseAuth/);
    const mutations = content
      .split(/export const /)
      .filter((block) => block.includes('method: "POST"'));
    for (const mutation of mutations)
      assert.match(
        mutation,
        /\.middleware\(\[requireSupabaseAuth\]\)/,
        `${file} financial write missing auth`,
      );
  }
});
test("configuration/performance writes require authoritative administrator checks", () => {
  const content = source("src/lib/financial-config.functions.ts");
  for (const name of [
    "updateFinancialConfiguration",
    "recordVerifiedPerformance",
    "getAdminFinancialConfiguration",
  ]) {
    const block = content.split(`export const ${name}`)[1]?.split("export const ")[0];
    assert.match(block, /requireAdmin\(context\.supabase, context\.userId, context\.workspaceId\)/);
  }
  assert.match(source("src/lib/admin.functions.ts"), /authClient\.rpc\("workspace_is_admin"/);
  assert.match(source("src/lib/admin.functions.ts"), /authClient\.rpc\("is_super_admin"\)/);
});
test("mutating job endpoint is no longer an unauthenticated GET", () => {
  const content = source("src/routes/api/public/hooks/process-jobs.ts");
  assert.match(content, /INVESTMENT_JOB_SECRET/);
  assert.match(content, /401/);
  assert.match(content, /405/);
  assert.match(content, /engine_process_jobs/);
  assert.doesNotMatch(content, /Number\(\w+\.amount\)\s*\*\s*\(1\s*\+/);
});
test("frontend has no duplicated configured plan rates or guaranteed-return statements", () => {
  for (const file of [
    "src/routes/strategies.tsx",
    "src/lib/market-data.ts",
    "src/lib/platform.server.ts",
  ]) {
    const content = source(file);
    assert.doesNotMatch(
      content,
      /(?:const|export const)\s+(?:PLANS|STRATEGIES|MIN_INVESTMENT)\s*=/,
    );
  }
  assert.doesNotMatch(
    source("src/routes/strategies.tsx"),
    /plans with guaranteed returns|receive your principal plus the stated profit/i,
  );
});
test("public configuration response excludes privileged credentials", () => {
  const content = source("src/lib/public-config.functions.ts");
  assert.doesNotMatch(content, /SUPABASE_SERVICE_ROLE_KEY|INVESTMENT_JOB_SECRET/);
  assert.doesNotMatch(
    source("src/integrations/supabase/client.ts"),
    /process\.env\.(?:SUPABASE_SERVICE_ROLE_KEY|SUPABASE_PUBLISHABLE_KEY|SUPABASE_URL)/,
  );
});

test("registration uses the returned Supabase session and password recovery is implemented", () => {
  const signup = source("src/routes/signup.tsx");
  assert.match(signup, /data\.session/);
  assert.doesNotMatch(signup, /signInWithPassword/);
  const recovery = source("src/routes/reset-password.tsx");
  assert.match(recovery, /resetPasswordForEmail/);
  assert.match(recovery, /updateUser\(\{ password \}\)/);
  assert.match(source("src/routes/login.tsx"), /Forgot password\?/);
});

test("public Supabase values are centralized and support attachment signing is owner-scoped", () => {
  const serverConfig = source("src/lib/config.server.ts");
  assert.doesNotMatch(serverConfig, /SUPABASE_URL|SUPABASE_PUBLISHABLE_KEY|SUPABASE_ANON_KEY/);
  const envExample = source(".env.example");
  assert.doesNotMatch(envExample, /SUPABASE_URL|SUPABASE_PUBLISHABLE_KEY|SUPABASE_ANON_KEY/);
  assert.match(source("src/lib/support.functions.ts"), /ownerId !== context\.userId/);
});

test("security migration removes self-editable profile privileges and time-only financial settlement", () => {
  const migration = source(
    "supabase/migrations/20261119210000_auth_financial_security_hardening.sql",
  );
  assert.match(migration, /REVOKE UPDATE ON public\.profiles/);
  assert.match(migration, /GRANT UPDATE \(display_name\) ON public\.profiles TO authenticated/);
  assert.match(migration, /auth\.uid\(\) IS NULL OR actor IS NOT DISTINCT FROM auth\.uid\(\)/);
  const processor = migration.split("CREATE OR REPLACE FUNCTION public.engine_process_jobs()")[1];
  assert.doesNotMatch(processor, /type = 'deposit' AND status IN/);
  assert.doesNotMatch(processor, /type = 'withdrawal' AND status IN/);
});

test("admin dashboard reads bypass owner-only RLS only after admin authorization and stay workspace-scoped", () => {
  const content = source("src/lib/admin.functions.ts");
  const block = content.split("export const getAdminState")[1]?.split("export const ")[0];
  assert.match(
    block,
    /await requireAdmin\(context\.supabase, context\.userId, context\.workspaceId\)/,
  );
  assert.match(block, /await getSupabaseAdmin\(\)/);
  assert.ok(block.indexOf("await requireAdmin") < block.indexOf("getSupabaseAdmin"));
  assert.match(block, /\.eq\("workspace_id", context\.workspaceId\)/);
});

test("workspace admin UI has server-backed customer management and no global account deletion", () => {
  const admin = source("src/routes/admin.tsx");
  const ui = source("src/components/admin/WorkspaceAdministration.tsx");
  const functions = source("src/lib/admin.functions.ts");
  assert.match(admin, /<WorkspaceCustomerAdministration\s*\/>/);
  assert.match(admin, /accessQuery\.data\?\.isSuperAdmin && <WorkspaceAdministration\s*\/>/);
  assert.doesNotMatch(admin, /deleteAdminUser|function Users\(/);
  for (const operation of [
    "create_workspace",
    "appoint_workspace_admin_by_email",
    "revoke_workspace_admin_by_email",
    "get_workspace_registration_link",
    "list_workspace_customers",
    "add_workspace_customer_by_email",
    "remove_workspace_customer",
  ]) {
    assert.ok(functions.includes(`"${operation}"`), `missing server RPC ${operation}`);
  }
  assert.match(ui, /navigator\.clipboard\.writeText\(invite\)/);
});

test("signup invitation claims are validated and consumed by the auth trigger", () => {
  const signup = source("src/routes/signup.tsx");
  const migration = source("supabase/migrations/20261209090000_phase1_workspace_control.sql");
  assert.match(signup, /resolve_workspace_registration_link/);
  assert.match(signup, /claim_workspace_registration/);
  assert.match(signup, /registration_claim:\s*registrationClaim/);
  assert.match(migration, /c\.claim_token=v_claim AND c\.consumed_at IS NULL/);
  assert.match(migration, /UPDATE public\.workspace_registration_claims SET consumed_at/);
  assert.match(migration, /VALUES\(v_workspace,NEW\.id,'customer'\)/);
  assert.match(signup, /emailRedirect\.searchParams\.set\("workspace", workspace\.workspaceId\)/);
  assert.match(source("src/routes/login.tsx"), /setActiveWorkspaceId\(workspaceId\)/);
});

test("deposit UI describes the implemented pending administrator review workflow", () => {
  const content = source("src/routes/wallet.tsx");
  assert.match(content, /Deposit submitted for administrator review/);
  assert.match(content, /balance updates after an\s+administrator reviews the deposit/);
  assert.doesNotMatch(content, /credited automatically within ~5 minutes/i);
});

test("wallet rejects an incomplete asset set instead of presenting missing rows as zero", () => {
  const content = source("src/routes/wallet.tsx");
  assert.match(content, /availableAssets\.add\(w\.asset as Asset\)/);
  assert.match(content, /REQUIRED_ASSETS\.every\(\(asset\) => availableAssets\.has\(asset\)\)/);
  assert.match(content, /portfolioUnavailable = isError \|\| !data \|\| !hasCompleteWallet/);
});

test("authenticated investment configuration getter is versioned and excludes anonymous callers", () => {
  const migration = source(
    "supabase/migrations/20261208150000_authenticated_investment_configuration.sql",
  );
  assert.match(migration, /CREATE OR REPLACE FUNCTION public\.get_investment_configuration\(\)/);
  assert.match(migration, /IF auth\.uid\(\) IS NULL THEN/);
  assert.match(
    migration,
    /REVOKE ALL ON FUNCTION public\.get_investment_configuration\(\) FROM PUBLIC, anon/,
  );
  assert.match(
    migration,
    /GRANT EXECUTE ON FUNCTION public\.get_investment_configuration\(\) TO authenticated/,
  );
});

test("workspace access helper binds authenticated checks to the current identity", () => {
  const migration = source(
    "supabase/migrations/20261208160000_harden_workspace_access_identity.sql",
  );
  assert.match(migration, /p_actor_id IS NOT DISTINCT FROM auth\.uid\(\)/);
  assert.match(
    migration,
    /auth\.uid\(\) IS NULL AND coalesce\(auth\.role\(\),''\) NOT IN \('anon','authenticated'\)/,
  );
  assert.match(
    migration,
    /REVOKE ALL ON FUNCTION public\.workspace_has_access\(uuid, uuid\) FROM PUBLIC, anon/,
  );
  assert.match(
    migration,
    /GRANT EXECUTE ON FUNCTION public\.workspace_has_access\(uuid, uuid\) TO authenticated, service_role/,
  );
  const databaseTest = source("tests/investment-engine-database.sql");
  assert.match(databaseTest, /authenticated callers cannot probe membership as another user/);
  assert.match(databaseTest, /authenticated JWT without a subject can probe another identity/);
});

test("tenant-sensitive query caches include user and active workspace context", () => {
  const helper = source("src/integrations/supabase/workspace.ts");
  assert.match(helper, /tenantQueryKey\(scope: string, userId\?: string \| null\)/);
  assert.match(helper, /getActiveWorkspaceId\(\)/);
  assert.match(helper, /typeof window === "undefined"/);
  for (const file of [
    "src/hooks/useFinancialConfiguration.ts",
    "src/routes/wallet.tsx",
    "src/routes/history.tsx",
    "src/routes/strategies.tsx",
    "src/routes/copy-trading.tsx",
    "src/routes/admin.tsx",
  ]) {
    assert.match(source(file), /tenantQueryKey\(/, `${file} missing tenant-aware cache key`);
  }
});
