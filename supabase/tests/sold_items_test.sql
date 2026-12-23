-- Tests for 20261222000210_keep_sold_items.sql. Everything is rolled back.
\set ON_ERROR_STOP 1
BEGIN;

INSERT INTO public.tenants (id, name) VALUES ('00000000-0000-0000-0000-0000000000a1', 'Sold items');
INSERT INTO public.branches (id, tenant_id, name) VALUES
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'Main');
INSERT INTO public.item_groups (id, tenant_id, name) VALUES
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000a1', 'Tiles');
INSERT INTO public.products (id, tenant_id, name, item_group_id, parent_id) VALUES
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000a1', 'Sold', '00000000-0000-0000-0000-0000000000d1', NULL),
  ('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-0000000000a1', 'Never sold', '00000000-0000-0000-0000-0000000000d1', NULL),
  ('00000000-0000-0000-0000-0000000000c3', '00000000-0000-0000-0000-0000000000a1', 'Sold size', NULL, '00000000-0000-0000-0000-0000000000c2');
INSERT INTO public.stock (tenant_id, branch_id, product_id, quantity)
SELECT tenant_id, '00000000-0000-0000-0000-0000000000b1', id, 1 FROM public.products
WHERE tenant_id = '00000000-0000-0000-0000-0000000000a1';
INSERT INTO public.sales (id, tenant_id, branch_id, invoice_number, sale_type, grand_total, amount_paid, status, fulfillment_status, payment_status)
VALUES ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', 'T-1', 'invoice', 30, 0, 'approved', 'fulfilled', 'unpaid');
-- No name on the lines, as on older invoices: it comes from the item.
INSERT INTO public.sale_items (sale_id, tenant_id, product_id, quantity, unit_price, total) VALUES
  ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000c1', 2, 10, 20),
  ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000c3', 1, 10, 10);

-- What "Delete group and its items" sends, one row at a time.
DELETE FROM public.products WHERE id = '00000000-0000-0000-0000-0000000000c1';
DELETE FROM public.products WHERE id = '00000000-0000-0000-0000-0000000000c2';
DELETE FROM public.item_groups WHERE id = '00000000-0000-0000-0000-0000000000d1';

DO $$
DECLARE p public.products%ROWTYPE;
BEGIN
  ASSERT (SELECT count(*) FROM sale_items WHERE sale_id = '00000000-0000-0000-0000-0000000000e1') = 2, 'an old invoice lost a line';
  SELECT * INTO p FROM products WHERE id = '00000000-0000-0000-0000-0000000000c1';
  ASSERT p.name = 'Sold' AND p.deleted_at IS NOT NULL AND p.item_group_id IS NULL, 'a sold item is kept, hidden, out of its group';
  ASSERT NOT EXISTS (SELECT 1 FROM products WHERE id = '00000000-0000-0000-0000-0000000000c2'), 'an item never sold is deleted';
  SELECT * INTO p FROM products WHERE id = '00000000-0000-0000-0000-0000000000c3';
  ASSERT p.deleted_at IS NOT NULL AND p.parent_id IS NULL, 'a sold size of a deleted item is kept, hidden';

  -- Voiding still puts its goods back.
  PERFORM increment_stock('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000b1', 2);
  ASSERT (SELECT quantity FROM stock WHERE product_id = '00000000-0000-0000-0000-0000000000c1') = 3, 'stock did not go back';

  -- Hidden items (1 and 3 left) are not running low, and are not stock on hand.
  PERFORM refresh_daily_operational_aggregates('2001-01-01');
  ASSERT (SELECT coalesce(sum(low_stock_count), 0) FROM daily_kpi_snapshots
    WHERE snapshot_date = '2001-01-01' AND branch_id = '00000000-0000-0000-0000-0000000000b1') = 0, 'a deleted item is running low';
END $$;

\echo ok sold items
ROLLBACK;
