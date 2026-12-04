-- Publish owner-console data sources to Supabase Realtime.
do $$
declare
  t text;
begin
  foreach t in array array['taxi_drivers','taxi_orders','taxi_sos_alerts','taxi_map_points'] loop
    if not exists (
      select 1 from pg_publication_tables
      where pubname='supabase_realtime' and schemaname='public' and tablename=t
    ) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end $$;
