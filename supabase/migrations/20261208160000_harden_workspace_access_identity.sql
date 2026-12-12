-- Restrict authenticated workspace membership checks to the current identity.
-- Trusted service-role and database-internal calls may still supply an actor.
BEGIN;

DO $$
BEGIN
  IF to_regprocedure('public.workspace_has_access(uuid,uuid)') IS NULL
     OR to_regclass('public.workspaces') IS NULL
     OR to_regclass('public.workspace_members') IS NULL
     OR to_regclass('public.user_roles') IS NULL
     OR to_regprocedure('auth.role()') IS NULL
     OR to_regprocedure('public.workspace_has_access(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'Expected workspace schema/auth.role() helper is missing or a conflicting workspace_has_access(uuid) overload exists';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.workspace_has_access(
  p_workspace_id uuid,
  p_actor_id uuid DEFAULT auth.uid()
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $$
  SELECT p_workspace_id IS NOT NULL
     AND p_actor_id IS NOT NULL
     AND (
       p_actor_id IS NOT DISTINCT FROM auth.uid()
       OR (auth.uid() IS NULL AND coalesce(auth.role(),'') NOT IN ('anon','authenticated'))
     )
     AND EXISTS (
       SELECT 1 FROM public.workspaces w
       WHERE w.id = p_workspace_id AND w.is_active
     )
     AND (
       EXISTS (
         SELECT 1 FROM public.user_roles r
         WHERE r.user_id = p_actor_id AND r.role::text = 'admin'
       )
       OR EXISTS (
         SELECT 1 FROM public.workspace_members m
         WHERE m.workspace_id = p_workspace_id AND m.user_id = p_actor_id
       )
     );
$$;

REVOKE ALL ON FUNCTION public.workspace_has_access(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.workspace_has_access(uuid, uuid) TO authenticated, service_role;

COMMIT;
