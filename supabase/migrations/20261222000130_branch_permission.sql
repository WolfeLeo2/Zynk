-- Anyone in the shop could rename or delete its branches. The app already asks
-- for Manage Branches, so the server now does too.

-- Whether the signed-in person has a permission. An Owner has all of them.
CREATE FUNCTION public.can_i(p_permission text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.user_id = auth.uid()
      AND COALESCE(p.status, 'active') = 'active'
      AND (p.role = 'Owner' OR p.permissions ? p_permission)
  );
$$;
REVOKE ALL ON FUNCTION public.can_i(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can_i(text) TO authenticated, service_role;

DROP POLICY branches_tenant_isolation ON public.branches;

CREATE POLICY branches_select ON public.branches FOR SELECT TO authenticated
  USING (tenant_id = (SELECT public.current_tenant_id()));

CREATE POLICY branches_insert ON public.branches FOR INSERT TO authenticated
  WITH CHECK (tenant_id = (SELECT public.current_tenant_id())
    AND (SELECT public.can_i('manage_branches')));

CREATE POLICY branches_update ON public.branches FOR UPDATE TO authenticated
  USING (tenant_id = (SELECT public.current_tenant_id())
    AND (SELECT public.can_i('manage_branches')))
  WITH CHECK (tenant_id = (SELECT public.current_tenant_id()));

CREATE POLICY branches_delete ON public.branches FOR DELETE TO authenticated
  USING (tenant_id = (SELECT public.current_tenant_id())
    AND (SELECT public.can_i('manage_branches')));
