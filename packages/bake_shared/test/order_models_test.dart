import 'package:flutter_test/flutter_test.dart';
import 'package:bake_shared/bake_shared.dart';

void main() {
  group('BakeOrderRequest', () {
    final pickup = BakeGeoPoint(
      latitude: 42.3154,
      longitude: 69.5869,
      address: 'Шымкент',
    );
    final destination = BakeGeoPoint(
      latitude: 42.32,
      longitude: 69.60,
      address: 'Шымкент, центр',
    );

    test('serializes and restores an order', () {
      final order = BakeOrderRequest(
        id: 'test-order-1',
        service: BakeServiceType.cityTaxi,
        pickup: pickup,
        destination: destination,
        createdAt: DateTime.utc(2026, 11, 12),
        vehicleClass: 'Эконом',
      );

      final restored = BakeOrderRequest.fromJson(order.toJson());

      expect(restored.id, order.id);
      expect(restored.service, BakeServiceType.cityTaxi);
      expect(restored.pickup.latitude, pickup.latitude);
      expect(restored.status, BakeOrderStatus.draft);
      expect(restored.validate(), isNull);
    });

    test('rejects identical pickup and destination', () {
      final order = BakeOrderRequest(
        id: 'test-order-2',
        service: BakeServiceType.intercity,
        pickup: pickup,
        destination: pickup,
        createdAt: DateTime.utc(2026, 11, 12),
      );

      expect(order.validate(), contains('совпадают'));
    });

    test('requires service details for parcel, tow truck and mobile tire', () {
      for (final service in [
        BakeServiceType.parcel,
        BakeServiceType.towTruck,
        BakeServiceType.mobileTire,
      ]) {
        final order = BakeOrderRequest(
          id: 'details-required',
          service: service,
          pickup: pickup,
          destination: destination,
          createdAt: DateTime.utc(2026, 11, 12),
        );
        expect(order.validate(), isNotNull);
      }
    });

    test('accepts service details for parcel, tow truck and mobile tire', () {
      for (final service in [
        BakeServiceType.parcel,
        BakeServiceType.towTruck,
        BakeServiceType.mobileTire,
      ]) {
        final order = BakeOrderRequest(
          id: 'details-present',
          service: service,
          pickup: pickup,
          destination: destination,
          createdAt: DateTime.utc(2026, 11, 12),
          note: 'Подробности заявки',
        );
        expect(order.validate(), isNull);
      }
    });

    test('accepts and restores an intercity parcel without passenger-seat mode', () {
      final order = BakeOrderRequest(
        id: 'intercity-parcel-1',
        service: BakeServiceType.intercity,
        pickup: pickup,
        destination: destination,
        createdAt: DateTime.utc(2026, 12, 12),
        vehicleClass: 'Посылка',
        note: 'МЕЖГОРОД · ПОСЫЛКА\nВес: 3 кг',
        priceKzt: 4500,
        fromCity: 'Шымкент',
        toCity: 'Туркестан',
        bookingMode: 'parcel',
      );

      expect(order.validate(), isNull);
      expect(order.isIntercityParcel, isTrue);
      final restored = BakeOrderRequest.fromJson(order.toJson());
      expect(restored.bookingMode, 'parcel');
      expect(restored.isIntercityParcel, isTrue);
      expect(restored.priceKzt, 4500);
    });

    test('requires vehicle class for city taxi', () {
      final order = BakeOrderRequest(
        id: 'test-order-3',
        service: BakeServiceType.cityTaxi,
        pickup: pickup,
        destination: destination,
        createdAt: DateTime.utc(2026, 11, 12),
      );

      expect(order.validate(), contains('класс автомобиля'));
    });
  });
}
