-- Unapproving and editing an invoice keep its payments. Both used to delete them.
-- Editing one that was released puts the old goods back, so it must be released
-- again. Removing a payment is one locked step, so it cannot be taken off twice.

CREATE FUNCTION public.sale_payment_status(p_paid numeric, p_total numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE
    WHEN COALESCE(p_paid, 0) <= 0 THEN 'unpaid'
    WHEN p_paid >= COALESCE(p_total, 0) THEN 'paid'
    ELSE 'partially_paid'
  END;
$function$;

-- Puts an invoice's goods back in stock. The caller holds the lock on the sale.
CREATE FUNCTION public.return_sale_goods(p_sale_id uuid, p_branch_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r record;
BEGIN
  -- In the same order as release_sale_v1, so the two cannot block each other.
  FOR r IN
    SELECT product_id, quantity FROM public.sale_items
    WHERE sale_id = p_sale_id AND quantity > 0 ORDER BY product_id
  LOOP
    PERFORM public.increment_stock(r.product_id, p_branch_id, r.quantity);
  END LOOP;
END;
$function$;

CREATE FUNCTION public.unapprove_sale_v1(p_sale_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_sale public.sales%ROWTYPE;
BEGIN
  SELECT * INTO v_sale FROM public.sales WHERE id = p_sale_id AND tenant_id = p_tenant_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sale not found';
  END IF;
  IF v_sale.status IS DISTINCT FROM 'approved' THEN
    RAISE EXCEPTION 'Only approved invoices can be unapproved.';
  END IF;

  IF v_sale.fulfillment_status = 'fulfilled' THEN
    PERFORM public.return_sale_goods(p_sale_id, v_sale.branch_id);
  END IF;
  DELETE FROM public.sale_approvals WHERE sale_id = p_sale_id;
  -- Worked out again when it is approved again.
  DELETE FROM public.commissions WHERE sale_id = p_sale_id AND status = 'pending';

  UPDATE public.sales SET
    status = 'pending_approval', approval_count = 0, approved_by = NULL,
    fulfillment_status = 'unfulfilled', completed_at = NULL, updated_at = now()
  WHERE id = p_sale_id;

  RETURN jsonb_build_object('status', 'pending_approval', 'sale_id', p_sale_id);
END;
$function$;

CREATE FUNCTION public.remove_sale_payment_v1(p_payment_id uuid, p_sale_id uuid, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_sale public.sales%ROWTYPE; v_amount numeric; v_paid numeric; v_status text;
BEGIN
  SELECT * INTO v_sale FROM public.sales WHERE id = p_sale_id AND tenant_id = p_tenant_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sale not found';
  END IF;
  DELETE FROM public.sale_payments WHERE id = p_payment_id AND sale_id = p_sale_id RETURNING amount INTO v_amount;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Payment not found';
  END IF;

  v_paid := GREATEST(0, COALESCE(v_sale.amount_paid, 0) - COALESCE(v_amount, 0));
  v_status := public.sale_payment_status(v_paid, v_sale.grand_total);
  UPDATE public.sales SET
    amount_paid = v_paid, payment_status = v_status,
    completed_at = CASE WHEN v_status = 'paid' THEN completed_at END, updated_at = now()
  WHERE id = p_sale_id;

  RETURN jsonb_build_object('sale_id', p_sale_id, 'amount_paid', v_paid, 'payment_status', v_status);
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_invoice_draft_v2(p_sale_id uuid, p_tenant_id uuid, p_customer_id uuid, p_salesperson_id uuid, p_items jsonb, p_notes text, p_due_date timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_sale public.sales%ROWTYPE;
  v_totals record;
  v_item jsonb;
  v_now timestamptz := now();
BEGIN
  -- The row lock makes the checks below hold until commit: record_sale_payment_v2
  -- locks the same row, so a payment waits for (or is waited on by) this edit.
  SELECT * INTO v_sale FROM public.sales
    WHERE id = p_sale_id AND tenant_id = p_tenant_id
    FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sale not found';
  END IF;
  IF v_sale.status IS DISTINCT FROM 'pending_approval' THEN
    RAISE EXCEPTION 'Only pending approval invoices can be edited';
  END IF;

  -- Lines set to quantity 0 in the editor are removals, as before.
  SELECT COALESCE(jsonb_agg(i), '[]'::jsonb) INTO p_items
    FROM jsonb_array_elements(COALESCE(p_items, '[]'::jsonb)) i
    WHERE COALESCE((i->>'quantity')::numeric, 0) > 0;
  IF jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Invoice must have at least one item';
  END IF;

  -- Order-level tax/discount are the invoice's own, not editable here.
  v_totals := public.compute_sale_totals(p_items, v_sale.tax_amount, v_sale.discount_amount, NULL);

  -- Payments stay on it, so the total can't drop below them. One that was
  -- already overpaid can still grow.
  IF v_totals.grand_total < v_sale.amount_paid AND v_totals.grand_total < v_sale.grand_total THEN
    RAISE EXCEPTION 'The total can''t be less than the KES % already paid. Remove a payment first.',
      rtrim(to_char(v_sale.amount_paid, 'FM999,999,999,990.99'), '.');
  END IF;

  IF v_sale.fulfillment_status = 'fulfilled' THEN
    PERFORM public.return_sale_goods(p_sale_id, v_sale.branch_id);
  END IF;

  UPDATE public.sales SET
    customer_id = p_customer_id,
    salesperson_id = p_salesperson_id,
    subtotal = v_totals.subtotal,
    total_amount = v_totals.grand_total,
    grand_total = v_totals.grand_total,
    payment_status = public.sale_payment_status(v_sale.amount_paid, v_totals.grand_total),
    fulfillment_status = 'unfulfilled',
    completed_at = NULL,
    notes = p_notes,
    due_date = p_due_date,
    updated_at = v_now
  WHERE id = p_sale_id;

  DELETE FROM public.sale_items WHERE sale_id = p_sale_id;
  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    INSERT INTO public.sale_items(
      id, sale_id, tenant_id, product_id, quantity, unit_price, cost_price,
      tax_amount, discount, total, product_name, created_at, updated_at)
    VALUES (
      COALESCE((v_item->>'id')::uuid, gen_random_uuid()), p_sale_id, p_tenant_id,
      (v_item->>'product_id')::uuid, (v_item->>'quantity')::numeric,
      COALESCE((v_item->>'unit_price')::numeric,0), COALESCE((v_item->>'cost_price')::numeric,0),
      COALESCE((v_item->>'tax_amount')::numeric,0), COALESCE((v_item->>'discount')::numeric,0),
      public.sale_line_total(v_item), v_item->>'product_name', v_now, v_now);
  END LOOP;

  RETURN jsonb_build_object('sale_id', p_sale_id, 'status', v_sale.status,
    'subtotal', v_totals.subtotal, 'grand_total', v_totals.grand_total);
END;
$function$;

-- Only the server functions, which check permissions first.
REVOKE ALL ON FUNCTION public.return_sale_goods(uuid, uuid), public.unapprove_sale_v1(uuid, uuid),
  public.remove_sale_payment_v1(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.return_sale_goods(uuid, uuid), public.unapprove_sale_v1(uuid, uuid),
  public.remove_sale_payment_v1(uuid, uuid, uuid) TO service_role;
