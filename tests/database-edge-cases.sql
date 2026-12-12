-- Runs only in the isolated local fixture after the workspace acceptance tests.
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
  v_user uuid := '00000000-0000-0000-0000-000000000002';
  v_editor uuid := '00000000-0000-0000-0000-000000000005';
  v_config jsonb;
  v_version integer;
  v_result jsonb;
  v_blocked boolean;
  v_before_balance numeric;
BEGIN
  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  SELECT config,version INTO v_config,v_version
  FROM public.workspace_investment_engine_config WHERE workspace_id=v_workspace;
  FOR v_result IN SELECT value FROM jsonb_array_elements(
    '[{"calculationInterval":null},{"returnMode":null},{"maxDeposit":null}]'::jsonb
  ) LOOP
    v_blocked:=false;
    BEGIN
      PERFORM public.update_workspace_financial_configuration(
        v_workspace,v_version,v_config||v_result
      );
    EXCEPTION WHEN OTHERS THEN v_blocked:=true;
    END;
    PERFORM pg_temp.assert(v_blocked,'null mandatory configuration value rejected');
  END LOOP;

  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_engine_confirm_deposit(v_workspace,'USDT',0.00000000001);
  EXCEPTION WHEN OTHERS THEN v_blocked:=true;
  END;
  PERFORM pg_temp.assert(v_blocked,'unrepresentable sub-10-decimal amount cannot create zero ledger entries');
  SELECT balance INTO v_before_balance FROM public.wallets
  WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT';

  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_engine_record_performance(
      v_workspace,'investment','10000000-0000-0000-0000-000000000002',
      35,'historical-evidence','historical-contract'
    );
  EXCEPTION WHEN OTHERS THEN v_blocked:=true;
  END;
  PERFORM pg_temp.assert(v_blocked,'historically settled legacy position cannot receive duplicate profit');
  PERFORM public.engine_process_jobs();
  PERFORM pg_temp.assert((SELECT balance=v_before_balance FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'historical duplicate-credit attempt leaves workspace wallet unchanged');

  v_blocked:=false;
  BEGIN UPDATE public.investment_engine_audit SET created_at=clock_timestamp();
  EXCEPTION WHEN OTHERS THEN v_blocked:=true;
  END;
  PERFORM pg_temp.assert(v_blocked,'audit history cannot be rewritten');
  v_blocked:=false;
  BEGIN DELETE FROM public.investment_engine_performance;
  EXCEPTION WHEN OTHERS THEN v_blocked:=true;
  END;
  PERFORM pg_temp.assert(v_blocked,'verified performance provenance cannot be deleted');

  INSERT INTO auth.users(id,email) VALUES(v_editor,'former-editor@test.invalid');
  INSERT INTO public.platform_super_admins(user_id) VALUES(v_editor);
  PERFORM set_config('request.jwt.claim.sub',v_editor::text,true);
  SELECT config,version INTO v_config,v_version
  FROM public.workspace_investment_engine_config WHERE workspace_id=v_workspace;
  v_config:=public.update_workspace_financial_configuration(v_workspace,v_version,v_config);
  DELETE FROM public.platform_super_admins WHERE user_id=v_editor;
  DELETE FROM auth.users WHERE id=v_editor;
  PERFORM pg_temp.assert(EXISTS(SELECT 1 FROM public.investment_engine_audit WHERE actor_id=v_editor),
    'removing an administrator identity does not erase immutable audit history');
END
$$;
