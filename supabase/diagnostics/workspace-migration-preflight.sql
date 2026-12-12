-- EliteStocks Phase 1 workspace migration preflight.
-- READ ONLY: run against the confirmed EliteStocks Supabase project before any
-- migration. PostgreSQL only; no psql commands, DDL or DML. Stop if the expected
-- base schema is absent or incompatible. Record the financial baseline results.

-- Migration-history discovery. Manual SQL Editor execution may not register
-- migration files, so also compare the schema and functions listed below.
SELECT n.nspname AS schema_name,
       c.relname AS relation_name,
       c.relkind,
       CASE
         WHEN n.nspname = 'supabase_migrations' AND c.relname = 'schema_migrations'
           THEN 'Supabase migration history; inspect applied versions'
         WHEN c.relname IN ('schema_migrations','migrations')
           THEN 'migration-like relation; verify ownership and semantics'
         ELSE 'unrelated matching relation'
       END AS interpretation
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE c.relname IN ('schema_migrations','migrations')
ORDER BY n.nspname,c.relname;

-- Expected base and tenant relations. Missing relations do not abort this query.
SELECT n.nspname AS schema_name,
       c.relname AS relation_name,
       c.relkind,
       c.relrowsecurity AS rls_enabled,
       c.relforcerowsecurity AS force_rls,
       s.n_live_tup AS estimated_live_rows
FROM (VALUES
  ('public','profiles'),('public','user_roles'),('public','wallets'),
  ('public','transactions'),('public','traders'),('public','investments'),
  ('public','copy_trades'),('public','platform_settings'),
  ('public','investment_engine_config'),('public','investment_engine_audit'),
  ('public','investment_engine_performance'),('public','support_conversations'),
  ('public','support_messages'),('public','workspaces'),('public','workspace_members'),
  ('storage','objects'),('storage','buckets')
) AS expected(schema_name,relation_name)
LEFT JOIN pg_namespace n ON n.nspname=expected.schema_name
LEFT JOIN pg_class c ON c.relnamespace=n.oid AND c.relname=expected.relation_name
LEFT JOIN pg_stat_all_tables s ON s.relid=c.oid
ORDER BY expected.schema_name,expected.relation_name;

-- Exact columns, defaults, and nullability for expected existing tables.
SELECT table_name,ordinal_position,column_name,data_type,udt_name,is_nullable,column_default
FROM information_schema.columns
WHERE table_schema='public'
  AND table_name IN (
    'profiles','user_roles','wallets','transactions','traders','investments',
    'copy_trades','platform_settings','investment_engine_config',
    'investment_engine_audit','investment_engine_performance',
    'support_conversations','support_messages','workspaces','workspace_members'
  )
ORDER BY table_name,ordinal_position;

-- Constraints, indexes, triggers, and their definitions.
SELECT n.nspname AS schema_name,c.relname AS relation_name,con.conname,
       pg_get_constraintdef(con.oid) AS definition
FROM pg_constraint con
JOIN pg_class c ON c.oid=con.conrelid
JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public'
  AND c.relname IN (
    'profiles','user_roles','wallets','transactions','traders','investments',
    'copy_trades','platform_settings','investment_engine_config',
    'investment_engine_audit','investment_engine_performance',
    'support_conversations','support_messages','workspaces','workspace_members'
  )
ORDER BY relation_name,con.conname;

SELECT schemaname,tablename,indexname,indexdef
FROM pg_indexes
WHERE schemaname IN ('public','storage')
  AND tablename IN (
    'profiles','user_roles','wallets','transactions','traders','investments',
    'copy_trades','platform_settings','investment_engine_config',
    'investment_engine_audit','investment_engine_performance',
    'support_conversations','support_messages','objects','buckets',
    'workspaces','workspace_members'
  )
ORDER BY schemaname,tablename,indexname;

SELECT event_object_schema AS schema_name,event_object_table AS table_name,
       trigger_name,event_manipulation,action_timing,action_statement
FROM information_schema.triggers
WHERE event_object_schema IN ('public','storage')
  AND event_object_table IN (
    'profiles','user_roles','wallets','transactions','traders','investments',
    'copy_trades','platform_settings','investment_engine_config',
    'investment_engine_audit','investment_engine_performance',
    'support_conversations','support_messages','objects','buckets',
    'workspaces','workspace_members'
  )
ORDER BY event_object_schema,event_object_table,trigger_name,event_manipulation;

-- Existing function definitions, owners, and ACLs. Compare all overloads and
-- explicit non-standard grants with the checked-in caller/migration contract.
SELECT p.oid::regprocedure AS signature,n.nspname AS schema_name,
       p.prosecdef AS security_definer,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       pg_get_function_result(p.oid) AS return_type,
       pg_get_userbyid(p.proowner) AS owner,p.proacl AS acl,
       p.proconfig AS configuration,pg_get_functiondef(p.oid) AS definition
FROM pg_proc p
JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname IN ('public','auth')
  AND p.proname IN (
    'uid','role','get_investment_configuration','is_admin','is_super_admin',
    'workspace_member_role','workspace_is_admin','workspace_has_access',
    'resolve_workspace_access','set_workspace_context','create_workspace',
    'create_workspace_registration_link','get_workspace_registration_link',
    'resolve_workspace_registration_link','claim_workspace_registration',
    'appoint_workspace_admin','appoint_workspace_admin_by_email',
    'revoke_workspace_admin','revoke_workspace_admin_by_email','list_workspaces',
    'list_my_workspaces','list_workspace_customers','add_workspace_customer',
    'add_workspace_customer_by_email','remove_workspace_customer',
    'engine_update_configuration','engine_create_investment',
    'engine_create_copy_trade','engine_confirm_deposit','engine_create_withdrawal',
    'engine_cancel_position','engine_record_performance','engine_process_jobs',
    'admin_update_transaction','admin_update_settings',
    'support_get_or_create_conversation','support_send_message',
    'support_mark_read','support_resolve_conversation','handle_new_user',
    'current_workspace_id','workspace_has_access','set_workspace_context'
  )
ORDER BY p.proname,p.oid::regprocedure::text;

SELECT schemaname,tablename,policyname,permissive,roles,cmd,qual,with_check
FROM pg_policies
WHERE schemaname IN ('public','storage')
ORDER BY schemaname,tablename,policyname;

SELECT routine_schema,routine_name,specific_name,grantee,privilege_type
FROM information_schema.routine_privileges
WHERE routine_schema IN ('public','auth')
  AND routine_name IN (
    'get_investment_configuration','is_admin','is_super_admin','workspace_member_role',
    'workspace_is_admin','workspace_has_access','resolve_workspace_access',
    'set_workspace_context','create_workspace','create_workspace_registration_link',
    'get_workspace_registration_link','resolve_workspace_registration_link',
    'claim_workspace_registration','appoint_workspace_admin','appoint_workspace_admin_by_email',
    'revoke_workspace_admin','revoke_workspace_admin_by_email','list_workspaces',
    'list_my_workspaces','list_workspace_customers','add_workspace_customer',
    'add_workspace_customer_by_email','remove_workspace_customer',
    'uid','role','engine_update_configuration','engine_create_investment',
    'engine_create_copy_trade','engine_confirm_deposit','engine_create_withdrawal',
    'engine_cancel_position','engine_record_performance','engine_process_jobs',
    'admin_update_transaction','admin_update_settings',
    'support_get_or_create_conversation','support_send_message',
    'support_mark_read','support_resolve_conversation'
  )
ORDER BY routine_name,grantee,privilege_type;

-- Direct table grants can bypass row policies if RLS is disabled or a role has
-- more privileges than intended. Review every grantee before proceeding.
SELECT grantee,table_schema,table_name,privilege_type,is_grantable
FROM information_schema.table_privileges
WHERE table_schema IN ('public','storage')
  AND table_name IN (
    'workspaces','workspace_members','platform_super_admins','workspace_registration_links',
    'workspace_registration_claims','wallets','transactions','investments','copy_trades',
    'traders','investment_engine_audit','investment_engine_performance',
    'workspace_platform_settings','workspace_investment_engine_config',
    'support_conversations','support_messages','objects'
  )
ORDER BY table_schema,table_name,grantee,privilege_type;

-- Existing platform-wide admin identities are the migration's super-admin
-- bootstrap source. Confirm these are the intended people before execution.
SELECT ur.user_id,ur.role::text AS legacy_global_role,u.email,
       u.raw_app_meta_data,u.raw_user_meta_data
FROM public.user_roles ur
LEFT JOIN auth.users u ON u.id=ur.user_id
WHERE ur.role::text='admin'
ORDER BY ur.user_id;

-- Exact baseline totals for later comparison. These queries require the base
-- financial tables above; if any is missing, stop and resolve the schema drift.
SELECT 'profiles' AS data_set,count(*)::bigint AS row_count,NULL::text AS numeric_total
FROM public.profiles
UNION ALL
SELECT 'wallets',count(*),coalesce(sum(balance),0)::text FROM public.wallets
UNION ALL
SELECT 'transactions',count(*),coalesce(sum(amount),0)::text FROM public.transactions
UNION ALL
SELECT 'investments',count(*),coalesce(sum(amount),0)::text FROM public.investments
UNION ALL
SELECT 'copy_trades',count(*),coalesce(sum(amount),0)::text FROM public.copy_trades
UNION ALL
SELECT 'investment_engine_audit',count(*),NULL::text FROM public.investment_engine_audit
UNION ALL
SELECT 'investment_engine_performance',count(*),coalesce(sum(profit),0)::text
FROM public.investment_engine_performance
UNION ALL
SELECT 'support_conversations',count(*),NULL::text FROM public.support_conversations
UNION ALL
SELECT 'support_messages',count(*),NULL::text FROM public.support_messages
ORDER BY data_set;

-- Historical-engine backfill checks. Existing audit/performance provenance is
-- immutable; verify nullable actors and nonempty evidence/contract fields.
SELECT count(*) AS audit_rows,
       count(*) FILTER (WHERE actor_id IS NULL) AS audit_null_actors,
       min(created_at) AS oldest_audit,max(created_at) AS newest_audit
FROM public.investment_engine_audit;

SELECT count(*) AS performance_rows,
       count(*) FILTER (WHERE actor_id IS NULL) AS performance_null_actors,
       count(*) FILTER (WHERE evidence_ref IS NULL OR btrim(evidence_ref)='') AS missing_evidence,
       count(*) FILTER (WHERE contract_ref IS NULL OR btrim(contract_ref)='') AS missing_contract,
       min(created_at) AS oldest_performance,max(created_at) AS newest_performance
FROM public.investment_engine_performance;
