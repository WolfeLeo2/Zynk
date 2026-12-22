-- Bug 16: an Owner's changes to the shop are saved. Rolls back.
\set ON_ERROR_STOP on
begin;
insert into tenants (id, name, plan_type) values
  ('00000000-0000-4000-8000-0000000000a1', 'A', 'Basic'), ('00000000-0000-4000-8000-0000000000a2', 'B', 'Basic');
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000000b1', 'shop-owner@test.local'),
  ('00000000-0000-4000-8000-0000000000b2', 'shop-cashier@test.local');
insert into profiles (user_id, tenant_id, role) values
  ('00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000a1', 'Owner'),
  ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a1', 'Cashier');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b1","role":"authenticated"}';
update tenants set name = 'New', phone = '0700', address = 'Here', email = 'a@b.c', logo_url = 'http://x/l.jpg',
  plan_type = 'Free forever' where id = '00000000-0000-4000-8000-0000000000a1';
update tenants set name = 'Taken' where id = '00000000-0000-4000-8000-0000000000a2';
-- A cashier's change is ignored, not refused.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
update tenants set logo_url = 'http://x/other.jpg' where id = '00000000-0000-4000-8000-0000000000a1';

reset role;
do $$
declare t tenants;
begin
  select * into t from tenants where id = '00000000-0000-4000-8000-0000000000a1';
  if (t.name, t.phone, t.address, t.email, t.logo_url)
     is distinct from ('New', '0700', 'Here', 'a@b.c', 'http://x/l.jpg') then
    raise exception 'FAIL the shop is %', t;
  end if;
  if t.plan_type <> 'Basic' then raise exception 'FAIL the Owner changed the plan'; end if;
  if (select name from tenants where id = '00000000-0000-4000-8000-0000000000a2') <> 'B' then
    raise exception 'FAIL changed another shop';
  end if;
end $$;
rollback;
\echo ok tenant rules
