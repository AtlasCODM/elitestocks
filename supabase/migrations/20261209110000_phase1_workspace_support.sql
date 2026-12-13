-- EliteStocks Phase 1: tenant-aware customer support.
-- Existing conversations/messages remain assigned to their already-migrated workspace.

BEGIN;
SET LOCAL lock_timeout='10s';
SET LOCAL statement_timeout='5min';

DO $preflight$
BEGIN
  IF to_regclass('public.support_conversations') IS NULL OR to_regclass('public.support_messages') IS NULL
     OR to_regclass('storage.objects') IS NULL OR to_regclass('storage.buckets') IS NULL THEN
    RAISE EXCEPTION 'Support tables or Supabase Storage tables are missing; apply the existing support foundation first';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid='storage.objects'::regclass AND relrowsecurity) THEN
    RAISE EXCEPTION 'Supabase Storage RLS is disabled; enable it through an authorized Storage owner mechanism';
  END IF;
  IF to_regprocedure('public.workspace_has_access(uuid,uuid)') IS NULL
     OR to_regprocedure('public.workspace_is_admin(uuid,uuid)') IS NULL
     OR to_regprocedure('public.current_workspace_id()') IS NULL
     OR to_regprocedure('storage.foldername(text)') IS NULL THEN
    RAISE EXCEPTION 'Required workspace authorization or Supabase Storage helper is missing; apply migrations 1-4 first';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='support_conversations' AND column_name='workspace_id')
     OR NOT EXISTS(SELECT 1 FROM information_schema.columns WHERE table_schema='public' AND table_name='support_messages' AND column_name='workspace_id') THEN
    RAISE EXCEPTION 'Support workspace_id columns are missing; apply the Phase 1 workspace foundation first';
  END IF;
  IF EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname IN ('support_conversations','support_messages') AND c.relforcerowsecurity) THEN
    RAISE EXCEPTION 'Support tables force RLS; inspect SECURITY DEFINER function ownership before continuing';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
    WHERE (schemaname='public' AND tablename IN ('support_conversations','support_messages')
      AND policyname NOT IN (
        'support conversation participant read','workspace support conversation participant read',
        'support conversation owner create','workspace support conversation owner create',
        'support message participant read','workspace support message participant read',
        'support message participant create','workspace support message participant create'
      ))
       OR (schemaname='storage' AND tablename='objects'
      AND policyname NOT IN ('support attachments read','support attachments upload'))
  ) THEN
    RAISE EXCEPTION 'Unreviewed support or storage RLS policy exists; inspect the read-only preflight before proceeding';
  END IF;
END;
$preflight$;

-- Supabase Storage access belongs to storage.objects policies. Bucket settings
-- are rows in storage.buckets; no ALTER TABLE is needed for bucket setup.
INSERT INTO storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
VALUES('support-attachments','support-attachments',false,5242880,ARRAY['image/jpeg','image/png','image/webp'])
ON CONFLICT(id) DO UPDATE SET name=EXCLUDED.name,public=false,file_size_limit=EXCLUDED.file_size_limit,
  allowed_mime_types=EXCLUDED.allowed_mime_types;

-- Existing messages inherit their parent conversation's workspace. The prior
-- foundation already performs this non-financial repair; repeat only if needed.
UPDATE public.support_messages m SET workspace_id=c.workspace_id
FROM public.support_conversations c
WHERE c.id=m.conversation_id AND m.workspace_id IS DISTINCT FROM c.workspace_id;

DROP INDEX IF EXISTS public.support_one_active_conversation_per_user;
CREATE UNIQUE INDEX IF NOT EXISTS support_one_active_conversation_per_workspace_user
  ON public.support_conversations(workspace_id,user_id) WHERE status='active';
CREATE UNIQUE INDEX IF NOT EXISTS support_conversation_workspace_pair_uq
  ON public.support_conversations(id,workspace_id);
DO $constraint$
BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_constraint WHERE conrelid='public.support_messages'::regclass AND conname='support_messages_conversation_workspace_fkey') THEN
    ALTER TABLE public.support_messages ADD CONSTRAINT support_messages_conversation_workspace_fkey
      FOREIGN KEY(conversation_id,workspace_id) REFERENCES public.support_conversations(id,workspace_id) ON DELETE CASCADE;
  END IF;
END;
$constraint$;
CREATE INDEX IF NOT EXISTS support_messages_workspace_conversation_idx
  ON public.support_messages(workspace_id,conversation_id,created_at,id);

ALTER TABLE public.support_conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_messages ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "support conversation participant read" ON public.support_conversations;
DROP POLICY IF EXISTS "workspace support conversation participant read" ON public.support_conversations;
CREATE POLICY "workspace support conversation participant read" ON public.support_conversations
  FOR SELECT TO authenticated USING(public.workspace_has_access(workspace_id,auth.uid())
    AND (user_id=auth.uid() OR public.workspace_is_admin(workspace_id,auth.uid())));
DROP POLICY IF EXISTS "support conversation owner create" ON public.support_conversations;
DROP POLICY IF EXISTS "workspace support conversation owner create" ON public.support_conversations;
CREATE POLICY "workspace support conversation owner create" ON public.support_conversations
  FOR INSERT TO authenticated WITH CHECK(workspace_id=public.current_workspace_id()
    AND public.workspace_has_access(workspace_id,auth.uid()) AND user_id=auth.uid());
DROP POLICY IF EXISTS "support message participant read" ON public.support_messages;
DROP POLICY IF EXISTS "workspace support message participant read" ON public.support_messages;
CREATE POLICY "workspace support message participant read" ON public.support_messages
  FOR SELECT TO authenticated USING(public.workspace_has_access(workspace_id,auth.uid()) AND EXISTS(
    SELECT 1 FROM public.support_conversations c WHERE c.id=conversation_id AND c.workspace_id=public.support_messages.workspace_id
      AND (c.user_id=auth.uid() OR public.workspace_is_admin(c.workspace_id,auth.uid()))));
DROP POLICY IF EXISTS "support message participant create" ON public.support_messages;
DROP POLICY IF EXISTS "workspace support message participant create" ON public.support_messages;
CREATE POLICY "workspace support message participant create" ON public.support_messages
  FOR INSERT TO authenticated WITH CHECK(workspace_id=public.current_workspace_id() AND sender_id=auth.uid()
    AND sender_role='user' AND public.workspace_has_access(workspace_id,auth.uid()) AND EXISTS(
      SELECT 1 FROM public.support_conversations c WHERE c.id=conversation_id AND c.workspace_id=public.support_messages.workspace_id
       AND c.status='active' AND (c.user_id=auth.uid() OR public.workspace_is_admin(c.workspace_id,auth.uid()))));

-- PostgreSQL does not allow CREATE OR REPLACE to rename existing input
-- parameters. These RPCs have no database-object dependents; callers use the
-- new names only after this transaction commits.
DROP FUNCTION IF EXISTS public.support_get_or_create_conversation(uuid);
DROP FUNCTION IF EXISTS public.support_send_message(uuid,uuid,text,text,text);
DROP FUNCTION IF EXISTS public.support_mark_read(uuid,uuid);
DROP FUNCTION IF EXISTS public.support_resolve_conversation(uuid,uuid);

CREATE OR REPLACE FUNCTION public.support_get_or_create_conversation(p_workspace_id uuid)
RETURNS public.support_conversations LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); result public.support_conversations;
BEGIN
  IF v_actor IS NULL OR NOT EXISTS(SELECT 1 FROM public.workspace_members m JOIN public.workspaces w ON w.id=m.workspace_id AND w.is_active
    WHERE m.workspace_id=p_workspace_id AND m.user_id=v_actor) THEN RAISE EXCEPTION 'Workspace membership required'; END IF;
  SELECT * INTO result FROM public.support_conversations WHERE workspace_id=p_workspace_id AND user_id=v_actor AND status='active'
    ORDER BY created_at DESC LIMIT 1;
  IF FOUND THEN RETURN result; END IF;
  INSERT INTO public.support_conversations(workspace_id,user_id) VALUES(p_workspace_id,v_actor)
    ON CONFLICT(workspace_id,user_id) WHERE status='active' DO NOTHING RETURNING * INTO result;
  IF NOT FOUND THEN SELECT * INTO result FROM public.support_conversations WHERE workspace_id=p_workspace_id AND user_id=v_actor AND status='active' LIMIT 1; END IF;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.support_send_message(
  p_workspace_id uuid,p_conversation_id uuid,p_content text DEFAULT '',
  p_attachment_url text DEFAULT NULL,p_attachment_type text DEFAULT NULL
) RETURNS public.support_messages LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); conversation public.support_conversations; result public.support_messages; role_name text;
BEGIN
  IF v_actor IS NULL OR NOT public.workspace_has_access(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Active workspace access required'; END IF;
  SELECT * INTO conversation FROM public.support_conversations WHERE id=p_conversation_id AND workspace_id=p_workspace_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Conversation not found in workspace'; END IF;
  IF conversation.status<>'active' THEN RAISE EXCEPTION 'Conversation is resolved'; END IF;
  IF conversation.user_id=v_actor THEN role_name:='user';
  ELSIF public.workspace_is_admin(p_workspace_id,v_actor) THEN role_name:='support';
  ELSE RAISE EXCEPTION 'Forbidden'; END IF;
  IF char_length(trim(coalesce(p_content,'')))=0 AND p_attachment_url IS NULL THEN RAISE EXCEPTION 'Message cannot be empty'; END IF;
  IF char_length(coalesce(p_content,''))>4000 THEN RAISE EXCEPTION 'Message is too long'; END IF;
  IF p_attachment_type IS NOT NULL AND p_attachment_type NOT IN ('image/jpeg','image/png','image/webp') THEN RAISE EXCEPTION 'Unsupported attachment type'; END IF;
  IF p_attachment_url IS NOT NULL AND role_name='user' AND split_part(p_attachment_url,'/',1)<>v_actor::text THEN RAISE EXCEPTION 'Attachment does not belong to user'; END IF;
  INSERT INTO public.support_messages(workspace_id,conversation_id,sender_id,sender_role,content,attachment_url,attachment_type)
   VALUES(p_workspace_id,p_conversation_id,v_actor,role_name,trim(coalesce(p_content,'')),p_attachment_url,p_attachment_type) RETURNING * INTO result;
  UPDATE public.support_conversations SET updated_at=clock_timestamp() WHERE id=p_conversation_id AND workspace_id=p_workspace_id;
  RETURN result;
END;
$$;

CREATE OR REPLACE FUNCTION public.support_mark_read(p_workspace_id uuid,p_conversation_id uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); changed integer;
BEGIN
  IF v_actor IS NULL OR NOT public.workspace_has_access(p_workspace_id,v_actor)
    OR NOT EXISTS(SELECT 1 FROM public.support_conversations c WHERE c.id=p_conversation_id AND c.workspace_id=p_workspace_id
    AND (c.user_id=v_actor OR public.workspace_is_admin(p_workspace_id,v_actor))) THEN RAISE EXCEPTION 'Forbidden'; END IF;
  UPDATE public.support_messages SET read_at=clock_timestamp() WHERE workspace_id=p_workspace_id AND conversation_id=p_conversation_id
    AND read_at IS NULL AND sender_id<>v_actor;
  GET DIAGNOSTICS changed=ROW_COUNT;
  RETURN changed;
END;
$$;

CREATE OR REPLACE FUNCTION public.support_resolve_conversation(p_workspace_id uuid,p_conversation_id uuid)
RETURNS public.support_conversations LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
DECLARE v_actor uuid:=auth.uid(); result public.support_conversations;
BEGIN
  IF v_actor IS NULL OR NOT public.workspace_is_admin(p_workspace_id,v_actor) THEN RAISE EXCEPTION 'Workspace administrator required'; END IF;
  UPDATE public.support_conversations SET status='resolved',resolved_at=clock_timestamp(),resolved_by=v_actor,updated_at=clock_timestamp()
   WHERE id=p_conversation_id AND workspace_id=p_workspace_id AND status='active' RETURNING * INTO result;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active workspace conversation not found'; END IF;
  RETURN result;
END;
$$;

-- A storage.objects policy cannot read support_messages using the caller's
-- revoked table privileges. This helper binds the check to auth.uid().
CREATE OR REPLACE FUNCTION public.support_attachment_admin_read(p_object_name text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public
AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS(
    SELECT 1 FROM public.support_messages m
    WHERE m.attachment_url=p_object_name AND public.workspace_is_admin(m.workspace_id,auth.uid())
  )
$$;

REVOKE ALL ON FUNCTION public.support_get_or_create_conversation(uuid),public.support_send_message(uuid,uuid,text,text,text),public.support_mark_read(uuid,uuid),public.support_resolve_conversation(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.support_get_or_create_conversation(uuid),public.support_send_message(uuid,uuid,text,text,text),public.support_mark_read(uuid,uuid),public.support_resolve_conversation(uuid,uuid) TO authenticated,service_role;
REVOKE ALL ON FUNCTION public.support_attachment_admin_read(text) FROM PUBLIC,anon,service_role;
GRANT EXECUTE ON FUNCTION public.support_attachment_admin_read(text) TO authenticated;

-- Browser sessions use the authorized RPCs; the server reads rows after its
-- membership/admin checks. Direct table writes cannot choose sender_role.
REVOKE ALL ON public.support_conversations,public.support_messages FROM PUBLIC,anon,authenticated;

-- Storage policy DDL is owner-only. Apply these through Storage > Policies when
-- the executing SQL role is not the owner of storage.objects.
DO $storage_policies$
BEGIN
  IF (SELECT rolsuper FROM pg_roles WHERE rolname=current_user)
     OR EXISTS(SELECT 1 FROM pg_class c JOIN pg_roles r ON r.oid=c.relowner
       WHERE c.oid='storage.objects'::regclass AND r.rolname=current_user) THEN
    EXECUTE 'DROP POLICY IF EXISTS "support attachments read" ON storage.objects';
    EXECUTE 'CREATE POLICY "support attachments read" ON storage.objects FOR SELECT TO authenticated USING(bucket_id=''support-attachments'' AND ((storage.foldername(name))[1]=auth.uid()::text OR public.support_attachment_admin_read(name)))';
    EXECUTE 'DROP POLICY IF EXISTS "support attachments upload" ON storage.objects';
    EXECUTE 'CREATE POLICY "support attachments upload" ON storage.objects FOR INSERT TO authenticated WITH CHECK(bucket_id=''support-attachments'' AND (storage.foldername(name))[1]=auth.uid()::text)';
  ELSE
    RAISE WARNING 'Skipped storage.objects policy DDL: role % is not the table owner. Update support attachments read/upload through Supabase Storage > Policies as an authorized owner.',current_user;
  END IF;
END;
$storage_policies$;

DO $postflight$
DECLARE v_bad bigint;
BEGIN
  SELECT count(*) INTO v_bad FROM public.support_messages m JOIN public.support_conversations c ON c.id=m.conversation_id
    WHERE m.workspace_id IS DISTINCT FROM c.workspace_id;
  IF v_bad<>0 THEN RAISE EXCEPTION 'Support message/conversation workspace mismatch remains'; END IF;
  IF has_table_privilege('authenticated','public.support_messages','INSERT')
     OR has_table_privilege('anon','public.support_messages','INSERT')
     OR has_table_privilege('authenticated','public.support_conversations','INSERT')
     OR has_table_privilege('authenticated','public.support_messages','SELECT')
     OR has_table_privilege('authenticated','public.support_conversations','SELECT') THEN
    RAISE EXCEPTION 'Direct support table access remains granted; use the workspace-scoped RPCs';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='support-attachments' AND name='support-attachments'
    AND public=false AND file_size_limit=5242880 AND allowed_mime_types=ARRAY['image/jpeg','image/png','image/webp']) THEN
    RAISE EXCEPTION 'Private support-attachments bucket settings are missing or incompatible';
  END IF;
  IF NOT has_function_privilege('authenticated','public.support_attachment_admin_read(text)','EXECUTE')
     OR has_function_privilege('anon','public.support_attachment_admin_read(text)','EXECUTE') THEN
    RAISE EXCEPTION 'Support attachment policy helper grants are not restricted to authenticated users';
  END IF;
END;
$postflight$;
COMMIT;
