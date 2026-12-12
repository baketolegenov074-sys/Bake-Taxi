import 'package:supabase_flutter/supabase_flutter.dart';

import 'order_models.dart';
import 'order_repository.dart';
import 'supabase_client.dart';

/// Production-shaped repository backed by Supabase Auth, Postgres and RLS.
class SupabaseBakeOrderRepository implements BakeOrderRepository {
  SupabaseBakeOrderRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  BakeOrderRequest _fromRow(Map<String, dynamic> row) {
    return BakeOrderRequest.fromJson({
      'id': row['id'].toString(),
      'service': row['service'],
      'pickup': Map<String, Object?>.from(row['pickup'] as Map),
      'destination': Map<String, Object?>.from(row['destination'] as Map),
      'stops': (row['stops'] as List<dynamic>? ?? const [])
          .map((item) => Map<String, Object?>.from(item as Map))
          .toList(growable: false),
      'createdAt': row['created_at'],
      'vehicleClass': row['vehicle_class'],
      'note': row['note'],
      'passengerId': row['passenger_id'],
      'passengerName': row['passenger_name'],
      'passengerPhone': row['passenger_phone'],
      'status': row['status'],
      'priceKzt': row['price_kzt'],
      'boostCount': row['boost_count'],
      'driverLat': row['driver_lat'],
      'driverLon': row['driver_lon'],
      'driverBearing': row['driver_bearing'],
      'arrivedAt': row['arrived_at'],
      'scheduledAt': row['scheduled_at'],
      'fromCity': row['from_city'],
      'toCity': row['to_city'],
      'bookingMode': row['booking_mode'],
      'seatsCount': row['seats_count'],
      'paymentMethod': row['payment_method'] ?? 'cash',
      'cargoWeightKg': row['cargo_weight_kg'],
      'cargoVolumeM3': row['cargo_volume_m3'],
      'routeDistanceKm': row['route_distance_km'],
      'cargoPhotoUrl': row['cargo_photo_url'],
    });
  }

  Map<String, dynamic> _createPayload(BakeOrderRequest order, String userId) => {
        'passenger_id': userId,
        'passenger_name': order.passengerName,
        'passenger_phone': order.passengerPhone,
        'service': order.service.name,
        'pickup': order.pickup.toJson(),
        'destination': order.destination.toJson(),
        'stops': order.stops.map((point) => point.toJson()).toList(),
        'vehicle_class': order.vehicleClass,
        'note': order.note,
        'price_kzt': order.priceKzt,
        if (order.service == BakeServiceType.freight) ...{
          'cargo_weight_kg': order.cargoWeightKg,
          'cargo_volume_m3': order.cargoVolumeM3,
          'route_distance_km': order.routeDistanceKm,
          'cargo_photo_url': order.cargoPhotoUrl,
        },
        'payment_method': order.paymentMethod,
        if (order.service == BakeServiceType.intercity) ...{
          'from_city': order.fromCity,
          'to_city': order.toCity,
          'booking_mode': order.bookingMode,
          'seats_count': order.seatsCount,
          'scheduled_at': order.scheduledAt?.toUtc().toIso8601String(),
        },
      };

  @override
  Future<BakeOrderRequest> createOrder(BakeOrderRequest request) async {
    final validation = request.validate();
    if (validation != null) throw BakeApiException(validation);
    final userId = await requireBakeUserId();
    try {
      final row = await _client
          .from('taxi_orders')
          .insert(_createPayload(request, userId))
          .select()
          .single();
      return _fromRow(row);
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message, statusCode: int.tryParse(error.code ?? ''));
    }
  }

  @override
  Future<BakeOrderRequest> getOrder({required String orderId}) async {
    try {
      final row = await _client
          .from('taxi_orders')
          .select()
          .eq('id', orderId)
          .single();
      return _fromRow(row);
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<BakeOrderRequest?> getActiveDriverOrder() async {
    final userId = await requireBakeUserId();
    try {
      final row = await _client
          .from('taxi_orders')
          .select()
          .eq('driver_id', userId)
          .inFilter('status', ['reserved', 'accepted', 'driverArriving', 'arrived', 'inProgress'])
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();
      return row == null ? null : _fromRow(row);
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<List<BakeOrderRequest>> getAvailableOrders({
    required Set<BakeServiceType> services,
  }) async {
    if (services.isEmpty) return [];
    await requireBakeUserId();
    try {
      final rows = await _client
          .from('taxi_orders')
          .select()
          .eq('status', 'searching')
          .inFilter('service', services.map((service) => service.name).toList())
          .order('created_at', ascending: true);
      return rows.map(_fromRow).toList(growable: false);
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<void> updateDriverPresence({
    required bool isOnline,
    required Set<BakeServiceType> services,
  }) async {
    final userId = await requireBakeUserId();
    final serviceNames = services.map((service) => service.name).toList();
    final profile = await _client
        .from('taxi_drivers')
        .select('approval_status')
        .eq('user_id', userId)
        .maybeSingle();

    // Temporary test mode: anonymous test-driver accounts are enabled
    // automatically, without a registration form or admin approval.
    if (profile == null) {
      await _client.from('taxi_drivers').insert({
        'user_id': userId,
        'approval_status': 'approved',
        'services': serviceNames,
        'is_online': isOnline,
      });
      return;
    }

    await _client.from('taxi_drivers').update({
      'approval_status': 'approved',
      'is_online': isOnline,
      'services': serviceNames,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('user_id', userId);
  }

  Future<BakeOrderRequest> reserveIntercityOrder({required String orderId}) async {
    try {
      final row = await _client.rpc(
        'taxi_driver_reserve_intercity_order',
        params: {'p_order_id': orderId},
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  Future<BakeOrderRequest> startIntercityOrder({required String orderId}) async {
    try {
      final row = await _client.rpc(
        'taxi_driver_start_intercity_order',
        params: {'p_order_id': orderId},
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<BakeOrderRequest> acceptOrder({required String orderId}) async {
    try {
      final row = await _client.rpc(
        'taxi_accept_order',
        params: {'p_order_id': orderId},
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<BakeOrderRequest> cancelDriverOrder({
    required String orderId,
    required bool intercityReservation,
  }) async {
    try {
      final row = await _client.rpc(
        intercityReservation
            ? 'taxi_driver_cancel_intercity_reservation'
            : 'taxi_driver_cancel_order',
        params: {'p_order_id': orderId},
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<BakeOrderRequest> boostOrder({
    required String orderId,
    int amountKzt = 250,
  }) async {
    throw const BakeApiException(
      'Ускорение заказа отключено до подключения безопасной оплаты.',
    );
  }

  @override
  Future<BakeOrderRequest> updateOrderStatus({
    required String orderId,
    required BakeOrderStatus status,
  }) async {
    try {
      final row = await _client.rpc(
        'taxi_update_order_status',
        params: {'p_order_id': orderId, 'p_status': status.name},
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<BakeOrderRequest> updateOrderDestination({
    required String orderId,
    required BakeGeoPoint destination,
    required int priceKzt,
  }) async {
    try {
      final row = await _client.rpc(
        'taxi_update_order_destination',
        params: {
          'p_order_id': orderId,
          'p_destination': destination.toJson(),
          'p_price_kzt': priceKzt,
        },
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  @override
  Future<BakeOrderRequest> updateDriverLocation({
    required String orderId,
    required double latitude,
    required double longitude,
    required double bearing,
  }) async {
    try {
      final row = await _client.rpc(
        'taxi_update_driver_location',
        params: {
          'p_order_id': orderId,
          'p_driver_lat': latitude,
          'p_driver_lon': longitude,
          'p_driver_bearing': bearing,
        },
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw BakeApiException(error.message);
    }
  }

  void close() {}
}
