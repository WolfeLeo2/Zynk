-- Tests for 20261222000000_low_stock_default_level.sql. Run: supabase/tests/run_local.sh
\set ON_ERROR_STOP 1
BEGIN;

INSERT INTO public.tenants (id, name) VALUES
  ('00000000-0000-0000-0000-0000000000a1', 'Test A');
INSERT INTO public.branches (id, tenant_id, name) VALUES
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000a1', 'A main');

-- Low is at or under the level when that is above 0, otherwise at or under 5.
CREATE TEMP TABLE cases (name text, quantity numeric, level integer, service boolean, low boolean);
INSERT INTO cases VALUES
  ('no level, 5 left',      5,    0,    false, true),
  ('no level, 5.5 left',    5.5,  0,    false, false),
  ('level unknown, 3 left', 3,    NULL, false, true),
  ('level 10, 10 left',     10,   10,   false, true),
  ('level 10, 11 left',     11,   10,   false, false),
  ('level 2, 3 left',       3,    2,    false, false),
  ('none left',             0,    0,    false, true),
  ('oversold',              -2,   0,    false, true),
  ('a service',             0,    0,    true,  false);

DO $$
DECLARE c record; v_product uuid; v_count integer;
BEGIN
  FOR c IN SELECT * FROM cases LOOP
    DELETE FROM public.stock WHERE tenant_id = '00000000-0000-0000-0000-0000000000a1';
    INSERT INTO public.products (tenant_id, name, is_service)
    VALUES ('00000000-0000-0000-0000-0000000000a1', c.name, c.service) RETURNING id INTO v_product;
    INSERT INTO public.stock (tenant_id, branch_id, product_id, quantity, reorder_level)
    VALUES ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1', v_product, c.quantity, c.level);

    PERFORM public.refresh_daily_operational_aggregates('2001-01-01');
    SELECT low_stock_count INTO v_count FROM public.daily_kpi_snapshots
    WHERE snapshot_date = '2001-01-01' AND branch_id = '00000000-0000-0000-0000-0000000000b1';
    ASSERT v_count = c.low::integer, format('%s: counted %s', c.name, v_count);
  END LOOP;
END $$;

SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
