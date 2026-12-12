/// Shared domain contract used by the passenger app, driver app and API.
enum BakeServiceType { cityTaxi, intercity, parcel, freight, towTruck, mobileTire }

enum BakeOrderStatus {
  draft,
  searching,
  reserved,
  accepted,
  driverArriving,
  arrived,
  inProgress,
  completed,
  cancelled,
}

class BakeGeoPoint {
  const BakeGeoPoint({
    required this.latitude,
    required this.longitude,
    this.address,
  });

  final double latitude;
  final double longitude;
  final String? address;

  bool get isValid =>
      latitude >= -90 &&
      latitude <= 90 &&
      longitude >= -180 &&
      longitude <= 180;

  Map<String, Object?> toJson() => {
        'latitude': latitude,
        'longitude': longitude,
        if (address != null) 'address': address,
      };

  factory BakeGeoPoint.fromJson(Map<String, Object?> json) =>
      BakeGeoPoint(
        latitude: (json['latitude'] as num).toDouble(),
        longitude: (json['longitude'] as num).toDouble(),
        address: json['address'] as String?,
      );
}

class BakeOrderRequest {
  const BakeOrderRequest({
    required this.id,
    required this.service,
    required this.pickup,
    required this.destination,
    required this.createdAt,
    this.vehicleClass,
    this.note,
    this.stops = const [],
    this.passengerId,
    this.passengerName,
    this.passengerPhone,
    this.status = BakeOrderStatus.draft,
    this.priceKzt = 250,
    this.boostCount = 0,
    this.driverLat,
    this.driverLon,
    this.driverBearing,
    this.arrivedAt,
    this.scheduledAt,
    this.fromCity,
    this.toCity,
    this.bookingMode = 'seats',
    this.seatsCount = 1,
    this.paymentMethod = 'cash',
    this.cargoWeightKg,
    this.cargoVolumeM3,
    this.routeDistanceKm,
    this.cargoPhotoUrl,
  });

  final String id;
  final BakeServiceType service;
  final BakeGeoPoint pickup;
  final BakeGeoPoint destination;
  final DateTime createdAt;
  final String? vehicleClass;
  final String? note;
  final List<BakeGeoPoint> stops;
  final String? passengerId;
  final String? passengerName;
  final String? passengerPhone;
  final BakeOrderStatus status;
  final int priceKzt;
  final int boostCount;
  final double? driverLat;
  final double? driverLon;
  final double? driverBearing;
  final DateTime? arrivedAt;
  final DateTime? scheduledAt;
  final String? fromCity;
  final String? toCity;
  final String bookingMode;
  final int seatsCount;
  final String paymentMethod;
  final double? cargoWeightKg;
  final double? cargoVolumeM3;
  final double? routeDistanceKm;
  final String? cargoPhotoUrl;
  bool get isBoosted => boostCount > 0;
  bool get isIntercityParcel => service == BakeServiceType.intercity && bookingMode == 'parcel';

  String? validate() {
    if (id.trim().isEmpty) return 'Не указан идентификатор заявки';
    if (!pickup.isValid || !destination.isValid) {
      return 'Координаты должны быть в допустимом диапазоне';
    }
    if (pickup.latitude == destination.latitude &&
        pickup.longitude == destination.longitude) {
      return 'Точки отправления и назначения совпадают';
    }
    if (stops.length > 1) return 'Можно добавить только одну остановку';
    for (final stop in stops) {
      if (!stop.isValid) return 'Координаты остановки указаны неверно';
      if ((stop.latitude == pickup.latitude && stop.longitude == pickup.longitude) ||
          (stop.latitude == destination.latitude && stop.longitude == destination.longitude)) {
        return 'Остановка должна отличаться от начала и конца маршрута';
      }
    }
    if (service == BakeServiceType.cityTaxi &&
        (vehicleClass == null || vehicleClass!.trim().isEmpty)) {
      return 'Для городского такси выберите класс автомобиля';
    }
    if ((service == BakeServiceType.parcel ||
            isIntercityParcel ||
            service == BakeServiceType.freight ||
            service == BakeServiceType.towTruck ||
            service == BakeServiceType.mobileTire) &&
        (note == null || note!.trim().isEmpty)) {
      return service == BakeServiceType.parcel || isIntercityParcel
          ? 'Опишите посылку и что нужно доставить'
          : service == BakeServiceType.freight
              ? 'Опишите груз, габариты и адрес доставки'
              : service == BakeServiceType.towTruck
              ? 'Укажите автомобиль и характер поломки'
              : 'Укажите размер колёс и проблему';
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'service': service.name,
        'pickup': pickup.toJson(),
        'destination': destination.toJson(),
        'createdAt': createdAt.toUtc().toIso8601String(),
        if (vehicleClass != null) 'vehicleClass': vehicleClass,
        if (note != null) 'note': note,
        if (stops.isNotEmpty) 'stops': stops.map((point) => point.toJson()).toList(),
        if (passengerId != null) 'passengerId': passengerId,
        if (passengerName != null) 'passengerName': passengerName,
        if (passengerPhone != null) 'passengerPhone': passengerPhone,
        'status': status.name,
        'priceKzt': priceKzt,
        'boostCount': boostCount,
        if (driverLat != null) 'driverLat': driverLat,
        if (driverLon != null) 'driverLon': driverLon,
        if (driverBearing != null) 'driverBearing': driverBearing,
        if (arrivedAt != null) 'arrivedAt': arrivedAt!.toUtc().toIso8601String(),
        if (scheduledAt != null) 'scheduledAt': scheduledAt!.toUtc().toIso8601String(),
        if (fromCity != null) 'fromCity': fromCity,
        if (toCity != null) 'toCity': toCity,
        'bookingMode': bookingMode,
        'seatsCount': seatsCount,
        'paymentMethod': paymentMethod,
        if (cargoWeightKg != null) 'cargoWeightKg': cargoWeightKg,
        if (cargoVolumeM3 != null) 'cargoVolumeM3': cargoVolumeM3,
        if (routeDistanceKm != null) 'routeDistanceKm': routeDistanceKm,
        if (cargoPhotoUrl != null) 'cargoPhotoUrl': cargoPhotoUrl,
      };

  factory BakeOrderRequest.fromJson(Map<String, Object?> json) =>
      BakeOrderRequest(
        id: json['id'] as String,
        service: BakeServiceType.values.byName(json['service'] as String),
        pickup: BakeGeoPoint.fromJson(
          Map<String, Object?>.from(json['pickup'] as Map),
        ),
        destination: BakeGeoPoint.fromJson(
          Map<String, Object?>.from(json['destination'] as Map),
        ),
        createdAt: DateTime.parse(json['createdAt'] as String),
        vehicleClass: json['vehicleClass'] as String?,
        note: json['note'] as String?,
        stops: (json['stops'] as List<dynamic>? ?? const [])
            .map((item) => BakeGeoPoint.fromJson(Map<String, Object?>.from(item as Map)))
            .toList(growable: false),
        passengerId: json['passengerId'] as String?,
        passengerName: json['passengerName'] as String?,
        passengerPhone: json['passengerPhone'] as String?,
        status: BakeOrderStatus.values.byName(
          json['status'] as String? ?? BakeOrderStatus.draft.name,
        ),
        priceKzt: (json['priceKzt'] as num?)?.toInt() ?? 250,
        boostCount: (json['boostCount'] as num?)?.toInt() ?? 0,
        driverLat: (json['driverLat'] as num?)?.toDouble(),
        driverLon: (json['driverLon'] as num?)?.toDouble(),
        driverBearing: (json['driverBearing'] as num?)?.toDouble(),
        arrivedAt: json['arrivedAt'] == null ? null : DateTime.tryParse(json['arrivedAt'] as String),
        scheduledAt: json['scheduledAt'] == null ? null : DateTime.tryParse(json['scheduledAt'] as String),
        fromCity: json['fromCity'] as String?,
        toCity: json['toCity'] as String?,
        bookingMode: json['bookingMode'] as String? ?? 'seats',
        seatsCount: (json['seatsCount'] as num?)?.toInt() ?? 1,
        paymentMethod: json['paymentMethod'] as String? ?? 'cash',
        cargoWeightKg: (json['cargoWeightKg'] as num?)?.toDouble(),
        cargoVolumeM3: (json['cargoVolumeM3'] as num?)?.toDouble(),
        routeDistanceKm: (json['routeDistanceKm'] as num?)?.toDouble(),
        cargoPhotoUrl: json['cargoPhotoUrl'] as String?,
      );
}
