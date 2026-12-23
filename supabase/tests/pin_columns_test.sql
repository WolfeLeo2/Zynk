-- Bug 20: stored PINs can't be read by signed-in people. Rolls back.
\set ON_ERROR_STOP on
begin;
insert into tenants (id, name) values ('00000000-0000-4000-8000-0000000000a1', 'A');
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000000b1', 'pin-owner@test.local'),
  ('00000000-0000-4000-8000-0000000000b2', 'pin-cashier@test.local');
insert into profiles (user_id, tenant_id, role, pin_hash, pin_lookup) values
  ('00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000a1', 'Owner', 'secret', 'secret'),
  ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a1', 'Cashier', null, null);

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated"}';
do $$
declare c text; n int;
begin
  foreach c in array array['pin_hash', 'pin_lookup'] loop
    begin
      execute format('select count(%I) from profiles', c) into n;
      raise exception 'FAIL a cashier can read %', c;
    exception when insufficient_privilege then null;
    end;
  end loop;
  -- Everything the app uses still reads.
  select count(*) into n from (
    select id, user_id, tenant_id, branch_id, role, permissions, display_name,
      profile_picture_url, phone, address, status, pin_set_at, created_at, updated_at
    from profiles) p;
  if n <> 2 then raise exception 'FAIL expected 2 profiles, got %', n; end if;
end $$;

reset role;
set local role service_role;
do $$ begin
  if (select count(pin_hash) from profiles where tenant_id = '00000000-0000-4000-8000-0000000000a1') <> 1 then
    raise exception 'FAIL the server can no longer read PINs';
  end if;
end $$;
rollback;
\echo ok pin columns
