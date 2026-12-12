import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:bake_taxi_shared/bake_taxi_shared.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'permissions/startup_permissions.dart';
import 'main.dart';

const _ink = Color(0xFF10243A);
const _gold = Color(0xFFE3BD70);
const _surface = Colors.white;
const _page = Color(0xFFF7F7F5);
const _muted = Color(0xFF687386);
const _intercityApiUrl = String.fromEnvironment('BAKE_TAXI_API_URL', defaultValue: String.fromEnvironment('JIBEK_API_URL'));

class PassengerHomePage extends StatefulWidget {
  const PassengerHomePage({super.key});

  @override
  State<PassengerHomePage> createState() => _PassengerHomePageState();
}

class _PassengerHomePageState extends State<PassengerHomePage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _selectedTab = 0;
  String _currentAddress = '';
  bool _loadingAddress = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        await requestBakeTaxiPermissions();
        if (mounted) _loadCurrentAddress();
      }
    });
  }

  Future<void> _loadCurrentAddress() async {
    if (_loadingAddress) return;
    setState(() => _loadingAddress = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _showLocationMessage('Включите геолокацию на телефоне');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _showLocationMessage('Разрешите доступ к геолокации, чтобы показать адрес');
        return;
      }
      final position = await Geolocator.getCurrentPosition();
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': position.latitude.toString(),
        'lon': position.longitude.toString(),
        'format': 'jsonv2',
        'accept-language': 'ru',
      });
      final response = await http.get(uri, headers: {
        'User-Agent': 'BakeTaxiPassenger/1.0',
        'Accept': 'application/json',
      });
      if (response.statusCode != 200) {
        throw Exception('Сервис адресов временно недоступен');
      }
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final address = data['address'] as Map<String, dynamic>? ?? {};
      final parts = [
        address['road'],
        address['house_number'],
        address['suburb'] ?? address['neighbourhood'],
        address['city'] ?? address['town'] ?? address['village'],
      ].where((part) => part != null && part.toString().trim().isNotEmpty)
       .map((part) => part.toString()).toList();
      if (!mounted) return;
      setState(() => _currentAddress = parts.isEmpty
          ? (data['display_name']?.toString() ?? 'Местоположение определено')
          : parts.join(', '));
    } catch (_) {
      _showLocationMessage('Не удалось определить адрес. Попробуйте ещё раз');
    } finally {
      if (mounted) setState(() => _loadingAddress = false);
    }
  }

  void _showLocationMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  void _open(BuildContext context, BakeTaxiServiceType service) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PassengerMapPage(initialService: service),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    key: _scaffoldKey,
    backgroundColor: _page,
    drawer: const _PassengerDrawer(),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
        children: [
          Row(children: [
            Builder(builder: (drawerContext) => IconButton(
              onPressed: () => Scaffold.of(drawerContext).openDrawer(),
              icon: const Icon(Icons.menu_rounded, size: 26, color: _ink),
            )),
            const Spacer(),
            const Text('Баке Такси', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: _ink)),
            const Spacer(),
            IconButton(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PassengerProfilePage())),
              icon: const Icon(Icons.notifications_none_rounded, size: 26, color: _ink),
            ),
          ]),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF142B42), Color(0xFF31536B)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('ШЫМКЕНТ', style: TextStyle(color: Color(0xFFFFD44D), fontSize: 12, fontWeight: FontWeight.w900, letterSpacing: 1.5)),
              const SizedBox(height: 6),
              const Text('Быстро. Удобно. Надёжно.', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: 12),
              InkWell(
                onTap: _loadingAddress ? null : _loadCurrentAddress,
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .14), borderRadius: BorderRadius.circular(14)),
                  child: Row(children: [
                    const Icon(Icons.location_on_rounded, color: Color(0xFFFFD44D), size: 18),
                    const SizedBox(width: 8),
                    Expanded(child: Text(
                      _loadingAddress ? 'Определяем адрес…' : (_currentAddress.isEmpty ? 'Определить моё местоположение' : _currentAddress),
                      maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
                    )),
                    if (_loadingAddress)
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    else
                      const Icon(Icons.my_location_rounded, color: Colors.white, size: 18),
                  ]),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 18),
          Material(
            color: _surface,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => _open(context, BakeTaxiServiceType.cityTaxi),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 15, vertical: 16),
                child: Row(children: [
                  Icon(Icons.search_rounded, color: _ink, size: 25),
                  SizedBox(width: 11),
                  Expanded(child: Text('Откуда и куда едем?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: _ink))),
                  Icon(Icons.arrow_forward_ios_rounded, size: 15, color: _muted),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 20),
          const Text('Услуги', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 11),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.48,
            children: [
              _ServiceCard(title: 'Такси', subtitle: 'По городу', icon: Icons.local_taxi_rounded, color: const Color(0xFFFFE58A), onTap: () => _open(context, BakeTaxiServiceType.cityTaxi)),
              _ServiceCard(title: 'Доставка', subtitle: 'Посылка', icon: Icons.inventory_2_rounded, color: const Color(0xFFF2F4F7), onTap: () => _open(context, BakeTaxiServiceType.parcel)),
              _ServiceCard(title: 'Спецтехника', subtitle: 'Эвакуатор и шиномонтаж', icon: Icons.car_repair_rounded, color: const Color(0xFFF2F4F7), onTap: () => _open(context, BakeTaxiServiceType.towTruck)),
              _ServiceCard(title: 'Межгород', subtitle: 'В другой город', icon: Icons.route_rounded, color: const Color(0xFFF2F4F7), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const IntercityPage()))),
            ],
          ),
          const SizedBox(height: 18),
          const Text('Популярные направления', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 5),
          _AddressRow(icon: Icons.flight_rounded, title: 'Аэропорт Шымкент', onTap: () => _open(context, BakeTaxiServiceType.cityTaxi)),
          _AddressRow(icon: Icons.train_rounded, title: 'Железнодорожный вокзал', onTap: () => _open(context, BakeTaxiServiceType.cityTaxi)),
          _AddressRow(icon: Icons.shopping_bag_outlined, title: 'ТРЦ Shymkent Plaza', onTap: () => _open(context, BakeTaxiServiceType.cityTaxi)),
        ],
      ),
    ),
    bottomNavigationBar: NavigationBar(
      height: 66,
      backgroundColor: Colors.white,
      indicatorColor: const Color(0xFFFFE58A),
      selectedIndex: _selectedTab,
      onDestinationSelected: (index) {
        setState(() => _selectedTab = index);
        if (index == 1 || index == 2) {
          Navigator.push(context, MaterialPageRoute(builder: (_) => const PassengerProfilePage()));
        } else if (index == 3) {
          _scaffoldKey.currentState?.openDrawer();
        }
      },
      destinations: const [
        NavigationDestination(icon: Icon(Icons.home_rounded), label: 'Главная'),
        NavigationDestination(icon: Icon(Icons.receipt_long_rounded), label: 'Заказы'),
        NavigationDestination(icon: Icon(Icons.person_rounded), label: 'Профиль'),
        NavigationDestination(icon: Icon(Icons.grid_view_rounded), label: 'Ещё'),
      ],
    ),
  );
}


class _PassengerDrawer extends StatelessWidget {
  const _PassengerDrawer();

  @override
  Widget build(BuildContext context) => Drawer(
    backgroundColor: _surface,
    child: SafeArea(child: ListView(padding: EdgeInsets.zero, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
        decoration: const BoxDecoration(color: _ink),
        child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 27, backgroundColor: _gold, child: Icon(Icons.local_taxi_rounded, color: _ink, size: 30)),
          SizedBox(height: 12),
          Text('Bake Taxi', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
          Text('Пассажирское приложение', style: TextStyle(color: Color(0xFFD9E0E8), fontSize: 12)),
        ]),
      ),
      _drawerItem(context, Icons.home_rounded, 'Главная', () => Navigator.pop(context)),
      _drawerItem(context, Icons.receipt_long_rounded, 'Мои поездки', () {
        Navigator.pop(context);
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PassengerProfilePage()));
      }),
      _drawerItem(context, Icons.favorite_border_rounded, 'Избранные адреса', () {
        Navigator.pop(context);
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PassengerFavoritesPage()));
      }),
      _drawerItem(context, Icons.credit_card_rounded, 'Способы оплаты', () => _showInfo(context, 'Способы оплаты')),
      _drawerItem(context, Icons.notifications_none_rounded, 'Уведомления', () => _showInfo(context, 'Уведомления')),
      _drawerItem(context, Icons.help_outline_rounded, 'Поддержка', () => _showInfo(context, 'Поддержка')),
      _drawerItem(context, Icons.info_outline_rounded, 'О приложении', () => _showInfo(context, 'Bake Taxi')),
    ])),
  );

  Widget _drawerItem(BuildContext context, IconData icon, String title, VoidCallback onTap) =>
    ListTile(leading: Icon(icon, color: _ink), title: Text(title, style: const TextStyle(color: _ink, fontWeight: FontWeight.w700)), onTap: onTap);

  void _showInfo(BuildContext context, String title) {
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$title — раздел будет подключён отдельно')));
  }
}

class PassengerProfilePage extends StatefulWidget {
  const PassengerProfilePage({super.key});
  @override
  State<PassengerProfilePage> createState() => _PassengerProfilePageState();
}

class _PassengerProfilePageState extends State<PassengerProfilePage> {
  static const _historyKey = 'bake_taxi_order_history';
  List<BakeTaxiOrderRequest> _orders = [];
  bool _loading = true;

  @override
  void initState() { super.initState(); _loadHistory(); }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_historyKey) ?? const <String>[];
      final orders = <BakeTaxiOrderRequest>[];
      for (final item in raw) {
        try {
          final decoded = jsonDecode(item);
          if (decoded is! Map) continue;
          orders.add(BakeTaxiOrderRequest.fromJson(
            Map<String, Object?>.from(decoded),
          ));
        } catch (_) {
          // Ignore a damaged legacy entry without hiding the rest of history.
        }
      }
      if (mounted) setState(() { _orders = orders; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _orders = []; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _page,
    appBar: AppBar(title: const Text('Профиль'), backgroundColor: _surface, foregroundColor: _ink, elevation: 0),
    body: ListView(padding: const EdgeInsets.all(18), children: [
      Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(color: _ink, borderRadius: BorderRadius.circular(24)),
        child: const Column(children: [
          CircleAvatar(radius: 38, backgroundColor: _gold, child: Icon(Icons.person_rounded, color: _ink, size: 42)),
          SizedBox(height: 12),
          Text('Пассажир Bake Taxi', style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900)),
          SizedBox(height: 4),
          Text('Ваш профиль', style: TextStyle(color: Color(0xFFD9E0E8))),
        ]),
      ),
      const SizedBox(height: 14),
      const SizedBox(height: 18),
      const Text('Последние поездки', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: _ink)),
      const SizedBox(height: 8),
      if (_loading) const Center(child: Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator()))
      else if (_orders.isEmpty) const Card(color: _surface, child: Padding(padding: EdgeInsets.all(16), child: Text('Пока поездок нет. Здесь появятся ваши оформленные заказы.', style: TextStyle(color: _muted))))
      else ..._orders.take(10).map((order) => Card(
        color: _surface, elevation: 0, margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: const Icon(Icons.local_taxi_rounded, color: _ink),
          title: Text(order.destination.address ?? 'Заказ ${order.id}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${_serviceTitle(order.service)} • ${_statusTitle(order.status)}'),
          trailing: Text('${order.createdAt.toLocal().day.toString().padLeft(2, '0')}.${order.createdAt.toLocal().month.toString().padLeft(2, '0')}.${order.createdAt.toLocal().year}', style: const TextStyle(fontSize: 11, color: _muted)),
        ),
      )),
      _profileItem(Icons.receipt_long_rounded, 'История заказов'),
      _profileItem(Icons.favorite_border_rounded, 'Избранные адреса', onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PassengerFavoritesPage()))),
      _profileItem(Icons.credit_card_rounded, 'Способы оплаты'),
      _profileItem(Icons.notifications_none_rounded, 'Уведомления'),
      _profileItem(Icons.help_outline_rounded, 'Поддержка'),
      _profileItem(Icons.info_outline_rounded, 'О приложении'),
    ]),
  );

  String _serviceTitle(BakeTaxiServiceType service) => switch (service) {
    BakeTaxiServiceType.cityTaxi => 'Такси', BakeTaxiServiceType.intercity => 'Межгород',
    BakeTaxiServiceType.parcel => 'Доставка', BakeTaxiServiceType.intercityParcel => 'Межгород · Посылка', BakeTaxiServiceType.freight => 'Грузовой',
    BakeTaxiServiceType.towTruck => 'Эвакуатор', BakeTaxiServiceType.mobileTire => 'Шиномонтаж',
  };

  String _statusTitle(BakeTaxiOrderStatus status) => switch (status) {
    BakeTaxiOrderStatus.draft => 'Черновик', BakeTaxiOrderStatus.searching => 'Ищем водителя',
    BakeTaxiOrderStatus.accepted => 'Водитель найден', BakeTaxiOrderStatus.driverArriving => 'Водитель едет',
    BakeTaxiOrderStatus.inProgress => 'В поездке', BakeTaxiOrderStatus.completed => 'Завершена',
    BakeTaxiOrderStatus.cancelled => 'Отменена',
  };

  Widget _profileItem(IconData icon, String title, {VoidCallback? onTap}) => Card(
    color: _surface, elevation: 0, margin: const EdgeInsets.only(bottom: 8),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    child: ListTile(leading: Icon(icon, color: _ink), title: Text(title, style: const TextStyle(color: _ink, fontWeight: FontWeight.w700)), trailing: const Icon(Icons.chevron_right_rounded, color: _muted), onTap: onTap),
  );
}


class PassengerFavoritesPage extends StatefulWidget {
  const PassengerFavoritesPage({super.key});

  @override
  State<PassengerFavoritesPage> createState() => _PassengerFavoritesPageState();
}

class _PassengerFavoritesPageState extends State<PassengerFavoritesPage> {
  static const _favoritesKey = 'bake_taxi_favorite_addresses';
  List<String> _addresses = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _addresses = prefs.getStringList(_favoritesKey) ?? [];
      _loading = false;
    });
  }

  Future<void> _addAddress() async {
    final controller = TextEditingController();
    final address = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Новый адрес'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Название или адрес'),
          textCapitalization: TextCapitalization.sentences,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (address == null || address.isEmpty || !mounted) return;
    if (_addresses.any((item) => item.toLowerCase() == address.toLowerCase())) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Этот адрес уже сохранён')));
      return;
    }
    final updated = [..._addresses, address];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoritesKey, updated);
    if (mounted) setState(() => _addresses = updated);
  }

  Future<void> _removeAddress(String address) async {
    final updated = _addresses.where((item) => item != address).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favoritesKey, updated);
    if (mounted) setState(() => _addresses = updated);
  }

  void _selectAddress(String address) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PassengerMapPage(
        initialService: BakeTaxiServiceType.cityTaxi,
        initialDestination: address,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _page,
    appBar: AppBar(
      title: const Text('Избранные адреса'),
      backgroundColor: _surface,
      foregroundColor: _ink,
      elevation: 0,
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _addAddress,
      backgroundColor: _gold,
      foregroundColor: _ink,
      icon: const Icon(Icons.add),
      label: const Text('Добавить адрес'),
    ),
    body: _loading
      ? const Center(child: CircularProgressIndicator())
      : _addresses.isEmpty
        ? const Center(child: Padding(
            padding: EdgeInsets.all(28),
            child: Text('Здесь будут ваши любимые адреса. Нажмите «Добавить адрес», чтобы сохранить первый.', textAlign: TextAlign.center, style: TextStyle(color: _muted)),
          ))
        : ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
            itemCount: _addresses.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final address = _addresses[index];
              return Card(
                color: _surface,
                elevation: 0,
                child: ListTile(
                  leading: const Icon(Icons.favorite_rounded, color: _ink),
                  title: Text(address, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: const Text('Нажмите, чтобы выбрать адрес назначения'),
                  onTap: () => _selectAddress(address),
                  trailing: IconButton(
                    tooltip: 'Удалить адрес',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _removeAddress(address),
                  ),
                ),
              );
            },
          ),
  );
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({required this.title, required this.subtitle, required this.icon, required this.color, required this.onTap});
  final String title, subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Material(
    color: _surface, borderRadius: BorderRadius.circular(22),
    child: InkWell(
      onTap: onTap, borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(width: 46, height: 46, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(15), border: Border.all(color: const Color(0xFFDCE3EB))), child: Icon(icon, color: _ink, size: 27)),
          const Spacer(),
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _ink)),
          Text(subtitle, style: const TextStyle(fontSize: 12, color: _muted)),
        ]),
      ),
    ),
  );
}


class _AddressRow extends StatelessWidget {
  const _AddressRow({required this.icon, required this.title, required this.onTap});
  final IconData icon; final String title; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero, leading: Icon(icon, color: _muted),
    title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, color: _ink)),
    trailing: const Icon(Icons.chevron_right_rounded, color: _muted),
    onTap: onTap,
  );
}

class IntercityPage extends StatefulWidget {
  const IntercityPage({super.key});
  @override
  State<IntercityPage> createState() => _IntercityPageState();
}

class _IntercityPageState extends State<IntercityPage> {
  final _origin = TextEditingController(text: 'Шымкент');
  final _destination = TextEditingController();
  final _senderName = TextEditingController();
  final _senderPhone = TextEditingController();
  final _recipientName = TextEditingController();
  final _recipientPhone = TextEditingController();
  final _parcelDescription = TextEditingController();
  final _parcelWeight = TextEditingController();
  final _parcelPrice = TextEditingController();
  int _seats = 1;
  String _tripType = 'Место в машине';
  String _mode = 'Поездка';
  bool _parcelEnabled = true;

  @override
  void initState() {
    super.initState();
    _loadParcelAvailability();
  }

  Future<void> _loadParcelAvailability() async {
    if (_intercityApiUrl.isEmpty) return;
    try {
      final response = await http.get(Uri.parse(_intercityApiUrl).resolve('/v1/config/services'));
      if (response.statusCode != 200) return;
      final config = jsonDecode(response.body) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _parcelEnabled = config['parcelEnabled'] == true;
        if (!_parcelEnabled) _mode = 'Поездка';
      });
    } catch (_) {
      // The server enforces availability when submitting; keep the form usable offline.
    }
  }

  @override
  void dispose() {
    _origin.dispose();
    _destination.dispose();
    _senderName.dispose();
    _senderPhone.dispose();
    _recipientName.dispose();
    _recipientPhone.dispose();
    _parcelDescription.dispose();
    _parcelWeight.dispose();
    _parcelPrice.dispose();
    super.dispose();
  }

  Widget _field(TextEditingController controller, String label, {TextInputType? keyboard, int lines = 1, int? maxLength}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: controller,
          keyboardType: keyboard,
          maxLines: lines,
          maxLength: maxLength,
          decoration: InputDecoration(labelText: label),
        ),
      );

  void _continue() {
    final origin = _origin.text.trim();
    final destination = _destination.text.trim();
    if (origin.isEmpty || destination.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Укажите город отправления и город доставки')),
      );
      return;
    }
    if (_mode == 'Посылка') {
      final requiredFields = [
        _senderName, _senderPhone, _recipientName, _recipientPhone,
        _parcelDescription, _parcelWeight, _parcelPrice,
      ];
      if (requiredFields.any((field) => field.text.trim().isEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Заполните все данные отправления и получателя')),
        );
        return;
      }
      final price = int.tryParse(_parcelPrice.text.replaceAll(' ', '').trim());
      final weight = double.tryParse(_parcelWeight.text.replaceAll(',', '.').trim());
      if (price == null || price < 250 || price > 10000000) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Укажите цену от 250 ₸ до 10 000 000 ₸')),
        );
        return;
      }
      if (weight == null || weight <= 0 || weight > 1000) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Укажите корректный вес посылки')),
        );
        return;
      }
      final note = [
        'МЕЖГОРОД • ПОСЫЛКА',
        'Отправитель: ${_senderName.text.trim()}',
        'Телефон отправителя: ${_senderPhone.text.trim()}',
        'Получатель: ${_recipientName.text.trim()}',
        'Телефон получателя: ${_recipientPhone.text.trim()}',
        'Содержимое: ${_parcelDescription.text.trim()}',
        'Вес: ${weight.toString()} кг',
      ].join('; ');
      Navigator.push(context, MaterialPageRoute(builder: (_) => PassengerMapPage(
        initialService: BakeTaxiServiceType.intercityParcel,
        initialPickup: origin,
        initialDestination: destination,
        initialNote: note,
        initialPriceKzt: price,
      )));
      return;
    }
    Navigator.push(context, MaterialPageRoute(builder: (_) => PassengerMapPage(
      initialService: BakeTaxiServiceType.intercity,
      initialPickup: origin,
      initialDestination: destination,
      initialNote: _tripType == 'Место в машине'
          ? 'Межгород: с попутчиками; мест: $_seats'
          : 'Межгород: весь салон',
    )));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _page,
    appBar: AppBar(
      title: const Text('Межгород', style: TextStyle(fontWeight: FontWeight.w900)),
      backgroundColor: _surface,
      foregroundColor: _ink,
      elevation: 0,
    ),
    body: ListView(padding: const EdgeInsets.all(18), children: [
      const Text('Междугородние заказы', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: _ink)),
      const SizedBox(height: 14),
      SegmentedButton<String>(
        segments: [
          const ButtonSegment(value: 'Поездка', label: Text('Поездка'), icon: Icon(Icons.directions_car_rounded)),
          if (_parcelEnabled)
            const ButtonSegment(value: 'Посылка', label: Text('Посылка'), icon: Icon(Icons.inventory_2_rounded)),
        ],
        selected: {_mode},
        onSelectionChanged: (value) => setState(() => _mode = value.first),
      ),
      const SizedBox(height: 18),
      _field(_origin, 'Город отправления', maxLength: 80),
      _field(_destination, 'Город доставки', maxLength: 80),
      if (_mode == 'Поездка') ...[
        Card(
          color: _surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEDEDE8))),
          child: Column(children: [
            RadioListTile<String>(
              value: 'Место в машине',
              groupValue: _tripType,
              onChanged: (v) => setState(() => _tripType = v ?? 'Место в машине'),
              title: const Text('С попутчиками', style: TextStyle(fontWeight: FontWeight.w900)),
              subtitle: const Text('Место в машине'),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 12),
                Row(children: [
                  const Expanded(child: Text('Количество мест', style: TextStyle(fontWeight: FontWeight.w700))),
                  IconButton(onPressed: _seats > 1 ? () => setState(() => _seats--) : null, icon: const Icon(Icons.remove_circle_outline)),
                  Text('$_seats', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                  IconButton(onPressed: _seats < 4 ? () => setState(() => _seats++) : null, icon: const Icon(Icons.add_circle_outline)),
                ]),
                const Text('Цена будет рассчитана по маршруту', style: TextStyle(color: _muted, fontSize: 12)),
              ]),
            ),
          ]),
        ),
        Card(
          color: _surface,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEDEDE8))),
          child: RadioListTile<String>(
            value: 'Весь салон',
            groupValue: _tripType,
            onChanged: (v) => setState(() => _tripType = v ?? 'Место в машине'),
            title: const Text('Весь салон', style: TextStyle(fontWeight: FontWeight.w900)),
            subtitle: const Text('Отдельная машина для вашей поездки • цена рассчитывается по маршруту'),
          ),
        ),
      ] else ...[
        const Text('Данные отправления', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: _ink)),
        _field(_senderName, 'Имя отправителя', maxLength: 50),
        _field(_senderPhone, 'Телефон отправителя', keyboard: TextInputType.phone, maxLength: 20),
        _field(_recipientName, 'Имя получателя', maxLength: 50),
        _field(_recipientPhone, 'Телефон получателя', keyboard: TextInputType.phone, maxLength: 20),
        _field(_parcelDescription, 'Что находится в посылке?', lines: 2, maxLength: 120),
        _field(_parcelWeight, 'Вес, кг', keyboard: const TextInputType.numberWithOptions(decimal: true), maxLength: 8),
        _field(_parcelPrice, 'Предлагаемая цена доставки, ₸', keyboard: TextInputType.number, maxLength: 10),
        const Text(
          'Посылка появится в общей ленте межгорода. Водители увидят ваш маршрут, описание, вес и предложенную цену.',
          style: TextStyle(color: _muted, fontSize: 12, height: 1.4),
        ),
      ],
      const SizedBox(height: 16),
      SizedBox(
        height: 56,
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _ink),
          onPressed: _continue,
          child: const Text('Продолжить', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
        ),
      ),
    ]),
  );
}
