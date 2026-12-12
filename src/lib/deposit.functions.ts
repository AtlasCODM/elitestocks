import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import type { Asset } from "@/lib/platform.server";
import { FinancialAmountSchema } from "./financial-amount";

const AssetSchema = z.enum(["BTC", "ETH", "SOL", "USDT"]);
const Input = z.object({ asset: AssetSchema, amount: FinancialAmountSchema });

export const getDepositAddress = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: { asset: Asset }) => z.object({ asset: AssetSchema }).parse(d))
  .handler(async ({ data, context }) => {
    const { data: address, error } = await context.supabase.rpc("get_workspace_deposit_address", {
      p_workspace_id: context.workspaceId,
      p_asset: data.asset,
    });
    if (error) throw new Error(error.message);
    return { address: address ?? "" };
  });

export const confirmDeposit = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) => Input.parse(d))
  .handler(async ({ data, context }) => {
    const { data: result, error } = await context.supabase.rpc("workspace_engine_confirm_deposit", {
      p_workspace_id: context.workspaceId,
      p_asset: data.asset,
      p_amount: data.amount,
    });
    if (error) throw new Error(error.message);
    return result as { id: string; status: string };
  });
