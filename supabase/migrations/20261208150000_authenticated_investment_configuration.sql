-- Version the authenticated configuration read that was previously only
-- present in a manual diagnostics repair. This does not change financial data.
BEGIN;
SET LOCAL lock_timeout = '10s';
SET LOCAL statement_timeout = '1min';

CREATE OR REPLACE FUNCTION public.get_investment_configuration()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, pg_temp
AS $$
DECLARE
  v_config jsonb;
  v_version integer;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'authentication required' USING ERRCODE = '42501';
  END IF;

  SELECT c.config, c.version
    INTO v_config, v_version
  FROM public.investment_engine_config AS c
  WHERE c.id = true;

  IF v_config IS NULL THEN
    RAISE EXCEPTION 'investment configuration is unavailable' USING ERRCODE = 'P0001';
  END IF;

  RETURN pg_catalog.jsonb_build_object('config', v_config, 'version', v_version);
END;
$$;

REVOKE ALL ON FUNCTION public.get_investment_configuration() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.get_investment_configuration() TO authenticated;

COMMIT;
