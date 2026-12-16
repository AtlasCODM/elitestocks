import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { FinancialAmountSchema } from "./financial-amount";
import { ASSETS, type Asset } from "./platform.server";

const Input = z.object({
  tier: z.string().trim().min(1),
  amount: FinancialAmountSchema,
  asset: z
    .string()
    .refine((value): value is Asset => ASSETS.includes(value as Asset), "Unsupported asset"),
});

export const createInvestment = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) => Input.parse(d))
  .handler(async ({ data, context }) => {
    const { data: result, error } = await context.supabase.rpc(
      "workspace_engine_create_investment",
      {
        p_workspace_id: context.workspaceId,
        p_tier: data.tier,
        p_amount: data.amount,
        p_asset: data.asset,
      },
    );
    if (error) throw new Error(error.message);
    return result as { id: string; matures_at: string };
  });
