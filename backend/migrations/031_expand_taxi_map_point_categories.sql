-- Expand the road-object categories already offered by OwnerAdmin.
-- Keep legacy values so existing taxi_map_points rows remain valid.
alter table public.taxi_map_points
  drop constraint if exists taxi_map_points_category_check;

alter table public.taxi_map_points
  add constraint taxi_map_points_category_check
  check (
    category = any (array[
      'sergek_camera',
      'speed_camera',
      'speed_limit_40',
      'speed_limit_60',
      'pedestrian_crossing',
      'crosswalk',
      'traffic_light',
      'speed_bump',
      'police',
      'road_works',
      'no_turn'
    ]::text[])
  );
