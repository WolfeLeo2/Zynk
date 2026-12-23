-- Nobody could change tenants, so a new shop logo was dropped without an error.
-- The Owner may now change the shop's own details. Other columns are put back,
-- not refused, so an older app doesn't get stuck on a refused change.
CREATE POLICY tenants_update_owner ON public.tenants FOR UPDATE TO authenticated
  USING (
    id = (SELECT public.current_tenant_id())
    AND EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.user_id = (SELECT auth.uid()) AND p.role = 'Owner'
        AND COALESCE(p.status, 'active') = 'active'
    )
  );

CREATE FUNCTION public.keep_tenant_plan() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
DECLARE
  sent public.tenants := NEW;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;
  NEW := OLD;
  NEW.name := sent.name;
  NEW.phone := sent.phone;
  NEW.address := sent.address;
  NEW.email := sent.email;
  NEW.logo_url := sent.logo_url;
  NEW.updated_at := sent.updated_at;
  RETURN NEW;
END;
$$;

CREATE TRIGGER keep_tenant_plan BEFORE UPDATE ON public.tenants
  FOR EACH ROW EXECUTE FUNCTION public.keep_tenant_plan();
