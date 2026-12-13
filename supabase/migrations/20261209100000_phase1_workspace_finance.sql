-- Phase 1 finance.
BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '5min';
DO $preflight$
BEGIN
IF to_regclass('public.workspaces') IS NULL OR to_regclass('public.workspace_members') IS NULL
OR to_regclass('public.wallets') IS NULL OR to_regclass('public.transactions') IS NULL
OR to_regclass('public.investment_engine_config') IS NULL OR to_regclass('public.platform_settings') IS NULL THEN
RAISE EXCEPTION 'Required workspace/financial schema is missing';
END IF;
IF to_regclass('public.investment_engine_audit') IS NULL OR to_regclass('public.investment_engine_performance') IS NULL THEN
RAISE EXCEPTION 'Required engine audit/performance tables are missing';
END IF;
IF to_regclass('public.investments') IS NULL OR to_regclass('public.copy_trades') IS NULL
OR to_regclass('public.traders') IS NULL
OR to_regtype('public.asset_type') IS NULL OR to_regtype('public.tx_status') IS NULL
OR to_regtype('public.investment_status') IS NULL
OR to_regprocedure('public.engine_validate_configuration(jsonb)') IS NULL
OR to_regprocedure('public.engine_require_service_role()') IS NULL
OR to_regprocedure('public.is_super_admin(uuid)') IS NULL
OR to_regprocedure('public.workspace_is_admin(uuid,uuid)') IS NULL
OR to_regprocedure('public.workspace_has_access(uuid,uuid)') IS NULL
OR to_regprocedure('public.workspace_member_role(uuid,uuid)') IS NULL
OR to_regprocedure('public.make_workspace_token()') IS NULL
OR to_regprocedure('public.get_investment_configuration()') IS NULL THEN
RAISE EXCEPTION 'Required migrations 1-3 dependencies are missing';
END IF;
IF (SELECT count(*) FROM public.platform_settings WHERE id=true)<>1
OR (SELECT count(*) FROM public.investment_engine_config WHERE id=true)<>1 THEN
RAISE EXCEPTION 'Expected one legacy platform and investment config row';
END IF;
IF EXISTS(SELECT 1 FROM public.platform_settings ps
WHERE coalesce(nullif(to_jsonb(ps)->>'min_withdrawal','')::numeric,0)<0
OR coalesce(nullif(to_jsonb(ps)->>'max_withdrawal','')::numeric,1000000)<=coalesce(nullif(to_jsonb(ps)->>'min_withdrawal','')::numeric,0))
OR EXISTS(SELECT 1 FROM public.investment_engine_config WHERE config IS NULL OR version IS NULL OR version<0) THEN
RAISE EXCEPTION 'Legacy financial settings or investment configuration are incomplete or invalid';
END IF;
PERFORM public.engine_validate_configuration(config) FROM public.investment_engine_config WHERE id=true;
IF EXISTS (
SELECT 1 FROM pg_policies
WHERE schemaname='public' AND tablename IN (
'wallets','transactions','investments','copy_trades','traders',
'platform_settings','investment_engine_config','investment_engine_audit',
'investment_engine_performance','workspace_platform_settings','workspace_investment_engine_config'
)
AND policyname NOT IN (
'own wallets read','workspace member wallets read','own tx read','workspace member transactions read',
'own investments read','workspace member investments read','own copy read','workspace member copy trades read',
'traders public read','workspace member traders read','workspace public traders read',
'platform settings public read','workspace compatible platform settings read',
'workspace settings member read','workspace engine config member read'
)
) THEN
RAISE EXCEPTION 'Unreviewed financial RLS policy exists; inspect before proceeding';
END IF;
END;
$preflight$;
CREATE TABLE IF NOT EXISTS public.workspace_platform_settings (
workspace_id uuid PRIMARY KEY REFERENCES public.workspaces(id) ON DELETE RESTRICT,
wallet_address text NOT NULL DEFAULT '',
bitcoin_wallet_address text NOT NULL DEFAULT '',
ethereum_wallet_address text NOT NULL DEFAULT '',
solana_wallet_address text NOT NULL DEFAULT '',
usdt_wallet_address text NOT NULL DEFAULT '',
settings jsonb NOT NULL,
min_withdrawal numeric(30,10) NOT NULL DEFAULT 0 CHECK(min_withdrawal>=0),
max_withdrawal numeric(30,10) NOT NULL DEFAULT 1000000 CHECK(max_withdrawal>min_withdrawal),
deposits_enabled boolean NOT NULL DEFAULT true,
withdrawals_enabled boolean NOT NULL DEFAULT true,
updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL
);
CREATE TABLE IF NOT EXISTS public.workspace_investment_engine_config (
workspace_id uuid PRIMARY KEY REFERENCES public.workspaces(id) ON DELETE RESTRICT,
config jsonb NOT NULL,
version integer NOT NULL CHECK(version>=0),
updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL
);
CREATE OR REPLACE FUNCTION public.ws_settings_json_sync()
RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog,public
AS $$
DECLARE v_settings jsonb;
BEGIN
v_settings:=coalesce(to_jsonb(NEW.settings),'{}'::jsonb);
IF jsonb_typeof(v_settings)<>'object' THEN RAISE EXCEPTION 'settings must be a JSON object'; END IF;
v_settings:=v_settings||jsonb_build_object('wallet_address',NEW.wallet_address,'bitcoin_wallet_address',NEW.bitcoin_wallet_address,
'ethereum_wallet_address',NEW.ethereum_wallet_address,'solana_wallet_address',NEW.solana_wallet_address,'usdt_wallet_address',NEW.usdt_wallet_address,
'min_withdrawal',NEW.min_withdrawal,'max_withdrawal',NEW.max_withdrawal,'deposits_enabled',NEW.deposits_enabled,'withdrawals_enabled',NEW.withdrawals_enabled);
NEW.settings:=(jsonb_populate_record(NULL::public.workspace_platform_settings,jsonb_build_object('settings',v_settings))).settings;
RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.ws_settings_json_sync() FROM PUBLIC,anon,authenticated,service_role;
DO $repair_workspace_settings$
DECLARE v_settings_att smallint; v_config_att smallint; v_workspace_att smallint; v_check record;
BEGIN
IF NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='workspace_platform_settings' AND column_name='workspace_id')
AND EXISTS(SELECT 1 FROM public.workspace_platform_settings) THEN
RAISE EXCEPTION 'Existing workspace settings rows lack workspace_id; repair before retrying';
END IF;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS workspace_id uuid;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS wallet_address text;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS bitcoin_wallet_address text;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS ethereum_wallet_address text;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS solana_wallet_address text;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS usdt_wallet_address text;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS settings jsonb;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS min_withdrawal numeric(30,10);
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS max_withdrawal numeric(30,10);
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS deposits_enabled boolean;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS withdrawals_enabled boolean;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS updated_at timestamptz;
ALTER TABLE public.workspace_platform_settings ADD COLUMN IF NOT EXISTS updated_by uuid;
IF (SELECT udt_name FROM information_schema.columns WHERE table_schema='public' AND table_name='workspace_platform_settings' AND column_name='settings') NOT IN ('json','jsonb') THEN RAISE EXCEPTION 'settings must be JSON or JSONB'; END IF;
EXECUTE 'DROP TRIGGER IF EXISTS ws_settings_json_sync ON public.workspace_platform_settings';
EXECUTE 'CREATE TRIGGER ws_settings_json_sync BEFORE INSERT OR UPDATE ON public.workspace_platform_settings FOR EACH ROW EXECUTE FUNCTION public.ws_settings_json_sync()';
IF EXISTS(SELECT 1 FROM (VALUES
('workspace_id','uuid'),('wallet_address','text'),('bitcoin_wallet_address','text'),('ethereum_wallet_address','text'),
('solana_wallet_address','text'),('usdt_wallet_address','text'),('min_withdrawal','numeric'),('max_withdrawal','numeric'),
('deposits_enabled','bool'),('withdrawals_enabled','bool'),('updated_at','timestamptz'),('updated_by','uuid')
) r(column_name,udt_name) LEFT JOIN information_schema.columns c
ON c.table_schema='public' AND c.table_name='workspace_platform_settings' AND c.column_name=r.column_name
WHERE c.column_name IS NULL OR c.udt_name<>r.udt_name) THEN
RAISE EXCEPTION 'Invalid workspace settings column type';
END IF;
UPDATE public.workspace_platform_settings s SET
wallet_address=coalesce(s.wallet_address,coalesce(to_jsonb(ps)->>'wallet_address','')),
bitcoin_wallet_address=coalesce(s.bitcoin_wallet_address,nullif(to_jsonb(ps)->>'bitcoin_wallet_address',''),nullif(to_jsonb(ps)->>'addr_btc',''),''),
ethereum_wallet_address=coalesce(s.ethereum_wallet_address,nullif(to_jsonb(ps)->>'ethereum_wallet_address',''),nullif(to_jsonb(ps)->>'addr_erc20',''),''),
solana_wallet_address=coalesce(s.solana_wallet_address,nullif(to_jsonb(ps)->>'solana_wallet_address',''),nullif(to_jsonb(ps)->>'addr_solana',''),''),
usdt_wallet_address=coalesce(s.usdt_wallet_address,nullif(to_jsonb(ps)->>'usdt_wallet_address',''),nullif(to_jsonb(ps)->>'addr_trc20',''),nullif(to_jsonb(ps)->>'wallet_address',''),''),
min_withdrawal=coalesce(s.min_withdrawal,nullif(to_jsonb(ps)->>'min_withdrawal','')::numeric,0),
max_withdrawal=coalesce(s.max_withdrawal,nullif(to_jsonb(ps)->>'max_withdrawal','')::numeric,1000000),
deposits_enabled=coalesce(s.deposits_enabled,(to_jsonb(ps)->>'deposits_enabled')::boolean,true),
withdrawals_enabled=coalesce(s.withdrawals_enabled,(to_jsonb(ps)->>'withdrawals_enabled')::boolean,true),
updated_at=coalesce(s.updated_at,nullif(to_jsonb(ps)->>'updated_at','')::timestamptz,clock_timestamp())
FROM public.platform_settings ps WHERE ps.id=true;
IF EXISTS(SELECT 1 FROM public.workspace_platform_settings WHERE workspace_id IS NULL OR wallet_address IS NULL
OR bitcoin_wallet_address IS NULL OR ethereum_wallet_address IS NULL OR solana_wallet_address IS NULL OR usdt_wallet_address IS NULL
OR min_withdrawal IS NULL OR max_withdrawal IS NULL OR deposits_enabled IS NULL OR withdrawals_enabled IS NULL
OR updated_at IS NULL OR settings IS NULL OR min_withdrawal<0 OR max_withdrawal<=min_withdrawal) THEN
RAISE EXCEPTION 'Incomplete or invalid workspace settings';
END IF;
ALTER TABLE public.workspace_platform_settings ALTER COLUMN workspace_id SET NOT NULL,
ALTER COLUMN wallet_address SET NOT NULL,ALTER COLUMN wallet_address SET DEFAULT '',
ALTER COLUMN bitcoin_wallet_address SET NOT NULL,ALTER COLUMN bitcoin_wallet_address SET DEFAULT '',
ALTER COLUMN ethereum_wallet_address SET NOT NULL,ALTER COLUMN ethereum_wallet_address SET DEFAULT '',
ALTER COLUMN solana_wallet_address SET NOT NULL,ALTER COLUMN solana_wallet_address SET DEFAULT '',
ALTER COLUMN usdt_wallet_address SET NOT NULL,ALTER COLUMN usdt_wallet_address SET DEFAULT '',
ALTER COLUMN settings SET NOT NULL,
ALTER COLUMN min_withdrawal SET NOT NULL,ALTER COLUMN min_withdrawal SET DEFAULT 0,
ALTER COLUMN max_withdrawal SET NOT NULL,ALTER COLUMN max_withdrawal SET DEFAULT 1000000,
ALTER COLUMN deposits_enabled SET NOT NULL,ALTER COLUMN deposits_enabled SET DEFAULT true,
ALTER COLUMN withdrawals_enabled SET NOT NULL,ALTER COLUMN withdrawals_enabled SET DEFAULT true,
ALTER COLUMN updated_at SET NOT NULL,ALTER COLUMN updated_at SET DEFAULT clock_timestamp();
SELECT attnum INTO v_settings_att FROM pg_attribute WHERE attrelid='public.workspace_platform_settings'::regclass AND attname='workspace_id' AND NOT attisdropped;
SELECT attnum INTO v_workspace_att FROM pg_attribute WHERE attrelid='public.workspaces'::regclass AND attname='id' AND NOT attisdropped;
IF EXISTS(SELECT 1 FROM public.workspace_platform_settings GROUP BY workspace_id HAVING count(*)>1) THEN
RAISE EXCEPTION 'Duplicate workspace settings rows must be reviewed; no rows were removed';
END IF;
IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.workspace_platform_settings'::regclass AND contype IN ('p','u') AND conkey=ARRAY[v_settings_att]::smallint[]) THEN
ALTER TABLE public.workspace_platform_settings ADD CONSTRAINT workspace_platform_settings_workspace_id_key UNIQUE(workspace_id);
END IF;
IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.workspace_platform_settings'::regclass AND contype='f' AND confrelid='public.workspaces'::regclass AND conkey=ARRAY[v_settings_att]::smallint[] AND confkey=ARRAY[v_workspace_att]::smallint[]) THEN
ALTER TABLE public.workspace_platform_settings ADD CONSTRAINT workspace_platform_settings_workspace_id_fkey FOREIGN KEY(workspace_id) REFERENCES public.workspaces(id) ON DELETE RESTRICT;
END IF;
IF NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='workspace_investment_engine_config' AND column_name='workspace_id')
AND EXISTS(SELECT 1 FROM public.workspace_investment_engine_config) THEN
RAISE EXCEPTION 'Existing workspace engine rows lack workspace_id; repair before retrying';
END IF;
ALTER TABLE public.workspace_investment_engine_config ADD COLUMN IF NOT EXISTS workspace_id uuid;
ALTER TABLE public.workspace_investment_engine_config ADD COLUMN IF NOT EXISTS config jsonb;
ALTER TABLE public.workspace_investment_engine_config ADD COLUMN IF NOT EXISTS version integer;
ALTER TABLE public.workspace_investment_engine_config ADD COLUMN IF NOT EXISTS updated_at timestamptz;
ALTER TABLE public.workspace_investment_engine_config ADD COLUMN IF NOT EXISTS updated_by uuid;
IF EXISTS(SELECT 1 FROM (VALUES ('workspace_id','uuid'),('config','jsonb'),('version','int4'),('updated_at','timestamptz'),('updated_by','uuid')) r(column_name,udt_name)
LEFT JOIN information_schema.columns c ON c.table_schema='public' AND c.table_name='workspace_investment_engine_config' AND c.column_name=r.column_name
WHERE c.column_name IS NULL OR c.udt_name<>r.udt_name) THEN
RAISE EXCEPTION 'Incompatible workspace config column types';
END IF;
UPDATE public.workspace_investment_engine_config t SET config=coalesce(t.config,c.config),version=coalesce(t.version,c.version),
updated_at=coalesce(t.updated_at,nullif(to_jsonb(c)->>'updated_at','')::timestamptz,clock_timestamp())
FROM public.investment_engine_config c WHERE c.id=true;
IF EXISTS(SELECT 1 FROM public.workspace_investment_engine_config WHERE workspace_id IS NULL OR config IS NULL OR version IS NULL OR version<0 OR updated_at IS NULL) THEN
RAISE EXCEPTION 'Incomplete or invalid workspace investment configuration';
END IF;
FOR v_check IN SELECT * FROM (VALUES
('workspace_platform_settings','workspace_finance_limits_check','min_withdrawal>=0 AND max_withdrawal>min_withdrawal'),
('workspace_investment_engine_config','workspace_engine_version_check','version>=0')
) AS checks(table_name,constraint_name,expression) LOOP
IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid=format('public.%I',v_check.table_name)::regclass AND conname=v_check.constraint_name) THEN
EXECUTE format('ALTER TABLE public.%I ADD CONSTRAINT %I CHECK (%s)',v_check.table_name,v_check.constraint_name,v_check.expression);
END IF;
END LOOP;
ALTER TABLE public.workspace_investment_engine_config ALTER COLUMN workspace_id SET NOT NULL,
ALTER COLUMN config SET NOT NULL,ALTER COLUMN version SET NOT NULL,ALTER COLUMN updated_at SET NOT NULL,
ALTER COLUMN updated_at SET DEFAULT clock_timestamp();
SELECT attnum INTO v_config_att FROM pg_attribute WHERE attrelid='public.workspace_investment_engine_config'::regclass AND attname='workspace_id' AND NOT attisdropped;
IF EXISTS(SELECT 1 FROM public.workspace_investment_engine_config GROUP BY workspace_id HAVING count(*)>1) THEN
RAISE EXCEPTION 'Duplicate workspace config rows must be reviewed; no rows were removed';
END IF;
IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.workspace_investment_engine_config'::regclass AND contype IN ('p','u') AND conkey=ARRAY[v_config_att]::smallint[]) THEN
ALTER TABLE public.workspace_investment_engine_config ADD CONSTRAINT workspace_investment_engine_config_workspace_id_key UNIQUE(workspace_id);
END IF;
IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.workspace_investment_engine_config'::regclass AND contype='f' AND confrelid='public.workspaces'::regclass AND conkey=ARRAY[v_config_att]::smallint[] AND confkey=ARRAY[v_workspace_att]::smallint[]) THEN
ALTER TABLE public.workspace_investment_engine_config ADD CONSTRAINT workspace_investment_engine_config_workspace_id_fkey FOREIGN KEY(workspace_id) REFERENCES public.workspaces(id) ON DELETE RESTRICT;
END IF;
END;
$repair_workspace_settings$;
ALTER TABLE public.workspace_platform_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_investment_engine_config ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workspace_platform_settings,public.workspace_investment_engine_config FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.workspace_platform_settings,public.workspace_investment_engine_config TO authenticated;
GRANT ALL ON public.workspace_platform_settings,public.workspace_investment_engine_config TO service_role;
INSERT INTO public.workspace_platform_settings(
workspace_id,settings,wallet_address,bitcoin_wallet_address,ethereum_wallet_address,
solana_wallet_address,usdt_wallet_address,min_withdrawal,max_withdrawal,
deposits_enabled,withdrawals_enabled,updated_at,updated_by
)
SELECT w.id,NULL,
coalesce(to_jsonb(ps)->>'wallet_address',''),
coalesce(nullif(to_jsonb(ps)->>'bitcoin_wallet_address',''),nullif(to_jsonb(ps)->>'addr_btc',''),''),
coalesce(nullif(to_jsonb(ps)->>'ethereum_wallet_address',''),nullif(to_jsonb(ps)->>'addr_erc20',''),''),
coalesce(nullif(to_jsonb(ps)->>'solana_wallet_address',''),nullif(to_jsonb(ps)->>'addr_solana',''),''),
coalesce(nullif(to_jsonb(ps)->>'usdt_wallet_address',''),nullif(to_jsonb(ps)->>'addr_trc20',''),nullif(to_jsonb(ps)->>'wallet_address',''),''),
coalesce(nullif(to_jsonb(ps)->>'min_withdrawal','')::numeric,0),
coalesce(nullif(to_jsonb(ps)->>'max_withdrawal','')::numeric,1000000),
coalesce((to_jsonb(ps)->>'deposits_enabled')::boolean,true),
coalesce((to_jsonb(ps)->>'withdrawals_enabled')::boolean,true),
coalesce(nullif(to_jsonb(ps)->>'updated_at','')::timestamptz,clock_timestamp()),
nullif(to_jsonb(ps)->>'updated_by','')::uuid
FROM public.workspaces w CROSS JOIN public.platform_settings ps WHERE ps.id=true
ON CONFLICT(workspace_id) DO NOTHING;
INSERT INTO public.workspace_investment_engine_config(workspace_id,config,version,updated_at,updated_by)
SELECT w.id,c.config,c.version,
coalesce(nullif(to_jsonb(c)->>'updated_at','')::timestamptz,clock_timestamp()),
nullif(to_jsonb(c)->>'updated_by','')::uuid
FROM public.workspaces w CROSS JOIN public.investment_engine_config c WHERE c.id=true
ON CONFLICT(workspace_id) DO NOTHING;
CREATE OR REPLACE FUNCTION public.create_workspace(p_slug text,p_name text)
RETURNS public.workspaces LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_workspace public.workspaces;
BEGIN
IF v_actor IS NULL OR NOT public.is_super_admin(v_actor) THEN RAISE EXCEPTION 'Platform super-admin required'; END IF;
IF p_slug IS NULL OR p_slug !~ '^[a-z0-9][a-z0-9-]{1,47}$' OR p_name IS NULL OR length(trim(p_name)) NOT BETWEEN 2 AND 100 THEN
RAISE EXCEPTION 'Invalid workspace name or slug';
END IF;
INSERT INTO public.workspaces(id,slug,name) VALUES(gen_random_uuid(),p_slug,trim(p_name)) RETURNING * INTO v_workspace;
INSERT INTO public.workspace_members(workspace_id,user_id,role) VALUES(v_workspace.id,v_actor,'workspace_admin');
INSERT INTO public.wallets(workspace_id,user_id,asset,balance)
VALUES(v_workspace.id,v_actor,'BTC',0),(v_workspace.id,v_actor,'ETH',0),(v_workspace.id,v_actor,'SOL',0),(v_workspace.id,v_actor,'USDT',0)
ON CONFLICT(workspace_id,user_id,asset) DO NOTHING;
INSERT INTO public.workspace_platform_settings(
workspace_id,settings,wallet_address,bitcoin_wallet_address,ethereum_wallet_address,solana_wallet_address,
usdt_wallet_address,min_withdrawal,max_withdrawal,deposits_enabled,withdrawals_enabled
) SELECT v_workspace.id,settings,wallet_address,bitcoin_wallet_address,ethereum_wallet_address,solana_wallet_address,
usdt_wallet_address,min_withdrawal,max_withdrawal,deposits_enabled,withdrawals_enabled
FROM public.workspace_platform_settings WHERE workspace_id='00000000-0000-0000-0000-000000000001'::uuid;
INSERT INTO public.workspace_investment_engine_config(workspace_id,config,version)
SELECT v_workspace.id,config,version FROM public.workspace_investment_engine_config
WHERE workspace_id='00000000-0000-0000-0000-000000000001'::uuid;
IF NOT EXISTS(SELECT 1 FROM public.workspace_platform_settings WHERE workspace_id=v_workspace.id)
OR NOT EXISTS(SELECT 1 FROM public.workspace_investment_engine_config WHERE workspace_id=v_workspace.id) THEN
RAISE EXCEPTION 'WS-000 financial templates are missing; workspace creation was rolled back';
END IF;
INSERT INTO public.workspace_registration_links(workspace_id,token,created_by)
VALUES(v_workspace.id,public.make_workspace_token(),v_actor);
RETURN v_workspace;
END;
$$;
REVOKE ALL ON FUNCTION public.create_workspace(text,text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.create_workspace(text,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.add_workspace_customer(p_workspace_id uuid,p_user_id uuid)
RETURNS public.workspace_members LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_member public.workspace_members;
BEGIN
IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor)
OR NOT EXISTS(SELECT 1 FROM public.workspaces WHERE id=p_workspace_id AND is_active)
OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_user_id) THEN RAISE EXCEPTION 'Forbidden or workspace/user unavailable'; END IF;
INSERT INTO public.workspace_members(workspace_id,user_id,role) VALUES(p_workspace_id,p_user_id,'customer')
ON CONFLICT(workspace_id,user_id) DO NOTHING;
SELECT * INTO v_member FROM public.workspace_members WHERE workspace_id=p_workspace_id AND user_id=p_user_id;
INSERT INTO public.wallets(workspace_id,user_id,asset,balance)
VALUES(p_workspace_id,p_user_id,'BTC',0),(p_workspace_id,p_user_id,'ETH',0),(p_workspace_id,p_user_id,'SOL',0),(p_workspace_id,p_user_id,'USDT',0)
ON CONFLICT(workspace_id,user_id,asset) DO NOTHING;
RETURN v_member;
END;
$$;
CREATE OR REPLACE FUNCTION public.add_workspace_customer_by_email(p_workspace_id uuid,p_email text)
RETURNS public.workspace_members LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_user_id uuid;
BEGIN
IF p_email IS NULL OR length(trim(p_email))>320 THEN RAISE EXCEPTION 'Invalid email address'; END IF;
SELECT u.id INTO v_user_id FROM auth.users u WHERE lower(u.email)=lower(trim(p_email)) LIMIT 1;
IF v_user_id IS NULL THEN RAISE EXCEPTION 'No registered account matches that email'; END IF;
RETURN public.add_workspace_customer(p_workspace_id,v_user_id);
END;
$$;
CREATE OR REPLACE FUNCTION public.remove_workspace_customer(p_workspace_id uuid,p_user_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_changed integer;
BEGIN
IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
IF p_workspace_id='00000000-0000-0000-0000-000000000001'::uuid THEN RAISE EXCEPTION 'WS-000 membership cannot be removed through workspace administration'; END IF;
DELETE FROM public.workspace_members WHERE workspace_id=p_workspace_id AND user_id=p_user_id AND role='customer';
GET DIAGNOSTICS v_changed=ROW_COUNT;
RETURN v_changed=1;
END;
$$;
CREATE OR REPLACE FUNCTION public.list_workspace_financial_audit(p_workspace_id uuid)
RETURNS SETOF public.investment_engine_audit LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
BEGIN
IF auth.uid() IS NULL OR NOT public.workspace_is_admin(p_workspace_id,auth.uid()) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
RETURN QUERY SELECT a.* FROM public.investment_engine_audit a WHERE a.workspace_id=p_workspace_id ORDER BY a.created_at DESC LIMIT 100;
END;
$$;
CREATE OR REPLACE FUNCTION public.get_workspace_financial_configuration(p_workspace_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_config public.workspace_investment_engine_config;
BEGIN
IF auth.uid() IS NULL OR NOT public.workspace_has_access(p_workspace_id,auth.uid()) THEN RAISE EXCEPTION 'Forbidden'; END IF;
SELECT * INTO v_config FROM public.workspace_investment_engine_config WHERE workspace_id=p_workspace_id;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace investment configuration is not initialized'; END IF;
RETURN jsonb_build_object('config',v_config.config,'version',v_config.version,'updated_at',v_config.updated_at);
END;
$$;
CREATE OR REPLACE FUNCTION public.get_workspace_financial_settings(p_workspace_id uuid)
RETURNS public.workspace_platform_settings LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_settings public.workspace_platform_settings;
BEGIN
IF auth.uid() IS NULL OR NOT public.workspace_has_access(p_workspace_id,auth.uid()) THEN RAISE EXCEPTION 'Forbidden'; END IF;
SELECT * INTO v_settings FROM public.workspace_platform_settings WHERE workspace_id=p_workspace_id;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace settings are not initialized'; END IF;
RETURN v_settings;
END;
$$;
CREATE OR REPLACE FUNCTION public.get_workspace_deposit_address(p_workspace_id uuid,p_asset public.asset_type)
RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_settings public.workspace_platform_settings; v_address text;
BEGIN
IF auth.uid() IS NULL OR NOT public.workspace_has_access(p_workspace_id,auth.uid()) THEN RAISE EXCEPTION 'Forbidden'; END IF;
SELECT * INTO v_settings FROM public.workspace_platform_settings WHERE workspace_id=p_workspace_id;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace settings are not initialized'; END IF;
v_address:=CASE p_asset WHEN 'BTC' THEN v_settings.bitcoin_wallet_address
WHEN 'ETH' THEN v_settings.ethereum_wallet_address WHEN 'SOL' THEN v_settings.solana_wallet_address
WHEN 'USDT' THEN coalesce(nullif(v_settings.usdt_wallet_address,''),v_settings.wallet_address) END;
RETURN coalesce(v_address,'');
END;
$$;
CREATE OR REPLACE FUNCTION public.update_workspace_financial_configuration(
p_workspace_id uuid,p_expected_version integer,p_config jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_current public.workspace_investment_engine_config; v_new jsonb;
BEGIN
IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
SELECT * INTO v_current FROM public.workspace_investment_engine_config WHERE workspace_id=p_workspace_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace investment configuration is not initialized'; END IF;
IF p_expected_version IS NULL OR p_expected_version<>v_current.version THEN RAISE EXCEPTION 'Configuration version conflict' USING ERRCODE='40001'; END IF;
PERFORM public.engine_validate_configuration(p_config);
v_new:=jsonb_set(p_config,'{version}',to_jsonb(v_current.version+1),true);
PERFORM public.engine_validate_configuration(v_new);
UPDATE public.workspace_investment_engine_config SET config=v_new,version=v_current.version+1,
updated_at=clock_timestamp(),updated_by=v_actor WHERE workspace_id=p_workspace_id;
UPDATE public.workspace_platform_settings SET min_withdrawal=(v_new->>'minWithdrawal')::numeric,
max_withdrawal=(v_new->>'maxWithdrawal')::numeric,updated_at=clock_timestamp(),updated_by=v_actor
WHERE workspace_id=p_workspace_id;
INSERT INTO public.investment_engine_audit(workspace_id,actor_id,old_config,new_config)
VALUES(p_workspace_id,v_actor,v_current.config,v_new);
RETURN v_new;
END;
$$;
CREATE OR REPLACE FUNCTION public.update_workspace_financial_settings(
p_workspace_id uuid,p_bitcoin_wallet_address text,p_ethereum_wallet_address text,
p_solana_wallet_address text,p_usdt_wallet_address text,p_min_withdrawal numeric,p_max_withdrawal numeric
) RETURNS public.workspace_platform_settings LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_settings public.workspace_platform_settings;
v_config public.workspace_investment_engine_config; v_new jsonb;
BEGIN
IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
IF length(trim(coalesce(p_bitcoin_wallet_address,'')))>200 OR length(trim(coalesce(p_ethereum_wallet_address,'')))>200
OR length(trim(coalesce(p_solana_wallet_address,'')))>200 OR length(trim(coalesce(p_usdt_wallet_address,'')))>200 THEN RAISE EXCEPTION 'Wallet address is too long'; END IF;
IF p_min_withdrawal IS NULL OR p_max_withdrawal IS NULL OR p_min_withdrawal<0 OR p_max_withdrawal<=p_min_withdrawal THEN
RAISE EXCEPTION 'Invalid withdrawal limits';
END IF;
SELECT * INTO v_config FROM public.workspace_investment_engine_config
WHERE workspace_id=p_workspace_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace investment configuration is not initialized'; END IF;
PERFORM public.engine_validate_configuration(v_config.config);
v_new:=jsonb_set(jsonb_set(v_config.config,'{minWithdrawal}',to_jsonb(p_min_withdrawal),true),
'{maxWithdrawal}',to_jsonb(p_max_withdrawal),true);
v_new:=jsonb_set(v_new,'{version}',to_jsonb(v_config.version+1),true);
PERFORM public.engine_validate_configuration(v_new);
UPDATE public.workspace_investment_engine_config SET config=v_new,version=v_config.version+1,
updated_at=clock_timestamp(),updated_by=v_actor WHERE workspace_id=p_workspace_id;
INSERT INTO public.investment_engine_audit(workspace_id,actor_id,old_config,new_config)
VALUES(p_workspace_id,v_actor,v_config.config,v_new);
UPDATE public.workspace_platform_settings SET bitcoin_wallet_address=trim(coalesce(p_bitcoin_wallet_address,'')),
ethereum_wallet_address=trim(coalesce(p_ethereum_wallet_address,'')),solana_wallet_address=trim(coalesce(p_solana_wallet_address,'')),
usdt_wallet_address=trim(coalesce(p_usdt_wallet_address,'')),wallet_address=trim(coalesce(p_usdt_wallet_address,'')),
min_withdrawal=p_min_withdrawal,max_withdrawal=p_max_withdrawal,updated_at=clock_timestamp(),updated_by=v_actor
WHERE workspace_id=p_workspace_id RETURNING * INTO v_settings;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace settings are not initialized'; END IF;
RETURN v_settings;
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_create_investment(p_workspace_id uuid,p_tier text,p_amount numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_config public.workspace_investment_engine_config; v_plan jsonb;
v_wallet public.wallets; v_now timestamptz:=clock_timestamp(); v_id uuid; v_days integer; v_profit numeric;
BEGIN
IF v_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.workspace_members m WHERE m.workspace_id=p_workspace_id AND m.user_id=v_actor)
OR NOT EXISTS(SELECT 1 FROM public.workspaces w WHERE w.id=p_workspace_id AND w.is_active) THEN RAISE EXCEPTION 'Workspace membership required'; END IF;
IF p_amount IS NULL OR p_amount<=0 OR p_amount<>trunc(p_amount,10) OR p_amount::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'Invalid investment amount'; END IF;
SELECT * INTO v_config FROM public.workspace_investment_engine_config WHERE workspace_id=p_workspace_id FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace investment configuration is not initialized'; END IF;
PERFORM public.engine_validate_configuration(v_config.config);
SELECT value INTO v_plan FROM jsonb_array_elements(v_config.config->'plans') item(value) WHERE value->>'tier'=p_tier;
IF v_plan IS NULL OR coalesce((v_plan->>'enabled')::boolean,false)=false THEN RAISE EXCEPTION 'Investment plan is unavailable'; END IF;
IF p_amount<(v_config.config->>'minInvestment')::numeric OR p_amount>(v_config.config->>'maxInvestment')::numeric THEN RAISE EXCEPTION 'Investment amount is outside configured limits'; END IF;
v_days:=(v_plan->>'days')::integer; v_profit:=(v_plan->>'profitPct')::numeric;
SELECT * INTO v_wallet FROM public.wallets WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset='USDT' FOR UPDATE;
IF NOT FOUND OR v_wallet.balance<p_amount THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
UPDATE public.wallets SET balance=balance-p_amount,updated_at=v_now WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset='USDT';
INSERT INTO public.investments(workspace_id,user_id,plan_tier,amount,asset,profit_pct,duration_days,matures_at,created_at,calculation_interval,config_version,credited_profit,performance_status)
VALUES(p_workspace_id,v_actor,p_tier,p_amount,'USDT',v_profit,v_days,v_now+(v_days::text||' days')::interval,v_now,v_config.config->>'calculationInterval',v_config.version,0,'pending_verification') RETURNING id INTO v_id;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(p_workspace_id,v_actor,'investment',p_amount,'USDT','completed',v_id,jsonb_build_object('plan',p_tier,'config_version',v_config.version,'calculation_interval',v_config.config->>'calculationInterval'));
RETURN jsonb_build_object('id',v_id,'matures_at',v_now+(v_days::text||' days')::interval);
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_create_copy_trade(p_workspace_id uuid,p_trader_id uuid,p_amount numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_config public.workspace_investment_engine_config; v_trader public.traders;
v_wallet public.wallets; v_now timestamptz:=clock_timestamp(); v_id uuid;
BEGIN
IF v_actor IS NULL OR public.workspace_member_role(p_workspace_id,v_actor) IS NULL
OR NOT EXISTS(SELECT 1 FROM public.workspaces WHERE id=p_workspace_id AND is_active) THEN RAISE EXCEPTION 'Active workspace membership required'; END IF;
IF p_amount IS NULL OR p_amount<=0 OR p_amount<>trunc(p_amount,10) OR p_amount::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'Invalid copy trade amount'; END IF;
SELECT * INTO v_config FROM public.workspace_investment_engine_config WHERE workspace_id=p_workspace_id FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace investment configuration is not initialized'; END IF;
PERFORM public.engine_validate_configuration(v_config.config);
IF p_amount<(v_config.config->>'minInvestment')::numeric OR p_amount>(v_config.config->>'maxInvestment')::numeric THEN RAISE EXCEPTION 'Copy trade amount is outside configured limits'; END IF;
SELECT * INTO v_trader FROM public.traders WHERE id=p_trader_id AND workspace_id=p_workspace_id FOR SHARE;
IF NOT FOUND OR v_trader.duration_days<1 OR v_trader.profit_pct<0 THEN RAISE EXCEPTION 'Trader not found in workspace'; END IF;
SELECT * INTO v_wallet FROM public.wallets WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset='USDT' FOR UPDATE;
IF NOT FOUND OR v_wallet.balance<p_amount THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
UPDATE public.wallets SET balance=balance-p_amount,updated_at=v_now WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset='USDT';
INSERT INTO public.copy_trades(workspace_id,user_id,trader_id,amount,asset,profit_pct,duration_days,matures_at,created_at,calculation_interval,config_version,credited_profit,performance_status)
VALUES(p_workspace_id,v_actor,p_trader_id,p_amount,'USDT',v_trader.profit_pct,v_trader.duration_days,v_now+(v_trader.duration_days::text||' days')::interval,v_now,v_config.config->>'calculationInterval',v_config.version,0,'pending_verification') RETURNING id INTO v_id;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(p_workspace_id,v_actor,'copy_trade',p_amount,'USDT','completed',v_id,jsonb_build_object('trader',v_trader.name,'handle',v_trader.handle,'config_version',v_config.version,'calculation_interval',v_config.config->>'calculationInterval'));
RETURN jsonb_build_object('id',v_id,'matures_at',v_now+(v_trader.duration_days::text||' days')::interval);
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_confirm_deposit(p_workspace_id uuid,p_asset public.asset_type,p_amount numeric)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_config public.workspace_investment_engine_config; v_settings public.workspace_platform_settings; v_address text; v_id uuid;
BEGIN
IF v_actor IS NULL OR public.workspace_member_role(p_workspace_id,v_actor) IS NULL
OR NOT EXISTS(SELECT 1 FROM public.workspaces WHERE id=p_workspace_id AND is_active) THEN RAISE EXCEPTION 'Active workspace membership required'; END IF;
IF p_amount IS NULL OR p_amount<=0 OR p_amount<>trunc(p_amount,10) OR p_amount::text IN ('NaN','Infinity','-Infinity') THEN RAISE EXCEPTION 'Invalid deposit amount'; END IF;
SELECT * INTO v_config FROM public.workspace_investment_engine_config WHERE workspace_id=p_workspace_id;
SELECT * INTO v_settings FROM public.workspace_platform_settings WHERE workspace_id=p_workspace_id;
IF NOT FOUND OR v_config.workspace_id IS NULL THEN RAISE EXCEPTION 'Workspace deposit settings are not initialized'; END IF;
PERFORM public.engine_validate_configuration(v_config.config);
IF p_amount<(v_config.config->>'minDeposit')::numeric OR p_amount>(v_config.config->>'maxDeposit')::numeric THEN RAISE EXCEPTION 'Deposit amount is outside configured limits'; END IF;
IF NOT v_settings.deposits_enabled THEN RAISE EXCEPTION 'Deposits are currently disabled'; END IF;
v_address:=CASE p_asset WHEN 'BTC' THEN v_settings.bitcoin_wallet_address WHEN 'ETH' THEN v_settings.ethereum_wallet_address WHEN 'SOL' THEN v_settings.solana_wallet_address WHEN 'USDT' THEN coalesce(nullif(v_settings.usdt_wallet_address,''),v_settings.wallet_address) END;
IF coalesce(v_address,'')='' THEN RAISE EXCEPTION '% deposit address is not configured',p_asset; END IF;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,address,metadata)
VALUES(p_workspace_id,v_actor,'deposit',p_amount,p_asset,'pending_confirmation',v_address,jsonb_build_object('source','user_confirm','config_version',v_config.version)) RETURNING id INTO v_id;
RETURN jsonb_build_object('id',v_id,'status','pending_confirmation');
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_create_withdrawal(p_workspace_id uuid,p_asset public.asset_type,p_amount numeric,p_address text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_config public.workspace_investment_engine_config; v_settings public.workspace_platform_settings; v_wallet public.wallets; v_id uuid;
BEGIN
IF v_actor IS NULL OR public.workspace_member_role(p_workspace_id,v_actor) IS NULL
OR NOT EXISTS(SELECT 1 FROM public.workspaces WHERE id=p_workspace_id AND is_active) THEN RAISE EXCEPTION 'Active workspace membership required'; END IF;
IF p_amount IS NULL OR p_amount<=0 OR p_amount<>trunc(p_amount,10) OR p_amount::text IN ('NaN','Infinity','-Infinity') OR length(trim(coalesce(p_address,'')))<10 THEN RAISE EXCEPTION 'Invalid withdrawal request'; END IF;
SELECT * INTO v_config FROM public.workspace_investment_engine_config WHERE workspace_id=p_workspace_id;
SELECT * INTO v_settings FROM public.workspace_platform_settings WHERE workspace_id=p_workspace_id;
IF v_config.workspace_id IS NULL OR v_settings.workspace_id IS NULL THEN RAISE EXCEPTION 'Workspace withdrawal settings are not initialized'; END IF;
PERFORM public.engine_validate_configuration(v_config.config);
IF p_amount<(v_config.config->>'minWithdrawal')::numeric OR p_amount>(v_config.config->>'maxWithdrawal')::numeric THEN RAISE EXCEPTION 'Withdrawal amount is outside configured limits'; END IF;
IF NOT v_settings.withdrawals_enabled THEN RAISE EXCEPTION 'Withdrawals are currently disabled'; END IF;
SELECT * INTO v_wallet FROM public.wallets WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset=p_asset FOR UPDATE;
IF NOT FOUND OR v_wallet.balance<p_amount THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
UPDATE public.wallets SET balance=balance-p_amount,updated_at=clock_timestamp() WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset=p_asset;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,address,metadata)
VALUES(p_workspace_id,v_actor,'withdrawal',p_amount,p_asset,'pending',trim(p_address),jsonb_build_object('locked_at',clock_timestamp(),'config_version',v_config.version)) RETURNING id INTO v_id;
RETURN jsonb_build_object('id',v_id,'status','pending');
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_cancel_position(p_workspace_id uuid,p_position_id uuid,p_kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_inv public.investments; v_copy public.copy_trades; v_wallet public.wallets; v_now timestamptz:=clock_timestamp();
BEGIN
IF v_actor IS NULL OR p_kind IS NULL OR p_kind NOT IN ('investment','copy_trade') OR p_position_id IS NULL
OR public.workspace_member_role(p_workspace_id,v_actor) IS NULL THEN RAISE EXCEPTION 'Invalid position or workspace membership'; END IF;
IF p_kind='investment' THEN
SELECT * INTO v_inv FROM public.investments WHERE id=p_position_id AND workspace_id=p_workspace_id AND user_id=v_actor FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Position not found'; END IF;
IF v_inv.status='cancelled' THEN RETURN jsonb_build_object('ok',true); END IF;
IF v_inv.status<>'active' THEN RAISE EXCEPTION 'Position is not active'; END IF;
UPDATE public.wallets SET balance=balance+v_inv.amount,updated_at=v_now WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset=v_inv.asset;
IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found'; END IF;
UPDATE public.investments SET status='cancelled',completed_at=v_now WHERE id=v_inv.id AND workspace_id=p_workspace_id;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(p_workspace_id,v_actor,'return',v_inv.amount,v_inv.asset,'completed',v_inv.id,jsonb_build_object('event','cancellation','principal_refunded',true,'principal',v_inv.amount));
ELSE
SELECT * INTO v_copy FROM public.copy_trades WHERE id=p_position_id AND workspace_id=p_workspace_id AND user_id=v_actor FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Position not found'; END IF;
IF v_copy.status='cancelled' THEN RETURN jsonb_build_object('ok',true); END IF;
IF v_copy.status<>'active' THEN RAISE EXCEPTION 'Position is not active'; END IF;
UPDATE public.wallets SET balance=balance+v_copy.amount,updated_at=v_now WHERE workspace_id=p_workspace_id AND user_id=v_actor AND asset=v_copy.asset;
IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found'; END IF;
UPDATE public.copy_trades SET status='cancelled',completed_at=v_now WHERE id=v_copy.id AND workspace_id=p_workspace_id;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(p_workspace_id,v_actor,'copy_return',v_copy.amount,v_copy.asset,'completed',v_copy.id,jsonb_build_object('event','cancellation','principal_refunded',true,'principal',v_copy.amount));
END IF;
RETURN jsonb_build_object('ok',true);
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_engine_record_performance(
p_workspace_id uuid,p_kind text,p_position_id uuid,p_profit numeric,p_evidence_ref text,p_contract_ref text
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_status public.investment_status; v_user uuid; v_id uuid;
BEGIN
IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
IF p_kind IS NULL OR p_kind NOT IN ('investment','copy_trade') OR p_position_id IS NULL OR p_profit IS NULL OR p_profit<0 OR p_profit<>trunc(p_profit,10)
OR p_profit::text IN ('NaN','Infinity','-Infinity') OR length(trim(coalesce(p_evidence_ref,'')))=0 OR length(trim(coalesce(p_contract_ref,'')))=0 THEN RAISE EXCEPTION 'Invalid performance record'; END IF;
IF p_kind='investment' THEN SELECT status,user_id INTO v_status,v_user FROM public.investments WHERE id=p_position_id AND workspace_id=p_workspace_id FOR UPDATE;
ELSE SELECT status,user_id INTO v_status,v_user FROM public.copy_trades WHERE id=p_position_id AND workspace_id=p_workspace_id FOR UPDATE; END IF;
IF v_user IS NULL THEN RAISE EXCEPTION 'Position not found in workspace'; END IF;
IF v_status='cancelled' THEN RAISE EXCEPTION 'Cancelled position cannot receive performance'; END IF;
IF v_status='matured' AND NOT EXISTS(
SELECT 1 FROM public.transactions t WHERE t.workspace_id=p_workspace_id AND t.reference_id=p_position_id
AND t.type IN ('return','copy_return') AND t.metadata->>'event'='maturity'
AND t.metadata->>'principal_released'='true'
) THEN RAISE EXCEPTION 'Historical matured position cannot receive new performance'; END IF;
INSERT INTO public.investment_engine_performance(workspace_id,actor_id,kind,position_id,profit,evidence_ref,contract_ref)
VALUES(p_workspace_id,v_actor,p_kind,p_position_id,p_profit,trim(p_evidence_ref),trim(p_contract_ref)) RETURNING id INTO v_id;
IF p_kind='investment' THEN UPDATE public.investments SET performance_status='verified' WHERE id=p_position_id AND workspace_id=p_workspace_id AND performance_status<>'profit_credited';
ELSE UPDATE public.copy_trades SET performance_status='verified' WHERE id=p_position_id AND workspace_id=p_workspace_id AND performance_status<>'profit_credited'; END IF;
RETURN jsonb_build_object('id',v_id,'kind',p_kind,'position_id',p_position_id,'profit',p_profit);
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_admin_update_transaction(p_workspace_id uuid,p_transaction_id uuid,p_action text)
RETURNS public.transactions LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); tx public.transactions;
BEGIN
IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
IF p_action IS NULL OR p_action NOT IN ('approve','decline') THEN RAISE EXCEPTION 'Invalid action'; END IF;
SELECT * INTO tx FROM public.transactions WHERE id=p_transaction_id AND workspace_id=p_workspace_id FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Transaction not found in workspace'; END IF;
IF tx.status NOT IN ('pending_confirmation','verifying','pending') THEN RAISE EXCEPTION 'Transaction has already been processed'; END IF;
IF p_action='approve' AND tx.type='deposit' THEN
UPDATE public.wallets SET balance=balance+tx.amount,updated_at=clock_timestamp()
WHERE workspace_id=p_workspace_id AND user_id=tx.user_id AND asset=tx.asset;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace wallet not found'; END IF;
ELSIF p_action='decline' AND tx.type='withdrawal' THEN
UPDATE public.wallets SET balance=balance+tx.amount,updated_at=clock_timestamp()
WHERE workspace_id=p_workspace_id AND user_id=tx.user_id AND asset=tx.asset;
IF NOT FOUND THEN RAISE EXCEPTION 'Workspace wallet not found'; END IF;
END IF;
UPDATE public.transactions SET status=CASE WHEN p_action='approve' AND tx.type='withdrawal' THEN 'completed'::public.tx_status
WHEN p_action='approve' THEN 'confirmed'::public.tx_status ELSE 'cancelled'::public.tx_status END,
updated_at=clock_timestamp(),metadata=coalesce(tx.metadata,'{}'::jsonb)||jsonb_build_object('reviewed_by',v_actor,'reviewed_at',clock_timestamp(),'decision',p_action||'d')
WHERE id=tx.id AND workspace_id=p_workspace_id RETURNING * INTO tx;
RETURN tx;
END;
$$;

CREATE OR REPLACE FUNCTION public.engine_process_jobs()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE inv public.investments; cp public.copy_trades; perf public.investment_engine_performance;
wallet public.wallets; v_now timestamptz; v_principal_count integer:=0; v_profit_count integer:=0;
BEGIN
PERFORM public.engine_require_service_role();
FOR inv IN SELECT * FROM public.investments WHERE status='active' AND matures_at<=clock_timestamp()
ORDER BY matures_at,id LIMIT 200 FOR UPDATE SKIP LOCKED LOOP
v_now:=clock_timestamp(); SELECT * INTO perf FROM public.investment_engine_performance WHERE workspace_id=inv.workspace_id AND kind='investment' AND position_id=inv.id;
SELECT * INTO wallet FROM public.wallets WHERE workspace_id=inv.workspace_id AND user_id=inv.user_id AND asset=inv.asset FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found for investment %',inv.id; END IF;
UPDATE public.wallets SET balance=balance+inv.amount+coalesce(perf.profit,0),updated_at=v_now WHERE workspace_id=inv.workspace_id AND user_id=inv.user_id AND asset=inv.asset;
UPDATE public.investments SET status='matured',completed_at=v_now,credited_profit=coalesce(perf.profit,0),
performance_status=CASE WHEN perf.id IS NOT NULL THEN 'profit_credited' WHEN inv.config_version IS NULL THEN 'legacy_unverified' ELSE 'pending_verification' END
WHERE id=inv.id AND workspace_id=inv.workspace_id;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(inv.workspace_id,inv.user_id,'return',inv.amount,inv.asset,'completed',inv.id,jsonb_build_object('event','maturity','principal_released',true,'principal',inv.amount,'profit_credited',coalesce(perf.profit,0),'performance_id',perf.id,'legacy_terms_preserved',inv.config_version IS NULL));
IF perf.id IS NOT NULL AND perf.profit>0 THEN INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(inv.workspace_id,inv.user_id,'return',perf.profit,inv.asset,'completed',inv.id,jsonb_build_object('event','verified_performance','performance_id',perf.id,'evidence_ref',perf.evidence_ref,'contract_ref',perf.contract_ref)); END IF;
v_principal_count:=v_principal_count+1;
END LOOP;
FOR cp IN SELECT * FROM public.copy_trades WHERE status='active' AND matures_at<=clock_timestamp()
ORDER BY matures_at,id LIMIT 200 FOR UPDATE SKIP LOCKED LOOP
v_now:=clock_timestamp(); SELECT * INTO perf FROM public.investment_engine_performance WHERE workspace_id=cp.workspace_id AND kind='copy_trade' AND position_id=cp.id;
SELECT * INTO wallet FROM public.wallets WHERE workspace_id=cp.workspace_id AND user_id=cp.user_id AND asset=cp.asset FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found for copy trade %',cp.id; END IF;
UPDATE public.wallets SET balance=balance+cp.amount+coalesce(perf.profit,0),updated_at=v_now WHERE workspace_id=cp.workspace_id AND user_id=cp.user_id AND asset=cp.asset;
UPDATE public.copy_trades SET status='matured',completed_at=v_now,credited_profit=coalesce(perf.profit,0),
performance_status=CASE WHEN perf.id IS NOT NULL THEN 'profit_credited' WHEN cp.config_version IS NULL THEN 'legacy_unverified' ELSE 'pending_verification' END
WHERE id=cp.id AND workspace_id=cp.workspace_id;
INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(cp.workspace_id,cp.user_id,'copy_return',cp.amount,cp.asset,'completed',cp.id,jsonb_build_object('event','maturity','principal_released',true,'principal',cp.amount,'profit_credited',coalesce(perf.profit,0),'performance_id',perf.id,'legacy_terms_preserved',cp.config_version IS NULL));
IF perf.id IS NOT NULL AND perf.profit>0 THEN INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(cp.workspace_id,cp.user_id,'copy_return',perf.profit,cp.asset,'completed',cp.id,jsonb_build_object('event','verified_performance','performance_id',perf.id,'evidence_ref',perf.evidence_ref,'contract_ref',perf.contract_ref)); END IF;
v_principal_count:=v_principal_count+1;
END LOOP;
FOR inv IN SELECT i.* FROM public.investments i JOIN public.investment_engine_performance p
ON p.workspace_id=i.workspace_id AND p.kind='investment' AND p.position_id=i.id
WHERE i.status='matured' AND i.performance_status='verified' AND i.credited_profit=0
ORDER BY i.matures_at,i.id LIMIT 200 FOR UPDATE OF i SKIP LOCKED LOOP
SELECT * INTO perf FROM public.investment_engine_performance WHERE workspace_id=inv.workspace_id AND kind='investment' AND position_id=inv.id;
SELECT * INTO wallet FROM public.wallets WHERE workspace_id=inv.workspace_id AND user_id=inv.user_id AND asset=inv.asset FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found for verified performance %',inv.id; END IF;
UPDATE public.wallets SET balance=balance+perf.profit,updated_at=clock_timestamp() WHERE workspace_id=inv.workspace_id AND user_id=inv.user_id AND asset=inv.asset;
UPDATE public.investments SET credited_profit=perf.profit,performance_status='profit_credited' WHERE id=inv.id AND workspace_id=inv.workspace_id;
IF perf.profit>0 THEN INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(inv.workspace_id,inv.user_id,'return',perf.profit,inv.asset,'completed',inv.id,jsonb_build_object('event','verified_performance','performance_id',perf.id,'evidence_ref',perf.evidence_ref,'contract_ref',perf.contract_ref)); END IF;
v_profit_count:=v_profit_count+1;
END LOOP;
FOR cp IN SELECT c.* FROM public.copy_trades c JOIN public.investment_engine_performance p
ON p.workspace_id=c.workspace_id AND p.kind='copy_trade' AND p.position_id=c.id
WHERE c.status='matured' AND c.performance_status='verified' AND c.credited_profit=0
ORDER BY c.matures_at,c.id LIMIT 200 FOR UPDATE OF c SKIP LOCKED LOOP
SELECT * INTO perf FROM public.investment_engine_performance WHERE workspace_id=cp.workspace_id AND kind='copy_trade' AND position_id=cp.id;
SELECT * INTO wallet FROM public.wallets WHERE workspace_id=cp.workspace_id AND user_id=cp.user_id AND asset=cp.asset FOR UPDATE;
IF NOT FOUND THEN RAISE EXCEPTION 'Wallet not found for verified copy performance %',cp.id; END IF;
UPDATE public.wallets SET balance=balance+perf.profit,updated_at=clock_timestamp() WHERE workspace_id=cp.workspace_id AND user_id=cp.user_id AND asset=cp.asset;
UPDATE public.copy_trades SET credited_profit=perf.profit,performance_status='profit_credited' WHERE id=cp.id AND workspace_id=cp.workspace_id;
IF perf.profit>0 THEN INSERT INTO public.transactions(workspace_id,user_id,type,amount,asset,status,reference_id,metadata)
VALUES(cp.workspace_id,cp.user_id,'copy_return',perf.profit,cp.asset,'completed',cp.id,jsonb_build_object('event','verified_performance','performance_id',perf.id,'evidence_ref',perf.evidence_ref,'contract_ref',perf.contract_ref)); END IF;
v_profit_count:=v_profit_count+1;
END LOOP;
RETURN jsonb_build_object('principal_settled',v_principal_count,'profit_settled',v_profit_count,'deposits',0,'withdrawals',0);
END;
$$;
REVOKE ALL ON FUNCTION public.engine_process_jobs() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.engine_process_jobs() TO service_role;

ALTER TABLE public.wallets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.investments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.copy_trades ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.traders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.investment_engine_audit ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.investment_engine_performance ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "own wallets read" ON public.wallets;
DROP POLICY IF EXISTS "workspace member wallets read" ON public.wallets;
CREATE POLICY "workspace member wallets read" ON public.wallets FOR SELECT TO authenticated
USING(user_id=auth.uid() AND public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "own tx read" ON public.transactions;
DROP POLICY IF EXISTS "workspace member transactions read" ON public.transactions;
CREATE POLICY "workspace member transactions read" ON public.transactions FOR SELECT TO authenticated
USING(user_id=auth.uid() AND public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "own investments read" ON public.investments;
DROP POLICY IF EXISTS "workspace member investments read" ON public.investments;
CREATE POLICY "workspace member investments read" ON public.investments FOR SELECT TO authenticated
USING(user_id=auth.uid() AND public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "own copy read" ON public.copy_trades;
DROP POLICY IF EXISTS "workspace member copy trades read" ON public.copy_trades;
CREATE POLICY "workspace member copy trades read" ON public.copy_trades FOR SELECT TO authenticated
USING(user_id=auth.uid() AND public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "workspace member traders read" ON public.traders;
DROP POLICY IF EXISTS "traders public read" ON public.traders;
CREATE POLICY "workspace member traders read" ON public.traders FOR SELECT TO authenticated
USING(public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "workspace public traders read" ON public.traders;
CREATE POLICY "workspace public traders read" ON public.traders FOR SELECT TO anon
USING(workspace_id='00000000-0000-0000-0000-000000000001'::uuid);
DROP POLICY IF EXISTS "workspace settings member read" ON public.workspace_platform_settings;
CREATE POLICY "workspace settings member read" ON public.workspace_platform_settings FOR SELECT TO authenticated
USING(public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "platform settings public read" ON public.platform_settings;
DROP POLICY IF EXISTS "workspace engine config member read" ON public.workspace_investment_engine_config;
CREATE POLICY "workspace engine config member read" ON public.workspace_investment_engine_config FOR SELECT TO authenticated
USING(public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "workspace compatible platform settings read" ON public.platform_settings;
REVOKE SELECT ON public.platform_settings,public.investment_engine_config FROM anon,authenticated;
REVOKE INSERT,UPDATE,DELETE ON public.wallets,public.transactions,public.investments,public.copy_trades FROM PUBLIC,anon,authenticated;

ALTER TABLE public.wallets ALTER COLUMN workspace_id DROP DEFAULT;
ALTER TABLE public.transactions ALTER COLUMN workspace_id DROP DEFAULT;
ALTER TABLE public.investments ALTER COLUMN workspace_id DROP DEFAULT;
ALTER TABLE public.copy_trades ALTER COLUMN workspace_id DROP DEFAULT;
ALTER TABLE public.traders ALTER COLUMN workspace_id DROP DEFAULT;
ALTER TABLE public.investment_engine_audit ALTER COLUMN workspace_id DROP DEFAULT;
ALTER TABLE public.investment_engine_performance ALTER COLUMN workspace_id DROP DEFAULT;

REVOKE ALL ON FUNCTION public.get_workspace_financial_configuration(uuid),public.get_workspace_financial_settings(uuid),public.get_workspace_deposit_address(uuid,public.asset_type),public.update_workspace_financial_configuration(uuid,integer,jsonb),public.update_workspace_financial_settings(uuid,text,text,text,text,numeric,numeric),public.workspace_engine_create_investment(uuid,text,numeric),public.workspace_engine_create_copy_trade(uuid,uuid,numeric),public.workspace_engine_confirm_deposit(uuid,public.asset_type,numeric),public.workspace_engine_create_withdrawal(uuid,public.asset_type,numeric,text),public.workspace_engine_cancel_position(uuid,uuid,text),public.workspace_engine_record_performance(uuid,text,uuid,numeric,text,text),public.workspace_admin_update_transaction(uuid,uuid,text),public.add_workspace_customer(uuid,uuid),public.add_workspace_customer_by_email(uuid,text),public.remove_workspace_customer(uuid,uuid),public.list_workspace_financial_audit(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.get_workspace_financial_configuration(uuid),public.get_workspace_financial_settings(uuid),public.get_workspace_deposit_address(uuid,public.asset_type),public.update_workspace_financial_configuration(uuid,integer,jsonb),public.update_workspace_financial_settings(uuid,text,text,text,text,numeric,numeric),public.workspace_engine_create_investment(uuid,text,numeric),public.workspace_engine_create_copy_trade(uuid,uuid,numeric),public.workspace_engine_confirm_deposit(uuid,public.asset_type,numeric),public.workspace_engine_create_withdrawal(uuid,public.asset_type,numeric,text),public.workspace_engine_cancel_position(uuid,uuid,text),public.workspace_engine_record_performance(uuid,text,uuid,numeric,text,text),public.workspace_admin_update_transaction(uuid,uuid,text),public.add_workspace_customer(uuid,uuid),public.add_workspace_customer_by_email(uuid,text),public.remove_workspace_customer(uuid,uuid),public.list_workspace_financial_audit(uuid) TO authenticated,service_role;
REVOKE EXECUTE ON FUNCTION public.engine_create_investment(uuid,text,numeric),public.engine_create_copy_trade(uuid,uuid,numeric),public.engine_confirm_deposit(uuid,public.asset_type,numeric),public.engine_create_withdrawal(uuid,public.asset_type,numeric,text),public.engine_cancel_position(uuid,uuid,text),public.engine_record_performance(uuid,text,uuid,numeric,text,text),public.engine_update_configuration(uuid,integer,jsonb),public.admin_update_settings(text,text,text,text,numeric,numeric,uuid),public.admin_update_transaction(uuid,text,uuid),public.get_investment_configuration() FROM PUBLIC,anon,authenticated;

DO $postflight$
DECLARE v_missing bigint; v_nulls bigint; v_orphans bigint; v_rls_missing bigint;
BEGIN
SELECT count(*) INTO v_missing FROM public.workspaces w
WHERE NOT EXISTS(SELECT 1 FROM public.workspace_platform_settings s WHERE s.workspace_id=w.id)
OR NOT EXISTS(SELECT 1 FROM public.workspace_investment_engine_config c WHERE c.workspace_id=w.id);
IF v_missing<>0 THEN RAISE EXCEPTION '% workspaces lack isolated financial settings/configuration',v_missing; END IF;
SELECT count(*) INTO v_nulls FROM (
SELECT workspace_id FROM public.wallets UNION ALL
SELECT workspace_id FROM public.transactions UNION ALL
SELECT workspace_id FROM public.investments UNION ALL
SELECT workspace_id FROM public.copy_trades UNION ALL
SELECT workspace_id FROM public.traders UNION ALL
SELECT workspace_id FROM public.investment_engine_audit UNION ALL
SELECT workspace_id FROM public.investment_engine_performance
) rows_with_workspace WHERE workspace_id IS NULL;
IF v_nulls<>0 THEN RAISE EXCEPTION '% finance rows contain NULL workspace_id',v_nulls; END IF;
SELECT count(*) INTO v_orphans FROM (
SELECT workspace_id FROM public.wallets UNION ALL
SELECT workspace_id FROM public.transactions UNION ALL
SELECT workspace_id FROM public.investments UNION ALL
SELECT workspace_id FROM public.copy_trades UNION ALL
SELECT workspace_id FROM public.traders UNION ALL
SELECT workspace_id FROM public.investment_engine_audit UNION ALL
SELECT workspace_id FROM public.investment_engine_performance
) tenant_rows WHERE NOT EXISTS(SELECT 1 FROM public.workspaces w WHERE w.id=tenant_rows.workspace_id);
IF v_orphans<>0 THEN RAISE EXCEPTION '% finance rows reference a missing workspace',v_orphans; END IF;
SELECT count(*) INTO v_rls_missing FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname='public' AND c.relname=ANY(ARRAY[
'wallets','transactions','investments','copy_trades','traders',
'investment_engine_audit','investment_engine_performance',
'workspace_platform_settings','workspace_investment_engine_config']::text[])
AND NOT c.relrowsecurity;
IF v_rls_missing<>0 THEN RAISE EXCEPTION '% tenant finance tables lack RLS',v_rls_missing; END IF;
IF has_function_privilege('anon','public.create_workspace(text,text)','EXECUTE')
OR NOT has_function_privilege('authenticated','public.create_workspace(text,text)','EXECUTE') THEN
RAISE EXCEPTION 'Workspace creation RPC grants are not restricted to authenticated users';
END IF;
END;
$postflight$;

COMMIT;
