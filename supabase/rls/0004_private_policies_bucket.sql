-- =============================================================================
-- 0004_private_policies_bucket.sql — make the "policies" storage bucket private.
--
-- DEPLOY ORDER: deploy the app code first (signed-URL routes), THEN run this.
-- After this runs, old public links (…/object/public/policies/…) stop working;
-- the app now fetches short-lived signed URLs via /api/policies/[id]/file.
--
-- Access model: nobody reads or writes the bucket directly. The server (service
-- role) issues signed download URLs after checking org membership, and signed
-- upload URLs after checking manager role. So NO storage.objects policies remain
-- for this bucket.
-- =============================================================================
begin;

update storage.buckets
   set public = false,
       file_size_limit = 26214400,                       -- 25 MB
       allowed_mime_types = array['application/pdf']
 where id = 'policies';

-- Drop any existing storage.objects policies that mention the policies bucket
-- (e.g. public read / authenticated upload) so nothing can bypass signed URLs.
do $$
declare p record;
begin
  for p in
    select policyname from pg_policies
     where schemaname = 'storage' and tablename = 'objects'
       and (coalesce(qual,'') || ' ' || coalesce(with_check,'')) like '%''policies''%'
  loop
    execute format('drop policy %I on storage.objects', p.policyname);
  end loop;
end $$;

commit;

-- Verify:
--   select id, public, file_size_limit, allowed_mime_types from storage.buckets;
--   select policyname, cmd, roles from pg_policies where schemaname='storage' and tablename='objects';
