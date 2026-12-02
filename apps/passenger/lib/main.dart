// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:bake_shared/bake_shared.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'passenger_home_page.dart';
import 'widgets/bake_taxi_splash.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeBakeSupabase();
  runApp(const BakePassengerApp());
}

class BakePassengerApp extends StatelessWidget {
  const BakePassengerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Bake Taxi',
        debugShowCheckedModeBanner: false,
        theme: BakeTheme.light(),
        home: const BakeTaxiSplash(
          gifAsset: 'assets/bake_intro.gif',
          subtitle: 'Ваш надёжный путь по Шымкенту',
          child: PassengerMapPage(),
        ),
      );
}


String _shortNominatimAddress(Map<String, dynamic> data) {
  final address = data['address'] as Map<String, dynamic>? ?? const {};
  String? firstValue(List<String> keys) {
    for (final key in keys) {
      final value = address[key]?.toString().trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  final streetOrArea = _cleanRouteAddressPart(firstValue([
    'road',
    'suburb',
    'neighbourhood',
    'quarter',
    'residential',
  ]) ?? '');
  final house = address['house_number']?.toString().trim();
  final name = _cleanRouteAddressPart(data['name']?.toString() ?? '');

  if (streetOrArea != null) {
    if (house != null && house.isNotEmpty) {
      return '$streetOrArea, $house';
    }
    if (name != null && name.isNotEmpty && name != streetOrArea) {
      return '$name, $streetOrArea';
    }
    return streetOrArea;
  }
  if (name != null && name.isNotEmpty) return name;
  return 'Точка на карте';
}

class PlaceResult {
  const PlaceResult(this.title, this.point, {this.subtitle = ''});
  final String title;
  final LatLng point;
  final String subtitle;
}

// Verified Shymkent POIs/aliases; Nominatim resolves the remaining streets and houses.
const _shymkentLandmarks = <({List<String> aliases, String title, LatLng point, String subtitle})>[
  (aliases: ['аэропорт', 'аэропорт шымкент', 'аэровокзал', 'shymkent airport', 'аэропорт шымкента', 'международный аэропорт шымкента'], title: 'Международный аэропорт Шымкента', point: LatLng(42.36505, 69.47549), subtitle: 'Международный аэропорт'),
  (aliases: ['жд вокзал', 'ж д вокзал', 'железнодорожный вокзал', 'вокзал шымкент', 'шымкент темиржол'], title: 'Железнодорожный вокзал', point: LatLng(42.29871, 69.61030), subtitle: 'Ж/д станция Шымкент'),
  (aliases: ['мега', 'мега планет', 'mega planet', 'мега центр', 'трц мега', 'мега планет шымкент'], title: 'Мега Планет', point: LatLng(42.31940, 69.59599), subtitle: 'ТРЦ, проспект Тауке хана'),
  (aliases: ['шымкент плаза', 'shymkent plaza', 'плаза', 'трц плаза'], title: 'Шымкент Плаза', point: LatLng(42.31460, 69.58793), subtitle: 'Площадь Аль-Фараби, 3/1'),
  (aliases: ['кырги', 'қырғы', 'кыргы базар', 'рынок кырги', 'qyrgy bazar'], title: 'Рынок Кырги', point: LatLng(42.30974, 69.60372), subtitle: 'Аль-Фарабийский район'),
  (aliases: ['нурсат', 'нурсәт', 'нурсат микрорайон', 'микрорайон нурсат', 'нурсат шымкент'], title: 'Микрорайон Нурсат', point: LatLng(42.361726, 69.628786), subtitle: 'Шымкент'),
  (aliases: ['коксай', 'кок сай', 'коксай-1', 'коксай 1', 'коксай-2', 'коксай 2', 'коксай-3', 'коксай 3'], title: 'Микрорайон Коксай', point: LatLng(42.294123, 69.610155), subtitle: 'Шымкент'),
  (aliases: ['шымкент сити', 'shymkent city', 'шымсити'], title: 'Шымкент Сити', point: LatLng(42.40136, 69.62316), subtitle: 'Микрорайон Шымкент Сити'),
  (aliases: ['фиркан', 'firkan', 'фиркан city'], title: 'Фиркан city', point: LatLng(42.30462, 69.64740), subtitle: 'Торговый центр'),
  (aliases: ['шымкент', 'центр шымкента', 'центр города'], title: 'Шымкент', point: LatLng(42.31470, 69.58830), subtitle: 'Центр города'),
  (aliases: ['автонур', 'рынок автонур', 'автонур базар', 'автонур рынок'], title: 'Рынок Автонур', point: LatLng(42.328663, 69.567370), subtitle: 'Тамерлановское шоссе, 62/7'),
  (aliases: ['алаш', 'рынок алаш', 'алаш базар', 'базар алаш'], title: 'Рынок Алаш', point: LatLng(42.355384, 69.530699), subtitle: 'Темирлановское шоссе, 198/7'),
  (aliases: ['бекжан', 'рынок бекжан', 'бекжан базар', 'базар бекжан', 'трк бекжан'], title: 'Рынок Бекжан', point: LatLng(42.348908, 69.530052), subtitle: 'Улица Жиделибайсына, 92'),
  (aliases: ['автоцон', 'авто цон', 'автосон', 'спеццон', 'спец цон', 'автоцон шымкент', 'авто спец цон', 'спеццон первый'], title: 'Авто ЦОН', point: LatLng(42.415094, 69.553033), subtitle: 'СпецЦОН №1, микрорайон Достык, 2343/1'),
  (aliases: ['музтау', 'улица музтау', 'музтау 122', 'мустау'], title: 'Улица Мустау, 122', point: LatLng(42.408624, 69.554873), subtitle: 'Микрорайон Достык'),
  (aliases: ['цон', 'цон абайского района', 'цон мадели кожа', 'мадели кожа 1г'], title: 'ЦОН Абайского района', point: LatLng(42.333559, 69.591578), subtitle: 'Улица Мадели Кожа, 1Г'),
  (aliases: ['цон енбекшинского района', 'цон байтерекова', 'цон нурсат', 'байтерекова 89'], title: 'ЦОН №7 Енбекшинского района', point: LatLng(42.357236, 69.631274), subtitle: 'Улица Сейдоллы Байтерекова, 89'),
  (aliases: ['цон каратауского района', 'цон шымкент сити', 'цон байдибек би', 'байдибек би 362'], title: 'ЦОН Каратауского района', point: LatLng(42.397579, 69.631382), subtitle: 'Проспект Байдибек би, 362/7'),
];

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
  static const _shymkent = LatLng(42.3154, 69.5869);

  final MapController _map = MapController();
  final TextEditingController _from = TextEditingController();
  final TextEditingController _to = TextEditingController();
  final TextEditingController _stop = TextEditingController();
  final TextEditingController _note = TextEditingController();

  LatLng? _fromPoint;
  LatLng? _toPoint;
  LatLng? _stopPoint;
  List<LatLng> _route = const [];

  late BakeServiceType _service;
  String _vehicleClass = 'Комфорт';
  String _payment = 'Наличные';
  bool _addStop = false;
  bool _searching = false;
  bool _locating = false;
  bool _sending = false;
  String _distance = '';
  String _duration = '';
  double _routeDistanceMeters = 0;
  BakeOrderRequest? _activeOrder;
  Timer? _orderRefreshTimer;
  late final AnimationController _driverMarkerController;
  LatLng? _driverMarkerFrom;
  LatLng? _driverMarkerTo;
  double _driverBearingFrom = 0;
  double _driverBearingTo = 0;
  bool _cancellingOrder = false;
  bool _refreshingActiveOrder = false;
  StreamSubscription<Position>? _locationSubscription;
  LatLng? _passengerLocation;
  bool _locationPermissionReady = false;
  bool _hasCenteredOnLocation = false;
  int _routeRequestId = 0;
  int _tripResetGeneration = 0;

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
      _loadActiveOrder();
      _startLocationTracking();
    });
    _vehicleClass = widget.initialClass ?? 'Комфорт';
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
    _orderRefreshTimer?.cancel();
    _driverMarkerController.dispose();
    _locationSubscription?.cancel();
    super.dispose();
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value), behavior: SnackBarBehavior.floating),
    );
  }

  String _correctAddressTypos(String input) {
    var value = input.toLowerCase().replaceAll('ё', 'е');
    const corrections = <String, String>{
      'айрапорт': 'аэропорт',
      'аерапорт': 'аэропорт',
      'аеропорт': 'аэропорт',
      'эропорт': 'аэропорт',
      'вакзал': 'вокзал',
      'вагзал': 'вокзал',
      'воксал': 'вокзал',
      'балниса': 'больница',
      'балница': 'больница',
      'больниса': 'больница',
      'автосон': 'авто цон',
      'автоцон': 'авто цон',
      'кок сай': 'коксай',
      'коксай': 'коксай',
      'музтау': 'мустау',
      'шымкен': 'шымкент',
      'чимкент': 'шымкент',
    };
    corrections.forEach((wrong, right) {
      final pattern = RegExp(
        '(^|[^0-9a-zа-яё])${RegExp.escape(wrong)}(?=\$|[^0-9a-zа-яё])',
        caseSensitive: false,
      );
      value = value.replaceAllMapped(
        pattern,
        (match) => '${match.group(1) ?? ''}$right',
      );
    });
    value = value.replaceAll(RegExp(r'авто\s+цон', caseSensitive: false), 'Авто ЦОН');
    value = value.replaceAll(RegExp(r'кок\s+сай', caseSensitive: false), 'Коксай');
    return value;
  }

  int _addressEditDistance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var previous = List<int>.generate(b.length + 1, (index) => index);
    for (var i = 1; i <= a.length; i++) {
      final current = List<int>.filled(b.length + 1, 0);
      current[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        current[j] = math.min(
          math.min(current[j - 1] + 1, previous[j] + 1),
          previous[j - 1] + cost,
        );
      }
      previous = current;
    }
    return previous[b.length];
  }

  bool _matchesLandmarkFuzzy(String query, String alias) {
    final queryWords = query.split(' ').where((word) => word.length >= 3);
    final aliasWords = alias.split(' ').where((word) => word.length >= 3);
    for (final queryWord in queryWords) {
      for (final aliasWord in aliasWords) {
        if (aliasWord.startsWith(queryWord) ||
            (queryWord.length >= 3 &&
                aliasWord.length >= 3 &&
                aliasWord.substring(0, 3) == queryWord.substring(0, 3))) {
          return true;
        }
        final length = math.max(queryWord.length, aliasWord.length);
        final similarity = 1 - (_addressEditDistance(queryWord, aliasWord) / length);
        if (similarity >= 0.70) return true;
      }
    }
    return false;
  }

  String _normalizeGeocodeText(String value) {
    var text = _correctAddressTypos(value).toLowerCase().replaceAll('ё', 'е');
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
      }
    }

    add(query);
    final normalized = _normalizeGeocodeText(query);
    add(normalized);
    add(normalized
        .replaceAll(RegExp(r'\b(улица|ул|проспект|пр-т|пр|переулок|пер|шоссе|бульвар|бул)\b'), ' ')
        .trim());

    if (normalized.contains('школа 88')) add('88 школа Шымкент');
    if (normalized.contains('88 школа')) add('школа 88 Шымкент');
    if (normalized.contains('специализированный цон')) {
      add('автоцон Шымкент');
      add('спеццон Шымкент');
    }
    return variants.take(5).toList(growable: false);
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
    var value = _correctAddressTypos(input).toLowerCase().replaceAll('ё', 'е').trim();
    value = value.replaceAll(RegExp(r'авто\s*цон'), 'автоцон');
    value = value.replaceAll('музтау', 'мустау');
    value = value.replaceAll(RegExp(r'кок[\s-]+сай'), 'коксай');
    value = value.replaceAllMapped(RegExp(r'коксай[\s-]*([123])'),
        (match) => 'коксай-${match.group(1)}');
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return value;
  }

  Future<List<PlaceResult>> _fetchAddressSuggestions(String query) async {
    final correctedQuery = _correctAddressTypos(query.trim());
    final searchText = _normalizeShymkentQuery(correctedQuery);
    if (searchText.length < 2) return const [];
    final origin = _passengerLocation ?? _shymkent;
    final localMatches = _shymkentLandmarks.where((place) =>
      place.aliases.any((alias) {
        final normalizedAlias = _normalizeShymkentQuery(alias);
        return normalizedAlias.startsWith(searchText) ||
            normalizedAlias.contains(searchText) ||
            _matchesLandmarkFuzzy(searchText, normalizedAlias);
      })
    ).map((place) => PlaceResult(
      place.title, place.point, subtitle: place.subtitle,
    )).where((place) =>
      const Distance().as(LengthUnit.Kilometer, origin, place.point) <= 250.0
    ).toList(growable: true);

    // Corrected landmark misspellings are served locally without waiting for geocoding.
    if (correctedQuery.toLowerCase() != query.trim().toLowerCase() &&
        localMatches.isNotEmpty) {
      localMatches.sort((a, b) => const Distance().as(
        LengthUnit.Kilometer, origin, a.point,
      ).compareTo(const Distance().as(
        LengthUnit.Kilometer, origin, b.point,
      )));
      return localMatches;
    }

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
            coordinates[0] is! num || coordinates[1] is! num) continue;

        final lon = (coordinates[0] as num).toDouble();
        final lat = (coordinates[1] as num).toDouble();
        if (!lat.isFinite || !lon.isFinite ||
            lat < -90 || lat > 90 || lon < -180 || lon > 180) continue;

        final name = _cleanRouteAddressPart(properties['name']?.toString() ?? '');
        final street = _cleanRouteAddressPart(properties['street']?.toString() ?? '');
        final house = properties['housenumber']?.toString().trim() ?? '';
        final district = _cleanRouteAddressPart(properties['district']?.toString() ??
            properties['locality']?.toString() ??
            properties['suburb']?.toString() ?? '');
        final city = _cleanRouteAddressPart(properties['city']?.toString() ??
            properties['town']?.toString() ??
            properties['village']?.toString() ??
            properties['county']?.toString() ?? '');
        final countryCode = properties['countrycode']?.toString().toUpperCase();
        if (countryCode != 'KZ') continue;
        final displayName = _cleanRouteAddressPart(
            properties['display_name']?.toString() ?? '');
        final streetWithHouse = [street, house]
            .where((part) => part.isNotEmpty).join(', ');
        final title = name.isNotEmpty
            ? name
            : (streetWithHouse.isNotEmpty
                ? streetWithHouse
                : (district.isNotEmpty ? district : displayName));
        final point = LatLng(lat, lon);
        final detail = district.isNotEmpty && district != title
            ? district
            : (streetWithHouse.isNotEmpty && streetWithHouse != title
                ? streetWithHouse : '');
        final isIntercity = const Distance().as(
              LengthUnit.Kilometer, _shymkent, point) > 35.0;
        final subtitle = isIntercity && city.isNotEmpty
            ? 'г. $city${detail.isNotEmpty ? ' • $detail' : ''}'
            : (detail.isNotEmpty ? detail : 'Шымкент');

        if (title.trim().isNotEmpty) {
          output.add(PlaceResult(
            title.trim(),
            point,
            subtitle: subtitle.trim(),
          ));
        }
      }
      return output;
    }

    List<PlaceResult> parseNominatim(dynamic payload) {
      final output = <PlaceResult>[];
      if (payload is! List) return output;

      for (final item in payload) {
        if (item is! Map<String, dynamic>) continue;
        final lat = double.tryParse(item['lat']?.toString() ?? '');
        final lon = double.tryParse(item['lon']?.toString() ?? '');
        if (lat == null || lon == null || !lat.isFinite || !lon.isFinite ||
            lat < -90 || lat > 90 || lon < -180 || lon > 180) continue;

        final address = item['address'] is Map<String, dynamic>
            ? item['address'] as Map<String, dynamic>
            : <String, dynamic>{};
        String firstAddressValue(List<String> keys) {
          for (final key in keys) {
            final value = _cleanRouteAddressPart(address[key]?.toString() ?? '');
            if (value.isNotEmpty) return value;
          }
          return '';
        }

        final name = _cleanRouteAddressPart(item['name']?.toString() ?? '');
        final road = firstAddressValue([
          'road', 'pedestrian', 'residential', 'living_street',
          'service', 'unclassified', 'tertiary', 'secondary', 'primary',
        ]);
        final house = address['house_number']?.toString().trim() ?? '';
        final district = firstAddressValue([
          'suburb', 'city_district', 'quarter', 'neighbourhood',
        ]);
        final city = firstAddressValue([
          'city', 'town', 'village', 'municipality', 'hamlet', 'county',
        ]);
        final displayName = _cleanRouteAddressPart(
            item['display_name']?.toString() ?? '');
        final streetWithHouse = [road, house]
            .where((part) => part.isNotEmpty).join(', ');
        final title = name.isNotEmpty
            ? name
            : (streetWithHouse.isNotEmpty
                ? streetWithHouse
                : (district.isNotEmpty ? district : displayName));
        final point = LatLng(lat, lon);
        final detail = district.isNotEmpty && district != title
            ? district
            : (road.isNotEmpty && road != title ? road : '');
        final isIntercity = const Distance().as(
              LengthUnit.Kilometer, _shymkent, point) > 35.0;
        final subtitle = isIntercity && city.isNotEmpty
            ? 'г. $city${detail.isNotEmpty ? ' • $detail' : ''}'
            : (detail.isNotEmpty ? detail : 'Шымкент');

        if (title.trim().isNotEmpty) {
          output.add(PlaceResult(
            title.trim(),
            point,
            subtitle: subtitle.trim(),
          ));
        }
      }
      return output;
    }

    Future<List<PlaceResult>> photonSearch(String text) async {
      try {
        final uri = Uri.https('photon.komoot.io', '/api/', {
          'q': text,
          'lat': origin.latitude.toString(),
          'lon': origin.longitude.toString(),
          'countrycode': 'KZ',
          'limit': '12',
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
          'q': '$text, Казахстан',
          'format': 'jsonv2',
          'limit': '12',
          'countrycodes': 'kz',
          // Shymkent is a search bias, not a hard boundary: intercity
          // destinations throughout Kazakhstan must remain discoverable.
          'viewbox': '69.35,42.50,69.85,42.15',
          'addressdetails': '1',
          'accept-language': 'ru',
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
      final result = <PlaceResult>[];
      final seen = <String>{};
      for (final place in values) {
        final key = place.point.latitude.toStringAsFixed(5) + ':' +
            place.point.longitude.toStringAsFixed(5);
        if (seen.add(key)) result.add(place);
      }
      return result;
    }

    // Queried from OpenStreetMap Overpass; results are ranked with passenger GPS.
    Future<List<PlaceResult>> shymkentDirectorySearch({
      required bool includeSchools,
      required bool includeServiceCenters,
    }) async {
      if (!includeSchools && !includeServiceCenters) return const [];

      const south = 42.15;
      const west = 69.35;
      const north = 42.50;
      const east = 69.85;
      final selectors = <String>[];
      if (includeSchools) {
        selectors.add(
          'nwr["amenity"="school"]($south,$west,$north,$east);'
          'nwr["building"="school"]($south,$west,$north,$east);',
        );
      }
      if (includeServiceCenters) {
        selectors.add(
          'nwr["name"~"ЦОН|ХҚКО|ХККО|Халык|Халық|Арнайы ХҚКО",i]'
          '($south,$west,$north,$east);',
        );
      }

      final query = '[out:json][timeout:20];(${selectors.join()});out center tags;';
      try {
        final response = await http.post(
          Uri.https('overpass-api.de', '/api/interpreter'),
          headers: {
            'User-Agent': 'BakeTaxiPassenger/1.0 (Shymkent POI search)',
            'Content-Type': 'application/x-www-form-urlencoded',
            'Accept': 'application/json',
          },
          body: {'data': query},
        ).timeout(const Duration(seconds: 24));
        if (response.statusCode != 200) return const [];

        final payload = jsonDecode(response.body);
        if (payload is! Map<String, dynamic> || payload['elements'] is! List) {
          return const [];
        }
        final output = <PlaceResult>[];
        for (final element in payload['elements'] as List) {
          if (element is! Map<String, dynamic>) continue;
          final tags = element['tags'] is Map<String, dynamic>
              ? element['tags'] as Map<String, dynamic>
              : <String, dynamic>{};
          final name = _cleanRouteAddressPart(
            tags['name:ru']?.toString() ??
                tags['name']?.toString() ??
                tags['name:kk']?.toString() ??
                '',
          );
          if (name.isEmpty) continue;

          final isSchool = tags['amenity'] == 'school' ||
              tags['building'] == 'school';
          final isServiceCenter = RegExp(
            r'цон|хқко|хқко|халык|халық|арнайы',
            caseSensitive: false,
          ).hasMatch(name);
          if ((includeSchools && !includeServiceCenters && !isSchool) ||
              (includeServiceCenters && !includeSchools && !isServiceCenter) ||
              (includeSchools && includeServiceCenters &&
                  !isSchool && !isServiceCenter)) {
            continue;
          }

          final center = element['center'] is Map<String, dynamic>
              ? element['center'] as Map<String, dynamic>
              : element;
          final lat = (center['lat'] as num?)?.toDouble();
          final lon = (center['lon'] as num?)?.toDouble();
          if (lat == null || lon == null ||
              !lat.isFinite || !lon.isFinite ||
              lat < -90 || lat > 90 || lon < -180 || lon > 180) {
            continue;
          }

          final street = _cleanRouteAddressPart(
            tags['addr:street']?.toString() ?? '',
          );
          final house = _cleanRouteAddressPart(
            tags['addr:housenumber']?.toString() ?? '',
          );
          final district = _cleanRouteAddressPart(
            tags['addr:suburb']?.toString() ??
                tags['addr:district']?.toString() ??
                '',
          );
          final address = [street, house]
              .where((part) => part.isNotEmpty)
              .join(', ');
          final details = [district, address]
              .where((part) => part.isNotEmpty && part != name)
              .join(' • ');
          output.add(PlaceResult(
            name,
            LatLng(lat, lon),
            subtitle: details.isNotEmpty ? details : 'Шымкент',
          ));
        }
        return output;
      } catch (error) {
        debugPrint('Shymkent school/CSON directory search failed: $error');
        return const [];
      }
    }

    // Nominatim is the primary text geocoder for Shymkent.
    // Search the complete phrase first; only then try meaningful word parts.
    final fullPhraseResults = await nominatimSearch(searchText);
    var results = <PlaceResult>[...fullPhraseResults];

    final includeSchools = RegExp(
      r'школ|мектеп|school|лицей|гимназ',
      caseSensitive: false,
    ).hasMatch(searchText) ||
        RegExp(r'^(?:№\s*)?\d{1,3}    if (results.isEmpty) {
      final words = searchText
          .split(RegExp(r'[\s,]+'))
          .map((word) => word.trim())
          .where((word) => word.length >= 2)
          .toList(growable: false);
      final partQueries = <String>[...words];
      for (var i = 0; i + 1 < words.length; i++) {
        final pair = '${words[i]} ${words[i + 1]}';
        if (pair != searchText && !partQueries.contains(pair)) {
          partQueries.add(pair);
        }
      }
      // Query every meaningful word and merge results. Keep requests
      // sequential to respect the public Nominatim one-request/second policy.
      final queries = partQueries.take(5).toList(growable: false);
      for (var i = 0; i < queries.length; i++) {
        results.addAll(await nominatimSearch(queries[i]));
        if (i + 1 < queries.length) {
          await Future<void>.delayed(const Duration(milliseconds: 1100));
        }
      }
    }

    // Photon supplements Nominatim for shopping-centre names, which may be
    // missing from Nominatim's index (for example, Mega Luxe).
    if (results.isEmpty || searchText.contains('мега') || searchText.contains('mega')) {
      results.addAll(await photonSearch(searchText));
      if (searchText.contains('мега') || searchText.contains('mega')) {
        results.addAll(await photonSearch('мегалюкс'));
        results.addAll(await photonSearch('mega luxe'));
      }
    }
    final ranked = unique([...localMatches, ...results]).where((place) {
      final distanceKm = const Distance().as(
        LengthUnit.Kilometer, origin, place.point,
      );
      return distanceKm <= 250.0;
    }).toList(growable: true);
    ranked.sort((a, b) => const Distance().as(
      LengthUnit.Kilometer, origin, a.point,
    ).compareTo(const Distance().as(
      LengthUnit.Kilometer, origin, b.point,
    )));
    return ranked;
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
    final explicitOtherCity = _hasExplicitOtherCity(cleanedQuery);
    final searchCenter = explicitOtherCity
        ? (_passengerLocation ?? _shymkent)
        : _shymkent;
    final centerIsShymkent = !explicitOtherCity;
    final localOnly = !explicitOtherCity;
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
      if (localOnly &&
          !(latitude >= 41.5 && latitude <= 43.2 &&
              longitude >= 68.5 && longitude <= 70.8)) {
        return;
      }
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
    final photonFeatureGroups = await Future.wait<List<dynamic>>(
      variants.map((searchQuery) async {
        try {
          final uri = Uri.https('photon.komoot.io', '/api/', {
            'q': searchQuery,
            'limit': '20',
            'lang': 'ru',
            'lat': searchCenter.latitude.toString(),
            'lon': searchCenter.longitude.toString(),
            'zoom': centerIsShymkent ? '12' : '8',
            if (localOnly) 'countrycode': 'KZ',
            if (localOnly) 'bbox': '68.5,41.5,70.8,43.2',
          });
          final response = await http.get(uri, headers: headers)
              .timeout(const Duration(seconds: 8));
          if (response.statusCode != 200) return <dynamic>[];
          final collection = jsonDecode(response.body) as Map<String, dynamic>;
          return collection['features'] as List<dynamic>? ?? <dynamic>[];
        } catch (_) {
          return <dynamic>[];
        }
      }),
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
        final name = properties['name']?.toString();
        final street = properties['street']?.toString();
        final house = properties['housenumber']?.toString();
        final postcode = properties['postcode']?.toString();
        final district = properties['district']?.toString() ??
            properties['locality']?.toString();
        final city = properties['city']?.toString() ??
            properties['town']?.toString() ??
            properties['village']?.toString();
        final title = <String>[
          if (name != null && name.isNotEmpty) name,
          if (street != null && street.isNotEmpty && street != name)
            '$street${house == null || house.isEmpty ? '' : ' $house'}',
          if ((street == null || street.isEmpty) &&
              house != null && house.isNotEmpty) 'дом $house',
          if (postcode != null && postcode.isNotEmpty) postcode,
          if (district != null && district.isNotEmpty) district,
          if (city != null && city.isNotEmpty) city,
          'Казахстан',
        ].toSet().toList().join(', ');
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
        final nominatimQuery = localOnly
            ? '$cleanedQuery, Шымкент, Казахстан'
            : '$cleanedQuery, Казахстан';
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': nominatimQuery,
          'format': 'jsonv2',
          'limit': '12',
          'countrycodes': 'kz',
          'accept-language': 'ru,kk',
          'addressdetails': '1',
          'namedetails': '1',
          if (localOnly) 'viewbox': '68.5,43.2,70.8,41.5',
          if (localOnly) 'bounded': '1',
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
        centerIsShymkent &&
        _normalizeGeocodeText(cleanedQuery).contains('школа 88')) {
      addCandidate(
        title: 'Школа №88, Шымкент, Казахстан',
        latitude: 42.3885,
        longitude: 69.5752,
        score: 1,
      );
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.score.compareTo(a.score));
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
      if (firstPoint != null && mounted && !_hasCenteredOnLocation &&
          _fromPoint == null && _toPoint == null) {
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
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.detached) {
      _orderRefreshTimer?.cancel();
      _locationSubscription?.cancel();
      _locationSubscription = null;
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
        final shortAddress = _shortNominatimAddress(data);
        if (shortAddress != 'Точка на карте') return shortAddress;
      }
    } catch (_) {
      // Keep coordinates as a fallback when reverse geocoding is unavailable.
    }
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
      } else {
        _fromPoint = place.point;
      }
    });
    _map.move(place.point, 16);
    await _buildRoute();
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

  int get _economyFare => _roundFareTo50(_economyFareRaw);

  int _fareForClass(String vehicleClass) {
    final economyRaw = _economyFareRaw;
    switch (vehicleClass) {
      case 'Комфорт':
        return _roundFareTo50(math.max(550, economyRaw * 1.25));
      case 'Бизнес':
        return _roundFareTo50(math.max(700, economyRaw * 1.5));
      default:
        return _economyFare;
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
    if (service == BakeServiceType.intercity) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const IntercityPage()),
      );
      return;
    }
    final selected = await Navigator.of(context).push<BakeServiceType>(
      MaterialPageRoute(
        builder: (_) => ServiceSelectionPage(initialService: service),
      ),
    );
    if (selected != null && mounted) {
      setState(() => _service = selected);
    }
  }

  Future<void> _submitOrder() async {
    if (_fromPoint == null || _toPoint == null) {
      _message('Укажите адреса отправления и назначения');
      return;
    }
    setState(() => _sending = true);
    final repository = SupabaseBakeOrderRepository();
    try {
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
        vehicleClass: _service == BakeServiceType.cityTaxi ? _vehicleClass : null,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        priceKzt: _fare,
        boostCount: 0,
      ));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jibek_passenger_active_order_id', order.id);
      if (mounted) {
        setState(() => _activeOrder = order);
        _startOrderRefresh();
      }
      final history = prefs.getStringList('bake_taxi_order_history') ?? <String>[];
      history.insert(0, jsonEncode(order.toJson()));
      await prefs.setStringList(
        'bake_taxi_order_history',
        history.take(30).toList(growable: false),
      );
      _message('Заказ отправлен: ${order.id}');
    } catch (error) {
      _message('Не удалось отправить заказ: $error');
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

  Widget _tariffCard(String title, String subtitle, String asset, String price) {
    final selected = _vehicleClass == title && _service == BakeServiceType.cityTaxi;
    return GestureDetector(
      onTap: () => _openTariff(title, asset, price),
      child: Container(
        width: 112,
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
              child: Image.asset(
                'assets/cars/$asset',
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.directions_car_rounded,
                  size: 42,
                  color: Color(0xFF475569),
                ),
              ),
            ),
          ),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
          const SizedBox(height: 3),
          Text(price, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
        ]),
      ),
    );
  }

  Widget _categoryChip(String title, IconData icon, BakeServiceType service) {
    final active = _service == service;
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: ActionChip(
        avatar: Icon(icon, size: 16, color: active ? Colors.white : const Color(0xFF263445)),
        label: Text(title, style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: active ? Colors.white : const Color(0xFF263445),
        )),
        backgroundColor: active ? const Color(0xFF263445) : const Color(0xFFF1F3F5),
        side: BorderSide.none,
        onPressed: () => _openServicePicker(service),
      ),
    );
  }

  LatLng? get _animatedDriverPosition {
    final from = _driverMarkerFrom;
    final to = _driverMarkerTo;
    if (to == null) return null;
    if (from == null) return to;
    final t = _driverMarkerController.value;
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
  }

  Widget _mapView() {
    final markers = <Marker>[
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
          options: MapOptions(initialCenter: _shymkent, initialZoom: 14, onTap: (_, __) => _openMapPicker(destination: true)),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'kz.baketaxi.client',
            ),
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
        if (_toPoint != null && _route.length > 1) ...[
          Positioned(
            left: 12,
            top: 12,
            child: _mapLabel('Подача', '2 мин', Icons.local_taxi_rounded),
          ),
          Positioned(
            right: 12,
            top: 12,
            child: _mapLabel(_duration, _distance, Icons.route_rounded),
          ),
        ],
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
                : const Icon(Icons.my_location_rounded),
          ),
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


  Future<void> _loadActiveOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString('jibek_passenger_active_order_id');
    if (id == null || id.isEmpty || !mounted) return;
    final repository = SupabaseBakeOrderRepository();
    try {
      final order = await repository.getOrder(orderId: id);
      if (!mounted) return;
      final terminal = order.status == BakeOrderStatus.completed ||
          order.status == BakeOrderStatus.cancelled;
      if (terminal) {
        await prefs.remove('jibek_passenger_active_order_id');
        await _saveOrderToHistory(order);
      }
      setState(() => _activeOrder = terminal ? null : order);
      if (terminal) {
        _clearDriverMarker();
        await _resetTripToFreshState();
      } else if (order.status == BakeOrderStatus.searching ||
          order.status == BakeOrderStatus.accepted ||
          order.status == BakeOrderStatus.driverArriving ||
          order.status == BakeOrderStatus.inProgress) {
        _updateDriverMarker(order);
        _startOrderRefresh();
      } else {
        _clearDriverMarker();
      }
    } catch (error) {
      _message('Не удалось загрузить активный заказ: $error');
    } finally {
      repository.close();
    }
  }

  void _startOrderRefresh() {
    _orderRefreshTimer?.cancel();
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    _orderRefreshTimer = Timer.periodic(const Duration(seconds: 3), (_) => _refreshActiveOrder());
  }

  Future<void> _refreshActiveOrder() async {
    final current = _activeOrder;
    if (current == null || !mounted || _refreshingActiveOrder) return;
    _refreshingActiveOrder = true;
    final repository = SupabaseBakeOrderRepository();
    try {
      final order = await repository.getOrder(orderId: current.id);
      if (!mounted) return;
      final terminal = order.status == BakeOrderStatus.completed ||
          order.status == BakeOrderStatus.cancelled;
      if (terminal) {
        setState(() => _activeOrder = null);
        _clearDriverMarker();
        _orderRefreshTimer?.cancel();
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('jibek_passenger_active_order_id');
        await _saveOrderToHistory(order);
        await _resetTripToFreshState();
      } else {
        setState(() => _activeOrder = order);
        _updateDriverMarker(order);
      }
    } catch (_) {
      // Keep the last known status while the network is unavailable.
    } finally {
      repository.close();
      _refreshingActiveOrder = false;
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
    } catch (_) {
      point = lastKnownPoint;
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
        content: const Text('Водитель больше не сможет принять или выполнить этот заказ.'),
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

  String _activeOrderStatusTitle(BakeOrderStatus status) => switch (status) {
        BakeOrderStatus.draft => 'Черновик',
        BakeOrderStatus.searching => 'Ищем водителя',
        BakeOrderStatus.accepted => 'Водитель найден',
        BakeOrderStatus.driverArriving => 'Водитель едет к вам',
        BakeOrderStatus.inProgress => 'Поездка началась',
        BakeOrderStatus.completed => 'Поездка завершена',
        BakeOrderStatus.cancelled => 'Заказ отменён',
      };

  Widget _activeOrderPanel() {
    final order = _activeOrder!;
    final canCancel = order.status == BakeOrderStatus.searching ||
        order.status == BakeOrderStatus.accepted ||
        order.status == BakeOrderStatus.driverArriving;
    final terminal = order.status == BakeOrderStatus.completed ||
        order.status == BakeOrderStatus.cancelled;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 12, offset: Offset(0, -3))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(child: Container(
            width: 36, height: 4,
            decoration: BoxDecoration(color: const Color(0xFFD7DCE2), borderRadius: BorderRadius.circular(4)),
          )),
          const SizedBox(height: 18),
          Text(_activeOrderStatusTitle(order.status),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text('Куда: ${order.destination.address ?? 'Адрес назначения'}',
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: Color(0xFF475569))),
          const SizedBox(height: 5),
          Text('Стоимость: ${order.priceKzt} ₸',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          const Spacer(),
          if (canCancel)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _cancellingOrder ? null : _cancelActiveOrder,
                icon: _cancellingOrder
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.close_rounded),
                label: Text(_cancellingOrder ? 'Отменяем…' : 'Отменить заказ'),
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
                  backgroundColor: const Color(0xFFFFC928),
                  foregroundColor: const Color(0xFF172B3A),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                child: const Text('Новый заказ'),
              ),
            ),
          if (!canCancel && !terminal)
            const Text('Отмена недоступна после начала поездки.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        ],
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
                const Text('Адреса поездки', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                Center(
                  child: Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(color: const Color(0xFFD7DCE2), borderRadius: BorderRadius.circular(4)),
                  ),
                ),
                const SizedBox(height: 5),
                _routeAddressButton(
                  label: 'Откуда',
                  value: _from.text,
                  destination: false,
                ),
                const SizedBox(height: 8),
                _routeAddressButton(
                  label: 'Куда',
                  value: _to.text,
                  destination: true,
                  trailing: _toPoint == null
                      ? null
                      : IconButton(
                          tooltip: 'Очистить маршрут',
                          onPressed: _resetTripToFreshState,
                          icon: const Icon(Icons.close_rounded, size: 19),
                        ),
                ),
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
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _categoryChip('Такси', Icons.local_taxi_rounded, BakeServiceType.cityTaxi),
                      _categoryChip('Доставка / Груз', Icons.local_shipping_rounded, BakeServiceType.freight),
                      _categoryChip('Спецтехника', Icons.car_repair_rounded, BakeServiceType.towTruck),
                      _categoryChip('Межгород', Icons.route_rounded, BakeServiceType.intercity),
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
                ],
                const SizedBox(height: 5),
                Row(children: [
                  const Expanded(
                    child: Text('Выберите тариф', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
                  ),
                  Text(_serviceTitle, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                ]),
                const SizedBox(height: 6),
                SizedBox(
                  height: 132,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _tariffCard('Вместе', 'Попутчики', 'intercity.png', _tariffPriceLabel('Вместе')),
                      _tariffCard('Эконом', 'от 4 мин', 'econom.png', _tariffPriceLabel('Эконом')),
                      _tariffCard('Комфорт', 'от 2 мин', 'comfort.png', _tariffPriceLabel('Комфорт')),
                      _tariffCard('Бизнес', 'от 5 мин', 'business.png', _tariffPriceLabel('Бизнес')),
                      _tariffCard('Минивэн', 'от 6 мин', 'minivan.png', '100 ₸/км'),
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
                  onPressed: () => setState(() => _payment = _payment == 'Наличные' ? 'Карта' : 'Наличные'),
                  icon: Icon(_payment == 'Наличные' ? Icons.payments_outlined : Icons.credit_card_rounded, size: 15),
                  label: Text(_payment, maxLines: 1, softWrap: false, overflow: TextOverflow.clip,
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
                      : Text('Заказать • $_fare ₸', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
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
          child: LayoutBuilder(builder: (context, constraints) {
            final mapHeight = constraints.maxHeight * 0.55;
            return Column(children: [
              SizedBox(height: mapHeight, width: double.infinity, child: Stack(fit: StackFit.expand, children: [
                _mapView(),

              ])),
              Expanded(child: _activeOrder == null ? _orderPanel() : _activeOrderPanel()),
            ]);
          }),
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
      if (!mounted) return;
      (_activeDestination ? _toFocus : _fromFocus).requestFocus();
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
        final origin = widget.passengerLocation() ??
            const LatLng(42.3154, 69.5869);
        final results = values.where((item) {
          final distanceKm = const Distance().as(
            LengthUnit.Kilometer, origin, item.point);
          return distanceKm <= 250.0;
        }).toList(growable: true);
        results.sort((a, b) {
          final distanceA = const Distance().as(
            LengthUnit.Kilometer, origin, a.point);
          final distanceB = const Distance().as(
            LengthUnit.Kilometer, origin, b.point);
          return distanceA.compareTo(distanceB);
        });
        setState(() {
          _suggestions = results.take(12).toList(growable: false);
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
    final origin = widget.passengerLocation() ??
        const LatLng(42.3154, 69.5869);
    final distanceKm = const Distance().as(
        LengthUnit.Kilometer, origin, place.point);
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
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, color: Color(0xFF172B3A),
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
              const Text(
                'Куда поедем?',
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
                hint: 'Откуда',
                color: const Color(0xFF159447),
                actionLabel: 'Моё место',
                onAction: _chooseMyLocation,
              ),
              const Divider(height: 1, indent: 30, endIndent: 12),
              _addressInput(
                destination: true,
                controller: _to,
                focusNode: _toFocus,
                hint: 'Куда',
                color: const Color(0xFFD83232),
                actionLabel: 'Карта',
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
    ++_reverseRequestId; // Ignore any reverse-geocode response for the previous map position.
    _reverseGeocodeDebounce?.cancel();
    setState(() {
      _selected = point;
      _resolving = true;
      _address = 'Точка перемещена. Определяем адрес…';
    });
    _reverseGeocodeDebounce = Timer(const Duration(milliseconds: 500), () {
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
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': 'ru',
      });
      final response = await http.get(uri, headers: {
        'User-Agent': 'BakeTaxiPassenger/1.0',
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final shortAddress = _shortNominatimAddress(data);
        if (shortAddress != 'Точка на карте') {
          resolvedAddress = shortAddress;
        }
      }
    } catch (_) {
      // Coordinates remain available if Nominatim is temporarily unavailable.
    } finally {
      if (mounted && requestId == _reverseRequestId) {
        setState(() {
          _address = resolvedAddress;
          _resolving = false;
        });
      }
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
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Card(
            elevation: 8,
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
                child: Image.asset(
                  'assets/cars/$asset',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(Icons.directions_car_rounded, size: 120),
                ),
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
  const ServiceSelectionPage({super.key, required this.initialService});
  final BakeServiceType initialService;

  @override
  Widget build(BuildContext context) {
    final options = <(String, String, String, BakeServiceType)>[
      ('Доставка / Посылка', 'delivery.png', 'от 1 000 ₸', BakeServiceType.parcel),
      ('Грузовой', 'cargo.png', '100 ₸/км', BakeServiceType.freight),
      ('Эвакуатор', 'tow.png', 'По тарифу', BakeServiceType.towTruck),
      ('Шиномонтаж', 'tire.png', 'По тарифу', BakeServiceType.mobileTire),
    ];
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Выбор услуги'),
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
            onTap: () => Navigator.pop(context, option.$4),
          ),
        )).toList(),
      ),
    );
  }
}
).hasMatch(searchText);
    final includeServiceCenters = RegExp(
      r'цон|хқко|хқко|авто\s*цон|спеццон|спец\s*цон',
      caseSensitive: false,
    ).hasMatch(searchText);
    if (includeSchools || includeServiceCenters) {
      results.addAll(await shymkentDirectorySearch(
        includeSchools: includeSchools,
        includeServiceCenters: includeServiceCenters,
      ));
    }
    if (results.isEmpty) {
      final words = searchText
          .split(RegExp(r'[\s,]+'))
          .map((word) => word.trim())
          .where((word) => word.length >= 2)
          .toList(growable: false);
      final partQueries = <String>[...words];
      for (var i = 0; i + 1 < words.length; i++) {
        final pair = '${words[i]} ${words[i + 1]}';
        if (pair != searchText && !partQueries.contains(pair)) {
          partQueries.add(pair);
        }
      }
      // Query every meaningful word and merge results. Keep requests
      // sequential to respect the public Nominatim one-request/second policy.
      final queries = partQueries.take(5).toList(growable: false);
      for (var i = 0; i < queries.length; i++) {
        results.addAll(await nominatimSearch(queries[i]));
        if (i + 1 < queries.length) {
          await Future<void>.delayed(const Duration(milliseconds: 1100));
        }
      }
    }

    // Photon supplements Nominatim for shopping-centre names, which may be
    // missing from Nominatim's index (for example, Mega Luxe).
    if (results.isEmpty || searchText.contains('мега') || searchText.contains('mega')) {
      results.addAll(await photonSearch(searchText));
      if (searchText.contains('мега') || searchText.contains('mega')) {
        results.addAll(await photonSearch('мегалюкс'));
        results.addAll(await photonSearch('mega luxe'));
      }
    }
    final ranked = unique([...localMatches, ...results]).where((place) {
      final distanceKm = const Distance().as(
        LengthUnit.Kilometer, origin, place.point,
      );
      return distanceKm <= 250.0;
    }).toList(growable: true);
    ranked.sort((a, b) => const Distance().as(
      LengthUnit.Kilometer, origin, a.point,
    ).compareTo(const Distance().as(
      LengthUnit.Kilometer, origin, b.point,
    )));
    return ranked;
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
    final explicitOtherCity = _hasExplicitOtherCity(cleanedQuery);
    final searchCenter = explicitOtherCity
        ? (_passengerLocation ?? _shymkent)
        : _shymkent;
    final centerIsShymkent = !explicitOtherCity;
    final localOnly = !explicitOtherCity;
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
      if (localOnly &&
          !(latitude >= 41.5 && latitude <= 43.2 &&
              longitude >= 68.5 && longitude <= 70.8)) {
        return;
      }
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
    final photonFeatureGroups = await Future.wait<List<dynamic>>(
      variants.map((searchQuery) async {
        try {
          final uri = Uri.https('photon.komoot.io', '/api/', {
            'q': searchQuery,
            'limit': '20',
            'lang': 'ru',
            'lat': searchCenter.latitude.toString(),
            'lon': searchCenter.longitude.toString(),
            'zoom': centerIsShymkent ? '12' : '8',
            if (localOnly) 'countrycode': 'KZ',
            if (localOnly) 'bbox': '68.5,41.5,70.8,43.2',
          });
          final response = await http.get(uri, headers: headers)
              .timeout(const Duration(seconds: 8));
          if (response.statusCode != 200) return <dynamic>[];
          final collection = jsonDecode(response.body) as Map<String, dynamic>;
          return collection['features'] as List<dynamic>? ?? <dynamic>[];
        } catch (_) {
          return <dynamic>[];
        }
      }),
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
        final name = properties['name']?.toString();
        final street = properties['street']?.toString();
        final house = properties['housenumber']?.toString();
        final postcode = properties['postcode']?.toString();
        final district = properties['district']?.toString() ??
            properties['locality']?.toString();
        final city = properties['city']?.toString() ??
            properties['town']?.toString() ??
            properties['village']?.toString();
        final title = <String>[
          if (name != null && name.isNotEmpty) name,
          if (street != null && street.isNotEmpty && street != name)
            '$street${house == null || house.isEmpty ? '' : ' $house'}',
          if ((street == null || street.isEmpty) &&
              house != null && house.isNotEmpty) 'дом $house',
          if (postcode != null && postcode.isNotEmpty) postcode,
          if (district != null && district.isNotEmpty) district,
          if (city != null && city.isNotEmpty) city,
          'Казахстан',
        ].toSet().toList().join(', ');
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
        final nominatimQuery = localOnly
            ? '$cleanedQuery, Шымкент, Казахстан'
            : '$cleanedQuery, Казахстан';
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': nominatimQuery,
          'format': 'jsonv2',
          'limit': '12',
          'countrycodes': 'kz',
          'accept-language': 'ru,kk',
          'addressdetails': '1',
          'namedetails': '1',
          if (localOnly) 'viewbox': '68.5,43.2,70.8,41.5',
          if (localOnly) 'bounded': '1',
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
        centerIsShymkent &&
        _normalizeGeocodeText(cleanedQuery).contains('школа 88')) {
      addCandidate(
        title: 'Школа №88, Шымкент, Казахстан',
        latitude: 42.3885,
        longitude: 69.5752,
        score: 1,
      );
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => b.score.compareTo(a.score));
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
      if (firstPoint != null && mounted && !_hasCenteredOnLocation &&
          _fromPoint == null && _toPoint == null) {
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
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive || state == AppLifecycleState.detached) {
      _orderRefreshTimer?.cancel();
      _locationSubscription?.cancel();
      _locationSubscription = null;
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
        final shortAddress = _shortNominatimAddress(data);
        if (shortAddress != 'Точка на карте') return shortAddress;
      }
    } catch (_) {
      // Keep coordinates as a fallback when reverse geocoding is unavailable.
    }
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
      } else {
        _fromPoint = place.point;
      }
    });
    _map.move(place.point, 16);
    await _buildRoute();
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

  int get _economyFare => _roundFareTo50(_economyFareRaw);

  int _fareForClass(String vehicleClass) {
    final economyRaw = _economyFareRaw;
    switch (vehicleClass) {
      case 'Комфорт':
        return _roundFareTo50(math.max(550, economyRaw * 1.25));
      case 'Бизнес':
        return _roundFareTo50(math.max(700, economyRaw * 1.5));
      default:
        return _economyFare;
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
    if (service == BakeServiceType.intercity) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const IntercityPage()),
      );
      return;
    }
    final selected = await Navigator.of(context).push<BakeServiceType>(
      MaterialPageRoute(
        builder: (_) => ServiceSelectionPage(initialService: service),
      ),
    );
    if (selected != null && mounted) {
      setState(() => _service = selected);
    }
  }

  Future<void> _submitOrder() async {
    if (_fromPoint == null || _toPoint == null) {
      _message('Укажите адреса отправления и назначения');
      return;
    }
    setState(() => _sending = true);
    final repository = SupabaseBakeOrderRepository();
    try {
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
        vehicleClass: _service == BakeServiceType.cityTaxi ? _vehicleClass : null,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        priceKzt: _fare,
        boostCount: 0,
      ));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('jibek_passenger_active_order_id', order.id);
      if (mounted) {
        setState(() => _activeOrder = order);
        _startOrderRefresh();
      }
      final history = prefs.getStringList('bake_taxi_order_history') ?? <String>[];
      history.insert(0, jsonEncode(order.toJson()));
      await prefs.setStringList(
        'bake_taxi_order_history',
        history.take(30).toList(growable: false),
      );
      _message('Заказ отправлен: ${order.id}');
    } catch (error) {
      _message('Не удалось отправить заказ: $error');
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

  Widget _tariffCard(String title, String subtitle, String asset, String price) {
    final selected = _vehicleClass == title && _service == BakeServiceType.cityTaxi;
    return GestureDetector(
      onTap: () => _openTariff(title, asset, price),
      child: Container(
        width: 112,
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
              child: Image.asset(
                'assets/cars/$asset',
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => const Icon(
                  Icons.directions_car_rounded,
                  size: 42,
                  color: Color(0xFF475569),
                ),
              ),
            ),
          ),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
          const SizedBox(height: 3),
          Text(price, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900)),
        ]),
      ),
    );
  }

  Widget _categoryChip(String title, IconData icon, BakeServiceType service) {
    final active = _service == service;
    return Padding(
      padding: const EdgeInsets.only(right: 7),
      child: ActionChip(
        avatar: Icon(icon, size: 16, color: active ? Colors.white : const Color(0xFF263445)),
        label: Text(title, style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w800,
          color: active ? Colors.white : const Color(0xFF263445),
        )),
        backgroundColor: active ? const Color(0xFF263445) : const Color(0xFFF1F3F5),
        side: BorderSide.none,
        onPressed: () => _openServicePicker(service),
      ),
    );
  }

  LatLng? get _animatedDriverPosition {
    final from = _driverMarkerFrom;
    final to = _driverMarkerTo;
    if (to == null) return null;
    if (from == null) return to;
    final t = _driverMarkerController.value;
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
  }

  Widget _mapView() {
    final markers = <Marker>[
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
          options: MapOptions(initialCenter: _shymkent, initialZoom: 14, onTap: (_, __) => _openMapPicker(destination: true)),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'kz.baketaxi.client',
            ),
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
        if (_toPoint != null && _route.length > 1) ...[
          Positioned(
            left: 12,
            top: 12,
            child: _mapLabel('Подача', '2 мин', Icons.local_taxi_rounded),
          ),
          Positioned(
            right: 12,
            top: 12,
            child: _mapLabel(_duration, _distance, Icons.route_rounded),
          ),
        ],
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
                : const Icon(Icons.my_location_rounded),
          ),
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


  Future<void> _loadActiveOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString('jibek_passenger_active_order_id');
    if (id == null || id.isEmpty || !mounted) return;
    final repository = SupabaseBakeOrderRepository();
    try {
      final order = await repository.getOrder(orderId: id);
      if (!mounted) return;
      final terminal = order.status == BakeOrderStatus.completed ||
          order.status == BakeOrderStatus.cancelled;
      if (terminal) {
        await prefs.remove('jibek_passenger_active_order_id');
        await _saveOrderToHistory(order);
      }
      setState(() => _activeOrder = terminal ? null : order);
      if (terminal) {
        _clearDriverMarker();
        await _resetTripToFreshState();
      } else if (order.status == BakeOrderStatus.searching ||
          order.status == BakeOrderStatus.accepted ||
          order.status == BakeOrderStatus.driverArriving ||
          order.status == BakeOrderStatus.inProgress) {
        _updateDriverMarker(order);
        _startOrderRefresh();
      } else {
        _clearDriverMarker();
      }
    } catch (error) {
      _message('Не удалось загрузить активный заказ: $error');
    } finally {
      repository.close();
    }
  }

  void _startOrderRefresh() {
    _orderRefreshTimer?.cancel();
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    _orderRefreshTimer = Timer.periodic(const Duration(seconds: 3), (_) => _refreshActiveOrder());
  }

  Future<void> _refreshActiveOrder() async {
    final current = _activeOrder;
    if (current == null || !mounted || _refreshingActiveOrder) return;
    _refreshingActiveOrder = true;
    final repository = SupabaseBakeOrderRepository();
    try {
      final order = await repository.getOrder(orderId: current.id);
      if (!mounted) return;
      final terminal = order.status == BakeOrderStatus.completed ||
          order.status == BakeOrderStatus.cancelled;
      if (terminal) {
        setState(() => _activeOrder = null);
        _clearDriverMarker();
        _orderRefreshTimer?.cancel();
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('jibek_passenger_active_order_id');
        await _saveOrderToHistory(order);
        await _resetTripToFreshState();
      } else {
        setState(() => _activeOrder = order);
        _updateDriverMarker(order);
      }
    } catch (_) {
      // Keep the last known status while the network is unavailable.
    } finally {
      repository.close();
      _refreshingActiveOrder = false;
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
    } catch (_) {
      point = lastKnownPoint;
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
        content: const Text('Водитель больше не сможет принять или выполнить этот заказ.'),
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

  String _activeOrderStatusTitle(BakeOrderStatus status) => switch (status) {
        BakeOrderStatus.draft => 'Черновик',
        BakeOrderStatus.searching => 'Ищем водителя',
        BakeOrderStatus.accepted => 'Водитель найден',
        BakeOrderStatus.driverArriving => 'Водитель едет к вам',
        BakeOrderStatus.inProgress => 'Поездка началась',
        BakeOrderStatus.completed => 'Поездка завершена',
        BakeOrderStatus.cancelled => 'Заказ отменён',
      };

  Widget _activeOrderPanel() {
    final order = _activeOrder!;
    final canCancel = order.status == BakeOrderStatus.searching ||
        order.status == BakeOrderStatus.accepted ||
        order.status == BakeOrderStatus.driverArriving;
    final terminal = order.status == BakeOrderStatus.completed ||
        order.status == BakeOrderStatus.cancelled;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 12, offset: Offset(0, -3))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(child: Container(
            width: 36, height: 4,
            decoration: BoxDecoration(color: const Color(0xFFD7DCE2), borderRadius: BorderRadius.circular(4)),
          )),
          const SizedBox(height: 18),
          Text(_activeOrderStatusTitle(order.status),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Text('Куда: ${order.destination.address ?? 'Адрес назначения'}',
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: Color(0xFF475569))),
          const SizedBox(height: 5),
          Text('Стоимость: ${order.priceKzt} ₸',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
          const Spacer(),
          if (canCancel)
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _cancellingOrder ? null : _cancelActiveOrder,
                icon: _cancellingOrder
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.close_rounded),
                label: Text(_cancellingOrder ? 'Отменяем…' : 'Отменить заказ'),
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
                  backgroundColor: const Color(0xFFFFC928),
                  foregroundColor: const Color(0xFF172B3A),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                ),
                child: const Text('Новый заказ'),
              ),
            ),
          if (!canCancel && !terminal)
            const Text('Отмена недоступна после начала поездки.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        ],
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
                const Text('Адреса поездки', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                Center(
                  child: Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(color: const Color(0xFFD7DCE2), borderRadius: BorderRadius.circular(4)),
                  ),
                ),
                const SizedBox(height: 5),
                _routeAddressButton(
                  label: 'Откуда',
                  value: _from.text,
                  destination: false,
                ),
                const SizedBox(height: 8),
                _routeAddressButton(
                  label: 'Куда',
                  value: _to.text,
                  destination: true,
                  trailing: _toPoint == null
                      ? null
                      : IconButton(
                          tooltip: 'Очистить маршрут',
                          onPressed: _resetTripToFreshState,
                          icon: const Icon(Icons.close_rounded, size: 19),
                        ),
                ),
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
                  height: 34,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _categoryChip('Такси', Icons.local_taxi_rounded, BakeServiceType.cityTaxi),
                      _categoryChip('Доставка / Груз', Icons.local_shipping_rounded, BakeServiceType.freight),
                      _categoryChip('Спецтехника', Icons.car_repair_rounded, BakeServiceType.towTruck),
                      _categoryChip('Межгород', Icons.route_rounded, BakeServiceType.intercity),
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
                ],
                const SizedBox(height: 5),
                Row(children: [
                  const Expanded(
                    child: Text('Выберите тариф', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
                  ),
                  Text(_serviceTitle, style: const TextStyle(fontSize: 10, color: Color(0xFF64748B))),
                ]),
                const SizedBox(height: 6),
                SizedBox(
                  height: 132,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _tariffCard('Вместе', 'Попутчики', 'intercity.png', _tariffPriceLabel('Вместе')),
                      _tariffCard('Эконом', 'от 4 мин', 'econom.png', _tariffPriceLabel('Эконом')),
                      _tariffCard('Комфорт', 'от 2 мин', 'comfort.png', _tariffPriceLabel('Комфорт')),
                      _tariffCard('Бизнес', 'от 5 мин', 'business.png', _tariffPriceLabel('Бизнес')),
                      _tariffCard('Минивэн', 'от 6 мин', 'minivan.png', '100 ₸/км'),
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
                  onPressed: () => setState(() => _payment = _payment == 'Наличные' ? 'Карта' : 'Наличные'),
                  icon: Icon(_payment == 'Наличные' ? Icons.payments_outlined : Icons.credit_card_rounded, size: 15),
                  label: Text(_payment, maxLines: 1, softWrap: false, overflow: TextOverflow.clip,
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
                      : Text('Заказать • $_fare ₸', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900)),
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
          child: LayoutBuilder(builder: (context, constraints) {
            final mapHeight = constraints.maxHeight * 0.55;
            return Column(children: [
              SizedBox(height: mapHeight, width: double.infinity, child: Stack(fit: StackFit.expand, children: [
                _mapView(),

              ])),
              Expanded(child: _activeOrder == null ? _orderPanel() : _activeOrderPanel()),
            ]);
          }),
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
      if (!mounted) return;
      (_activeDestination ? _toFocus : _fromFocus).requestFocus();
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
        final origin = widget.passengerLocation() ??
            const LatLng(42.3154, 69.5869);
        final results = values.where((item) {
          final distanceKm = const Distance().as(
            LengthUnit.Kilometer, origin, item.point);
          return distanceKm <= 250.0;
        }).toList(growable: true);
        results.sort((a, b) {
          final distanceA = const Distance().as(
            LengthUnit.Kilometer, origin, a.point);
          final distanceB = const Distance().as(
            LengthUnit.Kilometer, origin, b.point);
          return distanceA.compareTo(distanceB);
        });
        setState(() {
          _suggestions = results.take(12).toList(growable: false);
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
    final origin = widget.passengerLocation() ??
        const LatLng(42.3154, 69.5869);
    final distanceKm = const Distance().as(
        LengthUnit.Kilometer, origin, place.point);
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
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, color: Color(0xFF172B3A),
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
              const Text(
                'Куда поедем?',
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
                hint: 'Откуда',
                color: const Color(0xFF159447),
                actionLabel: 'Моё место',
                onAction: _chooseMyLocation,
              ),
              const Divider(height: 1, indent: 30, endIndent: 12),
              _addressInput(
                destination: true,
                controller: _to,
                focusNode: _toFocus,
                hint: 'Куда',
                color: const Color(0xFFD83232),
                actionLabel: 'Карта',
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
    ++_reverseRequestId; // Ignore any reverse-geocode response for the previous map position.
    _reverseGeocodeDebounce?.cancel();
    setState(() {
      _selected = point;
      _resolving = true;
      _address = 'Точка перемещена. Определяем адрес…';
    });
    _reverseGeocodeDebounce = Timer(const Duration(milliseconds: 500), () {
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
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'jsonv2',
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': 'ru',
      });
      final response = await http.get(uri, headers: {
        'User-Agent': 'BakeTaxiPassenger/1.0',
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final shortAddress = _shortNominatimAddress(data);
        if (shortAddress != 'Точка на карте') {
          resolvedAddress = shortAddress;
        }
      }
    } catch (_) {
      // Coordinates remain available if Nominatim is temporarily unavailable.
    } finally {
      if (mounted && requestId == _reverseRequestId) {
        setState(() {
          _address = resolvedAddress;
          _resolving = false;
        });
      }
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
        ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 12,
          child: Card(
            elevation: 8,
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
                child: Image.asset(
                  'assets/cars/$asset',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(Icons.directions_car_rounded, size: 120),
                ),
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
  const ServiceSelectionPage({super.key, required this.initialService});
  final BakeServiceType initialService;

  @override
  Widget build(BuildContext context) {
    final options = <(String, String, String, BakeServiceType)>[
      ('Доставка / Посылка', 'delivery.png', 'от 1 000 ₸', BakeServiceType.parcel),
      ('Грузовой', 'cargo.png', '100 ₸/км', BakeServiceType.freight),
      ('Эвакуатор', 'tow.png', 'По тарифу', BakeServiceType.towTruck),
      ('Шиномонтаж', 'tire.png', 'По тарифу', BakeServiceType.mobileTire),
    ];
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text('Выбор услуги'),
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
            onTap: () => Navigator.pop(context, option.$4),
          ),
        )).toList(),
      ),
    );
  }
}
