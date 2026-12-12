import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

class ScheduledCity {
  const ScheduledCity({required this.id, required this.name, required this.isEnabled, this.displayMessage = 'Скоро включится', this.region});
  final String id, name;
  final bool isEnabled;
  final String displayMessage;
  final String? region;
  factory ScheduledCity.fromMap(Map<String,dynamic> m) => ScheduledCity(
    id: m['id'].toString(), name: (m['name'] ?? '').toString(),
    isEnabled: m['is_enabled'] == true,
    displayMessage: (m['display_message'] ?? 'Скоро включится').toString(),
    region: m['region']?.toString(),
  );
}

class ScheduledDirection {
  const ScheduledDirection({required this.id, required this.originCityId, required this.destinationCityId, required this.isEnabled, this.displayMessage = 'Скоро включится'});
  final String id, originCityId, destinationCityId;
  final bool isEnabled;
  final String displayMessage;
  factory ScheduledDirection.fromMap(Map<String,dynamic> m) => ScheduledDirection(
    id: m['id'].toString(), originCityId: m['origin_city_id'].toString(),
    destinationCityId: m['destination_city_id'].toString(),
    isEnabled: m['is_enabled'] == true,
    displayMessage: (m['display_message'] ?? 'Скоро включится').toString(),
  );
}

class ScheduledParcel {
  const ScheduledParcel({required this.id, required this.status, required this.recipientName, required this.recipientPhone, required this.recipientAddress, required this.destinationCityId, this.zoneId, this.zoneName, this.cityName, this.recipientLat, this.recipientLng, this.collectionDate, this.deliveryDate, this.failureReason, this.tripId});
  final String id, status, recipientName, recipientPhone, recipientAddress, destinationCityId;
  final String? zoneId, zoneName, cityName, collectionDate, deliveryDate, failureReason, tripId;
  final double? recipientLat, recipientLng;
  factory ScheduledParcel.fromMap(Map<String,dynamic> m) {
    final city = m['scheduled_cities'];
    final zone = m['scheduled_zones'];
    return ScheduledParcel(
      id: m['id'].toString(), status: (m['status'] ?? '').toString(),
      recipientName: (m['recipient_name'] ?? '').toString(),
      recipientPhone: (m['recipient_phone'] ?? '').toString(),
      recipientAddress: (m['recipient_address'] ?? '').toString(),
      destinationCityId: (m['destination_city_id'] ?? '').toString(),
      zoneId: m['zone_id']?.toString(),
      zoneName: zone is Map ? zone['name']?.toString() : null,
      cityName: city is Map ? city['name']?.toString() : null,
      recipientLat: (m['recipient_lat'] as num?)?.toDouble(),
      recipientLng: (m['recipient_lng'] as num?)?.toDouble(),
      collectionDate: m['collection_date']?.toString(),
      deliveryDate: m['delivery_date']?.toString(),
      failureReason: m['failure_reason']?.toString(),
      tripId: m['trip_id']?.toString(),
    );
  }
}

class ScheduledTrip {
  const ScheduledTrip({required this.id, required this.cityId, required this.driverId, required this.status, required this.departureAt, this.zoneId, this.routeGeometry, this.distanceKm, this.durationSeconds});
  final String id, cityId, driverId, status, departureAt;
  final String? zoneId;
  final Map<String,dynamic>? routeGeometry;
  final double? distanceKm;
  final int? durationSeconds;
  factory ScheduledTrip.fromMap(Map<String,dynamic> m) => ScheduledTrip(
    id:m['id'].toString(), cityId:m['city_id'].toString(),
    driverId:m['driver_id'].toString(), status:(m['status']??'').toString(),
    departureAt:(m['departure_at']??'').toString(), zoneId:m['zone_id']?.toString(),
    routeGeometry:m['route_geometry'] is Map ? Map<String,dynamic>.from(m['route_geometry'] as Map) : null,
    distanceKm:(m['total_distance_km'] as num?)?.toDouble(),
    durationSeconds:(m['total_duration_seconds'] as num?)?.toInt(),
  );
}

class ScheduledRouteResult {
  const ScheduledRouteResult({required this.orderedParcels, required this.geometry, required this.distanceKm, required this.durationSeconds});
  final List<ScheduledParcel> orderedParcels;
  final Map<String,dynamic> geometry;
  final double distanceKm;
  final int durationSeconds;
}

class ScheduledRouteOptimizer {
  Future<ScheduledRouteResult?> optimize({
    required double startLat,
    required double startLng,
    required List<ScheduledParcel> parcels,
  }) async {
    if (parcels.isEmpty || parcels.any((p) => p.recipientLat == null || p.recipientLng == null)) return null;
    final coordinates = <String>['$startLng,$startLat', ...parcels.map((p) => '${p.recipientLng},${p.recipientLat}')];
    final uri = Uri.parse('https://router.project-osrm.org/trip/v1/driving/${coordinates.join(';')}').replace(queryParameters: {
      'source':'first','destination':'last','roundtrip':'false',
      'overview':'full','geometries':'geojson','steps':'false',
    });
    final response = await http.get(uri).timeout(const Duration(seconds: 18));
    if (response.statusCode != 200) throw Exception('Сервис маршрутов временно недоступен');
    final data = jsonDecode(response.body) as Map<String,dynamic>;
    final trips = data['trips'] as List? ?? const [];
    final waypoints = data['waypoints'] as List? ?? const [];
    if (trips.isEmpty || waypoints.length != coordinates.length) throw Exception('Не удалось построить маршрут рейса');
    final order = <MapEntry<int,int>>[];
    for (var i=1;i<waypoints.length;i++) {
      final index = (waypoints[i] as Map)['waypoint_index'] as int?;
      if (index != null) order.add(MapEntry(index,i-1));
    }
    order.sort((a,b)=>a.key.compareTo(b.key));
    final ordered = order.map((x)=>parcels[x.value]).toList();
    final trip = Map<String,dynamic>.from(trips.first as Map);
    final geometry = Map<String,dynamic>.from(trip['geometry'] as Map);
    return ScheduledRouteResult(
      orderedParcels: ordered,
      geometry: geometry,
      distanceKm: ((trip['distance'] as num?)?.toDouble() ?? 0)/1000,
      durationSeconds: (trip['duration'] as num?)?.round() ?? 0,
    );
  }
}

class ScheduledLogisticsRepository {
  ScheduledLogisticsRepository({SupabaseClient? client}) : _db = client ?? Supabase.instance.client;
  final SupabaseClient _db;

  Future<List<ScheduledCity>> cities() async {
    final rows = await _db.from('scheduled_cities').select().order('sort_order').order('name');
    return rows.map((r)=>ScheduledCity.fromMap(Map<String,dynamic>.from(r))).toList();
  }

  Future<List<ScheduledDirection>> directions() async {
    final rows = await _db.from('scheduled_directions').select().order('sort_order');
    return rows.map((r)=>ScheduledDirection.fromMap(Map<String,dynamic>.from(r))).toList();
  }

  Future<String> createParcel({
    required String originCityId, required String destinationCityId, required String directionId,
    required String senderName, required String senderPhone, required String senderAddress,
    required String recipientName, required String recipientPhone, required String recipientAddress,
    double? recipientLat, double? recipientLng, String? description, double? weightKg, double? volumeM3,
  }) async {
    final id = await _db.rpc('scheduled_create_parcel', params:{
      'p_origin_city_id':originCityId,'p_destination_city_id':destinationCityId,'p_direction_id':directionId,
      'p_sender_name':senderName,'p_sender_phone':senderPhone,'p_sender_address':senderAddress,
      'p_recipient_name':recipientName,'p_recipient_phone':recipientPhone,'p_recipient_address':recipientAddress,
      'p_recipient_lat':recipientLat,'p_recipient_lng':recipientLng,'p_parcel_description':description,
      'p_weight_kg':weightKg,'p_volume_m3':volumeM3,
    });
    return id.toString();
  }

  Future<List<Map<String,dynamic>>> myParcels() async {
    final rows = await _db.from('scheduled_parcels').select().order('created_at',ascending:false).limit(100);
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }

  Future<List<Map<String,dynamic>>> driverTrips() async {
    final uid = _db.auth.currentUser?.id;
    if (uid == null) return [];
    final rows = await _db.from('scheduled_trips').select().eq('driver_id',uid)
      .inFilter('status',['assigned','ready','in_progress','paused'])
      .order('departure_at');
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }

  Future<List<Map<String,dynamic>>> tripStops(String tripId) async {
    final rows = await _db.from('scheduled_trip_parcels')
      .select('id,trip_id,parcel_id,stop_order,status,scheduled_parcels(*)')
      .eq('trip_id',tripId).order('stop_order');
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }

  Future<void> startTrip(String tripId) async { await _db.rpc('scheduled_driver_start_trip',params:{'p_trip_id':tripId}); }
  Future<void> arrive(String parcelId) async { await _db.rpc('scheduled_driver_arrive',params:{'p_parcel_id':parcelId}); }
  Future<void> confirmDelivery(String parcelId) async { await _db.rpc('scheduled_customer_confirm_delivery',params:{'p_parcel_id':parcelId}); }
  Future<void> reportFailure(String parcelId,String reason) async { await _db.rpc('scheduled_driver_report_failure',params:{'p_parcel_id':parcelId,'p_reason':reason}); }

  Future<void> saveRoute(String tripId,ScheduledRouteResult route) async {
    await _db.rpc('scheduled_driver_save_route',params:{
      'p_trip_id':tripId,
      'p_ordered_parcel_ids':route.orderedParcels.map((p)=>p.id).toList(),
      'p_route_geometry':route.geometry,
      'p_distance_km':route.distanceKm,
      'p_duration_seconds':route.durationSeconds,
    });
  }

  Future<List<Map<String,dynamic>>> adminQueue() async {
    final rows=await _db.from('scheduled_parcels').select().order('collection_date').order('created_at');
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }
  Future<List<Map<String,dynamic>>> adminTrips() async {
    final rows=await _db.from('scheduled_trips').select().order('departure_at',ascending:false).limit(200);
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }
  Future<List<Map<String,dynamic>>> adminZones() async {
    final rows=await _db.from('scheduled_zones').select().order('sort_order');
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }
  Future<List<Map<String,dynamic>>> adminDrivers() async {
    final rows=await _db.from('taxi_drivers').select('user_id,driver_name,driver_phone,approval_status,is_blocked')
      .eq('approval_status','approved').eq('is_blocked',false).order('driver_name');
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }
  Future<List<Map<String,dynamic>>> adminSchedules() async {
    final rows=await _db.from('scheduled_collection_days').select().order('updated_at');
    return rows.map((r)=>Map<String,dynamic>.from(r)).toList();
  }
  Future<void> setCityEnabled(String cityId,bool enabled) async {
    await _db.from('scheduled_cities').update({'is_enabled':enabled,'display_message':enabled?'':'Скоро включится','updated_at':DateTime.now().toUtc().toIso8601String()}).eq('id',cityId);
  }
  Future<void> assignZone(String pin,String parcelId,String zoneId) async {
    await _db.rpc('scheduled_admin_assign_parcel_zone',params:{'p_pin':pin,'p_parcel_id':parcelId,'p_zone_id':zoneId});
  }
  Future<void> setDirectionEnabled(String directionId,bool enabled) async {
    await _db.from('scheduled_directions').update({'is_enabled':enabled,'display_message':enabled?'':'Скоро включится'}).eq('id',directionId);
  }
  Future<void> addCity(String name,String region) async {
    await _db.from('scheduled_cities').insert({'name':name,'region':region,'is_enabled':false,'display_message':'Скоро включится'});
  }
  Future<void> addZone(String cityId,String name,String? geoJson) async {
    await _db.from('scheduled_zones').insert({'city_id':cityId,'name':name,'polygon_geojson':geoJson==null||geoJson.trim().isEmpty?null:jsonDecode(geoJson)});
  }
  Future<void> saveSchedule(Map<String,dynamic> values) async {
    await _db.from('scheduled_collection_days').upsert(values,onConflict:'city_id');
  }
  Future<String> createTrip({required String pin,required String cityId,String? zoneId,required String driverId,String? scheduleId,required DateTime departureAt,required List<String> parcelIds}) async {
    final id=await _db.rpc('scheduled_admin_create_trip',params:{
      'p_pin':pin,'p_city_id':cityId,'p_zone_id':zoneId,'p_driver_id':driverId,
      'p_collection_day_id':scheduleId,'p_departure_at':departureAt.toUtc().toIso8601String(),
      'p_parcel_ids':parcelIds,
    });
    return id.toString();
  }
}
