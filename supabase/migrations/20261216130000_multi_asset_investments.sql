-- Multi-asset investment entry points.
-- Existing three-argument RPCs remain available and continue to default to USDT.
-- The calculation terms, accrual processor, verification and settlement logic are unchanged.

CREATE OR REPLACE FUNCTION public.workspace_engine_create_investment(
  p_workspace_id uuid,
  p_tier text,
  p_amount numeric,
  p_asset public.asset_type
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_config public.workspace_investment_engine_config;
  v_plan jsonb;
  v_wallet public.wallets;
  v_now timestamptz := clock_timestamp();
  v_id uuid;
  v_days integer;
  v_profit numeric;
BEGIN
  IF v_actor IS NULL
     OR public.workspace_member_role(p_workspace_id, v_actor) IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.workspaces WHERE id = p_workspace_id AND is_active)
  THEN RAISE EXCEPTION 'Active workspace membership required'; END IF;
  IF p_asset IS NULL THEN RAISE EXCEPTION 'Investment asset is required'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 OR p_amount <> trunc(p_amount, 10)
     OR p_amount::text IN ('NaN', 'Infinity', '-Infinity')
  THEN RAISE EXCEPTION 'Invalid investment amount'; END IF;

  SELECT * INTO v_config
  FROM public.workspace_investment_engine_config
  WHERE workspace_id = p_workspace_id
  FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workspace investment configuration is not initialized'; END IF;
  PERFORM public.engine_validate_configuration(v_config.config);

  SELECT value INTO v_plan
  FROM jsonb_array_elements(v_config.config->'plans') item(value)
  WHERE value->>'tier' = p_tier;
  IF v_plan IS NULL OR coalesce((v_plan->>'enabled')::boolean, false) = false
  THEN RAISE EXCEPTION 'Investment plan is unavailable'; END IF;
  IF p_amount < (v_config.config->>'minInvestment')::numeric
     OR p_amount > (v_config.config->>'maxInvestment')::numeric
  THEN RAISE EXCEPTION 'Investment amount is outside configured limits'; END IF;

  v_days := (v_plan->>'days')::integer;
  v_profit := (v_plan->>'profitPct')::numeric;
  SELECT * INTO v_wallet
  FROM public.wallets
  WHERE workspace_id = p_workspace_id AND user_id = v_actor AND asset = p_asset
  FOR UPDATE;
  IF NOT FOUND OR v_wallet.balance < p_amount THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
  UPDATE public.wallets
  SET balance = balance - p_amount, updated_at = v_now
  WHERE workspace_id = p_workspace_id AND user_id = v_actor AND asset = p_asset;

  INSERT INTO public.investments(
    workspace_id, user_id, plan_tier, amount, asset, profit_pct, duration_days,
    matures_at, created_at, calculation_interval, config_version, credited_profit,
    performance_status
  ) VALUES (
    p_workspace_id, v_actor, p_tier, p_amount, p_asset, v_profit, v_days,
    v_now + (v_days::text || ' days')::interval, v_now,
    v_config.config->>'calculationInterval', v_config.version, 0, 'pending_verification'
  ) RETURNING id INTO v_id;

  INSERT INTO public.transactions(workspace_id, user_id, type, amount, asset, status, reference_id, metadata)
  VALUES (
    p_workspace_id, v_actor, 'investment', p_amount, p_asset, 'completed', v_id,
    jsonb_build_object('plan', p_tier, 'asset', p_asset,
      'config_version', v_config.version,
      'calculation_interval', v_config.config->>'calculationInterval')
  );
  RETURN jsonb_build_object('id', v_id, 'asset', p_asset,
    'matures_at', v_now + (v_days::text || ' days')::interval);
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_create_copy_trade(
  p_workspace_id uuid,
  p_trader_id uuid,
  p_amount numeric,
  p_asset public.asset_type
)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, public
AS $$
DECLARE
  v_actor uuid := auth.uid();
  v_config public.workspace_investment_engine_config;
  v_trader public.traders;
  v_wallet public.wallets;
  v_now timestamptz := clock_timestamp();
  v_id uuid;
BEGIN
  IF v_actor IS NULL
     OR public.workspace_member_role(p_workspace_id, v_actor) IS NULL
     OR NOT EXISTS (SELECT 1 FROM public.workspaces WHERE id = p_workspace_id AND is_active)
  THEN RAISE EXCEPTION 'Active workspace membership required'; END IF;
  IF p_asset IS NULL THEN RAISE EXCEPTION 'Copy-trade asset is required'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 OR p_amount <> trunc(p_amount, 10)
     OR p_amount::text IN ('NaN', 'Infinity', '-Infinity')
  THEN RAISE EXCEPTION 'Invalid copy trade amount'; END IF;

  SELECT * INTO v_config
  FROM public.workspace_investment_engine_config
  WHERE workspace_id = p_workspace_id
  FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workspace investment configuration is not initialized'; END IF;
  PERFORM public.engine_validate_configuration(v_config.config);
  IF p_amount < (v_config.config->>'minInvestment')::numeric
     OR p_amount > (v_config.config->>'maxInvestment')::numeric
  THEN RAISE EXCEPTION 'Copy trade amount is outside configured limits'; END IF;

  SELECT * INTO v_trader
  FROM public.traders
  WHERE id = p_trader_id AND workspace_id = p_workspace_id
  FOR SHARE;
  IF NOT FOUND OR v_trader.duration_days < 1 OR v_trader.profit_pct < 0
  THEN RAISE EXCEPTION 'Trader not found in workspace'; END IF;

  SELECT * INTO v_wallet
  FROM public.wallets
  WHERE workspace_id = p_workspace_id AND user_id = v_actor AND asset = p_asset
  FOR UPDATE;
  IF NOT FOUND OR v_wallet.balance < p_amount THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
  UPDATE public.wallets
  SET balance = balance - p_amount, updated_at = v_now
  WHERE workspace_id = p_workspace_id AND user_id = v_actor AND asset = p_asset;

  INSERT INTO public.copy_trades(
    workspace_id, user_id, trader_id, amount, asset, profit_pct, duration_days,
    matures_at, created_at, calculation_interval, config_version, credited_profit,
    performance_status
  ) VALUES (
    p_workspace_id, v_actor, p_trader_id, p_amount, p_asset, v_trader.profit_pct,
    v_trader.duration_days, v_now + (v_trader.duration_days::text || ' days')::interval,
    v_now, v_config.config->>'calculationInterval', v_config.version, 0,
    'pending_verification'
  ) RETURNING id INTO v_id;

  INSERT INTO public.transactions(workspace_id, user_id, type, amount, asset, status, reference_id, metadata)
  VALUES (
    p_workspace_id, v_actor, 'copy_trade', p_amount, p_asset, 'completed', v_id,
    jsonb_build_object('trader', v_trader.name, 'handle', v_trader.handle,
      'asset', p_asset, 'config_version', v_config.version,
      'calculation_interval', v_config.config->>'calculationInterval')
  );
  RETURN jsonb_build_object('id', v_id, 'asset', p_asset,
    'matures_at', v_now + (v_trader.duration_days::text || ' days')::interval);
END;
$$;

-- Keep the original API behavior and route it through the asset-aware implementation.
CREATE OR REPLACE FUNCTION public.workspace_engine_create_investment(
  p_workspace_id uuid, p_tier text, p_amount numeric
)
RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public
AS $$
  SELECT public.workspace_engine_create_investment(p_workspace_id, p_tier, p_amount, 'USDT'::public.asset_type);
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_create_copy_trade(
  p_workspace_id uuid, p_trader_id uuid, p_amount numeric
)
RETURNS jsonb
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, public
AS $$
  SELECT public.workspace_engine_create_copy_trade(p_workspace_id, p_trader_id, p_amount, 'USDT'::public.asset_type);
$$;

REVOKE ALL ON FUNCTION public.workspace_engine_create_investment(uuid, text, numeric, public.asset_type) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.workspace_engine_create_copy_trade(uuid, uuid, numeric, public.asset_type) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.workspace_engine_create_investment(uuid, text, numeric, public.asset_type) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.workspace_engine_create_copy_trade(uuid, uuid, numeric, public.asset_type) TO authenticated, service_role;

-- PostgREST must refresh its function schema cache before RPC clients can resolve the overloads.
NOTIFY pgrst, 'reload schema';

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'wallets') THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.wallets;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'investments') THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.investments;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'copy_trades') THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.copy_trades;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'transactions') THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.transactions;
    END IF;
  END IF;
END;
$$;
