-- EliteStocks Phase 1: platform/workspace authorization and secure registration.
-- Data-preserving. Existing user_roles(role='admin') retain their pre-existing
-- platform-wide authority as platform super-admins; no other account is promoted.
-- Apply after the existing Phase 1 workspace foundation and completion migrations.

BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '5min';

DO $preflight$
BEGIN
  IF to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.workspace_members') IS NULL
     OR to_regclass('public.user_roles') IS NULL
     OR to_regclass('public.profiles') IS NULL
     OR to_regclass('public.wallets') IS NULL
     OR to_regprocedure('auth.role()') IS NULL THEN
    RAISE EXCEPTION 'Phase 1 workspace, roles, profiles, or wallets schema is missing';
  END IF;
  IF to_regprocedure('public.workspace_has_access(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'Conflicting one-argument workspace_has_access overload exists; review before continuing';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='user_roles' AND column_name='user_id')
     OR NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='user_roles' AND column_name='role') THEN
    RAISE EXCEPTION 'public.user_roles must contain user_id and role';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.workspaces WHERE id='00000000-0000-0000-0000-000000000001'::uuid AND slug='elitestocks-primary' AND is_active) THEN
    RAISE EXCEPTION 'The active reserved WS-000 row is missing or incompatible';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_roles WHERE role::text='admin') THEN
    RAISE EXCEPTION 'No existing global admin was found to preserve as platform super-admin';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname='public' AND tablename IN ('workspaces','workspace_members')
      AND policyname NOT IN ('workspace member read','workspace member list','workspace member self read','workspace member workspaces read')
  ) THEN
    RAISE EXCEPTION 'Unreviewed workspace RLS policy exists; inspect the read-only preflight before proceeding';
  END IF;
END;
$preflight$;

-- Validate the existing membership key before adding tenant-local role data.
DO $membership_key$
DECLARE v_pk text[];
BEGIN
  SELECT array_agg(a.attname ORDER BY k.ord) INTO v_pk
  FROM pg_constraint c
  CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY k(attnum,ord)
  JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=k.attnum
  WHERE c.conrelid='public.workspace_members'::regclass AND c.contype='p';
  IF v_pk IS DISTINCT FROM ARRAY['workspace_id','user_id']::text[] THEN
    RAISE EXCEPTION 'workspace_members primary key must be (workspace_id,user_id); found %', v_pk;
  END IF;
END;
$membership_key$;

ALTER TABLE public.workspace_members ADD COLUMN IF NOT EXISTS role text NOT NULL DEFAULT 'customer';
DO $role_constraint$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conrelid='public.workspace_members'::regclass AND conname='workspace_members_role_check') THEN
    ALTER TABLE public.workspace_members ADD CONSTRAINT workspace_members_role_check
      CHECK (role IN ('customer','workspace_admin'));
  END IF;
END;
$role_constraint$;

CREATE TABLE IF NOT EXISTS public.platform_super_admins (
  user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL
);
ALTER TABLE public.platform_super_admins ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.platform_super_admins FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.platform_super_admins TO service_role;

-- Preserve exactly the users who already had global administrator authority.
INSERT INTO public.platform_super_admins(user_id)
SELECT DISTINCT r.user_id
FROM public.user_roles r
JOIN auth.users u ON u.id=r.user_id
WHERE r.role::text='admin'
ON CONFLICT (user_id) DO NOTHING;
UPDATE public.workspace_members m SET role='workspace_admin'
FROM public.platform_super_admins s
WHERE m.user_id=s.user_id AND m.workspace_id='00000000-0000-0000-0000-000000000001'::uuid;

CREATE OR REPLACE FUNCTION public.is_super_admin(p_actor_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT p_actor_id IS NOT NULL
     AND (p_actor_id = auth.uid()
       OR (auth.uid() IS NULL AND coalesce(auth.role(),'') NOT IN ('anon','authenticated')))
     AND EXISTS (SELECT 1 FROM public.platform_super_admins s WHERE s.user_id=p_actor_id)
$$;

-- Compatibility name: is_admin now means platform-wide super-admin only.
CREATE OR REPLACE FUNCTION public.is_admin(actor uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$ SELECT public.is_super_admin(actor) $$;

CREATE OR REPLACE FUNCTION public.workspace_member_role(p_workspace_id uuid, p_actor_id uuid DEFAULT auth.uid())
RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT m.role FROM public.workspace_members m
  JOIN public.workspaces w ON w.id=m.workspace_id AND w.is_active
  WHERE m.workspace_id=p_workspace_id AND m.user_id=p_actor_id
    AND p_actor_id IS NOT NULL
    AND (p_actor_id=auth.uid()
      OR (auth.uid() IS NULL AND coalesce(auth.role(),'') NOT IN ('anon','authenticated')))
$$;

CREATE OR REPLACE FUNCTION public.workspace_is_admin(p_workspace_id uuid, p_actor_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT EXISTS (SELECT 1 FROM public.workspaces w WHERE w.id=p_workspace_id AND w.is_active)
     AND (public.is_super_admin(p_actor_id)
       OR public.workspace_member_role(p_workspace_id,p_actor_id)='workspace_admin')
$$;

CREATE OR REPLACE FUNCTION public.workspace_has_access(p_workspace_id uuid, p_actor_id uuid DEFAULT auth.uid())
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT p_workspace_id IS NOT NULL AND p_actor_id IS NOT NULL
     AND (p_actor_id=auth.uid()
       OR (auth.uid() IS NULL AND coalesce(auth.role(),'') NOT IN ('anon','authenticated')))
     AND EXISTS (SELECT 1 FROM public.workspaces w WHERE w.id=p_workspace_id AND w.is_active)
     AND (public.is_super_admin(p_actor_id) OR EXISTS (
       SELECT 1 FROM public.workspace_members m
       WHERE m.workspace_id=p_workspace_id AND m.user_id=p_actor_id
     ))
$$;

CREATE OR REPLACE FUNCTION public.resolve_workspace_access(p_workspace_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE v_actor uuid := auth.uid(); v_role text; v_workspace public.workspaces;
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  SELECT * INTO v_workspace FROM public.workspaces w WHERE w.id=p_workspace_id AND w.is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'Workspace is unavailable'; END IF;
  SELECT m.role INTO v_role FROM public.workspace_members m
    WHERE m.workspace_id=p_workspace_id AND m.user_id=v_actor;
  IF v_role IS NULL AND NOT public.is_super_admin(v_actor) THEN RAISE EXCEPTION 'Forbidden: workspace membership required'; END IF;
  RETURN jsonb_build_object('workspaceId',v_workspace.id,'workspaceName',v_workspace.name,
    'workspaceSlug',v_workspace.slug,'isSuperAdmin',public.is_super_admin(v_actor),
    'isWorkspaceAdmin',coalesce(v_role='workspace_admin',false),
    'isMember',v_role IS NOT NULL,'role',coalesce(v_role,'platform_super_admin'));
END;
$$;

CREATE OR REPLACE FUNCTION public.set_workspace_context(p_workspace_id uuid)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.workspace_has_access(p_workspace_id,auth.uid()) THEN
    RAISE EXCEPTION 'Forbidden';
  END IF;
  PERFORM set_config('app.workspace_id',p_workspace_id::text,true);
  RETURN p_workspace_id;
END;
$$;

-- WS-000 is immutable through ordinary workspace management. There is no owner
-- identity in the legacy schema; all pre-existing global admins remain super-admins.
CREATE OR REPLACE FUNCTION public.protect_primary_workspace()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
BEGIN
  IF OLD.id='00000000-0000-0000-0000-000000000001'::uuid THEN
    IF TG_OP='DELETE' THEN RAISE EXCEPTION 'WS-000 cannot be deleted'; END IF;
    IF NEW.id IS DISTINCT FROM OLD.id OR NEW.slug IS DISTINCT FROM 'elitestocks-primary'
       OR NEW.is_active IS DISTINCT FROM true THEN
      RAISE EXCEPTION 'WS-000 identity and active state are permanent';
    END IF;
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS workspaces_protect_primary ON public.workspaces;
CREATE TRIGGER workspaces_protect_primary BEFORE UPDATE OR DELETE ON public.workspaces
FOR EACH ROW EXECUTE FUNCTION public.protect_primary_workspace();

CREATE TABLE IF NOT EXISTS public.workspace_registration_links (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT,
  token text NOT NULL UNIQUE,
  created_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz,
  revoked_at timestamptz,
  CHECK (length(token)>=64)
);
CREATE UNIQUE INDEX IF NOT EXISTS workspace_registration_one_active_idx
  ON public.workspace_registration_links(workspace_id)
  WHERE revoked_at IS NULL;
CREATE INDEX IF NOT EXISTS workspace_registration_links_workspace_idx
  ON public.workspace_registration_links(workspace_id,created_at DESC);
CREATE TABLE IF NOT EXISTS public.workspace_registration_claims (
  claim_token text PRIMARY KEY,
  registration_link_id uuid NOT NULL REFERENCES public.workspace_registration_links(id) ON DELETE CASCADE,
  workspace_id uuid NOT NULL REFERENCES public.workspaces(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  expires_at timestamptz NOT NULL,
  consumed_at timestamptz
);
CREATE INDEX IF NOT EXISTS workspace_registration_claim_expiry_idx
  ON public.workspace_registration_claims(expires_at) WHERE consumed_at IS NULL;
ALTER TABLE public.workspace_registration_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_registration_claims ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.workspace_registration_links,public.workspace_registration_claims FROM PUBLIC,anon,authenticated,service_role;
GRANT ALL ON public.workspace_registration_links,public.workspace_registration_claims TO service_role;

CREATE OR REPLACE FUNCTION public.make_workspace_token()
RETURNS text LANGUAGE sql VOLATILE
SET search_path = pg_catalog
AS $$ SELECT replace(gen_random_uuid()::text,'-','') || replace(gen_random_uuid()::text,'-','') $$;
INSERT INTO public.workspace_registration_links(workspace_id,token,created_by)
SELECT '00000000-0000-0000-0000-000000000001'::uuid,public.make_workspace_token(),s.user_id
FROM public.platform_super_admins s
WHERE NOT EXISTS (SELECT 1 FROM public.workspace_registration_links l
  WHERE l.workspace_id='00000000-0000-0000-0000-000000000001'::uuid AND l.revoked_at IS NULL)
ORDER BY s.created_at,s.user_id LIMIT 1;

CREATE OR REPLACE FUNCTION public.create_workspace_registration_link(p_workspace_id uuid, p_expires_at timestamptz DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_link public.workspace_registration_links;
BEGIN
  IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Forbidden'; END IF;
  IF p_expires_at IS NOT NULL AND p_expires_at<=clock_timestamp() THEN RAISE EXCEPTION 'Expiration must be in the future'; END IF;
  UPDATE public.workspace_registration_links SET revoked_at=clock_timestamp()
    WHERE workspace_id=p_workspace_id AND revoked_at IS NULL;
  INSERT INTO public.workspace_registration_links(workspace_id,token,created_by,expires_at)
    VALUES(p_workspace_id,public.make_workspace_token(),v_actor,p_expires_at) RETURNING * INTO v_link;
  RETURN jsonb_build_object('id',v_link.id,'workspaceId',v_link.workspace_id,'token',v_link.token,
    'createdAt',v_link.created_at,'expiresAt',v_link.expires_at);
END;
$$;

CREATE OR REPLACE FUNCTION public.get_workspace_registration_link(p_workspace_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_link public.workspace_registration_links;
BEGIN
  IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Forbidden'; END IF;
  SELECT l.* INTO v_link FROM public.workspace_registration_links l
    WHERE l.workspace_id=p_workspace_id AND l.revoked_at IS NULL
      AND (l.expires_at IS NULL OR l.expires_at>clock_timestamp()) ORDER BY l.created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('id',v_link.id,'workspaceId',v_link.workspace_id,'token',v_link.token,
    'createdAt',v_link.created_at,'expiresAt',v_link.expires_at);
END;
$$;

CREATE OR REPLACE FUNCTION public.resolve_workspace_registration_link(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE v_workspace public.workspaces; v_link public.workspace_registration_links;
BEGIN
  SELECT l.* INTO v_link FROM public.workspace_registration_links l
   WHERE l.token=p_token AND l.revoked_at IS NULL
     AND (l.expires_at IS NULL OR l.expires_at>clock_timestamp());
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO v_workspace FROM public.workspaces w WHERE w.id=v_link.workspace_id AND w.is_active;
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('workspaceId',v_workspace.id,'workspaceName',v_workspace.name,'workspaceSlug',v_workspace.slug);
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_workspace_registration(p_token text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE v_link public.workspace_registration_links; v_claim text; v_exp timestamptz:=clock_timestamp()+interval '15 minutes';
BEGIN
  IF p_token IS NULL OR length(p_token)<64 OR length(p_token)>256 THEN RAISE EXCEPTION 'Invalid registration link'; END IF;
  SELECT l.* INTO v_link FROM public.workspace_registration_links l
   JOIN public.workspaces w ON w.id=l.workspace_id AND w.is_active
   WHERE l.token=p_token AND l.revoked_at IS NULL
     AND (l.expires_at IS NULL OR l.expires_at>clock_timestamp()) FOR SHARE OF l;
  IF NOT FOUND THEN RAISE EXCEPTION 'Registration link is invalid or expired'; END IF;
  v_claim:=public.make_workspace_token() || public.make_workspace_token();
  INSERT INTO public.workspace_registration_claims(claim_token,registration_link_id,workspace_id,expires_at)
    VALUES(v_claim,v_link.id,v_link.workspace_id,v_exp);
  RETURN jsonb_build_object('claimToken',v_claim,'workspaceId',v_link.workspace_id,'expiresAt',v_exp);
END;
$$;

-- User/workspace administration is authenticated and bound to auth.uid().
CREATE OR REPLACE FUNCTION public.create_workspace(p_slug text,p_name text)
RETURNS public.workspaces LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_workspace public.workspaces;
BEGIN
  IF v_actor IS NULL OR NOT public.is_super_admin(v_actor) THEN RAISE EXCEPTION 'Platform super-admin required'; END IF;
  IF p_slug IS NULL OR p_slug !~ '^[a-z0-9][a-z0-9-]{1,47}$'
     OR p_name IS NULL OR length(trim(p_name)) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Invalid workspace name or slug'; END IF;
  INSERT INTO public.workspaces(id,slug,name) VALUES(gen_random_uuid(),p_slug,trim(p_name)) RETURNING * INTO v_workspace;
  INSERT INTO public.workspace_members(workspace_id,user_id,role)
    VALUES(v_workspace.id,v_actor,'workspace_admin') ON CONFLICT(workspace_id,user_id) DO NOTHING;
  INSERT INTO public.workspace_registration_links(workspace_id,token,created_by)
    VALUES(v_workspace.id,public.make_workspace_token(),v_actor);
  RETURN v_workspace;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_workspaces()
RETURNS TABLE(workspace_id uuid,slug text,name text,is_active boolean,created_at timestamptz,customer_count bigint,admin_count bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_super_admin(auth.uid()) THEN RAISE EXCEPTION 'Platform super-admin required'; END IF;
  RETURN QUERY SELECT w.id,w.slug,w.name,w.is_active,w.created_at,
    count(*) FILTER (WHERE m.role='customer'),count(*) FILTER (WHERE m.role='workspace_admin')
    FROM public.workspaces w LEFT JOIN public.workspace_members m ON m.workspace_id=w.id
    GROUP BY w.id ORDER BY w.created_at,w.slug;
END;
$$;

CREATE OR REPLACE FUNCTION public.list_my_workspaces()
RETURNS TABLE(workspace_id uuid,slug text,name text,role text,is_super_admin boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid();
BEGIN
  IF v_actor IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
  RETURN QUERY SELECT w.id,w.slug,w.name,coalesce(m.role,'platform_super_admin'),public.is_super_admin(v_actor)
    FROM public.workspaces w LEFT JOIN public.workspace_members m ON m.workspace_id=w.id AND m.user_id=v_actor
    WHERE w.is_active AND (m.user_id=v_actor OR public.is_super_admin(v_actor))
    ORDER BY w.created_at,w.slug;
END;
$$;

CREATE OR REPLACE FUNCTION public.appoint_workspace_admin(p_workspace_id uuid,p_user_id uuid)
RETURNS public.workspace_members LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_member public.workspace_members;
BEGIN
  IF v_actor IS NULL OR NOT public.is_super_admin(v_actor) THEN RAISE EXCEPTION 'Platform super-admin required'; END IF;
  IF p_workspace_id IS NULL OR p_user_id IS NULL
    OR NOT EXISTS(SELECT 1 FROM public.workspaces w WHERE w.id=p_workspace_id AND w.is_active)
    OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_user_id) THEN RAISE EXCEPTION 'Active workspace or registered user not found'; END IF;
  INSERT INTO public.workspace_members(workspace_id,user_id,role) VALUES(p_workspace_id,p_user_id,'workspace_admin')
    ON CONFLICT(workspace_id,user_id) DO UPDATE SET role='workspace_admin'
    RETURNING * INTO v_member;
  INSERT INTO public.wallets(workspace_id,user_id,asset,balance)
    VALUES(p_workspace_id,p_user_id,'BTC',0),(p_workspace_id,p_user_id,'ETH',0),(p_workspace_id,p_user_id,'SOL',0),(p_workspace_id,p_user_id,'USDT',0)
    ON CONFLICT(workspace_id,user_id,asset) DO NOTHING;
  RETURN v_member;
END;
$$;

CREATE OR REPLACE FUNCTION public.revoke_workspace_admin(p_workspace_id uuid,p_user_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); v_changed integer;
BEGIN
  IF v_actor IS NULL OR NOT public.is_super_admin(v_actor) THEN RAISE EXCEPTION 'Platform super-admin required'; END IF;
  IF p_workspace_id='00000000-0000-0000-0000-000000000001'::uuid THEN RAISE EXCEPTION 'WS-000 administrator access cannot be revoked through workspace management'; END IF;
  UPDATE public.workspace_members SET role='customer'
    WHERE workspace_id=p_workspace_id AND user_id=p_user_id AND role='workspace_admin';
  GET DIAGNOSTICS v_changed=ROW_COUNT;
  RETURN v_changed=1;
END;
$$;

CREATE OR REPLACE FUNCTION public.appoint_workspace_admin_by_email(p_workspace_id uuid,p_email text)
RETURNS public.workspace_members LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_user_id uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_super_admin(auth.uid()) THEN RAISE EXCEPTION 'Platform super-admin required'; END IF;
  SELECT u.id INTO v_user_id FROM auth.users u WHERE lower(u.email)=lower(trim(coalesce(p_email,''))) LIMIT 1;
  IF v_user_id IS NULL THEN RAISE EXCEPTION 'No registered account matches that email'; END IF;
  RETURN public.appoint_workspace_admin(p_workspace_id,v_user_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.revoke_workspace_admin_by_email(p_workspace_id uuid,p_email text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_user_id uuid;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_super_admin(auth.uid()) THEN RAISE EXCEPTION 'Platform super-admin required'; END IF;
  SELECT u.id INTO v_user_id FROM auth.users u WHERE lower(u.email)=lower(trim(coalesce(p_email,''))) LIMIT 1;
  IF v_user_id IS NULL THEN RETURN false; END IF;
  RETURN public.revoke_workspace_admin(p_workspace_id,v_user_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.list_workspace_customers(p_workspace_id uuid)
RETURNS TABLE(user_id uuid,email text,display_name text,status text,role text,joined_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT public.workspace_is_admin(p_workspace_id,auth.uid()) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
  RETURN QUERY SELECT m.user_id,p.email,p.display_name,p.status,m.role,m.created_at
    FROM public.workspace_members m JOIN public.profiles p ON p.id=m.user_id
    WHERE m.workspace_id=p_workspace_id ORDER BY m.created_at DESC;
END;
$$;

-- Preserve all existing wallet values while allowing the same global identity to
-- hold distinct balances in different workspaces. Stop if the deployed key differs.
DO $wallet_key$
DECLARE v_pk text[]; v_pk_name text; v_fks integer;
BEGIN
  SELECT array_agg(a.attname ORDER BY k.ord),max(c.conname) INTO v_pk,v_pk_name
  FROM pg_constraint c CROSS JOIN LATERAL unnest(c.conkey) WITH ORDINALITY k(attnum,ord)
  JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=k.attnum
  WHERE c.conrelid='public.wallets'::regclass AND c.contype='p';
  IF v_pk IS DISTINCT FROM ARRAY['user_id','asset']::text[] THEN
    IF v_pk IS DISTINCT FROM ARRAY['workspace_id','user_id','asset']::text[] THEN
      RAISE EXCEPTION 'wallets primary key must be (user_id,asset) before migration or already be workspace-keyed; found %',v_pk;
    END IF;
  ELSE
    SELECT count(*) INTO v_fks FROM pg_constraint WHERE confrelid='public.wallets'::regclass AND contype='f';
    IF v_fks>0 THEN RAISE EXCEPTION 'wallets is referenced by foreign keys; review before changing its primary key'; END IF;
    EXECUTE format('ALTER TABLE public.wallets DROP CONSTRAINT %I',v_pk_name);
    ALTER TABLE public.wallets ADD CONSTRAINT wallets_pkey PRIMARY KEY(workspace_id,user_id,asset);
  END IF;
END;
$wallet_key$;
CREATE INDEX IF NOT EXISTS idx_wallets_user_asset_workspace ON public.wallets(user_id,asset,workspace_id);

-- Stop service-role callers from running the legacy global-wallet settlement
-- during the transaction boundary before the finance migration installs its
-- workspace-qualified replacement. The finance migration restores this grant.
REVOKE EXECUTE ON FUNCTION public.engine_process_jobs() FROM service_role;

-- Idempotent bootstrap. Invitation claims are consumed transactionally with Auth
-- insertion; direct site registration without a claim remains in WS-000.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_workspace uuid:='00000000-0000-0000-0000-000000000001'::uuid;
        v_claim text:=NEW.raw_user_meta_data->>'registration_claim'; v_claim_row public.workspace_registration_claims;
BEGIN
  IF v_claim IS NOT NULL AND v_claim<>'' THEN
    SELECT * INTO v_claim_row FROM public.workspace_registration_claims c
      WHERE c.claim_token=v_claim AND c.consumed_at IS NULL AND c.expires_at>clock_timestamp()
      FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Workspace registration claim is invalid or already used'; END IF;
    IF NOT EXISTS(SELECT 1 FROM public.workspace_registration_links l JOIN public.workspaces w ON w.id=l.workspace_id
      WHERE l.id=v_claim_row.registration_link_id AND l.workspace_id=v_claim_row.workspace_id
       AND l.revoked_at IS NULL AND (l.expires_at IS NULL OR l.expires_at>clock_timestamp()) AND w.is_active) THEN
      RAISE EXCEPTION 'Workspace registration link has expired or been revoked';
    END IF;
    UPDATE public.workspace_registration_claims SET consumed_at=clock_timestamp()
      WHERE claim_token=v_claim AND consumed_at IS NULL;
    IF NOT FOUND THEN RAISE EXCEPTION 'Workspace registration claim was already used'; END IF;
    v_workspace:=v_claim_row.workspace_id;
  END IF;
  INSERT INTO public.profiles(id,email,display_name)
    VALUES(NEW.id,NEW.email,coalesce(NEW.raw_user_meta_data->>'display_name',split_part(coalesce(NEW.email,''),'@',1)))
    ON CONFLICT(id) DO NOTHING;
  INSERT INTO public.workspace_members(workspace_id,user_id,role)
    VALUES(v_workspace,NEW.id,'customer') ON CONFLICT(workspace_id,user_id) DO NOTHING;
  INSERT INTO public.wallets(workspace_id,user_id,asset,balance)
    VALUES(v_workspace,NEW.id,'BTC',0),(v_workspace,NEW.id,'ETH',0),(v_workspace,NEW.id,'SOL',0),(v_workspace,NEW.id,'USDT',0)
    ON CONFLICT(workspace_id,user_id,asset) DO NOTHING;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.handle_new_user() TO service_role;

-- Workspace tables are readable only through authorization-aware functions; direct
-- membership reads remain self-only. Existing RLS is not disabled.
ALTER TABLE public.workspaces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.workspace_members ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "workspace member read" ON public.workspaces;
DROP POLICY IF EXISTS "workspace member list" ON public.workspace_members;
DROP POLICY IF EXISTS "workspace member self read" ON public.workspace_members;
CREATE POLICY "workspace member self read" ON public.workspace_members FOR SELECT TO authenticated
  USING (user_id=auth.uid() AND public.workspace_has_access(workspace_id,auth.uid()));
DROP POLICY IF EXISTS "workspace member workspaces read" ON public.workspaces;
CREATE POLICY "workspace member workspaces read" ON public.workspaces FOR SELECT TO authenticated
  USING (public.workspace_has_access(id,auth.uid()));

REVOKE ALL ON FUNCTION public.is_super_admin(uuid),public.is_admin(uuid),public.workspace_member_role(uuid,uuid),public.workspace_is_admin(uuid,uuid),public.workspace_has_access(uuid,uuid),public.resolve_workspace_access(uuid),public.set_workspace_context(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.is_super_admin(uuid),public.is_admin(uuid),public.workspace_member_role(uuid,uuid),public.workspace_is_admin(uuid,uuid),public.workspace_has_access(uuid,uuid),public.resolve_workspace_access(uuid),public.set_workspace_context(uuid) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.create_workspace_registration_link(uuid,timestamptz),public.get_workspace_registration_link(uuid),public.create_workspace(text,text),public.list_workspaces(),public.list_my_workspaces(),public.appoint_workspace_admin(uuid,uuid),public.revoke_workspace_admin(uuid,uuid),public.appoint_workspace_admin_by_email(uuid,text),public.revoke_workspace_admin_by_email(uuid,text),public.list_workspace_customers(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.create_workspace_registration_link(uuid,timestamptz),public.get_workspace_registration_link(uuid),public.create_workspace(text,text),public.list_workspaces(),public.list_my_workspaces(),public.appoint_workspace_admin(uuid,uuid),public.revoke_workspace_admin(uuid,uuid),public.appoint_workspace_admin_by_email(uuid,text),public.revoke_workspace_admin_by_email(uuid,text),public.list_workspace_customers(uuid) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.resolve_workspace_registration_link(text),public.claim_workspace_registration(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.resolve_workspace_registration_link(text),public.claim_workspace_registration(text) TO anon,authenticated,service_role;

DO $postflight$
DECLARE v_missing bigint; v_wallets bigint;
BEGIN
  SELECT count(*) INTO v_missing FROM public.profiles p WHERE NOT EXISTS(
    SELECT 1 FROM public.workspace_members m WHERE m.user_id=p.id AND m.workspace_id='00000000-0000-0000-0000-000000000001'::uuid);
  IF v_missing<>0 THEN RAISE EXCEPTION '% legacy profiles lack WS-000 membership',v_missing; END IF;
  SELECT count(*) INTO v_wallets FROM public.wallets WHERE workspace_id IS NULL;
  IF v_wallets<>0 THEN RAISE EXCEPTION 'wallet rows contain NULL workspace_id'; END IF;
END;
$postflight$;

COMMIT;
