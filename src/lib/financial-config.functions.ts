/* eslint-disable @typescript-eslint/no-explicit-any -- additive workspace RPCs postdate generated types. */
import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { requireAdmin } from "./admin.functions";
import { FinancialConfigurationSchema } from "./financial-config";
import { FinancialProfitSchema } from "./financial-amount";

export type FinancialConfigurationAudit = {
  id: string;
  actor_id: string | null;
  old_config: import("@/integrations/supabase/types").Json;
  new_config: import("@/integrations/supabase/types").Json;
  created_at: string;
};

export const getFinancialConfiguration = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const serverNow = new Date().toISOString();
    const { data, error } = await (context.supabase as any).rpc(
      "get_workspace_financial_configuration",
      { p_workspace_id: context.workspaceId },
    );
    if (error || !data) {
      return {
        config: null,
        available: false,
        serverNow,
        error: "Investment configuration is temporarily unavailable. Please try again later.",
      };
    }
    return { config: FinancialConfigurationSchema.parse(data.config), available: true, serverNow };
  });

export const getAdminFinancialConfiguration = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: configData, error: configError } = await (context.supabase as any).rpc(
      "get_workspace_financial_configuration",
      { p_workspace_id: context.workspaceId },
    );
    if (configError || !configData) throw new Error("Unable to load financial configuration");
    const { data, error } = await (context.supabase as any).rpc("list_workspace_financial_audit", {
      p_workspace_id: context.workspaceId,
    });
    if (error) throw new Error("Unable to load financial configuration history");
    return {
      config: FinancialConfigurationSchema.parse(configData.config),
      history: (data ?? []) as FinancialConfigurationAudit[],
    };
  });

const ConfigurationInput = z.object({
  expectedVersion: z.number().int().nonnegative(),
  config: FinancialConfigurationSchema,
});
export const updateFinancialConfiguration = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => ConfigurationInput.parse(input))
  .handler(async ({ data, context }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    if (data.config.version !== data.expectedVersion)
      throw new Error("Configuration version does not match. Reload before saving.");
    const { data: config, error } = await (context.supabase as any).rpc(
      "update_workspace_financial_configuration",
      {
        p_workspace_id: context.workspaceId,
        p_expected_version: data.expectedVersion,
        p_config: data.config,
      },
    );
    if (error) throw new Error(error.message);
    return FinancialConfigurationSchema.parse(config);
  });

const PerformanceInput = z.object({
  kind: z.enum(["investment", "copy_trade"]),
  positionId: z.string().uuid(),
  profit: FinancialProfitSchema,
  evidenceRef: z.string().trim().min(1).max(2000),
  contractRef: z.string().trim().min(1).max(2000),
});
export const recordVerifiedPerformance = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => PerformanceInput.parse(input))
  .handler(async ({ data, context }) => {
    await requireAdmin(context.supabase, context.userId, context.workspaceId);
    const { data: result, error } = await (context.supabase as any).rpc(
      "workspace_engine_record_performance",
      {
        p_workspace_id: context.workspaceId,
        p_kind: data.kind,
        p_position_id: data.positionId,
        p_profit: data.profit,
        p_evidence_ref: data.evidenceRef,
        p_contract_ref: data.contractRef,
      },
    );
    if (error) throw new Error(error.message);
    return result;
  });
