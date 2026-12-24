-- Approving, rejecting, voiding and deleting an invoice each happen in one go,
-- one at a time. They were several requests: two people approving at the same
-- moment left it waiting for ever, and two voiding put the goods back twice.
-- Run before the manage-sale function that calls these.

CREATE OR REPLACE FUNCTION public.approve_sale_v1(p_sale_id uuid, p_tenant_id uuid, p_user uuid, p_notes text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE
  v_sale public.sales%ROWTYPE;
  v_is_owner boolean;
  v_owner boolean; v_staff boolean; v_mine boolean;
  v_needed int; v_count int; v_final boolean;
BEGIN
  SELECT * INTO v_sale FROM public.sales WHERE id = p_sale_id AND tenant_id = p_tenant_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sale not found in backend. Ensure the invoice has synced.';
  END IF;
  IF v_sale.status IS DISTINCT FROM 'pending_approval' THEN
    RAISE EXCEPTION 'Sale (%) must be pending approval to be approved', v_sale.status;
  END IF;

  SELECT lower(role) = 'owner' INTO v_is_owner FROM public.profiles
    WHERE user_id = p_user AND tenant_id = p_tenant_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Profile not found'; END IF;
  v_is_owner := COALESCE(v_is_owner, false);

  -- One place for an Owner and one for anyone else.
  SELECT COALESCE(bool_or(lower(p.role) = 'owner'), false),
         COALESCE(bool_or(lower(p.role) IS DISTINCT FROM 'owner'), false),
         COALESCE(bool_or(a.approver_user_id = p_user), false)
    INTO v_owner, v_staff, v_mine
    FROM public.sale_approvals a
    JOIN public.profiles p ON p.user_id = a.approver_user_id AND p.tenant_id = p_tenant_id
    WHERE a.sale_id = p_sale_id AND a.decision = 'approved';

  IF v_mine THEN RAISE EXCEPTION 'You have already approved this invoice.'; END IF;
  IF v_is_owner AND v_owner THEN RAISE EXCEPTION 'An Owner has already approved this invoice.'; END IF;
  IF NOT v_is_owner AND v_staff THEN
    RAISE EXCEPTION 'An authorized staff member has already approved this invoice.';
  END IF;

  INSERT INTO public.sale_approvals (sale_id, tenant_id, approver_user_id, decision, notes)
    VALUES (p_sale_id, p_tenant_id, p_user, 'approved', p_notes)
    ON CONFLICT (sale_id, approver_user_id) DO UPDATE
      SET decision = 'approved', notes = EXCLUDED.notes, created_at = now()
      WHERE sale_approvals.decision <> 'approved';

  v_owner := v_owner OR v_is_owner;
  v_staff := v_staff OR NOT v_is_owner;
  v_needed := GREATEST(1, COALESCE(v_sale.required_approvals, 2));
  v_count := LEAST(v_owner::int + v_staff::int, v_needed);
  v_final := v_count >= v_needed;

  UPDATE public.sales SET
    approval_count = v_count,
    status = CASE WHEN v_final THEN 'approved' ELSE 'pending_approval' END,
    approved_by = CASE WHEN v_final THEN p_user END,
    completed_at = CASE WHEN v_final AND payment_status = 'paid' AND fulfillment_status = 'fulfilled'
      THEN now() ELSE completed_at END,
    updated_at = now()
  WHERE id = p_sale_id;

  -- Commissions are worked out only once it is fully approved.
  IF v_final THEN PERFORM public.recalculate_sale_commissions(p_sale_id); END IF;

  RETURN jsonb_build_object('status', CASE WHEN v_final THEN 'approved' ELSE 'pending_approval' END,
    'sale_id', p_sale_id, 'approval_count', v_count, 'required_approvals', v_needed);
END;
$$;

-- p_how: rejected, voided or deleted. Released goods go back in stock.
CREATE OR REPLACE FUNCTION public.close_sale_v1(p_sale_id uuid, p_tenant_id uuid, p_user uuid, p_how text, p_reason text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_sale public.sales%ROWTYPE;
BEGIN
  IF p_how IS NULL OR p_how NOT IN ('rejected', 'voided', 'deleted') THEN
    RAISE EXCEPTION 'Unknown way to close an invoice';
  END IF;
  SELECT * INTO v_sale FROM public.sales WHERE id = p_sale_id AND tenant_id = p_tenant_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Sale not found';
  END IF;
  IF p_how = 'rejected' AND v_sale.status IS DISTINCT FROM 'pending_approval' THEN
    RAISE EXCEPTION 'Sale (%) must be pending approval to be rejected', v_sale.status;
  END IF;
  IF p_how = 'voided' AND v_sale.status IN ('voided', 'rejected') THEN
    RAISE EXCEPTION 'Cannot void a rejected or already voided sale';
  END IF;

  -- One that is still waiting stops only a delete.
  IF EXISTS (SELECT 1 FROM public.credit_notes
      WHERE (original_sale_id = p_sale_id AND (p_how = 'deleted' OR status IN ('approved', 'applied')))
         OR (applied_to_sale_id = p_sale_id AND p_how = 'deleted')) THEN
    RAISE EXCEPTION 'This invoice has a credit note, so it can''t be %.', p_how;
  END IF;
  IF COALESCE(v_sale.amount_paid, 0) > 0 THEN
    RAISE EXCEPTION 'This invoice has payments on it. Remove the payments first.';
  END IF;

  IF v_sale.fulfillment_status = 'fulfilled' THEN
    PERFORM public.return_sale_goods(p_sale_id, v_sale.branch_id);
  END IF;

  IF p_how = 'deleted' THEN
    DELETE FROM public.sales WHERE id = p_sale_id; -- Takes its lines and approvals along.
    RETURN jsonb_build_object('success', true, 'deleted_sale_id', p_sale_id);
  END IF;

  -- It earns no commission.
  DELETE FROM public.commissions WHERE sale_id = p_sale_id AND status = 'pending';

  IF p_how = 'rejected' THEN
    -- The reason is on the decision; the notes stay.
    INSERT INTO public.sale_approvals (sale_id, tenant_id, approver_user_id, decision, notes)
      VALUES (p_sale_id, p_tenant_id, p_user, 'rejected', COALESCE(NULLIF(p_reason, ''), 'Rejected'))
      ON CONFLICT (sale_id, approver_user_id) DO UPDATE
        SET decision = 'rejected', notes = EXCLUDED.notes, created_at = now();
    UPDATE public.sales SET
      status = 'rejected', fulfillment_status = 'unfulfilled', approved_by = p_user,
      approval_count = 0, updated_at = now()
    WHERE id = p_sale_id;
  ELSE
    UPDATE public.sales SET
      status = 'voided', fulfillment_status = 'unfulfilled', voided_at = now(),
      notes = COALESCE(notes, '') || E'\n[VOIDED] ' || COALESCE(NULLIF(p_reason, ''), 'Voided by user'),
      updated_at = now()
    WHERE id = p_sale_id;
  END IF;
  RETURN jsonb_build_object('status', p_how, 'sale_id', p_sale_id);
END;
$$;

DO $$
DECLARE f text;
BEGIN
  FOREACH f IN ARRAY ARRAY['public.approve_sale_v1(uuid, uuid, uuid, text)',
      'public.close_sale_v1(uuid, uuid, uuid, text, text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f);
  END LOOP;
END;
$$;
