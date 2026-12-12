// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:bake_taxi_shared/bake_taxi_shared.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'passenger_home_page.dart';

void main() => runApp(const BakeTaxiPassengerApp());

class BakeTaxiPassengerApp extends StatelessWidget {
  const BakeTaxiPassengerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Bake Taxi',
        debugShowCheckedModeBanner: false,
        theme: BakeTaxiTheme.light(),
        home: const PassengerHomePage(),
      );
}

class PlaceResult {
  const PlaceResult(this.title, this.point);
  final String title;
  final LatLng point;
}

class PassengerMapPage extends StatefulWidget {
  const PassengerMapPage({super.key, this.initialService = BakeTaxiServiceType.cityTaxi, this.initialDestination, this.initialPickup, this.initialNote, this.initialPriceKzt});

  final BakeTaxiServiceType initialService;
  final String? initialDestination;
  final String? initialPickup;
  final String? initialNote;
  final int? initialPriceKzt;

  @override
  State<PassengerMapPage> createState() => _PassengerMapPageState();
}

class _PassengerMapPageState extends State<PassengerMapPage> {
  final MapController _mapController = MapController();
  final TextEditingController _fromController = TextEditingController();
  final TextEditingController _toController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _stopController = TextEditingController();
  bool _addStop = false;
  LatLng? _stopPoint;
  String _paymentMethod = 'Наличные';
  bool _childSeat = false;
  bool _needMovers = false;
  final LatLng _shymkent = const LatLng(42.3154, 69.5869);

  LatLng? _fromPoint;
  LatLng? _toPoint;
  List<LatLng> _route = [];
  double? _routeDistanceMeters;
  String _class = 'Эконом';
  late BakeTaxiServiceType _service;
  String? _distanceLabel;
  String? _durationLabel;
  bool _locating = false;
  bool _searching = false;
  bool _sendingOrder = false;
  bool _refreshingOrder = false;
  bool _cancellingOrder = false;
  BakeTaxiOrderRequest? _createdOrder;
  LatLng? _driverPoint;
  double _driverBearing = 0;
  Timer? _orderPollTimer;
  Timer? _driverAnimationTimer;
  bool _pollingOrder = false;
  static const _apiUrl = String.fromEnvironment('BAKE_TAXI_API_URL', defaultValue: String.fromEnvironment('JIBEK_API_URL'));
  static const _devUserId = String.fromEnvironment('BAKE_TAXI_DEV_USER_ID', defaultValue: String.fromEnvironment('JIBEK_DEV_USER_ID'));

  @override
  void initState() {
    super.initState();
    _service = widget.initialService;
    final initialPickup = widget.initialPickup?.trim();
    if (initialPickup != null && initialPickup.isNotEmpty) {
      _fromController.text = initialPickup;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchFrom();
      });
    }
    final initialNote = widget.initialNote?.trim();
    if (initialNote != null && initialNote.isNotEmpty) {
      _noteController.text = initialNote;
    }
    final destination = widget.initialDestination?.trim();
    if (destination != null && destination.isNotEmpty) {
      _toController.text = destination;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchDestination();
      });
    }
    _restoreSavedOrder();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _fromController.text.trim().isEmpty) _findMe(); });
  }

  @override
  void dispose() {
    _orderPollTimer?.cancel();
    _driverAnimationTimer?.cancel();
    _fromController.dispose();
    _toController.dispose();
    _noteController.dispose();
    _stopController.dispose();
    super.dispose();
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _findMe() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _message('Включите геолокацию на телефоне');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _message('Разрешите доступ к местоположению в настройках телефона');
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      final point = LatLng(position.latitude, position.longitude);
      final reverseUri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': position.latitude.toString(),
        'lon': position.longitude.toString(),
        'format': 'jsonv2',
        'accept-language': 'ru',
        'zoom': '18',
      });
      final reverseResponse = await http.get(reverseUri, headers: {
        'User-Agent': 'BakeTaxiPassenger/1.0',
        'Accept': 'application/json',
      });
      var addressText = '';
      if (reverseResponse.statusCode == 200) {
        final reverseData = jsonDecode(reverseResponse.body) as Map<String, dynamic>;
        final address = reverseData['address'] as Map<String, dynamic>? ?? {};
        final road = address['road'] ?? address['pedestrian'] ?? address['residential'];
        final house = address['house_number'];
        final district = address['suburb'] ?? address['neighbourhood'];
        final city = address['city'] ?? address['town'] ?? address['village'] ?? 'Шымкент';
        addressText = [if (road != null) road, if (house != null) house, if (district != null) district, city]
            .map((part) => part.toString()).join(', ');
        if (addressText.isEmpty) addressText = reverseData['display_name']?.toString() ?? '';
      }
      if (addressText.isEmpty) {
        addressText = 'Шымкент • ${position.latitude.toStringAsFixed(5)}, ${position.longitude.toStringAsFixed(5)}';
      }
      setState(() {
        _fromPoint = point;
        _fromController.text = addressText;
      });
      _mapController.move(point, 15);
      if (_toPoint != null) await _buildRoute();
    } catch (_) {
      _message('Не удалось определить местоположение');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<PlaceResult?> _geocode(String query) async {
    final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
      'q': query,
      'format': 'jsonv2',
      'limit': '1',
      'countrycodes': 'kz',
      'accept-language': 'ru',
    });
    final response = await http.get(uri, headers: {
      'User-Agent': 'BakeTaxiPassenger/1.0 (mobile app)',
      'Accept': 'application/json',
    });
    if (response.statusCode != 200) {
      throw Exception('Сервис поиска адресов временно недоступен');
    }
    final data = jsonDecode(response.body) as List<dynamic>;
    if (data.isEmpty) return null;
    final item = data.first as Map<String, dynamic>;
    final lat = double.tryParse(item['lat']?.toString() ?? '');
    final lon = double.tryParse(item['lon']?.toString() ?? '');
    if (lat == null || lon == null) return null;
    return PlaceResult(
      item['display_name']?.toString() ?? query,
      LatLng(lat, lon),
    );
  }

  Future<void> _searchStop() async {
    final query = _stopController.text.trim();
    if (!_addStop) return;
    if (query.isEmpty) {
      _message('Введите адрес промежуточной остановки');
      return;
    }
    setState(() => _searching = true);
    try {
      final result = await _geocode(_service == BakeTaxiServiceType.intercity ||
              _service == BakeTaxiServiceType.parcel ||
              _service == BakeTaxiServiceType.intercityParcel
          ? '$query, Казахстан'
          : '$query, Шымкент, Казахстан');
      if (result == null) {
        _message('Промежуточная остановка не найдена');
        return;
      }
      setState(() {
        _stopPoint = result.point;
        _stopController.text = result.title;
        _route = [];
        _distanceLabel = null;
        _durationLabel = null;
      });
      _mapController.move(result.point, 14);
      if (_fromPoint != null && _toPoint != null) await _buildRoute();
    } catch (e) {
      _message('Ошибка поиска остановки: $e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _searchDestination() async {
    final query = _toController.text.trim();
    if (query.isEmpty) {
      _message('Введите адрес или название места');
      return;
    }
    setState(() => _searching = true);
    try {
      final result = await _geocode('$query, Казахстан');
      if (result == null) {
        _message('Адрес не найден. Уточните название или улицу.');
        return;
      }
      setState(() {
        _toPoint = result.point;
        _toController.text = result.title;
        _route = [];
        _distanceLabel = null;
        _durationLabel = null;
      });
      _mapController.move(result.point, 14);
      if (_fromPoint != null) await _buildRoute();
    } catch (e) {
      _message('Ошибка поиска адреса: $e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _buildRoute() async {
    final start = _fromPoint;
    final end = _toPoint;
    if (start == null || end == null) {
      _message('Сначала укажите точку отправления и назначения');
      return;
    }
    setState(() => _searching = true);
    try {
      final routePoints = <LatLng>[
        start,
        if (_addStop && _stopPoint != null) _stopPoint!,
        end,
      ];
      final coordinatesQuery = routePoints
          .map((point) => '${point.longitude},${point.latitude}')
          .join(';');
      final uri = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '$coordinatesQuery?overview=full&geometries=geojson',
      );
      final response = await http.get(uri, headers: {
        'User-Agent': 'BakeTaxiPassenger/1.0',
      });
      if (response.statusCode != 200) throw Exception('Ошибка построения маршрута');
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final routes = json['routes'] as List<dynamic>? ?? [];
      if (routes.isEmpty) {
        _message('Маршрут не найден');
        return;
      }
      final route = routes.first as Map<String, dynamic>;
      final geometry = route['geometry'] as Map<String, dynamic>;
      final coordinates = geometry['coordinates'] as List<dynamic>;
      if (coordinates.length < 2) {
        _message('Маршрут получен без координат. Попробуйте выбрать адрес ещё раз.');
        return;
      }
      final points = coordinates.map((pair) {
        final p = pair as List<dynamic>;
        return LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble());
      }).toList();
      final meters = (route['distance'] as num).toDouble();
      final seconds = (route['duration'] as num).toDouble();
      setState(() {
        _route = points;
        _routeDistanceMeters = meters;
        _distanceLabel = meters >= 1000
            ? '${(meters / 1000).toStringAsFixed(1)} км'
            : '${meters.round()} м';
        _durationLabel = '${(seconds / 60).ceil()} мин';
      });
      final bounds = LatLngBounds.fromPoints(points);
      _mapController.fitCamera(CameraFit.bounds(
        bounds: bounds,
        padding: const EdgeInsets.fromLTRB(42, 100, 42, 330),
      ));
    } catch (e) {
      _message('Не удалось построить маршрут: $e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _selectMapPoint(TapPosition tapPosition, LatLng point) {
    setState(() {
      _toPoint = point;
      _toController.text =
          '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}';
      _route = [];
      _distanceLabel = null;
      _durationLabel = null;
    });
    if (_fromPoint != null) _buildRoute();
  }

  @override
  Widget build(BuildContext context) {
    final markers = <Marker>[
      if (_fromPoint != null)
        Marker(
          point: _fromPoint!,
          width: 42,
          height: 42,
          child: const Icon(Icons.my_location, color: Color(0xFF10243A), size: 32),
        ),
      if (_addStop && _stopPoint != null)
        Marker(
          point: _stopPoint!, width: 42, height: 42,
          child: const Icon(Icons.more_horiz, color: Color(0xFFB7791F), size: 34),
        ),
      if (_driverPoint != null)
        Marker(
          point: _driverPoint!,
          width: 54,
          height: 54,
          child: Transform.rotate(
            angle: _driverBearing * math.pi / 180,
            child: const Icon(Icons.navigation_rounded, color: Color(0xFF168C8C), size: 44),
          ),
        ),
      if (_toPoint != null)
        Marker(
          point: _toPoint!,
          width: 46,
          height: 46,
          child: const Icon(Icons.location_on, color: Color(0xFFC84D43), size: 42),
        ),
    ];

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _shymkent,
              initialZoom: 13,
              onTap: _selectMapPoint,
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'kz.baketaxi.client',
              ),
              if (_route.isNotEmpty)
                PolylineLayer(polylines: [
                  Polyline(
                    points: _route,
                    strokeWidth: 5,
                    color: const Color(0xFF10243A),
                    borderStrokeWidth: 1.5,
                    borderColor: Colors.white,
                  ),
                ]),
              MarkerLayer(markers: markers),
              const RichAttributionWidget(
                attributions: [TextSourceAttribution('© OpenStreetMap contributors')],
              ),
            ],
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Row(
                children: [
                  const Text('Bake Taxi', style: TextStyle(
                    color: Color(0xFF172B3A), fontSize: 20, fontWeight: FontWeight.w900)),

                  const Spacer(),
                  Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    elevation: 3,
                    child: IconButton(
                      tooltip: 'Моё местоположение',
                      onPressed: _locating ? null : _findMe,
                      icon: _locating
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.my_location_rounded, color: Color(0xFF10243A)),
                    ),
                  ),
                ],
              ),
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: .45,
            minChildSize: .45,
            maxChildSize: .90,
            snap: true,
            snapSizes: const [.45, .90],
            builder: (context, scrollController) => Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 18, offset: Offset(0, -4))],
              ),
              child: SafeArea(
                top: false,
                child: ListView(
                controller: scrollController,
                padding: EdgeInsets.fromLTRB(20, 12, 20, MediaQuery.of(context).viewPadding.bottom + 28),
                children: [
                  Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(color: const Color(0xFFD9DEE5), borderRadius: BorderRadius.circular(8)))),
                  const SizedBox(height: 16),
                  const Text('Куда поедем?', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900, color: Color(0xFF10243A))),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(child: _placeField(Icons.radio_button_checked, 'Откуда', _fromController, onSubmitted: (_) => _searchFrom(), onChanged: (_) { setState(() { _fromPoint = null; _route = []; _distanceLabel = null; _durationLabel = null; }); })),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      onPressed: () => _message('Укажите номер подъезда в комментарии к заказу'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.symmetric(horizontal: 10)),
                      child: const Text('Подъезд'),
                    ),
                  ]),
                  const SizedBox(height: 9),
                  _placeField(Icons.location_on_rounded, 'Куда', _toController, onSubmitted: (_) => _searchDestination(), onChanged: (_) { setState(() { _toPoint = null; _route = []; _distanceLabel = null; _durationLabel = null; }); }),
                  Align(alignment: Alignment.centerRight, child: TextButton.icon(
                    onPressed: () => setState(() {
                      _addStop = !_addStop;
                      if (!_addStop) {
                        _stopPoint = null;
                        _stopController.clear();
                      }
                      _route = [];
                      _distanceLabel = null;
                      _durationLabel = null;
                    }),
                    icon: Icon(_addStop ? Icons.remove_circle_outline : Icons.add_circle_outline),
                    label: Text(_addStop ? 'Убрать остановку' : 'Добавить остановку'),
                  )),
                  if (_addStop) _placeField(
                    Icons.more_horiz, 'Промежуточная остановка', _stopController,
                    onSubmitted: (_) => _searchStop(),
                    onChanged: (_) => setState(() {
                      _stopPoint = null;
                      _route = [];
                      _distanceLabel = null;
                      _durationLabel = null;
                    }),
                  ),
                  if (_addStop) Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _searching ? null : _searchStop,
                      icon: const Icon(Icons.search),
                      label: const Text('Найти остановку'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _searching ? null : _searchDestination,
                      icon: const Icon(Icons.search),
                      label: const Text('Найти адрес'),
                    ),
                  ),
                  if (_createdOrder != null)
                    Card(
                      color: const Color(0xFFF1F4F7),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(children: [
                              Icon(Icons.check_circle, color: Colors.green),
                              SizedBox(width: 8),
                              Text('Ваша заявка', style: TextStyle(fontWeight: FontWeight.w900)),
                            ]),
                            const SizedBox(height: 6),
                            Text('Номер: ${_createdOrder!.id}'),
                            Text('Статус: ${_statusLabel(_createdOrder!.status)}',
                                style: const TextStyle(fontWeight: FontWeight.w800)),
                            const SizedBox(height: 8),
                            Row(children: [
                              const Icon(Icons.payments_rounded, color: Color(0xFF10243A)),
                              const SizedBox(width: 7),
                              Text('${_createdOrder!.priceKzt} ₸', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                              const Spacer(),
                              if (_createdOrder!.isBoosted) const Chip(avatar: Icon(Icons.local_fire_department, color: Colors.deepOrange, size: 18), label: Text('Повышена')),
                            ]),
                            if (_createdOrder!.status == BakeTaxiOrderStatus.searching) ...[
                              const SizedBox(height: 8),
                              SizedBox(width: double.infinity, child: FilledButton.icon(
                                onPressed: _refreshingOrder || _cancellingOrder ? null : _boostOrder,
                                icon: const Icon(Icons.local_fire_department_rounded),
                                label: const Text('+250 ₸ — ускорить поиск'),
                                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFF8A00), foregroundColor: Colors.white),
                              )),
                            ],
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _refreshingOrder || _cancellingOrder
                                      ? null
                                      : _refreshOrder,
                                  icon: _refreshingOrder
                                      ? const SizedBox(width: 16, height: 16,
                                          child: CircularProgressIndicator(strokeWidth: 2))
                                      : const Icon(Icons.refresh),
                                  label: const Text('Обновить статус'),
                                ),
                                if (_canCancelOrder(_createdOrder!.status))
                                  TextButton.icon(
                                    onPressed: _refreshingOrder || _cancellingOrder
                                        ? null
                                        : _cancelOrder,
                                    icon: const Icon(Icons.close, color: Colors.red),
                                    label: const Text('Отменить',
                                        style: TextStyle(color: Colors.red)),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_distanceLabel != null && _durationLabel != null)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: const Color(0xFFF1F4F7), borderRadius: BorderRadius.circular(14)),
                      child: Row(children: [
                        const Icon(Icons.route, color: Color(0xFF10243A)),
                        const SizedBox(width: 10),
                        Text('$_distanceLabel  •  $_durationLabel', style: const TextStyle(fontWeight: FontWeight.w800)),
                      ]),
                    ),
                  const SizedBox(height: 8),
                  const Text('Услуги', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF172B3A))),
                  const SizedBox(height: 8),
                  SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                    _serviceTab('Такси', BakeTaxiServiceType.cityTaxi),
                    _serviceTab('Доставка', BakeTaxiServiceType.parcel),
                    _serviceTab('Спецтехника', BakeTaxiServiceType.towTruck),
                    _serviceTab('Межгород', BakeTaxiServiceType.intercity),
                  ])),
                  if (_service == BakeTaxiServiceType.parcel || _service == BakeTaxiServiceType.freight) ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: _serviceTab('Посылка', BakeTaxiServiceType.parcel)),
                      const SizedBox(width: 8),
                      Expanded(child: _serviceTab('Грузовой', BakeTaxiServiceType.freight)),
                    ]),
                  ],
                  if (_service == BakeTaxiServiceType.towTruck || _service == BakeTaxiServiceType.mobileTire) ...[
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: _serviceTab('Эвакуатор', BakeTaxiServiceType.towTruck)),
                      const SizedBox(width: 8),
                      Expanded(child: _serviceTab('Шиномонтаж', BakeTaxiServiceType.mobileTire)),
                    ]),
                  ],
                  if (_service == BakeTaxiServiceType.cityTaxi) ...[
                    const SizedBox(height: 12),
                    const Text('Выберите тариф', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17, color: Color(0xFF172B3A))),
                    const SizedBox(height: 8),
                    SizedBox(height: 128, child: ListView(scrollDirection: Axis.horizontal, children: [
                      _tariffCard('Эконом / Вместе', Icons.people_alt_rounded, 'от 2 мин', _tariffPriceLabel('Эконом')),
                      _tariffCard('Эконом', Icons.directions_car_rounded, 'от 2 мин', _tariffPriceLabel('Эконом')),
                      _tariffCard('Комфорт', Icons.airline_seat_recline_extra_rounded, 'от 5 мин', _tariffPriceLabel('Комфорт')),
                      _tariffCard('Бизнес', Icons.directions_car_filled_rounded, 'от 7 мин', _tariffPriceLabel('Бизнес')),
                    ])),
                  ],
                  if (_service == BakeTaxiServiceType.freight || _service == BakeTaxiServiceType.parcel ||
                      _service == BakeTaxiServiceType.intercityParcel ||
                      _service == BakeTaxiServiceType.towTruck || _service == BakeTaxiServiceType.mobileTire) ...[
                    const SizedBox(height: 10),
                    Text((_service == BakeTaxiServiceType.parcel || _service == BakeTaxiServiceType.intercityParcel) ? 'Доставка посылки' :
                      _service == BakeTaxiServiceType.freight ? 'Грузовой автомобиль' :
                      _service == BakeTaxiServiceType.towTruck ? 'Эвакуатор' : 'Выездной шиномонтаж',
                      style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF172B3A))),
                  ],
                  const SizedBox(height: 12),
                  TextField(
                    controller: _noteController,
                    maxLines: 2,
                    maxLength: 500,
                    decoration: InputDecoration(
                      labelText: (_service == BakeTaxiServiceType.parcel || _service == BakeTaxiServiceType.intercityParcel)
                          ? 'Что нужно доставить?'
                           : _service == BakeTaxiServiceType.freight
                              ? 'Опишите груз, габариты и адрес доставки'
                              : _service == BakeTaxiServiceType.towTruck
                              ? 'Опишите автомобиль и поломку'
                              : _service == BakeTaxiServiceType.mobileTire
                                  ? 'Укажите размер колёс и проблему'
                                  : 'Комментарий водителю',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(children: [
                    Expanded(child: OutlinedButton.icon(
                      onPressed: () => setState(() => _paymentMethod = _paymentMethod == 'Наличные' ? 'Kaspi' : 'Наличные'),
                      icon: const Icon(Icons.payments_outlined), label: FittedBox(fit: BoxFit.scaleDown, child: Text(_paymentMethod, maxLines: 1, softWrap: false)),
                    )),
                    const SizedBox(width: 8),
                    Expanded(child: OutlinedButton.icon(
                      onPressed: _showPreferences,
                      icon: const Icon(Icons.tune_rounded), label: const FittedBox(fit: BoxFit.scaleDown, child: Text('Пожелания', maxLines: 1, softWrap: false)),
                    )),
                  ]),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 54,
                    child: FilledButton.icon(
                      onPressed: (_searching || _sendingOrder) ? null : () {
                        if (_toPoint == null) {
                          _searchDestination();
                        } else if (_fromPoint == null) {
                          if (_fromController.text.trim().isNotEmpty &&
                              _fromController.text.trim() != 'Моё местоположение') {
                            _searchFrom();
                          } else {
                            _findMe();
                          }
                        } else if (_route.isEmpty) {
                          _buildRoute();
                        } else {
                          _submitOrder();
                        }
                      },
                      icon: _searching
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.local_taxi_rounded),
                      label: Text((_searching || _sendingOrder) ? 'Подождите...' : (_route.isNotEmpty ? ((_service == BakeTaxiServiceType.parcel || _service == BakeTaxiServiceType.intercityParcel) ? 'Заказать доставку' : _service == BakeTaxiServiceType.freight ? 'Заказать грузовую машину' : _service == BakeTaxiServiceType.towTruck ? 'Вызвать эвакуатор' : _service == BakeTaxiServiceType.mobileTire ? 'Вызвать шиномонтаж' : 'Заказать поездку') : 'Продолжить'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFFC928), foregroundColor: const Color(0xFF172B3A), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('Введите адрес назначения или коснитесь карты. Для построения маршрута разрешите геолокацию.', textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF7A8796), fontSize: 12)),
                ],
              )),
            ),
          ),
        ],
      ),
    );
  }

  Widget _serviceTab(String label, BakeTaxiServiceType service) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      showCheckmark: false,
      label: Text(label, style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w800,
        color: _service == service ? const Color(0xFF202833) : const Color(0xFF65707C),
      ), maxLines: 1, softWrap: false, overflow: TextOverflow.visible),
      selected: _service == service,
      selectedColor: const Color(0xFFFFD43B),
      backgroundColor: const Color(0xFFF3F4F6),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
      onSelected: (_) {
        if (service == BakeTaxiServiceType.intercity) {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const IntercityPage()),
          );
          return;
        }
        setState(() => _service = service);
      },
    ),
  );

  int _roundFareUpTo50(num amount) => (amount / 50).ceil() * 50;

  int? _fareForClass(String label) {
    final meters = _routeDistanceMeters;
    if (meters == null || _route.isEmpty) return null;

    final distanceKm = meters / 1000.0;
    final economy = _roundFareUpTo50(math.max(450, 250 + distanceKm * 100));
    switch (label) {
      case 'Комфорт':
        return _roundFareUpTo50(math.max(550, economy * 1.25));
      case 'Бизнес':
        return _roundFareUpTo50(math.max(700, economy * 1.50));
      default:
        // «Вместе» сохраняет прежний выбор и использует базовую цену Эконом.
        return economy;
    }
  }

  String _tariffPriceLabel(String label) {
    final fare = _fareForClass(label);
    return fare == null ? 'Цена после маршрута' : '$fare ₸';
  }

  Widget _tariffCard(String label, IconData icon, String eta, String price) {
    final isEconomyTogether = label == 'Эконом / Вместе';
    final selected = isEconomyTogether ? _class == 'Эконом' : _class == label;
    return GestureDetector(
      onTap: () => setState(() => _class = isEconomyTogether ? 'Эконом' : label),
      child: Container(
        width: 154, margin: const EdgeInsets.only(right: 9), padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFFF8DE) : Colors.white,
          border: Border.all(color: selected ? const Color(0xFFFFC928) : const Color(0xFFE9EBEF), width: selected ? 2 : 1),
          borderRadius: BorderRadius.circular(17),
          boxShadow: selected ? const [BoxShadow(color: Color(0x18D6A900), blurRadius: 9, offset: Offset(0, 3))] : const [],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 30, color: const Color(0xFF10243A)),
          Text(label, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13)),
          Text(eta, maxLines: 1, softWrap: false, style: const TextStyle(fontSize: 11, color: Color(0xFF687386))),
          Text(price, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  Future<void> _showPreferences() async {
    await showModalBottomSheet<void>(
      context: context, isScrollControlled: true,
      builder: (context) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Пожелания к заказу', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 12),
          TextField(controller: _noteController, maxLines: 2, decoration: const InputDecoration(labelText: 'Комментарий водителю')),
          const SizedBox(height: 8),
          CheckboxListTile(value: _childSeat, onChanged: (v) => setState(() => _childSeat = v ?? false), title: const Text('Детское кресло'), contentPadding: EdgeInsets.zero),
          CheckboxListTile(value: _needMovers, onChanged: (v) => setState(() => _needMovers = v ?? false), title: const Text('Нужны грузчики'), contentPadding: EdgeInsets.zero),
          Align(alignment: Alignment.centerRight, child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Готово'))),
        ]),
      )),
    );
  }

  Future<void> _submitOrder() async {
    final requiresDetails = _service == BakeTaxiServiceType.parcel ||
        _service == BakeTaxiServiceType.intercityParcel ||
        _service == BakeTaxiServiceType.freight ||
        _service == BakeTaxiServiceType.towTruck ||
        _service == BakeTaxiServiceType.mobileTire;
    if (requiresDetails && _noteController.text.trim().isEmpty) {
      _message((_service == BakeTaxiServiceType.parcel || _service == BakeTaxiServiceType.intercityParcel)
          ? 'Опишите посылку и что нужно доставить'
           : _service == BakeTaxiServiceType.freight
              ? 'Опишите груз, габариты и адрес доставки'
              : _service == BakeTaxiServiceType.towTruck
              ? 'Укажите автомобиль и характер поломки'
              : 'Укажите размер колёс и проблему');
      return;
    }
    if (_addStop && _stopPoint == null) {
      _message('Сначала найдите промежуточную остановку');
      return;
    }
    if (_fromPoint == null || _toPoint == null || _route.isEmpty) {
      _message('Сначала постройте маршрут'); return;
    }
    if (_apiUrl.isEmpty || _devUserId.isEmpty) {
      _message('Отправка пока закрыта: сервер и тестовый доступ не настроены'); return;
    }
    setState(() => _sendingOrder = true);
    final repository = DevBakeTaxiApiRepository(baseUrl: _apiUrl, devUserIdProvider: () async => _devUserId);
    final orderNote = [
      _noteController.text.trim(),
      if (_childSeat) 'Детское кресло',
      if (_needMovers) 'Нужны грузчики',
      'Оплата: $_paymentMethod',
    ].where((item) => item.isNotEmpty).join('; ');
    try {
      final draft = BakeTaxiOrderRequest(
        id: 'local-draft', service: _service,
        pickup: BakeTaxiGeoPoint(latitude: _fromPoint!.latitude, longitude: _fromPoint!.longitude, address: _fromController.text),
        destination: BakeTaxiGeoPoint(latitude: _toPoint!.latitude, longitude: _toPoint!.longitude, address: _toController.text),
        stops: _addStop && _stopPoint != null
            ? [BakeTaxiGeoPoint(latitude: _stopPoint!.latitude, longitude: _stopPoint!.longitude, address: _stopController.text)]
            : const [],
        createdAt: DateTime.now(),
        vehicleClass: _service == BakeTaxiServiceType.cityTaxi ? _class : null,
        note: orderNote.isEmpty ? null : orderNote,
        priceKzt: _service == BakeTaxiServiceType.cityTaxi
            ? (_fareForClass(_class) ?? 450)
            : (_service == BakeTaxiServiceType.intercityParcel
                ? (widget.initialPriceKzt ?? 250)
                : 250),
      );
      final validation = draft.validate();
      if (validation != null) { _message(validation); return; }
      final created = await repository.createOrder(draft);
      if (!mounted) return;
      setState(() => _createdOrder = created);
      _startOrderPolling();
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString('jibek_passenger_active_order_id', created.id);
      await _saveOrderToHistory(created);
      _message('Заявка создана. Номер: ' + created.id);
    } on BakeTaxiApiException catch (e) {
      _message('Не удалось отправить заявку: ' + e.message);
    } catch (_) { _message('Нет связи с сервером. Повторите позже.'); }
    finally { repository.close(); if (mounted) setState(() { _sendingOrder = false; _searching = false; }); }
  }
  Future<void> _restoreSavedOrder() async {
    if (_apiUrl.isEmpty || _devUserId.isEmpty) return;
    try {
      final preferences = await SharedPreferences.getInstance();
      final orderId = preferences.getString('jibek_passenger_active_order_id');
      if (orderId == null || orderId.isEmpty) return;
      final repository = _orderRepository();
      try {
        final order = await repository.getOrder(orderId: orderId);
        if (!mounted) return;
        setState(() => _createdOrder = order);
        if (!_isTerminalOrder(order.status)) _startOrderPolling();
        _animateDriverFromOrder(order);
        await _saveOrderState(order);
      } on BakeTaxiApiException catch (error) {
        if (error.statusCode == 404 || error.statusCode == 403) {
          await preferences.remove('jibek_passenger_active_order_id');
        } else {
          _message('Не удалось восстановить заявку: ${error.message}');
        }
      } finally {
        repository.close();
      }
    } catch (_) {
      _message('Не удалось восстановить сохранённую заявку');
    }
  }

  Future<void> _saveOrderToHistory(BakeTaxiOrderRequest order) async {
    final preferences = await SharedPreferences.getInstance();
    final history = preferences.getStringList('bake_taxi_order_history') ?? <String>[];
    history.removeWhere((entry) {
      try {
        return (jsonDecode(entry) as Map)['id'] == order.id;
      } catch (_) {
        return false;
      }
    });
    history.insert(0, jsonEncode(order.toJson()));
    await preferences.setStringList(
      'bake_taxi_order_history',
      history.take(20).toList(),
    );
  }

  Future<void> _saveOrderState(BakeTaxiOrderRequest order) async {
    await _saveOrderToHistory(order);
    final isTerminal = order.status == BakeTaxiOrderStatus.completed ||
        order.status == BakeTaxiOrderStatus.cancelled;
    if (!isTerminal) return;
    final preferences = await SharedPreferences.getInstance();
    if (preferences.getString('jibek_passenger_active_order_id') == order.id) {
      await preferences.remove('jibek_passenger_active_order_id');
    }
  }

  String _statusLabel(BakeTaxiOrderStatus status) => switch (status) {
        BakeTaxiOrderStatus.searching => 'Ищем водителя',
        BakeTaxiOrderStatus.accepted => 'Водитель принял заказ',
        BakeTaxiOrderStatus.driverArriving => 'Водитель едет к вам',
        BakeTaxiOrderStatus.inProgress => _createdOrder?.service == BakeTaxiServiceType.intercityParcel ? 'Посылка в пути' : 'Поездка началась',
        BakeTaxiOrderStatus.completed => 'Поездка завершена',
        BakeTaxiOrderStatus.cancelled => 'Заказ отменён',
        BakeTaxiOrderStatus.draft => 'Черновик',
      };

  bool _canCancelOrder(BakeTaxiOrderStatus status) =>
      status == BakeTaxiOrderStatus.searching ||
      status == BakeTaxiOrderStatus.accepted ||
      status == BakeTaxiOrderStatus.driverArriving;

  DevBakeTaxiApiRepository _orderRepository() => DevBakeTaxiApiRepository(
        baseUrl: _apiUrl,
        devUserIdProvider: () async => _devUserId,
      );

  bool _isTerminalOrder(BakeTaxiOrderStatus status) =>
      status == BakeTaxiOrderStatus.completed || status == BakeTaxiOrderStatus.cancelled;

  void _startOrderPolling() {
    _orderPollTimer?.cancel();
    if (_createdOrder == null || _isTerminalOrder(_createdOrder!.status)) return;
    _pollActiveOrder();
    _orderPollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      _pollActiveOrder();
    });
  }

  void _animateDriverFromOrder(BakeTaxiOrderRequest order) {
    if (!order.hasDriverLocation) return;
    _animateDriverTo(
      LatLng(order.driverLat!, order.driverLon!),
      order.driverBearing ?? _driverBearing,
    );
  }

  void _animateDriverTo(LatLng target, double bearing) {
    _driverAnimationTimer?.cancel();
    final start = _driverPoint;
    if (start == null) {
      setState(() {
        _driverPoint = target;
        _driverBearing = bearing;
      });
      return;
    }
    final startedAt = DateTime.now();
    final initialBearing = _driverBearing;
    var bearingDelta = (bearing - initialBearing + 540) % 360 - 180;
    _driverAnimationTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      final progress = (DateTime.now().difference(startedAt).inMilliseconds / 2800).clamp(0.0, 1.0).toDouble();
      setState(() {
        _driverPoint = LatLng(
          start.latitude + (target.latitude - start.latitude) * progress,
          start.longitude + (target.longitude - start.longitude) * progress,
        );
        _driverBearing = (initialBearing + bearingDelta * progress + 360) % 360;
      });
      if (progress >= 1) timer.cancel();
    });
  }

  Future<void> _pollActiveOrder() async {
    final order = _createdOrder;
    if (_pollingOrder || order == null || _apiUrl.isEmpty || _devUserId.isEmpty ||
        _isTerminalOrder(order.status)) return;
    _pollingOrder = true;
    final repository = _orderRepository();
    try {
      final updated = await repository.getOrder(orderId: order.id);
      if (!mounted || _createdOrder?.id != order.id) return;
      setState(() => _createdOrder = updated);
      _animateDriverFromOrder(updated);
      await _saveOrderState(updated);
      if (_isTerminalOrder(updated.status)) _orderPollTimer?.cancel();
    } catch (_) {
      // The next three-second tick retries temporary network failures.
    } finally {
      repository.close();
      _pollingOrder = false;
    }
  }

  Future<void> _boostOrder() async {
    final order = _createdOrder;
    if (order == null || order.status != BakeTaxiOrderStatus.searching || _apiUrl.isEmpty || _devUserId.isEmpty) return;
    setState(() => _refreshingOrder = true);
    final repository = _orderRepository();
    try {
      final updated = await repository.boostOrder(orderId: order.id, amountKzt: 250);
      if (!mounted) return;
      setState(() => _createdOrder = updated);
      await _saveOrderState(updated);
      _message('Цена увеличена до ${updated.priceKzt} ₸');
    } on BakeTaxiApiException catch (e) {
      _message('Не удалось повысить цену: ${e.message}');
    } catch (_) { _message('Нет связи с сервером. Цена не изменена.'); }
    finally { repository.close(); if (mounted) setState(() => _refreshingOrder = false); }
  }

  Future<void> _refreshOrder() async {
    final order = _createdOrder;
    if (order == null || _apiUrl.isEmpty || _devUserId.isEmpty) return;
    setState(() => _refreshingOrder = true);
    final repository = _orderRepository();
    try {
      final updated = await repository.getOrder(orderId: order.id);
      if (!mounted) return;
      setState(() => _createdOrder = updated);
      _animateDriverFromOrder(updated);
      if (_isTerminalOrder(updated.status)) _orderPollTimer?.cancel();
      await _saveOrderState(updated);
      _message('Статус обновлён: ${_statusLabel(updated.status)}');
    } on BakeTaxiApiException catch (e) {
      _message('Не удалось обновить статус: ${e.message}');
    } catch (_) {
      _message('Нет связи с сервером. Повторите позже.');
    } finally {
      repository.close();
      if (mounted) setState(() => _refreshingOrder = false);
    }
  }

  Future<void> _cancelOrder() async {
    final order = _createdOrder;
    if (order == null || !_canCancelOrder(order.status)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отменить заявку?'),
        content: const Text('Водитель больше не сможет принять этот заказ.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Оставить'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Отменить заказ'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _cancellingOrder = true);
    final repository = _orderRepository();
    try {
      final updated = await repository.updateOrderStatus(
        orderId: order.id,
        status: BakeTaxiOrderStatus.cancelled,
      );
      if (!mounted) return;
      setState(() => _createdOrder = updated);
      _orderPollTimer?.cancel();
      await _saveOrderState(updated);
      _message('Заявка отменена');
    } on BakeTaxiApiException catch (e) {
      _message('Не удалось отменить заявку: ${e.message}');
    } catch (_) {
      _message('Нет связи с сервером. Повторите позже.');
    } finally {
      repository.close();
      if (mounted) setState(() => _cancellingOrder = false);
    }
  }

  Future<void> _searchFrom() async {
    final query = _fromController.text.trim();
    if (query.isEmpty) {
      await _findMe();
      return;
    }
    setState(() => _searching = true);
    try {
      final result = await _geocode(_service == BakeTaxiServiceType.intercity ||
              _service == BakeTaxiServiceType.parcel ||
              _service == BakeTaxiServiceType.intercityParcel
          ? '$query, Казахстан'
          : '$query, Шымкент, Казахстан');
      if (result == null) {
        _message('Адрес отправления не найден');
        return;
      }
      setState(() => _fromPoint = result.point);
      _mapController.move(result.point, 14);
      if (_toPoint != null) await _buildRoute();
    } catch (e) {
      _message('Ошибка поиска адреса: $e');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Widget _placeField(
    IconData icon,
    String hint,
    TextEditingController controller, {
    required ValueChanged<String> onSubmitted,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      textInputAction: TextInputAction.search,
      onSubmitted: onSubmitted,
      onChanged: onChanged,
      decoration: InputDecoration(
        filled: true,
        fillColor: const Color(0xFFF4F5F7),
        prefixIcon: Icon(icon, color: icon == Icons.location_on_rounded
            ? const Color(0xFFE34B4B)
            : const Color(0xFF222B35), size: 20),
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFF8A929C), fontSize: 14),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 16, horizontal: 14),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xFFFFCC33), width: 1.5),
        ),
        suffixIcon: controller.text.isEmpty ? null : IconButton(
          tooltip: 'Очистить адрес',
          icon: const Icon(Icons.close_rounded, size: 18),
          onPressed: () { controller.clear(); onChanged?.call(''); },
        ),
      ),
    );
  }
}
