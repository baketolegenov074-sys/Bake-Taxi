// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:bake_shared/bake_shared.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';

import 'passenger_app_settings.dart';
import 'passenger_chat_page.dart';
import 'passenger_home_page.dart';
import 'passenger_phone_verification.dart';
import 'widgets/bake_taxi_splash.dart';
import 'admin_notices_gate.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializePassengerAppSettings();
  await initializeBakeSupabase(createAnonymousSession: true);
  runApp(const BakePassengerApp());
}

class BakePassengerApp extends StatelessWidget {
  const BakePassengerApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Locale>(
        valueListenable: passengerAppLocale,
        builder: (context, locale, _) => MaterialApp(
          title: 'Bake Taxi',
          locale: locale,
          supportedLocales: const [Locale('ru'), Locale('kk')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          debugShowCheckedModeBanner: false,
          theme: BakeTheme.light(),
          home: AdminNoticesGate(child: BakeTaxiSplash(
            gifAsset: 'assets/bake_intro.gif',
            subtitle: locale.languageCode == 'kk' ? 'Шымкенттегі сенімді жолыңыз' : 'Ваш надёжный путь по Шымкенту',
            child: PassengerMapPage(),
          )),
        ),
      );
}


bool _isAdministrativeDistrictName(String value) {
  final normalized = _cleanDisplayAddressPart(value).toLowerCase();
  return RegExp(
    r'^(абайский|аль-фарабийский|енбекшинский|каратауский|туранский) район$',
  ).hasMatch(normalized);
}

String _formatAreaName(String value) {
  final area = _cleanDisplayAddressPart(value);
  if (area.isEmpty || _isAdministrativeDistrictName(area)) return '';
  final lower = area.toLowerCase();
  if (RegExp(r'\b(ауданы|район|мкр\.?|микрорайон|жилмассив)\b', caseSensitive: false).hasMatch(lower) ||
      lower.startsWith('массив')) {
    return area;
  }
  return 'мкр. $area';
}

({String title, String subtitle}) _formatAddressParts({
  String street = '',
  String house = '',
  String area = '',
  String objectName = '',
  String city = 'Шымкент',
}) {
  var rawRoad = _cleanDisplayAddressPart(street);
  rawRoad = rawRoad.replaceFirst(RegExp(r'^(?:улица\s+)+', caseSensitive: false), 'улица ');
  if (RegExp(r'^улица\s+(?:проспект|пр\.?|пр-т|мкр\.?)\b', caseSensitive: false).hasMatch(rawRoad)) {
    rawRoad = rawRoad.replaceFirst(RegExp(r'^улица\s+', caseSensitive: false), '');
  }
  final road = rawRoad.isEmpty ||
          RegExp(r'^(улица|ул\.?|проспект|пр\.?|пр-т|мкр\.?|шоссе|переулок|пер\.?|бульвар|проезд|набережная|көшесі)\b',
              caseSensitive: false).hasMatch(rawRoad)
      ? rawRoad
      : 'улица $rawRoad';
  final number = house.trim();
  final district = _cleanDisplayAddressPart(area);
  final poi = _cleanDisplayAddressPart(objectName);
  final cleanedCity = _cleanDisplayAddressPart(city);
  final cityName = cleanedCity.isEmpty ? 'Шымкент' : cleanedCity;

  String title;
  if (road.isNotEmpty && number.isNotEmpty) {
    title = '$road, $number';
  } else if (road.isNotEmpty) {
    title = poi.isNotEmpty && poi != road ? poi : road;
  } else if (district.isNotEmpty &&
      _formatAreaName(district).isNotEmpty && number.isNotEmpty) {
    title = _formatAreaName(district) + ', ' + number;
  } else if (poi.isNotEmpty && poi != district &&
      !_isAdministrativeDistrictName(poi)) {
    title = poi;
  } else if (district.isNotEmpty && _formatAreaName(district).isNotEmpty) {
    title = _formatAreaName(district);
  } else if (number.isNotEmpty) {
    title = 'дом $number';
  } else {
    title = 'Точка на карте';
  }

  final formattedArea = district.isEmpty ? '' : _formatAreaName(district);
  final subtitle = [
    if (formattedArea.isNotEmpty) formattedArea,
    if (cityName.isNotEmpty && cityName != formattedArea) cityName,
  ].join(', ');
  return (title: title, subtitle: subtitle.isEmpty ? 'Шымкент' : subtitle);
}

({String title, String subtitle}) _formatNominatimAddress(
    Map<String, dynamic> data) {
  final address = data['address'] is Map<String, dynamic>
      ? data['address'] as Map<String, dynamic>
      : <String, dynamic>{};

  String firstValue(List<String> keys) {
    for (final key in keys) {
      final value = _cleanDisplayAddressPart(address[key]?.toString() ?? '');
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  final street = firstValue([
    'road', 'pedestrian', 'living_street', 'service', 'unclassified',
    'tertiary', 'secondary', 'primary', 'residential', 'street',
  ]);
  var area = '';
  for (final key in [
    'suburb', 'neighbourhood', 'quarter', 'residential',
    'city_district', 'village',
  ]) {
    final candidate = _cleanDisplayAddressPart(address[key]?.toString() ?? '');
    if (candidate.isNotEmpty && !_isAdministrativeDistrictName(candidate)) {
      area = candidate;
      break;
    }
  }
  final city = firstValue(['city', 'town', 'municipality']);
  return _formatAddressParts(
    street: street,
    house: address['house_number']?.toString() ?? '',
    area: area,
    objectName: data['name']?.toString() ?? '',
    city: city.isEmpty ? 'Шымкент' : city,
  );
}
double _distanceMetersBetween(LatLng a, LatLng b) {
  const earthRadiusMeters = 6371000.0;
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLon = (b.longitude - a.longitude) * math.pi / 180;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) * math.cos(lat2) *
          math.sin(dLon / 2) * math.sin(dLon / 2);
  return earthRadiusMeters * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
}

String _formatReverseAddress(String title, String area) {
  final cleanTitle = _cleanDisplayAddressPart(title);
  final formattedArea = _formatAreaName(area);
  if (formattedArea.isEmpty) return cleanTitle;
  if (cleanTitle.isEmpty || cleanTitle == 'Точка на карте') return formattedArea;
  return '$cleanTitle\n$formattedArea, Шымкент';
}

Future<String?> _findNearbyOverpassStreet(LatLng point) async {
  final lat = point.latitude.toStringAsFixed(7);
  final lon = point.longitude.toStringAsFixed(7);
  final query = '''
[out:json][timeout:5];
(
  way(around:70,$lat,$lon)["highway"]["name"];
  node(around:45,$lat,$lon)["addr:housenumber"];
  way(around:45,$lat,$lon)["addr:housenumber"];
);
out center tags;
''';
  try {
    final response = await http.post(
      Uri.parse('https://overpass-api.de/api/interpreter'),
      headers: const {
        'User-Agent': 'BakeTaxiPassenger/1.0',
        'Accept': 'application/json',
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      },
      body: {'data': query},
    ).timeout(const Duration(seconds: 7));
    if (response.statusCode != 200) return null;
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final elements = payload['elements'] as List<dynamic>? ?? const [];
    var nearestRoad = '';
    var nearestRoadDistance = double.infinity;
    String nearestHouse = '';
    var nearestHouseDistance = double.infinity;

    for (final raw in elements) {
      if (raw is! Map<String, dynamic>) continue;
      final tags = raw['tags'] as Map<String, dynamic>? ?? const {};
      final type = raw['type']?.toString();
      double? elementLat;
      double? elementLon;
      if (type == 'node') {
        elementLat = (raw['lat'] as num?)?.toDouble();
        elementLon = (raw['lon'] as num?)?.toDouble();
      } else {
        final center = raw['center'] as Map<String, dynamic>? ?? const {};
        elementLat = (center['lat'] as num?)?.toDouble();
        elementLon = (center['lon'] as num?)?.toDouble();
      }
      if (elementLat == null || elementLon == null) continue;
      final distance = _distanceMetersBetween(
        point, LatLng(elementLat, elementLon),
      );
      final roadName = tags['name']?.toString().trim() ?? '';
      if (tags.containsKey('highway') && roadName.isNotEmpty &&
          distance <= 70 && distance < nearestRoadDistance) {
        nearestRoad = roadName;
        nearestRoadDistance = distance;
      }
      final house = tags['addr:housenumber']?.toString().trim() ?? '';
      if (house.isNotEmpty && distance <= 35 &&
          distance < nearestHouseDistance) {
        nearestHouse = house;
        nearestHouseDistance = distance;
      }
    }
    if (nearestRoad.isEmpty) return null;
    return nearestHouse.isEmpty
        ? nearestRoad
        : '$nearestRoad, $nearestHouse';
  } catch (error) {
    debugPrint('Overpass reverse geocode failed: $error');
    return null;
  }
}


String _shortNominatimAddress(Map<String, dynamic> data) =>
    _formatNominatimAddress(data).title;

class PlaceResult {
  const PlaceResult(this.title, this.point, {this.subtitle = ''});
  final String title;
  final LatLng point;
  final String subtitle;
}

// Verified fixed Shymkent POIs. Remaining user-entered names are resolved by Nominatim.
const _shymkentLandmarks = <({List<String> aliases, String title, LatLng point, String subtitle})>[
  (aliases: ['аэропорт', 'аэропорт шымкент', 'аэровокзал', 'shymkent airport'], title: 'Аэропорт Шымкент', point: LatLng(42.36505, 69.47549), subtitle: 'Международный аэропорт'),
  (aliases: ['жд вокзал', 'ж д вокзал', 'железнодорожный вокзал', 'вокзал шымкент'], title: 'Железнодорожный вокзал', point: LatLng(42.29871, 69.61030), subtitle: 'Ж/д станция Шымкент'),
  (aliases: ['мега', 'мега планет', 'mega planet', 'мега центр'], title: 'Mega Planet', point: LatLng(42.31940, 69.59599), subtitle: 'ТРЦ, проспект Тауке хана'),
  (aliases: ['нурсат', 'нурсәт', 'нурсат микрорайон', 'микрорайон нурсат'], title: 'Микрорайон Нурсат', point: LatLng(42.361726, 69.628786), subtitle: 'Шымкент'),
  (aliases: ['шымкент сити', 'shymkent city', 'шымсити'], title: 'Шымкент Сити', point: LatLng(42.40136, 69.62316), subtitle: 'Микрорайон Шымкент Сити'),
  (aliases: ['фиркан', 'firkan', 'фиркан city'], title: 'Фиркан city', point: LatLng(42.30462, 69.64740), subtitle: 'Торговый центр'),
  (aliases: ['шымкент', 'центр шымкента', 'центр города'], title: 'Шымкент', point: LatLng(42.31470, 69.58830), subtitle: 'Центр города'),
  (aliases: ['shymkent plaza', 'шимкент плаза', 'шымкент плаза', 'плаза'], title: 'Shymkent Plaza', point: LatLng(42.31460, 69.58793), subtitle: 'Площадь Аль-Фараби, 3/1'),
  (aliases: ['rahima plaza', 'рахима плаза', 'рахима'], title: 'Rahima Plaza', point: LatLng(42.35568, 69.63716), subtitle: 'Микрорайон Нурсат, 7/1'),
  (aliases: ['hyper house', 'хайпер хаус', 'гипер хаус', 'hyperhouse'], title: 'Hyper House', point: LatLng(42.34532, 69.61406), subtitle: 'Улица М. Дулати, 200А'),
  (aliases: ['автовокзал самал', 'автовокзал-самал', 'самал автовокзал'], title: 'Автовокзал Самал', point: LatLng(42.34888, 69.56810), subtitle: 'Шымкент'),
  (aliases: ['автоцон', 'авто цон', 'спеццон', 'спец цон', 'специализированный цон'], title: 'АвтоЦОН (СпецЦОН)', point: LatLng(42.41516, 69.55295), subtitle: 'Микрорайон Достык, 2343/1'),
  (aliases: ['верхний рынок', 'верхний базар', 'жоғарғы базар'], title: 'Верхний рынок', point: LatLng(42.31063, 69.60502), subtitle: 'Улица Жумабек Ташенова, 3/2'),
  (aliases: ['рынок алаш', 'алаш', 'alash'], title: 'Рынок Алаш', point: LatLng(42.35538, 69.53070), subtitle: 'Темирлановское шоссе, 198/7'),
  (aliases: ['рынок автонур', 'автонур', 'авто нур'], title: 'Рынок Автонур', point: LatLng(42.32866, 69.56737), subtitle: 'Темирлановское шоссе, 62/7'),
  (aliases: ['дендропарк', 'дендропарк шымкент', 'парк аскарова'], title: 'Дендропарк', point: LatLng(42.36861, 69.62309), subtitle: 'Проспект Байдибек би, 101'),
  (aliases: ['озеро тулпар', 'тулпар', 'тулпар коли'], title: 'Озеро Тулпар', point: LatLng(42.37987, 69.62694), subtitle: 'Шымкент'),
  (aliases: ['областная клиническая больница', 'обл больница', 'областная больница', 'окб'], title: 'Областная клиническая больница', point: LatLng(42.30882, 69.60628), subtitle: 'Улица Майлы Кожа, 4'),
];

bool _isKazakhstanPhotonProperties(Map<String, dynamic> properties) {
  final rawCode = properties['countrycode'] ?? properties['country_code'];
  final code = rawCode?.toString().toLowerCase().trim();
  if (code != null && code.isNotEmpty) return code == 'kz';
  final country = properties['country']?.toString().toLowerCase().trim();
  return country == 'казахстан' || country == 'kazakhstan';
}

class RouteAddressSelection {
  const RouteAddressSelection({required this.destination, required this.place});
  final bool destination;
  final PlaceResult place;
}

String _cleanRouteAddressPart(String value) => value
    .replaceAll(
      RegExp(
        r'\s*,?\s*(Каратауский район|Абайский район|Енбекшинский район|Аль-Фарабийский район|Туранский район|Шымкент|Казахстан)\s*',
        caseSensitive: false,
      ),
      ' ',
    )
    .replaceAll(RegExp(r'\s*,\s*'), ', ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'^,|,$'), '')
    .trim();

String _cleanDisplayAddressPart(String value) => value
    .replaceAll(
      RegExp(
        r'\s*,?\s*(Туркестанская область|Казахстан|город Шымкент|Шымкент)\s*',
        caseSensitive: false,
      ),
      ' ',
    )
    .replaceAll(RegExp(r'\b\d{6}\b'), '')
    .replaceAll(RegExp(r'\s*,\s*'), ', ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .replaceAll(RegExp(r'^,|,$'), '')
    .trim();

class PassengerMapPage extends StatefulWidget {
  const PassengerMapPage({
    super.key,
    this.initialService = BakeServiceType.cityTaxi,
    this.initialDestination,
    this.initialNote,
    this.openCategoryWindow = false,
    this.initialClass,
  });

  final BakeServiceType initialService;
  final String? initialDestination;
  final String? initialNote;
  final bool openCategoryWindow;
  final String? initialClass;

  @override
  State<PassengerMapPage> createState() => _PassengerMapPageState();
}

class _PassengerMapPageState extends State<PassengerMapPage> with WidgetsBindingObserver, TickerProviderStateMixin {
  static const _shymkent = LatLng(42.3417, 69.5901);
  static const _passengerAppVersion = '1.0.0';

  final MapController _map = MapController();
  final TextEditingController _from = TextEditingController();
  final TextEditingController _to = TextEditingController();
  final TextEditingController _stop = TextEditingController();
  final TextEditingController _note = TextEditingController();
  final TextEditingController _cargoWeight = TextEditingController();
  final TextEditingController _cargoVolume = TextEditingController();
  XFile? _cargoPhoto;
  String? _cargoPhotoUrl;

  LatLng? _fromPoint;
  LatLng? _toPoint;
  LatLng? _stopPoint;
  List<LatLng> _route = const [];

  late BakeServiceType _service;
  String _vehicleClass = 'Эконом';
  Set<String> _enabledTariffClasses = {'Эконом','Комфорт','Комфорт+'};
  static const List<String> _taxiTariffOrder = ['Эконом','Комфорт','Комфорт+','Минивэн','Трезвый водитель'];
  Map<String,Map<String,dynamic>> _tariffConfig = {};
  List<Map<String, dynamic>> _trafficSegments = const [];
  Timer? _trafficRefreshTimer;
  bool _versionCheckStarted = false;

  List<String> get _orderedTaxiTariffs => _taxiTariffOrder;
  bool _isTariffEnabled(String title) {
    final row = _tariffConfig[title];
    return row != null && (row['is_active'] ?? row['is_enabled']) == true;
  }
  List<String> get _visibleTariffs {
    switch (_service) {
      case BakeServiceType.cityTaxi:
        return _orderedTaxiTariffs;
      case BakeServiceType.freight:
        return const ['Малый груз', 'Средний груз', 'Большой груз'];
      case BakeServiceType.towTruck:
      case BakeServiceType.mobileTire:
        return const ['Эвакуатор', 'Шиномонтаж'];
      case BakeServiceType.parcel:
        return const ['Курьер (Мопед)', 'Доставка (Авто)', 'Грузовой'];
      case BakeServiceType.intercity:
        return const ['Межгород'];
    }
  }


  double _surgeMultiplier = 1.0;
  String _payment = 'cash';
  Set<String> _enabledPaymentMethods = {'cash', 'card', 'transfer'};
  bool _addStop = false;
  bool _searching = false;
  bool _locating = false;
  bool _sending = false;
  String _distance = '';
  String _duration = '';
  double _routeDistanceMeters = 0;
  double? _driverToPickupKm;
  int? _driverToPickupMinutes;
  double? _activeTripKm;
  int? _activeTripMinutes;
  DateTime? _lastDriverPickupEstimateAt;
  String? _lastDriverPickupEstimateKey;
  BakeOrderRequest? _activeOrder;
  Timer? _orderRefreshTimer;
  Timer? _arrivalCountdownTimer;
  Timer? _arrivalBannerTimer;
  int _arrivalSecondsRemaining = 180;
  bool _arrivalBannerVisible = false;
  late final AnimationController _driverMarkerController;
  LatLng? _driverMarkerFrom;
  LatLng? _driverMarkerTo;
  double _driverBearingFrom = 0;
  double _driverBearingTo = 0;
  bool _cancellingOrder = false;
  bool _refreshingActiveOrder = false;
  String? _orderActionMessage;
  StreamSubscription<Position>? _locationSubscription;
  LatLng? _passengerLocation;
  bool _locationPermissionReady = false;
  bool _hasCenteredOnLocation = false;
  int _routeRequestId = 0;
  int _tripResetGeneration = 0;
  Timer? _onlineDriversTimer;
  Timer? _tariffRefreshTimer;
  List<Map<String, dynamic>> _onlineDrivers = const [];
  Map<String, dynamic>? _activeDriverDetails;
  String? _driverDetailsOrderId;
  bool _loadingDriverDetails = false;
  StreamSubscription<List<Map<String, dynamic>>>? _orderChatSubscription;
  Timer? _chatBannerTimer;
  String? _chatOrderId;
  String? _chatWatchStartingOrderId;
  String? _chatBannerMessage;
  DateTime? _chatLastReadAt;
  final Set<String> _chatKnownMessageIds = <String>{};
  int _unreadDriverMessages = 0;
  bool _isOrderChatOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _driverMarkerController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..addListener(() {
        if (mounted) setState(() {});
      });
    _service = widget.initialService;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadEnabledTariffs();
      _loadPaymentMethods();
      _checkPassengerAppVersion();
      _loadTrafficSegments();
      _trafficRefreshTimer ??= Timer.periodic(const Duration(seconds: 60), (_) => _loadTrafficSegments());
      _tariffRefreshTimer ??= Timer.periodic(const Duration(minutes: 1), (_) => _loadEnabledTariffs());
      _loadActiveOrder();
      _startLocationTracking();
      _startOnlineDriversRefresh();
    });
    _vehicleClass = widget.initialClass ?? 'Эконом';
    if (widget.initialDestination?.trim().isNotEmpty ?? false) {
      _to.text = widget.initialDestination!.trim();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _searchDestination();
      });
    }
    if (widget.initialNote?.trim().isNotEmpty ?? false) {
      _note.text = widget.initialNote!.trim();
    }
    if (widget.openCategoryWindow && _service != BakeServiceType.cityTaxi) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openServicePicker(_service);
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _from.dispose();
    _to.dispose();
    _stop.dispose();
    _note.dispose();
    _cargoWeight.dispose();
    _cargoVolume.dispose();
    _orderRefreshTimer?.cancel();
    _arrivalCountdownTimer?.cancel();
    _arrivalBannerTimer?.cancel();
    _onlineDriversTimer?.cancel();
    _tariffRefreshTimer?.cancel();
    _trafficRefreshTimer?.cancel();
    _orderChatSubscription?.cancel();
    _chatBannerTimer?.cancel();
    _driverMarkerController.dispose();
    _locationSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadPaymentMethods() async {
    try {
      final row = await Supabase.instance.client
          .from('taxi_payment_config')
          .select()
          .eq('config_id', true)
          .maybeSingle();
      if (row == null || !mounted) return;
      final enabled = <String>{
        if (row['cash_enabled'] == true) 'cash',
        if (row['card_enabled'] == true) 'card',
        if (row['transfer_enabled'] == true) 'transfer',
      };
      setState(() {
        _enabledPaymentMethods = enabled;
        if (!enabled.contains(_payment) && enabled.isNotEmpty) {
          _payment = enabled.first;
        }
      });
    } catch (error) {
      debugPrint('Passenger payment methods load failed: $error');
    }
  }

  String _paymentTitle(String method) => switch (method) {
    'card' => 'Карта',
    'transfer' => 'Перевод',
    _ => 'Наличные',
  };

  Future<void> _choosePaymentMethod() async {
    if (_enabledPaymentMethods.isEmpty) {
      _message('Способы оплаты временно недоступны');
      return;
    }
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Способ оплаты', style: TextStyle(fontWeight: FontWeight.w900))),
            for (final method in const ['cash', 'card', 'transfer'])
              if (_enabledPaymentMethods.contains(method))
                ListTile(
                  leading: Icon(method == 'cash' ? Icons.payments_outlined : method == 'card' ? Icons.credit_card_rounded : Icons.account_balance_outlined),
                  title: Text(_paymentTitle(method)),
                  trailing: _payment == method ? const Icon(Icons.check_circle, color: Colors.green) : null,
                  onTap: () => Navigator.pop(sheetContext, method),
                ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (selected != null && mounted) setState(() => _payment = selected);
  }

  Future<void> _checkPassengerAppVersion() async {
    if (_versionCheckStarted) return;
    _versionCheckStarted = true;
    try {
      final raw = await Supabase.instance.client.rpc('taxi_public_app_settings');
      final settings = Map<String, dynamic>.from(raw as Map);
      final minimum = (settings['client_min_version'] ?? '').toString().trim();
      final updateUrl = (settings['client_update_url'] ?? '').toString().trim();
      final forceUpdate = settings['client_force_update'] == true;
      if (minimum.isEmpty || updateUrl.isEmpty ||
          _compareAppVersions(_passengerAppVersion, minimum) >= 0 || !mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: !forceUpdate,
        builder: (dialogContext) => PopScope(
          canPop: !forceUpdate,
          child: AlertDialog(
            title: const Text('Доступна новая версия Bake Taxi'),
            actions: [
              if (!forceUpdate)
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Позже'),
                ),
              FilledButton(
                onPressed: () async {
                  final uri = Uri.tryParse(updateUrl);
                  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http')) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
                child: const Text('Обновить сейчас'),
              ),
            ],
          ),
        ),
      );
    } catch (error) {
      debugPrint('Passenger app version check failed: $error');
    }
  }

  int _compareAppVersions(String current, String minimum) {
    List<int> parts(String value) => value
        .split(RegExp(r'[^0-9]+'))
        .where((part) => part.isNotEmpty)
        .map((part) => int.tryParse(part) ?? 0)
        .toList();
    final left = parts(current);
    final right = parts(minimum);
    final count = math.max(left.length, right.length);
    for (var i = 0; i < count; i++) {
      final a = i < left.length ? left[i] : 0;
      final b = i < right.length ? right[i] : 0;
      if (a != b) return a.compareTo(b);
    }
    return 0;
  }

  Future<void> _loadTrafficSegments() async {
    try {
      final rows = await Supabase.instance.client
          .from('traffic_segments')
          .select('id,lat,lng,to_lat,to_lng,level,avg_speed_kmh,expires_at')
          .gt('expires_at', DateTime.now().toUtc().toIso8601String())
          .order('updated_at', ascending: false)
          .limit(300);
      if (!mounted) return;
      setState(() {
        _trafficSegments = (rows as List)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
      });
    } catch (error) {
      debugPrint('Passenger traffic refresh failed: $error');
    }
  }

  Color _trafficColor(Map<String, dynamic> segment) {
    switch (segment['level']?.toString()) {
      case 'red':
        return const Color(0xFFD62828);
      case 'closed':
        return const Color(0xFF7B1FA2);
      default:
        return const Color(0xFFFFB300);
    }
  }

  Future<void> _loadEnabledTariffs() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('bake_enabled_tariffs_v1');
    if (cached != null) {
      try {
        final rows = List<Map<String,dynamic>>.from(
          (jsonDecode(cached) as List).map((row) => Map<String,dynamic>.from(row as Map)),
        );
        final enabled = rows.where((row)=>row['service']=='cityTaxi' && (row['is_active'] ?? row['is_enabled']) == true)
            .map((row)=>(row['vehicle_class'] ?? row['title']).toString()).toSet();
        if (mounted) setState(() {
          _enabledTariffClasses = enabled;
          _tariffConfig = {for(final row in rows) (row['vehicle_class'] ?? row['title']).toString(): row};
          _surgeMultiplier = prefs.getDouble('bake_tariff_surge_multiplier_v1') ?? _surgeMultiplier;
          final ordered = _taxiTariffOrder.where(enabled.contains).toList();
          if (!enabled.contains(_vehicleClass)) {
            _vehicleClass = ordered.contains('Эконом') ? 'Эконом' : (ordered.isNotEmpty ? ordered.first : 'Эконом');
          }
        });
      } catch (_) {}
    }
    try {
      final rows = await Supabase.instance.client
          .from('taxi_service_tariffs')
          .select('*')
          .order('sort_order');
      final enabledRows = (rows as List).map((row) => Map<String,dynamic>.from(row as Map)).toList();
      final gazelleRaw = await Supabase.instance.client.from('taxi_gazelle_tariffs').select('*').eq('is_enabled', true);
      final gazelleRows = (gazelleRaw as List).map((raw) {
        final row = Map<String,dynamic>.from(raw as Map);
        return <String,dynamic>{...row,'service':'freight','vehicle_class':row['title'],'is_enabled':true,
          'minimum_price_kzt':row['base_price_kzt'],'multiplier':((row['weight_coefficient'] as num?)?.toDouble() ?? 1) * ((row['volume_coefficient'] as num?)?.toDouble() ?? 1)};
      }).toList();
      final allRows = [...enabledRows, ...gazelleRows];
      await prefs.setString('bake_enabled_tariffs_v1', jsonEncode(allRows));
      final enabled = enabledRows.where((row)=>row['service']=='cityTaxi' && (row['is_active'] ?? row['is_enabled']) == true)
          .map((row) => (row['vehicle_class'] ?? row['title']).toString()).toSet();
      double? surge;
      try {
        final demand = await Supabase.instance.client.rpc('taxi_user_get_demand');
        final demandMap = Map<String,dynamic>.from(demand as Map);
        final currentSurge = (demandMap['surge_multiplier'] as num?)?.toDouble() ?? 1.0;
        surge = currentSurge;
        await prefs.setDouble('bake_tariff_surge_multiplier_v1', currentSurge);
      } catch (_) {
        surge = prefs.getDouble('bake_tariff_surge_multiplier_v1');
      }
      if (!mounted) return;
      setState(() {
        _enabledTariffClasses = enabled;
        _tariffConfig = {for(final row in allRows) (row['vehicle_class'] ?? row['title']).toString(): row};
        if (surge != null) _surgeMultiplier = surge!;
        final ordered = _taxiTariffOrder.where(enabled.contains).toList();
        if (_service == BakeServiceType.freight && gazelleRows.isNotEmpty && !gazelleRows.any((row) => row['title'] == _vehicleClass)) {
          _vehicleClass = gazelleRows.first['title'].toString();
        } else if (!enabled.contains(_vehicleClass)) {
          _vehicleClass = ordered.contains('Эконом') ? 'Эконом' : (ordered.isNotEmpty ? ordered.first : 'Эконом');
        }
      });
    } catch (_) {
      if (mounted) _message('Нет соединения с сервером. Проверьте интернет');
    }
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value), behavior: SnackBarBehavior.floating),
    );
  }

  String _normalizeGeocodeText(String value) {
    var text = value.toLowerCase().replaceAll('ё', 'е');
    const corrections = <String, String>{
      'айрапорт': 'аэропорт', 'аирапорт': 'аэропорт',
      'вакзал': 'вокзал', 'балниса': 'больница',
      'автосон': 'автоцон', 'чимкент': 'шымкент',
      'музтау': 'мустау',
    };
    corrections.forEach((wrong, right) {
      text = text.replaceAll(RegExp(r'\b' + RegExp.escape(wrong) + r'\b'), right);
    });
    text = text.replaceAll(RegExp(r'\\bкок[\\s-]+сай\\b'), 'коксай');
    const kazakhToRussian = <String, String>{
      'ә': 'а', 'ғ': 'г', 'қ': 'к', 'ң': 'н',
      'ө': 'о', 'ұ': 'у', 'ү': 'у', 'һ': 'х', 'і': 'и',
    };
    kazakhToRussian.forEach((from, to) {
      text = text.replaceAll(from, to);
    });
    text = text
        .replaceAll(RegExp(r'восемьдесят[\s-]+восьм\w*'), '88')
        .replaceAll(RegExp(r'восемьдесят[\s-]+восемь'), '88')
        .replaceAll(RegExp(r'\bавто\s*цон\b'), 'автоцон')
        .replaceAll(RegExp(r'\bавтоцон\b'), 'специализированный цон')
        .replaceAll(RegExp(r'\bспеццон\b'), 'специализированный цон');
    const digraphs = <String, String>{
      'shch': 'щ', 'zh': 'ж', 'ch': 'ч', 'sh': 'ш',
      'kh': 'х', 'gh': 'г', 'ng': 'н', 'yo': 'е',
      'yu': 'ю', 'ya': 'я', 'ts': 'ц',
    };
    digraphs.forEach((from, to) {
      text = text.replaceAll(from, to);
    });
    const latin = <String, String>{
      'a': 'а', 'b': 'б', 'c': 'к', 'd': 'д', 'e': 'е',
      'f': 'ф', 'g': 'г', 'h': 'х', 'i': 'и', 'j': 'ж',
      'k': 'к', 'l': 'л', 'm': 'м', 'n': 'н', 'o': 'о',
      'p': 'п', 'q': 'к', 'r': 'р', 's': 'с', 't': 'т',
      'u': 'у', 'v': 'в', 'w': 'в', 'x': 'кс', 'y': 'ы',
      'z': 'з',
    };
    text = text.replaceAllMapped(
      RegExp('[a-z]'),
      (match) => latin[match.group(0)] ?? match.group(0)!,
    );
    text = text.replaceAll(RegExp(r'[^0-9а-я]+'), ' ');
    return text.trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  List<String> _geocodeQueryVariants(String query) {
    final variants = <String>[];
    void add(String value) {
      final cleaned = value.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (cleaned.isNotEmpty && !variants.contains(cleaned)) {
        variants.add(cleaned);
      }    }
    add(query);
    final normalized = _normalizeGeocodeText(query);
    add(normalized);
    final hyphenatedMicrodistrict = normalized.replaceAllMapped(
      RegExp(r'\b(кайтпас)\s+(1|2|3|4)\b'),
      (match) => '${match.group(1)}-${match.group(2)}',
    );
    add(hyphenatedMicrodistrict);
    add(normalized
        .replaceAll(RegExp(r'\b(улица|ул|проспект|пр-т|пр|переулок|пер|шоссе|бульвар|бул)\b'), ' ')
        .trim());

    if (normalized.contains('школа 88') || normalized.contains('88 школа')) {
      add('Школа №88 Шымкент');
      add('№88 Шымкент');
    }
    final numberMatch = RegExp(r'\d+').firstMatch(normalized);
    if (numberMatch != null) {      final number = numberMatch.group(0)!;
      add('Школа №$number Шымкент');
      add('№$number Шымкент');
    }
    if (normalized.contains('специализированный цон')) {
      add('автоцон Шымкент');
      add('спеццон Шымкент');
    }
    return variants.take(8).toList(growable: false);
  }

  int _geocodeCandidateScore(
    String query,
    Iterable<Object?> searchableFields,
  ) {
    final normalizedQuery = _normalizeGeocodeText(query);
    final tokens = normalizedQuery
        .split(' ')
        .where((token) => token.length > 1 &&
            !const {'улица', 'ул', 'проспект', 'пр-т', 'дом', 'д', 'казахстан'}
                .contains(token))
        .toSet();
    if (tokens.isEmpty) return 0;
    final candidate = _normalizeGeocodeText(
      searchableFields.whereType<Object>().join(' '),
    );
    if (candidate.isEmpty) return 0;

    var score = 0;
    var matched = 0;
    for (final token in tokens) {
      if (candidate.contains(token)) {
        score += 12;
        matched++;
      } else if (!RegExp(r'^\d+$').hasMatch(token) &&
          token.length >= 4 &&
          candidate.split(' ').any((part) =>
              part.startsWith(token.substring(0, token.length - 1)))) {
        score += 5;
      }
    }
    if (matched == tokens.length) score += 25;
    if (candidate.contains(normalizedQuery)) score += 20;
    return score;
  }


  bool _hasExplicitOtherCity(String query) {
    final value = query.toLowerCase();
    return RegExp(
      r'\b(алматы|астана|нур-султан|караганда|тараз|туркестан|кызылорда|актобе|актау|атырау|костанай|павлодар|семей|усть-каменогорск|кокшетау|петропавловск|уральск|талдыкорган|жезказган|балхаш|шымкент)\b',
    ).hasMatch(value) && !value.contains('шымкент');
  }

  String _normalizeShymkentQuery(String input) {
    var value = input.toLowerCase().replaceAll('ё', 'е').trim();
    const corrections = <String, String>{
      'айрапорт': 'аэропорт', 'аирапорт': 'аэропорт',
      'вакзал': 'вокзал', 'балниса': 'больница',
      'автосон': 'автоцон', 'чимкент': 'шымкент',
      'музтау': 'мустау',
    };
    corrections.forEach((wrong, right) {
      value = value.replaceAll(wrong, right);
    });
    value = value.replaceAll(RegExp(r'авто\s*цон'), 'автоцон');
    value = value.replaceAll(RegExp(r'кок[\s-]+сай'), 'коксай');
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return value;
  }

  double _distanceFromPassengerKm(LatLng point) => const Distance().as(
        LengthUnit.Kilometer, _passengerLocation ?? _shymkent, point,
      );

  bool _withinPassengerSearchRadius(LatLng point) =>
      _distanceFromPassengerKm(point) <= 250.0;

  Map<String, String> _nominatimBoundsParams(LatLng center) {
    const radiusKm = 250.0;
    const kmPerDegreeLatitude = 111.32;
    final latitudeDelta = radiusKm / kmPerDegreeLatitude;
    final longitudeDelta = radiusKm /
        (kmPerDegreeLatitude * math.cos(center.latitude * math.pi / 180));
    final west = center.longitude - longitudeDelta;
    final east = center.longitude + longitudeDelta;
    final north = (center.latitude + latitudeDelta).clamp(-90.0, 90.0);
    final south = (center.latitude - latitudeDelta).clamp(-90.0, 90.0);
    return {
      'viewbox': '${west.toStringAsFixed(6)},${north.toStringAsFixed(6)},'
          '${east.toStringAsFixed(6)},${south.toStringAsFixed(6)}',
      'bounded': '1',
    };
  }

  bool _isKazakhstanResult(Map<String, dynamic> properties) {
    final address = properties['address'];
    final rawCode = properties['countrycode'] ??
        (address is Map ? address['country_code'] : null);
    final code = rawCode?.toString().toLowerCase().trim();
    if (code != null && code.isNotEmpty) return code == 'kz';
    final country = properties['country']?.toString().toLowerCase().trim();
    if (country != null && country.isNotEmpty) {
      return country == 'казахстан' || country == 'kazakhstan';
    }
    return false;
  }

  Future<List<PlaceResult>> _searchOverpassNamedObjects(
    String query, LatLng center,
  ) async {
    final normalized = _normalizeGeocodeText(query);
    final hasNumber = RegExp(r'\d').hasMatch(normalized);
    if (normalized.isEmpty || (!hasNumber && normalized.length > 8)) {
      return const [];
    }
    final numberTokens = RegExp(r'\d+')
        .allMatches(normalized)
        .map((match) => match.group(0)!)
        .toSet();
    final namePattern = numberTokens.isNotEmpty
        ? numberTokens.map((number) => r'(^|[^0-9])' + number + r'([^0-9]|$)').join('|')
        : RegExp.escape(normalized);
    final lat = center.latitude.toStringAsFixed(6);
    final lon = center.longitude.toStringAsFixed(6);
    final queryText = '''
[out:json][timeout:7];
nwr(around:15000,$lat,$lon)["name"~"$namePattern",i];
out center tags;
''';
    try {
      final response = await http.post(
        Uri.parse('https://overpass-api.de/api/interpreter'),
        headers: const {
          'User-Agent': 'BakeTaxiPassenger/1.0 (numbered place search)',
          'Accept': 'application/json',
          'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        },
        body: {'data': queryText},
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return const [];
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      final elements = payload['elements'] as List<dynamic>? ?? const [];
      final output = <PlaceResult>[];
      final seen = <String>{};
      for (final raw in elements) {
        if (raw is! Map<String, dynamic>) continue;
        final tags = raw['tags'] as Map<String, dynamic>? ?? const {};
        final name = tags['name']?.toString().trim() ?? '';
        if (name.isEmpty || tags.containsKey('emergency')) continue;
        if (numberTokens.isNotEmpty &&
            !numberTokens.any((number) =>
                RegExp('(^|[^0-9])' + RegExp.escape(number) + r'([^0-9]|$)')
                    .hasMatch(name))) {
          continue;
        }
        final amenity = tags['amenity']?.toString() ?? '';
        final shop = tags['shop']?.toString() ?? '';
        final highway = tags['highway']?.toString() ?? '';
        final publicTransport = tags['public_transport']?.toString() ?? '';
        final railway = tags['railway']?.toString() ?? '';
        final landuse = tags['landuse']?.toString() ?? '';
        final building = tags['building']?.toString() ?? '';
        final useful = const {
              'school', 'university', 'college', 'hospital', 'clinic',
              'doctors', 'pharmacy', 'bus_station', 'marketplace',
            }.contains(amenity) || building == 'retail' ||
            (shop.isNotEmpty && shop != 'vacant') ||
            (highway.isNotEmpty && name.isNotEmpty) ||
            publicTransport == 'platform' ||
            railway == 'station' || railway == 'platform' ||
            landuse == 'retail';
        if (!useful || const {
          'fire_station', 'police',
        }.contains(amenity)) continue;

        final type = raw['type']?.toString();
        double? latitude;
        double? longitude;
        if (type == 'node') {
          latitude = (raw['lat'] as num?)?.toDouble();
          longitude = (raw['lon'] as num?)?.toDouble();
        } else {
          final centerData = raw['center'] as Map<String, dynamic>? ?? const {};
          latitude = (centerData['lat'] as num?)?.toDouble();
          longitude = (centerData['lon'] as num?)?.toDouble();
        }
        if (latitude == null || longitude == null) continue;
        final point = LatLng(latitude, longitude);
        if (_distanceMetersBetween(center, point) > 15000) continue;
        final identity = latitude.toStringAsFixed(5) + ':' +
            longitude.toStringAsFixed(5);
        if (!seen.add(identity)) continue;
        final isRoad = highway.isNotEmpty;
        final formatted = _formatAddressParts(
          street: isRoad ? name : '',
          objectName: isRoad ? '' : name,
          area: '',
          city: 'Шымкент',
        );
        if (formatted.title == 'Точка на карте') continue;
        output.add(PlaceResult(
          formatted.title,
          point,
          subtitle: formatted.subtitle,
        ));
      }
      return output;
    } catch (error) {
      debugPrint('Overpass named-object search failed: $error');
      return const [];
    }
  }

  Future<List<PlaceResult>> _fetchAddressSuggestions(String query) async {
    if (_passengerLocation == null) {
      await _getCurrentPassengerPoint();
    }
    final searchCenter = _passengerLocation ?? _shymkent;
    final searchText = _normalizeShymkentQuery(query.trim());
    if (searchText.length < 2) return const [];
    final localMatches = _shymkentLandmarks.where((place) =>
      _withinPassengerSearchRadius(place.point) &&
      place.aliases.any((alias) {
        final normalizedAlias = _normalizeShymkentQuery(alias);
        return normalizedAlias.startsWith(searchText) ||
            (searchText.length >= 4 && normalizedAlias.contains(searchText));
      })
    ).map((place) {
      final isArea = place.title.toLowerCase().startsWith('микрорайон');
      final areaName = isArea
          ? place.title.replaceFirst(RegExp(r'^микрорайон\s+', caseSensitive: false), '')
          : '';
      final title = isArea ? _formatAreaName(areaName) : place.title;
      final subtitle = isArea
          ? _formatAreaName(areaName) + ', Шымкент'
          : 'Шымкент';
      return PlaceResult(title, place.point, subtitle: subtitle);
    }).toList(growable: false);

    const headers = {
      'User-Agent': 'BakeTaxiPassenger/1.0 (address search)',
      'Accept': 'application/json',
    };

    List<PlaceResult> parsePhoton(dynamic payload) {
      final output = <PlaceResult>[];
      if (payload is! Map<String, dynamic>) return output;
      final features = payload['features'];
      if (features is! List) return output;

      for (final item in features) {
        if (item is! Map<String, dynamic>) continue;
        final properties = item['properties'] is Map<String, dynamic>
            ? item['properties'] as Map<String, dynamic>
            : <String, dynamic>{};
        final geometry = item['geometry'] is Map<String, dynamic>
            ? item['geometry'] as Map<String, dynamic>
            : <String, dynamic>{};
        final coordinates = geometry['coordinates'];
        if (coordinates is! List || coordinates.length < 2 ||
            coordinates[0] is! num || coordinates[1] is! num ||
            !_isKazakhstanPhotonProperties(properties)) continue;

        final lon = (coordinates[0] as num).toDouble();
        final lat = (coordinates[1] as num).toDouble();
        if (!lat.isFinite || !lon.isFinite ||
            lat < -90 || lat > 90 || lon < -180 || lon > 180 ||
            !_withinPassengerSearchRadius(LatLng(lat, lon))) continue;

        final formatted = _formatAddressParts(
          street: properties['street']?.toString() ?? '',
          house: properties['housenumber']?.toString() ?? '',
          area: properties['district']?.toString() ??
              properties['locality']?.toString() ??
              properties['suburb']?.toString() ?? '',
          objectName: properties['name']?.toString() ?? '',
          city: properties['city']?.toString() ?? 'Шымкент',
        );
        if (formatted.title.isNotEmpty &&
            formatted.title != 'Точка на карте') {
          output.add(PlaceResult(
            formatted.title,
            LatLng(lat, lon),
            subtitle: formatted.subtitle,
          ));
        }
      }
      return output;
    }

    List<PlaceResult> parseNominatim(dynamic payload) {
      final output = <PlaceResult>[];
      if (payload is! List) return output;

      for (final item in payload) {
        if (item is! Map<String, dynamic> ||
            !_isKazakhstanResult(item)) continue;
        final lat = double.tryParse(item['lat']?.toString() ?? '');
        final lon = double.tryParse(item['lon']?.toString() ?? '');
        if (lat == null || lon == null || !lat.isFinite || !lon.isFinite ||
            lat < -90 || lat > 90 || lon < -180 || lon > 180 ||
            !_withinPassengerSearchRadius(LatLng(lat, lon))) continue;

        final formatted = _formatNominatimAddress(item);
        if (formatted.title.isNotEmpty &&
            formatted.title != 'Точка на карте') {
          output.add(PlaceResult(
            formatted.title,
            LatLng(lat, lon),
            subtitle: formatted.subtitle,
          ));
        }
      }
      return output;
    }

    Future<List<PlaceResult>> photonSearch(String text) async {
      try {
        final center = _passengerLocation ?? searchCenter;
        final viewbox = _nominatimBoundsParams(center)['viewbox']!.split(',');
        final uri = Uri.https('photon.komoot.io', '/api/', {
          'q': text,
          'lat': center.latitude.toString(),
          'lon': center.longitude.toString(),
          'zoom': '16',
          'bbox': '${viewbox[0]},${viewbox[3]},${viewbox[2]},${viewbox[1]}',
          'limit': '20',
        });
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) return const [];
        return parsePhoton(jsonDecode(response.body));
      } catch (e) {
        debugPrint('Photon address search failed: $e');
        return const [];
      }
    }

    Future<List<PlaceResult>> nominatimSearch(String text) async {
      try {
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': _hasExplicitOtherCity(text)
              ? '$text, Казахстан'
              : '$text, Шымкент, Казахстан',
          'format': 'jsonv2',
          'limit': '20',
          'countrycodes': 'kz',
          'addressdetails': '1',
          'accept-language': 'ru,kk',
          ..._nominatimBoundsParams(searchCenter),
        });
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) return const [];
        return parseNominatim(jsonDecode(response.body));
      } catch (e) {
        debugPrint('Nominatim address search failed: $e');
        return const [];
      }
    }

    List<PlaceResult> unique(Iterable<PlaceResult> values) {
      final ordered = values.toList()
        ..sort((a, b) => _distanceFromPassengerKm(a.point)
            .compareTo(_distanceFromPassengerKm(b.point)));
      final result = <PlaceResult>[];
      final seenNames = <String>{};
      for (final place in ordered) {
        final normalizedName = place.title.toLowerCase()
            .replaceAll(RegExp(r'\b(улица|ул\.?|проспект|пр\.?|мкр\.?)\b'), '')
            .replaceAll(RegExp(r'[^а-яёәіңғүұқөһa-z0-9]+'), ' ')
            .trim();
        if (normalizedName.isNotEmpty && seenNames.contains(normalizedName)) continue;
        if (result.any((existing) =>
            _distanceMetersBetween(existing.point, place.point) < 100)) continue;
        result.add(place);
        if (normalizedName.isNotEmpty) seenNames.add(normalizedName);
      }
      return result;
    }

    // Query both geocoders immediately; neither provider blocks the other.
    final firstPass = await Future.wait<List<PlaceResult>>([
      nominatimSearch(searchText),
      photonSearch(searchText),
      _searchOverpassNamedObjects(searchText, searchCenter),
    ]);
    var results = <PlaceResult>[
      ...firstPass[0],
      ...firstPass[1],
      ...firstPass[2],
    ];

    // If the exact phrase yields fewer than three matches, try normalized
    // spelling variants concurrently against both geocoders as well.
    if (results.length < 3 || RegExp(r'\d').hasMatch(searchText)) {
      final variants = _geocodeQueryVariants(searchText)
          .where((variant) => variant != searchText)
          .toList(growable: false);
      final variantGroups = await Future.wait(
        variants.map((variant) => Future.wait<List<PlaceResult>>([
          nominatimSearch(variant),
          photonSearch(variant),
        ])),
      );
      for (final group in variantGroups) {
        results.addAll(group[0]);
        results.addAll(group[1]);
      }
    }
    final ranked = unique([...localMatches, ...results])
        .where((place) => _withinPassengerSearchRadius(place.point))
        .toList();
    ranked.sort((a, b) => _distanceFromPassengerKm(a.point)
        .compareTo(_distanceFromPassengerKm(b.point)));
    return ranked.take(12).toList(growable: false);
  }

      Future<PlaceResult?> _geocode(String query, {bool preferShymkent = false}) async {
    const headers = {
      'User-Agent': 'BakeTaxiPassenger/1.0',
      'Accept': 'application/json',
    };
    final cleanedQuery = query.trim();
    if (cleanedQuery.isEmpty) return null;

    final variants = _geocodeQueryVariants(cleanedQuery);
    // Short/ambiguous place names belong to Shymkent by default.
    // Search outside the city only when the user explicitly names another city.
    final searchCenter = _passengerLocation ?? _shymkent;
    final candidates = <({PlaceResult place, int score, String identity})>[];

    void addCandidate({
      required String title,
      required double latitude,
      required double longitude,
      required int score,
    }) {
      if (!latitude.isFinite || !longitude.isFinite ||
          latitude < -90 || latitude > 90 ||
          longitude < -180 || longitude > 180 || score <= 0) {
        return;
      }
      if (!_withinPassengerSearchRadius(LatLng(latitude, longitude))) return;
      final identity = '${latitude.toStringAsFixed(5)}:${longitude.toStringAsFixed(5)}';
      final existing = candidates.indexWhere((item) => item.identity == identity);
      final place = PlaceResult(title, LatLng(latitude, longitude));
      if (existing < 0) {
        candidates.add((place: place, score: score, identity: identity));
      } else if (score > candidates[existing].score) {
        candidates[existing] = (place: place, score: score, identity: identity);
      }
    }

    // Query normalized variants concurrently, then rank every returned match.
    final overpassNamedObjectsFuture =
        _searchOverpassNamedObjects(cleanedQuery, searchCenter);
    final photonFeatureGroups = await Future.wait<List<dynamic>>(
      variants.map((searchQuery) async {
        try {
          final uri = Uri.https('photon.komoot.io', '/api/', {
            'q': searchQuery,
            'limit': '20',
            'lang': 'ru',
            'lat': searchCenter.latitude.toString(),
            'lon': searchCenter.longitude.toString(),
            'zoom': '16',
            'bbox': (() {
              final box = _nominatimBoundsParams(searchCenter)['viewbox']!.split(',');
              return '${box[0]},${box[3]},${box[2]},${box[1]}';
            })(),
          });
          final response = await http.get(uri, headers: headers)
              .timeout(const Duration(seconds: 8));
          if (response.statusCode != 200) return <dynamic>[];
          final collection = jsonDecode(response.body) as Map<String, dynamic>;
          return collection['features'] as List<dynamic>? ?? <dynamic>[];
        } catch (_) {
          return <dynamic>[];
        }      }),
    );
    for (final features in photonFeatureGroups) {
      for (final rawFeature in features) {
        if (rawFeature is! Map<String, dynamic>) continue;
        final geometry = rawFeature['geometry'] as Map<String, dynamic>?;
        final coordinates = geometry?['coordinates'] as List<dynamic>?;
        final properties = rawFeature['properties'] as Map<String, dynamic>? ?? {};
        if (coordinates == null || coordinates.length < 2) continue;
        final longitude = (coordinates[0] as num).toDouble();
        final latitude = (coordinates[1] as num).toDouble();
        if (!_isKazakhstanPhotonProperties(properties) ||
            !_withinPassengerSearchRadius(LatLng(latitude, longitude))) continue;
        final name = properties['name']?.toString();
        final street = properties['street']?.toString();
        final house = properties['housenumber']?.toString();
        final postcode = properties['postcode']?.toString();
        final district = properties['district']?.toString() ??            properties['locality']?.toString();
        final city = properties['city']?.toString() ??
            properties['town']?.toString() ??
            properties['village']?.toString();
        final formatted = _formatAddressParts(
          street: street ?? '',
          house: house ?? '',
          area: district ?? properties['suburb']?.toString() ?? '',
          objectName: name ?? '',
          city: city ?? 'Шымкент',
        );
        final title = formatted.title;
        final score = _geocodeCandidateScore(cleanedQuery, [
          name, street, house, postcode, district, city,
          properties['suburb'], properties['county'],
          properties['state'], properties['type'],
          properties['osm_value'], properties['country'],
        ]);
        addCandidate(
          title: title.isEmpty ? cleanedQuery : title,
          latitude: latitude,
          longitude: longitude,
          score: score,
        );
      }
    }

    // Nominatim supplements Photon even when Photon returned unrelated
    // results; its first result is scored rather than blindly selected.
    final bestPhotonScore = candidates.fold<int>(
      0,
      (best, item) => item.score > best ? item.score : best,
    );
    if (bestPhotonScore < 45) {
      try {
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': '$cleanedQuery, Казахстан',
          'format': 'jsonv2',
          'limit': '20',
          'countrycodes': 'kz',
          'accept-language': 'ru,kk',
          'addressdetails': '1',
          'namedetails': '1',
          ..._nominatimBoundsParams(searchCenter),
        });
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 12));
        if (response.statusCode == 200) {
          final results = jsonDecode(response.body) as List<dynamic>;
          for (final rawItem in results) {
            if (rawItem is! Map<String, dynamic>) continue;
            final latitude = double.tryParse(rawItem['lat']?.toString() ?? '');
            final longitude = double.tryParse(rawItem['lon']?.toString() ?? '');
            if (latitude == null || longitude == null) continue;
            final address = rawItem['address'] as Map<String, dynamic>? ?? {};
            if (!_isKazakhstanResult(rawItem) ||
                !_withinPassengerSearchRadius(LatLng(latitude, longitude))) continue;
            final namedetails = rawItem['namedetails'] as Map<String, dynamic>? ?? {};
            final score = _geocodeCandidateScore(cleanedQuery, [
              rawItem['name'], rawItem['display_name'],
              ...namedetails.values,
              ...address.values,
              rawItem['type'], rawItem['class'], rawItem['category'],
            ]);
            addCandidate(
              title: rawItem['display_name']?.toString() ??
                  rawItem['name']?.toString() ?? cleanedQuery,
              latitude: latitude,
              longitude: longitude,
              score: score,
            );
          }
        }
      } catch (_) {
        // Keep Photon matches if Nominatim is unavailable.
      }
    }

    if (candidates.isEmpty &&
        _normalizeGeocodeText(cleanedQuery).contains('школа 88') &&
        _withinPassengerSearchRadius(const LatLng(42.3885, 69.5752))) {
      addCandidate(
        title: 'Школа №88, Шымкент, Казахстан',
        latitude: 42.3885,
        longitude: 69.5752,
        score: 1,
      );
    }

    for (final place in await overpassNamedObjectsFuture) {
      final score = _geocodeCandidateScore(cleanedQuery, [place.title]);
      final identity = place.point.latitude.toStringAsFixed(5) + ':' +
          place.point.longitude.toStringAsFixed(5);
      final existing = candidates.indexWhere((item) => item.identity == identity);
      if (existing < 0) {
        candidates.add((place: place, score: score > 0 ? score : 1, identity: identity));
      } else if (score > candidates[existing].score) {
        candidates[existing] = (
          place: place,
          score: score,
          identity: identity,
        );
      }
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final distance = _distanceFromPassengerKm(a.place.point)
          .compareTo(_distanceFromPassengerKm(b.place.point));
      return distance != 0 ? distance : b.score.compareTo(a.score);
    });
    return candidates.first.place;
  }

  Future<bool> _ensureLocationPermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      _message('Включите геолокацию на телефоне');
      return false;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _message('Разрешите Bake Taxi доступ к геолокации');
      return false;
    }
    _locationPermissionReady = true;
    return true;
  }

  Future<LatLng?> _getCurrentPassengerPoint() async {
    if (!_locationPermissionReady && !await _ensureLocationPermission()) return null;
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      final point = LatLng(position.latitude, position.longitude);
      if (mounted) setState(() => _passengerLocation = point);
      return point;
    } catch (_) {
      return _passengerLocation;
    }
  }

  Future<void> _startLocationTracking() async {
    if (!await _ensureLocationPermission() || !mounted) return;
    await _locationSubscription?.cancel();
    try {
      final firstPoint = await _getCurrentPassengerPoint();
      if (firstPoint != null && mounted && _fromPoint == null && _toPoint == null) {
        setState(() {
          _fromPoint = firstPoint;
          _from.text = 'Моё местоположение';
        });
      }
      if (firstPoint != null && mounted && !_hasCenteredOnLocation &&
          _fromPoint != null && _toPoint == null) {
        _hasCenteredOnLocation = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _map.move(firstPoint, 16);
        });
      }
      _locationSubscription = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen((position) {
        if (!mounted) return;
        final point = LatLng(position.latitude, position.longitude);
        setState(() => _passengerLocation = point);
      }, onError: (_) {
        if (mounted) _message('GPS временно недоступен');
      });
    } catch (_) {
      if (mounted) _message('Не удалось запустить GPS');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_activeOrder != null) { _startOrderRefresh(); _refreshActiveOrder(); }
      _startLocationTracking();
      _startOnlineDriversRefresh();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.detached) {
      _orderRefreshTimer?.cancel();
      _onlineDriversTimer?.cancel();
      _locationSubscription?.cancel();
      _locationSubscription = null;
    }
  }

  void _startOnlineDriversRefresh() {
    _onlineDriversTimer?.cancel();
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    unawaited(_refreshOnlineDrivers());
    _onlineDriversTimer = Timer.periodic(
      const Duration(seconds: 12),
      (_) => unawaited(_refreshOnlineDrivers()),
    );
  }

  Future<void> _refreshOnlineDrivers() async {
    final order = _activeOrder;
    if (order != null && order.status != BakeOrderStatus.searching) {
      if (_onlineDrivers.isNotEmpty && mounted) {
        setState(() => _onlineDrivers = const []);
      }
      return;
    }
    final center = _passengerLocation ?? _fromPoint;
    if (center == null) return;
    try {
      await requireBakeUserId();
      final raw = await Supabase.instance.client.rpc(
        'taxi_get_online_drivers',
        params: {
          'p_lat': center.latitude,
          'p_lon': center.longitude,
          'p_radius_m': 12000,
        },
      );
      final rows = (raw as List<dynamic>)
          .map((item) => Map<String, dynamic>.from(item as Map))
          .where((item) {
            final lat = (item['location_lat'] as num?)?.toDouble();
            final lon = (item['location_lon'] as num?)?.toDouble();
            return lat != null && lon != null &&
                lat.isFinite && lon.isFinite &&
                lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180;
          })
          .toList(growable: false);
      if (mounted) setState(() => _onlineDrivers = rows);
    } catch (error) {
      debugPrint('Online driver refresh failed: $error');
    }
  }

  List<Marker> _onlineDriverMarkers() {
    if (_activeOrder != null &&
        _activeOrder!.status != BakeOrderStatus.searching) {
      return const [];
    }
    final result = <Marker>[];
    for (final driver in _onlineDrivers) {
      final lat = (driver['location_lat'] as num?)?.toDouble();
      final lon = (driver['location_lon'] as num?)?.toDouble();
      if (lat == null || lon == null) continue;
      final bearing = (driver['location_bearing'] as num?)?.toDouble() ?? 0;
      result.add(Marker(
        point: LatLng(lat, lon),
        width: 40,
        height: 40,
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFF159447), width: 2),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 5)],
          ),
          child: Transform.rotate(
            angle: bearing * math.pi / 180,
            child: const Icon(Icons.local_taxi_rounded,
                color: Color(0xFF159447), size: 27),
          ),
        ),
      ));
    }
    return result;
  }

  Future<void> _loadActiveDriverDetails(BakeOrderRequest order) async {
    if (!{
      BakeOrderStatus.reserved,
      BakeOrderStatus.accepted,
      BakeOrderStatus.driverArriving,
      BakeOrderStatus.arrived,
      BakeOrderStatus.inProgress,
    }.contains(order.status)) return;
    final hasDriverDetails = _activeDriverDetails != null &&
        ['driver_name', 'driver_phone', 'vehicle_make', 'vehicle_color', 'vehicle_plate']
            .any((key) => (_activeDriverDetails![key]?.toString().trim() ?? '').isNotEmpty);
    if (_driverDetailsOrderId == order.id && hasDriverDetails) return;
    if (_loadingDriverDetails && _driverDetailsOrderId == order.id) return;
    _driverDetailsOrderId = order.id;
    if (mounted) setState(() => _loadingDriverDetails = true);
    try {
      final raw = await Supabase.instance.client.rpc(
        'taxi_get_order_driver_details',
        params: {'p_order_id': order.id},
      );
      final details = Map<String, dynamic>.from(raw as Map);
      if (mounted && _activeOrder?.id == order.id) {
        setState(() => _activeDriverDetails = details);
      }
    } catch (error) {
      debugPrint('Driver details load failed: $error');
      if (_driverDetailsOrderId == order.id) _driverDetailsOrderId = null;
    } finally {
      if (mounted) setState(() => _loadingDriverDetails = false);
    }
  }

  Future<void> _callDriver(String phone) async {
    final normalized = phone.trim().replaceAll(RegExp(r'[^0-9+]'), '');
    if (normalized.isEmpty) {
      _message('Телефон водителя пока не указан');
      return;
    }
    final opened = await launchUrl(
      Uri(scheme: 'tel', path: normalized),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) _message('Не удалось открыть приложение для звонка');
  }

  Future<void> _openOrderChat(BakeOrderRequest order) async {
    _isOrderChatOpen = true;
    await _markOrderChatRead(order.id);
    try {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PassengerChatPage(orderId: order.id),
      ));
    } finally {
      if (mounted) {
        _isOrderChatOpen = false;
        await _markOrderChatRead(order.id);
      }
    }
  }

  String _chatReadKey(String orderId) => 'bake_passenger_chat_read_at_$orderId';

  Future<void> _markOrderChatRead(String orderId) async {
    final readAt = DateTime.now().toUtc();
    _chatLastReadAt = readAt;
    _chatBannerTimer?.cancel();
    if (mounted) {
      setState(() {
        _unreadDriverMessages = 0;
        _chatBannerMessage = null;
      });
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_chatReadKey(orderId), readAt.toIso8601String());
  }

  void _stopOrderChatWatch() {
    _orderChatSubscription?.cancel();
    _orderChatSubscription = null;
    _chatBannerTimer?.cancel();
    _chatBannerMessage = null;
    _chatOrderId = null;
    _chatWatchStartingOrderId = null;
    _chatLastReadAt = null;
    _chatKnownMessageIds.clear();
    _unreadDriverMessages = 0;
    _isOrderChatOpen = false;
  }

  Future<void> _startOrderChatWatch(BakeOrderRequest order) async {
    final chatAvailable = order.status == BakeOrderStatus.accepted ||
        order.status == BakeOrderStatus.driverArriving ||
        order.status == BakeOrderStatus.arrived ||
        order.status == BakeOrderStatus.inProgress;
    if (!chatAvailable) return;
    if (_chatOrderId == order.id &&
        (_orderChatSubscription != null || _chatWatchStartingOrderId == order.id)) {
      return;
    }

    final previousSubscription = _orderChatSubscription;
    _orderChatSubscription = null;
    _chatBannerTimer?.cancel();
    _chatOrderId = order.id;
    _chatWatchStartingOrderId = order.id;
    _chatKnownMessageIds.clear();
    await previousSubscription?.cancel();
    if (!mounted || _chatOrderId != order.id) {
      if (_chatWatchStartingOrderId == order.id) _chatWatchStartingOrderId = null;
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    if (!mounted || _chatOrderId != order.id) {
      if (_chatWatchStartingOrderId == order.id) _chatWatchStartingOrderId = null;
      return;
    }
    final storedReadAt = DateTime.tryParse(
      prefs.getString(_chatReadKey(order.id)) ?? '',
    );
    _chatLastReadAt = storedReadAt?.toUtc() ?? DateTime.now().toUtc();
    if (storedReadAt == null) {
      await prefs.setString(
        _chatReadKey(order.id),
        _chatLastReadAt!.toIso8601String(),
      );
    }

    final userId = Supabase.instance.client.auth.currentUser?.id;
    _orderChatSubscription = Supabase.instance.client
        .from('taxi_order_messages')
        .stream(primaryKey: ['id'])
        .eq('order_id', order.id)
        .order('created_at', ascending: true)
        .listen((messages) {
      if (!mounted || _chatOrderId != order.id) return;
      final driverMessages = messages.where((message) {
        final senderId = message['sender_id']?.toString();
        return senderId != userId;
      }).toList(growable: false);
      final lastReadAt = _chatLastReadAt ?? DateTime.now().toUtc();
      final unread = driverMessages.where((message) {
        final createdAt = DateTime.tryParse(
          message['created_at']?.toString() ?? '',
        )?.toUtc();
        return createdAt != null && createdAt.isAfter(lastReadAt);
      }).toList(growable: false);
      final fresh = <Map<String, dynamic>>[];
      for (final message in driverMessages) {
        final id = message['id']?.toString() ?? '';
        if (id.isNotEmpty && _chatKnownMessageIds.add(id)) {
          final createdAt = DateTime.tryParse(
            message['created_at']?.toString() ?? '',
          )?.toUtc();
          if (createdAt != null && createdAt.isAfter(lastReadAt)) {
            fresh.add(message);
          }
        }
      }
      setState(() {
        _unreadDriverMessages = _isOrderChatOpen ? 0 : unread.length;
      });
      if (_isOrderChatOpen || fresh.isEmpty ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          (ModalRoute.of(context)?.isCurrent == false)) {
        return;
      }
      final body = fresh.last['body']?.toString().trim() ?? '';
      if (body.isNotEmpty) _showDriverChatBanner(body);
    }, onError: (Object error) {
      debugPrint('Passenger chat notification stream failed: $error');
    });
    _chatWatchStartingOrderId = null;
  }

  void _showDriverChatBanner(String message) {
    if (!mounted || _isOrderChatOpen ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        (ModalRoute.of(context)?.isCurrent == false)) return;
    _chatBannerTimer?.cancel();
    setState(() => _chatBannerMessage = message);
    unawaited(_playOrderStatusSound());
    _chatBannerTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _chatBannerMessage = null);
    });
  }

  Future<void> _playOrderStatusSound() async {
    if (!passengerSoundEnabled.value) return;
    try {
      await SystemSound.play(SystemSoundType.alert);
    } catch (_) {
      // Sound is optional; order updates must continue without it.
    }
  }

  Future<void> _searchDestination() async {
    final requestId = _routeRequestId;
    final query = _to.text.trim();
    if (query.isEmpty) {
      _message('Введите адрес назначения');
      return;
    }
    setState(() => _searching = true);
    try {
      final result = await _geocode(query);
      if (result == null) {
        _message('Адрес назначения не найден');
        return;
      }
      if (!mounted || requestId != _routeRequestId) return;
      setState(() {
        _toPoint = result.point;
        _to.text = result.title;
      });
      _map.move(result.point, 15);
      await _buildRoute();
    } catch (error) {
      _message('Ошибка поиска адреса: $error');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<void> _searchStop() async {
    final query = _stop.text.trim();
    if (query.isEmpty) {
      _message('Введите промежуточный адрес');
      return;
    }
    setState(() => _searching = true);
    try {
      final result = await _geocode(query, preferShymkent: true);
      if (result == null) {
        _message('Остановка не найдена');
        return;
      }
      setState(() {
        _stopPoint = result.point;
        _stop.text = result.title;
      });
      await _buildRoute();
    } catch (error) {
      _message('Ошибка поиска остановки: $error');
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  Future<String> _reverseGeocodePoint(LatLng point) async {
    const headers = {
      'User-Agent': 'BakeTaxiPassenger/1.0',
      'Accept': 'application/json',
    };
    var areaFallback = '';
    var nominatimStreet = '';
    var nominatimHouse = '';
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'zoom': '18',
        'addressdetails': '1',
        'namedetails': '1',
        'accept-language': 'ru,kk',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final address = data['address'] is Map<String, dynamic>
            ? data['address'] as Map<String, dynamic>
            : <String, dynamic>{};
        for (final key in [
          'road', 'pedestrian', 'living_street', 'service',
          'unclassified', 'tertiary', 'secondary', 'primary',
          'residential', 'street',
        ]) {
          final value = _cleanDisplayAddressPart(address[key]?.toString() ?? '');
          if (value.isNotEmpty) {
            nominatimStreet = value;
            break;
          }
        }
        nominatimHouse = address['house_number']?.toString().trim() ?? '';
        for (final key in [
          'suburb', 'neighbourhood', 'quarter', 'residential',
          'city_district', 'village',
        ]) {
          final value = _cleanDisplayAddressPart(address[key]?.toString() ?? '');
          if (value.isNotEmpty && !_isAdministrativeDistrictName(value)) {
            areaFallback = value;
            break;
          }
        }
        if (nominatimStreet.isNotEmpty && nominatimHouse.isNotEmpty) {
          return _formatReverseAddress(
            '$nominatimStreet, $nominatimHouse', areaFallback,
          );
        }
      }
    } catch (_) {
      // Continue with Overpass and Photon if Nominatim is unavailable.
    }

    // Resolve a nearby named road and house before falling back to Photon.
    var overpassFallback = '';
    final overpassAddress = await _findNearbyOverpassStreet(point);
    if (overpassAddress != null && overpassAddress.isNotEmpty) {
      if (overpassAddress.contains(',')) {
        return _formatReverseAddress(overpassAddress, areaFallback);
      }
      overpassFallback = overpassAddress;
    }

    try {
      final uri = Uri.https('photon.komoot.io', '/reverse', {
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'lang': 'ru',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final payload = jsonDecode(response.body) as Map<String, dynamic>;
        final features = payload['features'] as List<dynamic>? ?? const [];
        for (final feature in features) {
          if (feature is! Map<String, dynamic>) continue;
          final properties = feature['properties'] as Map<String, dynamic>? ?? {};
          if (!_isKazakhstanPhotonProperties(properties)) continue;
          final street = properties['street']?.toString().trim() ?? '';
          final house = properties['housenumber']?.toString().trim() ?? '';
          if (street.isEmpty && house.isEmpty) continue;
          if (street.isEmpty && overpassFallback.isNotEmpty) {
            return _formatReverseAddress(
              house.isEmpty ? overpassFallback : '$overpassFallback, $house',
              areaFallback,
            );
          }
          final area = properties['suburb']?.toString() ??
              properties['locality']?.toString() ??
              properties['district']?.toString() ?? areaFallback;
          final formatted = _formatAddressParts(
            street: street,
            house: house,            area: area,
            objectName: properties['name']?.toString() ?? '',
            city: properties['city']?.toString() ?? 'Шымкент',          );
          if (formatted.title != 'Точка на карте') {
            return _formatReverseAddress(formatted.title, area);
          }
        }
      }
    } catch (_) {
      // Preserve the best available microdistrict fallback.
    }

    if (nominatimStreet.isNotEmpty) {
      return _formatReverseAddress(
        nominatimHouse.isEmpty
            ? nominatimStreet
            : '$nominatimStreet, $nominatimHouse',
        areaFallback,
      );
    }
    if (overpassFallback.isNotEmpty) {
      return _formatReverseAddress(overpassFallback, areaFallback);
    }
    if (areaFallback.isNotEmpty) return _formatAreaName(areaFallback);
    return 'Моё местоположение • '
        '${point.latitude.toStringAsFixed(6)}, '
        '${point.longitude.toStringAsFixed(6)}';
  }

  Future<void> _findMe() async {
    if (mounted) setState(() => _locating = true);
    try {
      final point = await _getCurrentPassengerPoint();
      if (point == null) return;
      final address = await _reverseGeocodePoint(point);
      if (!mounted) return;
      setState(() {
        _fromPoint = point;
        _from.text = address;
        _from.selection = TextSelection.collapsed(offset: _from.text.length);
      });
      _map.move(point, 16);
      await _buildRoute();
    } catch (error) {
      _message('Не удалось определить местоположение: $error');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<PlaceResult?> _pickMapPoint(bool destination) async {
    final gpsPoint = await _getCurrentPassengerPoint();
    if (!mounted) return null;
    final initial = destination
        ? (_toPoint ?? _fromPoint ?? gpsPoint ?? _shymkent)
        : (_fromPoint ?? gpsPoint ?? _shymkent);
    return Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MapPointPickerPage(
          initialPoint: initial,
          title: 'Выбор на карте',
        ),
      ),
    );
  }

  Future<void> _openMapPicker({required bool destination}) async {
    final result = await _pickMapPoint(destination);
    if (result == null || !mounted) return;
    final controller = destination ? _to : _from;
    setState(() {
      if (destination) {
        _toPoint = result.point;
        _route = const [];
      } else {
        _fromPoint = result.point;
      }
      controller.value = TextEditingValue(
        text: result.title,
        selection: TextSelection.collapsed(offset: result.title.length),
      );
    });
    _map.move(result.point, 16);
    await _buildRoute();
    if (destination && _activeOrder != null) await _syncActiveOrderDestination();
  }

  Future<void> _openRouteAddressEditor({required bool destination}) async {
    final result = await Navigator.of(context).push<RouteAddressSelection>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => RouteAddressPage(
          initialFrom: _from.text,
          initialTo: _to.text,
          initialDestination: destination,
          searchSuggestions: _fetchAddressSuggestions,
          pickOnMap: _pickMapPoint,
          getMyLocation: () async {
            final point = await _getCurrentPassengerPoint();
            if (point == null) return null;
            final address = await _reverseGeocodePoint(point);
            return PlaceResult(address, point);
          },
          passengerLocation: () => _passengerLocation ?? _fromPoint,
        ),
      ),
    );
    if (result == null || !mounted) return;
    final place = result.place;
    final controller = result.destination ? _to : _from;
    setState(() {
      controller.value = TextEditingValue(
        text: place.title,
        selection: TextSelection.collapsed(offset: place.title.length),
      );
      if (result.destination) {
        _toPoint = place.point;
        _route = const [];
      } else {
        _fromPoint = place.point;
      }
    });
    _map.move(place.point, 16);
    await _buildRoute();
    if (result.destination && _activeOrder != null) await _syncActiveOrderDestination();
  }

  Future<void> _syncActiveOrderDestination() async {
    final order = _activeOrder;
    final point = _toPoint;
    if (order == null || point == null) return;
    if (_route.length < 2) {
      if (mounted) setState(() => _orderActionMessage = 'Не удалось построить новый маршрут. Адрес водителю не отправлен.');
      return;
    }
    final repository = SupabaseBakeOrderRepository();
    try {
      final updated = await repository.updateOrderDestination(
        orderId: order.id,
        destination: BakeGeoPoint(
          latitude: point.latitude,
          longitude: point.longitude,
          address: _to.text,
        ),
        priceKzt: _fareForClass(order.vehicleClass ?? _vehicleClass),
      );
      if (mounted) setState(() {
        _activeOrder = updated;
        _orderActionMessage = null;
      });
    } catch (_) {
      if (mounted) setState(() => _orderActionMessage =          'Адрес выбран, но не удалось передать изменение водителю. Повторите попытку.');
    } finally {
      repository.close();
    }
  }

  Future<void> _buildRoute() async {
    final requestId = ++_routeRequestId;
    final start = _fromPoint;
    final end = _toPoint;
    if (start == null || end == null) return;
    setState(() => _searching = true);
    try {
      final points = <LatLng>[
        start,
        if (_addStop && _stopPoint != null) _stopPoint!,
        end,
      ];
      final coordinates = points
          .map((point) => '${point.longitude},${point.latitude}')
          .join(';');
      final uri = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '$coordinates?overview=full&geometries=geojson',
      );
      final response = await http.get(uri, headers: {
        'User-Agent': 'BakeTaxiPassenger/1.0',
      });
      if (response.statusCode != 200) {
        throw Exception('Сервис маршрутов вернул ошибку ${response.statusCode}');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final routes = data['routes'] as List<dynamic>? ?? [];
      if (routes.isEmpty) {
        _message('Маршрут не найден');
        return;
      }
      final route = routes.first as Map<String, dynamic>;
      final geometry = route['geometry'] as Map<String, dynamic>;
      final coordinatesList = geometry['coordinates'] as List<dynamic>;
      final routePoints = coordinatesList.map((pair) {
        final item = pair as List<dynamic>;
        return LatLng(
          (item[1] as num).toDouble(),
          (item[0] as num).toDouble(),
        );
      }).toList();
      final meters = (route['distance'] as num).toDouble();
      final seconds = (route['duration'] as num).toDouble();
      if (!mounted || requestId != _routeRequestId) return;
      setState(() {
        _route = routePoints;
        _routeDistanceMeters = meters;
        _distance = meters >= 1000
            ? '${(meters / 1000).toStringAsFixed(1)} км'
            : '${meters.round()} м';
        _duration = '${(seconds / 60).ceil()} мин';
      });
      if (routePoints.length > 1) {
        _map.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(routePoints),
          padding: const EdgeInsets.fromLTRB(32, 32, 32, 32),
        ));
      }
    } catch (error) {
      _message('Не удалось построить маршрут: $error');
    } finally {
      if (mounted && requestId == _routeRequestId) {
        setState(() => _searching = false);
      }
    }
  }

  int _roundFareTo50(num value) => (value / 50).ceil() * 50;

  // 250 ₸ is the pickup fee; distance is charged separately at 100 ₸/km.
  double get _economyFareRaw =>
      (250.0 + (_routeDistanceMeters / 1000 * 100)).toDouble();

  int get _economyFare => math.max(450, _roundFareTo50(_economyFareRaw));

  int _fareForClass(String vehicleClass) {
    final config = _tariffConfig[vehicleClass];
    if (config != null) {
      final base = (config['base_price_kzt'] as num?)?.toDouble() ?? 250;
      final perKm = (config['per_km_kzt'] as num?)?.toDouble() ?? 100;
      final minimum = (config['minimum_price_kzt'] as num?)?.toDouble() ?? 450;
      final multiplier = (config['multiplier'] as num?)?.toDouble() ?? 1;
      final distanceKm = _routeDistanceMeters / 1000;
      final surge = _service == BakeServiceType.freight ? 1.0 : _surgeMultiplier;
      final total = (base + distanceKm * perKm) * multiplier * surge;
      return _roundFareTo50(math.max(minimum, total).round());
    }
    final economyRaw = _economyFareRaw * _surgeMultiplier;
    switch (vehicleClass) {
      case 'Комфорт':
        return _roundFareTo50(math.max(550, economyRaw * 1.25));
      case 'Бизнес':
      case 'Комфорт+':
        return math.max(700, _roundFareTo50(math.max(700, economyRaw * 1.5)));
      default:
        return _roundFareTo50(math.max(450, _economyFareRaw * _surgeMultiplier));
    }
  }

  String _tariffPriceLabel(String vehicleClass) => '${_fareForClass(vehicleClass)} ₸';

  int get _fare => _fareForClass(_vehicleClass);

  String get _serviceTitle => switch (_service) {
        BakeServiceType.cityTaxi => 'Такси',
        BakeServiceType.parcel => 'Доставка',
        BakeServiceType.freight => 'Грузовой',
        BakeServiceType.intercity => 'Межгород',
        BakeServiceType.towTruck => 'Эвакуатор',
        BakeServiceType.mobileTire => 'Шиномонтаж',
      };

  Future<void> _showSoonService(String title) async {
    await showDialog<void>(context: context, builder: (dialogContext) => AlertDialog(
      title: Text('Услуга «$title» скоро подключается'),
      content: Text('Услуга «$title» скоро подключается в Шымкенте. Мы уже регистрируем проверенных мастеров — совсем скоро вы сможете вызвать помощь в 1 клик'),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Понятно'))],
    ));
  }

  Future<void> _openTariff(String title, String asset, String price) async {
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => TariffDetailPage(
          title: title,
          asset: asset,
          price: price,
          selected: _vehicleClass == title,
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(() {
        _vehicleClass = selected;
        _service = BakeServiceType.cityTaxi;
      });
    }
  }

  Future<void> _openServicePicker(BakeServiceType service) async {
    if (service == BakeServiceType.freight) {
      await _loadEnabledTariffs();
    }
    if (service == BakeServiceType.intercity && !_isTariffEnabled('Межгород')) {
      await _showSoonService('Межгород');
      return;
    }
    if (service == BakeServiceType.intercity) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const IntercityPage()),
      );
      return;
    }
    final selected = await Navigator.of(context).push<(BakeServiceType, String?)>(
      MaterialPageRoute(
        builder: (_) => ServiceSelectionPage(initialService: service, tariffs: _tariffConfig),
      ),
    );
    if (selected != null && mounted) {
      setState(() {
        _service = selected.$1;
        if (selected.$2 != null) {
          _vehicleClass = selected.$2!;
          _note.text = '${selected.$2}: ';
        }
      });
    }
  }

  Future<bool> _ensurePassengerContact() async {
    final prefs = await SharedPreferences.getInstance();
    final savedName = (prefs.getString('bake_passenger_name') ?? '').trim();
    final savedPhone = (prefs.getString('bake_passenger_phone') ?? '').trim();
    final savedPhoneDigits = savedPhone.replaceAll(RegExp(r'\D'), '');
    if (savedName.isNotEmpty &&
        savedPhoneDigits.length >= 7 &&
        savedPhoneDigits.length <= 24) {
      return true;
    }
    final nameController = TextEditingController(
      text: prefs.getString('bake_passenger_name') ?? '',
    );
    final phoneController = TextEditingController(
      text: prefs.getString('bake_passenger_phone') ?? '',
    );
    String? validationError;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(passengerText(
            dialogContext,
            'Контактные данные для заказа',
            'Тапсырысқа арналған байланыс деректері',
          )),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                textCapitalization: TextCapitalization.words,
                onChanged: (value) {
                  unawaited(prefs.setString('bake_passenger_name', value.trim()));
                },
                decoration: InputDecoration(
                  labelText: passengerText(dialogContext, 'Ваше имя', 'Атыңыз'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneController,
                keyboardType: TextInputType.phone,
                onChanged: (value) {
                  unawaited(prefs.setString('bake_passenger_phone', value.trim()));
                },
                decoration: InputDecoration(
                  labelText: passengerText(dialogContext, 'Номер телефона', 'Телефон нөмірі'),
                ),
              ),
              if (validationError != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    validationError!,
                    style: const TextStyle(color: Colors.red, fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(passengerText(dialogContext, 'Отмена', 'Болдырмау')),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameController.text.trim();
                final phone = phoneController.text.trim();
                final digits = phone.replaceAll(RegExp(r'\D'), '');
                if (name.isEmpty || digits.length < 7 || digits.length > 24) {
                  setDialogState(() {
                    validationError = passengerText(
                      dialogContext,
                      'Введите имя и корректный номер телефона',
                      'Атыңызды және дұрыс телефон нөмірін енгізіңіз',
                    );
                  });
                  return;
                }
                await prefs.setString('bake_passenger_name', name);
                await prefs.setString('bake_passenger_phone', phone);
                if (dialogContext.mounted) Navigator.pop(dialogContext, true);
              },
              child: Text(passengerText(dialogContext, 'Сохранить', 'Сақтау')),
            ),
          ],
        ),
      ),
    );
    final name = nameController.text.trim();
    final phone = phoneController.text.trim();
    nameController.dispose();
    phoneController.dispose();
    if (accepted != true) return false;
    await prefs.setString('bake_passenger_name', name);
    await prefs.setString('bake_passenger_phone', phone);
    return true;
  }

  Future<void> _pickCargoPhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.camera_alt_outlined),
            title: const Text('Сфотографировать груз'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Выбрать из галереи'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (source == null) return;
    try {
      final image = await ImagePicker().pickImage(
        source: source,
        imageQuality: 82,
        maxWidth: 1920,
        maxHeight: 1920,
      );
      if (image == null || !mounted) return;
      final bytes = await image.readAsBytes();
      if (bytes.length > 8 * 1024 * 1024) {
        _message('Фото должно быть не больше 8 МБ');
        return;
      }
      setState(() {
        _cargoPhoto = image;
        _cargoPhotoUrl = null;
      });
    } catch (error) {
      _message('Не удалось открыть фото: $error');
    }
  }

  Future<String> _uploadCargoPhoto() async {
    final image = _cargoPhoto;
    if (image == null) throw Exception('Добавьте фотографию груза');
    final userId = Supabase.instance.client.auth.currentUser?.id;
    if (userId == null) throw Exception('Нет активной сессии пассажира');
    final extension = switch (image.mimeType) {
      'image/png' => 'png',
      'image/webp' => 'webp',
      _ => 'jpg',
    };
    final contentType = switch (extension) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => 'image/jpeg',
    };
    final path = '$userId/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await Supabase.instance.client.storage
        .from('taxi-cargo-photos')
        .uploadBinary(
          path,
          await image.readAsBytes(),
          fileOptions: FileOptions(
            contentType: contentType,
            cacheControl: '3600',
            upsert: false,
          ),
        );
    return Supabase.instance.client.storage
        .from('taxi-cargo-photos')
        .getPublicUrl(path);
  }

  Future<void> _submitOrder() async {
    if (_service == BakeServiceType.freight) await _loadEnabledTariffs();
    if (_service == BakeServiceType.freight && _tariffConfig[_vehicleClass]?['service'] != 'freight') {
      _message('Нет активного тарифа Газели. Выберите доступный тариф.'); return;
    }
    if (_enabledPaymentMethods.isEmpty || !_enabledPaymentMethods.contains(_payment)) {
      _message('Выберите доступный способ оплаты');
      return;
    }
    if (!_isTariffEnabled(_vehicleClass)) {
      await _showSoonService(_vehicleClass);
      return;
    }
    if (_fromPoint == null || _toPoint == null) {
      _message('Укажите адреса отправления и назначения');
      return;
    }
    final cargoWeight = _service == BakeServiceType.freight ? double.tryParse(_cargoWeight.text.trim().replaceAll(',','.')) : null;
    final cargoVolume = _service == BakeServiceType.freight ? double.tryParse(_cargoVolume.text.trim().replaceAll(',','.')) : null;
    if (_service == BakeServiceType.freight && (cargoWeight == null || cargoVolume == null || cargoWeight <= 0 || cargoVolume <= 0)) { _message('Укажите положительный вес и объём груза'); return; }
    if (_service == BakeServiceType.freight && _cargoPhoto == null && (_cargoPhotoUrl == null || _cargoPhotoUrl!.isEmpty)) { _message('Добавьте обязательную фотографию груза'); return; }
    final selectedGazelle = _tariffConfig[_vehicleClass];
    if (_service == BakeServiceType.freight && selectedGazelle != null &&
        (cargoWeight! > (selectedGazelle['max_weight_kg'] as num).toDouble() || cargoVolume! > (selectedGazelle['max_volume_m3'] as num).toDouble())) { _message('Груз превышает лимиты выбранного тарифа'); return; }
    if (!await ensurePassengerPhoneVerified(context)) return;
    if (!await _ensurePassengerContact()) return;
    setState(() => _sending = true);
    final repository = SupabaseBakeOrderRepository();
    try {
      final prefs = await SharedPreferences.getInstance();
      final passengerName = prefs.getString('bake_passenger_name') ?? '';
      final passengerPhone = prefs.getString('bake_passenger_phone') ?? '';
      if (_service == BakeServiceType.freight) {
        _cargoPhotoUrl ??= await _uploadCargoPhoto();
      }
      final order = await repository.createOrder(BakeOrderRequest(
        id: 'bake-${DateTime.now().microsecondsSinceEpoch}',
        service: _service,
        pickup: BakeGeoPoint(
          latitude: _fromPoint!.latitude,
          longitude: _fromPoint!.longitude,
          address: _from.text,
        ),
        destination: BakeGeoPoint(
          latitude: _toPoint!.latitude,
          longitude: _toPoint!.longitude,
          address: _to.text,
        ),
        stops: _addStop && _stopPoint != null
            ? [
                BakeGeoPoint(
                  latitude: _stopPoint!.latitude,
                  longitude: _stopPoint!.longitude,
                  address: _stop.text,
                ),
              ]
            : const [],
        createdAt: DateTime.now(),
        vehicleClass: _service == BakeServiceType.intercity ? null : _vehicleClass,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        passengerName: passengerName.isEmpty ? null : passengerName,
        passengerPhone: passengerPhone.isEmpty ? null : passengerPhone,
        priceKzt: _fare,
        cargoWeightKg: cargoWeight,
        cargoVolumeM3: cargoVolume,
        routeDistanceKm: _routeDistanceMeters > 0 ? _routeDistanceMeters / 1000 : null,
        cargoPhotoUrl: _service == BakeServiceType.freight ? _cargoPhotoUrl : null,
        paymentMethod: _payment,
        boostCount: 0,
      ));
      await prefs.setString('active_order_id', order.id);
      await prefs.setString('jibek_passenger_active_order_id', order.id);
      if (mounted) {
        setState(() => _activeOrder = order);
        _startOrderRefresh();
        unawaited(_refreshActiveTripEstimate(order));
      }
      final history = prefs.getStringList('bake_taxi_order_history') ?? <String>[];
      history.insert(0, jsonEncode(order.toJson()));
      await prefs.setStringList(
        'bake_taxi_order_history',
        history.take(30).toList(growable: false),
      );
      if (mounted) setState(() => _orderActionMessage = null);
    } catch (error) {
      if (mounted) setState(() => _orderActionMessage = 'Не удалось отправить заказ. Проверьте соединение и повторите попытку.');
    } finally {
      repository.close();
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _routeAddressButton({
    required String label,
    required String value,
    required bool destination,
    Widget? trailing,
  }) => Material(
        color: const Color(0xFFF5F7FA),
        borderRadius: BorderRadius.circular(15),
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          onTap: () => _openRouteAddressEditor(destination: destination),
          child: Container(
            constraints: const BoxConstraints(minHeight: 58),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: Row(children: [
              Icon(
                destination ? Icons.location_on_rounded : Icons.trip_origin_rounded,
                color: destination
                    ? const Color(0xFFD83232)
                    : const Color(0xFF159447),
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(label, style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF64748B),
                      fontWeight: FontWeight.w700,
                    )),
                    const SizedBox(height: 2),
                    Text(
                      value.trim().isEmpty
                          ? (destination ? 'Куда поедем?' : 'Моё местоположение')
                          : value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        color: Color(0xFF172B3A),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) trailing,
              const Icon(Icons.chevron_right_rounded, color: Color(0xFF64748B)),
            ]),
          ),
        ),
      );

  Widget _addressField({
    required String label, required TextEditingController controller,
    required IconData icon, required Color color, required VoidCallback onSearch,
    required ValueChanged<String> onChanged,
    String hintText = 'Улица, дом или место',
    Widget? trailing,
  }) => Container(
    margin: const EdgeInsets.symmetric(vertical: 9),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(color: const Color(0xFFF5F7FA), borderRadius: BorderRadius.circular(15), border: Border.all(color: const Color(0xFFE2E8F0))),
    child: Row(children: [
      Icon(icon, color: color, size: 22), const SizedBox(width: 8),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: color)),
        TextField(controller: controller, textInputAction: TextInputAction.search, onChanged: onChanged, onSubmitted: (_) => onSearch(), minLines: 3, maxLines: 4,
          style: const TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700),
          decoration: InputDecoration(hintText: hintText, isDense: true, border: InputBorder.none, contentPadding: const EdgeInsets.symmetric(vertical: 12))),
      ])),
      if (trailing != null) trailing,
      IconButton(onPressed: _searching ? null : onSearch, tooltip: 'Найти адрес', icon: const Icon(Icons.search_rounded, size: 22)),
    ]),
  );

  String _tariffAsset(String title) => switch (title) {
    'Эконом' => 'econom.png',
    'Комфорт' => 'comfort.png',
    'Комфорт+' => 'business.png',
    'Минивэн' => 'minivan.png',
    'Трезвый водитель' => 'sober_driver.svg',
    'Курьер (Мопед)' => 'moped.svg',
    'Доставка (Авто)' => 'delivery.png',
    'Грузовой' => 'cargo.png',
    'Эвакуатор' => 'tow.png',
    'Шиномонтаж' => 'tire.png',
    'Межгород' => 'intercity.png',
    _ => 'econom.png',
  };

  Widget _tariffCard(String title, String asset, String price) {
    final selected = _vehicleClass == title;
    final isEnabled = _isTariffEnabled(title);
    return GestureDetector(
      onTap: () {
        if (title == 'Грузовой') {
          _openServicePicker(BakeServiceType.freight);
          return;
        }
        if (!isEnabled) {
          _showSoonService(title);
          return;
        }
        if (_service == BakeServiceType.cityTaxi) {
          _openTariff(title, asset, price);
        } else {
          setState(() {
            _service = switch (title) {
              'Курьер (Мопед)' || 'Доставка (Авто)' => BakeServiceType.parcel,
              'Грузовой' => BakeServiceType.freight,
              'Эвакуатор' => BakeServiceType.towTruck,
              'Шиномонтаж' => BakeServiceType.mobileTire,
              _ => _service,
            };
            _vehicleClass = title;
            _note.text = '$title: ';
          });
        }
      },
      child: Container(
        width: 124,
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFFFF8DD) : const Color(0xFFF5F6F8),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: selected ? const Color(0xFFFFC928) : const Color(0xFFE4E7EC),
            width: selected ? 2 : 1,
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Center(
              child: asset.endsWith('.svg')
                  ? SvgPicture.asset('assets/cars/$asset', fit: BoxFit.contain,
                      placeholderBuilder: (_) => const Icon(Icons.directions_car_rounded, size: 42, color: Color(0xFF475569)))
                  : Image.asset('assets/cars/$asset', fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Icon(Icons.directions_car_rounded, size: 42, color: Color(0xFF475569))),
            ),
          ),
          SizedBox(height: 30, child: Text(title, maxLines: 2, softWrap: true,
              overflow: TextOverflow.visible,
              style: const TextStyle(fontSize: 11, height: 1.05, fontWeight: FontWeight.w900))),
          if (!isEnabled) Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(color: const Color(0xFFFFE7A3), borderRadius: BorderRadius.circular(8)),
            child: const Text('Скоро', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF805900))),
          ),
          const SizedBox(height: 3),
          Text(price, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
        ]),
      ),
    );
  }

  Widget _categoryChip(String title, IconData icon, BakeServiceType service) {
    final active = service == BakeServiceType.towTruck
        ? (_service == BakeServiceType.towTruck || _service == BakeServiceType.mobileTire)
        : _service == service;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: active ? const Color(0xFF263445) : const Color(0xFFF1F3F5),
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            if (service == BakeServiceType.intercity ||
                service == BakeServiceType.freight) {
              _openServicePicker(service);
              return;
            }
            setState(() {
              _service = service;
              final first = _visibleTariffs;
              if (first.isNotEmpty && !first.contains(_vehicleClass)) {
                _vehicleClass = first.first;
                _note.text = '';
              }
            });
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 19, color: active ? Colors.white : const Color(0xFF263445)),
              const SizedBox(width: 7),
              Text(title, style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : const Color(0xFF263445),
              )),
            ]),
          ),
        ),
      ),
    );
  }

  LatLng? get _animatedDriverPosition {    final from = _driverMarkerFrom;
    final to = _driverMarkerTo;
    if (to == null) return null;
    if (from == null) return to;    final t = _driverMarkerController.value;
    return LatLng(
      from.latitude + (to.latitude - from.latitude) * t,
      from.longitude + (to.longitude - from.longitude) * t,
    );
  }

  double get _animatedDriverBearing {
    final delta = ((_driverBearingTo - _driverBearingFrom + 540) % 360) - 180;
    return (_driverBearingFrom + delta * _driverMarkerController.value) % 360;
  }

  void _updateDriverMarker(BakeOrderRequest order) {
    final latitude = order.driverLat;
    final longitude = order.driverLon;
    if (latitude == null || longitude == null ||
        !latitude.isFinite || !longitude.isFinite ||
        latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) return;
    final current = _animatedDriverPosition ?? LatLng(latitude, longitude);
    _driverMarkerFrom = current;
    _driverMarkerTo = LatLng(latitude, longitude);
    _driverBearingFrom = _animatedDriverBearing;
    _driverBearingTo = (order.driverBearing ?? _driverBearingTo) % 360;
    _driverMarkerController.forward(from: 0);
  }

  void _clearDriverMarker() {
    _driverMarkerController.stop();
    _driverMarkerFrom = null;
    _driverMarkerTo = null;
    _driverToPickupKm = null;
    _driverToPickupMinutes = null;
    _lastDriverPickupEstimateAt = null;
    _lastDriverPickupEstimateKey = null;
  }

  Future<void> _refreshActiveTripEstimate(BakeOrderRequest order) async {
    try {
      final coordinates = '${order.pickup.longitude},${order.pickup.latitude};${order.destination.longitude},${order.destination.latitude}';
      final uri = Uri.https('router.project-osrm.org', '/route/v1/driving/$coordinates', {
        'overview': 'false', 'steps': 'false',
      });
      final response = await http.get(uri, headers: const {
        'User-Agent': 'BakeTaxiPassenger/1.0',
      }).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final routes = data['routes'] as List<dynamic>? ?? const [];
      if (routes.isEmpty) return;
      final route = routes.first as Map<String, dynamic>;
      final meters = (route['distance'] as num?)?.toDouble();
      final seconds = (route['duration'] as num?)?.toDouble();
      if (meters == null || seconds == null || !meters.isFinite || !seconds.isFinite) return;
      if (!mounted || _activeOrder?.id != order.id) return;
      setState(() {
        _activeTripKm = meters / 1000;
        _activeTripMinutes = (seconds / 60).ceil();
      });
    } catch (error) {
      debugPrint('Active trip estimate failed: $error');
    }
  }

  Future<void> _refreshDriverToPickupEstimate(BakeOrderRequest order) async {
    if (!{
      BakeOrderStatus.accepted,
      BakeOrderStatus.driverArriving,
    }.contains(order.status)) {
      if (_driverToPickupKm != null || _driverToPickupMinutes != null) {
        if (mounted) setState(() {
          _driverToPickupKm = null;
          _driverToPickupMinutes = null;
        });
      }
      return;
    }
    final lat = order.driverLat;
    final lon = order.driverLon;
    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite ||
        lat < -90 || lat > 90 || lon < -180 || lon > 180) return;
    final driverPoint = LatLng(lat, lon);
    final key = '${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}';
    final lastAt = _lastDriverPickupEstimateAt;
    if (_lastDriverPickupEstimateKey == key && lastAt != null &&
        DateTime.now().difference(lastAt) < const Duration(seconds: 12)) return;
    if (lastAt != null &&
        DateTime.now().difference(lastAt) < const Duration(seconds: 8)) return;
    _lastDriverPickupEstimateAt = DateTime.now();
    _lastDriverPickupEstimateKey = key;
    try {
      final coordinates = '${lon},${lat};${order.pickup.longitude},${order.pickup.latitude}';
      final uri = Uri.https('router.project-osrm.org', '/route/v1/driving/$coordinates', {
        'overview': 'false',
        'steps': 'false',
      });
      final response = await http.get(uri, headers: const {
        'User-Agent': 'BakeTaxiPassenger/1.0',
      }).timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final routes = data['routes'] as List<dynamic>? ?? const [];
      if (routes.isEmpty) return;
      final route = routes.first as Map<String, dynamic>;
      final meters = (route['distance'] as num?)?.toDouble();
      final seconds = (route['duration'] as num?)?.toDouble();
      if (meters == null || seconds == null || !meters.isFinite || !seconds.isFinite) return;
      if (!mounted || _activeOrder?.id != order.id) return;
      setState(() {
        _driverToPickupKm = meters / 1000;
        _driverToPickupMinutes = (seconds / 60).ceil();
      });
    } catch (error) {
      debugPrint('Driver-to-pickup estimate failed: $error');
    }
  }

  String get _driverToPickupLabel =>
      _driverToPickupKm == null || _driverToPickupMinutes == null
          ? 'Рассчитываем маршрут…'
          : '~${_driverToPickupKm!.toStringAsFixed(1)} км • ~$_driverToPickupMinutes мин';

  Widget _mapView() {
    final markers = <Marker>[
      ..._onlineDriverMarkers(),
      if (_fromPoint != null)
        Marker(
          point: _fromPoint!,
          width: 38,
          height: 38,
          child: const Icon(Icons.location_on_rounded, color: Color(0xFF159447), size: 36),
        ),
      if (_stopPoint != null && _addStop)
        Marker(
          point: _stopPoint!,
          width: 36,
          height: 36,
          child: const Icon(Icons.location_on_rounded, color: Colors.orange, size: 34),
        ),
      if (_toPoint != null)
        Marker(
          point: _toPoint!,
          width: 40,
          height: 40,
          child: const Icon(Icons.location_on_rounded, color: Color(0xFFD83232), size: 40),
        ),
      for (final segment in _trafficSegments)
        if (segment['level'] == 'closed')
          Marker(
            point: LatLng(
              (segment['lat'] as num).toDouble(),
              (segment['lng'] as num).toDouble(),
            ),
            width: 30,
            height: 30,
            child: const Icon(Icons.block_rounded, color: Color(0xFF7B1FA2), size: 27),
          ),
      if (_passengerLocation != null)
        Marker(
          point: _passengerLocation!,
          width: 42,
          height: 42,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF1677E8), width: 2),
              boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 5)],
            ),
            child: const Icon(Icons.person_pin_circle_rounded, color: Color(0xFF1677E8), size: 34),
          ),
        ),
      if (_activeOrder != null &&
          _activeOrder!.status != BakeOrderStatus.completed &&
          _activeOrder!.status != BakeOrderStatus.cancelled &&
          _animatedDriverPosition != null)
        Marker(
          point: _animatedDriverPosition!,
          width: 52,
          height: 52,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFFE3BD70), width: 2.5),
              boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6)],
            ),
            child: Transform.rotate(
              angle: _animatedDriverBearing * math.pi / 180,
              child: const Icon(Icons.local_taxi_rounded, color: Color(0xFF10243A), size: 34),
            ),
          ),
        ),
    ];
    return ClipRect(
      child: Stack(children: [
        FlutterMap(
          mapController: _map,
          options: MapOptions(initialCenter: _shymkent, initialZoom: 14.5, onTap: (_, __) => _openMapPicker(destination: true)),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'kz.baketaxi.client',
              keepBuffer: 4,
            ),
            if (_trafficSegments.isNotEmpty)
              PolylineLayer(polylines: [
                for (final segment in _trafficSegments)
                  if (segment['to_lat'] is num && segment['to_lng'] is num)
                    Polyline(
                      points: [
                        LatLng((segment['lat'] as num).toDouble(), (segment['lng'] as num).toDouble()),
                        LatLng((segment['to_lat'] as num).toDouble(), (segment['to_lng'] as num).toDouble()),
                      ],
                      strokeWidth: 7,
                      color: _trafficColor(segment),
                    ),
              ]),
            if (_route.length > 1)
              PolylineLayer(polylines: [
                Polyline(
                  points: _route,
                  strokeWidth: 5,
                  color: const Color(0xFF1769D2),
                  borderStrokeWidth: 2,
                  borderColor: Colors.white,
                ),
              ]),
            MarkerLayer(markers: markers),
          ],
        ),
        Positioned(
          left: 12,
          top: 12,
          child: FloatingActionButton.small(
            heroTag: 'passenger_profile_menu',
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF172B3A),
            onPressed: _openPassengerMenu,
            child: const Icon(Icons.menu_rounded),
          ),
        ),
        if (_toPoint != null && _route.length > 1) ...[
          Positioned(
            left: 12,
            top: 62,
            child: _mapLabel(passengerText(context, 'Подача', 'Көлік келуі'), '2 мин', Icons.local_taxi_rounded),
          ),
          Positioned(
            right: 12,
            top: 12,
            child: _mapLabel(_duration, _distance, Icons.route_rounded),
          ),
        ],
        if (_onlineDrivers.isNotEmpty &&
            (_activeOrder == null || _activeOrder!.status == BakeOrderStatus.searching))
          Positioned(
            left: 12,
            bottom: 12,
            child: _mapLabel(passengerText(context, 'Машины на линии', 'Жолдағы көліктер'), '${_onlineDrivers.length}', Icons.local_taxi_rounded),
          ),
        Positioned(
          right: 12,
          bottom: 12,
          child: FloatingActionButton.small(
            heroTag: 'locate_me',
            backgroundColor: Colors.white,
            foregroundColor: const Color(0xFF172B3A),
            onPressed: _locating ? null : _findMe,
            child: _locating
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.my_location_rounded),          ),
        ),
      ]),
    );
  }

  Widget _mapLabel(String title, String value, IconData icon) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 8)],
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 17, color: const Color(0xFF263445)),
          const SizedBox(width: 6),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
            Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
          ]),
        ]),
      );



  Future<void> _openPassengerSupportSheet(
    BuildContext profileSheetContext, {
    required String name,
    required String phone,
  }) async {
    Navigator.pop(profileSheetContext);
    final prefs = await SharedPreferences.getInstance();
    final nameController = TextEditingController(
      text: name.isNotEmpty ? name : prefs.getString('bake_passenger_name') ?? '',
    );
    final phoneController = TextEditingController(
      text: phone.isNotEmpty ? phone : prefs.getString('bake_passenger_phone') ?? '',
    );
    final messageController = TextEditingController();
    Map<String, dynamic> contacts = {};
    try {
      final raw = await Supabase.instance.client.rpc('taxi_public_support_contacts');
      contacts = Map<String, dynamic>.from(raw as Map);
    } catch (error) {
      debugPrint('Passenger support contacts unavailable: $error');
    }
    if (!mounted) {
      nameController.dispose();
      phoneController.dispose();
      messageController.dispose();
      return;
    }
    var sending = false;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (supportContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          Future<void> sendTicket() async {
            final message = messageController.text.trim();
            if (message.isEmpty) {
              ScaffoldMessenger.of(sheetContext).showSnackBar(
                const SnackBar(content: Text('Введите сообщение')),
              );
              return;
            }
            setSheetState(() => sending = true);
            try {
              final client = Supabase.instance.client;
              if (client.auth.currentSession == null) {
                await client.auth.signInAnonymously();
              }
              await client.rpc('taxi_submit_support_ticket', params: {
                'p_sender_role': 'passenger',
                'p_sender_name': nameController.text.trim(),
                'p_sender_phone': phoneController.text.trim(),
                'p_message': message,
              });
              await client.rpc('taxi_passenger_touch', params: {
                'p_name': nameController.text.trim(),
                'p_phone': phoneController.text.trim(),
                'p_platform': kIsWeb ? 'ios_web' : 'android',
              });
              if (sheetContext.mounted) Navigator.pop(sheetContext);
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Обращение отправлено')),
                );
              }
            } catch (error) {
              if (sheetContext.mounted) {
                ScaffoldMessenger.of(sheetContext).showSnackBar(
                  SnackBar(content: Text('Ошибка отправки: $error')),
                );
              }
            } finally {
              if (sheetContext.mounted) setSheetState(() => sending = false);
            }
          }

          final supportPhone = (contacts['support_phone'] ?? '').toString().trim();
          final whatsapp = (contacts['support_whatsapp'] ?? '').toString().trim();
          final whatsappDigits = whatsapp.replaceAll(RegExp(r'[^0-9]'), '');
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                18, 18, 18, MediaQuery.viewInsetsOf(sheetContext).bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Служба поддержки',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                    const Text('Связь с диспетчером парка BAKE TAXI'),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.call_rounded, color: Color(0xFF168B45)),
                      title: const Text('Позвонить диспетчеру'),
                      subtitle: supportPhone.isEmpty ? const Text('Телефон диспетчера не настроен') : null,
                      onTap: supportPhone.isEmpty
                          ? () => ScaffoldMessenger.of(sheetContext).showSnackBar(
                                const SnackBar(content: Text('Телефон диспетчера не указан в настройках парка')),
                              )
                          : () => launchUrl(
                                Uri(scheme: 'tel', path: supportPhone),
                                mode: LaunchMode.externalApplication,
                              ),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.chat_rounded, color: Color(0xFF168B45)),
                      title: const Text('Написать в WhatsApp'),
                      subtitle: whatsappDigits.isEmpty ? const Text('WhatsApp диспетчера не настроен') : null,
                      onTap: whatsappDigits.isEmpty
                          ? () => ScaffoldMessenger.of(sheetContext).showSnackBar(
                                const SnackBar(content: Text('WhatsApp диспетчера не указан в настройках парка')),
                              )
                          : () => launchUrl(
                                Uri.parse('https://wa.me/$whatsappDigits'),
                                mode: LaunchMode.externalApplication,
                              ),
                    ),
                    const Divider(),
                    const Text('Написать обращение',
                      style: TextStyle(fontWeight: FontWeight.w900)),
                    TextField(controller: nameController,
                      decoration: const InputDecoration(labelText: 'Ваше имя')),
                    TextField(controller: phoneController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(labelText: 'Телефон')),
                    TextField(controller: messageController,
                      minLines: 3, maxLines: 5, maxLength: 4000,
                      decoration: const InputDecoration(labelText: 'Сообщение')),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: sending ? null : sendTicket,
                        child: Text(sending ? 'Отправка…' : 'Отправить обращение'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    nameController.dispose();
    phoneController.dispose();
    messageController.dispose();
  }

  Future<void> _openPassengerMenu() async {
    if (!await ensurePassengerPhoneVerified(context)) return;
    final prefs = await SharedPreferences.getInstance();
    final nameController = TextEditingController(text: prefs.getString('bake_passenger_name') ?? '');
    final phoneController = TextEditingController(text: prefs.getString('bake_passenger_phone') ?? '');
    var passengerHistory = List<String>.of(
      prefs.getStringList('bake_taxi_order_history') ?? const <String>[],
    );
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 18, 18, 18 + MediaQuery.of(sheetContext).viewInsets.bottom),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(passengerText(sheetContext, 'Профиль пассажира', 'Жолаушы профилі'), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: 14),
              TextField(
                controller: nameController,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(labelText: passengerText(sheetContext, 'Имя', 'Аты'), border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneController,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: passengerText(sheetContext, 'Телефон (+7 ...)', 'Телефон (+7 ...)'), border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () async {
                    final name = nameController.text.trim();
                    final phone = phoneController.text.trim();
                    if (name.isEmpty || phone.replaceAll(RegExp(r'\D'), '').length < 10) {
                      ScaffoldMessenger.of(sheetContext).showSnackBar(
                        const SnackBar(content: Text('Укажите имя и корректный номер телефона')),
                      );
                      return;
                    }
                    // Persist locally before closing; this does not depend on Supabase.
                    await prefs.setString('bake_passenger_name', name);
                    await prefs.setString('bake_passenger_phone', phone);
                    if (!mounted || !sheetContext.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Профиль сохранён'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                    Navigator.pop(sheetContext);
                  },
                  child: Text(passengerText(sheetContext, 'Сохранить профиль', 'Профильді сақтау')),
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.tune_rounded),
                title: Text(passengerText(sheetContext, 'Настройки языка и звука', 'Тіл және дыбыс баптаулары')),
                onTap: () {
                  Navigator.pop(sheetContext);
                  Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const PassengerSettingsPage(),
                  ));
                },
              ),
              StatefulBuilder(
                builder: (historyContext, setHistoryState) {
                  final completedHistory = passengerHistory.where((entry) {
                    try {
                      return (jsonDecode(entry) as Map)['status'] == 'completed';
                    } catch (_) {
                      return false;
                    }
                  }).toList(growable: false);

                  Future<void> removeHistoryEntry(String entry) async {
                    final confirmed = await showDialog<bool>(
                      context: historyContext,
                      builder: (dialogContext) => AlertDialog(
                        title: Text(passengerText(dialogContext, 'Удалить поездку?', 'Сапарды өшіру керек пе?')),
                        content: Text(passengerText(
                          dialogContext,
                          'Запись будет удалена только из вашей истории.',
                          'Жазба тек сіздің тарихыңыздан өшіріледі.',
                        )),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext, false),
                            child: Text(passengerText(dialogContext, 'Назад', 'Артқа')),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: Text(passengerText(dialogContext, 'Удалить', 'Өшіру')),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true) return;
                    final index = passengerHistory.indexOf(entry);
                    if (index < 0) return;
                    final updated = List<String>.of(passengerHistory)..removeAt(index);
                    await prefs.setStringList('bake_taxi_order_history', updated);
                    if (!historyContext.mounted) return;
                    setHistoryState(() => passengerHistory = updated);
                  }

                  Future<void> clearPassengerHistory() async {
                    final confirmed = await showDialog<bool>(
                      context: historyContext,
                      builder: (dialogContext) => AlertDialog(
                        title: Text(passengerText(dialogContext, 'Очистить историю?', 'Сапарлар тарихын тазалау керек пе?')),
                        content: Text(passengerText(
                          dialogContext,
                          'Все записи будут удалены только из истории пассажира. Финансовая статистика поездок не изменится.',
                          'Барлық жазбалар тек жолаушы тарихынан өшіріледі. Сапарлардың қаржылық статистикасы өзгермейді.',
                        )),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dialogContext, false),
                            child: Text(passengerText(dialogContext, 'Назад', 'Артқа')),
                          ),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: Colors.red),
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: Text(passengerText(dialogContext, 'Очистить', 'Тазалау')),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true) return;
                    await prefs.setStringList('bake_taxi_order_history', <String>[]);
                    if (!historyContext.mounted) return;
                    setHistoryState(() => passengerHistory = <String>[]);
                  }

                  return ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: Row(
                      children: [
                        Expanded(
                          child: Text('${passengerText(historyContext, 'История поездок', 'Сапарлар тарихы')} (${completedHistory.length})'),
                        ),
                        TextButton.icon(
                          onPressed: passengerHistory.isEmpty ? null : clearPassengerHistory,
                          icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                          label: Text(passengerText(historyContext, 'Очистить историю', 'Тарихты тазалау')),
                        ),
                      ],
                    ),
                    children: completedHistory.take(20).map((entry) {
                      try {
                        final data = jsonDecode(entry) as Map<String, dynamic>;
                        final from = (data['pickup'] as Map?)?['address']?.toString() ?? 'Откуда не указано';
                        final to = (data['destination'] as Map?)?['address']?.toString() ?? 'Куда не указано';
                        final price = data['priceKzt'] ?? 0;
                        final created = DateTime.tryParse(data['createdAt']?.toString() ?? '');
                        return ListTile(
                          dense: true,
                          title: Text('$from → $to', maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(
                            '${created == null ? 'Поездка' : '${created.toLocal().day.toString().padLeft(2, '0')}.${created.toLocal().month.toString().padLeft(2, '0')}.${created.toLocal().year}'} • $price ₸',
                          ),
                          trailing: IconButton(
                            tooltip: passengerText(historyContext, 'Удалить поездку', 'Сапарды өшіру'),
                            onPressed: () => removeHistoryEntry(entry),
                            icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                          ),
                        );
                      } catch (_) {
                        return const SizedBox.shrink();
                      }
                    }).toList(growable: false),
                  );
                },
              ),
              const SizedBox(height: 6),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.privacy_tip_outlined),
                title: const Text('Политика конфиденциальности'),
                onTap: () => Navigator.of(sheetContext).push(MaterialPageRoute(builder: (_) => PassengerLegalPage(title: 'Политика конфиденциальности', url: 'https://baketolegenov074-sys.github.io/Bake/privacy.html'))),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description_outlined),
                title: const Text('Пользовательское соглашение'),
                onTap: () => Navigator.of(sheetContext).push(MaterialPageRoute(builder: (_) => PassengerLegalPage(title: 'Пользовательское соглашение', url: 'https://baketolegenov074-sys.github.io/Bake/terms.html'))),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.delete_forever_outlined, color: Colors.red),
                title: const Text('Удалить аккаунт и данные', style: TextStyle(color: Colors.red)),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  final deleted = await deletePassengerAccountWithConfirmation(context);
                  if (deleted && mounted) setState(() { _activeOrder = null; });
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.support_agent_rounded),
                title: Text(Localizations.localeOf(sheetContext).languageCode == 'kk' ? 'Қолдау қызметі' : 'Служба поддержки'),
                subtitle: Text(Localizations.localeOf(sheetContext).languageCode == 'kk' ? 'BAKE TAXI диспетчерімен байланыс' : 'Связь с диспетчером парка BAKE TAXI'),
                onTap: () => _openPassengerSupportSheet(
                  sheetContext,
                  name: nameController.text.trim(),
                  phone: phoneController.text.trim(),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
    nameController.dispose();
    phoneController.dispose();
  }

  Future<void> _loadActiveOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final savedId = prefs.getString('active_order_id') ??
        prefs.getString('bake_taxi_intercity_order_id') ??
        prefs.getString('jibek_passenger_active_order_id');
    BakeOrderRequest? cachedIntercityOrder;
    final cachedRaw=prefs.getString('bake_taxi_intercity_active_order_v1');
    if(cachedRaw!=null){
      try{
        final cached=BakeOrderRequest.fromJson(
          Map<String,Object?>.from(jsonDecode(cachedRaw) as Map),
        );
        if(cached.service==BakeServiceType.intercity&&{
          BakeOrderStatus.searching,BakeOrderStatus.reserved,BakeOrderStatus.accepted,
          BakeOrderStatus.driverArriving,BakeOrderStatus.arrived,
          BakeOrderStatus.inProgress,
        }.contains(cached.status))cachedIntercityOrder=cached;
      }catch(_){}
    }
    final repository = SupabaseBakeOrderRepository();
    try {
      BakeOrderRequest? order = cachedIntercityOrder;
      if (savedId != null && savedId.isNotEmpty) {
        try {
          final fetched = await repository.getOrder(orderId: savedId);
          if (fetched.service == BakeServiceType.intercity || order == null) {
            order = fetched;
          }
        } catch (_) {
          // A stale local ID must not prevent recovery by passenger account.
        }
      }
      if (order == null || {
        BakeOrderStatus.completed,
        BakeOrderStatus.cancelled,
      }.contains(order.status)) {
        final userId = await requireBakeUserId();
        final row = await Supabase.instance.client
            .from('taxi_orders')
            .select()
            .eq('passenger_id', userId)
            .inFilter('status', [
              'new', 'searching', 'pending', 'reserved', 'accepted', 'driverArriving',
              'arrived', 'inProgress', 'in_progress',
            ])
            .order('created_at', ascending: false)
            .limit(1)
            .maybeSingle();
        if (row != null) {
          final rawStatus = row['status']?.toString() ?? 'searching';
          final normalizedStatus = switch (rawStatus) {
            'new' || 'pending' => 'searching',
            'in_progress' => 'inProgress',
            _ => rawStatus,
          };
          order = BakeOrderRequest.fromJson({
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
            'status': normalizedStatus,
            'priceKzt': row['price_kzt'],
            'boostCount': row['boost_count'],
            'driverLat': row['driver_lat'],
            'driverLon': row['driver_lon'],
            'driverBearing': row['driver_bearing'],
            'arrivedAt': row['arrived_at'],
            'fromCity': row['from_city'],
            'toCity': row['to_city'],
            'bookingMode': row['booking_mode'],
            'seatsCount': row['seats_count'],
            'paymentMethod': row['payment_method'] ?? 'cash',
          });
        }
      }
      if (!mounted) return;
      if (order == null) {
        await prefs.remove('bake_taxi_intercity_order_id');
        await prefs.remove('bake_taxi_intercity_active_order_v1');
        await prefs.remove('active_order_id');
        await prefs.remove('active_order_id');
        await prefs.remove('active_order_id');
        await prefs.remove('jibek_passenger_active_order_id');
        return;
      }
      final terminal = order.status == BakeOrderStatus.completed ||
          order.status == BakeOrderStatus.cancelled;
      if (terminal) {
        await prefs.remove('active_order_id');
        await prefs.remove('jibek_passenger_active_order_id');
        await _saveOrderToHistory(order);
      } else {
        await prefs.setString('active_order_id', order.id);
        await prefs.setString('jibek_passenger_active_order_id', order.id);
        if(order.service==BakeServiceType.intercity){
          await prefs.setString('bake_taxi_intercity_order_id',order.id);
          await prefs.setString('bake_taxi_intercity_active_order_v1',jsonEncode(order.toJson()));
        }
      }
      if (order.status == BakeOrderStatus.cancelled) {
        await _handleDriverCancelledOrder(order);
        return;
      }
      setState(() {
        _activeOrder = terminal ? null : order;
        if (terminal) {
          _activeDriverDetails = null;
          _driverDetailsOrderId = null;
        }
      });
      if (!terminal && order.service == BakeServiceType.intercity) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !Navigator.of(context).mounted) return;
          final route = ModalRoute.of(context);
          if (route?.isCurrent != true) return;
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const IntercityPage()),
          );
        });
      }
      if (!terminal && order.status == BakeOrderStatus.arrived) {
        _startArrivalCountdown(order.arrivedAt);
      }
      if (terminal) {
        _arrivalCountdownTimer?.cancel();
        _arrivalBannerTimer?.cancel();
        _arrivalBannerVisible = false;
        _clearDriverMarker();
        await _resetTripToFreshState();
      } else if ({
        BakeOrderStatus.searching,
        BakeOrderStatus.accepted,
        BakeOrderStatus.driverArriving,
        BakeOrderStatus.arrived,
        BakeOrderStatus.inProgress,
      }.contains(order.status)) {
        _updateDriverMarker(order);
        unawaited(_refreshActiveTripEstimate(order));
        unawaited(_refreshDriverToPickupEstimate(order));
        if (order.status != BakeOrderStatus.searching) {
          unawaited(_loadActiveDriverDetails(order));
        }
        _startOrderRefresh();
        _startOnlineDriversRefresh();
        unawaited(_startOrderChatWatch(order));
      } else {
        _clearDriverMarker();
      }
    } catch (error) {
      debugPrint('Active passenger order restore failed: $error');
      final cached=cachedIntercityOrder;
      if(mounted&&cached!=null){
        setState(()=>_activeOrder=cached);
        _startOrderRefresh();
      }
    } finally {
      repository.close();
    }
  }

  void _startArrivalCountdown(DateTime? arrivedAt) {
    _arrivalCountdownTimer?.cancel();
    final start = arrivedAt?.toUtc() ?? DateTime.now().toUtc();
    final elapsed = DateTime.now().toUtc().difference(start).inSeconds;
    _arrivalSecondsRemaining = (180 - elapsed).clamp(0, 180);
    _arrivalCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _activeOrder?.status != BakeOrderStatus.arrived) {
        _arrivalCountdownTimer?.cancel();
        return;
      }
      final seconds = (180 - DateTime.now().toUtc().difference(start).inSeconds).clamp(0, 180);
      if (seconds != _arrivalSecondsRemaining) {
        setState(() => _arrivalSecondsRemaining = seconds);
      }
      if (seconds == 0) _arrivalCountdownTimer?.cancel();
    });
  }

  void _showDriverArrivedBanner() {
    if (!mounted) return;
    _startArrivalCountdown(_activeOrder?.arrivedAt);
    _arrivalBannerTimer?.cancel();
    setState(() => _arrivalBannerVisible = true);
    unawaited(_playOrderStatusSound());
    _arrivalBannerTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _arrivalBannerVisible = false);
    });
  }

  void _startOrderRefresh() {
    _orderRefreshTimer?.cancel();
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    _orderRefreshTimer = Timer.periodic(const Duration(seconds: 3), (_) => _refreshActiveOrder());
  }

  Future<void> _refreshActiveOrder() async {
    final current = _activeOrder;
    if (current == null || !mounted || _refreshingActiveOrder || _cancellingOrder) return;
    _refreshingActiveOrder = true;
    final repository = SupabaseBakeOrderRepository();
    try {
      Map<String, dynamic>? assignment;
      try {
        assignment = await Supabase.instance.client.from('taxi_orders')
            .select('status,driver_id').eq('id', current.id).maybeSingle();
      } catch (_) {}
      final releasedToSearch = current.service != BakeServiceType.intercity &&
          current.status != BakeOrderStatus.searching &&
          assignment != null &&
          {'searching', 'pending'}.contains(assignment['status']?.toString()) &&
          assignment['driver_id'] == null;
      final order = releasedToSearch
          ? BakeOrderRequest.fromJson({
              ...current.toJson(),
              'status': 'searching',
              'driverLat': null,
              'driverLon': null,
              'driverBearing': null,
            })
          : await repository.getOrder(orderId: current.id);
      if (!mounted) return;
      if (releasedToSearch) {
        setState(() {
          _activeDriverDetails = null;
          _driverDetailsOrderId = null;
          _loadingDriverDetails = false;
        });
        _clearDriverMarker();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(
            content: Text('Водитель отменил заказ. Автоматически ищем другую машину...'),
            duration: Duration(seconds: 5),
          ));
        unawaited(_playOrderStatusSound());
      }
      if (order.status != current.status && !releasedToSearch) {
        if (order.status == BakeOrderStatus.arrived) {
          _showDriverArrivedBanner();
        } else {
          await _playOrderStatusSound();
        }
      }
      if (order.status == BakeOrderStatus.cancelled &&
          current.status != BakeOrderStatus.cancelled) {
        await _handleDriverCancelledOrder(order);
        return;
      }
      final terminal = order.status == BakeOrderStatus.completed ||
          order.status == BakeOrderStatus.cancelled;
      if (terminal) {
        setState(() {
          _activeOrder = null;
          _activeDriverDetails = null;
          _driverDetailsOrderId = null;
        });
        _clearDriverMarker();
        _stopOrderChatWatch();
        _orderRefreshTimer?.cancel();
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('jibek_passenger_active_order_id');
        await _saveOrderToHistory(order);
        await _resetTripToFreshState();
      } else {
        setState(() => _activeOrder = order);
        unawaited(_refreshActiveTripEstimate(order));
        if (order.status == BakeOrderStatus.arrived) {
          _startArrivalCountdown(order.arrivedAt);
        } else {
          _arrivalCountdownTimer?.cancel();
          _arrivalSecondsRemaining = 180;
        }
        if (releasedToSearch) {
          _clearDriverMarker();
        } else {
          _updateDriverMarker(order);
          unawaited(_refreshDriverToPickupEstimate(order));
        }
        if (order.status != BakeOrderStatus.searching) {
          unawaited(_loadActiveDriverDetails(order));
          unawaited(_startOrderChatWatch(order));
        }
      }
    } catch (_) {
      // Keep the last known status while the network is unavailable.
    } finally {
      repository.close();
      _refreshingActiveOrder = false;
    }
  }

  Future<void> _handleDriverCancelledOrder(BakeOrderRequest order) async {
    _orderRefreshTimer?.cancel();
    _stopOrderChatWatch();
    if (!mounted) return;
    setState(() => _activeOrder = order);
    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Заказ отменён'),
        content: const Text('Водитель отменил заказ. Хотите вызвать другую машину?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Закрыть'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Найти другого водителя'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (retry == true) {
      final repository = SupabaseBakeOrderRepository();
      try {
        final replacement = await repository.createOrder(BakeOrderRequest(
          id: 'bake-' + DateTime.now().microsecondsSinceEpoch.toString(),
          service: order.service,
          pickup: order.pickup,
          destination: order.destination,
          createdAt: DateTime.now(),
          vehicleClass: order.vehicleClass,
          note: order.note,
          stops: order.stops,
          passengerName: order.passengerName,
          passengerPhone: order.passengerPhone,
          priceKzt: order.priceKzt,
          paymentMethod: order.paymentMethod,
          boostCount: 0,
        ));
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('active_order_id', replacement.id);
        await prefs.setString('jibek_passenger_active_order_id', replacement.id);
        await _saveOrderToHistory(replacement);
        if (mounted) {
          setState(() {
            _activeOrder = replacement;
            _orderActionMessage = null;
          });
          _startOrderRefresh();
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _activeOrder = null;
            _orderActionMessage = 'Не удалось вызвать другую машину. Повторите заказ.';
          });
          await _resetTripToFreshState();
        }
      } finally {
        repository.close();
      }
    } else {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('active_order_id');
      await prefs.remove('jibek_passenger_active_order_id');
      await _saveOrderToHistory(order);
      if (mounted) {
        setState(() => _activeOrder = null);
        await _resetTripToFreshState();
      }
    }
  }

  Future<void> _resetTripToFreshState() async {
    final resetGeneration = ++_tripResetGeneration;
    ++_routeRequestId;
    _driverMarkerController.stop();

    // Clear route and destination immediately; GPS and reverse lookup continue afterwards.
    final lastKnownPoint = _passengerLocation ?? _fromPoint;
    if (mounted) {
      setState(() {
        _to.clear();
        _toPoint = null;
        _route = const [];
        _stop.clear();
        _stopPoint = null;
        _addStop = false;
        _distance = '';
        _duration = '';
        _routeDistanceMeters = 0;
        _searching = false;
        _driverMarkerFrom = null;
        _driverMarkerTo = null;
        _activeDriverDetails = null;
        _driverDetailsOrderId = null;
        if (lastKnownPoint != null) {
          _fromPoint = lastKnownPoint;
          _from.text = 'Моё местоположение';
        } else {
          _from.clear();
        }
      });
    }

    if (lastKnownPoint != null) {
      try {
        _map.move(lastKnownPoint, 16);
      } catch (_) {
        // The map controller may not be attached yet.
      }
    }

    LatLng? point;
    try {
      point = await _getCurrentPassengerPoint();
    } catch (_) {      point = lastKnownPoint;
    }
    if (!mounted || resetGeneration != _tripResetGeneration || point == null) return;
    final freshPoint = point;
    setState(() {
      _passengerLocation = freshPoint;
      _fromPoint = freshPoint;
      _from.text = 'Моё местоположение';
    });
    try {
      _map.move(freshPoint, 16);
    } catch (_) {
      // The map controller may not be attached yet.
    }

    // Do not wait for reverse geocoding before restoring the clean order form.
    final address = await _reverseGeocodePoint(freshPoint);
    if (!mounted || resetGeneration != _tripResetGeneration) return;
    setState(() {
      _from.value = TextEditingValue(
        text: address,
        selection: TextSelection.collapsed(offset: address.length),
      );
    });
  }

  Future<void> _saveOrderToHistory(BakeOrderRequest order) async {
    final prefs = await SharedPreferences.getInstance();
    final history = prefs.getStringList('bake_taxi_order_history') ?? <String>[];
    final updated = <String>[jsonEncode(order.toJson())];
    for (final item in history) {
      try {
        final decoded = jsonDecode(item);
        if (decoded is Map && decoded['id']?.toString() == order.id) continue;
      } catch (_) {}
      updated.add(item);
    }
    await prefs.setStringList(
      'bake_taxi_order_history',
      updated.take(30).toList(growable: false),
    );
  }

  Future<void> _cancelActiveOrder() async {
    final order = _activeOrder;
    if (order == null || _cancellingOrder) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Отменить заказ?'),
        content: Text(order.status == BakeOrderStatus.inProgress
            ? 'Поездка уже началась. Отправить отмену водителю?'
            : 'Отменить текущий поиск или заказ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Назад'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Отменить заказ'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _cancellingOrder = true);
    final repository = SupabaseBakeOrderRepository();
    try {
      final cancelled = await repository.updateOrderStatus(
        orderId: order.id,
        status: BakeOrderStatus.cancelled,
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('jibek_passenger_active_order_id');
      await _saveOrderToHistory(cancelled);
      _orderRefreshTimer?.cancel();
      _stopOrderChatWatch();
      _clearDriverMarker();
      if (mounted) {
        setState(() => _activeOrder = null);
        await _resetTripToFreshState();
        _message('Заказ отменён. Можно оформить новый заказ');
      }
    } catch (error) {
      _message('Не удалось отменить заказ: $error');
      await _refreshActiveOrder();
    } finally {
      repository.close();
      if (mounted) setState(() => _cancellingOrder = false);
    }
  }

  String _activeOrderStatusTitle(BuildContext context, BakeOrderStatus status) => switch (status) {
        BakeOrderStatus.draft => passengerText(context, 'Черновик', 'Жоба'),
        BakeOrderStatus.searching => passengerText(context, 'Ищем водителя', 'Жүргізуші ізделуде'),
        BakeOrderStatus.reserved => passengerText(context, 'Водитель забронировал заказ', 'Жүргізуші тапсырысты брондады'),
        BakeOrderStatus.accepted => passengerText(context, 'Водитель найден', 'Жүргізуші табылды'),
        BakeOrderStatus.driverArriving => passengerText(context, 'Водитель едет к вам', 'Жүргізуші сізге келе жатыр'),
        BakeOrderStatus.arrived => passengerText(context, 'Водитель на месте! Выходите', 'Жүргізуші келді! Шығыңыз'),
        BakeOrderStatus.inProgress => passengerText(context, 'Поездка началась', 'Сапар басталды'),
        BakeOrderStatus.completed => passengerText(context, 'Поездка завершена', 'Сапар аяқталды'),
        BakeOrderStatus.cancelled => passengerText(context, 'Заказ отменён', 'Тапсырыс тоқтатылды'),
      };

  Widget _activeOrderPanel() {
    final order = _activeOrder!;
    final driver = _activeDriverDetails ?? const <String, dynamic>{};
    final driverName = driver['driver_name']?.toString().trim() ?? '';
    final driverPhone = driver['driver_phone']?.toString().trim() ?? '';
    final vehicleMake = driver['vehicle_make']?.toString().trim() ?? '';
    final vehicleColor = driver['vehicle_color']?.toString().trim() ?? '';
    final vehiclePlate = driver['vehicle_plate']?.toString().trim() ?? '';
    final canCancel = order.status != BakeOrderStatus.completed &&
        order.status != BakeOrderStatus.cancelled;
    final terminal = order.status == BakeOrderStatus.completed ||
        order.status == BakeOrderStatus.cancelled;
    final canEditDestination = !terminal;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 12, offset: Offset(0, -3))],
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(child: Container(
            width: 36, height: 4,
            decoration: BoxDecoration(color: const Color(0xFFD7DCE2), borderRadius: BorderRadius.circular(4)),
          )),
          const SizedBox(height: 18),
          Text(
            order.service == BakeServiceType.intercity &&
                    {BakeOrderStatus.reserved, BakeOrderStatus.accepted}.contains(order.status)
                ? 'Водитель принял заказ! Можете позвонить водителю'
                : order.status == BakeOrderStatus.searching
                    ? passengerText(context, 'Ищем ближайшего водителя...', 'Жақын жүргізушіні іздеп жатырмыз...')
                    : _activeOrderStatusTitle(context, order.status),
            style: TextStyle(
              fontSize: order.status == BakeOrderStatus.arrived ? 23 : 20,
              fontWeight: FontWeight.w900,
              color: order.status == BakeOrderStatus.arrived ||
                      (order.service == BakeServiceType.intercity &&
                       {BakeOrderStatus.reserved, BakeOrderStatus.accepted}.contains(order.status))
                  ? const Color(0xFF16834A) : const Color(0xFF172B3A),
            ),
          ),
          if (order.status == BakeOrderStatus.arrived) ...[
            const SizedBox(height: 8),
            Text(
              'Бесплатное ожидание: ${(_arrivalSecondsRemaining ~/ 60).toString().padLeft(2, '0')}:${(_arrivalSecondsRemaining % 60).toString().padLeft(2, '0')}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF16834A)),
            ),
          ],
          if (order.status == BakeOrderStatus.searching) ...[
            const SizedBox(height: 12),
            const LinearProgressIndicator(minHeight: 4),
            const SizedBox(height: 8),
            Text(passengerText(context, 'Тариф: ', 'Тариф: ') + (order.vehicleClass ?? 'Эконом'), style: const TextStyle(fontSize: 13)),
          ],
          if (_orderActionMessage != null) ...[
            const SizedBox(height: 8),
            Text(_orderActionMessage!, style: const TextStyle(color: Colors.red, fontSize: 12)),
          ],
          const SizedBox(height: 8),
          Text('${passengerText(context, 'Куда:', 'Қайда:')} ${order.destination.address ?? 'Адрес назначения'}',
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: Color(0xFF475569))),
          const SizedBox(height: 5),
          if (_activeTripKm != null && _activeTripMinutes != null)
            Text('Маршрут: ~${_activeTripKm!.toStringAsFixed(1)} км • ~$_activeTripMinutes мин',
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          if (_activeTripKm == null && _routeDistanceMeters > 0)
            Text('Маршрут: ~${(_routeDistanceMeters / 1000).toStringAsFixed(1)} км • ~${_duration.isEmpty ? 'время уточняется' : _duration}',
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          if (order.status == BakeOrderStatus.accepted ||
              order.status == BakeOrderStatus.driverArriving) ...[
            const SizedBox(height: 5),
            Text('Машина до Точки А (подача): $_driverToPickupLabel',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF1769D2))),
          ],
          const SizedBox(height: 5),
          Text('${passengerText(context, 'Стоимость:', 'Бағасы:')} ${order.priceKzt} ₸',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          if ((order.service == BakeServiceType.intercity && order.status == BakeOrderStatus.reserved) ||
              order.status == BakeOrderStatus.accepted ||
              order.status == BakeOrderStatus.driverArriving ||
              order.status == BakeOrderStatus.arrived ||
              order.status == BakeOrderStatus.inProgress) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF5F7FA),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: order.service == BakeServiceType.intercity
                  ? SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton.icon(
                        onPressed: driverPhone.isEmpty ? null : () => _callDriver(driverPhone),
                        icon: const Icon(Icons.call_rounded, size: 21),
                        label: const Text('Позвонить водителю', maxLines: 1, softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF168B50),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                        ),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(driverName.isEmpty ? passengerText(context, 'Данные водителя', 'Жүргізуші туралы мәлімет') : driverName,
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                        if (_loadingDriverDetails && _activeDriverDetails == null)
                          const Padding(padding: EdgeInsets.only(top: 6), child: LinearProgressIndicator(minHeight: 2)),
                        if (vehicleMake.isNotEmpty || vehicleColor.isNotEmpty)
                          Padding(padding: const EdgeInsets.only(top: 4),
                            child: Text([vehicleMake, vehicleColor].where((v) => v.isNotEmpty).join(' • '))),
                        if (vehiclePlate.isNotEmpty)
                          Padding(padding: const EdgeInsets.only(top: 2),
                            child: Text('${passengerText(context, 'Госномер:', 'Мемлекеттік нөмір:')} $vehiclePlate',
                                style: const TextStyle(fontWeight: FontWeight.w800))),
                        const SizedBox(height: 9),
                        Row(children: [
                          Expanded(child: OutlinedButton.icon(
                            onPressed: driverPhone.isEmpty ? null : () => _callDriver(driverPhone),
                            icon: const Icon(Icons.call_rounded, size: 18),
                            label: Text(passengerText(context, 'Позвонить', 'Қоңырау шалу')))),
                          const SizedBox(width: 8),
                          Expanded(child: FilledButton.icon(
                            onPressed: () => _openOrderChat(order),
                            icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                            label: Text(passengerText(context, 'Чат', 'Чат')))),
                        ]),
                      ],
                    ),
            ),
          ],
          const SizedBox(height: 12),
          if (canEditDestination)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _searching ? null : () => _openRouteAddressEditor(destination: true),
                icon: const Icon(Icons.edit_location_alt_outlined),
                label: Text(passengerText(context, 'Изменить адрес', 'Мекенжайды өзгерту')),
              ),
            ),
          if (canCancel)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _cancellingOrder ? null : _cancelActiveOrder,
                icon: _cancellingOrder
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.close_rounded),
                label: Text(_cancellingOrder
                    ? 'Отменяем…'
                    : order.status == BakeOrderStatus.searching
                        ? passengerText(context, 'Отменить поиск', 'Іздеуді тоқтату')
                        : passengerText(context, 'Отменить заказ', 'Тапсырысты тоқтату')),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red,
                  side: const BorderSide(color: Colors.red),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
              ),
            ),
          if (terminal)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _resetTripToFreshState,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFFC928),                  foregroundColor: const Color(0xFF172B3A),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                child: Text(passengerText(context, 'Новый заказ', 'Жаңа тапсырыс')),
              ),
            ),
          if (!canCancel && !terminal)
            Text(
              passengerText(context, 'Заказ завершён.', 'Тапсырыс аяқталды.'),
              style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _orderPanel() => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 12, offset: Offset(0, -3))],
        ),
        child: Column(children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 7, 12, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (_orderActionMessage != null) ...[
                  Text(_orderActionMessage!, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  const SizedBox(height: 6),
                ],
                Text(passengerText(context, 'Адреса поездки', 'Сапар мекенжайлары'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                Center(
                  child: Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(color: const Color(0xFFD7DCE2), borderRadius: BorderRadius.circular(4)),
                  ),
                ),
                const SizedBox(height: 5),
                _routeAddressButton(
                  label: passengerText(context, 'Откуда', 'Қайдан'),
                  value: _from.text,
                  destination: false,
                  trailing: TextButton(
                    onPressed: () => _openMapPicker(destination: false),
                    child: Text(passengerText(context, 'Карта', 'Карта'), style: const TextStyle(color: Color(0xFF1769D2), fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(height: 8),
                _routeAddressButton(
                  label: passengerText(context, 'Куда', 'Қайда'),
                  value: _to.text,
                  destination: true,
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    TextButton(
                      onPressed: () => _openMapPicker(destination: true),
                      child: Text(passengerText(context, 'Карта', 'Карта'), style: const TextStyle(color: Color(0xFF1769D2), fontWeight: FontWeight.w800)),
                    ),
                    if (_toPoint != null)
                      IconButton(
                        tooltip: 'Сбросить маршрут',
                        onPressed: _resetTripToFreshState,
                        icon: const Icon(Icons.close_rounded, size: 19),
                      ),
                  ]),
                ),
                if (_fromPoint != null && _toPoint != null && _routeDistanceMeters > 0) ...[
                  const SizedBox(height: 7),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F6FC),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Text(
                      '~${(_routeDistanceMeters / 1000).toStringAsFixed(1)} км • ~${_duration.isEmpty ? 'время уточняется' : _duration}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF1769D2)),
                    ),
                  ),
                ],
                const SizedBox(height: 5),
                if (_addStop) ...[
                  const Divider(height: 1),
                  _addressField(
                    label: 'Заезд',
                    controller: _stop,
                    icon: Icons.more_horiz,
                    color: Colors.orange,
                    onSearch: _searchStop,
                    onChanged: (_) {},
                  ),
                ],
                const SizedBox(height: 5),
                SizedBox(
                  height: 50,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    physics: const BouncingScrollPhysics(),
                    children: [
                      _categoryChip(passengerText(context, 'Такси', 'Такси'), Icons.local_taxi_rounded, BakeServiceType.cityTaxi),
                      _categoryChip(passengerText(context, 'Доставка / Груз', 'Жеткізу / Жүк'), Icons.local_shipping_rounded, BakeServiceType.freight),
                      _categoryChip(passengerText(context, 'Автопомощь', 'Автокөмек'), Icons.car_repair_rounded, BakeServiceType.towTruck),
                      _categoryChip(passengerText(context, 'Межгород', 'Қалааралық'), Icons.route_rounded, BakeServiceType.intercity),
                    ],
                  ),
                ),
                if (_service != BakeServiceType.cityTaxi) ...[
                  const SizedBox(height: 5),
                  TextField(
                    controller: _note,
                    minLines: 1,
                    maxLines: 2,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFFF5F6F8),
                      hintText: switch (_service) {
                        BakeServiceType.parcel => 'Что нужно доставить?',
                        BakeServiceType.freight => 'Опишите груз и адрес доставки',
                        BakeServiceType.towTruck => 'Автомобиль и характер поломки',
                        BakeServiceType.mobileTire => 'Размер колёс и какая нужна помощь',
                        BakeServiceType.intercity => 'Комментарий к поездке',
                        BakeServiceType.cityTaxi => 'Комментарий',
                      },
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    ),
                    style: const TextStyle(fontSize: 12),
                  ),
                  if (_service == BakeServiceType.freight) ...[
                    const SizedBox(height: 8),
                    Row(children:[
                      Expanded(child:TextField(controller:_cargoWeight,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Вес груза · кг',isDense:true))),
                      const SizedBox(width:8),
                      Expanded(child:TextField(controller:_cargoVolume,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Объём · м³',isDense:true))),
                    ]),
                    const SizedBox(height: 9),
                    if (_cargoPhoto == null)
                      OutlinedButton.icon(
                        onPressed: _sending ? null : _pickCargoPhoto,
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: const Text('Добавить фото груза · обязательно'),
                      )
                    else
                      Row(children: [
                        FutureBuilder<Uint8List>(
                          future: _cargoPhoto!.readAsBytes(),
                          builder: (context, snapshot) => ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: snapshot.hasData
                                ? Image.memory(snapshot.data!, width: 76, height: 76, fit: BoxFit.cover)
                                : const SizedBox(width: 76, height: 76, child: Center(child: CircularProgressIndicator())),
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(child: Text('Фото груза добавлено', style: TextStyle(fontWeight: FontWeight.w800))),
                        IconButton(
                          tooltip: 'Заменить фото',
                          onPressed: _sending ? null : _pickCargoPhoto,
                          icon: const Icon(Icons.edit_outlined),
                        ),
                      ]),
                  ],
                ],
                const SizedBox(height: 5),
                Row(children: [
                  Expanded(
                    child: Text(passengerText(context, 'Выберите тариф', 'Тарифті таңдаңыз'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
                  ),
                  Text(_serviceTitle, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                ]),
                const SizedBox(height: 6),
                SizedBox(
                  height: 142,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      ..._visibleTariffs.map((title) {
                        return _tariffCard(title, _tariffAsset(title), _tariffPriceLabel(title));
                      }),
                    ],
                  ),
                ),
                if (_service != BakeServiceType.cityTaxi)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('Выбрана услуга: $_serviceTitle',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                  ),
              ]),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 5, 12, 7),
            child: Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _enabledPaymentMethods.isEmpty ? null : _choosePaymentMethod,
                  icon: Icon(_payment == 'cash' ? Icons.payments_outlined : _payment == 'card' ? Icons.credit_card_rounded : Icons.account_balance_outlined, size: 15),
                  label: Text(_paymentTitle(_payment), maxLines: 1, softWrap: false, overflow: TextOverflow.clip,
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF263445),
                    side: const BorderSide(color: Color(0xFFD9DEE5)),
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 9),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _sending || _searching ? null : _submitOrder,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFFC928),
                    foregroundColor: const Color(0xFF172B3A),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  child: _sending
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text('${passengerText(context, 'Заказать', 'Тапсырыс беру')} • $_fare ₸', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
                ),
              ),
            ]),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFF4F6F8),
        body: SafeArea(
          child: Stack(children: [
            LayoutBuilder(builder: (context, constraints) {
              final mapHeight = constraints.maxHeight * 0.55;
              return Column(children: [
                SizedBox(height: mapHeight, width: double.infinity, child: Stack(fit: StackFit.expand, children: [
                  _mapView(),
                ])),
                Expanded(child: _activeOrder == null ? _orderPanel() : _activeOrderPanel()),
              ]);
            }),
            if (_activeOrder?.service == BakeServiceType.intercity)
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                child: Material(
                  color: const Color(0xFF172B3A),
                  borderRadius: BorderRadius.circular(13),
                  elevation: 5,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(13),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const IntercityPage()),
                    ),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                      child: Row(children: [
                        Icon(Icons.route_rounded, color: Color(0xFFFFC928), size: 20),
                        SizedBox(width: 9),
                        Expanded(child: Text(
                          'Активный заказ Межгород — нажмите, чтобы открыть',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                        )),
                        Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 18),
                      ]),
                    ),
                  ),
                ),
              ),
            if (_arrivalBannerVisible)
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                child: IgnorePointer(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF16834A),
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 14, offset: Offset(0, 5))],
                    ),
                    child: const Row(children: [
                      Icon(Icons.local_taxi_rounded, color: Colors.white, size: 25),
                      SizedBox(width: 11),
                      Expanded(child: Text(
                        'Водитель подъехал и ждёт вас',
                        style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900),
                      )),
                    ]),
                  ),
                ),
              ),
            if (_chatBannerMessage != null)
              Positioned(
                top: 8,
                left: 12,
                right: 12,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      final order = _activeOrder;
                      if (order != null) unawaited(_openOrderChat(order));
                    },
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(15, 13, 14, 13),
                      decoration: BoxDecoration(
                        color: const Color(0xFF172B3A),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(color: Colors.black26, blurRadius: 14, offset: Offset(0, 5)),
                        ],
                      ),
                      child: Row(children: [
                        const Icon(Icons.chat_bubble_rounded, color: Color(0xFFFFC928), size: 23),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text(
                                'Новое сообщение от водителя',
                                style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                'Водитель: $_chatBannerMessage',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.chevron_right_rounded, color: Colors.white70),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );
}

class RouteAddressPage extends StatefulWidget {
  const RouteAddressPage({
    super.key,
    required this.initialFrom,
    required this.initialTo,
    required this.initialDestination,
    required this.searchSuggestions,
    required this.pickOnMap,
    required this.getMyLocation,
    required this.passengerLocation,
  });

  final String initialFrom;
  final String initialTo;
  final bool initialDestination;
  final Future<List<PlaceResult>> Function(String query) searchSuggestions;
  final Future<PlaceResult?> Function(bool destination) pickOnMap;
  final Future<PlaceResult?> Function() getMyLocation;
  final LatLng? Function() passengerLocation;

  @override
  State<RouteAddressPage> createState() => _RouteAddressPageState();
}

class _RouteAddressPageState extends State<RouteAddressPage> {
  late final TextEditingController _from;
  late final TextEditingController _to;
  late final FocusNode _fromFocus;
  late final FocusNode _toFocus;
  Timer? _debounce;
  bool _activeDestination = true;
  bool _loading = false;
  int _requestId = 0;
  List<PlaceResult> _suggestions = const [];
  List<PlaceResult> _recent = const [];

  TextEditingController get _activeController =>
      _activeDestination ? _to : _from;

  @override
  void initState() {
    super.initState();
    _from = TextEditingController(text: widget.initialFrom);
    _to = TextEditingController(text: widget.initialTo);
    _fromFocus = FocusNode();
    _toFocus = FocusNode();
    _activeDestination = widget.initialDestination;
    _loadRecent();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;      (_activeDestination ? _toFocus : _fromFocus).requestFocus();
      _refreshSuggestions(_activeController.text);
    });
  }
  @override
  void dispose() {
    _debounce?.cancel();
    _from.dispose();
    _to.dispose();
    _fromFocus.dispose();
    _toFocus.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final values = prefs.getStringList('bake_taxi_address_recent_v1') ?? const [];
      final parsed = <PlaceResult>[];
      for (final value in values) {
        try {
          final data = jsonDecode(value) as Map<String, dynamic>;
          final lat = (data['lat'] as num).toDouble();
          final lon = (data['lon'] as num).toDouble();
          final title = data['title']?.toString() ?? '';
          if (title.isEmpty) continue;
          parsed.add(PlaceResult(
            title,
            LatLng(lat, lon),
            subtitle: data['subtitle']?.toString() ?? '',
          ));
        } catch (_) {
          // Ignore damaged history entries.
        }
      }
      if (mounted) setState(() => _recent = parsed.take(8).toList());
    } catch (_) {
      // Search remains available if local history cannot be read.
    }
  }

  Future<void> _saveRecent(PlaceResult place) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final values = <String>[
        jsonEncode({
          'title': place.title,
          'subtitle': place.subtitle,
          'lat': place.point.latitude,
          'lon': place.point.longitude,
        }),
        ...(prefs.getStringList('bake_taxi_address_recent_v1') ?? const []),
      ];
      final unique = <String>[];
      final seen = <String>{};
      for (final value in values) {
        try {
          final data = jsonDecode(value) as Map<String, dynamic>;
          final key = '${data['title']}:${data['lat']}:${data['lon']}';
          if (seen.add(key)) unique.add(value);
        } catch (_) {
          // Skip invalid saved entries.
        }
      }
      await prefs.setStringList(
        'bake_taxi_address_recent_v1',
        unique.take(8).toList(growable: false),
      );
    } catch (_) {
      // Selection does not depend on recent-history persistence.
    }
  }

  void _refreshSuggestions(String query) {
    _debounce?.cancel();
    final requestId = ++_requestId;
    if (query.trim().length < 2) {
      setState(() {
        _suggestions = const [];
        _loading = false;
      });
      return;
    }
    setState(() {
      _suggestions = const [];
      _loading = true;
    });
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final values = await widget.searchSuggestions(query);
        if (!mounted || requestId != _requestId) return;
        setState(() {
          _suggestions = values;
          _loading = false;
        });
      } catch (_) {
        if (!mounted || requestId != _requestId) return;
        setState(() {
          _suggestions = const [];
          _loading = false;
        });
      }
    });
  }

  void _activate(bool destination) {
    setState(() {
      _activeDestination = destination;
      _suggestions = const [];
      _loading = false;
    });
    (_activeDestination ? _toFocus : _fromFocus).requestFocus();
    _refreshSuggestions(_activeController.text);
  }

  Future<void> _select(PlaceResult place) async {
    _debounce?.cancel();
    await _saveRecent(place);
    if (!mounted) return;
    Navigator.pop(
      context,
      RouteAddressSelection(destination: _activeDestination, place: place),
    );
  }

  Future<void> _chooseMap(bool destination) async {
    setState(() => _activeDestination = destination);
    final place = await widget.pickOnMap(destination);
    if (place != null && mounted) await _select(place);
  }

  Future<void> _chooseMyLocation() async {
    final place = await widget.getMyLocation();
    if (place != null && mounted) {
      setState(() {
        _activeDestination = false;
        _from.text = place.title;
      });
      await _select(place);
    }
  }

  Widget _addressInput({
    required bool destination,
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hint,
    required Color color,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    final active = _activeDestination == destination;
    return InkWell(
      onTap: () => _activate(destination),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              maxLines: 1,
              textInputAction: TextInputAction.search,
              onTap: () {
                if (!active) _activate(destination);
              },
              onChanged: (value) {
                if (_activeDestination != destination) {
                  setState(() => _activeDestination = destination);
                }
                _refreshSuggestions(value);
              },
              onSubmitted: (_) {
                if (_suggestions.isNotEmpty) _select(_suggestions.first);
              },
              style: const TextStyle(
                fontSize: 16,
                color: Color(0xFF172B3A),
                fontWeight: FontWeight.w600,
              ),
              decoration: InputDecoration(
                hintText: hint,
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            IconButton(
              tooltip: 'Очистить',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                controller.clear();
                if (_activeDestination != destination) {
                  setState(() => _activeDestination = destination);
                }
                _refreshSuggestions('');
                (destination ? _toFocus : _fromFocus).requestFocus();
              },
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF1769D2),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
              minimumSize: const Size(0, 36),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(actionLabel, style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
            )),
          ),
        ]),
      ),
    );
  }

  Widget _suggestionTile(PlaceResult place, {bool recent = false}) {
    final title = place.title.trim().isNotEmpty
        ? place.title.trim()
        : (place.subtitle.trim().isNotEmpty ? place.subtitle.trim() : 'Адрес без названия');
    final subtitle = place.subtitle.trim().isNotEmpty && place.subtitle.trim() != title
        ? place.subtitle.trim()
        : 'Шымкент';
    final origin = widget.passengerLocation();
    final distanceKm = origin == null
        ? null
        : const Distance().as(LengthUnit.Kilometer, origin, place.point) * 1.38;
    return InkWell(
      onTap: () => _select(place),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(recent ? Icons.history_rounded : Icons.location_on_outlined,
              color: const Color(0xFF7A8795), size: 20),
          const SizedBox(width: 13),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,                  style: const TextStyle(fontSize: 16, color: Color(0xFF172B3A),
                      fontWeight: FontWeight.w700)),
              ...[
                const SizedBox(height: 3),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: Color(0xFF8994A1),
                        fontWeight: FontWeight.w500)),
              ],
            ]),
          ),
          if (distanceKm != null) ...[
            const SizedBox(width: 8),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('${distanceKm.toStringAsFixed(1)} км',
                  style: const TextStyle(fontSize: 12, color: Color(0xFF7A8795),
                      fontWeight: FontWeight.w600)),
            ),
          ],
          const SizedBox(width: 7),
          const Icon(Icons.north_west_rounded, size: 16, color: Color(0xFF9AA4AF)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasQuery = _activeController.text.trim().length >= 2;
    final items = hasQuery ? _suggestions : _recent;
    return Scaffold(
      backgroundColor: Colors.white,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 16, 10),
            child: Row(children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_rounded, size: 25),
                color: const Color(0xFF172B3A),
              ),
              const SizedBox(width: 4),
              Text(
                passengerText(context, 'Куда поедем?', 'Қайда барамыз?'),
                style: TextStyle(
                  fontSize: 20,
                  color: Color(0xFF172B3A),
                  fontWeight: FontWeight.w800,
                ),
              ),
            ]),
          ),
          Container(
            margin: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF7F8FA),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFE5E9EF)),
            ),
            child: Column(children: [
              _addressInput(
                destination: false,
                controller: _from,
                focusNode: _fromFocus,
                hint: passengerText(context, 'Откуда', 'Қайдан'),
                color: const Color(0xFF159447),
                actionLabel: passengerText(context, 'Моё место', 'Менің орным'),
                onAction: _chooseMyLocation,
              ),
              const Divider(height: 1, indent: 30, endIndent: 12),
              _addressInput(
                destination: true,
                controller: _to,
                focusNode: _toFocus,
                hint: passengerText(context, 'Куда', 'Қайда'),
                color: const Color(0xFFD83232),
                actionLabel: passengerText(context, 'Карта', 'Карта'),
                onAction: () => _chooseMap(true),
              ),
            ]),
          ),
          if (!hasQuery && _recent.isNotEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(18, 0, 18, 7),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text('Недавние адреса', style: TextStyle(
                  fontSize: 13,
                  color: Color(0xFF7A8795),
                  fontWeight: FontWeight.w700,
                )),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                : (items.isEmpty
                    ? Center(
                        child: Text(
                          hasQuery
                              ? 'Ничего не найдено'
                              : 'Начните вводить адрес',
                          style: const TextStyle(
                            fontSize: 14,
                            color: Color(0xFF8994A1),
                          ),
                        ),
                      )
                    : ListView.separated(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.only(bottom: 16),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const Divider(
                          height: 1,
                          indent: 50,
                          endIndent: 16,
                        ),
                        itemBuilder: (_, index) => _suggestionTile(
                          items[index],
                          recent: !hasQuery,
                        ),
                      )),
          ),
        ]),
      ),
    );
  }
}

class MapPointPickerPage extends StatefulWidget {
  const MapPointPickerPage({super.key, required this.initialPoint, required this.title});
  final LatLng initialPoint;
  final String title;
  @override
  State<MapPointPickerPage> createState() => _MapPointPickerPageState();
}
class _MapPointPickerPageState extends State<MapPointPickerPage> {
  late LatLng _selected = widget.initialPoint;
  String _address = 'Определяем адрес…';
  bool _resolving = false;
  Timer? _reverseGeocodeDebounce;
  int _reverseRequestId = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _resolveAddress(widget.initialPoint));
  }
  @override
  void dispose() {
    _reverseGeocodeDebounce?.cancel();
    super.dispose();
  }

  void _onMapMoved(MapCamera camera, bool hasGesture) {
    if (!hasGesture) return;
    final point = camera.center;
    _selected = point;
    ++_reverseRequestId; // Invalidate an in-flight lookup as soon as the map moves.
    _reverseGeocodeDebounce?.cancel();
    _reverseGeocodeDebounce = Timer(const Duration(milliseconds: 380), () {
      if (!mounted) return;
      setState(() {
        _resolving = true;
        _address = 'Точка перемещена. Определяем адрес…';
      });
      _resolveAddress(point);
    });
  }

  Future<void> _resolveAddress(LatLng point) async {
    if (!mounted) return;
    final requestId = ++_reverseRequestId;
    setState(() {
      _selected = point;
      _resolving = true;
      _address = 'Определяем адрес…';
    });
    var resolvedAddress = 'Точка на карте • '
        '${point.latitude.toStringAsFixed(6)}, '
        '${point.longitude.toStringAsFixed(6)}';
    var areaFallback = '';
    var street = '';
    var house = '';
    const headers = {
      'User-Agent': 'BakeTaxiPassenger/1.0',
      'Accept': 'application/json',
    };
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': 'ru',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final address = data['address'] is Map<String, dynamic>
            ? data['address'] as Map<String, dynamic>
            : <String, dynamic>{};
        for (final key in [
          'road', 'pedestrian', 'living_street', 'service',
          'unclassified', 'tertiary', 'secondary', 'primary',
          'residential', 'street',
        ]) {
          final value = _cleanDisplayAddressPart(address[key]?.toString() ?? '');
          if (value.isNotEmpty) {
            street = value;
            break;
          }
        }
        house = address['house_number']?.toString().trim() ?? '';
        for (final key in [
          'suburb', 'neighbourhood', 'quarter', 'residential',
          'city_district', 'village',
        ]) {
          final value = _cleanDisplayAddressPart(address[key]?.toString() ?? '');
          if (value.isNotEmpty && !_isAdministrativeDistrictName(value)) {
            areaFallback = value;
            break;
          }
        }
        if (street.isNotEmpty && house.isNotEmpty) {
          resolvedAddress = _formatReverseAddress('$street, $house', areaFallback);
        } else {
          final partial = street.isNotEmpty ? street : house;
          if (partial.isNotEmpty) {
            resolvedAddress = _formatReverseAddress(partial, areaFallback);
          } else if (areaFallback.isNotEmpty) {
            resolvedAddress = _formatAreaName(areaFallback);
          }
        }
      }
    } catch (_) {
      // Continue with Overpass and Photon.
    }

    if (street.isEmpty || house.isEmpty) {
      final overpassAddress = await _findNearbyOverpassStreet(point);
      if (overpassAddress != null && overpassAddress.isNotEmpty) {
        resolvedAddress = _formatReverseAddress(overpassAddress, areaFallback);
        final comma = overpassAddress.indexOf(',');
        if (comma >= 0) {
          street = overpassAddress.substring(0, comma).trim();
          house = overpassAddress.substring(comma + 1).trim();
        } else {
          street = overpassAddress;
        }
      }
    }

    if (street.isEmpty || house.isEmpty) {
      try {
        final uri = Uri.https('photon.komoot.io', '/reverse', {
          'lat': point.latitude.toString(),
          'lon': point.longitude.toString(),
          'lang': 'ru',
        });
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 8));
        if (response.statusCode == 200) {
          final payload = jsonDecode(response.body) as Map<String, dynamic>;
          final features = payload['features'] as List<dynamic>? ?? const [];
          for (final feature in features) {
            if (feature is! Map<String, dynamic>) continue;
            final properties = feature['properties'] as Map<String, dynamic>? ?? {};
            if (!_isKazakhstanPhotonProperties(properties)) continue;
            final photonStreet = properties['street']?.toString().trim() ?? '';
            final photonHouse = properties['housenumber']?.toString().trim() ?? '';
            if (photonStreet.isEmpty && photonHouse.isEmpty) continue;
            if (photonStreet.isEmpty && street.isNotEmpty) {
              resolvedAddress = _formatReverseAddress(
                photonHouse.isEmpty ? street : '$street, $photonHouse',
                areaFallback,
              );
              break;
            }
            final area = properties['suburb']?.toString() ??
                properties['locality']?.toString() ??
                properties['district']?.toString() ?? areaFallback;
            final formatted = _formatAddressParts(
              street: photonStreet,
              house: photonHouse,
              area: area,
              objectName: properties['name']?.toString() ?? '',
              city: properties['city']?.toString() ?? 'Шымкент',
            );
            if (formatted.title != 'Точка на карте') {
              resolvedAddress = _formatReverseAddress(formatted.title, area);
              break;
            }
          }
        }
      } catch (_) {
        // Keep the best available Nominatim or Overpass result.
      }
    }

    if (mounted && requestId == _reverseRequestId) {
      setState(() {
        _address = resolvedAddress;
        _resolving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Выбор на карте'),
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF172B3A),
      elevation: 0,
    ),
    body: SafeArea(
      // SafeArea applies the Android navigation-bar inset so the bottom
      // address card and confirmation button remain above system controls.
      bottom: true,
      child: Stack(children: [
        FlutterMap(
          options: MapOptions(
            initialCenter: widget.initialPoint,
            initialZoom: 17,
            onPositionChanged: _onMapMoved,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'kz.baketaxi.client',
              keepBuffer: 4,
            ),
          ],
        ),
        // The pin stays fixed; the map moves underneath it for precise placement.
        Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: Transform.translate(
                offset: const Offset(0, -23),
                child: const Icon(
                  Icons.location_on_rounded,
                  color: Color(0xFFD83232),
                  size: 48,
                ),
              ),
            ),
          ),
        ),        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Card(            elevation: 8,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.location_on_rounded,
                        color: Color(0xFFD83232),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          _address,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                          ),
                        ),
                      ),
                      if (_resolving) ...[
                        const SizedBox(width: 8),
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    height: 54,
                    child: FilledButton(
                      onPressed: () {
                        final point = _selected;
                        final address = _resolving ||
                                _address.startsWith('Определяем') ||
                                _address.startsWith('Точка перемещена')
                            ? 'Точка на карте • '
                                '${point.latitude.toStringAsFixed(6)}, '
                                '${point.longitude.toStringAsFixed(6)}'
                            : _address;
                        Navigator.pop(
                          context,
                          PlaceResult(address, point),
                        );
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFFFC928),
                        foregroundColor: const Color(0xFF172B3A),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'ГОТОВО',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 166,
          child: Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(color: Colors.black26, blurRadius: 8),
                ],
              ),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Text(
                  'Передвиньте карту, чтобы поставить точку точно',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ]),
    ),
  );
}

class TariffDetailPage extends StatelessWidget {
  const TariffDetailPage({
    super.key,
    required this.title,
    required this.asset,
    required this.price,
    required this.selected,
  });

  final String title;
  final String asset;
  final String price;
  final bool selected;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          title: const Text('Выбор тарифа'),
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xFF172B3A),
          elevation: 0,
        ),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              const SizedBox(height: 20),
              Expanded(
                child: asset.endsWith('.svg')
                    ? SvgPicture.asset('assets/cars/$asset', fit: BoxFit.contain)
                    : Image.asset('assets/cars/$asset', fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Icon(Icons.directions_car_rounded, size: 120)),
              ),
              Text(title, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              Text(price, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFFC928),
                    foregroundColor: const Color(0xFF172B3A),
                  ),
                  onPressed: () => Navigator.pop(context, title),
                  child: Text(selected ? 'Выбран • Подтвердить' : 'Выбрать тариф'),
                ),
              ),
            ]),
          ),
        ),
      );
}

class ServiceSelectionPage extends StatelessWidget {
  const ServiceSelectionPage({super.key, required this.initialService, required this.tariffs});
  final BakeServiceType initialService;
  final Map<String, Map<String, dynamic>> tariffs;

  bool _isEnabled(String title) {
    final row = tariffs[title];
    return row != null && (row['is_active'] ?? row['is_enabled']) == true;
  }

  Future<void> _showSoon(BuildContext context, String title) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Услуга «$title» скоро подключается'),
      content: Text('Услуга «$title» скоро подключается в Шымкенте. Мы уже регистрируем проверенных мастеров — совсем скоро вы сможете вызвать помощь в 1 клик'),
      actions: [TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Понятно'))],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final options = initialService == BakeServiceType.freight
      ? tariffs.entries.where((entry) => entry.value['service'] == 'freight' && (entry.value['is_enabled'] ?? entry.value['is_active']) == true)
          .map((entry) => (entry.key, 'cargo.png', 'До ${entry.value['max_weight_kg']} кг · ${entry.value['max_volume_m3']} м³', BakeServiceType.freight, entry.key)).toList()
      : <(String, String, String, BakeServiceType, String?)>[
          ('Доставка (Авто)', 'delivery.png', 'от 1 000 ₸', BakeServiceType.parcel, 'Доставка (Авто)'),
          ('Эвакуатор', 'tow.png', 'По тарифу', BakeServiceType.towTruck, 'Эвакуатор'),
          ('Шиномонтаж', 'tire.png', 'По тарифу', BakeServiceType.mobileTire, 'Шиномонтаж'),
        ];
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: Text(initialService == BakeServiceType.freight
            ? 'Газель · выбор грузоподъёмности'
            : 'Выбор услуги'),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF172B3A),
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: options.map((option) => Card(
          color: const Color(0xFFF7F8FA),
          elevation: 0,
          child: ListTile(
            contentPadding: const EdgeInsets.all(12),
            leading: SizedBox(
              width: 76,
              height: 66,
              child: Image.asset(
                'assets/cars/${option.$2}',
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(Icons.local_shipping_rounded, size: 36),
              ),
            ),
            title: Text(option.$1, style: const TextStyle(fontWeight: FontWeight.w900)),
            subtitle: Text(option.$3),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () {
              final tariff = option.$5;
              if (tariff != null && !_isEnabled(tariff)) {
                _showSoon(context, tariff);
                return;
              }
              Navigator.pop(context, (option.$4, option.$5));
            },
          ),
        )).toList(),
      ),
    );
  }
}

class PassengerLegalPage extends StatefulWidget {
  const PassengerLegalPage({super.key, required this.title, required this.url});
  final String title;
  final String url;
  @override
  State<PassengerLegalPage> createState() => _PassengerLegalPageState();
}
class _PassengerLegalPageState extends State<PassengerLegalPage> {
  late final WebViewController _controller;
  @override
  void initState() {
    super.initState();
    _controller = WebViewController()..setJavaScriptMode(JavaScriptMode.disabled)..loadRequest(Uri.parse(widget.url));
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis), leading: const BackButton()),
    body: WebViewWidget(controller: _controller),
  );
}
