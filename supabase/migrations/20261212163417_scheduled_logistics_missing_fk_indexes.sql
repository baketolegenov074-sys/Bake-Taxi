create index if not exists scheduled_directions_destination_city_idx on public.scheduled_directions(destination_city_id);
create index if not exists scheduled_parcels_collection_day_idx on public.scheduled_parcels(collection_day_id);
