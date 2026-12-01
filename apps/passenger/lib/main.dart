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

class PlaceResult {
  const PlaceResult(this.title, this.point);
  final String title;
  final LatLng point;
}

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
  Timer? _suggestionDebounce;
  List<PlaceResult> _addressSuggestions = const [];
  bool? _activeSuggestionDestination;
  bool _loadingSuggestions = false;
  int _suggestionRequestId = 0;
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
    _suggestionDebounce?.cancel();
    _locationSubscription?.cancel();
    super.dispose();
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value), behavior: SnackBarBehavior.floating),
    );
  }

  String _normalizeGeocodeText(String value) {
    var text = value.toLowerCase().replaceAll('ё', 'е');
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

  void _onAddressChanged(String query, {required bool destination}) {
    _suggestionDebounce?.cancel();
    final requestId = ++_suggestionRequestId;
    if (query.trim().length < 2) {
      setState(() {
        _addressSuggestions = const [];
        _activeSuggestionDestination = null;
        _loadingSuggestions = false;
      });
      return;
    }
    setState(() {
      _activeSuggestionDestination = destination;
      _addressSuggestions = const [];
      _loadingSuggestions = true;
    });
    _suggestionDebounce = Timer(const Duration(milliseconds: 350), () async {
      const headers = {
        'User-Agent': 'BakeTaxiPassenger/1.0',
        'Accept': 'application/json',
      };
      final center = _shymkent;
      final localOnly = !_hasExplicitOtherCity(query);
      try {
        final params = <String, String>{
          'q': query.trim(),
          'limit': '20',
          'lang': 'ru',
          'lat': center.latitude.toString(),
          'lon': center.longitude.toString(),
          'zoom': '14',
          'location_bias_scale': '0.1',
          if (localOnly) 'countrycode': 'KZ',
          if (localOnly) 'bbox': '68.5,41.5,70.8,43.2',
        };
        final uri = Uri.https('photon.komoot.io', '/api/', params);
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 8));
        final suggestions = <PlaceResult>[];
        if (response.statusCode == 200) {
          final collection = jsonDecode(response.body) as Map<String, dynamic>;
          final features = collection['features'] as List<dynamic>? ?? const [];
          for (final raw in features) {
            if (raw is! Map<String, dynamic>) continue;
            final geometry = raw['geometry'] as Map<String, dynamic>?;
            final coordinates = geometry?['coordinates'] as List<dynamic>?;
            final properties = raw['properties'] as Map<String, dynamic>? ?? {};
            if (coordinates == null || coordinates.length < 2) continue;
            final lon = (coordinates[0] as num).toDouble();
            final lat = (coordinates[1] as num).toDouble();
            if (!lat.isFinite || !lon.isFinite ||
                lat < -90 || lat > 90 || lon < -180 || lon > 180) continue;
            if (localOnly &&
                !(lat >= 41.5 && lat <= 43.2 && lon >= 68.5 && lon <= 70.8)) {
              continue;
            }
            final name = properties['name']?.toString();
            final street = properties['street']?.toString();
            final house = properties['housenumber']?.toString();
            final district = properties['district']?.toString() ??
                properties['locality']?.toString() ??
                properties['suburb']?.toString();
            final city = properties['city']?.toString() ??
                properties['town']?.toString() ??
                properties['village']?.toString();
            final parts = <String>[
              if (name != null && name.isNotEmpty) name,
              if (street != null && street.isNotEmpty)
                '$street${house == null || house.isEmpty ? '' : ' $house'}',
              if (district != null && district.isNotEmpty) district,
              if (city != null && city.isNotEmpty) city,
              if (properties['country']?.toString().isNotEmpty ?? false)
                properties['country'].toString(),
            ];
            final title = parts.toSet().join(', ');
            if (title.isEmpty) continue;
            if (!suggestions.any((item) =>
                item.point.latitude == lat && item.point.longitude == lon)) {
              suggestions.add(PlaceResult(title, LatLng(lat, lon)));
            }
          }
        }
        // Supplement short Photon lists with Nominatim address matches.
        if (suggestions.length < 6) {
          try {
            final nominatimParams = <String, String>{
              'q': query.trim(),
              'format': 'jsonv2',
              'limit': '10',
              'addressdetails': '1',
              'accept-language': 'ru,kk',
              if (localOnly) 'countrycodes': 'kz',
              if (localOnly) 'viewbox': '68.5,43.2,70.8,41.5',
              if (localOnly) 'bounded': '1',
            };
            final nominatimUri = Uri.https('nominatim.openstreetmap.org', '/search', nominatimParams);
            final nominatimResponse = await http.get(nominatimUri, headers: headers)
                .timeout(const Duration(seconds: 9));
            if (nominatimResponse.statusCode == 200) {
              final results = jsonDecode(nominatimResponse.body) as List<dynamic>;
              for (final raw in results) {
                if (raw is! Map<String, dynamic>) continue;
                final lat = double.tryParse(raw['lat']?.toString() ?? '');
                final lon = double.tryParse(raw['lon']?.toString() ?? '');
                if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) continue;
                if (localOnly && !(lat >= 41.5 && lat <= 43.2 && lon >= 68.5 && lon <= 70.8)) continue;
                final address = raw['address'] as Map<String, dynamic>? ?? {};
                final road = address['road'] ?? address['pedestrian'] ?? address['residential'] ??
                    address['living_street'] ?? address['service'] ?? address['unclassified'] ??
                    address['tertiary'] ?? address['secondary'] ?? address['primary'];
                final house = address['house_number'];
                final locality = address['suburb'] ?? address['city_district'] ??
                    address['quarter'] ?? address['neighbourhood'];
                final city = address['city'] ?? address['town'] ?? address['village'] ?? address['municipality'];
                final display = raw['display_name']?.toString();
                final title = <String>[
                  if (raw['name'] != null && raw['name'].toString().trim().isNotEmpty) raw['name'].toString(),
                  if (road != null) road.toString() + (house == null ? '' : ' ' + house.toString()),
                  if (locality != null) locality.toString(),
                  if (city != null) city.toString(),
                  if (address['country'] != null) address['country'].toString(),
                ].toSet().join(', ');
                final resolvedTitle = title.isNotEmpty ? title : (display ?? query.trim());
                final duplicate = suggestions.any((item) =>
                    item.point.latitude.toStringAsFixed(4) == lat.toStringAsFixed(4) &&
                    item.point.longitude.toStringAsFixed(4) == lon.toStringAsFixed(4));
                if (!duplicate) suggestions.add(PlaceResult(resolvedTitle, LatLng(lat, lon)));
              }
            }
          } catch (_) {
            // Keep Photon results if Nominatim is unavailable.
          }
        }
        if (!mounted || requestId != _suggestionRequestId) return;
        setState(() {
          _addressSuggestions = suggestions.take(12).toList(growable: false);
          _loadingSuggestions = false;
        });
      } catch (_) {
        if (!mounted || requestId != _suggestionRequestId) return;
        setState(() {
          _addressSuggestions = const [];
          _loadingSuggestions = false;
        });
      }
    });
  }

  Widget _suggestionsPanel({required bool destination}) {
    if (_activeSuggestionDestination != destination) return const SizedBox.shrink();
    if (_loadingSuggestions) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: SizedBox(
          width: 20, height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        )),
      );
    }
    if (_addressSuggestions.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(42, 8, 8, 10),
        child: Text('Адреса не найдены. Продолжайте ввод или проверьте написание.',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
      );
    }
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.40),
      margin: const EdgeInsets.only(bottom: 7, left: 34, right: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE2E8F0)),
        borderRadius: BorderRadius.circular(12),
        boxShadow: const [BoxShadow(
          color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 3),
        )],
      ),
      child: ListView.separated(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: _addressSuggestions.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final item = _addressSuggestions[index];
          return InkWell(
            onTap: () => _selectAddressSuggestion(item, destination: destination),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(destination ? Icons.location_on_outlined : Icons.trip_origin,
                    size: 19, color: destination
                        ? const Color(0xFFD83232) : const Color(0xFF159447)),
                const SizedBox(width: 9),
                Expanded(child: Text(
                  item.title,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, height: 1.25,
                      fontWeight: FontWeight.w600),
                )),
              ]),
            ),
          );
        },
      ),
    );
  }

  void _selectAddressSuggestion(PlaceResult result, {required bool destination}) {
    setState(() {
      if (destination) {
        _to.text = result.title;
        _toPoint = result.point;
      } else {
        _from.text = result.title;
        _fromPoint = result.point;
      }
      _addressSuggestions = const [];
      _activeSuggestionDestination = null;
      _loadingSuggestions = false;
    });
    _suggestionDebounce?.cancel();
    _map.move(result.point, 15);
    _buildRoute();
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

  Future<void> _searchFrom() async {
    final query = _from.text.trim();
    if (query.isEmpty) return _findMe();
    setState(() => _searching = true);
    try {
      final result = await _geocode(query, preferShymkent: true);
      if (result == null) {
        _message('Адрес отправления не найден');
        return;
      }
      setState(() => _fromPoint = result.point);
      _map.move(result.point, 15);
      await _buildRoute();
    } catch (error) {
      _message('Ошибка поиска адреса: $error');
    } finally {
      if (mounted) setState(() => _searching = false);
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
    final inShymkent = point.longitude >= 68.5 &&
        point.longitude <= 70.8 &&
        point.latitude >= 41.5 &&
        point.latitude <= 43.2;

    if (inShymkent) {
      try {
        final uri = Uri.https('photon.komoot.io', '/reverse/', {
          'lat': point.latitude.toString(),
          'lon': point.longitude.toString(),
          'lang': 'ru',
        });
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 7));
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body) as Map<String, dynamic>;
          final features = data['features'] as List<dynamic>? ?? [];
          if (features.isNotEmpty) {
            final properties =
                (features.first as Map<String, dynamic>)['properties']
                    as Map<String, dynamic>? ?? {};
            final name = properties['name']?.toString();
            final street = properties['street']?.toString();
            final house = properties['housenumber']?.toString();
            final district = properties['district']?.toString() ??
                properties['locality']?.toString();
            final parts = <String>[
              if (name != null && name.isNotEmpty) name,
              if (street != null && street.isNotEmpty && street != name)
                street,
              if (house != null && house.isNotEmpty) 'дом $house',
              if (district != null && district.isNotEmpty) district,
              'Шымкент',
              'Казахстан',
            ];
            // Не принимаем название района/города за полный адрес:
            // при отсутствии улицы или номера дома используем Nominatim.
            if (street != null &&
                street.trim().isNotEmpty &&
                house != null &&
                house.toString().trim().isNotEmpty) {
              return parts.toSet().toList().join(', ');
            }
          }
        }
      } catch (_) {
        // Use Nominatim if Photon is unavailable.
      }
    }

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'format': 'jsonv2',
        'zoom': '18',
        'addressdetails': '1',
        'accept-language': 'ru',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final address = data['address'] as Map<String, dynamic>? ?? {};
        final road = address['road'] ?? address['pedestrian'] ??
            address['residential'] ?? address['living_street'] ??
            address['service'] ?? address['unclassified'] ??
            address['tertiary'] ?? address['secondary'] ??
            address['primary'] ?? address['footway'] ??
            address['path'] ?? address['cycleway'];
        final house = address['house_number'];
        final district = address['suburb'] ?? address['city_district'] ??
            address['borough'] ?? address['quarter'] ??
            address['neighbourhood'];
        final city = address['city'] ?? address['town'] ??
            address['village'] ?? address['municipality'];
        final parts = <String>[
          if (road != null) road.toString(),
          if (house != null) 'дом $house',
          if (district != null) district.toString(),
          if (city != null) city.toString(),
          'Казахстан',
        ];
        final full = parts.toSet().toList().join(', ');
        if (road != null || city != null) return full;
        final displayName = data['display_name']?.toString();
        if (displayName != null && displayName.isNotEmpty) return displayName;
      }
    } catch (_) {
      // Keep coordinates as a fallback.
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

  Future<void> _openMapPicker({required bool destination}) async {
    final gpsPoint = await _getCurrentPassengerPoint();
    if (!mounted) return;
    final initial = destination
        ? (_toPoint ?? _fromPoint ?? gpsPoint ?? _shymkent)
        : (_fromPoint ?? gpsPoint ?? _shymkent);
    final result = await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => MapPointPickerPage(
          initialPoint: initial,
          title: 'Выбор на карте',
        ),
      ),
    );
    if (result == null || !mounted) return;

    _suggestionDebounce?.cancel();
    ++_suggestionRequestId;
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
      _addressSuggestions = const [];
      _activeSuggestionDestination = null;
      _loadingSuggestions = false;
    });
    _map.move(result.point, 16);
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
    _suggestionDebounce?.cancel();
    ++_suggestionRequestId;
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
        _addressSuggestions = const [];
        _activeSuggestionDestination = null;
        _loadingSuggestions = false;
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
                _addressField(
                  label: 'Откуда • точка A', controller: _from, icon: Icons.trip_origin_rounded,
                  color: const Color(0xFF159447), onSearch: _searchFrom,
                  onChanged: (value) => _onAddressChanged(value, destination: false),
                  trailing: IconButton(
                    tooltip: 'Выбрать отправление на карте',
                    onPressed: () => _openMapPicker(destination: false),
                    icon: const Icon(Icons.map_outlined, size: 21),
                  ),
                ),
                _suggestionsPanel(destination: false),
                const Divider(height: 1),
                _addressField(
                  label: 'Куда • точка B', controller: _to, icon: Icons.location_on_rounded,
                  color: const Color(0xFFD83232), onSearch: _searchDestination,
                  onChanged: (value) => _onAddressChanged(value, destination: true),
                  hintText: 'Куда едем?',
                  trailing: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (_toPoint != null)
                      SizedBox(
                        width: 34,
                        height: 32,
                        child: IconButton(
                          tooltip: 'Очистить маршрут',
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          onPressed: _resetTripToFreshState,
                          icon: const Icon(Icons.close_rounded, size: 19),
                        ),
                      ),
                    SizedBox(
                      width: 34,
                      height: 32,
                      child: IconButton(
                        tooltip: 'Выбрать назначение на карте',
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _openMapPicker(destination: true),
                        icon: const Icon(Icons.map_outlined, size: 20),
                      ),
                    ),
                    SizedBox(
                      width: 34,
                      height: 32,
                      child: IconButton(
                        tooltip: 'Добавить остановку',
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _addStop = !_addStop),
                        icon: Icon(_addStop ? Icons.remove_circle_outline : Icons.add_circle_outline, size: 19),
                      ),
                    ),
                  ]),
                ),
                _suggestionsPanel(destination: true),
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
            // Expand the order panel while address matches are displayed.
            final suggestionsOpen = _activeSuggestionDestination != null;
            final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
            // Give the address panel the whole available screen while typing;
            // the map returns when the keyboard is dismissed.
            final mapHeight = keyboardOpen
                ? 0.0
                : constraints.maxHeight * (suggestionsOpen ? 0.32 : 0.55);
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
      _address = 'Определяем полный адрес…';
    });
    var resolvedAddress = 'Адрес не определён • '
        + point.latitude.toStringAsFixed(6) + ', '
        + point.longitude.toStringAsFixed(6);
    try {
      var photonResolved = false;
      final inShymkent = point.longitude >= 68.5 &&
          point.longitude <= 70.8 &&
          point.latitude >= 41.5 &&
          point.latitude <= 43.2;
      if (inShymkent) {
        try {
          final photonUri = Uri.https('photon.komoot.io', '/reverse/', {
            'lat': point.latitude.toString(),
            'lon': point.longitude.toString(),
            'lang': 'ru',
          });
          final photonResponse = await http.get(photonUri, headers: {
            'User-Agent': 'BakeTaxiPassenger/1.0',
            'Accept': 'application/json',
          }).timeout(const Duration(seconds: 7));
          if (photonResponse.statusCode == 200) {
            final collection = jsonDecode(photonResponse.body) as Map<String, dynamic>;
            final features = collection['features'] as List<dynamic>? ?? [];
            if (features.isNotEmpty) {
              final feature = features.first as Map<String, dynamic>;
              final properties = feature['properties'] as Map<String, dynamic>? ?? {};
              final name = properties['name']?.toString();
              final street = properties['street']?.toString();
              final house = properties['housenumber']?.toString();
              final district = properties['district']?.toString() ??
                  properties['locality']?.toString();
              final streetLine = [
                if (street != null && street.isNotEmpty) street,
                if (house != null && house.isNotEmpty) house,
              ].join(' ');
              // A nearby POI or city name is not a street address.
              // Let Nominatim resolve the actual road/house when Photon
              // cannot provide street-level details.
              // Prefer a house-level address. If Photon only knows the
              // street, let Nominatim try to resolve the building number.
              if (streetLine.isNotEmpty &&
                  house != null &&
                  house.trim().isNotEmpty) {
                final parts = <String>[
                  if (name != null && name.isNotEmpty && name != streetLine) name,
                  streetLine,
                  if (district != null && district.isNotEmpty) district,
                  'Шымкент',
                  'Казахстан',
                ];
                resolvedAddress = parts.toSet().toList().join(', ');
                photonResolved = true;
              }
            }
          }
        } catch (_) {
          // Photon fallback: use Nominatim below.
        }
      }

      // Photon is preferred for Shymkent; Nominatim remains the fallback
      // and handles reverse geocoding outside the city.
      if (!photonResolved) {
        final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
          'lat': point.latitude.toString(),
          'lon': point.longitude.toString(),
          'format': 'jsonv2',
          'zoom': '18',
          'addressdetails': '1',
          'accept-language': 'ru',
        });
        final response = await http.get(uri, headers: {
          'User-Agent': 'BakeTaxiPassenger/1.0',
          'Accept': 'application/json',
        }).timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) throw Exception('Address service error');
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final a = data['address'] as Map<String, dynamic>? ?? {};
        final road = a['road'] ?? a['pedestrian'] ?? a['residential'] ??
            a['living_street'] ?? a['service'] ?? a['unclassified'] ??
            a['tertiary'] ?? a['secondary'] ?? a['primary'] ??
            a['footway'] ?? a['path'] ?? a['cycleway'];
        final house = a['house_number'];
        final district = a['suburb'] ?? a['city_district'] ?? a['borough'] ??
            a['quarter'] ?? a['neighbourhood'];
        final city = a['city'] ?? a['town'] ?? a['village'] ??
            a['municipality'] ?? 'Шымкент';
        final displayName = data['display_name']?.toString();
        final full = [
          if (road != null) road.toString(),
          if (house != null) 'дом ' + house.toString(),
          if (district != null) district.toString(),
          city.toString(),
          'Казахстан',
        ].join(', ');
        resolvedAddress = road == null
            ? ((displayName != null && displayName.isNotEmpty)
                ? displayName
                : full)
            : full;
      }
    } catch (_) {
      // Keep the selected coordinates as a usable destination if reverse lookup fails.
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
