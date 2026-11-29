import 'package:supabase_flutter/supabase_flutter.dart';

import 'order_models.dart';
import 'order_repository.dart';
import 'supabase_client.dart';

/// Production-shaped repository backed by Supabase Auth, Postgres and RLS.
class SupabaseJibekOrderRepository implements JibekOrderRepository {
  SupabaseJibekOrderRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  JibekOrderRequest _fromRow(Map<String, dynamic> row) {
    return JibekOrderRequest.fromJson({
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
      'status': row['status'],
      'priceKzt': row['price_kzt'],
      'boostCount': row['boost_count'],
    });
  }

  Map<String, dynamic> _createPayload(JibekOrderRequest order, String userId) => {
        'passenger_id': userId,
        'service': order.service.name,
        'pickup': order.pickup.toJson(),
        'destination': order.destination.toJson(),
        'stops': order.stops.map((point) => point.toJson()).toList(),
        'vehicle_class': order.vehicleClass,
        'note': order.note,
        'price_kzt': order.priceKzt,
        'status': 'searching',
      };

  @override
  Future<JibekOrderRequest> createOrder(JibekOrderRequest request) async {
    final validation = request.validate();
    if (validation != null) throw JibekApiException(validation);
    final userId = await requireJibekUserId();
    try {
      final row = await _client
          .from('taxi_orders')
          .insert(_createPayload(request, userId))
          .select()
          .single();
      return _fromRow(row);
    } on PostgrestException catch (error) {
      throw JibekApiException(error.message, statusCode: int.tryParse(error.code ?? ''));
    }
  }

  @override
  Future<JibekOrderRequest> getOrder({required String orderId}) async {
    try {
      final row = await _client
          .from('taxi_orders')
          .select()
          .eq('id', orderId)
          .single();
      return _fromRow(row);
    } on PostgrestException catch (error) {
      throw JibekApiException(error.message);
    }
  }

  @override
  Future<JibekOrderRequest?> getActiveDriverOrder() async {
    final userId = await requireJibekUserId();
    try {
      final row = await _client
          .from('taxi_orders')
          .select()
          .eq('driver_id', userId)
          .inFilter('status', ['accepted', 'driverArriving', 'inProgress'])
          .maybeSingle();
      return row == null ? null : _fromRow(row);
    } on PostgrestException catch (error) {
      throw JibekApiException(error.message);
    }
  }

  @override
  Future<List<JibekOrderRequest>> getAvailableOrders({
    required Set<JibekServiceType> services,
  }) async {
    if (services.isEmpty) return [];
    await requireJibekUserId();
    try {
      final rows = await _client
          .from('taxi_orders')
          .select()
          .eq('status', 'searching')
          .inFilter('service', services.map((service) => service.name).toList())
          .order('created_at', ascending: true);
      return rows.map(_fromRow).toList(growable: false);
    } on PostgrestException catch (error) {
      throw JibekApiException(error.message);
    }
  }

  @override
  Future<void> updateDriverPresence({
    required bool isOnline,
    required Set<JibekServiceType> services,
  }) async {
    final userId = await requireJibekUserId();
    final profile = await _client
        .from('taxi_drivers')
        .select('approval_status')
        .eq('user_id', userId)
        .maybeSingle();

    if (profile == null) {
      await _client.from('taxi_drivers').insert({
        'user_id': userId,
        'approval_status': 'pending',
        'services': services.map((service) => service.name).toList(),
        'is_online': false,
      });
      throw const JibekApiException(
        'Анкета водителя отправлена. Ожидается подтверждение администратора.',
      );
    }
    if (profile['approval_status'] != 'approved') {
      throw const JibekApiException(
        'Доступ водителя ещё не подтверждён администратором.',
      );
    }
    await _client.from('taxi_drivers').update({
      'is_online': isOnline,
      'services': services.map((service) => service.name).toList(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    }).eq('user_id', userId);
  }

  @override
  Future<JibekOrderRequest> acceptOrder({required String orderId}) async {
    try {
      final row = await _client.rpc(
        'taxi_accept_order',
        params: {'p_order_id': orderId},
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw JibekApiException(error.message);
    }
  }

  @override
  Future<JibekOrderRequest> boostOrder({
    required String orderId,
    int amountKzt = 250,
  }) async {
    throw const JibekApiException(
      'Ускорение заказа отключено до подключения безопасной оплаты.',
    );
  }

  @override
  Future<JibekOrderRequest> updateOrderStatus({
    required String orderId,
    required JibekOrderStatus status,
  }) async {
    try {
      final row = await _client.rpc(
        'taxi_update_order_status',
        params: {'p_order_id': orderId, 'p_status': status.name},
      );
      return _fromRow(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (error) {
      throw JibekApiException(error.message);
    }
  }

  void close() {}
}
