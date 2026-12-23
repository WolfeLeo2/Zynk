-- Bug 26. Payments, stock and sales are changed only by the Edge Functions,
-- which check who is asking and use the service role. These functions check
-- nothing themselves, so nobody else may call them.

DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN
    SELECT p.oid::regprocedure
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.prokind = 'f'
      -- Used by the table rules, and safe: they only answer about the caller.
      AND p.proname NOT IN ('current_tenant_id', 'can_i')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END $$;

-- New functions start closed. One that staff may call needs its own GRANT.
ALTER DEFAULT PRIVILEGES FOR ROLE postgres REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public
  REVOKE EXECUTE ON FUNCTIONS FROM anon, authenticated;

-- The table rules let anyone in the shop write these, whatever their
-- permissions. The app only reads them (`_serverAuthoritativeTables`).
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON
  public.sales, public.sale_items, public.sale_payments, public.sale_approvals,
  public.credit_notes, public.credit_note_items, public.commissions,
  public.daily_kpi_snapshots, public.daily_payment_method_snapshots,
  public.daily_product_sales_snapshots
  FROM anon, authenticated;

-- Copies from May 2026 that anyone could read. Kept, but closed.
ALTER TABLE IF EXISTS public.backup_products_20260519 ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS public.backup_item_groups_20260519 ENABLE ROW LEVEL SECURITY;
DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['backup_products_20260519', 'backup_item_groups_20260519'] LOOP
    IF to_regclass('public.' || t) IS NOT NULL THEN
      EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
    END IF;
  END LOOP;
END $$;
