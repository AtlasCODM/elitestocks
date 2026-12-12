\set VERBOSITY verbose
CREATE FUNCTION pg_temp.assert(ok boolean, message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION 'ASSERTION FAILED: %',message; END IF;
  RAISE NOTICE 'PASS: %',message;
END $$;

SELECT pg_temp.assert(
  (SELECT amount=432.1234567890 AND profit_pct=17.123 AND duration_days=9
      AND plan_tier='Legacy special contract' AND created_at='2026-11-01T12:34:56Z'
      AND matures_at='2099-11-10T12:34:56Z' AND status='active'
   FROM public.investments WHERE id='10000000-0000-0000-0000-000000000001'),
  'legacy investment terms and timestamps remain unchanged'
);
SELECT pg_temp.assert(
  (SELECT amount=135 AND metadata='{"legacy":true}'::jsonb
   FROM public.transactions WHERE id='20000000-0000-0000-0000-000000000001'),
  'historical ledger row remains unchanged'
);
SELECT pg_temp.assert(
  (SELECT count(*)=4 FROM public.wallets WHERE workspace_id='00000000-0000-0000-0000-000000000001'
    AND user_id='00000000-0000-0000-0000-000000000002'),
  'existing account retains its four primary-workspace wallets'
);
SELECT pg_temp.assert(
  (SELECT balance=100000 FROM public.wallets WHERE workspace_id='00000000-0000-0000-0000-000000000001'
    AND user_id='00000000-0000-0000-0000-000000000002' AND asset='USDT'),
  'existing financial balance is preserved before isolated test mutations'
);

DO $$
DECLARE
  v_ws0 uuid := '00000000-0000-0000-0000-000000000001';
  v_user uuid := '00000000-0000-0000-0000-000000000002';
  v_admin uuid := '00000000-0000-0000-0000-000000000001';
  v_other uuid := '00000000-0000-0000-0000-000000000003';
  v_workspace uuid;
  v_workspace2 uuid;
  v_config jsonb;
  v_version integer;
  v_before numeric;
  v_result jsonb;
  v_position uuid;
  v_copy uuid;
  v_deposit uuid;
  v_withdrawal uuid;
  v_link jsonb;
  v_claim jsonb;
  v_token text;
  v_replay_failed boolean;
  v_blocked boolean;
  v_audit_count integer;
BEGIN
  v_workspace := v_ws0;
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  PERFORM pg_temp.assert(NOT public.workspace_has_access(v_ws0,v_admin),
    'authenticated callers cannot probe membership as another user');
  PERFORM pg_temp.assert(NOT public.workspace_is_admin(v_ws0,v_user),
    'a WS-000 customer has no administrator authority');

  SELECT config,version INTO v_config,v_version
    FROM public.workspace_investment_engine_config WHERE workspace_id=v_workspace;
  BEGIN
    PERFORM public.update_workspace_financial_configuration(v_workspace,v_version,v_config);
    RAISE EXCEPTION 'non-admin configuration update succeeded';
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM='non-admin configuration update succeeded' THEN RAISE; END IF;
  END;
  PERFORM pg_temp.assert(true,'customer configuration update is rejected server-side');

  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  v_config:=jsonb_set(v_config,'{minInvestment}','100');
  v_config:=jsonb_set(v_config,'{maxInvestment}','2000');
  v_config:=jsonb_set(v_config,'{minDeposit}','5');
  v_config:=jsonb_set(v_config,'{maxDeposit}','500');
  v_config:=jsonb_set(v_config,'{minWithdrawal}','20');
  v_config:=jsonb_set(v_config,'{maxWithdrawal}','600');
  v_config:=jsonb_set(v_config,'{calculationInterval}','"hourly"');
  v_config:=jsonb_set(v_config,'{plans,0,profitPct}','12');
  v_config:=jsonb_set(v_config,'{plans,0,days}','2');
  v_config:=public.update_workspace_financial_configuration(v_workspace,v_version,v_config);
  PERFORM pg_temp.assert((v_config->>'version')::integer=v_version+1,
    'workspace configuration update increments its version');
  SELECT count(*) INTO v_audit_count FROM public.investment_engine_audit WHERE workspace_id=v_workspace;
  PERFORM pg_temp.assert(v_audit_count>=1,'workspace configuration change creates an audit record');

  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  SELECT balance INTO v_before FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT';
  BEGIN
    PERFORM public.workspace_engine_create_investment(v_workspace,'Starter 3D',99);
    RAISE EXCEPTION 'below-limit investment succeeded';
  EXCEPTION WHEN OTHERS THEN IF SQLERRM='below-limit investment succeeded' THEN RAISE; END IF; END;
  PERFORM pg_temp.assert((SELECT balance=v_before FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'rejected investment leaves the workspace wallet unchanged');
  v_result:=public.workspace_engine_create_investment(v_workspace,'Starter 3D',1000);
  v_position:=(v_result->>'id')::uuid;
  PERFORM pg_temp.assert((SELECT balance=v_before-1000 FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'investment debits only the selected workspace wallet');
  PERFORM pg_temp.assert((SELECT profit_pct=12 AND duration_days=2 AND calculation_interval='hourly'
      AND config_version=(v_config->>'version')::integer FROM public.investments WHERE id=v_position),
    'investment snapshots the workspace config version and terms');
  PERFORM pg_temp.assert((SELECT count(*)=1 FROM public.transactions
    WHERE workspace_id=v_workspace AND reference_id=v_position AND type='investment'),
    'investment ledger entry is atomic and workspace-scoped');

  PERFORM set_config('request.jwt.claim.sub',v_other::text,true);
  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_engine_cancel_position(v_workspace,v_position,'investment');
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'another customer cannot cancel the position');
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  PERFORM public.workspace_engine_cancel_position(v_workspace,v_position,'investment');
  PERFORM public.workspace_engine_cancel_position(v_workspace,v_position,'investment');
  PERFORM pg_temp.assert((SELECT balance=v_before FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'repeated cancellation returns principal once');
  PERFORM pg_temp.assert((SELECT count(*)=1 FROM public.transactions
    WHERE workspace_id=v_workspace AND reference_id=v_position AND type='return'),
    'cancellation writes one workspace-scoped return row');

  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_engine_confirm_deposit(v_workspace,'USDT',4);
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'deposit below the workspace minimum is rejected');
  v_result:=public.workspace_engine_confirm_deposit(v_workspace,'USDT',100);
  v_deposit:=(v_result->>'id')::uuid;
  PERFORM pg_temp.assert((SELECT status='pending_confirmation' AND address='test-usdt-address'
    FROM public.transactions WHERE id=v_deposit AND workspace_id=v_workspace),
    'deposit uses the workspace address and remains pending review');
  UPDATE public.transactions SET created_at=clock_timestamp()-interval '10 minutes'
    WHERE id=v_deposit AND workspace_id=v_workspace;
  PERFORM public.engine_process_jobs();
  PERFORM public.engine_process_jobs();
  PERFORM pg_temp.assert((SELECT balance=v_before FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'elapsed time does not credit an unverified deposit');
  PERFORM pg_temp.assert((SELECT status='pending_confirmation' FROM public.transactions
    WHERE id=v_deposit AND workspace_id=v_workspace),
    'unverified deposit remains pending administrator review');

  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_engine_create_withdrawal(v_workspace,'USDT',19,'destination-address');
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'withdrawal below workspace minimum is rejected');
  v_result:=public.workspace_engine_create_withdrawal(v_workspace,'USDT',30,'destination-address');
  v_withdrawal:=(v_result->>'id')::uuid;
  PERFORM pg_temp.assert((SELECT balance=v_before-30 FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'withdrawal debits only the selected workspace wallet');
  UPDATE public.transactions SET created_at=clock_timestamp()-interval '10 minutes'
    WHERE id=v_withdrawal AND workspace_id=v_workspace;
  PERFORM public.engine_process_jobs();
  PERFORM public.engine_process_jobs();
  PERFORM pg_temp.assert((SELECT status='pending' FROM public.transactions
    WHERE id=v_withdrawal AND workspace_id=v_workspace),
    'elapsed time never marks an external payout successful');
  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_admin_update_transaction(v_workspace,v_withdrawal,NULL);
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'null transaction action is rejected without changing a withdrawal');
  PERFORM public.workspace_admin_update_transaction(v_workspace,v_withdrawal,'decline');
  PERFORM pg_temp.assert((SELECT balance=v_before FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'administrator decline refunds a reserved withdrawal once');

  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  SELECT config,version INTO v_config,v_version FROM public.workspace_investment_engine_config
    WHERE workspace_id=v_workspace;
  v_config:=jsonb_set(v_config,'{plans,0,enabled}','true');
  v_config:=public.update_workspace_financial_configuration(v_workspace,v_version,v_config);
  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  v_result:=public.workspace_engine_create_investment(v_workspace,'Starter 3D',1000);
  v_position:=(v_result->>'id')::uuid;
  UPDATE public.investments SET matures_at=clock_timestamp()-interval '1 second',
    created_at=clock_timestamp()-interval '2 days' WHERE id=v_position AND workspace_id=v_workspace;
  PERFORM public.engine_process_jobs();
  PERFORM public.engine_process_jobs();
  PERFORM pg_temp.assert((SELECT balance=v_before FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'maturity releases principal once without projected profit');
  PERFORM pg_temp.assert((SELECT status='matured' AND credited_profit=0 FROM public.investments
    WHERE id=v_position AND workspace_id=v_workspace),
    'matured position retains zero unverified profit');
  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  PERFORM public.workspace_engine_record_performance(v_workspace,'investment',v_position,25,
    'audit:verified-trades-1','contract:terms-1');
  PERFORM public.engine_process_jobs();
  PERFORM public.engine_process_jobs();
  PERFORM pg_temp.assert((SELECT balance=v_before+25 FROM public.wallets
    WHERE workspace_id=v_workspace AND user_id=v_user AND asset='USDT'),
    'only verified actual profit is credited once');
  PERFORM pg_temp.assert((SELECT credited_profit=25 FROM public.investments
    WHERE id=v_position AND workspace_id=v_workspace),
    'credited profit matches the verified evidence record');
  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_engine_record_performance(v_workspace,'investment',v_position,50,
      'audit:duplicate','contract:terms-1');
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'duplicate performance verification is rejected');
  PERFORM pg_temp.assert((SELECT count(*)=1 FROM public.transactions
    WHERE workspace_id=v_workspace AND reference_id='10000000-0000-0000-0000-000000000002'),
    'historically matured investment was not settled twice');

  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  v_result:=public.workspace_engine_create_copy_trade(v_workspace,
    (SELECT id FROM public.traders WHERE workspace_id=v_workspace ORDER BY name LIMIT 1),100);
  v_copy:=(v_result->>'id')::uuid;
  PERFORM public.workspace_engine_cancel_position(v_workspace,v_copy,'copy_trade');
  PERFORM pg_temp.assert((SELECT status='cancelled' FROM public.copy_trades
    WHERE id=v_copy AND workspace_id=v_workspace),
    'copy-trading workflow remains available inside the workspace');

  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  SELECT config,version INTO v_config,v_version FROM public.workspace_investment_engine_config
    WHERE workspace_id=v_workspace;
  PERFORM public.update_workspace_financial_settings(v_workspace,'test-btc-address','test-eth-address',
    'test-sol-address','test-usdt-address',21,601);
  SELECT config,version INTO v_config,v_version FROM public.workspace_investment_engine_config
    WHERE workspace_id=v_workspace;
  PERFORM pg_temp.assert((v_config->>'minWithdrawal')::numeric=21
    AND (v_config->>'maxWithdrawal')::numeric=601,
    'workspace wallet-address settings synchronize withdrawal limits');
  PERFORM pg_temp.assert((SELECT count(*)>=v_audit_count+2 FROM public.investment_engine_audit
    WHERE workspace_id=v_workspace),
    'workspace settings writes are retained in immutable financial audit history');

  v_workspace2:=(public.create_workspace('local-phase1-isolation','Local isolation test')).id;
  PERFORM pg_temp.assert((SELECT count(*)=4 AND bool_and(balance=0) FROM public.wallets
    WHERE workspace_id=v_workspace2 AND user_id=v_admin),
    'new workspace admin receives only explicitly initialized zero-balance wallets');
  PERFORM public.appoint_workspace_admin_by_email(v_workspace2,'other@test.invalid');
  PERFORM pg_temp.assert((SELECT role='workspace_admin' FROM public.workspace_members
    WHERE workspace_id=v_workspace2 AND user_id=v_other),
    'platform super-admin can appoint an existing account to one workspace');
  PERFORM public.revoke_workspace_admin_by_email(v_workspace2,'other@test.invalid');
  PERFORM pg_temp.assert((SELECT role='customer' FROM public.workspace_members
    WHERE workspace_id=v_workspace2 AND user_id=v_other),
    'administrator revocation preserves the identity and demotes only that workspace role');

  PERFORM set_config('request.jwt.claim.sub',v_user::text,true);
  PERFORM pg_temp.assert(NOT public.workspace_has_access(v_workspace2,v_user),
    'workspace membership is not inherited from another workspace');
  v_blocked:=false;
  BEGIN
    PERFORM public.workspace_engine_confirm_deposit(v_workspace2,'USDT',25);
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'cross-workspace financial RPC is rejected');

  PERFORM set_config('request.jwt.claim.sub',v_admin::text,true);
  v_link:=public.get_workspace_registration_link(v_workspace2);
  v_token:=v_link->>'token';
  PERFORM pg_temp.assert((public.resolve_workspace_registration_link(v_token)->>'workspaceId')::uuid=v_workspace2,
    'workspace registration token resolves only to its active workspace');
  v_claim:=public.claim_workspace_registration(v_token);
  INSERT INTO auth.users(id,email,raw_user_meta_data)
    VALUES('00000000-0000-0000-0000-000000000010','invited@test.invalid',
      jsonb_build_object('display_name','Invited Customer','registration_claim',v_claim->>'claimToken'));
  PERFORM pg_temp.assert((SELECT role='customer' FROM public.workspace_members
    WHERE workspace_id=v_workspace2 AND user_id='00000000-0000-0000-0000-000000000010'),
    'registration claim creates customer membership in the intended workspace');
  PERFORM pg_temp.assert((SELECT count(*)=4 AND bool_and(balance=0) FROM public.wallets
    WHERE workspace_id=v_workspace2 AND user_id='00000000-0000-0000-0000-000000000010'),
    'registration initializes exactly four zero-balance workspace wallets');
  v_replay_failed:=false;
  BEGIN
    INSERT INTO auth.users(id,email,raw_user_meta_data)
      VALUES('00000000-0000-0000-0000-000000000011','replay@test.invalid',
        jsonb_build_object('display_name','Replay Attempt','registration_claim',v_claim->>'claimToken'));
  EXCEPTION WHEN OTHERS THEN v_replay_failed:=true; END;
  PERFORM pg_temp.assert(v_replay_failed,'registration claims cannot be replayed');

  UPDATE public.workspaces SET is_active=false WHERE id=v_workspace2;
  PERFORM pg_temp.assert(NOT public.workspace_has_access(v_workspace2,v_admin)
    AND NOT public.workspace_is_admin(v_workspace2,v_admin),
    'inactive workspace denies access even to a platform super-admin');
  v_blocked:=false;
  BEGIN
    PERFORM public.create_workspace_registration_link(v_workspace2,NULL);
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'inactive workspace registration links cannot be rotated');

  v_blocked:=false;
  BEGIN
    UPDATE public.workspaces SET is_active=false WHERE id=v_ws0;
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'WS-000 cannot be disabled');
  v_blocked:=false;
  BEGIN
    DELETE FROM public.workspaces WHERE id=v_ws0;
  EXCEPTION WHEN OTHERS THEN v_blocked:=true; END;
  PERFORM pg_temp.assert(v_blocked,'WS-000 cannot be deleted');
END $$;

SELECT pg_temp.assert(
  NOT has_function_privilege('anon','public.workspace_engine_create_investment(uuid,text,numeric)','EXECUTE')
  AND has_function_privilege('authenticated','public.workspace_engine_create_investment(uuid,text,numeric)','EXECUTE'),
  'financial RPC is callable only by authenticated requests that pass workspace authorization'
);
SELECT pg_temp.assert(NOT has_table_privilege('authenticated','public.investment_engine_config','UPDATE'),
  'authenticated users cannot update the legacy global configuration table');
SELECT pg_temp.assert(NOT has_table_privilege('authenticated','public.investment_engine_audit','DELETE'),
  'authenticated users cannot delete financial audit history');
SELECT pg_temp.assert(NOT has_column_privilege('authenticated','public.profiles','status','UPDATE'),
  'authenticated users cannot edit profile status');
SELECT pg_temp.assert(has_column_privilege('authenticated','public.profiles','display_name','UPDATE'),
  'authenticated users may still edit their own display name');
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',false);
DO $$
BEGIN
  IF EXISTS(SELECT 1 FROM public.wallets WHERE user_id<>'00000000-0000-0000-0000-000000000002') THEN
    RAISE EXCEPTION 'cross-user wallet leak';
  END IF;
  IF EXISTS(SELECT 1 FROM public.transactions WHERE user_id<>'00000000-0000-0000-0000-000000000002') THEN
    RAISE EXCEPTION 'cross-user transaction leak';
  END IF;
END $$;
SELECT pg_temp.assert(NOT public.is_admin('00000000-0000-0000-0000-000000000001'),
  'authenticated users cannot probe another account platform authority');
RESET ROLE;
SELECT pg_temp.assert(true,'authenticated ownership RLS protects wallet and ledger reads');

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.role','authenticated',false);
SELECT set_config('request.jwt.claim.sub','',false);
DO $$
BEGIN
  IF public.is_super_admin('00000000-0000-0000-0000-000000000001')
     OR public.is_admin('00000000-0000-0000-0000-000000000001')
     OR public.workspace_has_access('00000000-0000-0000-0000-000000000001',
       '00000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'authenticated JWT without a subject can probe another identity';
  END IF;
END $$;
RESET ROLE;
SELECT pg_temp.assert(
  (SELECT bool_and(c.relrowsecurity) FROM pg_class c
   WHERE c.oid IN ('public.workspaces'::regclass,'public.workspace_members'::regclass,
     'public.wallets'::regclass,'public.transactions'::regclass,'public.investments'::regclass,
     'public.copy_trades'::regclass,'public.traders'::regclass,
     'public.support_conversations'::regclass,'public.support_messages'::regclass)),
  'workspace, financial, and support relations have RLS enabled'
);
SELECT pg_temp.assert(
  NOT has_table_privilege('authenticated','public.support_messages','INSERT')
    AND NOT has_table_privilege('authenticated','public.support_conversations','INSERT'),
  'authenticated clients cannot bypass support RPC sender-role checks'
);
