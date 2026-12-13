import { createServerFn } from "@tanstack/react-start";
import type { SupabaseClient, User } from "@supabase/supabase-js";
import type { Database } from "@/integrations/supabase/types";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { getSupabaseAdmin } from "@/integrations/supabase/admin-access";

export type WorkspaceSummary = {
  workspace_id: string;
  slug: string;
  name: string;
  is_active: boolean;
  created_at: string;
  customer_count: number;
  admin_count: number;
};

export type UserWorkspaceSummary = {
  workspace_id: string;
  slug: string;
  name: string;
  role: string;
  is_super_admin: boolean;
};

export type WorkspaceCustomerSummary = {
  user_id: string;
  role: "customer" | "workspace_admin";
  email: string | null;
  display_name: string | null;
};

async function isWorkspaceAdmin(authClient: SupabaseClient<Database>, workspaceId: string) {
  const { data, error } = await authClient.rpc("workspace_is_admin", {
    p_workspace_id: workspaceId,
  });
  if (error) throw new Error(`Unable to verify workspace administrator role: ${error.message}`);
  return data === true;
}

export async function requireAdmin(
  authClient: SupabaseClient<Database>,
  _userId: string,
  workspaceId?: string,
) {
  if (!workspaceId || !(await isWorkspaceAdmin(authClient, workspaceId))) {
    throw new Error("Forbidden: workspace administrator access required");
  }
}

async function requirePlatformAdmin(authClient: SupabaseClient<Database>) {
  const { data, error } = await authClient.rpc("is_super_admin");
  if (error) throw new Error(`Unable to verify platform administrator role: ${error.message}`);
  if (data !== true) throw new Error("Forbidden: platform super-admin access required");
}

export const getAdminAccess = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => ({
    isAdmin: context.isAdmin,
    isSuperAdmin: context.isSuperAdmin,
    isWorkspaceAdmin: context.isWorkspaceAdmin,
    workspaceId: context.workspaceId,
    workspaceName: context.workspaceName,
    workspaceRole: context.workspaceRole,
  }));

export const listMyWorkspaces = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await context.supabase.rpc("list_my_workspaces");
    if (error) throw new Error(error.message);
    return { workspaces: (data ?? []) as unknown as UserWorkspaceSummary[] };
  });

export const getAdminState = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const admin = await getSupabaseAdmin();
    const [{ data: transactions, error: txError }, { data: settings, error: settingsError }] =
      await Promise.all([
        admin
          .from("transactions")
          .select("*")
          .eq("workspace_id", context.workspaceId)
          .order("created_at", { ascending: false })
          .limit(250),
        context.supabase.rpc("get_workspace_financial_settings", {
          p_workspace_id: context.workspaceId,
        }),
      ]);
    if (txError) throw new Error(txError.message);
    if (settingsError) throw new Error(settingsError.message);
    const userIds = [...new Set((transactions ?? []).map((tx) => tx.user_id))];
    const { data: profiles, error: profileError } = userIds.length
      ? await admin.from("profiles").select("id,email,display_name,status").in("id", userIds)
      : { data: [], error: null };
    if (profileError) throw new Error(profileError.message);
    return { transactions: transactions ?? [], settings, profiles: profiles ?? [] };
  });

export const listPlatformWorkspaces = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requirePlatformAdmin(context.supabase);
    const { data, error } = await context.supabase.rpc("list_workspaces");
    if (error) throw new Error(error.message);
    return { workspaces: (data ?? []) as unknown as WorkspaceSummary[] };
  });

const RegistrationWorkspaceInput = z.object({ workspaceId: z.string().uuid().optional() });
export const getWorkspaceRegistrationLink = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => RegistrationWorkspaceInput.parse(data ?? {}))
  .handler(async ({ context, data: input }) => {
    const { data, error } = await context.supabase.rpc("get_workspace_registration_link", {
      p_workspace_id: input.workspaceId ?? context.workspaceId,
    });
    if (error) throw new Error(error.message);
    return data as {
      id: string;
      workspaceId: string;
      token: string;
      expiresAt: string | null;
    } | null;
  });

const RotateRegistrationLinkInput = z.object({
  workspaceId: z.string().uuid().optional(),
  expiresAt: z.string().datetime().nullable().optional(),
});
export const rotateWorkspaceRegistrationLink = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => RotateRegistrationLinkInput.parse(data))
  .handler(async ({ context, data: input }) => {
    const workspaceId = input.workspaceId ?? context.workspaceId;
    await requireAdmin(context.supabase, context.userId, workspaceId);
    const { data, error } = await context.supabase.rpc("create_workspace_registration_link", {
      p_workspace_id: workspaceId,
      p_expires_at: input.expiresAt ?? null,
    });
    if (error) throw new Error(error.message);
    return data as { id: string; workspaceId: string; token: string; expiresAt: string | null };
  });

const CreateWorkspaceInput = z.object({
  slug: z
    .string()
    .trim()
    .min(2)
    .max(48)
    .regex(/^[a-z0-9][a-z0-9-]+$/),
  name: z.string().trim().min(2).max(100),
});
export const createWorkspace = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => CreateWorkspaceInput.parse(data))
  .handler(async ({ context, data }) => {
    await requirePlatformAdmin(context.supabase);
    const { data: workspace, error } = await context.supabase.rpc("create_workspace", {
      p_slug: data.slug,
      p_name: data.name,
    });
    if (error) throw new Error(error.message);
    return workspace;
  });

const AdminAssignmentInput = z.object({
  workspaceId: z.string().uuid(),
  userId: z.string().uuid(),
});
export const appointWorkspaceAdmin = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => AdminAssignmentInput.parse(data))
  .handler(async ({ context, data }) => {
    await requirePlatformAdmin(context.supabase);
    const { data: member, error } = await context.supabase.rpc("appoint_workspace_admin", {
      p_workspace_id: data.workspaceId,
      p_user_id: data.userId,
    });
    if (error) throw new Error(error.message);
    return member;
  });

export const revokeWorkspaceAdmin = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => AdminAssignmentInput.parse(data))
  .handler(async ({ context, data }) => {
    await requirePlatformAdmin(context.supabase);
    const { data: revoked, error } = await context.supabase.rpc("revoke_workspace_admin", {
      p_workspace_id: data.workspaceId,
      p_user_id: data.userId,
    });
    if (error) throw new Error(error.message);
    return { revoked: revoked === true };
  });

const AdminEmailInput = z.object({
  workspaceId: z.string().uuid(),
  email: z.string().trim().email().max(320),
});
export const appointWorkspaceAdminByEmail = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => AdminEmailInput.parse(data))
  .handler(async ({ context, data }) => {
    await requirePlatformAdmin(context.supabase);
    const { data: member, error } = await context.supabase.rpc("appoint_workspace_admin_by_email", {
      p_workspace_id: data.workspaceId,
      p_email: data.email,
    });
    if (error) throw new Error(error.message);
    return member;
  });

export const revokeWorkspaceAdminByEmail = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => AdminEmailInput.parse(data))
  .handler(async ({ context, data }) => {
    await requirePlatformAdmin(context.supabase);
    const { data: revoked, error } = await context.supabase.rpc("revoke_workspace_admin_by_email", {
      p_workspace_id: data.workspaceId,
      p_email: data.email,
    });
    if (error) throw new Error(error.message);
    return { revoked: revoked === true };
  });

const WorkspaceCustomerInput = z.object({ userId: z.string().uuid() });
const WorkspaceRosterInput = z.object({ workspaceId: z.string().uuid().optional() });
export const listWorkspaceCustomers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => WorkspaceRosterInput.parse(data ?? {}))
  .handler(async ({ context, data: input }) => {
    const workspaceId = input.workspaceId ?? context.workspaceId;
    await requireAdmin(context.supabase, context.userId, workspaceId);
    const { data, error } = await context.supabase.rpc("list_workspace_customers", {
      p_workspace_id: workspaceId,
    });
    if (error) throw new Error(error.message);
    return { customers: (data ?? []) as unknown as WorkspaceCustomerSummary[] };
  });

const WorkspaceCustomerEmailInput = z.object({ email: z.string().trim().email().max(320) });
export const addWorkspaceCustomerByEmail = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => WorkspaceCustomerEmailInput.parse(data))
  .handler(async ({ context, data }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: member, error } = await context.supabase.rpc("add_workspace_customer_by_email", {
      p_workspace_id: context.workspaceId,
      p_email: data.email,
    });
    if (error) throw new Error(error.message);
    return member;
  });

export const addWorkspaceCustomer = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => WorkspaceCustomerInput.parse(data))
  .handler(async ({ context, data }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: member, error } = await context.supabase.rpc("add_workspace_customer", {
      p_workspace_id: context.workspaceId,
      p_user_id: data.userId,
    });
    if (error) throw new Error(error.message);
    return member;
  });

export const removeWorkspaceCustomer = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => WorkspaceCustomerInput.parse(data))
  .handler(async ({ context, data }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: removed, error } = await context.supabase.rpc("remove_workspace_customer", {
      p_workspace_id: context.workspaceId,
      p_user_id: data.userId,
    });
    if (error) throw new Error(error.message);
    return { removed: removed === true };
  });

const TransactionInput = z.object({
  transactionId: z.string().uuid(),
  action: z.enum(["approve", "decline"]),
});
export const updateAdminTransaction = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => TransactionInput.parse(data))
  .handler(async ({ context, data }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: transaction, error } = await context.supabase.rpc(
      "workspace_admin_update_transaction",
      {
        p_workspace_id: context.workspaceId,
        p_transaction_id: data.transactionId,
        p_action: data.action,
      },
    );
    if (error) throw new Error(error.message);
    return transaction;
  });

const UpdateSettingsInput = z.object({
  bitcoinWalletAddress: z
    .string()
    .trim()
    .max(200)
    .refine((value) => value === "" || value.length >= 10),
  ethereumWalletAddress: z
    .string()
    .trim()
    .max(200)
    .refine((value) => value === "" || value.length >= 10),
  solanaWalletAddress: z
    .string()
    .trim()
    .max(200)
    .refine((value) => value === "" || value.length >= 10),
  usdtWalletAddress: z
    .string()
    .trim()
    .max(200)
    .refine((value) => value === "" || value.length >= 10),
  minWithdrawal: z.number().finite().nonnegative(),
  maxWithdrawal: z.number().finite().positive(),
});
export const updateAdminSettings = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((data: unknown) => UpdateSettingsInput.parse(data))
  .handler(async ({ context, data }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    if (data.maxWithdrawal <= data.minWithdrawal) throw new Error("Maximum must exceed minimum");
    const { data: settings, error } = await context.supabase.rpc(
      "update_workspace_financial_settings",
      {
        p_workspace_id: context.workspaceId,
        p_bitcoin_wallet_address: data.bitcoinWalletAddress,
        p_ethereum_wallet_address: data.ethereumWalletAddress,
        p_solana_wallet_address: data.solanaWalletAddress,
        p_usdt_wallet_address: data.usdtWalletAddress,
        p_min_withdrawal: data.minWithdrawal,
        p_max_withdrawal: data.maxWithdrawal,
      },
    );
    if (error) throw new Error(error.message);
    return settings;
  });

export const listAdminUsers = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requirePlatformAdmin(context.supabase);
    const admin = await getSupabaseAdmin();
    const users: User[] = [];
    for (let page = 1; page <= 100; page += 1) {
      const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
      if (error) throw new Error(error.message);
      users.push(...data.users);
      if (data.users.length < 1000) break;
    }
    return { users };
  });
