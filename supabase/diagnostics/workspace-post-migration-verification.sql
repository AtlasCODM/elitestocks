-- EliteStocks Phase 1 post-migration verification.
-- READ ONLY and compatible with the Supabase SQL Editor. Run after all five
-- package migrations commit. Compare exact row counts and totals with the saved
-- preflight output. This script does not create, update, or delete anything.

WITH
relation_checks AS (
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.schema_name,x.relation_name),'[]'::jsonb) AS result
  FROM (
    SELECT expected.schema_name,expected.relation_name,
           c.oid IS NOT NULL AS exists,
           c.relkind,
           coalesce(c.relrowsecurity,false) AS rls_enabled,
           coalesce(c.relforcerowsecurity,false) AS force_rls,
           s.n_live_tup AS estimated_live_rows
    FROM (VALUES
      ('public','profiles'),('public','user_roles'),('public','wallets'),
      ('public','transactions'),('public','traders'),('public','investments'),
      ('public','copy_trades'),('public','platform_settings'),
      ('public','investment_engine_config'),('public','investment_engine_audit'),
      ('public','investment_engine_performance'),('public','support_conversations'),
      ('public','support_messages'),('public','workspaces'),('public','workspace_members'),
      ('public','platform_super_admins'),('public','workspace_registration_links'),
      ('public','workspace_registration_claims'),('public','workspace_platform_settings'),
      ('public','workspace_investment_engine_config'),('storage','buckets'),('storage','objects')
    ) AS expected(schema_name,relation_name)
    LEFT JOIN pg_namespace n ON n.nspname=expected.schema_name
    LEFT JOIN pg_class c ON c.relnamespace=n.oid AND c.relname=expected.relation_name
    LEFT JOIN pg_stat_all_tables s ON s.relid=c.oid
  ) x
),
workspace_checks AS (
  SELECT jsonb_build_object(
    'workspace_count',(SELECT count(*) FROM public.workspaces),
    'ws000',(SELECT to_jsonb(w) FROM public.workspaces w
      WHERE w.id='00000000-0000-0000-0000-000000000001'::uuid),
    'ws000_identity_ok',EXISTS(SELECT 1 FROM public.workspaces
      WHERE id='00000000-0000-0000-0000-000000000001'::uuid
        AND slug='elitestocks-primary' AND is_active),
    'ws000_guard_trigger_exists',EXISTS(SELECT 1 FROM pg_trigger
      WHERE tgrelid='public.workspaces'::regclass AND tgname='workspaces_protect_primary'
        AND NOT tgisinternal),
    'active_workspaces_missing_settings',(SELECT count(*) FROM public.workspaces w
      WHERE w.is_active AND NOT EXISTS(SELECT 1 FROM public.workspace_platform_settings s WHERE s.workspace_id=w.id)),
    'active_workspaces_missing_engine_config',(SELECT count(*) FROM public.workspaces w
      WHERE w.is_active AND NOT EXISTS(SELECT 1 FROM public.workspace_investment_engine_config c WHERE c.workspace_id=w.id)),
    'active_workspaces_missing_registration_link',(SELECT count(*) FROM public.workspaces w
      WHERE w.is_active AND NOT EXISTS(SELECT 1 FROM public.workspace_registration_links l
        WHERE l.workspace_id=w.id AND l.revoked_at IS NULL
          AND (l.expires_at IS NULL OR l.expires_at>clock_timestamp()))),
    'registration_links',(SELECT count(*) FROM public.workspace_registration_links),
    'unconsumed_registration_claims',(SELECT count(*) FROM public.workspace_registration_claims
      WHERE consumed_at IS NULL AND expires_at>clock_timestamp())
  ) AS result
),
role_checks AS (
  SELECT jsonb_build_object(
    'workspace_members_by_role',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.role),'[]'::jsonb)
      FROM (SELECT role,count(*) AS member_count FROM public.workspace_members GROUP BY role) x),
    'workspace_admins_by_workspace',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.slug),'[]'::jsonb)
      FROM (SELECT w.id,w.slug,w.name,count(*) FILTER(WHERE m.role='workspace_admin') AS admin_count
        FROM public.workspaces w LEFT JOIN public.workspace_members m ON m.workspace_id=w.id
        GROUP BY w.id,w.slug,w.name) x),
    'platform_super_admin_count',(SELECT count(*) FROM public.platform_super_admins),
    'legacy_admin_accounts_missing_super_admin_row',(SELECT count(DISTINCT r.user_id)
      FROM public.user_roles r JOIN auth.users u ON u.id=r.user_id
      WHERE r.role::text='admin' AND NOT EXISTS(
        SELECT 1 FROM public.platform_super_admins s WHERE s.user_id=r.user_id)),
    'super_admin_accounts_missing_auth_identity',(SELECT count(*) FROM public.platform_super_admins s
      LEFT JOIN auth.users u ON u.id=s.user_id WHERE u.id IS NULL),
    'profiles_without_membership',(SELECT count(*) FROM public.profiles p
      WHERE NOT EXISTS(SELECT 1 FROM public.workspace_members m WHERE m.user_id=p.id))
  ) AS result
),
financial_checks AS (
  SELECT jsonb_build_object(
    'profiles',(SELECT count(*) FROM public.profiles),
    'wallet_rows',(SELECT count(*) FROM public.wallets),
    'wallet_balance_total',(SELECT coalesce(sum(balance),0)::text FROM public.wallets),
    'transaction_rows',(SELECT count(*) FROM public.transactions),
    'transaction_amount_total',(SELECT coalesce(sum(amount),0)::text FROM public.transactions),
    'investment_rows',(SELECT count(*) FROM public.investments),
    'investment_principal_total',(SELECT coalesce(sum(amount),0)::text FROM public.investments),
    'copy_trade_rows',(SELECT count(*) FROM public.copy_trades),
    'copy_trade_principal_total',(SELECT coalesce(sum(amount),0)::text FROM public.copy_trades),
    'investment_engine_audit_rows',(SELECT count(*) FROM public.investment_engine_audit),
    'performance_rows',(SELECT count(*) FROM public.investment_engine_performance),
    'performance_profit_total',(SELECT coalesce(sum(profit),0)::text FROM public.investment_engine_performance),
    'workspace_null_wallets',(SELECT count(*) FROM public.wallets WHERE workspace_id IS NULL),
    'workspace_null_transactions',(SELECT count(*) FROM public.transactions WHERE workspace_id IS NULL),
    'workspace_null_investments',(SELECT count(*) FROM public.investments WHERE workspace_id IS NULL),
    'workspace_null_copy_trades',(SELECT count(*) FROM public.copy_trades WHERE workspace_id IS NULL),
    'workspace_null_traders',(SELECT count(*) FROM public.traders WHERE workspace_id IS NULL),
    'workspace_null_audit',(SELECT count(*) FROM public.investment_engine_audit WHERE workspace_id IS NULL),
    'workspace_null_performance',(SELECT count(*) FROM public.investment_engine_performance WHERE workspace_id IS NULL),
    'financial_rows_with_missing_workspace',
      (SELECT count(*) FROM public.wallets f LEFT JOIN public.workspaces w ON w.id=f.workspace_id WHERE f.workspace_id IS NOT NULL AND w.id IS NULL)
      +(SELECT count(*) FROM public.transactions f LEFT JOIN public.workspaces w ON w.id=f.workspace_id WHERE f.workspace_id IS NOT NULL AND w.id IS NULL)
      +(SELECT count(*) FROM public.investments f LEFT JOIN public.workspaces w ON w.id=f.workspace_id WHERE f.workspace_id IS NOT NULL AND w.id IS NULL)
      +(SELECT count(*) FROM public.copy_trades f LEFT JOIN public.workspaces w ON w.id=f.workspace_id WHERE f.workspace_id IS NOT NULL AND w.id IS NULL)
      +(SELECT count(*) FROM public.traders f LEFT JOIN public.workspaces w ON w.id=f.workspace_id WHERE f.workspace_id IS NOT NULL AND w.id IS NULL)
      +(SELECT count(*) FROM public.investment_engine_audit f LEFT JOIN public.workspaces w ON w.id=f.workspace_id WHERE f.workspace_id IS NOT NULL AND w.id IS NULL)
      +(SELECT count(*) FROM public.investment_engine_performance f LEFT JOIN public.workspaces w ON w.id=f.workspace_id WHERE f.workspace_id IS NOT NULL AND w.id IS NULL),
    'workspaces_with_null_wallet_key_default',(SELECT count(*) FROM information_schema.columns
      WHERE table_schema='public' AND table_name='wallets' AND column_name='workspace_id'
        AND column_default IS NOT NULL),
    'workspace_engine_config_rows',(SELECT count(*) FROM public.workspace_investment_engine_config),
    'workspace_settings_rows',(SELECT count(*) FROM public.workspace_platform_settings)
  ) AS result
),
support_checks AS (
  SELECT jsonb_build_object(
    'conversation_rows',(SELECT count(*) FROM public.support_conversations),
    'message_rows',(SELECT count(*) FROM public.support_messages),
    'message_conversation_workspace_mismatches',(SELECT count(*) FROM public.support_messages m
      JOIN public.support_conversations c ON c.id=m.conversation_id
      WHERE m.workspace_id IS DISTINCT FROM c.workspace_id),
    'workspace_pair_fk_exists',EXISTS(SELECT 1 FROM pg_constraint
      WHERE conrelid='public.support_messages'::regclass
        AND conname='support_messages_conversation_workspace_fkey'),
    'workspace_unique_active_index_exists',EXISTS(SELECT 1 FROM pg_indexes
      WHERE schemaname='public' AND indexname='support_one_active_conversation_per_workspace_user'),
    'authenticated_can_insert_support_messages',has_table_privilege('authenticated','public.support_messages','INSERT'),
    'authenticated_can_insert_support_conversations',has_table_privilege('authenticated','public.support_conversations','INSERT'),
    'authenticated_can_read_support_messages',has_table_privilege('authenticated','public.support_messages','SELECT'),
    'authenticated_can_read_support_conversations',has_table_privilege('authenticated','public.support_conversations','SELECT')
  ) AS result
),
privilege_checks AS (
  SELECT jsonb_build_object(
    'authenticated_can_use_workspace_investment',has_function_privilege('authenticated',
      'public.workspace_engine_create_investment(uuid,text,numeric)','EXECUTE'),
    'authenticated_can_use_workspace_deposit',has_function_privilege('authenticated',
      'public.workspace_engine_confirm_deposit(uuid,public.asset_type,numeric)','EXECUTE'),
    'service_role_can_process_tenant_jobs',has_function_privilege('service_role',
      'public.engine_process_jobs()','EXECUTE'),
    'authenticated_cannot_use_legacy_global_investment',NOT has_function_privilege('authenticated',
      'public.engine_create_investment(uuid,text,numeric)','EXECUTE'),
    'authenticated_can_use_investment_configuration',has_function_privilege('authenticated',
      'public.get_investment_configuration()','EXECUTE'),
    'anon_cannot_use_investment_configuration',NOT has_function_privilege('anon',
      'public.get_investment_configuration()','EXECUTE'),
    'authenticated_can_use_is_admin',has_function_privilege('authenticated','public.is_admin(uuid)','EXECUTE'),
    'anon_cannot_use_is_admin',NOT has_function_privilege('anon','public.is_admin(uuid)','EXECUTE'),
    'authenticated_can_create_workspace',has_function_privilege('authenticated','public.create_workspace(text,text)','EXECUTE'),
    'anon_cannot_create_workspace',NOT has_function_privilege('anon','public.create_workspace(text,text)','EXECUTE'),
    'anon_can_resolve_registration_link',has_function_privilege('anon',
      'public.resolve_workspace_registration_link(text)','EXECUTE'),
    'authenticated_can_claim_registration',has_function_privilege('authenticated',
      'public.claim_workspace_registration(text)','EXECUTE'),
    'authenticated_cannot_read_super_admin_table',NOT has_table_privilege('authenticated',
      'public.platform_super_admins','SELECT'),
    'authenticated_cannot_read_registration_tokens',NOT has_table_privilege('authenticated',
      'public.workspace_registration_links','SELECT'),
    'authenticated_cannot_read_registration_claims',NOT has_table_privilege('authenticated',
      'public.workspace_registration_claims','SELECT')
  ) AS result
),
function_checks AS (
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.signature),'[]'::jsonb) AS result
  FROM (
    SELECT p.oid::regprocedure::text AS signature,p.prosecdef AS security_definer,
           pg_get_userbyid(p.proowner) AS owner,p.proacl AS acl,
           p.proconfig AS configuration,pg_get_function_result(p.oid) AS return_type
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname IN (
      'is_admin','is_super_admin','workspace_member_role','workspace_is_admin','workspace_has_access',
      'get_investment_configuration',
      'resolve_workspace_access','set_workspace_context','create_workspace','list_workspaces',
      'appoint_workspace_admin_by_email','revoke_workspace_admin_by_email',
      'get_workspace_registration_link','resolve_workspace_registration_link',
      'claim_workspace_registration','get_workspace_financial_configuration',
      'update_workspace_financial_configuration','workspace_engine_create_investment',
      'workspace_engine_create_copy_trade','workspace_engine_confirm_deposit',
      'workspace_engine_create_withdrawal','workspace_engine_cancel_position',
      'workspace_engine_record_performance','engine_process_jobs',
      'support_get_or_create_conversation','support_send_message','support_mark_read',
      'support_resolve_conversation'
    )
  ) x
),
policy_checks AS (
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.schemaname,x.tablename,x.policyname),'[]'::jsonb) AS result
  FROM (SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check
        FROM pg_policies WHERE schemaname IN ('public','storage')) x
),
index_checks AS (
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.schemaname,x.tablename,x.indexname),'[]'::jsonb) AS result
  FROM (SELECT schemaname,tablename,indexname,indexdef FROM pg_indexes
        WHERE schemaname IN ('public','storage')
          AND tablename IN ('workspaces','workspace_members','platform_super_admins',
            'workspace_registration_links','workspace_registration_claims',
            'workspace_platform_settings','workspace_investment_engine_config',
            'wallets','transactions','investments','copy_trades',
            'investment_engine_audit','investment_engine_performance',
            'support_conversations','support_messages','objects')) x
),
migration_history_checks AS (
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.schema_name,x.relation_name),'[]'::jsonb) AS result
  FROM (
    SELECT n.nspname AS schema_name,c.relname AS relation_name,c.relkind
    FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE c.relname IN ('schema_migrations','migrations')
  ) x
)
SELECT section,result
FROM (
  SELECT 'relations'::text AS section,result FROM relation_checks
  UNION ALL SELECT 'workspace_invariants',result FROM workspace_checks
  UNION ALL SELECT 'roles_and_memberships',result FROM role_checks
  UNION ALL SELECT 'financial_data_and_tenant_keys',result FROM financial_checks
  UNION ALL SELECT 'support_isolation',result FROM support_checks
  UNION ALL SELECT 'expected_privileges',result FROM privilege_checks
  UNION ALL SELECT 'security_definer_functions',result FROM function_checks
  UNION ALL SELECT 'rls_policies',result FROM policy_checks
  UNION ALL SELECT 'indexes',result FROM index_checks
  UNION ALL SELECT 'migration_history_relations',result FROM migration_history_checks
) checks
ORDER BY section;
