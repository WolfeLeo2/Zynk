-- Any signed-in person could replace any shop's logo and upload under any name.
-- The name must now start with the shop's own id, as the app already sends it.
-- The rest is not checked, because the web app sends unusual file types.
--   logos           tenant_logos/<shop id>_<time>.<type>
--   product-images  products/<shop id>/<time>.<type>
-- The names below are the ones live has.
DROP POLICY IF EXISTS "Allow authenticated users to upload logos" ON storage.objects;
DROP POLICY IF EXISTS "Allow authenticated users to update logos" ON storage.objects;
DROP POLICY IF EXISTS "Allow authenticated users to upload product images" ON storage.objects;

CREATE POLICY "A shop uploads its own logo" ON storage.objects
  FOR INSERT TO authenticated WITH CHECK (
    bucket_id = 'logos'
    AND starts_with(name, 'tenant_logos/' || (SELECT public.current_tenant_id()) || '_'));

CREATE POLICY "A shop replaces its own logo" ON storage.objects
  FOR UPDATE TO authenticated USING (
    bucket_id = 'logos'
    AND starts_with(name, 'tenant_logos/' || (SELECT public.current_tenant_id()) || '_'));

CREATE POLICY "A shop uploads its own product photos" ON storage.objects
  FOR INSERT TO authenticated WITH CHECK (
    bucket_id = 'product-images'
    AND starts_with(name, 'products/' || (SELECT public.current_tenant_id()) || '/'));
