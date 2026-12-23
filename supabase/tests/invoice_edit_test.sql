-- Tests for 20261103000000_atomic_invoice_edit.sql. Run: supabase/tests/run_local.sh
\set ON_ERROR_STOP 1
BEGIN;

INSERT INTO public.tenants (id, name) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'Test A'),
  ('00000000-0000-0000-0000-0000000000a2', 'Test B');
INSERT INTO public.branches (id, tenant_id, name) VALUES
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'A main');
INSERT INTO public.products (id, tenant_id, name) VALUES
  ('00000000-0000-0000-0000-0000000000c1', '00000000-0000-0000-0000-0000000000a1', 'Tile'),
  ('00000000-0000-0000-0000-0000000000c2', '00000000-0000-0000-0000-0000000000a1', 'Grout');
-- Paying an invoice releases its stock.
INSERT INTO public.stock (tenant_id, branch_id, product_id, quantity) VALUES
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c1', 10),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000c2', 10);

DO $$
DECLARE r jsonb; v_caught text; v_inv uuid := '00000000-0000-0000-0000-000000000201';
BEGIN
  r := create_invoice_v2(v_inv, '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
        NULL, NULL, NULL,
        jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 1, 'unit_price', 100)),
        NULL, NULL, 0, 0, 100);

  -- Edit: the client's line totals (999) are ignored; zero-quantity lines are
  -- removals; fractional lines are rounded like everywhere else.
  r := update_invoice_draft_v2(v_inv, '00000000-0000-0000-0000-0000000000a1', NULL, NULL,
        jsonb_build_array(
          jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 0.5, 'unit_price', 33.33, 'total', 999),
          jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c2', 'quantity', 2, 'unit_price', 10, 'discount', 1, 'total', 999),
          jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 0, 'unit_price', 50)),
        'edited', NULL);
  ASSERT (r->>'grand_total')::numeric = 35.67, r::text;            -- 16.67 + 19.00
  ASSERT (SELECT grand_total FROM sales WHERE id = v_inv) = 35.67, 'stored total';
  ASSERT (SELECT subtotal FROM sales WHERE id = v_inv) = 35.67;
  ASSERT (SELECT sum(total) FROM sale_items WHERE sale_id = v_inv) = 35.67, 'lines add up to total';
  ASSERT (SELECT count(*) FROM sale_items WHERE sale_id = v_inv) = 2, 'zero-quantity line removed';
  ASSERT (SELECT notes FROM sales WHERE id = v_inv) = 'edited';

  -- Another tenant can't edit it, even with the right sale id.
  BEGIN
    PERFORM update_invoice_draft_v2(v_inv, '00000000-0000-0000-0000-0000000000a2', NULL, NULL,
      jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 1, 'unit_price', 1)), NULL, NULL);
  EXCEPTION WHEN OTHERS THEN v_caught := SQLERRM; END;
  ASSERT v_caught = 'Sale not found', 'cross-tenant edit, got: ' || coalesce(v_caught, 'none');

  -- All lines removed → refused, invoice unchanged.
  v_caught := NULL;
  BEGIN
    PERFORM update_invoice_draft_v2(v_inv, '00000000-0000-0000-0000-0000000000a1', NULL, NULL,
      jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 0)), NULL, NULL);
  EXCEPTION WHEN OTHERS THEN v_caught := SQLERRM; END;
  ASSERT v_caught = 'Invoice must have at least one item', coalesce(v_caught, 'none');
  ASSERT (SELECT count(*) FROM sale_items WHERE sale_id = v_inv) = 2, 'failed edit must not drop items';

  -- A bad line rolls the whole edit back (no half-replaced items).
  v_caught := NULL;
  BEGIN
    PERFORM update_invoice_draft_v2(v_inv, '00000000-0000-0000-0000-0000000000a1', NULL, NULL,
      jsonb_build_array(
        jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 1, 'unit_price', 5),
        jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c2', 'quantity', 1, 'unit_price', -5)), NULL, NULL);
  EXCEPTION WHEN OTHERS THEN v_caught := SQLERRM; END;
  ASSERT v_caught LIKE '%unit_price must be non-negative%', coalesce(v_caught, 'none');
  ASSERT (SELECT grand_total FROM sales WHERE id = v_inv) = 35.67, 'failed edit changed the total';

  ASSERT NOT has_function_privilege('authenticated', 'public.update_invoice_draft_v2(uuid,uuid,uuid,uuid,jsonb,text,timestamptz)', 'EXECUTE');
END $$;

-- ── Payments stay through unapproving and editing (20261222000250) ──
CREATE FUNCTION pg_temp.held() RETURNS numeric LANGUAGE sql AS $$
  SELECT quantity FROM public.stock WHERE product_id = '00000000-0000-0000-0000-0000000000c1'
$$;
-- An approved invoice for one tile at p_price, with these payments on it.
CREATE FUNCTION pg_temp.approved(p_price numeric, p_payments numeric[]) RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE v_id uuid := gen_random_uuid(); v_pay numeric; n int := 0;
BEGIN
  PERFORM create_invoice_v2(v_id, '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1',
    NULL, NULL, NULL,
    jsonb_build_array(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 1, 'unit_price', p_price)),
    NULL, NULL, 0, 0, p_price);
  UPDATE public.sales SET status = 'approved', approval_count = 2 WHERE id = v_id;
  FOREACH v_pay IN ARRAY p_payments LOOP
    n := n + 1;
    PERFORM record_sale_payment_v2(gen_random_uuid(), v_id, '00000000-0000-0000-0000-0000000000a1', v_pay, 'mpesa', 'REF' || n);
  END LOOP;
  RETURN v_id;
END $$;
-- Takes the invoice's goods out of stock, as the server's Release does.
CREATE FUNCTION pg_temp.release(p_sale uuid) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  PERFORM public.decrement_stock(product_id, '00000000-0000-0000-0000-0000000000b1', quantity)
    FROM public.sale_items WHERE sale_id = p_sale;
  UPDATE public.sales SET fulfillment_status = 'fulfilled' WHERE id = p_sale;
END $$;
-- Replaces the invoice's lines with one tile at each of these prices.
CREATE FUNCTION pg_temp.edit(p_sale uuid, VARIADIC p_prices numeric[]) RETURNS jsonb LANGUAGE sql AS $$
  SELECT public.update_invoice_draft_v2(p_sale, '00000000-0000-0000-0000-0000000000a1', NULL, NULL,
    (SELECT jsonb_agg(jsonb_build_object('product_id', '00000000-0000-0000-0000-0000000000c1', 'quantity', 1, 'unit_price', p)) FROM unnest(p_prices) p),
    NULL, NULL)
$$;

DO $$
DECLARE
  t uuid := '00000000-0000-0000-0000-0000000000a1';
  v uuid; r jsonb; s public.sales%ROWTYPE; v_caught text; v_before numeric; v_pay uuid;
BEGIN
  -- 148,000 with 88,000 paid in two payments: unapprove, then add 5,000.
  v_before := pg_temp.held();
  v := pg_temp.approved(148000, ARRAY[50000, 38000]);
  INSERT INTO sale_approvals (sale_id, tenant_id, approver_user_id, decision) VALUES (v, t, gen_random_uuid(), 'approved');
  UPDATE sales SET completed_at = now() WHERE id = v;
  r := unapprove_sale_v1(v, t);
  ASSERT r->>'status' = 'pending_approval' AND r->>'sale_id' = v::text, r::text;
  SELECT * INTO s FROM sales WHERE id = v;
  ASSERT s.status = 'pending_approval' AND s.approval_count = 0 AND s.approved_by IS NULL AND s.completed_at IS NULL, 'approval was not cleared';
  ASSERT s.amount_paid = 88000 AND s.payment_status = 'partially_paid', 'unapproving changed what was paid';
  ASSERT NOT EXISTS (SELECT 1 FROM sale_approvals WHERE sale_id = v), 'approvals were kept';
  ASSERT pg_temp.held() = v_before, 'stock is not as it was before the invoice';
  PERFORM pg_temp.edit(v, 148000, 5000);
  SELECT * INTO s FROM sales WHERE id = v;
  ASSERT s.grand_total - s.amount_paid = 65000 AND s.payment_status = 'partially_paid', 'owed after adding an item';
  ASSERT (SELECT array_agg(reference_number || ':' || amount::int ORDER BY reference_number) FROM sale_payments WHERE sale_id = v)
    = ARRAY['REF1:50000', 'REF2:38000'], 'a payment or its reference was lost';

  -- Down to exactly what was paid is paid. One shilling less is refused.
  BEGIN
    PERFORM pg_temp.edit(v, 87999);
    RAISE EXCEPTION 'not refused';
  EXCEPTION WHEN OTHERS THEN
    ASSERT SQLERRM = 'The total can''t be less than the KES 88,000 already paid. Remove a payment first.', SQLERRM;
  END;
  ASSERT (SELECT grand_total FROM sales WHERE id = v) = 153000, 'a refused edit changed the total';
  ASSERT (SELECT count(*) FROM sale_items WHERE sale_id = v) = 2, 'a refused edit changed the items';
  PERFORM pg_temp.edit(v, 88000);
  ASSERT (SELECT payment_status FROM sales WHERE id = v) = 'paid', 'paid in full after lowering';

  -- Fully paid, then an item is added: part paid.
  PERFORM pg_temp.edit(v, 88000, 100);
  ASSERT (SELECT payment_status FROM sales WHERE id = v) = 'partially_paid', 'part paid after adding';

  -- Paid too much already: items can still be added.
  v := pg_temp.approved(100, ARRAY[150]);
  PERFORM unapprove_sale_v1(v, t);
  PERFORM pg_temp.edit(v, 100, 20);
  SELECT * INTO s FROM sales WHERE id = v;
  ASSERT s.grand_total = 120 AND s.payment_status = 'paid', 'an overpaid invoice could not grow';

  -- Released goods go back once, and only an approved invoice is unapproved.
  v := pg_temp.approved(100, ARRAY[]::numeric[]);
  v_before := pg_temp.held();
  PERFORM pg_temp.release(v);
  ASSERT pg_temp.held() = v_before - 1;
  PERFORM unapprove_sale_v1(v, t);
  ASSERT pg_temp.held() = v_before AND (SELECT fulfillment_status FROM sales WHERE id = v) = 'unfulfilled', 'goods did not go back';
  BEGIN
    PERFORM unapprove_sale_v1(v, t);
    RAISE EXCEPTION 'not refused';
  EXCEPTION WHEN OTHERS THEN
    ASSERT SQLERRM = 'Only approved invoices can be unapproved.', SQLERRM;
  END;
  ASSERT pg_temp.held() = v_before, 'a second unapprove moved stock';

  -- A waiting invoice that was released: the old goods go back, and it needs
  -- releasing again with the new ones.
  PERFORM pg_temp.release(v);
  PERFORM pg_temp.edit(v, 100, 20, 30);
  ASSERT pg_temp.held() = v_before AND (SELECT fulfillment_status FROM sales WHERE id = v) = 'unfulfilled', 'editing left the old goods out';
  PERFORM pg_temp.release(v);
  ASSERT pg_temp.held() = v_before - 3, 'the new goods were not released';

  -- Removing one payment, once.
  v := pg_temp.approved(100, ARRAY[30, 70]);
  SELECT id INTO v_pay FROM sale_payments WHERE sale_id = v AND amount = 70;
  r := remove_sale_payment_v1(v_pay, v, t);
  ASSERT (r->>'amount_paid')::numeric = 30 AND r->>'payment_status' = 'partially_paid', r::text;
  BEGIN
    PERFORM remove_sale_payment_v1(v_pay, v, t);
    RAISE EXCEPTION 'not refused';
  EXCEPTION WHEN OTHERS THEN
    ASSERT SQLERRM = 'Payment not found', SQLERRM;
  END;
  ASSERT (SELECT amount_paid FROM sales WHERE id = v) = 30, 'removed twice';

  -- Only the server functions may call these.
  ASSERT NOT has_function_privilege('authenticated', 'public.unapprove_sale_v1(uuid, uuid)', 'execute');
  ASSERT NOT has_function_privilege('authenticated', 'public.remove_sale_payment_v1(uuid, uuid, uuid)', 'execute');
END $$;

SELECT 'ALL INVOICE EDIT TESTS PASSED' AS result;
ROLLBACK;
