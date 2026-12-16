import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { supabaseAdmin } from "@/integrations/supabase/client.server";
import { FinancialAmountSchema } from "./financial-amount";
import { ASSETS, type Asset } from "./platform.server";

export const listTraders = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const { data, error } = await supabaseAdmin
      .from("traders")
      .select("*")
      .eq("workspace_id", context.workspaceId)
      .order("roi", { ascending: false });
    if (error) throw new Error(error.message);
    return { traders: data ?? [] };
  });

const Input = z.object({
  trader_id: z.string().uuid(),
  amount: FinancialAmountSchema,
  asset: z
    .string()
    .refine((value): value is Asset => ASSETS.includes(value as Asset), "Unsupported asset"),
});
export const createCopyTrade = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) => Input.parse(d))
  .handler(async ({ data, context }) => {
    const { data: result, error } = await context.supabase.rpc(
      "workspace_engine_create_copy_trade",
      {
        p_workspace_id: context.workspaceId,
        p_trader_id: data.trader_id,
        p_amount: data.amount,
        p_asset: data.asset,
      },
    );
    if (error) throw new Error(error.message);
    return result as { id: string; matures_at: string };
  });
