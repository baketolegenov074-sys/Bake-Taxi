-- Automated transition to collection day and readiness at configured departure time.
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
create or replace function public.scheduled_dispatch_tick() returns void
language plpgsql security definer set search_path='' as $$
begin
 update public.scheduled_parcels p set status='collection_day',updated_at=now()
 from public.scheduled_cities c
 where c.id=p.origin_city_id and p.status='awaiting_collection'
 and p.collection_date <= (now() at time zone c.timezone)::date;
 update public.scheduled_trips t set status='ready',updated_at=now()
 where t.status='assigned' and t.departure_at<=now()
 and exists(select 1 from public.scheduled_trip_parcels tp where tp.trip_id=t.id);
end; $$;
revoke all on function public.scheduled_dispatch_tick() from public,anon,authenticated;
do $$ declare j bigint; begin
 for j in select jobid from cron.job where jobname='scheduled-logistics-dispatch' loop perform cron.unschedule(j); end loop;
 perform cron.schedule('scheduled-logistics-dispatch','* * * * *','select public.scheduled_dispatch_tick();');
end; $$;
