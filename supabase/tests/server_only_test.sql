-- Bug 26: only the server may record payments, change stock or complete sales.
-- Rolls back, so it is safe on a database in use.
\set ON_ERROR_STOP on
begin;
insert into tenants (id, name) values ('00000000-0000-4000-8000-0000000000a1', 'A');
insert into branches (id, tenant_id, name) values
  ('00000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000a1', 'A1');
insert into products (id, tenant_id, name) values
  ('00000000-0000-4000-8000-0000000000e1', '00000000-0000-4000-8000-0000000000a1', 'Tile');
insert into stock (tenant_id, branch_id, product_id, quantity) values
  ('00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000e1', 10);
insert into auth.users (id, email) values ('00000000-0000-4000-8000-0000000000b2', 'server-only@test.local');
insert into profiles (user_id, tenant_id, role, permissions, display_name) values
  ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a1', 'Cashier', '["pos_access"]', 'Cashier');
insert into sales (id, tenant_id, branch_id, invoice_number, sale_type, status, payment_status, grand_total, subtotal) values
  ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000c1', 'T-1', 'sale', 'approved', 'unpaid', 100, 100);

create temp table attack (what text, sql text) on commit drop;
insert into attack values
  ('record a payment', $$select record_sale_payment_v2(gen_random_uuid(), '00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000a1', 100, 'cash', 'FAKE', null, false, null)$$),
  ('take stock', $$select decrement_stock('00000000-0000-4000-8000-0000000000e1', '00000000-0000-4000-8000-0000000000c1', 5)$$),
  ('add stock', $$select increment_stock('00000000-0000-4000-8000-0000000000e1', '00000000-0000-4000-8000-0000000000c1', 5)$$),
  ('write a payment', $$insert into sale_payments (sale_id, tenant_id, branch_id, amount, payment_method) values ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000c1', 100, 'cash')$$),
  ('mark a sale paid', $$update sales set payment_status = 'paid', amount_paid = 100 where id = '00000000-0000-4000-8000-0000000000f1'$$),
  ('delete a sale', $$delete from sales where id = '00000000-0000-4000-8000-0000000000f1'$$),
  ('approve a sale', $$insert into sale_approvals (sale_id, tenant_id, approver_user_id, decision) values ('00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000b2', 'approved')$$),
  ('read the old backups', $$select count(*) from backup_products_20260519$$);
grant select on attack to anon, authenticated;

do $$
declare a attack; who text; bad text := '';
begin
  foreach who in array array['anon', 'authenticated'] loop
    perform set_config('request.jwt.claims', case who when 'anon' then '{"role":"anon"}'
      else '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated"}' end, true);
    for a in select * from attack loop
      begin
        execute format('set local role %I', who);
        execute a.sql;
        bad := bad || format(E'\n  %s could %s', who, a.what);
        raise exception using errcode = 'P0U0U'; -- Undo it.
      exception
        when insufficient_privilege then null;
        when sqlstate 'P0U0U' then null;
        when others then bad := bad || format(E'\n  %s got past the lock to %s: %s', who, a.what, sqlerrm);
      end;
      reset role;
    end loop;
  end loop;
  if bad <> '' then raise exception 'FAIL%', bad; end if;
end $$;

-- Everything callable from outside, so a new function can't be left open.
do $$
declare open text;
begin
  select string_agg(p.proname, ', ' order by p.proname) into open
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public' and p.prorettype <> 'trigger'::regtype
    and not exists (select 1 from pg_depend d where d.objid = p.oid and d.deptype = 'e')
    and (has_function_privilege('anon', p.oid, 'execute') or has_function_privilege('authenticated', p.oid, 'execute'))
    and p.proname not in ('current_tenant_id', 'can_i');
  if open is not null then raise exception 'FAIL open to callers: %', open; end if;
end $$;

-- A function made later is closed until someone opens it.
create function public.made_later() returns int language sql as 'select 1';
do $$ begin
  if has_function_privilege('anon', 'public.made_later()', 'execute')
    or has_function_privilege('authenticated', 'public.made_later()', 'execute') then
    raise exception 'FAIL new functions start open';
  end if;
  if not has_function_privilege('service_role', 'public.made_later()', 'execute') then
    raise exception 'FAIL the server cannot call new functions';
  end if;
end $$;

-- The server still can, and staff still read their own shop.
set local role service_role;
select decrement_stock('00000000-0000-4000-8000-0000000000e1', '00000000-0000-4000-8000-0000000000c1', 1);
select record_sale_payment_v2(gen_random_uuid(), '00000000-0000-4000-8000-0000000000f1', '00000000-0000-4000-8000-0000000000a1', 40, 'cash', 'R1', null, false, null);
reset role;
set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
do $$ begin
  if (select amount_paid from sales where id = '00000000-0000-4000-8000-0000000000f1') is distinct from 40 then
    raise exception 'FAIL staff cannot read their sales';
  end if;
end $$;
rollback;
\echo ok server_only_test
