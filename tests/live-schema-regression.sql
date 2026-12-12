-- LOCAL TEST ASSERTIONS ONLY. Never run this against Supabase.
CREATE FUNCTION pg_temp.assert(ok boolean, message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'ASSERTION FAILED: %',message; END IF;
  RAISE NOTICE 'PASS: %',message;
END $$;

SELECT pg_temp.assert(
  NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='platform_settings' AND column_name='wallet_address'),
  'no generic wallet_address added to the existing live layout'
);
SELECT pg_temp.assert(
  (SELECT to_jsonb(s)-'updated_by'=snapshot.settings FROM public.platform_settings s CROSS JOIN public.test_settings_snapshot snapshot WHERE s.id=true),
  'existing settings, addresses, fees, switches and timestamps remain unchanged'
);
SELECT pg_temp.assert(
  (SELECT updated_by IS NULL FROM public.platform_settings WHERE id=true),
  'nullable editor pointer does not fabricate a historical actor'
);
SELECT pg_temp.assert(
  (SELECT (config->>'minWithdrawal')::numeric=10 AND (config->>'maxWithdrawal')::numeric=100000 FROM public.investment_engine_config WHERE id=true),
  'legacy numeric withdrawal limits remain intact'
);
SELECT pg_temp.assert(
  (SELECT bitcoin_wallet_address='test-btc-address' AND ethereum_wallet_address='test-eth-address'
       AND solana_wallet_address='test-sol-address' AND usdt_wallet_address='test-usdt-address'
       AND min_withdrawal=10 AND max_withdrawal=100000
   FROM public.workspace_platform_settings WHERE workspace_id='00000000-0000-0000-0000-000000000001'),
  'WS-000 received existing deposit addresses and withdrawal limits without changing their source'
);
SELECT pg_temp.assert(
  (SELECT config->>'minWithdrawal'='10' AND config->>'maxWithdrawal'='100000'
   FROM public.workspace_investment_engine_config WHERE workspace_id='00000000-0000-0000-0000-000000000001'),
  'WS-000 financial configuration preserves existing withdrawal terms'
);
SELECT pg_temp.assert(
  NOT has_function_privilege('authenticated','public.engine_create_investment(uuid,text,numeric)','EXECUTE')
  AND has_function_privilege('authenticated','public.workspace_engine_create_investment(uuid,text,numeric)','EXECUTE'),
  'legacy global financial RPC is revoked and the workspace RPC is available to authenticated authorization checks'
);
