// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:bake_shared/bake_shared.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'driver_navigator.dart';
import 'permissions/startup_permissions.dart';
import 'driver_profile_page.dart';
import 'driver_search_settings.dart';
import 'scheduled_delivery/scheduled_delivery_driver_page.dart';
import 'widgets/bake_taxi_splash.dart';
import 'admin_notices_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeBakeSupabase();
  runApp(const BakeDriverApp());
}

class BakeDriverApp extends StatelessWidget {
  const BakeDriverApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        builder: (context, child) {
          final systemScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(0.85, 1.05);
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(systemScale)),
            child: child ?? const SizedBox.shrink(),
          );
        },
        title: 'Bake Taxi Водитель',
        debugShowCheckedModeBanner: false,
        theme: BakeTheme.light(),
        home: AdminNoticesGate(child: const BakeTaxiSplash(
          gifAsset: 'assets/bake_intro.gif',
          subtitle: 'Кабинет водителя',
          child: DriverAppShell(),
        )),
      );
}

class DriverMapPage extends StatefulWidget {
  const DriverMapPage({super.key});

  @override
  State<DriverMapPage> createState() => _DriverMapPageState();
}

class _DriverMapPageState extends State<DriverMapPage> with WidgetsBindingObserver {
  static const MethodChannel _nativeMap = MethodChannel('bake_taxi/native_map');
  StreamSubscription<Position>? _positionSubscription;
  Timer? _driverLocationTimer;
  bool _sendingDriverLocation = false;
  Position? _driverPoint;
  bool _online = false;
  bool _loadingLocation = false;
  Future<Position?>? _locationFuture;
  bool _permissionsReady = false;
  bool _mapReady = false;
  final Set<String> _services = {'Такси', 'Минивэн', 'Межгород', 'Посылки', 'Курьер (Мопед)', 'Трезвый водитель', 'Грузовой', 'Эвакуатор', 'Шиномонтаж'};
  List<BakeOrderRequest> _orders = [];
  BakeOrderRequest? _activeOrder;
  bool _loadingOrders = false;
  bool _showIntercityOrders = false;
  final Set<String> _notifiedOrderIds = <String>{};
  final Set<String> _skippedOrderIds = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _nativeMap.setMethodCallHandler((call) async {
      if (call.method == 'mapReady' && mounted) {
        _mapReady = true;
        if (_permissionsReady) await _locateDriver();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await requestBakeTaxiPermissions();
      if (!mounted) return;
      _permissionsReady = true;
      if (_mapReady) await _locateDriver();
      if (mounted) await _restoreDriverSession();
    });
  }

  Future<Position?> _acquireDriverPosition() {
    final pending = _locationFuture;
    if (pending != null) return pending;
    final future = _readDriverPosition();
    _locationFuture = future;
    return future.whenComplete(() {
      if (identical(_locationFuture, future)) _locationFuture = null;
    });
  }

  Future<Position?> _readDriverPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _notice('GPS выключен. Включите геолокацию телефона.');
        return null;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _notice(permission == LocationPermission.deniedForever
            ? 'Доступ к GPS запрещён в настройках приложения.'
            : 'Разрешите приложению доступ к местоположению.');
        return null;
      }

      // Show the last known point immediately while waiting for a fresh GPS fix.
      try {
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null) {
          _driverPoint = lastKnown;
          await _sendPositionToMap(lastKnown, moveCamera: true);
        }
      } catch (_) {
        // A last-known fix is optional; continue with a fresh location request.
      }

      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          timeLimit: Duration(seconds: 30),
        ),
      );
      _driverPoint = position;
      await _sendPositionToMap(position, moveCamera: true);
      _startLocationUpdates();
      return position;
    } catch (error) {
      _notice('GPS не получил координаты: $error');
      return null;
    }
  }

  Future<void> _sendPositionToMap(Position position, {bool moveCamera = false}) async {
    try {
      await _nativeMap.invokeMethod('setLocation', {
        'latitude': position.latitude,
        'longitude': position.longitude,
      });
      if (moveCamera) {
        await _nativeMap.invokeMethod('cameraTo', {
          'latitude': position.latitude,
          'longitude': position.longitude,
          'zoom': 16.0,
        });
      }
    } on PlatformException {
      // GPS remains valid even if the native map view is not ready yet.
    } on MissingPluginException {
      // The location stream is independent from map plugin initialization.
    }
  }

  Future<void> _locateDriver() async {
    if (_loadingLocation) return;
    setState(() => _loadingLocation = true);
    try {
      final position = await _acquireDriverPosition();
      if (position != null && _activeOrder != null) {
        final target = _activeOrder!.status == BakeOrderStatus.inProgress
            ? _activeOrder!.destination : _activeOrder!.pickup;
        await _buildNativeRoute(target);
      }
    } finally {
      if (mounted) setState(() => _loadingLocation = false);
    }
  }

  void _startLocationUpdates() {
    _positionSubscription?.cancel();
    _positionSubscription = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 1,
      ),
    ).listen((position) {
      _driverPoint = position;
      _sendPositionToMap(position);
      if (_activeOrder != null) {
        _nativeMap.invokeMethod('followLocation', {
          'latitude': position.latitude,
          'longitude': position.longitude,
          'bearing': position.heading,
        }).catchError((_) {});
      }
    }, onError: (Object error, StackTrace stackTrace) {
      _notice('Ошибка потока GPS: $error');
    });
  }

  void _startDriverLocationPublishing() {
    _driverLocationTimer?.cancel();
    final order = _activeOrder;
    if (order == null || order.status == BakeOrderStatus.completed ||
        order.status == BakeOrderStatus.cancelled) return;
    _publishDriverLocation();
    _driverLocationTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _publishDriverLocation(),
    );
  }

  Future<void> _publishDriverLocation() async {
    final order = _activeOrder;
    final point = _driverPoint;
    if (!mounted || order == null || point == null || _sendingDriverLocation ||
        order.status == BakeOrderStatus.completed ||
        order.status == BakeOrderStatus.cancelled) return;
    _sendingDriverLocation = true;
    final rawBearing = point.heading;
    final bearing = rawBearing.isFinite && rawBearing >= 0
        ? ((rawBearing % 360) + 360) % 360
        : 0.0;
    final repository = SupabaseBakeOrderRepository();
    try {
      await repository.updateDriverLocation(
        orderId: order.id,
        latitude: point.latitude,
        longitude: point.longitude,
        bearing: bearing,
      );
    } catch (_) {
      // A transient network error is retried on the next 3-second tick.
    } finally {
      repository.close();
      _sendingDriverLocation = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ordersTimer?.cancel();
    _driverLocationTimer?.cancel();
    _positionSubscription?.cancel();
    super.dispose();
  }

  static const _onlinePreferenceKey = 'bake_driver_online';
  static const _servicesPreferenceKey = 'bake_driver_services';

  Future<void> _restoreDriverSession() async {
    final prefs = await SharedPreferences.getInstance();
    final wasOnline = prefs.getBool(_onlinePreferenceKey) ?? false;
    final savedServices = prefs.getStringList(_servicesPreferenceKey);
    if (!mounted) return;
    if (savedServices != null) {
      const allowed = {'Такси', 'Минивэн', 'Межгород', 'Посылки', 'Грузовой', 'Эвакуатор', 'Шиномонтаж'};
      _services
        ..clear()
        ..addAll(savedServices.where(allowed.contains));
    }
    if (!wasOnline || _services.isEmpty) return;

    // A persisted "online" flag is not proof that this process has a live GPS fix.
    final position = await _acquireDriverPosition();
    if (!mounted) return;
    final repository = SupabaseBakeOrderRepository();
    try {
      await repository.updateDriverPresence(
        isOnline: position != null,
        services: position != null ? _selectedServices : <BakeServiceType>{},
      );
      final prefs = await SharedPreferences.getInstance();
      if (position == null) {
        await prefs.setBool(_onlinePreferenceKey, false);
        if (!mounted) return;
        setState(() => _online = false);
        _notice('Статус «На линии» сброшен: GPS не получил координаты. Нажмите выход на линию после появления GPS.');
        return;
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _online = false);
      _notice('Не удалось восстановить Supabase-сессию: $error');
      return;
    } finally {
      repository.close();
    }
    if (!mounted) return;
    setState(() => _online = true);
    _startOrdersPolling();
    await _refreshOrders();
  }

  void _startOrdersPolling() {
    _ordersTimer?.cancel();
    if (!_online || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    _ordersTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (mounted && _online && !_loadingOrders && _activeOrder == null) {
        _refreshOrders();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_permissionsReady) _locateDriver();
      if (_online) {
        _startOrdersPolling();
        _refreshOrders();
      }
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _ordersTimer?.cancel();
    }
  }

  Future<void> _zoomMap(double delta) async {
    await _nativeMap.invokeMethod('zoom', {'delta': delta});
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  Timer? _ordersTimer;

  @override
  Widget build(BuildContext context) {

    return Scaffold(
      extendBody: true,
      body: Stack(
        children: [
          Positioned.fill(
            child: AndroidView(
              viewType: 'bake_taxi/native_map_view',
              creationParams: const <String, Object>{},
              creationParamsCodec: const StandardMessageCodec(),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.only(top: 10, right: 14),
                child: Column(
                  children: [
                    _mapAction(Icons.tune_rounded, 'Настройки поиска',
                        () => showDriverSearchSettings(context)),
                    if (_activeOrder != null) ...[
                      const SizedBox(height: 8),
                      _mapAction(Icons.open_in_new_rounded, 'Открыть выбранный внешний навигатор', () {
                        final target = _activeOrder!.status == BakeOrderStatus.inProgress
                            ? _activeOrder!.destination : _activeOrder!.pickup;
                        openDriverNavigation(context, target);
                      }),
                    ],
                    const SizedBox(height: 12),
                    _mapAction(Icons.add, 'Приблизить', () => _zoomMap(1)),
                    const SizedBox(height: 8),
                    _mapAction(Icons.remove, 'Отдалить', () => _zoomMap(-1)),
                    const SizedBox(height: 8),
                    _mapAction(
                      _loadingLocation ? Icons.hourglass_top : Icons.my_location,
                      'Моё местоположение',
                      _loadingLocation ? () {} : _locateDriver,
                    ),
                  ],
                ),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 16, bottom: 285),
                child: FloatingActionButton.small(
                  heroTag: 'driver-address-search',
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF10243A),
                  onPressed: _showAddressSearch,
                  child: const Icon(Icons.search_rounded),
                ),
              ),
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: .43,
            minChildSize: .30,
            maxChildSize: .78,
            snap: true,
            snapSizes: const [.43, .78],
            builder: (context, controller) => Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 18, offset: Offset(0, -4))],
              ),
              child: ListView(
                controller: controller,
                padding: const EdgeInsets.fromLTRB(18, 11, 18, 105),
                children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                    decoration: BoxDecoration(color: const Color(0xFF0B1D4D), borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      const Expanded(child: Text('Приём заказов',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
                      Text(_online ? 'НА ЛИНИИ' : 'ОФЛАЙН',
                        style: TextStyle(color: _online ? const Color(0xFF8FE0A8) : Colors.white,
                          fontSize: 10, fontWeight: FontWeight.w900)),
                      Switch(value: _online, onChanged: _loadingOrders ? null : _setOnline,
                        activeColor: const Color(0xFFFFD400)),
                    ]),
                  ),
                  const Text('Сегодня заработок', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Color(0xFF10243A))),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(child: _dashboardMetric(
                      icon: Icons.bolt_rounded, title: 'Приоритет', value: '+7',
                      tint: const Color(0xFFB58A16))),
                    const SizedBox(width: 10),
                    Expanded(child: _dashboardMetric(
                      icon: Icons.account_balance_wallet_outlined, title: 'Заработок',
                      value: '0 KZT', subtitle: '0 заказов', tint: const Color(0xFF16834A))),
                  ]),
                  const SizedBox(height: 16),
                  const Text('Цели и бонусы', style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF10243A))),
                  const SizedBox(height: 9),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: const Color(0xFFFFF8DF),
                      borderRadius: BorderRadius.circular(17)),
                    child: Row(children: [
                      const Icon(Icons.workspace_premium_outlined, color: Color(0xFFB58A16), size: 28),
                      const SizedBox(width: 11),
                      const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Бонусы и цели смены', style: TextStyle(fontWeight: FontWeight.w800)),
                        SizedBox(height: 3),
                        Text('Подключите доступные тарифы и выполняйте заказы',
                          style: TextStyle(fontSize: 12, color: Color(0xFF687386))),
                      ])),
                      const Icon(Icons.chevron_right_rounded, color: Color(0xFF687386)),
                    ]),
                  ),
                  const SizedBox(height: 14),
                  const Align(alignment: Alignment.centerLeft, child: Text('Фильтр заказов',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Color(0xFF10243A)))),
                  const SizedBox(height: 8),
                  Wrap(spacing: 7, runSpacing: 7, children: [
                    _serviceChip('Такси', Icons.local_taxi_rounded),
                    _serviceChip('Минивэн', Icons.airport_shuttle_rounded),
                    _serviceChip('Межгород', Icons.route_rounded),
                    _serviceChip('Посылки', Icons.inventory_2_rounded),
                    _serviceChip('Курьер (Мопед)', Icons.two_wheeler_rounded),
                    _serviceChip('Трезвый водитель', Icons.local_taxi_rounded),
                    _serviceChip('Грузовой', Icons.local_shipping_rounded),
                    _serviceChip('Эвакуатор', Icons.car_crash_rounded),
                    _serviceChip('Шиномонтаж', Icons.build_circle_rounded),
                  ]),
                  const SizedBox(height: 15),
                  const SizedBox(height: 6),
                  Container(height: 7, decoration: BoxDecoration(color: const Color(0xFFE8ECF2), borderRadius: BorderRadius.circular(8)),
                    child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: 0, child: Container(decoration: BoxDecoration(color: const Color(0xFFFFD400), borderRadius: BorderRadius.circular(8))))),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: _dashboardMetric(icon: Icons.receipt_long_rounded, title: 'Заказы', value: '0', tint: const Color(0xFF16834A))),
                    const SizedBox(width: 8),
                    Expanded(child: _dashboardMetric(icon: Icons.route_rounded, title: 'Пробег', value: '0 км', tint: const Color(0xFFB58A16))),
                    const SizedBox(width: 8),
                    Expanded(child: _dashboardMetric(icon: Icons.schedule_rounded, title: 'Время', value: '0 ч', tint: const Color(0xFF345E9A))),
                  ]),
                  const SizedBox(height: 13),
                  if (_online) ...[
                    Row(children: [
                      const Expanded(child: Text('Новые заказы', style: TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 18, color: Color(0xFF10243A)))),
                      IconButton(onPressed: _loadingOrders ? null : _refreshOrders,
                        icon: const Icon(Icons.refresh_rounded)),
                    ]),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('Городские'), icon: Icon(Icons.location_city_rounded)),
                          ButtonSegment(value: true, label: Text('Межгород'), icon: Icon(Icons.route_rounded)),
                        ],
                        selected: {_showIntercityOrders},
                        onSelectionChanged: (selection) {
                          setState(() => _showIntercityOrders = selection.first);
                          _refreshOrders();
                        },
                      ),
                    ),
                    if (_loadingOrders) const Center(child: CircularProgressIndicator()),
                    if (_activeOrder != null) _activeOrderCard(_activeOrder!),
                    ..._orders.map(_orderCard),
                    if (_orders.isEmpty && !_loadingOrders)
                      const Padding(padding: EdgeInsets.all(12),
                        child: Text('Свободный эфир: пока нет доступных заказов', textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF687386)))),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapAction(IconData icon, String tooltip, VoidCallback onPressed) =>
      Material(
        color: Colors.white,
        shape: const CircleBorder(),
        elevation: 4,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          icon: Icon(icon, color: const Color(0xFF10243A)),
        ),
      );

  Widget _dashboardMetric({required IconData icon, required String title,
      required String value, String? subtitle, required Color tint}) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        decoration: BoxDecoration(color: const Color(0xFFF4F5F7),
          borderRadius: BorderRadius.circular(17)),
        child: Row(children: [
          Icon(icon, color: tint, size: 25),
          const SizedBox(width: 9),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 11, color: Color(0xFF687386))),
            Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
              color: Color(0xFF10243A))),
            if (subtitle != null) Text(subtitle,
              style: const TextStyle(fontSize: 10, color: Color(0xFF687386))),
          ])),
        ]),
      );

  Future<void> _showAddressSearch() async {
    final controller = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(sheetContext).viewInsets.bottom),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          decoration: const BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(child: Container(width: 42, height: 4, decoration: BoxDecoration(
                color: const Color(0xFFD9DEE5), borderRadius: BorderRadius.circular(8)))),
              const SizedBox(height: 18),
              const Text('Поиск заказов по адресу', style: TextStyle(
                fontSize: 21, fontWeight: FontWeight.w900, color: Color(0xFF10243A))),
              const SizedBox(height: 13),
              TextField(controller: controller, textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Адрес или место',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: TextButton(onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('Карта')),
                  filled: true, fillColor: const Color(0xFFF3F5F7),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(15),
                    borderSide: BorderSide.none))),
              const SizedBox(height: 12),
              const Text('Быстрые режимы', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 9),
              Wrap(spacing: 8, runSpacing: 8, children: [
                _searchModeChip('Домой', Icons.home_rounded),
                _searchModeChip('По делам', Icons.work_outline_rounded),
                _searchModeChip('Мой район', Icons.location_city_rounded),
                _searchModeChip('Межгород', Icons.route_rounded),
              ]),
              const SizedBox(height: 12),
              const Text('Сохранённые адреса', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 7),
              const ListTile(dense: true, contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.home_outlined), title: Text('Дом'), subtitle: Text('Адрес не добавлен')),
              const ListTile(dense: true, contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.work_outline), title: Text('Работа'), subtitle: Text('Адрес не добавлен')),
            ]),
        ),
      ),
    );
    controller.dispose();
  }

  Widget _searchModeChip(String label, IconData icon) => ActionChip(
    avatar: Icon(icon, size: 18, color: const Color(0xFF10243A)),
    label: Text(label),
    onPressed: () => _notice('Режим «$label» будет применён после настройки адреса'),
  );



  Set<BakeServiceType> get _selectedServices {
    const mapping = {
      'Такси': BakeServiceType.cityTaxi,
      'Минивэн': BakeServiceType.cityTaxi,
      'Межгород': BakeServiceType.intercity,
      'Посылки': BakeServiceType.parcel,
      'Курьер (Мопед)': BakeServiceType.parcel,
      'Трезвый водитель': BakeServiceType.cityTaxi,
      'Грузовой': BakeServiceType.freight,
      'Эвакуатор': BakeServiceType.towTruck,
      'Шиномонтаж': BakeServiceType.mobileTire,
    };
    return _services.map((label) => mapping[label]!).toSet();
  }

  Future<void> _setOnline(bool value) async {
    if (value && _services.isEmpty) {
      _notice('Выберите хотя бы одну услугу');
      return;
    }
    // Do not put the driver on the line until a real GPS fix is available.
    if (value) {
      final position = await _acquireDriverPosition();
      if (!mounted) return;
      if (position == null) {
        _notice('Нельзя выйти на линию без GPS. Включите геолокацию и дождитесь координат.');
        return;
      }
    }
    final repository = SupabaseBakeOrderRepository();
    setState(() => _loadingOrders = true);
    try {
      await repository.updateDriverPresence(
        isOnline: value,
        services: value ? _selectedServices : <BakeServiceType>{},
      );
      if (!mounted) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_onlinePreferenceKey, value);
      await prefs.setStringList(_servicesPreferenceKey, _services.toList());
      if (!mounted) return;
      setState(() {
        _online = value;
        if (!value) {
          _ordersTimer?.cancel();
          _orders = [];
          _activeOrder = null;
          _driverLocationTimer?.cancel();
        }
      });
      if (value) _startOrdersPolling();
      _notice(value
          ? 'Вы на линии. Статус сохранён на сервере.'
          : 'Вы отключились от линии.');
      if (value) await _refreshOrders(manageLoading: false);
    } on BakeApiException catch (error) {
      _notice('Не удалось изменить статус: ${error.message}');
    } catch (error) {
      _notice('Ошибка Supabase при изменении статуса: $error');
    } finally {
      repository.close();
      if (mounted) setState(() => _loadingOrders = false);
    }
  }

  Future<void> _refreshOrders({bool manageLoading = true}) async {
    if (_services.isEmpty) { _notice('Выберите хотя бы одну услугу'); return; }
        if (manageLoading) setState(() => _loadingOrders = true);
    final repository = SupabaseBakeOrderRepository();
    try {
      final active = await repository.getActiveDriverOrder();
      if (active != null) {
        if (mounted) {
          setState(() {
            _activeOrder = active;
            _orders = [];
          });
          final parcelWaitingForAgreement = active.isIntercityParcel &&
              (active.status == BakeOrderStatus.reserved ||
               active.status == BakeOrderStatus.accepted);
          if (!parcelWaitingForAgreement) _startDriverLocationPublishing();
          final target = active.status == BakeOrderStatus.inProgress
              ? active.destination : active.pickup;
          if (!parcelWaitingForAgreement && _driverPoint != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _buildNativeRoute(target);
            });
          }
          return;
        }
      } else {
        _driverLocationTimer?.cancel();
        final feedServices = _showIntercityOrders
            ? <BakeServiceType>{
                if (_services.contains('Межгород')) BakeServiceType.intercity,
              }
            : _selectedServices.where((service) => service != BakeServiceType.intercity).toSet();
        final orders = await repository.getAvailableOrders(services: feedServices);
        if (_showIntercityOrders) {
          orders.removeWhere((order) => order.service != BakeServiceType.intercity);
        } else {
          orders.removeWhere((order) => order.service == BakeServiceType.intercity);
        }
        if (!_showIntercityOrders && _services.contains('Минивэн') && !_services.contains('Такси')) {
          orders.removeWhere((order) => order.service == BakeServiceType.cityTaxi && order.vehicleClass != 'Минивэн');
        }
        if (!_showIntercityOrders && _services.contains('Трезвый водитель') && !_services.contains('Такси')) {
          orders.removeWhere((order) => order.service == BakeServiceType.cityTaxi && order.vehicleClass != 'Трезвый водитель');
        }
        if (!_showIntercityOrders && _services.contains('Курьер (Мопед)') && !_services.contains('Посылки')) {
          orders.removeWhere((order) => order.service == BakeServiceType.parcel && order.vehicleClass != 'Курьер (Мопед)');
        }
        if (!_showIntercityOrders && _services.contains('Посылки') && !_services.contains('Курьер (Мопед)')) {
          orders.removeWhere((order) => order.service == BakeServiceType.parcel && order.vehicleClass == 'Курьер (Мопед)');
        }
        final driverPoint = _driverPoint;
        if (driverPoint != null) {
          orders.sort((a, b) => Geolocator.distanceBetween(
            driverPoint.latitude, driverPoint.longitude,
            a.pickup.latitude, a.pickup.longitude,
          ).compareTo(Geolocator.distanceBetween(
            driverPoint.latitude, driverPoint.longitude,
            b.pickup.latitude, b.pickup.longitude,
          )));
        }
        if (mounted) {
          setState(() {
            _activeOrder = null;
            _orders = orders.where((order) => !_skippedOrderIds.contains(order.id)).toList();
          });
          final incoming = orders.where((order) =>
              !_skippedOrderIds.contains(order.id) &&
              !_notifiedOrderIds.contains(order.id)).toList();
          if (incoming.isNotEmpty) {
            final order = incoming.first;
            _notifiedOrderIds.add(order.id);
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _activeOrder == null) _showIncomingOrderPrompt(order);
            });
          }
        }
      }
    } on BakeApiException catch (e) {
      _notice('Ошибка загрузки: ' + e.message);
    } catch (_) {
      _notice('Нет связи с сервером');
    } finally {
      repository.close();
      if (manageLoading && mounted) setState(() => _loadingOrders = false);
    }
  }

  Widget _orderCard(BakeOrderRequest order) => Card(
    margin: const EdgeInsets.only(bottom: 10),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => DriverIncomingOrderPage(
          order: order,
          pickupDistance: _pickupDistance(order),
          onAccept: () => _acceptOrder(order),
        ),
      )),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(order.isIntercityParcel ? 'Межгород · Посылка' : _serviceLabel(order.service), style: const TextStyle(fontWeight: FontWeight.w900))),
            if (order.isBoosted) const Chip(label: Text('🔥 Повышенная цена', style: TextStyle(fontSize: 10))),
          ]),
          Text('${order.priceKzt} ₸', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFF16834A))),
          Text('До подачи: ${_pickupDistance(order)}', style: const TextStyle(color: Color(0xFF687386), fontWeight: FontWeight.w700)),
          Text('Откуда: ${order.pickup.address ?? 'Точка на карте'}', maxLines: 1, overflow: TextOverflow.ellipsis),
          Text('Куда: ${order.destination.address ?? 'Точка на карте'}', maxLines: 1, overflow: TextOverflow.ellipsis),
          if (order.cargoPhotoUrl != null && order.cargoPhotoUrl!.isNotEmpty) ...[
            const SizedBox(height: 8),
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(
              order.cargoPhotoUrl!, height: 112, width: double.infinity, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Text('Фото груза недоступно'),
            )),
          ],
          const SizedBox(height: 8),
          const Row(children: [Icon(Icons.open_in_new_rounded, size: 15), SizedBox(width: 5),
            Text('Открыть подробности заказа', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))]),
        ]),
      ),
    ),
  );

  String _pickupDistance(BakeOrderRequest order) {
    final point = _driverPoint;
    if (point == null) return 'геолокация недоступна';
    final meters = Geolocator.distanceBetween(point.latitude, point.longitude, order.pickup.latitude, order.pickup.longitude);
    return meters >= 1000 ? '${(meters / 1000).toStringAsFixed(1)} км' : '${meters.round()} м';
  }

  Future<void> _showIncomingOrderPrompt(BakeOrderRequest order) async {
    if (!mounted) return;
    try {
      await _nativeMap.invokeMethod('playOrderAlert');
    } catch (_) {
      SystemSound.play(SystemSoundType.alert);
    }
    final accept = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Новый заказ'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${order.priceKzt} ₸', style: const TextStyle(
              fontSize: 25, fontWeight: FontWeight.w900, color: Color(0xFF16834A))),
            const SizedBox(height: 10),
            const Text('Забрать'),
            Text(order.pickup.address ?? 'Точка на карте',
              style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            const Text('Куда ехать'),
            Text(order.destination.address ?? 'Точка на карте',
              style: const TextStyle(fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text('До подачи: ${_pickupDistance(order)}'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Пропустить'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Принять'),
          ),
        ],
      ),
    );
    try {
      await _nativeMap.invokeMethod('stopOrderAlert');
    } catch (_) {}
    if (!mounted) return;
    if (accept == true) {
      await _acceptOrder(order);
    } else {
      setState(() {
        _skippedOrderIds.add(order.id);
        _orders.removeWhere((item) => item.id == order.id);
      });
    }
  }

  Future<void> _acceptOrder(BakeOrderRequest order) async {
    try { await _nativeMap.invokeMethod('stopOrderAlert'); } catch (_) {}
    final repository = SupabaseBakeOrderRepository();
    try {
      final accepted = order.isIntercityParcel
          ? await repository.reserveIntercityOrder(orderId: order.id)
          : await repository.acceptOrder(orderId: order.id);
      if (!mounted) return;
      setState(() {
        _orders.removeWhere((item) => item.id == accepted.id);
        _activeOrder = accepted;
      });
      if (accepted.isIntercityParcel) {
        _notice('Посылка закреплена. Позвоните отправителю.');
      } else {
        _startDriverLocationPublishing();
        _notice('Заказ принят');
        final target = accepted.status == BakeOrderStatus.inProgress
            ? accepted.destination : accepted.pickup;
        await _buildNativeRoute(target);
        await openDriverNavigation(context, target);
      }
    } on BakeApiException catch (e) {
      _notice('Не удалось принять: ' + e.message);
      _refreshOrders();
    } catch (_) {
      _notice('Нет связи с сервером');
    } finally {
      repository.close();
    }
  }

  Future<void> _confirmParcelAgreement(BakeOrderRequest order) async {
    final repository = SupabaseBakeOrderRepository();
    try {
      final updated = await repository.startIntercityOrder(orderId: order.id);
      if (!mounted) return;
      setState(() => _activeOrder = updated);
      _notice('Договорились. Посылка находится в «Моих заказах».');
    } on BakeApiException catch (error) {
      _notice('Не удалось закрепить договорённость: ' + error.message);
    } catch (_) {
      _notice('Нет связи с сервером');
    } finally {
      repository.close();
    }
  }


  Future<void> _buildNativeRoute(BakeGeoPoint target) async {
    if (!target.isValid) {
      _notice('В заказе отсутствуют координаты точки назначения');
      return;
    }
    var current = _driverPoint;
    if (current == null) current = await _acquireDriverPosition();
    if (current == null) {
      _notice('Маршрут не построен: ожидаются координаты GPS');
      return;
    }
    try {
      final route = await _nativeMap.invokeMapMethod<String, dynamic>('buildNavigationRoute', {
        'startLatitude': current.latitude,
        'startLongitude': current.longitude,
        'endLatitude': target.latitude,
        'endLongitude': target.longitude,
      });
      if (route != null && mounted) {
        final distance = (route['distanceMeters'] as num?)?.round() ?? 0;
        final duration = (route['durationSeconds'] as num?)?.round() ?? 0;
        final steps = (route['steps'] as List?) ?? const [];
        final first = steps.isNotEmpty ? (steps.first as Map)['instruction']?.toString() : null;
        if (first != null && first.isNotEmpty) {
          await _nativeMap.invokeMethod('speakNavigationInstruction', {'text': first, 'language': 'ru'});
        }
        _notice('Маршрут: ${(distance / 1000).toStringAsFixed(1)} км · ${(duration / 60).round()} мин');
      }
    } on PlatformException catch (error) {
      _notice('Не удалось построить маршрут: ${error.message ?? 'ошибка карты'}');
    } catch (_) {
      _notice('Не удалось построить маршрут на карте');
    }
  }

  BakeOrderStatus? _nextStatus(BakeOrderStatus status) {
    switch (status) {
      case BakeOrderStatus.accepted:
        return BakeOrderStatus.driverArriving;
      case BakeOrderStatus.driverArriving:
        return BakeOrderStatus.arrived;
      case BakeOrderStatus.arrived:
        return BakeOrderStatus.inProgress;
      case BakeOrderStatus.inProgress:
        return BakeOrderStatus.completed;
      default:
        return null;
    }
  }

  String _serviceLabel(BakeServiceType service) {
    switch (service) {
      case BakeServiceType.cityTaxi:
        return 'Городское такси';
      case BakeServiceType.intercity:
        return 'Межгород';
      case BakeServiceType.parcel:
        return 'Доставка посылки';
      case BakeServiceType.freight:
        return 'Грузовой';
      case BakeServiceType.towTruck:
        return 'Эвакуатор';
      case BakeServiceType.mobileTire:
        return 'Выездной шиномонтаж';
    }
  }

  String _statusLabel(BakeOrderStatus status) {
    switch (status) {
      case BakeOrderStatus.reserved: return 'Ожидает договорённости';
      case BakeOrderStatus.accepted: return 'Заказ принят';
      case BakeOrderStatus.driverArriving: return 'Водитель едет к пассажиру';
      case BakeOrderStatus.arrived: return 'Водитель на месте';
      case BakeOrderStatus.inProgress: return 'Поездка началась';
      case BakeOrderStatus.completed: return 'Поездка завершена';
      default: return status.name;
    }
  }

  Widget _activeOrderCard(BakeOrderRequest order) {
    final next = order.isIntercityParcel && order.status == BakeOrderStatus.accepted
        ? BakeOrderStatus.arrived
        : _nextStatus(order.status);
    return Card(
      color: const Color(0xFFEAF5F1),
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('МОЙ ЗАКАЗ', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF16834A))),
          const SizedBox(height: 6),
          Text(order.isIntercityParcel ? 'Межгород · Посылка' : _serviceLabel(order.service),
              style: const TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF10243A))),
          const SizedBox(height: 4),
          Text(_statusLabel(order.status), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          Text('Откуда: ' + (order.pickup.address ?? 'Точка на карте')),
          Text('Куда: ' + (order.destination.address ?? 'Точка на карте')),
          if (order.vehicleClass != null) Text('Класс: ' + order.vehicleClass!),
          if (order.note != null && order.note!.trim().isNotEmpty)
            Text((order.isIntercityParcel ? 'Данные посылки: ' : 'Комментарий: ') + order.note!,
                style: const TextStyle(color: Color(0xFF687386))),
          if (order.cargoPhotoUrl != null && order.cargoPhotoUrl!.isNotEmpty) ...[
            const SizedBox(height: 8),
            ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(
              order.cargoPhotoUrl!, height: 160, width: double.infinity, fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Text('Фото груза недоступно'),
            )),
          ],
          const SizedBox(height: 12),
          if (!order.isIntercityParcel ||
              order.status == BakeOrderStatus.accepted ||
              order.status == BakeOrderStatus.inProgress)
            SizedBox(
              width: double.infinity,
              height: 54,
              child: FilledButton.icon(
                onPressed: () => _buildNativeRoute(
                  order.status == BakeOrderStatus.inProgress
                      ? order.destination
                      : order.pickup,
                ),
                icon: const Icon(Icons.navigation_rounded, size: 23),
                label: const Text('Навигатор', style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w900)),
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFFD400),
                  foregroundColor: const Color(0xFF10243A),
                  shape: const StadiumBorder(),
                  elevation: 0,
                ),
              ),
            ),
          if (order.isIntercityParcel && order.status == BakeOrderStatus.reserved) ...[
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: FilledButton(
              onPressed: () => _confirmParcelAgreement(order),
              child: const Text('Договорились'),
            )),
          ],
          if (_canCancelDriverOrder(order)) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _cancelDriverOrder(order),
                icon: const Icon(Icons.cancel_outlined),
                label: const Text('Отменить заказ'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB3261E),
                  side: const BorderSide(color: Color(0xFFB3261E)),
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
          ],
          if (next != null) ...[
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: FilledButton(
              onPressed: () => _advanceOrder(order, next),
              child: Text(order.isIntercityParcel
                  ? next == BakeOrderStatus.arrived ? 'Посылку забрал'
                    : next == BakeOrderStatus.inProgress ? 'Начать доставку'
                    : 'Завершить доставку'
                  : next == BakeOrderStatus.driverArriving ? 'Я выехал к пассажиру'
                    : next == BakeOrderStatus.inProgress ? 'Начать поездку'
                    : 'Завершить поездку'),
            )),
          ],
        ]),
      ),
    );
  }

  bool _canCancelDriverOrder(BakeOrderRequest order) {
    if (order.isIntercityParcel) {
      return order.status == BakeOrderStatus.reserved;
    }
    if (order.service == BakeServiceType.intercity &&
        order.status == BakeOrderStatus.reserved) return true;
    return order.status == BakeOrderStatus.accepted ||
        order.status == BakeOrderStatus.driverArriving ||
        order.status == BakeOrderStatus.arrived;
  }

  Future<void> _cancelDriverOrder(BakeOrderRequest order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Отменить заказ?'),
        content: const Text(
          'Заказ вернётся в общую ленту, и его сможет принять другой водитель.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Назад'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB3261E)),
            child: const Text('Отменить заказ'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final repository = SupabaseBakeOrderRepository();
    try {
      final updated = await repository.cancelDriverOrder(
        orderId: order.id,
        intercityReservation: order.service == BakeServiceType.intercity &&
            order.status == BakeOrderStatus.reserved,
      );
      if (!mounted) return;
      setState(() {
        _activeOrder = null;
        _orders.removeWhere((item) => item.id == order.id);
      });
      _driverLocationTimer?.cancel();
      _notice('Заказ возвращён в общую ленту');
      if (_online) await _refreshOrders();
    } on BakeApiException catch (error) {
      _notice('Не удалось отменить заказ: ${error.message}');
    } catch (_) {
      _notice('Нет связи с сервером. Заказ не отменён.');
    } finally {
      repository.close();
    }
  }

  Future<void> _advanceOrder(BakeOrderRequest order, BakeOrderStatus status) async {
    final repository = SupabaseBakeOrderRepository();
    try {
      final updated = await repository.updateOrderStatus(orderId: order.id, status: status);
      if (!mounted) return;
      setState(() {
        _activeOrder = updated.status == BakeOrderStatus.completed ? null : updated;
      });
      if (updated.status == BakeOrderStatus.completed || updated.status == BakeOrderStatus.cancelled) {
        _driverLocationTimer?.cancel();
      } else {
        _startDriverLocationPublishing();
      }
      _notice(updated.status == BakeOrderStatus.completed ? 'Заказ завершён' : _statusLabel(updated.status));
      if (updated.status == BakeOrderStatus.inProgress) {
        await _buildNativeRoute(updated.destination);
        await openDriverNavigation(context, updated.destination);
      }
      if (_online && updated.status == BakeOrderStatus.completed) _refreshOrders();
    } on BakeApiException catch (e) {
      _notice('Не удалось обновить статус: ' + e.message);
    } catch (_) {
      _notice('Нет связи с сервером');
    } finally {
      repository.close();
    }
  }

  Widget _serviceChip(String label, IconData icon) {
    final selected = _services.contains(label);
    return FilterChip(
      selected: selected,
      showCheckmark: false,
      avatar: Icon(icon, size: 18, color: selected ? const Color(0xFF10243A) : const Color(0xFF687386)),
      label: Text(label),
      onSelected: (value) {
        setState(() {
          if (value) {
            _services.add(label);
          } else {
            _services.remove(label);
          }
        });
        if (_online) {
          if (_services.isEmpty) {
            _setOnline(false);
            _notice('Выберите хотя бы одну услугу — вы отключены от линии');
          } else {
            _setOnline(true);
          }
        }
      },
      selectedColor: const Color(0xFFE8D5AC),
      side: BorderSide(color: selected ? const Color(0xFFD6A84F) : const Color(0xFFE1E6EC)),
    );
  }
}


class DriverAppShell extends StatefulWidget {
  const DriverAppShell({super.key});
  @override
  State<DriverAppShell> createState() => _DriverAppShellState();
}

class _DriverAppShellState extends State<DriverAppShell> {
  int _tab = 0;

  List<Widget> _pages() => const [
        DriverMapPage(),
        ScheduledDeliveryDriverPage(),
        DriverSectionPage(
          title: 'Межгород',
          subtitle: 'Заказы между городами будут отображаться здесь',
          icon: Icons.route_rounded,
          detail: 'Включите приём заказов и выберите тариф «Межгород» в настройках поиска.',
        ),
        DriverSectionPage(
          title: 'Деньги',
          subtitle: 'Заработок и выплаты',
          icon: Icons.account_balance_wallet_rounded,
          detail: 'Здесь будет история заработка за смены и информация о выплатах.',
        ),
        DriverSectionPage(
          title: 'Чаты',
          subtitle: 'Сообщения',
          icon: Icons.chat_bubble_rounded,
          detail: 'Новые сообщения по заказам будут появляться здесь.',
        ),
        DriverProfilePage(),
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(index: _tab, children: _pages()),
    bottomNavigationBar: NavigationBar(
      height: 68,
      selectedIndex: _tab,
      onDestinationSelected: (index) => setState(() => _tab = index),
      destinations: const [
        NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Заказы'),
        NavigationDestination(icon: Icon(Icons.calendar_month_outlined), selectedIcon: Icon(Icons.calendar_month), label: 'Плановые'),
        NavigationDestination(icon: Icon(Icons.route_outlined), selectedIcon: Icon(Icons.route_rounded), label: 'Межгород'),
        NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'Баланс'),
        NavigationDestination(icon: Icon(Icons.chat_bubble_outline_rounded), selectedIcon: Icon(Icons.chat_bubble_rounded), label: 'Чаты'),
        NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Профиль'),
      ],
    ),
  );
}

class DriverSectionPage extends StatelessWidget {
  const DriverSectionPage({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.detail,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final String detail;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF5F6F8),
    appBar: AppBar(
      title: Text(title),
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF10243A),
      elevation: 0,
    ),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: const Color(0xFFB58A16)),
              const SizedBox(height: 16),
              Text(title, style: const TextStyle(
                fontSize: 22, fontWeight: FontWeight.w900,
                color: Color(0xFF10243A))),
              const SizedBox(height: 8),
              Text(subtitle, textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15,
                  fontWeight: FontWeight.w700, color: Color(0xFF344252))),
              const SizedBox(height: 10),
              Text(detail, textAlign: TextAlign.center,
                style: const TextStyle(color: Color(0xFF687386), height: 1.4)),
            ],
          ),
        ),
      ),
    ),
  );
}

class DriverIncomingOrderPage extends StatefulWidget {
  const DriverIncomingOrderPage({super.key, required this.order, required this.pickupDistance, required this.onAccept});
  final BakeOrderRequest order;
  final String pickupDistance;
  final Future<void> Function() onAccept;
  @override
  State<DriverIncomingOrderPage> createState() => _DriverIncomingOrderPageState();
}

class _DriverIncomingOrderPageState extends State<DriverIncomingOrderPage> {
  int _seconds = 30;
  Timer? _timer;
  bool _accepting = false;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      if (_seconds <= 1) { timer.cancel(); setState(() => _seconds = 0); }
      else { setState(() => _seconds--); }
    });
  }
  @override
  void dispose() { _timer?.cancel(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(backgroundColor: const Color(0xFF0B1D4D), foregroundColor: Colors.white,
        title: const Text('Новый заказ', style: TextStyle(fontWeight: FontWeight.w900))),
      body: SafeArea(child: ListView(padding: const EdgeInsets.all(16), children: [
        Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: const Color(0xFF0B1D4D), borderRadius: BorderRadius.circular(18)),
          child: Row(children: [
            const Icon(Icons.timer_outlined, color: Color(0xFFFFD400), size: 30),
            const SizedBox(width: 12),
            const Expanded(child: Text('Время на решение', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
            Text('00:${_seconds.toString().padLeft(2,'0')}', style: const TextStyle(color: Color(0xFFFFD400), fontSize: 24, fontWeight: FontWeight.w900)),
          ])),
        const SizedBox(height: 14),
        _pointCard('Забрать', order.pickup.address ?? 'Точка на карте', Icons.trip_origin_rounded, const Color(0xFF16834A)),
        const SizedBox(height: 9),
        _pointCard('Доставить', order.destination.address ?? 'Точка на карте', Icons.location_on_rounded, const Color(0xFFC62828)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(child: _info('До подачи', widget.pickupDistance, Icons.near_me_rounded)),
          const SizedBox(width: 8),
          Expanded(child: _info('Услуга', order.isIntercityParcel ? 'Посылка' : order.service.name, Icons.local_taxi_rounded)),
        ]),
        const SizedBox(height: 14),
        Container(padding: const EdgeInsets.all(18), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Стоимость заказа', style: TextStyle(color: Color(0xFF687386), fontWeight: FontWeight.w700)),
            Text('${order.priceKzt} ₸', style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Color(0xFF10243A))),
            const Divider(height: 22),
            const Text('Сумма водителю', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text(
              'Будет рассчитана по тарифу владельца после подключения сервера',
              style: TextStyle(fontSize: 13, color: Color(0xFF687386)),
            ),
            const SizedBox(height: 4),
            const Text(
              'Комиссия определяется настройками владельца',
              style: TextStyle(fontSize: 11, color: Color(0xFF687386)),
            ),
          ])),
        if (order.note != null && order.note!.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(color: Colors.white, child: Padding(padding: const EdgeInsets.all(14), child: Text('Комментарий: ${order.note}'))),
        ],
      ])),
      bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 12), child: Row(children: [
        Expanded(child: OutlinedButton(
          onPressed: () => Navigator.pop(context),
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52), foregroundColor: const Color(0xFF10243A)),
          child: const Text('Отказаться', style: TextStyle(fontWeight: FontWeight.w900)))),
        const SizedBox(width: 10),
        Expanded(child: FilledButton(
          onPressed: _accepting || _seconds == 0 ? null : () async {
            setState(() => _accepting = true);
            await widget.onAccept();
            if (mounted) Navigator.pop(context);
          },
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFFD400), foregroundColor: const Color(0xFF10243A), minimumSize: const Size.fromHeight(52)),
          child: Text(_accepting ? 'Принимаем…' : 'Принять', style: const TextStyle(fontWeight: FontWeight.w900)))),
      ]))),
    );
  }
  Widget _pointCard(String title, String address, IconData icon, Color color) => Card(color: Colors.white, elevation: 0,
    child: ListTile(leading: Icon(icon, color: color, size: 28), title: Text(title, style: const TextStyle(fontSize: 11, color: Color(0xFF687386))),
      subtitle: Text(address, style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF10243A)))));
  Widget _info(String title, String value, IconData icon) => Container(padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(15)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, color: const Color(0xFFB58A16)), const SizedBox(height: 5),
      Text(title, style: const TextStyle(fontSize: 11, color: Color(0xFF687386))),
      Text(value, style: const TextStyle(fontWeight: FontWeight.w900)),
    ]));
}

