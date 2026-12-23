-- Bug 14: people can't raise their own rights, and a forbidden edit is ignored
-- rather than refused, so an older app doesn't get stuck on it. Rolls back.
\set ON_ERROR_STOP on
begin;
insert into tenants (id, name) values
  ('00000000-0000-4000-8000-0000000000a1', 'A'), ('00000000-0000-4000-8000-0000000000a2', 'B');
insert into branches (id, tenant_id, name) values
  ('00000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000a1', 'A1'),
  ('00000000-0000-4000-8000-0000000000c2', '00000000-0000-4000-8000-0000000000a1', 'A2');
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000000b1', 'rules-owner@test.local'),
  ('00000000-0000-4000-8000-0000000000b2', 'rules-cashier@test.local');
insert into profiles (id, user_id, tenant_id, branch_id, role, permissions, display_name) values
  ('00000000-0000-4000-8000-0000000000d1', '00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000a1', null, 'Owner', '[]', 'Owner'),
  ('00000000-0000-4000-8000-0000000000d2', '00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a1', '00000000-0000-4000-8000-0000000000c1', 'Cashier', '["pos_access"]', 'Cashier');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b2","role":"authenticated"}';

-- Each is sent on its own, as an attacker would. None may raise an error.
update profiles set role = 'Owner' where user_id = '00000000-0000-4000-8000-0000000000b2';
update profiles set permissions = '["manage_staff"]' where user_id = '00000000-0000-4000-8000-0000000000b2';
update profiles set tenant_id = '00000000-0000-4000-8000-0000000000a2' where user_id = '00000000-0000-4000-8000-0000000000b2';
update profiles set branch_id = '00000000-0000-4000-8000-0000000000c2' where user_id = '00000000-0000-4000-8000-0000000000b2';
update profiles set status = 'blocked' where user_id = '00000000-0000-4000-8000-0000000000b2';
update profiles set user_id = '00000000-0000-4000-8000-0000000000b1' where user_id = '00000000-0000-4000-8000-0000000000b2';
update profiles set pin_hash = 'x', pin_lookup = 'x', pin_set_at = now() where user_id = '00000000-0000-4000-8000-0000000000b2';
-- One allowed and one forbidden column together: the allowed one is kept.
update profiles set display_name = 'New name', phone = '0700', address = 'Here',
  profile_picture_url = 'http://x/y.jpg', role = 'Owner' where user_id = '00000000-0000-4000-8000-0000000000b2';
delete from profiles where user_id = '00000000-0000-4000-8000-0000000000b2';

do $$ begin
  insert into profiles (user_id, tenant_id, role)
  values ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a1', 'Owner');
  raise exception 'FAIL a cashier added a second profile';
exception when insufficient_privilege then null;
end $$;

-- A staff edit sent straight from an older app by the Owner: no error, no change.
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b1","role":"authenticated"}';
update profiles set role = 'Manager', permissions = '[]' where user_id = '00000000-0000-4000-8000-0000000000b2';

reset role;
do $$
declare p profiles; n int;
begin
  select count(*) into n from profiles where user_id = '00000000-0000-4000-8000-0000000000b2';
  if n <> 1 then raise exception 'FAIL expected 1 profile, got %', n; end if;
  select * into p from profiles where id = '00000000-0000-4000-8000-0000000000d2';
  if p.role <> 'Cashier' then raise exception 'FAIL role is %', p.role; end if;
  if p.permissions <> '["pos_access"]' then raise exception 'FAIL permissions are %', p.permissions; end if;
  if p.tenant_id <> '00000000-0000-4000-8000-0000000000a1' then raise exception 'FAIL shop changed'; end if;
  if p.branch_id <> '00000000-0000-4000-8000-0000000000c1' then raise exception 'FAIL branch changed'; end if;
  if p.status <> 'active' then raise exception 'FAIL status is %', p.status; end if;
  if num_nonnulls(p.pin_hash, p.pin_lookup, p.pin_set_at) > 0 then raise exception 'FAIL PIN changed'; end if;
  if (p.display_name, p.phone, p.address, p.profile_picture_url)
     is distinct from ('New name', '0700', 'Here', 'http://x/y.jpg') then
    raise exception 'FAIL own details were not saved';
  end if;
end $$;

-- The server still can, and nobody can have two profiles.
set local role service_role;
update profiles set role = 'Manager' where id = '00000000-0000-4000-8000-0000000000d2';
do $$ begin
  if (select role from profiles where id = '00000000-0000-4000-8000-0000000000d2') <> 'Manager' then
    raise exception 'FAIL the server can no longer change a role';
  end if;
  insert into profiles (user_id, tenant_id, role)
  values ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a1', 'Owner');
  raise exception 'FAIL two profiles for one person';
exception when unique_violation then null;
end $$;
rollback;
\echo ok profile rules
