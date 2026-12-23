-- Bug 21: a shop can only add or replace its own logo and product photos.
-- Starts from the rules live has today, then runs the migration. Rolls back.
\set ON_ERROR_STOP on
begin;
insert into storage.buckets (id, name, public) values
  ('logos', 'logos', true), ('product-images', 'product-images', true) on conflict do nothing;
drop policy if exists "A shop uploads its own logo" on storage.objects;
drop policy if exists "A shop replaces its own logo" on storage.objects;
drop policy if exists "A shop uploads its own product photos" on storage.objects;
drop policy if exists "Allow authenticated users to upload logos" on storage.objects;
drop policy if exists "Allow authenticated users to update logos" on storage.objects;
drop policy if exists "Allow authenticated users to upload product images" on storage.objects;
create policy "Allow authenticated users to upload logos" on storage.objects
  for insert to authenticated with check (bucket_id = 'logos');
create policy "Allow authenticated users to update logos" on storage.objects
  for update to authenticated using (bucket_id = 'logos');
create policy "Allow authenticated users to upload product images" on storage.objects
  for insert to authenticated with check (bucket_id = 'product-images');
-- Updating needs to see the row first. Live has a rule for that too.
create policy "test sees all" on storage.objects for select to authenticated using (true);
\if :{?before}
\else
\ir ../migrations/20261222000140_shop_files.sql
\endif

insert into tenants (id, name) values
  ('00000000-0000-4000-8000-0000000000a1', 'A'), ('00000000-0000-4000-8000-0000000000a2', 'B');
insert into auth.users (id, email) values ('00000000-0000-4000-8000-0000000000b1', 'files@test.local');
insert into profiles (user_id, tenant_id, role) values
  ('00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000a1', 'Owner');
insert into storage.objects (bucket_id, name) values
  ('logos', 'tenant_logos/00000000-0000-4000-8000-0000000000a2_1.jpg'), ('logos', 'tenant_logos/1700000000000.jpg');

set local role authenticated;
set local request.jwt.claims = '{"sub":"00000000-0000-4000-8000-0000000000b1","role":"authenticated"}';
do $$
declare f text[]; n int;
begin
  foreach f slice 1 in array array[
    ['logos', 'tenant_logos/00000000-0000-4000-8000-0000000000a1_1.jpg'],
    ['product-images', 'products/00000000-0000-4000-8000-0000000000a1/1.jpg'],
    -- How the web app names a picked file.
    ['product-images', 'products/00000000-0000-4000-8000-0000000000a1/1.example/3f2a']] loop
    insert into storage.objects (bucket_id, name) values (f[1], f[2]);
  end loop;
  update storage.objects set metadata = '{}' where name = 'tenant_logos/00000000-0000-4000-8000-0000000000a1_1.jpg';
  get diagnostics n = row_count;
  if n <> 1 then raise exception 'FAIL could not replace the shop''s own logo'; end if;

  foreach f slice 1 in array array[
    ['logos', 'tenant_logos/00000000-0000-4000-8000-0000000000a2_2.jpg'],
    ['logos', 'tenant_logos/00000000-0000-4000-8000-0000000000a2_00000000-0000-4000-8000-0000000000a1_2.jpg'],
    ['logos', 'tenant_logos/1.jpg'], ['logos', 'anything.html'],
    ['product-images', 'products/00000000-0000-4000-8000-0000000000a2/2.jpg'],
    ['product-images', 'other/00000000-0000-4000-8000-0000000000a1/2.jpg']] loop
    begin
      insert into storage.objects (bucket_id, name) values (f[1], f[2]);
      raise exception 'FAIL uploaded %', f[2];
    exception when insufficient_privilege then null;
    end;
  end loop;

  update storage.objects set metadata = '{}'
    where bucket_id = 'logos' and name not like '%0000000000a1_1.jpg';
  get diagnostics n = row_count;
  if n > 0 then raise exception 'FAIL replaced % files of other shops', n; end if;
  begin
    update storage.objects set name = 'tenant_logos/00000000-0000-4000-8000-0000000000a2_9.jpg'
      where name = 'tenant_logos/00000000-0000-4000-8000-0000000000a1_1.jpg';
    raise exception 'FAIL renamed a logo into another shop';
  exception when insufficient_privilege then null;
  end;
end $$;
rollback;
\echo ok storage rules
