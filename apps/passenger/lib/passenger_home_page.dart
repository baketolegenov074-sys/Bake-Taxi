import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:bake_shared/bake_shared.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'permissions/startup_permissions.dart';
import 'main.dart';

const _ink = Color(0xFF10243A);
const _gold = Color(0xFFE3BD70);
const _surface = Colors.white;
const _page = Color(0xFFF7F7F5);
const _muted = Color(0xFF687386);

class PassengerHomePage extends StatefulWidget {
  const PassengerHomePage({super.key});

  @override
  State<PassengerHomePage> createState() => _PassengerHomePageState();
}

class _PassengerHomePageState extends State<PassengerHomePage> {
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

  void _open(BuildContext context, BakeServiceType service) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PassengerMapPage(initialService: service),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _page,
    drawer: const _PassengerDrawer(),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
        children: [
          Row(children: [
            Builder(builder: (drawerContext) => IconButton(
              onPressed: () => Scaffold.of(drawerContext).openDrawer(),
              icon: const Icon(Icons.menu_rounded, size: 28),
            )),
            const Spacer(),
            const Text('Bake Taxi', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, letterSpacing: .3, color: _ink)),
            const Spacer(),
            IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PassengerProfilePage())), icon: const Icon(Icons.account_circle_outlined, size: 28)),
          ]),
          InkWell(
            onTap: _loadingAddress ? null : _loadCurrentAddress,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                const Icon(Icons.location_on_rounded, color: Color(0xFFB58A16), size: 18),
                const SizedBox(width: 5),
                Expanded(child: Text(
                  _loadingAddress ? 'Определяем адрес…' : (_currentAddress.isEmpty ? 'Нажмите, чтобы определить адрес' : _currentAddress),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 12),
                )),
                if (_loadingAddress)
                  const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  const Icon(Icons.refresh_rounded, size: 16, color: _muted),
              ]),
            ),
          ),
          const SizedBox(height: 20),
          const Text('Куда отправимся?', style: TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 14),
          GridView.count(
            crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 1.45,
            children: [
              _ServiceCard(title: 'Такси', subtitle: 'от 4 мин', icon: Icons.local_taxi_rounded, color: const Color(0xFFEAF0F6), onTap: () => _open(context, BakeServiceType.cityTaxi)),
              _ServiceCard(title: 'Доставка', subtitle: 'Автомобиль', image: 'assets/cars/delivery.png', icon: Icons.inventory_2_rounded, color: const Color(0xFFF2F4F7), onTap: () => _open(context, BakeServiceType.parcel)),
              _ServiceCard(title: 'Межгород', subtitle: 'В другой город', icon: Icons.route_rounded, color: const Color(0xFFF2F4F7), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const IntercityPage()))),
              _ServiceCard(title: 'Грузовой', subtitle: 'Газель', image: 'assets/cars/cargo.png', icon: Icons.local_shipping_rounded, color: const Color(0xFFEAF0F6), onTap: () => _open(context, BakeServiceType.freight)),
            ],
          ),
          const SizedBox(height: 20),
          const Text('Ещё услуги', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _SmallService(image: 'assets/cars/tow.png', icon: Icons.car_crash_rounded, title: 'Эвакуатор', onTap: () => _open(context, BakeServiceType.towTruck))),
            Expanded(child: _SmallService(image: 'assets/cars/tire.png', icon: Icons.tire_repair_rounded, title: 'Шиномонтаж', onTap: () => _open(context, BakeServiceType.mobileTire))),
            Expanded(child: _SmallService(image: 'assets/cars/moped.svg', icon: Icons.delivery_dining_rounded, title: 'Курьер', onTap: () => _open(context, BakeServiceType.parcel))),
             Expanded(child: _SmallService(icon: Icons.airline_seat_recline_extra_rounded, title: 'Комфорт / Бизнес', onTap: () => _open(context, BakeServiceType.cityTaxi))),
          ]),
          const SizedBox(height: 22),
          Material(
            color: Colors.white, borderRadius: BorderRadius.circular(18),
            child: InkWell(
              borderRadius: BorderRadius.circular(18),
              onTap: () => _open(context, BakeServiceType.cityTaxi),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 17),
                child: Row(children: [
                  Icon(Icons.search_rounded, color: _ink, size: 25),
                  SizedBox(width: 12),
                  Expanded(child: Text('Куда едем?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink))),
                  Icon(Icons.arrow_forward_ios_rounded, size: 16, color: _muted),
                ]),
              ),
            ),
          ),
          const SizedBox(height: 18),
          const Text('Популярное в Шымкенте', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 6),
          _AddressRow(icon: Icons.flight_rounded, title: 'Аэропорт Шымкент', onTap: () => _open(context, BakeServiceType.cityTaxi)),
          _AddressRow(icon: Icons.train_rounded, title: 'Железнодорожный вокзал', onTap: () => _open(context, BakeServiceType.cityTaxi)),
          _AddressRow(icon: Icons.shopping_bag_outlined, title: 'ТРЦ Shymkent Plaza', onTap: () => _open(context, BakeServiceType.cityTaxi)),
        ],
      ),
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
      _drawerItem(context, Icons.help_outline_rounded, 'Поддержка', () { Navigator.pop(context); Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PassengerSupportPage())); }),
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

class PassengerSupportPage extends StatefulWidget {
  const PassengerSupportPage({super.key});
  @override State<PassengerSupportPage> createState() => _PassengerSupportPageState();
}
class _PassengerSupportPageState extends State<PassengerSupportPage> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _message = TextEditingController();
  bool _sending = false;
  @override void dispose() { _name.dispose(); _phone.dispose(); _message.dispose(); super.dispose(); }
  Future<void> _send() async {
    final message = _message.text.trim();
    if (message.isEmpty) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Введите сообщение'))); return; }
    setState(() => _sending = true);
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentSession == null) await client.auth.signInAnonymously();
      final platform = kIsWeb ? 'ios_web' : 'android';
      await client.rpc('taxi_submit_support_ticket', params: {'p_sender_role':'passenger','p_sender_name':_name.text.trim(),'p_sender_phone':_phone.text.trim(),'p_message':message});
      await client.rpc('taxi_passenger_touch', params: {'p_name':_name.text.trim(),'p_phone':_phone.text.trim(),'p_platform':platform});
      _message.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Обращение отправлено')));
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Не удалось отправить: $e'))); }
    finally { if (mounted) setState(() => _sending = false); }
  }
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Поддержка / Помощь')), body: ListView(padding: const EdgeInsets.all(18), children: [
    const Text('Опишите вопрос. Ответ появится после обработки обращения.', style: TextStyle(color: _muted)),
    const SizedBox(height: 14), TextField(controller: _name, decoration: const InputDecoration(labelText: 'Ваше имя')),
    const SizedBox(height: 10), TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Телефон')),
    const SizedBox(height: 10), TextField(controller: _message, minLines: 5, maxLines: 8, maxLength: 4000, decoration: const InputDecoration(labelText: 'Сообщение')),
    const SizedBox(height: 12), FilledButton(onPressed: _sending ? null : _send, child: Text(_sending ? 'Отправка…' : 'Отправить обращение'))
  ]));
}

class PassengerProfilePage extends StatefulWidget {
  const PassengerProfilePage({super.key});
  @override
  State<PassengerProfilePage> createState() => _PassengerProfilePageState();
}

class _PassengerProfilePageState extends State<PassengerProfilePage> {
  static const _historyKey = 'bake_taxi_order_history';
  List<BakeOrderRequest> _orders = [];
  bool _loading = true;

  @override
  void initState() { super.initState(); _loadHistory(); }

  Future<void> _loadHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(_historyKey) ?? const <String>[];
      final orders = <BakeOrderRequest>[];
      for (final item in raw) {
        try {
          final decoded = jsonDecode(item);
          if (decoded is! Map) continue;
          orders.add(BakeOrderRequest.fromJson(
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

  Future<void> _openSupport() async {
    final prefs=await SharedPreferences.getInstance();
    final name=TextEditingController(text:prefs.getString('bake_passenger_name')??'');
    final phone=TextEditingController(text:prefs.getString('bake_passenger_phone')??'');
    final message=TextEditingController();
    Map<String,dynamic> contacts={};
    try { final r=await Supabase.instance.client.rpc('taxi_public_support_contacts'); contacts=Map<String,dynamic>.from(r as Map); } catch (_) {}
    if(!mounted)return;
    await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:_surface,builder:(sheet)=>StatefulBuilder(builder:(sheet,setSheet){
      var sending=false;
      Future<void> send() async {
        if(message.text.trim().isEmpty)return;
        setSheet(()=>sending=true);
        try {
          final client=Supabase.instance.client;
          if(client.auth.currentSession==null)await client.auth.signInAnonymously();
          await client.rpc('taxi_submit_support_ticket',params:{'p_sender_role':'passenger','p_sender_name':name.text.trim(),'p_sender_phone':phone.text.trim(),'p_message':message.text.trim()});
          await client.rpc('taxi_passenger_touch',params:{'p_name':name.text.trim(),'p_phone':phone.text.trim(),'p_platform':kIsWeb?'ios_web':'android'});
          if(sheet.mounted)Navigator.pop(sheet);
          if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Обращение отправлено')));
        } catch(e) { if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Ошибка отправки: $e'))); }
        finally { if(sheet.mounted)setSheet(()=>sending=false); }
      }
      Widget contact(String title,String value,IconData icon,String scheme){
        if(value.trim().isEmpty)return const SizedBox.shrink();
        final uri=scheme=='tel'?Uri(scheme:'tel',path:value):Uri.parse(scheme=='whatsapp'?'https://wa.me/${value.replaceAll(RegExp(r'\\D'),'')}':value.startsWith('http')?value:'https://t.me/${value.replaceAll('@','')}');
        return ListTile(leading:Icon(icon,color:_ink),title:Text(title),onTap:()=>launchUrl(uri,mode:LaunchMode.externalApplication));
      }
      return Padding(padding:EdgeInsets.fromLTRB(18,18,18,MediaQuery.viewInsetsOf(sheet).bottom+20),child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Служба поддержки',style:TextStyle(fontSize:20,fontWeight:FontWeight.w900,color:_ink)),
        const Text('Связь с диспетчером парка BAKE TAXI',style:TextStyle(color:_muted)),
        contact('Позвонить',(contacts['support_phone']??'').toString(),Icons.call,'tel'),
        contact('WhatsApp',(contacts['support_whatsapp']??'').toString(),Icons.chat,'whatsapp'),
        contact('Telegram',(contacts['support_telegram']??'').toString(),Icons.send,'telegram'),
        const Divider(),
        const Text('Написать в поддержку',style:TextStyle(fontWeight:FontWeight.w900)),
        TextField(controller:name,decoration:const InputDecoration(labelText:'Ваше имя')),
        TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Телефон')),
        TextField(controller:message,minLines:3,maxLines:5,decoration:const InputDecoration(labelText:'Сообщение')),
        const SizedBox(height:12),
        SizedBox(width:double.infinity,child:FilledButton(onPressed:sending?null:send,child:Text(sending?'Отправка…':'Отправить обращение'))),
      ])));
    }));
    name.dispose();phone.dispose();message.dispose();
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
      _profileItem(Icons.help_outline_rounded, 'Поддержка', onTap: _openSupport),
      _profileItem(Icons.info_outline_rounded, 'О приложении'),
    ]),
  );

  String _serviceTitle(BakeServiceType service) => switch (service) {
    BakeServiceType.cityTaxi => 'Такси', BakeServiceType.intercity => 'Межгород',
    BakeServiceType.parcel => 'Доставка', BakeServiceType.freight => 'Грузовой',
    BakeServiceType.towTruck => 'Эвакуатор', BakeServiceType.mobileTire => 'Шиномонтаж',
  };

  String _statusTitle(BakeOrderStatus status) => switch (status) {
    BakeOrderStatus.draft => 'Черновик', BakeOrderStatus.searching => 'Ищем водителя',
    BakeOrderStatus.accepted => 'Водитель найден', BakeOrderStatus.driverArriving => 'Водитель едет',
    BakeOrderStatus.arrived => 'Водитель на месте',
    BakeOrderStatus.inProgress => 'В поездке', BakeOrderStatus.completed => 'Завершена',
    BakeOrderStatus.cancelled => 'Отменена',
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
        initialService: BakeServiceType.cityTaxi,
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
  const _ServiceCard({required this.title, required this.subtitle, required this.icon, required this.color, required this.onTap, this.image});
  final String title, subtitle;
  final String? image;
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
          Container(width: 62, height: 52, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(15), border: Border.all(color: const Color(0xFFDCE3EB))), child: image == null ? Icon(icon, color: _ink, size: 27) : Image.asset(image!, fit: BoxFit.contain, errorBuilder: (_,__,___)=>Icon(icon,color:_ink,size:27))),
          const Spacer(),
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _ink)),
          Text(subtitle, style: const TextStyle(fontSize: 12, color: _muted)),
        ]),
      ),
    ),
  );
}

class _SmallService extends StatelessWidget {
  const _SmallService({required this.icon, required this.title, required this.onTap, this.image});
  final IconData icon; final String title; final String? image; final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Column(children: [
      CircleAvatar(radius: 25, backgroundColor: Colors.white, child: image == null ? Icon(icon,color:_ink,size:24) : Padding(padding:const EdgeInsets.all(5),child:image!.endsWith('.svg') ? SvgPicture.asset(image!,fit:BoxFit.contain) : Image.asset(image!,fit:BoxFit.contain,errorBuilder:(_,__,___)=>Icon(icon,color:_ink,size:24)))),
      const SizedBox(height: 7),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _ink)),
    ]),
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
  final _fromCity = TextEditingController(text: 'Шымкент');
  final _toCity = TextEditingController();
  final _fromAddress = TextEditingController();
  final _toAddress = TextEditingController();

  List<Map<String, dynamic>> _routes = [];
  Map<String, dynamic>? _route;
  List<PlaceResult> _fromSuggestions = [];
  List<PlaceResult> _toSuggestions = [];
  Timer? _fromSuggestTimer;
  Timer? _toSuggestTimer;
  int _fromSearchId = 0;
  int _toSearchId = 0;
  int _seats = 1;
  bool _salon = true;
  bool _loading = true;
  bool _sending = false;
  bool _locating = false;
  String? _error;
  String? _waitingOrderId;
  String? _waitingStatus;
  Timer? _statusTimer;
  LatLng? _fromPoint;
  LatLng? _toPoint;

  @override
  void initState() {
    super.initState();
    _loadRoutes();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _useMyLocation(); });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _fromSuggestTimer?.cancel();
    _toSuggestTimer?.cancel();
    _fromCity.dispose();
    _toCity.dispose();
    _fromAddress.dispose();
    _toAddress.dispose();
    super.dispose();
  }

  Future<void> _loadRoutes() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString('bake_intercity_routes_v1');
    if (cached != null) {
      try {
        _routes = List<Map<String, dynamic>>.from(
          (jsonDecode(cached) as List).map(
            (row) => Map<String, dynamic>.from(row as Map),
          ),
        );
      } catch (_) {}
    }
    _matchRoute();
    if (mounted) setState(() => _loading = false);

    try {
      final rows = await Supabase.instance.client
          .from('intercity_routes')
          .select('id,from_city,to_city,seat_price_kzt,full_salon_price_kzt,is_active,sort_order')
          .eq('is_active', true)
          .order('sort_order')
          .order('from_city');
      final fresh = List<Map<String, dynamic>>.from(rows as List);
      await prefs.setString('bake_intercity_routes_v1', jsonEncode(fresh));
      if (!mounted) return;
      setState(() {
        _routes = fresh;
        _matchRoute();
        _loading = false;
        _error = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Нет соединения с сервером. Проверьте интернет';
      });
    }
  }

  List<String> get _cities {
    final values = <String>{};
    for (final route in _routes) {
      final from = route['from_city']?.toString().trim() ?? '';
      final to = route['to_city']?.toString().trim() ?? '';
      if (from.isNotEmpty) values.add(from);
      if (to.isNotEmpty) values.add(to);
    }
    return values.toList()..sort();
  }

  void _matchRoute() {
    final from = _fromCity.text.trim().toLowerCase();
    final to = _toCity.text.trim().toLowerCase();
    _route = null;
    if (from.isEmpty || to.isEmpty) return;
    for (final route in _routes) {
      final routeFrom = route['from_city']?.toString().trim().toLowerCase();
      final routeTo = route['to_city']?.toString().trim().toLowerCase();
      if (routeFrom == from && routeTo == to) {
        _route = route;
        break;
      }
    }
  }

  int get _price {
    final route = _route;
    if (route == null) return 0;
    final seatPrice = (route['seat_price_kzt'] as num?)?.toInt() ?? 0;
    if (_salon) {
      return (route['full_salon_price_kzt'] as num?)?.toInt() ?? 0;
    }
    return seatPrice * _seats;
  }

  void _chooseCity(bool destination, String city) {
    final controller = destination ? _toCity : _fromCity;
    final addressController = destination ? _toAddress : _fromAddress;
    setState(() {
      controller.text = city;
      addressController.clear();
      if (destination) {
        _toPoint = null;
        _toSuggestions = [];
        _toSearchId++;
      } else {
        _fromPoint = null;
        _fromSuggestions = [];
        _fromSearchId++;
      }
      _matchRoute();
      _error = null;
    });
  }

  void _onCityChanged(bool destination) {
    setState(() {
      if (destination) {
        _toPoint = null;
        _toAddress.clear();
        _toSuggestions = [];
        _toSearchId++;
      } else {
        _fromPoint = null;
        _fromAddress.clear();
        _fromSuggestions = [];
        _fromSearchId++;
      }
      _matchRoute();
      _error = null;
    });
  }

  Future<List<PlaceResult>> _searchAddressSuggestions(
    String query,
    String city,
  ) async {
    final text = query.trim();
    final cityName = city.trim();
    if (text.length < 3 || cityName.isEmpty) return const [];

    const headers = {
      'User-Agent': 'BakeTaxiPassenger/1.0',
      'Accept': 'application/json',
    };
    final results = <PlaceResult>[];
    final seen = <String>{};

    try {
      final uri = Uri.https('photon.komoot.io', '/api/', {
        'q': '$text, $cityName, Казахстан',
        'limit': '8',
        'lang': 'ru',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final payload = jsonDecode(response.body) as Map<String, dynamic>;
        final features = payload['features'] as List<dynamic>? ?? const [];
        for (final raw in features) {
          if (raw is! Map<String, dynamic>) continue;
          final properties = raw['properties'] as Map<String, dynamic>? ?? {};
          final countryCode = (properties['countrycode'] ??
                  properties['country_code'])
              ?.toString()
              .toLowerCase();
          if (countryCode != null && countryCode.isNotEmpty &&
              countryCode != 'kz') {
            continue;
          }
          final resultCity = (properties['city'] ??
                  properties['town'] ??
                  properties['village'])
              ?.toString()
              .trim();
          if (resultCity != null && resultCity.isNotEmpty &&
              resultCity.toLowerCase() != cityName.toLowerCase()) {
            continue;
          }
          final geometry = raw['geometry'] as Map<String, dynamic>?;
          final coordinates = geometry?['coordinates'] as List<dynamic>?;
          if (coordinates == null || coordinates.length < 2) continue;
          final lon = (coordinates[0] as num).toDouble();
          final lat = (coordinates[1] as num).toDouble();
          if (!lat.isFinite || !lon.isFinite) continue;
          final street = properties['street']?.toString().trim() ?? '';
          final house = properties['housenumber']?.toString().trim() ?? '';
          final name = properties['name']?.toString().trim() ?? '';
          final title = street.isNotEmpty
              ? '$street${house.isEmpty ? '' : ', $house'}'
              : (name.isNotEmpty
                  ? name
                  : properties['district']?.toString() ?? '');
          if (title.isEmpty || !seen.add(
            '${lat.toStringAsFixed(5)}:${lon.toStringAsFixed(5)}',
          )) {
            continue;
          }
          results.add(PlaceResult(
            title,
            LatLng(lat, lon),
            subtitle: resultCity?.isNotEmpty == true ? resultCity! : cityName,
          ));
        }
      }
    } catch (_) {}

    if (results.length < 3) {
      try {
        final uri = Uri.https(
          'nominatim.openstreetmap.org',
          '/search',
          {
            'q': '$text, $cityName, Казахстан',
            'format': 'jsonv2',
            'limit': '8',
            'countrycodes': 'kz',
            'addressdetails': '1',
            'accept-language': 'ru,kk',
          },
        );
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 10));
        if (response.statusCode == 200) {
          final rows = jsonDecode(response.body) as List<dynamic>;
          for (final raw in rows) {
            if (raw is! Map<String, dynamic>) continue;
            final address = raw['address'] as Map<String, dynamic>? ?? {};
            final resultCity = (address['city'] ??
                    address['town'] ??
                    address['village'] ??
                    address['municipality'])
                ?.toString()
                .trim();
            if (resultCity != null && resultCity.isNotEmpty &&
                resultCity.toLowerCase() != cityName.toLowerCase()) {
              continue;
            }
            final lat = double.tryParse(raw['lat']?.toString() ?? '');
            final lon = double.tryParse(raw['lon']?.toString() ?? '');
            if (lat == null || lon == null ||
                !lat.isFinite || !lon.isFinite) {
              continue;
            }
            String street = '';
            for (final key in [
              'road', 'pedestrian', 'residential', 'street',
              'path', 'highway',
            ]) {
              final value = address[key]?.toString().trim() ?? '';
              if (value.isNotEmpty) {
                street = value;
                break;
              }
            }
            final house = address['house_number']?.toString().trim() ?? '';
            final title = street.isNotEmpty
                ? '$street${house.isEmpty ? '' : ', $house'}'
                : (raw['name']?.toString().trim() ??
                    raw['display_name']?.toString().split(',').first ?? '');
            final identity =
                '${lat.toStringAsFixed(5)}:${lon.toStringAsFixed(5)}';
            if (title.isEmpty || !seen.add(identity)) continue;
            results.add(PlaceResult(title, LatLng(lat, lon),
                subtitle: resultCity?.isNotEmpty == true ? resultCity! : cityName));
          }
        }
      } catch (_) {}
    }
    return results.take(8).toList(growable: false);
  }

  void _scheduleAddressSearch(bool destination, String value) {
    final timer = destination ? _toSuggestTimer : _fromSuggestTimer;
    timer?.cancel();
    final requestId = destination ? ++_toSearchId : ++_fromSearchId;
    final city = (destination ? _toCity : _fromCity).text.trim();
    setState(() {
      if (destination) {
        _toPoint = null;
        _toSuggestions = [];
      } else {
        _fromPoint = null;
        _fromSuggestions = [];
      }
    });
    final nextTimer = Timer(const Duration(milliseconds: 450), () async {
      final results = await _searchAddressSuggestions(value, city);
      if (!mounted) return;
      if (destination && requestId == _toSearchId) {
        setState(() => _toSuggestions = results);
      } else if (!destination && requestId == _fromSearchId) {
        setState(() => _fromSuggestions = results);
      }
    });
    if (destination) {
      _toSuggestTimer = nextTimer;
    } else {
      _fromSuggestTimer = nextTimer;
    }
  }

  void _selectAddress(bool destination, PlaceResult place) {
    final city = place.subtitle.trim();
    setState(() {
      final controller = destination ? _toAddress : _fromAddress;
      final cityController = destination ? _toCity : _fromCity;
      controller.text = place.title;
      controller.selection = TextSelection.collapsed(offset: controller.text.length);
      if (city.isNotEmpty) cityController.text = city;
      if (destination) { _toPoint = place.point; _toSuggestions = []; }
      else { _fromPoint = place.point; _fromSuggestions = []; }
      _matchRoute();
      _error = null;
    });
  }

  Future<PlaceResult?> _geocodeCity(String city) async {
    final name = city.trim();
    if (name.isEmpty) return null;
    const headers = {
      'User-Agent': 'BakeTaxiPassenger/1.0',
      'Accept': 'application/json',
    };
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': '$name, Казахстан',
        'format': 'jsonv2',
        'limit': '1',
        'countrycodes': 'kz',
        'addressdetails': '1',
        'accept-language': 'ru,kk',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final rows = jsonDecode(response.body) as List<dynamic>;
        if (rows.isNotEmpty) {
          final row = rows.first as Map<String, dynamic>;
          final lat = double.tryParse(row['lat']?.toString() ?? '');
          final lon = double.tryParse(row['lon']?.toString() ?? '');
          if (lat != null && lon != null && lat.isFinite && lon.isFinite) {
            return PlaceResult(name, LatLng(lat, lon));
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Future<PlaceResult?> _pickPointForCity(String city) async {
    final center = await _geocodeCity(city);
    if (!mounted || center == null) return null;
    final result = await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(fullscreenDialog: true,
        builder: (_) => MapPointPickerPage(initialPoint: center.point, title: 'Точка в городе $city')),
    );
    if (result == null) return null;
    final fullAddress = await _reverseGeocode(result.point);
    final parts = fullAddress.split(',').map((part) => part.trim()).where((part) => part.isNotEmpty).toList();
    final actualCity = parts.length > 1 ? parts.last : city;
    final streetAddress = parts.length > 1 ? parts.take(parts.length - 1).join(', ') : result.title;
    return PlaceResult(
      streetAddress.isEmpty ? result.title : streetAddress,
      result.point,
      subtitle: actualCity,
    );
  }

  Future<void> _openAddressPicker(bool destination) async {
    final city = (destination ? _toCity : _fromCity).text.trim();
    final address = (destination ? _toAddress : _fromAddress).text;
    if (city.isEmpty) { setState(() => _error = 'Сначала выберите город назначения'); return; }
    final selected = await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(fullscreenDialog: true,
        builder: (_) => _IntercityAddressPickerPage(
          city: city, initialText: address,
          search: (query) => _searchAddressSuggestions(query, city),
          resolveManual: (query) => _resolveAddress(query, city, null),
          pickOnMap: () => _pickPointForCity(city),
        )),
    );
    if (selected != null && mounted) _selectAddress(destination, selected);
  }

  Future<String> _reverseGeocode(LatLng point) async {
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
        'accept-language': 'ru,kk',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final row = jsonDecode(response.body) as Map<String, dynamic>;
        final address = row['address'] as Map<String, dynamic>? ?? {};
        String street = '';
        for (final key in [
          'road', 'pedestrian', 'residential', 'street', 'path',
        ]) {
          final value = address[key]?.toString().trim() ?? '';
          if (value.isNotEmpty) {
            street = value;
            break;
          }
        }
        final house = address['house_number']?.toString().trim() ?? '';
        final city = (address['city'] ??
                address['town'] ??
                address['village'] ??
                address['municipality'])
            ?.toString()
            .trim();
        final parts = [
          if (street.isNotEmpty) street,
          if (house.isNotEmpty) house,
          if (city != null && city.isNotEmpty) city,
        ];
        if (parts.isNotEmpty) return parts.join(', ');
        final display = row['display_name']?.toString() ?? '';
        if (display.isNotEmpty) return display;
      }
    } catch (_) {}
    return 'Точка на карте • ${point.latitude.toStringAsFixed(6)}, '
        '${point.longitude.toStringAsFixed(6)}';
  }

  Future<void> _useMyLocation() async {
    setState(() {
      _locating = true;
      _error = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw Exception('Включите GPS на телефоне');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw Exception('Нет разрешения на определение местоположения');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      final point = LatLng(position.latitude, position.longitude);
      final address = await _reverseGeocode(point);
      if (!mounted) return;
      final addressParts = address.split(',').map((part) => part.trim()).where((part) => part.isNotEmpty).toList();
      final detectedCity = addressParts.length > 1 ? addressParts.last : '';
      final streetAddress = addressParts.length > 1 ? addressParts.take(addressParts.length - 1).join(', ') : address;
      setState(() {
        _fromAddress.text = streetAddress;
        _fromPoint = point;
        if (detectedCity.isNotEmpty &&
            !detectedCity.toLowerCase().contains('казахстан') &&
            !detectedCity.contains('•') &&
            !RegExp('[0-9]').hasMatch(detectedCity)) {
          _fromCity.text = _cities.firstWhere(
            (city) => city.toLowerCase() == detectedCity.toLowerCase(),
            orElse: () => detectedCity,
          );
          _matchRoute();
        }
        _fromSuggestions = [];
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<PlaceResult?> _resolveAddress(
    String address,
    String city,
    LatLng? selectedPoint,
  ) async {
    if (selectedPoint != null) {
      return PlaceResult(address, selectedPoint);
    }
    final query = address.trim();
    if (query.isEmpty) return null;
    final results = await _searchAddressSuggestions(query, city);
    if (results.isNotEmpty) return results.first;
    final cityCenter = await _geocodeCity(city);
    if (cityCenter == null) return null;
    return PlaceResult(query, cityCenter.point, subtitle: city);
  }

  Future<void> _placeOrder() async {
    _matchRoute();
    if (_route == null || _price <= 0) {
      setState(() => _error =
          'Для этой пары городов нет тарифа. Выберите направление из списка тарифов.');
      return;
    }
    if (_fromAddress.text.trim().isEmpty ||
        _toAddress.text.trim().isEmpty) {
      setState(() => _error =
          'Укажите точный адрес отправления и адрес назначения.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final fromPlace = await _resolveAddress(
        _fromAddress.text,
        _fromCity.text,
        _fromPoint,
      );
      final toPlace = await _resolveAddress(
        _toAddress.text,
        _toCity.text,
        _toPoint,
      );
      if (fromPlace == null || toPlace == null) {
        throw Exception(
          'Не удалось определить координаты адреса. Выберите подсказку или точку на карте.',
        );
      }
      final prefs = await SharedPreferences.getInstance();
      final name = (prefs.getString('bake_passenger_name') ?? '').trim();
      final phone = (prefs.getString('bake_passenger_phone') ?? '').trim();
      if (name.isEmpty || phone.replaceAll(RegExp('[^0-9]'), '').length < 7) {
        throw Exception('Заполните имя и телефон в профиле пассажира.');
      }
      final repository = SupabaseBakeOrderRepository();
      try {
        final order = await repository.createOrder(BakeOrderRequest(
          id: 'bake-intercity-${DateTime.now().microsecondsSinceEpoch}',
          service: BakeServiceType.intercity,
          pickup: BakeGeoPoint(
            latitude: fromPlace.point.latitude,
            longitude: fromPlace.point.longitude,
            address: fromPlace.title.toLowerCase().contains(_fromCity.text.trim().toLowerCase())
                ? fromPlace.title
                : '${fromPlace.title}, ${_fromCity.text.trim()}',
          ),
          destination: BakeGeoPoint(
            latitude: toPlace.point.latitude,
            longitude: toPlace.point.longitude,
            address: toPlace.title.toLowerCase().contains(_toCity.text.trim().toLowerCase())
                ? toPlace.title
                : '${toPlace.title}, ${_toCity.text.trim()}',
          ),
          createdAt: DateTime.now(),
          vehicleClass: 'Межгород',
          note: _salon
              ? 'Межгород · весь салон'
              : 'Межгород · мест: $_seats',
          passengerName: name,
          passengerPhone: phone,
          priceKzt: _price,
          fromCity: _fromCity.text.trim(),
          toCity: _toCity.text.trim(),
          bookingMode: _salon ? 'salon' : 'seats',
          seatsCount: _salon ? 1 : _seats,
        ));
        await prefs.setString('active_order_id', order.id);
        await prefs.setString('bake_taxi_intercity_order_id', order.id);
        if (!mounted) return;
        setState(() {
          _waitingOrderId = order.id;
          _waitingStatus = 'searching';
        });
        _statusTimer?.cancel();
        _statusTimer = Timer.periodic(
          const Duration(seconds: 5),
          (_) => _refreshOrderStatus(),
        );
      } finally {
        repository.close();
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error =
            error.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _refreshOrderStatus() async {
    final id = _waitingOrderId;
    if (id == null) return;
    try {
      final row = await Supabase.instance.client
          .from('taxi_orders')
          .select('status,driver_id')
          .eq('id', id)
          .maybeSingle();
      if (!mounted || row == null) return;
      setState(() => _waitingStatus = row['status']?.toString() ?? 'searching');
      if (_waitingStatus == 'accepted' ||
          _waitingStatus == 'driverArriving' ||
          _waitingStatus == 'arrived' ||
          _waitingStatus == 'inProgress') {
        _statusTimer?.cancel();
      }
    } catch (_) {}
  }

  Future<void> _cancelWaiting() async {
    final id = _waitingOrderId;
    if (id == null) return;
    try {
      await Supabase.instance.client.rpc(
        'taxi_update_order_status',
        params: {'p_order_id': id, 'p_status': 'cancelled'},
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('active_order_id');
      await prefs.remove('bake_taxi_intercity_order_id');
      _statusTimer?.cancel();
      if (mounted) {
        setState(() {
          _waitingOrderId = null;
          _waitingStatus = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Не удалось отменить заказ. Проверьте соединение');
      }
    }
  }

  List<String> get _destinationCities {
    final from = _fromCity.text.trim().toLowerCase();
    final values = <String>{};
    for (final route in _routes) {
      final routeFrom = route['from_city']?.toString().trim() ?? '';
      final routeTo = route['to_city']?.toString().trim() ?? '';
      if (routeFrom.toLowerCase() == from && routeTo.isNotEmpty && routeTo.toLowerCase() != from) values.add(routeTo);
    }
    if (values.isEmpty) {
      for (final city in _cities) { if (city.toLowerCase() != from) values.add(city); }
    }
    return values.toList(growable: false);
  }

  Widget _addressRow({required bool destination, required String label, required String hint}) {
    final address = (destination ? _toAddress : _fromAddress).text.trim();
    final city = (destination ? _toCity : _fromCity).text.trim();
    return InkWell(
      onTap: () => _openAddressPicker(destination),
      borderRadius: BorderRadius.circular(13),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        child: Row(children: [
          Icon(destination ? Icons.location_on_rounded : Icons.trip_origin_rounded,
            color: destination ? const Color(0xFFDA8B37) : const Color(0xFF31866B), size: 22),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 11, color: _muted, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(address.isEmpty ? (destination ? hint : (_locating ? 'Определяем GPS-адрес…' : hint)) : address,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _ink)),
            const SizedBox(height: 1),
            Text(city.isEmpty ? 'Выберите город' : city, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: _muted)),
          ])),
          const Icon(Icons.chevron_right_rounded, color: _muted),
        ]),
      ),
    );
  }

  Widget _bookingCard({required bool salon}) {
    final selected = salon == _salon;
    final basePrice = salon
        ? (_route?['full_salon_price_kzt'] as num?)?.toInt()
        : (_route?['seat_price_kzt'] as num?)?.toInt();
    final shownPrice = basePrice == null ? '—' : '${salon ? basePrice : basePrice * _seats} ₸';
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _salon = salon),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 104,
          padding: const EdgeInsets.fromLTRB(11, 10, 9, 8),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFFFFF7E3) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: selected ? _gold : const Color(0xFFE2E7ED), width: selected ? 2 : 1),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(salon ? 'Весь салон' : 'По местам',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: _ink))),
              Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off, color: selected ? _gold : _muted, size: 18),
            ]),
            const SizedBox(height: 4),
            Text(shownPrice, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: _ink)),
            const Spacer(),
            if (salon)
              const Text('Только ваша компания', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: _muted))
            else
              Row(children: [
                const Expanded(child: Text('С попутчиками', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9, color: _muted))),
                _seatButton(Icons.remove, _seats > 1 ? () => setState(() => _seats--) : null),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text('$_seats', style: const TextStyle(fontWeight: FontWeight.w900))),
                _seatButton(Icons.add, _seats < 4 ? () => setState(() => _seats++) : null),
              ]),
          ]),
        ),
      ),
    );
  }

  Widget _seatButton(IconData icon, VoidCallback? onPressed) => SizedBox(
    width: 25, height: 25,
    child: IconButton(
      padding: EdgeInsets.zero, constraints: const BoxConstraints(), visualDensity: VisualDensity.compact,
      onPressed: onPressed,
      icon: Icon(icon, size: 17, color: onPressed == null ? const Color(0xFFBBC2CA) : _ink),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final waiting = _waitingOrderId != null;
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(
        title: const Text('Межгород', style: TextStyle(fontWeight: FontWeight.w900)),
        backgroundColor: Colors.white, foregroundColor: _ink, elevation: 0,
        automaticallyImplyLeading: !waiting,
      ),
      body: waiting
          ? Center(child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.route_rounded, size: 58, color: _gold),
                const SizedBox(height: 16),
                const Text('Ищем междугороднего водителя',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: _ink),
                  textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text('${_fromAddress.text} → ${_toAddress.text}',
                  style: const TextStyle(fontSize: 14, color: _muted), textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text('Заказ: $_price ₸', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: _ink)),
                const SizedBox(height: 12),
                Text(_waitingStatus == 'accepted' ? 'Водитель принял заказ'
                  : _waitingStatus == 'driverArriving' ? 'Водитель едет к вам'
                  : _waitingStatus == 'arrived' ? 'Водитель на месте'
                  : _waitingStatus == 'inProgress' ? 'Поездка началась'
                  : 'Ожидание предложений водителей', style: const TextStyle(color: _muted)),
                const SizedBox(height: 20),
                OutlinedButton(onPressed: _refreshOrderStatus, child: const Text('Обновить статус')),
                TextButton(onPressed: _cancelWaiting, child: const Text('Отменить заказ')),
              ]),
            ))
          : SafeArea(child: Column(children: [
              Expanded(child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 7, 12, 5),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.white, borderRadius: BorderRadius.circular(16),
                      boxShadow: const [BoxShadow(color: Color(0x0D10243A), blurRadius: 12, offset: Offset(0, 3))],
                    ),
                    child: Column(children: [
                      _addressRow(destination: false, label: 'Точка посадки', hint: 'Выберите точку посадки'),
                      const Divider(height: 1, indent: 48, endIndent: 14),
                      _addressRow(destination: true, label: 'Пункт назначения', hint: 'Куда едем?'),
                    ]),
                  ),
                  const SizedBox(height: 9),
                  Row(children: [
                    const Expanded(child: Text('Доступные направления',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: _ink))),
                    if (_loading) const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2)),
                  ]),
                  const SizedBox(height: 5),
                  SizedBox(height: 34, child: _destinationCities.isEmpty
                    ? const Align(alignment: Alignment.centerLeft,
                        child: Text('Направления загружаются…', style: TextStyle(fontSize: 11, color: _muted)))
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _destinationCities.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 7),
                        itemBuilder: (context, index) {
                          final city = _destinationCities[index];
                          final selected = _toCity.text.trim().toLowerCase() == city.toLowerCase();
                          return ChoiceChip(
                            label: Text(city, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            selected: selected, visualDensity: VisualDensity.compact,
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            onSelected: (_) async {
                              _chooseCity(true, city);
                              await _openAddressPicker(true);
                            },
                          );
                        },
                      )),
                  const SizedBox(height: 9),
                  Row(children: [
                    _bookingCard(salon: false),
                    const SizedBox(width: 10),
                    _bookingCard(salon: true),
                  ]),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(_error!, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11, color: Colors.red)),
                  ],
                  if (_route == null && _toCity.text.trim().isNotEmpty && !_loading) ...[
                    const SizedBox(height: 6),
                    const Text('Для этого направления тариф пока не задан.', style: TextStyle(fontSize: 11, color: _muted)),
                  ],
                ]),
              )),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 5, 12, 8),
                child: SizedBox(width: double.infinity, height: 50,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _gold, foregroundColor: _ink,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: _sending || _loading || _route == null || _price <= 0 ? null : _placeOrder,
                    child: _sending
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text('Заказать межгород • $_price ₸',
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                  ),
                ),
              ),
            ])),
    );
  }
}

class _IntercityAddressPickerPage extends StatefulWidget {
  const _IntercityAddressPickerPage({
    required this.city, required this.initialText, required this.search,
    required this.resolveManual, required this.pickOnMap,
  });
  final String city;
  final String initialText;
  final Future<List<PlaceResult>> Function(String query) search;
  final Future<PlaceResult?> Function(String query) resolveManual;
  final Future<PlaceResult?> Function() pickOnMap;
  @override
  State<_IntercityAddressPickerPage> createState() => _IntercityAddressPickerPageState();
}

class _IntercityAddressPickerPageState extends State<_IntercityAddressPickerPage> {
  late final TextEditingController _controller;
  Timer? _debounce;
  List<PlaceResult> _results = [];
  bool _searching = false;
  bool _resolvingManual = false;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialText);
    if (_controller.text.trim().length >= 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _search(_controller.text));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _search(String value) {
    _debounce?.cancel();
    final request = ++_requestId;
    if (value.trim().length < 3) {
      setState(() { _results = []; _searching = false; });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(const Duration(milliseconds: 400), () async {
      final results = await widget.search(value);
      if (!mounted || request != _requestId) return;
      setState(() { _results = results; _searching = false; });
    });
  }

  Future<void> _useTypedAddress() async {
    final query = _controller.text.trim();
    if (query.isEmpty || _resolvingManual) return;
    setState(() => _resolvingManual = true);
    final place = await widget.resolveManual(query);
    if (!mounted) return;
    setState(() => _resolvingManual = false);
    if (place != null) Navigator.of(context).pop(place);
  }

  Future<void> _openMap() async {
    final result = await widget.pickOnMap();
    if (!mounted || result == null) return;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _page,
    appBar: AppBar(
      title: Text(widget.city, style: const TextStyle(fontWeight: FontWeight.w900)),
      backgroundColor: Colors.white, foregroundColor: _ink, elevation: 0,
    ),
    body: SafeArea(child: Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Row(children: [
          Expanded(child: TextField(
            controller: _controller, autofocus: true, textInputAction: TextInputAction.search,
            onChanged: _search,
            onSubmitted: (_) => _useTypedAddress(),
            decoration: InputDecoration(
              hintText: 'Улица, дом или ориентир', filled: true, fillColor: Colors.white,
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _controller.text.isEmpty ? null : IconButton(
                tooltip: 'Очистить',
                onPressed: () { _controller.clear(); _search(''); },
                icon: const Icon(Icons.close_rounded),
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: BorderSide.none),
            ),
          )),
          const SizedBox(width: 8),
          SizedBox(height: 50, child: FilledButton.tonalIcon(
            onPressed: _openMap, icon: const Icon(Icons.map_outlined, size: 18), label: const Text('Карта'),
          )),
        ]),
      ),
      if (_searching) const LinearProgressIndicator(minHeight: 2),
      Expanded(child: _results.isEmpty
        ? Center(child: Padding(
            padding: const EdgeInsets.all(28),
            child: Text(
              _controller.text.trim().length < 3
                ? 'Введите улицу или дом в городе ${widget.city}'
                : 'Подходящие адреса не найдены',
              textAlign: TextAlign.center, style: const TextStyle(color: _muted),
            ),
          ))
        : ListView.separated(
            itemCount: _results.length,
            separatorBuilder: (_, __) => const Divider(height: 1, indent: 58),
            itemBuilder: (context, index) {
              final place = _results[index];
              return ListTile(
                leading: const Icon(Icons.location_on_outlined, color: _ink),
                title: Text(place.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(place.subtitle.isEmpty ? widget.city : place.subtitle),
                onTap: () => Navigator.of(context).pop(place),
              );
            },
          )),
      if (_controller.text.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: _resolvingManual ? null : _useTypedAddress,
              child: _resolvingManual
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('Использовать этот адрес'),
            ),
          ),
        ),
    ])),
  );
}
