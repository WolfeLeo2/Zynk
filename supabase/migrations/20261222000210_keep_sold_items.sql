-- Deleting an item also deleted its lines from every past invoice. An item that
-- was ever sold is now hidden instead. Items never sold are still deleted.

ALTER TABLE public.products ADD COLUMN deleted_at timestamptz;

CREATE FUNCTION public.keep_sold_product()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF EXISTS (SELECT 1 FROM sale_items WHERE product_id = OLD.id)
     OR EXISTS (SELECT 1 FROM credit_note_items WHERE product_id = OLD.id) THEN
    -- Out of its group and its parent too, so that those can still be deleted.
    UPDATE products SET
      deleted_at = COALESCE(deleted_at, now()), item_group_id = NULL, parent_id = NULL, updated_at = now()
    WHERE id = OLD.id;
    RETURN NULL;
  END IF;
  RETURN OLD;
END;
$function$;

CREATE TRIGGER keep_sold_product BEFORE DELETE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.keep_sold_product();

-- The daily summary leaves hidden items out of low stock and stock value.
CREATE OR REPLACE FUNCTION public.refresh_daily_operational_aggregates(p_snapshot_date date DEFAULT (((now() AT TIME ZONE 'utc'::text))::date - 1))
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  DELETE FROM public.daily_kpi_snapshots
  WHERE snapshot_date = p_snapshot_date;

  INSERT INTO public.daily_kpi_snapshots (
    snapshot_date, tenant_id, branch_id, orders_count, gross_sales,
    payments_collected, pending_approval_count, low_stock_count,
    inventory_value, created_at, updated_at
  )
  WITH branch_scope AS (
    SELECT b.tenant_id, b.id AS branch_id
    FROM public.branches b
  ),
  sales_agg AS (
    SELECT
      s.tenant_id,
      s.branch_id,
      COUNT(*) FILTER (
        WHERE s.status NOT IN ('draft', 'voided', 'rejected', 'pending_approval')
      )::integer AS orders_count,
      COALESCE(
        SUM(
          CASE
            WHEN s.status NOT IN ('draft', 'voided', 'rejected')
            THEN s.grand_total
            ELSE 0
          END
        ),
        0
      )::numeric AS gross_sales,
      COUNT(*) FILTER (WHERE s.status = 'pending_approval')::integer AS pending_approval_count
    FROM public.sales s
    WHERE (s.created_at AT TIME ZONE 'utc')::date = p_snapshot_date
    GROUP BY s.tenant_id, s.branch_id
  ),
  payments_agg AS (
    SELECT
      sp.tenant_id,
      sp.branch_id,
      COALESCE(SUM(sp.amount), 0)::numeric AS payments_collected
    FROM public.sale_payments sp
    WHERE (sp.created_at AT TIME ZONE 'utc')::date = p_snapshot_date
    GROUP BY sp.tenant_id, sp.branch_id
  ),
  stock_agg AS (
    SELECT
      st.tenant_id,
      st.branch_id,
      COUNT(*) FILTER (
        WHERE st.quantity <= CASE WHEN st.reorder_level > 0 THEN st.reorder_level ELSE 5 END
          AND NOT COALESCE(p.is_service, false)
      )::integer AS low_stock_count,
      COALESCE(
        SUM(
          CASE
            WHEN st.quantity > 0 THEN st.quantity * COALESCE(p.cost_price, 0)
            ELSE 0
          END
        ),
        0
      )::numeric AS inventory_value
    FROM public.stock st
    LEFT JOIN public.products p ON p.id = st.product_id
    WHERE p.deleted_at IS NULL
    GROUP BY st.tenant_id, st.branch_id
  )
  SELECT
    p_snapshot_date,
    bs.tenant_id,
    bs.branch_id,
    COALESCE(sa.orders_count, 0),
    COALESCE(sa.gross_sales, 0),
    COALESCE(pa.payments_collected, 0),
    COALESCE(sa.pending_approval_count, 0),
    COALESCE(sta.low_stock_count, 0),
    COALESCE(sta.inventory_value, 0),
    now(),
    now()
  FROM branch_scope bs
  LEFT JOIN sales_agg sa
    ON sa.tenant_id = bs.tenant_id AND sa.branch_id = bs.branch_id
  LEFT JOIN payments_agg pa
    ON pa.tenant_id = bs.tenant_id AND pa.branch_id = bs.branch_id
  LEFT JOIN stock_agg sta
    ON sta.tenant_id = bs.tenant_id AND sta.branch_id = bs.branch_id;

  DELETE FROM public.daily_payment_method_snapshots
  WHERE snapshot_date = p_snapshot_date;

  INSERT INTO public.daily_payment_method_snapshots (
    snapshot_date, tenant_id, branch_id, payment_method, txn_count,
    total_amount, created_at, updated_at
  )
  SELECT
    p_snapshot_date,
    sp.tenant_id,
    sp.branch_id,
    COALESCE(NULLIF(sp.payment_method, ''), 'unknown') AS payment_method,
    COUNT(*)::integer,
    COALESCE(SUM(sp.amount), 0)::numeric,
    now(),
    now()
  FROM public.sale_payments sp
  WHERE (sp.created_at AT TIME ZONE 'utc')::date = p_snapshot_date
  GROUP BY sp.tenant_id, sp.branch_id, COALESCE(NULLIF(sp.payment_method, ''), 'unknown');

  DELETE FROM public.daily_product_sales_snapshots
  WHERE snapshot_date = p_snapshot_date;

  INSERT INTO public.daily_product_sales_snapshots (
    snapshot_date, tenant_id, branch_id, product_id, quantity_sold,
    revenue_total, created_at, updated_at
  )
  SELECT
    p_snapshot_date,
    s.tenant_id,
    s.branch_id,
    si.product_id,
    COALESCE(SUM(si.quantity), 0)::numeric,
    COALESCE(SUM(si.total), 0)::numeric,
    now(),
    now()
  FROM public.sale_items si
  INNER JOIN public.sales s ON s.id = si.sale_id
  WHERE (s.created_at AT TIME ZONE 'utc')::date = p_snapshot_date
    AND s.status NOT IN ('draft', 'voided', 'rejected')
  GROUP BY s.tenant_id, s.branch_id, si.product_id;
END;
$function$;
