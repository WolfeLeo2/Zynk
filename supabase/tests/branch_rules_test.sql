-- Bug 17: only people with Manage Branches can add, change or delete one. Rolls back.
\set ON_ERROR_STOP on
begin;
insert into tenants (id, name) values
  ('00000000-0000-4000-8000-0000000000a1', 'A'), ('00000000-0000-4000-8000-0000000000a2', 'B');
insert into branches (id, tenant_id, name) values
  ('00000000-0000-4000-8000-0000000000c1', '00000000-0000-4000-8000-0000000000a1', 'Main'),
  ('00000000-0000-4000-8000-0000000000c2', '00000000-0000-4000-8000-0000000000a2', 'Other shop');
insert into auth.users (id, email)
  select ('00000000-0000-4000-8000-0000000000b' || n)::uuid, 'branch-' || n || '@test.local' from generate_series(1, 4) n;
insert into profiles (user_id, tenant_id, role, permissions, status) values
  ('00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000a1', 'Owner', '[]', 'active'),
  ('00000000-0000-4000-8000-0000000000b2', '00000000-0000-4000-8000-0000000000a1', 'Manager', '["manage_branches"]', 'active'),
  ('00000000-0000-4000-8000-0000000000b3', '00000000-0000-4000-8000-0000000000a1', 'Cashier', '["pos_access"]', 'active'),
  ('00000000-0000-4000-8000-0000000000b4', '00000000-0000-4000-8000-0000000000a1', 'Manager', '["manage_branches"]', 'blocked');
set local role authenticated;

create function pg_temp.act_as(n int) returns void language sql as $$
  select set_config('request.jwt.claims', format('{"sub":"00000000-0000-4000-8000-0000000000b%s","role":"authenticated"}', n), true)
$$;

do $$
declare n int; who int;
begin
  -- A cashier, and a blocked manager.
  foreach who in array array[3, 4] loop
    perform pg_temp.act_as(who);
    if (select count(*) from branches) <> 1 then raise exception 'FAIL % cannot see the branches', who; end if;
    update branches set name = 'Hacked';
    get diagnostics n = row_count;
    if n > 0 then raise exception 'FAIL % renamed a branch', who; end if;
    delete from branches;
    get diagnostics n = row_count;
    if n > 0 then raise exception 'FAIL % deleted a branch', who; end if;
    begin
      insert into branches (tenant_id, name) values ('00000000-0000-4000-8000-0000000000a1', 'Extra');
      raise exception 'FAIL % added a branch', who;
    exception when insufficient_privilege then null;
    end;
  end loop;

  -- An Owner, and a manager with the permission. The app sends upserts.
  foreach who in array array[1, 2] loop
    perform pg_temp.act_as(who);
    update branches set name = 'By ' || who;
    get diagnostics n = row_count;
    if n <> 1 then raise exception 'FAIL % changed % branches', who, n; end if;
    insert into branches (id, tenant_id, name)
      values (('00000000-0000-4000-8000-0000000000e' || who)::uuid, '00000000-0000-4000-8000-0000000000a1', 'New')
      on conflict (id) do update set name = excluded.name;
    delete from branches where name = 'New';
    get diagnostics n = row_count;
    if n <> 1 then raise exception 'FAIL % could not delete a branch', who; end if;
    begin
      insert into branches (tenant_id, name) values ('00000000-0000-4000-8000-0000000000a2', 'Elsewhere');
      raise exception 'FAIL % added a branch to another shop', who;
    exception when insufficient_privilege then null;
    end;
  end loop;
end $$;
rollback;
\echo ok branch rules
