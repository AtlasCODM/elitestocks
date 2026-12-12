CREATE FUNCTION pg_temp.assert(ok boolean, message text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'ASSERTION FAILED: %',message; END IF;
  RAISE NOTICE 'PASS: %',message;
END
$$;

DO $$
DECLARE
  v_workspace uuid := '00000000-0000-0000-0000-000000000001';
  v_admin uuid := '00000000-0000-0000-0000-000000000001';
  v_user_id uuid := '00000000-0000-0000-0000-000000000006';
  v_config jsonb;
  v_version integer;
  v_result jsonb;
  v_position uuid;
BEGIN
  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  SELECT config,version INTO v_config,v_version
  FROM public.workspace_investment_engine_config WHERE workspace_id=v_workspace;
  v_config:=jsonb_set(v_config,'{maxInvestment}','10000000000');
  v_config:=public.update_workspace_financial_configuration(v_workspace,v_version,v_config);

  INSERT INTO auth.users(id,email) VALUES(v_user_id,'precision@test.invalid');
  UPDATE public.wallets SET balance=10000000000
  WHERE workspace_id=v_workspace AND user_id=v_user_id AND asset='USDT';
  PERFORM set_config('request.jwt.claim.sub',v_user_id::text,true);
  v_result:=public.workspace_engine_create_investment(v_workspace,'Starter 3D',
    '9999999999.1234567890'::numeric);
  v_position:=(v_result->>'id')::uuid;
  PERFORM pg_temp.assert((SELECT amount=9999999999.1234567890::numeric
    FROM public.investments WHERE id=v_position AND workspace_id=v_workspace),
    'ten-decimal large principal recorded exactly');
  PERFORM pg_temp.assert((SELECT balance=10000000000::numeric-9999999999.1234567890::numeric
    FROM public.wallets WHERE workspace_id=v_workspace AND user_id=v_user_id AND asset='USDT'),
    'ten-decimal large principal debited exactly');
  PERFORM pg_temp.assert((SELECT amount=9999999999.1234567890::numeric
    FROM public.transactions WHERE workspace_id=v_workspace AND reference_id=v_position),
    'ten-decimal large ledger entry recorded exactly');
  PERFORM public.workspace_engine_cancel_position(v_workspace,v_position,'investment');
  PERFORM pg_temp.assert((SELECT balance=10000000000::numeric
    FROM public.wallets WHERE workspace_id=v_workspace AND user_id=v_user_id AND asset='USDT'),
    'exact principal fully refunded without rounding');
END
$$;
