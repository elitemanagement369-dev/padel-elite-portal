-- ----------------------------------------------------------------
--  STORAGE POLICIES for the 'screenshots' bucket
--  Run this AFTER creating the bucket (Storage -> New bucket ->
--  name: screenshots, Public: OFF)
-- ----------------------------------------------------------------

-- Anyone (anon customer) may UPLOAD a screenshot (needed at checkout).
drop policy if exists screenshots_insert on storage.objects;
create policy screenshots_insert on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'screenshots');

-- Only STAFF may VIEW screenshots (they contain payment proof / PII).
drop policy if exists screenshots_select on storage.objects;
create policy screenshots_select on storage.objects
  for select to authenticated
  using (bucket_id = 'screenshots' and is_staff());

-- Only STAFF may delete (cleanup).
drop policy if exists screenshots_delete on storage.objects;
create policy screenshots_delete on storage.objects
  for delete to authenticated
  using (bucket_id = 'screenshots' and is_staff());

-- NOTE: because the bucket is private, the customer's upload works but
-- the file is NOT publicly viewable. In the app we use a signed URL for
-- staff to view each screenshot. (getPublicUrl won't work on a private
-- bucket — the admin panel requests a short-lived signed URL instead.)
