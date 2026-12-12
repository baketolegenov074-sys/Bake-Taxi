alter table public.taxi_orders
  add column if not exists cargo_photo_url text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'taxi-cargo-photos',
  'taxi-cargo-photos',
  true,
  8388608,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Passengers upload their own cargo photos" on storage.objects;
create policy "Passengers upload their own cargo photos"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'taxi-cargo-photos'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);

comment on column public.taxi_orders.cargo_photo_url
  is 'Public URL of the mandatory cargo photo for city freight orders.';
