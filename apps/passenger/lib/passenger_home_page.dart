import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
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
import 'passenger_phone_verification.dart';
import 'scheduled_delivery/scheduled_delivery_passenger_page.dart';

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
  bool _towTruckEnabled = false;
  bool _mobileTireEnabled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) {
        await requestBakeTaxiPermissions();
        if (mounted) _loadCurrentAddress();
        await _loadServiceAvailability();
      }
    });
  }

  Future<void> _loadServiceAvailability() async {
    try {
      final rows = await Supabase.instance.client
          .from('taxi_service_tariffs')
          .select('id,is_enabled')
          .inFilter('id', ['tow_truck', 'mobile_tire']);
      final enabled = <String, bool>{
        for (final row in rows)
          (row['id'] ?? '').toString(): row['is_enabled'] == true,
      };
      if (!mounted) return;
      setState(() {
        _towTruckEnabled = enabled['tow_truck'] == true;
        _mobileTireEnabled = enabled['mobile_tire'] == true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _towTruckEnabled = false;
        _mobileTireEnabled = false;
      });
    }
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
              _ServiceCard(title: 'Плановая доставка', subtitle: 'До двери по расписанию', icon: Icons.calendar_month_rounded, color: const Color(0xFFEAF0F6), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ScheduledDeliveryPassengerPage()))),
              _ServiceCard(title: 'Межгород', subtitle: 'В другой город', icon: Icons.route_rounded, color: const Color(0xFFF2F4F7), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const IntercityPage()))),
              _ServiceCard(title: 'Грузовой', subtitle: 'Газель', image: 'assets/cars/cargo.png', icon: Icons.local_shipping_rounded, color: const Color(0xFFEAF0F6), onTap: () => _open(context, BakeServiceType.freight)),
            ],
          ),
          const SizedBox(height: 20),
          const Text('Ещё услуги', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: _SmallService(image: 'assets/cars/tow.png', icon: Icons.car_crash_rounded, title: 'Эвакуатор', enabled: _towTruckEnabled, onTap: () => _open(context, BakeServiceType.towTruck))),
            Expanded(child: _SmallService(image: 'assets/cars/tire.png', icon: Icons.tire_repair_rounded, title: 'Шиномонтаж', enabled: _mobileTireEnabled, onTap: () => _open(context, BakeServiceType.mobileTire))),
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
      if (client.auth.currentUser == null) {
        await client.auth.signInAnonymously();
      }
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
  void initState() {
    super.initState();
    _loadHistory();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) await ensurePassengerPhoneVerified(context);
    });
  }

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
          if(client.auth.currentUser==null) await client.auth.signInAnonymously();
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
      _profileItem(Icons.privacy_tip_outlined, 'Политика конфиденциальности', onTap: () => launchUrl(Uri.parse('https://baketolegenov074-sys.github.io/Bake/privacy.html'), mode: LaunchMode.externalApplication)),
      _profileItem(Icons.description_outlined, 'Пользовательское соглашение', onTap: () => launchUrl(Uri.parse('https://baketolegenov074-sys.github.io/Bake/terms.html'), mode: LaunchMode.externalApplication)),
      _profileItem(Icons.delete_forever_outlined, 'Удалить аккаунт и данные', onTap: () async {
        final deleted = await deletePassengerAccountWithConfirmation(context);
        if (deleted && mounted) Navigator.of(context).pop();
      }),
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
    BakeOrderStatus.reserved => 'Водитель забронировал заказ',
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
  const _SmallService({required this.icon, required this.title, required this.onTap, this.image, this.enabled = true});
  final IconData icon; final String title; final String? image; final VoidCallback onTap; final bool enabled;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: enabled ? onTap : null,
    child: Opacity(opacity: enabled ? 1 : .45, child: Column(children: [
      CircleAvatar(radius: 25, backgroundColor: Colors.white, child: image == null ? Icon(icon,color:_ink,size:24) : Padding(padding:const EdgeInsets.all(5),child:image!.endsWith('.svg') ? SvgPicture.asset(image!,fit:BoxFit.contain) : Image.asset(image!,fit:BoxFit.contain,errorBuilder:(_,__,___)=>Icon(icon,color:_ink,size:24)))),
      const SizedBox(height: 7),
      Text(enabled ? title : '$title\nВременно недоступно', textAlign: TextAlign.center, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: _ink)),
    ])),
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
  final _commentController = TextEditingController();
  DateTime? _departureAt;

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
  BakeOrderRequest? _activeIntercityOrder;
  String? _selectedRouteToCity;
  static const _intercityOrderCacheKey = 'bake_taxi_intercity_active_order_v1';
  LatLng? _fromPoint;
  LatLng? _toPoint;
  Map<String, dynamic>? _driverDetails;
  LatLng? _driverPoint;
  double _driverBearing = 0;
  bool _loadingDriverDetails = false;
  bool _refreshingIntercityOrder = false;
  double? _pickupLegKm;
  int? _pickupLegMinutes;
  double? _tripLegKm;
  int? _tripLegMinutes;
  List<Map<String, dynamic>> _carpoolPassengers = [];
  bool _loadingCarpoolPassengers = false;

  Future<(double, int)?> _roadEstimate(LatLng from, LatLng to) async {
    try {
      final coordinates = '${from.longitude},${from.latitude};${to.longitude},${to.latitude}';
      final uri = Uri.https('router.project-osrm.org', '/route/v1/driving/$coordinates', {
        'overview': 'false', 'steps': 'false',
      });
      final response = await http.get(uri, headers: const {
        'User-Agent': 'BakeTaxiPassenger/1.0',
      }).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final routes = data['routes'] as List<dynamic>? ?? const [];
      if (routes.isEmpty) return null;
      final route = routes.first as Map<String, dynamic>;
      final meters = (route['distance'] as num?)?.toDouble();
      final seconds = (route['duration'] as num?)?.toDouble();
      if (meters == null || seconds == null || !meters.isFinite || !seconds.isFinite) return null;
      return (meters / 1000, (seconds / 60).ceil());
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshIntercityEstimates(BakeOrderRequest order) async {
    final pickup = LatLng(order.pickup.latitude, order.pickup.longitude);
    final destination = LatLng(order.destination.latitude, order.destination.longitude);
    final driver = _driverPoint ??
        (order.driverLat != null && order.driverLon != null
            ? LatLng(order.driverLat!, order.driverLon!) : null);
    final pickupEstimate = driver == null ? null : await _roadEstimate(driver, pickup);
    final tripEstimate = await _roadEstimate(pickup, destination);
    if (!mounted || _activeIntercityOrder?.id != order.id) return;
    setState(() {
      _pickupLegKm = pickupEstimate?.$1;
      _pickupLegMinutes = pickupEstimate?.$2;
      _tripLegKm = tripEstimate?.$1;
      _tripLegMinutes = tripEstimate?.$2;
    });
  }

  Future<void> _refreshCarpoolPassengers(BakeOrderRequest order) async {
    if (order.bookingMode != 'seats' || _loadingCarpoolPassengers) return;
    _loadingCarpoolPassengers = true;
    try {
      final raw = await Supabase.instance.client.rpc(
        'taxi_intercity_carpool_passengers',
        params: {'p_order_id': order.id},
      ).timeout(const Duration(seconds: 8));
      final decoded = raw is List ? raw : (raw is Map ? raw.values.first : null);
      final rows = decoded is List
          ? decoded.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
      if (mounted && _activeIntercityOrder?.id == order.id) {
        setState(() => _carpoolPassengers = rows);
      }
    } catch (error) {
      debugPrint('Carpool passenger refresh failed: $error');
    } finally {
      _loadingCarpoolPassengers = false;
    }
  }

  String _estimateLabel(double? km, int? minutes) =>
      km == null || minutes == null ? 'уточняется' :
      '${km.toStringAsFixed(1)} км • около $minutes мин';

  @override
  void initState() {
    super.initState();
    _loadRoutes();
    _loadActiveIntercityOrder();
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
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _loadRoutes() async {
    if (mounted) setState(() => _loading = true);
    try {
      final rows = await Supabase.instance.client
          .from('intercity_routes')
          .select('id,from_city,to_city,seat_price_kzt,full_salon_price_kzt,is_active,allow_shared,sort_order')
          .order('sort_order')
          .order('from_city');
      final fresh = List<Map<String, dynamic>>.from(rows as List);
      if (!mounted) return;
      setState(() {
        _routes = fresh;
        if(_activeIntercityOrder!=null){
          final restoredCity=_canonicalRouteCity(_activeIntercityOrder!.toCity??'');
          if(restoredCity!=null){_toCity.text=restoredCity;_selectedRouteToCity=restoredCity;}
        }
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

  BakeOrderRequest _intercityOrderFromRow(Map<String,dynamic> row) {
    final rawStatus=row['status']?.toString()??'searching';
    final status=switch(rawStatus){
      'new'=>'searching',
      'pending'=>'searching',
      'in_progress'=>'inProgress',
      _=>rawStatus,
    };
    return BakeOrderRequest.fromJson({
      'id':row['id'].toString(),'service':'intercity',
      'pickup':Map<String,Object?>.from(row['pickup'] as Map),
      'destination':Map<String,Object?>.from(row['destination'] as Map),
      'stops':(row['stops'] as List<dynamic>? ?? const [])
          .map((item)=>Map<String,Object?>.from(item as Map)).toList(growable:false),
      'createdAt':row['created_at'],'vehicleClass':row['vehicle_class'],
      'note':row['note'],'passengerId':row['passenger_id'],
      'passengerName':row['passenger_name'],'passengerPhone':row['passenger_phone'],
      'status':status,'priceKzt':row['price_kzt'],'boostCount':row['boost_count'],
      'driverLat':row['driver_lat'],'driverLon':row['driver_lon'],
      'driverBearing':row['driver_bearing'],'arrivedAt':row['arrived_at'],
      'fromCity':row['from_city'],'toCity':row['to_city'],
      'bookingMode':row['booking_mode'],'seatsCount':row['seats_count'],
    });
  }

  bool _isActiveIntercity(BakeOrderRequest order) =>
      order.service==BakeServiceType.intercity &&
      {
        BakeOrderStatus.searching,BakeOrderStatus.reserved,BakeOrderStatus.accepted,
        BakeOrderStatus.driverArriving,BakeOrderStatus.arrived,
        BakeOrderStatus.inProgress,
      }.contains(order.status);

  Future<void> _storeActiveIntercityOrder(BakeOrderRequest order) async {
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('active_order_id',order.id);
    await prefs.setString('bake_taxi_intercity_order_id',order.id);
    await prefs.setString(_intercityOrderCacheKey,jsonEncode(order.toJson()));
  }

  Future<void> _loadActiveIntercityOrder() async {
    BakeOrderRequest? cached;
    String? savedId;
    final prefs=await SharedPreferences.getInstance();
    savedId=prefs.getString('bake_taxi_intercity_order_id') ??
        prefs.getString('active_order_id');
    final rawCache=prefs.getString(_intercityOrderCacheKey);
    if(rawCache!=null){
      try{
        final decoded=Map<String,Object?>.from(jsonDecode(rawCache) as Map);
        final parsed=BakeOrderRequest.fromJson(decoded);
        if(_isActiveIntercity(parsed)){cached=parsed;savedId=savedId??parsed.id;}
      }catch(_){}
    }
    BakeOrderRequest? active=cached;
    final hadAssignedDriver = cached != null && cached.status != BakeOrderStatus.searching;
    try{
      final userId=await requireBakeUserId();
      final client=Supabase.instance.client;
      if(savedId!=null&&savedId.isNotEmpty){
        final savedRow=await client.from('taxi_orders').select()
            .eq('id',savedId).eq('passenger_id',userId).maybeSingle();
        if(savedRow!=null&&savedRow['service']=='intercity'){
          final candidate=_intercityOrderFromRow(Map<String,dynamic>.from(savedRow));
          active=_isActiveIntercity(candidate)?candidate:null;
        }
      }
      if(active==null){
        final row=await client.from('taxi_orders').select()
            .eq('passenger_id',userId).eq('service','intercity')
            .inFilter('status',['searching','reserved','accepted','driverArriving','arrived','in_progress','inProgress'])
            .order('created_at',ascending:false).limit(1).maybeSingle();
        if(row!=null)active=_intercityOrderFromRow(Map<String,dynamic>.from(row));
      }
      if(active!=null&&!_isActiveIntercity(active))active=null;
      if(active==null){
        await prefs.remove(_intercityOrderCacheKey);
        await prefs.remove('bake_taxi_intercity_order_id');
        if(prefs.getString('active_order_id')==savedId)await prefs.remove('active_order_id');
      }
    }catch(_){
      // Offline: retain the last valid locally cached intercity order.
    }
    if(!mounted||active==null)return;
    await _storeActiveIntercityOrder(active);
    setState((){
      _activeIntercityOrder=active;
      _waitingOrderId=active!.id;
      _waitingStatus=active.status.name;
      _fromCity.text=_originCity;
      _toCity.text=_canonicalRouteCity(active.toCity??'')??'';
      _selectedRouteToCity=_canonicalRouteCity(active.toCity??'');
      _fromAddress.text=active.pickup.address??'';
      _toAddress.text=active.destination.address??'';
      _matchRoute();
    });
    final cachedDriverDetails = prefs.getString('bake_intercity_driver_details_${active.id}');
    if (cachedDriverDetails != null) {
      try {
        _driverDetails = Map<String, dynamic>.from(jsonDecode(cachedDriverDetails) as Map);
      } catch (_) {
        await prefs.remove('bake_intercity_driver_details_${active.id}');
      }
    }
    _startIntercityStatusTimer();
    if (hadAssignedDriver && active.status == BakeOrderStatus.searching) {
      _showDriverReleasedNotice();
    }
    if (active.status != BakeOrderStatus.searching) {
      unawaited(_loadIntercityDriverDetails(active));
    }
    if (_showIntercityLiveMap(active)) {
      unawaited(_refreshIntercityDriverPosition(active));
    }
  }


  void _showDriverReleasedNotice() {
    if (!mounted) return;
    unawaited(SystemSound.play(SystemSoundType.alert));
    unawaited(HapticFeedback.heavyImpact());
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(
        content: Text('Водитель отменил заказ. Автоматически ищем другую машину...'),
        duration: Duration(seconds: 5),
      ));
  }

  void _startIntercityStatusTimer(){
    _statusTimer?.cancel();
    _statusTimer=Timer.periodic(const Duration(seconds:5),(_)=>_refreshOrderStatus());
  }

  DateTime? _scheduledDeparture(BakeOrderRequest order) {
    final match = RegExp(
      r'Отправление:\s*(\d{2})\.(\d{2})\.(\d{4})\s+в\s+(\d{2}):(\d{2})',
      caseSensitive: false,
    ).firstMatch(order.note ?? '');
    if (match == null) return null;
    final values = List<int?>.generate(5, (i) => int.tryParse(match.group(i + 1)!));
    if (values.any((value) => value == null)) return null;
    try {
      return DateTime(values[2]!, values[1]!, values[0]!, values[3]!, values[4]!);
    } catch (_) {
      return null;
    }
  }

  bool _isFuturePreorder(BakeOrderRequest order) =>
      order.status == BakeOrderStatus.accepted &&
      (_scheduledDeparture(order)?.isAfter(DateTime.now()) ?? false);

  String _formatIntercityDate(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day.$month.${local.year} в $hour:$minute';
  }

  bool _showIntercityLiveMap(BakeOrderRequest order) =>
      !_isFuturePreorder(order) &&
      {
        BakeOrderStatus.accepted,
        BakeOrderStatus.driverArriving,
        BakeOrderStatus.arrived,
        BakeOrderStatus.inProgress,
      }.contains(order.status);

  Future<void> _notifyIntercityEvent(String orderId, String event, String message) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'bake_intercity_notified_${orderId}_$event';
    if (prefs.getBool(key) == true) return;
    await prefs.setBool(key, true);
    if (!mounted) return;
    await SystemSound.play(SystemSoundType.alert);
    await HapticFeedback.heavyImpact();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 6),
        behavior: SnackBarBehavior.floating,
      ));
  }

  String _intercityEta(BakeOrderRequest order) {
    final driver = _driverPoint;
    if (driver == null) return 'время уточняется';
    final pickup = LatLng(order.pickup.latitude, order.pickup.longitude);
    const distance = Distance();
    final meters = distance.as(LengthUnit.Meter, driver, pickup);
    final minutes = (meters / 450).ceil().clamp(1, 180);
    return 'примерно через $minutes мин';
  }

  Future<void> _loadIntercityDriverDetails(BakeOrderRequest order) async {
    if (_loadingDriverDetails || _driverDetails != null ||
        !{BakeOrderStatus.reserved, BakeOrderStatus.accepted, BakeOrderStatus.driverArriving, BakeOrderStatus.arrived, BakeOrderStatus.inProgress}
            .contains(order.status)) return;
    _loadingDriverDetails = true;
    try {
      final raw = await Supabase.instance.client.rpc(
        'taxi_get_order_driver_details',
        params: {'p_order_id': order.id},
      ).timeout(const Duration(seconds: 7));
      if (!mounted || _activeIntercityOrder?.id != order.id) return;
      final details = Map<String, dynamic>.from(raw as Map);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('bake_intercity_driver_details_${order.id}', jsonEncode(details));
      if (!mounted || _activeIntercityOrder?.id != order.id) return;
      setState(() => _driverDetails = details);
    } catch (error) {
      debugPrint('Intercity driver details load failed: $error');
    } finally {
      if (mounted) {
        setState(() => _loadingDriverDetails = false);
      } else {
        _loadingDriverDetails = false;
      }
    }
  }

  Future<void> _refreshIntercityDriverPosition(
    BakeOrderRequest order, [
    Map<String, dynamic>? orderRow,
  ]) async {
    double? lat = order.driverLat;
    double? lon = order.driverLon;
    double? bearing = order.driverBearing;
    if (lat == null || lon == null) {
      final driverId = orderRow?['driver_id']?.toString();
      if (driverId != null && driverId.isNotEmpty) {
        try {
          final row = await Supabase.instance.client.from('taxi_drivers')
            .select('location_lat,location_lon,location_bearing')
            .eq('user_id', driverId)
            .maybeSingle();
          if (row != null) {
            lat ??= (row['location_lat'] as num?)?.toDouble();
            lon ??= (row['location_lon'] as num?)?.toDouble();
            bearing ??= (row['location_bearing'] as num?)?.toDouble();
          }
        } catch (error) {
          debugPrint('Intercity driver GPS refresh failed: $error');
        }
      }
    }
    if (!mounted || _activeIntercityOrder?.id != order.id) return;
    if (lat == null || lon == null || !lat.isFinite || !lon.isFinite ||
        lat < -90 || lat > 90 || lon < -180 || lon > 180) return;
    setState(() {
      _driverPoint = LatLng(lat!, lon!);
      _driverBearing = bearing ?? 0;
    });
  }

  Future<void> _handleIntercityStatusChange(
    BakeOrderRequest? previous,
    BakeOrderRequest current,
  ) async {
    if (_isFuturePreorder(current)) return;
    final oldStatus = previous?.status;
    if (current.status == BakeOrderStatus.accepted &&
        (oldStatus == null || oldStatus == BakeOrderStatus.searching)) {
      await _notifyIntercityEvent(
        current.id, 'driver_departed',
        'Водитель выехал к вам (${_intercityEta(current)})',
      );
    } else if (current.status == BakeOrderStatus.driverArriving &&
        oldStatus != BakeOrderStatus.driverArriving &&
        oldStatus != BakeOrderStatus.arrived &&
        oldStatus != BakeOrderStatus.inProgress) {
      await _notifyIntercityEvent(
        current.id, 'driver_departed',
        'Водитель выехал к вам (${_intercityEta(current)})',
      );
    } else if (current.status == BakeOrderStatus.arrived &&
        oldStatus != BakeOrderStatus.arrived) {
      await _notifyIntercityEvent(current.id, 'arrived', 'Водитель подъехал и ждёт вас');
    } else if (current.status == BakeOrderStatus.inProgress &&
        oldStatus != BakeOrderStatus.inProgress) {
      await _notifyIntercityEvent(current.id, 'in_progress', 'Поездка началась • в пути');
    }
  }

  Future<void> _notifyScheduledDepartureIfDue(BakeOrderRequest order) async {
    if (order.status != BakeOrderStatus.accepted) return;
    final departure = _scheduledDeparture(order);
    if (departure == null || departure.isAfter(DateTime.now())) return;
    await _notifyIntercityEvent(
      order.id, 'driver_departed',
      'Водитель выехал к вам (${_intercityEta(order)})',
    );
  }

  Widget _intercityLiveMap(BakeOrderRequest order) {
    final pickup = LatLng(order.pickup.latitude, order.pickup.longitude);
    final destination = LatLng(order.destination.latitude, order.destination.longitude);
    final driver = _driverPoint;
    final inTrip = order.status == BakeOrderStatus.inProgress;
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: SizedBox(
        height: 230,
        child: FlutterMap(
          options: MapOptions(
            initialCenter: driver ?? pickup,
            initialZoom: 12,
            interactionOptions: const InteractionOptions(flags: InteractiveFlag.all),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'kz.baketaxi.client',
            ),
            PolylineLayer(polylines: [
              Polyline(
                points: [if (driver != null) driver, inTrip ? destination : pickup],
                strokeWidth: 5,
                color: const Color(0xFF2878D0),
              ),
            ]),
            MarkerLayer(markers: [
              Marker(
                point: pickup, width: 34, height: 34,
                child: const Icon(Icons.trip_origin_rounded, color: Color(0xFF269B62), size: 30),
              ),
              Marker(
                point: destination, width: 34, height: 34,
                child: const Icon(Icons.flag_rounded, color: Color(0xFFD58B2B), size: 30),
              ),
              if (driver != null)
                Marker(
                  point: driver, width: 46, height: 46,
                  child: Transform.rotate(
                    angle: _driverBearing * math.pi / 180,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Colors.white, shape: BoxShape.circle,
                        border: Border.all(color: _ink, width: 2),
                        boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 5)],
                      ),
                      child: const Icon(Icons.local_taxi_rounded, color: _ink, size: 29),
                    ),
                  ),
                ),
            ]),
          ],
        ),
      ),
    );
  }

  Widget _intercityDriverCard() {
    final details = _driverDetails ?? const <String, dynamic>{};
    final phone = (details['driver_phone'] ?? details['phone'] ?? '').toString().trim();
    return SizedBox(
      width: double.infinity,
      height: 58,
      child: FilledButton.icon(
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF168B45),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        ),
        onPressed: phone.isEmpty ? null : () => launchUrl(
          Uri(scheme: 'tel', path: phone.replaceAll(RegExp(r'[^0-9+]'), '')),
          mode: LaunchMode.externalApplication,
        ),
        icon: const Icon(Icons.call_rounded, size: 22),
        label: const Text('Позвонить водителю',
          maxLines: 1, softWrap: false,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      ),
    );
  }


  String _formatRoutePrice(int price)=>price.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+(?!\d))'),(match)=>'${match[1]} ');

  bool _routeActive(Map<String, dynamic>? route) => route?['is_active'] == true;
  bool _sharedFormatActive(Map<String, dynamic>? route) =>
      _routeActive(route) && route?['allow_shared'] != false &&
      ((route?['seat_price_kzt'] as num?)?.toInt() ?? 0) > 0;
  bool _salonFormatActive(Map<String, dynamic>? route) =>
      _routeActive(route) &&
      ((route?['full_salon_price_kzt'] as num?)?.toInt() ?? 0) > 0;
  bool _cityRouteActive(Map<String, dynamic>? route) =>
      _routeActive(route) &&
      (_sharedFormatActive(route) || _salonFormatActive(route));

  Map<String,dynamic>? _routeForCity(String city){
    for(final route in _routes){
      if((route['from_city']?.toString().trim().toLowerCase()??'')==_originCity.toLowerCase()&&
          (route['to_city']?.toString().trim().toLowerCase()??'')==city.toLowerCase())return route;
    }
    return null;
  }

  String _normalizeCity(String value) => value.toLowerCase().replaceAll('ё','е')
      .replaceAll('ғ','г').replaceAll('қ','к').replaceAll('ң','н')
      .replaceAll('ө','о').replaceAll('ұ','у').replaceAll('ү','у').replaceAll('і','и')
      .replaceAll(RegExp(r'^(?:городская\s+администрация|администрация|город|г\.)\s*'),'')
      .replaceAll(RegExp(r'[^a-zа-я0-9]'),'');
  bool _isUnsafeCity(String value) =>
      RegExp(r'^kz\d{2}-\d{2}$',caseSensitive:false).hasMatch(value.trim()) ||
      value.toLowerCase().contains('администрац') || value.toLowerCase().contains('акимат');
  List<String> get _cities {
    final values=<String>{};
    for(final route in _routes){
      final from=route['from_city']?.toString().trim()??'';
      final to=route['to_city']?.toString().trim()??'';
      if(from.isNotEmpty&&!_isUnsafeCity(from))values.add(from);
      if(to.isNotEmpty&&!_isUnsafeCity(to))values.add(to);
    }
    return values.toList()..sort();
  }
  String get _originCity {
    for(final route in _routes){
      final from=route['from_city']?.toString().trim()??'';
      final to=route['to_city']?.toString().trim()??'';
      if(from.isNotEmpty&&to.isNotEmpty&&from!=to&&!_isUnsafeCity(from))return from;
    }
    return _cities.contains('Шымкент')?'Шымкент':(_cities.isEmpty?'Шымкент':_cities.first);
  }
  String? _canonicalRouteCity(String candidate,{String? preferred}) {
    if(preferred!=null&&_cities.any((x)=>x.toLowerCase()==preferred.toLowerCase())){
      return _cities.firstWhere((x)=>x.toLowerCase()==preferred.toLowerCase());
    }
    final raw=candidate.trim();
    if(raw.isEmpty||RegExp(r'^kz\d{2}-\d{2}$',caseSensitive:false).hasMatch(raw))return null;
    final normalized=_normalizeCity(raw);
    if(normalized.isEmpty)return null;
    final matches=_cities.where((city){
      final known=_normalizeCity(city);
      return known.isNotEmpty&&(normalized==known||normalized.contains(known));
    }).toList()..sort((a,b)=>_normalizeCity(b).length.compareTo(_normalizeCity(a).length));
    return matches.isEmpty?null:matches.first;
  }
  String? _cityMentionedIn(String text) {
    final normalized=_normalizeCity(text);
    final matches=_cities.where((city)=>normalized.contains(_normalizeCity(city))).toList()
      ..sort((a,b)=>_normalizeCity(b).length.compareTo(_normalizeCity(a).length));
    return matches.isEmpty?null:matches.first;
  }
  String _cleanAddressTitle(String value) {
    final result=value
      .replaceAll(RegExp(r'\bKZ\d{2}-\d{2}\b',caseSensitive:false),'')
      .replaceAll(RegExp(r'городская администрация|администрация города|акимат',caseSensitive:false),'')
      .replaceAll(RegExp(r'\s*,\s*'),', ').replaceAll(RegExp(r'\s+'),' ')
      .replaceAll(RegExp(r'^,|,$'),'').trim();
    return result.isEmpty||_isUnsafeCity(result)?'Точка на карте':result;
  }
  String _orderAddress(String city,String street) {
    final cleanCity=_canonicalRouteCity(city)??_originCity;
    final cleanStreet=_cleanAddressTitle(street);
    if(cleanStreet=='Точка на карте')return '$cleanCity, Точка на карте';
    if(_normalizeCity(cleanStreet).contains(_normalizeCity(cleanCity)))return cleanStreet;
    return '$cleanCity, $cleanStreet';
  }

  void _matchRoute() {
    final from = _originCity.toLowerCase();
    final to = (_selectedRouteToCity ?? _canonicalRouteCity(_toCity.text) ?? '').toLowerCase();
    _route = null;
    if (from.isEmpty || to.isEmpty) return;
    for (final route in _routes) {
      final routeFrom = route['from_city']?.toString().trim().toLowerCase();
      final routeTo = route['to_city']?.toString().trim().toLowerCase();
      if (routeFrom == from && routeTo == to) {
        _route = route;
        final sharedEnabled = _sharedFormatActive(route);
        final salonEnabled = _salonFormatActive(route);
        if (!sharedEnabled && salonEnabled) {
          _salon = true;
        } else if (sharedEnabled && !salonEnabled) {
          _salon = false;
        } else if (!sharedEnabled && !salonEnabled) {
          _salon = true;
        }
        break;
      }
    }
  }

  int get _price {
    final route = _route;
    if (!_cityRouteActive(route)) return 0;
    if (_salon) {
      if (!_salonFormatActive(route)) return 0;
      return (route!['full_salon_price_kzt'] as num).toInt();
    }
    if (!_sharedFormatActive(route)) return 0;
    return (route!['seat_price_kzt'] as num).toInt() * _seats;
  }

  void _chooseCity(bool destination, String city) {
    final controller = destination ? _toCity : _fromCity;
    final addressController = destination ? _toAddress : _fromAddress;
    setState(() {
      controller.text = city;
      addressController.clear();
      if (destination) {
        _selectedRouteToCity = _canonicalRouteCity(city);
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
        _selectedRouteToCity = null;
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

  Future<List<PlaceResult>> _searchAddressSuggestions(String query,String city) async {
    final text=query.trim();if(text.length<3)return const [];
    final preferred=_canonicalRouteCity(city)??_cityMentionedIn(text);
    final searchText=preferred==null?'$text, Казахстан':'$text, $preferred, Казахстан';
    const headers={'User-Agent':'BakeTaxiPassenger/1.0','Accept':'application/json'};
    final results=<PlaceResult>[];final seen=<String>{};
    try{
      final uri=Uri.https('photon.komoot.io','/api/',{'q':searchText,'limit':'10','lang':'ru'});
      final response=await http.get(uri,headers:headers).timeout(const Duration(seconds:8));
      if(response.statusCode==200){
        final payload=jsonDecode(response.body) as Map<String,dynamic>;
        for(final raw in (payload['features'] as List<dynamic>? ?? const [])){
          if(raw is! Map<String,dynamic>)continue;
          final props=raw['properties'] as Map<String,dynamic>? ?? {};
          final rawCity=(props['city']??props['town']??props['village']??props['locality']??props['municipality'])?.toString()??'';
          final resultCity=_canonicalRouteCity(rawCity,preferred:preferred)??(preferred==null?_cityMentionedIn(text):preferred);
          if(resultCity==null)continue;
          final coords=(raw['geometry'] as Map<String,dynamic>?)?['coordinates'] as List<dynamic>?;
          if(coords==null||coords.length<2)continue;
          final lon=(coords[0] as num).toDouble(),lat=(coords[1] as num).toDouble();
          if(!lat.isFinite||!lon.isFinite)continue;
          final street=props['street']?.toString().trim()??'',house=props['housenumber']?.toString().trim()??'';
          final rawTitle=street.isNotEmpty?'$street${house.isEmpty?'':', $house'}':(props['name']?.toString()??'');
          final title=_cleanAddressTitle(rawTitle);
          if(title=='Точка на карте'||_normalizeCity(title)==_normalizeCity(resultCity))continue;
          final key='${lat.toStringAsFixed(5)}:${lon.toStringAsFixed(5)}';
          if(seen.add(key))results.add(PlaceResult(title,LatLng(lat,lon),subtitle:resultCity));
        }
      }
    }catch(_){}
    if(results.length<5){
      try{
        final uri=Uri.https('nominatim.openstreetmap.org','/search',{
          'q':searchText,'format':'jsonv2','limit':'10','countrycodes':'kz','addressdetails':'1','accept-language':'ru,kk',
        });
        final response=await http.get(uri,headers:headers).timeout(const Duration(seconds:10));
        if(response.statusCode==200){
          for(final raw in (jsonDecode(response.body) as List<dynamic>)){
            if(raw is! Map<String,dynamic>)continue;
            final address=raw['address'] as Map<String,dynamic>? ?? {};
            final rawCity=(address['city']??address['town']??address['village']??address['municipality'])?.toString()??'';
            final resultCity=_canonicalRouteCity(rawCity,preferred:preferred)??(preferred==null?_cityMentionedIn(text):preferred);
            if(resultCity==null)continue;
            final lat=double.tryParse(raw['lat']?.toString()??''),lon=double.tryParse(raw['lon']?.toString()??'');
            if(lat==null||lon==null||!lat.isFinite||!lon.isFinite)continue;
            String street='';
            for(final key in ['road','pedestrian','residential','street','path','highway']){
              final value=address[key]?.toString().trim()??'';if(value.isNotEmpty){street=value;break;}
            }
            final house=address['house_number']?.toString().trim()??'';
            final rawTitle=street.isNotEmpty?'$street${house.isEmpty?'':', $house'}':
              (raw['name']?.toString()??raw['display_name']?.toString().split(',').first??'');
            final title=_cleanAddressTitle(rawTitle);
            if(title=='Точка на карте'||_normalizeCity(title)==_normalizeCity(resultCity))continue;
            final key='${lat.toStringAsFixed(5)}:${lon.toStringAsFixed(5)}';
            if(seen.add(key))results.add(PlaceResult(title,LatLng(lat,lon),subtitle:resultCity));
          }
        }
      }catch(_){}
    }
    return results.take(10).toList(growable:false);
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
    final resolvedCity=_canonicalRouteCity(place.subtitle,
      preferred:destination?_selectedRouteToCity:null)??_cityMentionedIn(place.title);
    setState((){
      final controller=destination?_toAddress:_fromAddress;
      final cityController=destination?_toCity:_fromCity;
      controller.text=_cleanAddressTitle(place.title);
      controller.selection=TextSelection.collapsed(offset:controller.text.length);
      if(destination){
        final locked=_selectedRouteToCity;
        final city=locked??resolvedCity;
        if(city!=null){cityController.text=city;if(locked==null)_selectedRouteToCity=city;}
        _toPoint=place.point;_toSuggestions=[];
      }else{
        cityController.text=resolvedCity??_originCity;
        _fromPoint=place.point;_fromSuggestions=[];
      }
      _matchRoute();_error=null;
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

  Future<PlaceResult> _reverseGeocodePlace(
    LatLng point, {
    String? preferredCity,
  }) async {
    const headers = {
      'User-Agent': 'BakeTaxiPassenger/1.0',
      'Accept': 'application/json',
    };
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': point.latitude.toString(),
        'lon': point.longitude.toString(),
        'format': 'jsonv2',
        'addressdetails': '1',
        'accept-language': 'ru,kk',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        final address = data['address'] as Map<String, dynamic>? ?? {};
        String firstAddressPart(Iterable<String> keys) {
          for (final key in keys) {
            final value = address[key]?.toString().trim() ?? '';
            if (value.isNotEmpty) return value;
          }
          return '';
        }

        final street = firstAddressPart([
          'road', 'pedestrian', 'residential', 'street', 'path',
        ]);
        final house = firstAddressPart(['house_number']);
        final fallback = data['name']?.toString().trim().isNotEmpty == true
            ? data['name'].toString().trim()
            : (data['display_name']?.toString().split(',').first ?? '');
        final title = _cleanAddressTitle(
          street.isNotEmpty
              ? '$street${house.isEmpty ? '' : ', $house'}'
              : fallback,
        );
        final rawCity = firstAddressPart([
          'city', 'town', 'village', 'municipality', 'county',
        ]);
        final city = _canonicalRouteCity(
              rawCity,
              preferred: preferredCity,
            ) ??
            _canonicalRouteCity(preferredCity ?? '');
        return PlaceResult(
          title,
          point,
          subtitle: city ?? '',
        );
      }
    } catch (_) {}
    return PlaceResult('Точка на карте', point,
        subtitle: _canonicalRouteCity(preferredCity ?? '') ?? '');
  }

  Future<PlaceResult?> _pickPointForCity(String city) async {
    final requested=_canonicalRouteCity(city)??city.trim();
    final center=await _geocodeCity(requested.isEmpty?_originCity:requested);
    if(!mounted||center==null)return null;
    final result=await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(fullscreenDialog:true,builder:(_)=>MapPointPickerPage(
        initialPoint:center.point,title:requested.isEmpty?'Точка на карте':'Точка в городе $requested')),
    );
    if(result==null)return null;
    final reverse=await _reverseGeocodePlace(result.point,preferredCity:requested.isEmpty?null:requested);
    final resolved=_canonicalRouteCity(reverse.subtitle,preferred:requested.isEmpty?null:requested)??_cityMentionedIn(result.title);
    return PlaceResult(reverse.title=='Точка на карте'?_cleanAddressTitle(result.title):reverse.title,
      result.point,subtitle:resolved??'');
  }

  Future<void> _openAddressPicker(bool destination) async {
    final city=destination?(_selectedRouteToCity??_canonicalRouteCity(_toCity.text)??''):_originCity;
    final address=(destination?_toAddress:_fromAddress).text;
    if(!destination&&city.isEmpty){setState(()=>_error='Не удалось определить город отправления');return;}
    final selected=await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(fullscreenDialog:true,builder:(_)=>_IntercityAddressPickerPage(
        city:city.isEmpty?'Определение города по адресу':city,initialText:address,
        search:(query)=>_searchAddressSuggestions(query,city),
        resolveManual:(query)=>_resolveAddress(query,city,null),
        pickOnMap:()=>_pickPointForCity(city),
      )),
    );
    if(selected!=null&&mounted)_selectAddress(destination,selected);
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
      final place=await _reverseGeocodePlace(point,preferredCity:_originCity);
      if(!mounted)return;
      setState((){
        _fromAddress.text=place.title;
        _fromCity.text=_originCity;
        _fromPoint=point;_fromSuggestions=[];_matchRoute();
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

  Future<PlaceResult?> _resolveAddress(String address,String city,LatLng? selectedPoint) async {
    final preferred=_canonicalRouteCity(city)??_cityMentionedIn(address);
    if(selectedPoint!=null)return PlaceResult(_cleanAddressTitle(address),selectedPoint,subtitle:preferred??'');
    final query=address.trim();if(query.isEmpty)return null;
    final results=await _searchAddressSuggestions(query,city);
    if(results.isNotEmpty)return results.first;
    final resolved=preferred??_cityMentionedIn(query);if(resolved==null)return null;
    final center=await _geocodeCity(resolved);if(center==null)return null;
    return PlaceResult(_cleanAddressTitle(query),center.point,subtitle:resolved);
  }

  String _formatDeparture(DateTime value) {
    final local = value.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = local.month.toString().padLeft(2, '0');
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$day.$month.${local.year} в $hour:$minute';
  }

  Future<void> _chooseDeparturePreset(String preset) async {
    if (preset == 'Ближайшее') {
      setState(() => _departureAt = null);
      return;
    }
    final now = DateTime.now();
    final day = preset == 'Завтра' ? now.add(const Duration(days: 1)) : now;
    var selected = DateTime(day.year, day.month, day.day, now.hour, now.minute)
        .add(const Duration(hours: 1));
    if (preset == 'Сегодня' && selected.day != now.day) {
      selected = DateTime(now.year, now.month, now.day, 23, 30);
    }
    setState(() => _departureAt = selected);
  }

  Future<void> _pickDepartureDateTime() async {
    final now = DateTime.now();
    final firstDay = DateTime(now.year, now.month, now.day);
    final current = _departureAt ?? now.add(const Duration(hours: 1));
    final initialDay = current.isBefore(firstDay) ? firstDay : current;
    final date = await showDatePicker(
      context: context,
      initialDate: initialDay,
      firstDate: firstDay,
      lastDate: firstDay.add(const Duration(days: 365)),
      helpText: 'Дата отправления',
    );
    if (!mounted || date == null) return;
    final initialTime = _departureAt == null
        ? TimeOfDay.fromDateTime(now.add(const Duration(hours: 1)))
        : TimeOfDay.fromDateTime(_departureAt!);
    final time = await showTimePicker(
      context: context,
      initialTime: initialTime,
      helpText: 'Время отправления',
    );
    if (!mounted || time == null) return;
    final selected = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (selected.isBefore(now)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Время отправления не может быть в прошлом')),
      );
      return;
    }
    setState(() => _departureAt = selected);
  }

  Future<void> _showSeatsFormatSoon() async {
    final city = _selectedRouteToCity ?? _toCity.text.trim();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        content: Text(
          'Поездки с попутчиками по направлению $city скоро подключаются! Сейчас доступен заказ всего салона',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Понятно'),
          ),
        ],
      ),
    );
  }

  Widget _departureControls() {
    final today = DateTime.now();
    final selected = _departureAt;
    final tomorrow = today.add(const Duration(days: 1));
    final preset = selected == null
        ? 'Ближайшее'
        : selected.year == today.year &&
                selected.month == today.month &&
                selected.day == today.day
            ? 'Сегодня'
            : selected.year == tomorrow.year &&
                    selected.month == tomorrow.month &&
                    selected.day == tomorrow.day
                ? 'Завтра'
                : '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Время отправления',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: _ink)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 7,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final value in const ['Ближайшее', 'Сегодня', 'Завтра'])
              ChoiceChip(
                label: Text(value),
                selected: preset == value,
                onSelected: (_) => _chooseDeparturePreset(value),
                visualDensity: VisualDensity.compact,
                labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              ),
            OutlinedButton.icon(
              onPressed: _pickDepartureDateTime,
              icon: const Icon(Icons.calendar_month_rounded, size: 16),
              label: Text(selected == null ? 'Дата и время' : _formatDeparture(selected)),
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _commentController,
          minLines: 1,
          maxLines: 2,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: 'Комментарий для водителя',
            hintText: 'Дополнительные пожелания к поездке',
            isDense: true,
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE2E7ED)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE2E7ED)),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _placeOrder() async {
    final originCity=_originCity;
    final destinationCity=_selectedRouteToCity??_canonicalRouteCity(_toCity.text)??_cityMentionedIn(_toAddress.text);
    if(destinationCity!=null){
      setState(() {
        _selectedRouteToCity = destinationCity;
        _toCity.text = destinationCity;
      });
    }
    _matchRoute();
    if(destinationCity==null){
      setState(()=>_error='Выберите город из направлений или укажите его в адресе');
      return;
    }
    if(_route==null||_price<=0){
      setState(()=>_error='Для этой пары городов нет тарифа. Выберите направление из списка тарифов.');
      return;
    }
    if(_fromAddress.text.trim().isEmpty||_toAddress.text.trim().isEmpty){
      setState(()=>_error='Укажите точный адрес отправления и адрес назначения.');
      return;
    }
    if (!await ensurePassengerPhoneVerified(context)) return;
    setState((){_sending=true;_error=null;});
    try{
      final fromPlace=await _resolveAddress(_fromAddress.text,originCity,_fromPoint);
      final toPlace=await _resolveAddress(_toAddress.text,destinationCity,_toPoint);
      if(fromPlace==null||toPlace==null)throw Exception('Не удалось определить координаты адреса. Выберите подсказку или точку на карте.');
      final prefs=await SharedPreferences.getInstance();
      final name=(prefs.getString('bake_passenger_name')??'').trim();
      final phone=(prefs.getString('bake_passenger_phone')??'').trim();
      if(name.isEmpty||phone.replaceAll(RegExp('[^0-9]'),'').length<7)throw Exception('Заполните имя и телефон в профиле пассажира.');
      final client=Supabase.instance.client;
      final userId=await requireBakeUserId();
      final staleRows=await client.from('taxi_orders').select('id')
          .eq('passenger_id',userId).eq('service','intercity').eq('status','searching')
          .or('booking_mode.is.null,booking_mode.neq.parcel');
      for(final stale in (staleRows as List)){
        final staleId=stale['id']?.toString();
        if(staleId==null||staleId.isEmpty)continue;
        await client.rpc('taxi_update_order_status',params:{'p_order_id':staleId,'p_status':'cancelled'});
      }
      final repository=SupabaseBakeOrderRepository();
      try{
        final order=await repository.createOrder(BakeOrderRequest(
          id:'bake-intercity-${DateTime.now().microsecondsSinceEpoch}',
          service:BakeServiceType.intercity,
          pickup:BakeGeoPoint(latitude:fromPlace.point.latitude,longitude:fromPlace.point.longitude,
            address:_orderAddress(originCity,fromPlace.title)),
          destination:BakeGeoPoint(latitude:toPlace.point.latitude,longitude:toPlace.point.longitude,
            address:_orderAddress(destinationCity,toPlace.title)),
          createdAt:DateTime.now(),vehicleClass:'Межгород',
          scheduledAt:_departureAt?.toUtc(),
          note:[
            _salon ? 'Межгород · весь салон' : 'Межгород · по местам',
            'Отправление: ' + (_departureAt == null ? 'Ближайшее' : _formatDeparture(_departureAt!)),
            if (!_salon) 'Количество мест: $_seats',
            if (_commentController.text.trim().isNotEmpty)
              'Комментарий: ' + _commentController.text.trim(),
          ].join('\n'),
          passengerName:name,passengerPhone:phone,priceKzt:_price,
          fromCity:originCity,toCity:destinationCity,
          bookingMode:_salon?'salon':'seats',seatsCount:_salon?1:_seats,
        ));
        await _storeActiveIntercityOrder(order);
        if(!mounted)return;
        setState((){
          _activeIntercityOrder=order;
          _waitingOrderId=order.id;
          _waitingStatus=order.status.name;
          _fromCity.text=originCity;_toCity.text=destinationCity;
          _selectedRouteToCity=destinationCity;
        });
        _startIntercityStatusTimer();
        unawaited(_refreshIntercityEstimates(order));
        if (!_salon) unawaited(_refreshCarpoolPassengers(order));
      }finally{repository.close();}
    }catch(error){
      if(mounted)setState(()=>_error=error.toString().replaceFirst('Exception: ',''));
    }finally{if(mounted)setState(()=>_sending=false);}
  }

  Future<void> _refreshOrderStatus() async {
    final id=_waitingOrderId??_activeIntercityOrder?.id;
    if(id==null || _refreshingIntercityOrder)return;
    _refreshingIntercityOrder=true;
    try{
      final row=await Supabase.instance.client.from('taxi_orders').select()
          .eq('id',id).maybeSingle();
      if(row==null||!mounted)return;
      final order=_intercityOrderFromRow(Map<String,dynamic>.from(row));
      final previous=_activeIntercityOrder;
      if(!_isActiveIntercity(order)){
        final prefs=await SharedPreferences.getInstance();
        await prefs.remove(_intercityOrderCacheKey);
        await prefs.remove('bake_taxi_intercity_order_id');
        if(prefs.getString('active_order_id')==id)await prefs.remove('active_order_id');
        _statusTimer?.cancel();
        setState((){_activeIntercityOrder=null;_waitingOrderId=null;_waitingStatus=null;});
        return;
      }
      final driverReleased = previous != null &&
          previous.status != BakeOrderStatus.searching &&
          order.status == BakeOrderStatus.searching && row['driver_id'] == null;
      await _storeActiveIntercityOrder(order);
      setState((){
        _activeIntercityOrder=order;
        _waitingStatus=order.status.name;
        if (driverReleased) {
          _driverDetails = null;
          _driverPoint = null;
          _loadingDriverDetails = false;
        }
      });
      if (driverReleased) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('bake_intercity_driver_details_${order.id}');
        _showDriverReleasedNotice();
      }
      if (order.status != BakeOrderStatus.searching) {
        unawaited(_loadIntercityDriverDetails(order));
      }
      if (_showIntercityLiveMap(order)) {
        await _refreshIntercityDriverPosition(order, Map<String, dynamic>.from(row));
      } else if (_driverPoint != null || _driverDetails != null) {
        setState(() { _driverPoint = null; _driverDetails = null; });
      }
      await _handleIntercityStatusChange(previous, order);
      await _notifyScheduledDepartureIfDue(order);
      unawaited(_refreshIntercityEstimates(order));
      if (order.bookingMode == 'seats') unawaited(_refreshCarpoolPassengers(order));
    }catch(error){
      debugPrint('Intercity status refresh failed: $error');
    }finally{
      _refreshingIntercityOrder=false;
    }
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
      if(prefs.getString('active_order_id')==id)await prefs.remove('active_order_id');
      await prefs.remove('bake_taxi_intercity_order_id');
      await prefs.remove(_intercityOrderCacheKey);
      _statusTimer?.cancel();
      if (mounted) {
        setState(() {
          _activeIntercityOrder = null;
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
    final values=<String>{};
    for(final route in _routes){
      final from=route['from_city']?.toString().trim()??'';
      final to=route['to_city']?.toString().trim()??'';
      if(from.toLowerCase()==_originCity.toLowerCase()&&to.isNotEmpty&&
          to.toLowerCase()!=_originCity.toLowerCase()&&!_isUnsafeCity(to))values.add(to);
    }
    return values.toList(growable:false);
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
    final destinationChosen = (_selectedRouteToCity ??
        _canonicalRouteCity(_toCity.text) ?? '').trim().isNotEmpty;
    final formatAvailable = !destinationChosen ||
        (salon ? _salonFormatActive(_route) : _sharedFormatActive(_route));
    final shownPrice = !destinationChosen || !formatAvailable ||
            basePrice == null || basePrice <= 0
        ? '—'
        : '${salon ? basePrice : basePrice * _seats} ₸';
    return Expanded(
      child: InkWell(
        onTap: () {
          if (!formatAvailable) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Этот формат скоро подключится')),
            );
            return;
          }
          setState(() => _salon = salon);
        },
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
              Expanded(child: Text(
                destinationChosen && !formatAvailable
                    ? 'Скоро подключится'
                    : salon ? 'Весь салон' : 'С попутчиками',
                maxLines: 1, softWrap: false, overflow: TextOverflow.visible,
                style: TextStyle(fontSize: salon ? 13 : 12,
                  letterSpacing: -.25, fontWeight: FontWeight.w900,
                  color: formatAvailable ? _ink : const Color(0xFF9299A2)),
              )),
              if (formatAvailable)
                Icon(selected ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: selected ? _gold : _muted, size: 18),
            ]),
            const SizedBox(height: 4),
            Text(shownPrice, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: _ink)),
            const Spacer(),
            if (salon)
              const Text('Только ваша компания', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, color: _muted))
            else
              Row(children: [
                const Text('Мест:', style: TextStyle(fontSize: 11, color: _muted, fontWeight: FontWeight.w700)),
                const SizedBox(width: 4),
                _seatButton(Icons.remove, formatAvailable && _seats > 1 ? () => setState(() => _seats--) : null),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text('$_seats', style: const TextStyle(fontWeight: FontWeight.w900))),
                _seatButton(Icons.add, formatAvailable && _seats < 4 ? () => setState(() => _seats++) : null),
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
    final activeOrder=_activeIntercityOrder;
    final waiting = activeOrder != null || _waitingOrderId != null;
    final waitingStatus=activeOrder?.status.name ?? _waitingStatus ?? 'searching';
    final waitingPrice=activeOrder?.priceKzt ?? _price;
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(
        title: const Text('Межгород', style: TextStyle(fontWeight: FontWeight.w900)),
        backgroundColor: Colors.white, foregroundColor: _ink, elevation: 0,
        automaticallyImplyLeading: true,
      ),
      body: waiting
          ? activeOrder == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
                  children: [
                    if (_showIntercityLiveMap(activeOrder)) ...[
                      _intercityLiveMap(activeOrder),
                      const SizedBox(height: 12),
                    ],
                    if (activeOrder.status != BakeOrderStatus.searching) ...[
                      _intercityDriverCard(),
                      const SizedBox(height: 12),
                    ],
                    if (activeOrder.bookingMode == 'seats') ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF7E3),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFE8D39D)),
                        ),
                        child: const Text(
                          'Условия поездки с попутчиками: выезд осуществляется при наборе минимум 3 пассажиров. Ожидание сбора группы — до 1 часа',
                          maxLines: null,
                          softWrap: true,
                          overflow: TextOverflow.visible,
                          style: TextStyle(fontSize: 12, height: 1.35, color: _ink),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white, borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: const Color(0xFFE2E7ED)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (activeOrder.bookingMode == 'seats') ...[
                            Text(
                              activeOrder.status == BakeOrderStatus.searching
                                  ? 'Ищем попутчиков по маршруту (максимум 4 места)'
                                  : _carpoolPassengers.length >= 3
                                      ? 'Попутчики нашлись! Поездка начнётся в ${_scheduledDeparture(activeOrder) == null ? 'ближайшее время' : _formatIntercityDate(_scheduledDeparture(activeOrder)!)}'
                                      : 'Водитель принял заказ! Можете позвонить водителю',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                                color: activeOrder.status == BakeOrderStatus.searching
                                    ? _ink : const Color(0xFF168B45)),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 6),
                            Text('Нашли попутчиков: ${_carpoolPassengers.length} из 4 мест',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 12, color: _muted)),
                            const SizedBox(height: 8),
                          ],
                          Text(
                            _isFuturePreorder(activeOrder) ? 'Водитель назначен'
                              : waitingStatus == 'arrived' ? 'Водитель на месте'
                              : waitingStatus == 'inProgress' ? 'Поездка началась'
                              : waitingStatus == 'driverArriving' ? 'Водитель едет к вам'
                              : waitingStatus == 'accepted' ? 'Водитель выехал к вам'
                              : 'Ищем междугороднего водителя',
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: _ink),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _isFuturePreorder(activeOrder)
                              ? 'Водитель назначен на ${_formatIntercityDate(_scheduledDeparture(activeOrder)!)}. Мы уведомим вас, когда машина выедет к вам'
                              : waitingStatus == 'arrived' ? 'Водитель подъехал и ждёт вас'
                              : waitingStatus == 'inProgress' ? 'Поездка началась • в пути'
                              : waitingStatus == 'searching' ? 'Ожидание предложений водителей'
                              : 'Водитель выехал к вам (${_intercityEta(activeOrder)})',
                            style: const TextStyle(fontSize: 13, color: _muted, height: 1.4),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 10),
                          Text('${activeOrder.pickup.address ?? _fromAddress.text} → ${activeOrder.destination.address ?? _toAddress.text}',
                            style: const TextStyle(fontSize: 13, color: _ink), textAlign: TextAlign.center),
                          const SizedBox(height: 7),
                          Text('До Точки А (подача): ${_estimateLabel(_pickupLegKm, _pickupLegMinutes)}',
                            textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: _muted)),
                          Text('Точка А → Точка Б: ${_estimateLabel(_tripLegKm, _tripLegMinutes)}',
                            textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: _muted)),
                          const SizedBox(height: 8),
                          Text('Заказ: $waitingPrice ₸',
                            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: _ink),
                            textAlign: TextAlign.center),
                          if (activeOrder.note?.trim().isNotEmpty == true) ...[
                            const SizedBox(height: 8),
                            Text(activeOrder.note!, textAlign: TextAlign.center,
                              style: const TextStyle(fontSize: 11, height: 1.35, color: _muted)),
                          ],
                          const SizedBox(height: 16),
                          OutlinedButton(onPressed: _refreshOrderStatus, child: const Text('Обновить статус')),
                          TextButton(onPressed: _cancelWaiting, child: const Text('Отменить заказ')),
                        ],
                      ),
                    ),
                  ],
                )
          : SafeArea(child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
                child: SizedBox(width: double.infinity, child: OutlinedButton.icon(
                  onPressed: () async {
                    try {
                      final enabled = await Supabase.instance.client.rpc('taxi_intercity_parcels_enabled');
                      if (enabled != true) {
                        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Приём междугородних посылок временно отключён')),
                        );
                        return;
                      }
                      final created = await Navigator.of(context).push<bool>(
                        MaterialPageRoute(builder: (_) => const IntercityParcelPage()),
                      );
                      if (created == true && mounted) await _loadActiveIntercityOrder();
                    } catch (error) {
                      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Не удалось проверить доступность посылок')),
                      );
                    }
                  },
                  icon: const Icon(Icons.inventory_2_outlined),
                  label: const Text('Отправить посылку между городами'),
                )),
              ),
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
                  if(_destinationCities.isEmpty)
                    const SizedBox(height:52,child:Align(alignment:Alignment.centerLeft,
                      child:Text('Направления загружаются…',style:TextStyle(fontSize:11,color:_muted))))
                  else
                    GridView.builder(
                      shrinkWrap:true,
                      physics:const NeverScrollableScrollPhysics(),
                      itemCount:_destinationCities.length,
                      gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount:4,crossAxisSpacing:7,mainAxisSpacing:7,mainAxisExtent:52,
                      ),
                      itemBuilder:(context,index){
                        final city=_destinationCities[index];
                        final route=_routeForCity(city);
                        final price=(route?['seat_price_kzt'] as num?)?.toInt()??0;
                        final selected=_selectedRouteToCity?.toLowerCase()==city.toLowerCase();
                        final inactive = !_cityRouteActive(route);
                        return Material(
                          color: inactive ? const Color(0xFFF0F1F2) : selected?const Color(0xFFFFF4D6):Colors.white,
                          borderRadius:BorderRadius.circular(12),
                          child: InkWell(
                            borderRadius:BorderRadius.circular(12),
                            onTap:()async{
                              if (inactive) {
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: const Text('Направление скоро подключится'),
                                  behavior: SnackBarBehavior.floating,
                                ));
                                return;
                              }
                              _chooseCity(true,city);
                              await _openAddressPicker(true);
                            },
                            child: Container(
                              padding:const EdgeInsets.symmetric(horizontal:4,vertical:5),
                              decoration:BoxDecoration(
                                borderRadius:BorderRadius.circular(12),
                                border:Border.all(color:selected?_gold:const Color(0xFFE2E7ED),width:selected?2:1),
                              ),
                              child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                                Text(city,maxLines:1,overflow:TextOverflow.ellipsis,
                                  style:TextStyle(fontSize:11,fontWeight:FontWeight.w900,color:inactive?const Color(0xFF9299A2):_ink)),
                                const SizedBox(height:2),
                                Text(inactive?'Скоро подключится':price>0?'от ${_formatRoutePrice(price)} ₸':'Цена уточняется',
                                  maxLines:1,overflow:TextOverflow.ellipsis,
                                  style:TextStyle(fontSize:8.5,fontWeight:FontWeight.w700,color:inactive?const Color(0xFF9299A2):_muted)),
                              ]),
                            ),
                          ),
                        );
                      },
                    ),
                  const SizedBox(height: 9),
                  Row(children: [
                    _bookingCard(salon: false),
                    const SizedBox(width: 10),
                    _bookingCard(salon: true),
                  ]),
                  if (!_salon) ...[
                    const SizedBox(height: 9),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF7E3),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFE8D39D)),
                      ),
                      child: const Text(
                        'Условия поездки с попутчиками: выезд осуществляется при наборе минимум 3 пассажиров. Ожидание сбора группы — до 1 часа',
                        maxLines: null,
                        softWrap: true,
                        overflow: TextOverflow.visible,
                        style: TextStyle(fontSize: 12, height: 1.35, color: _ink),
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  _departureControls(),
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

class IntercityParcelPage extends StatefulWidget {
  const IntercityParcelPage({super.key});
  @override
  State<IntercityParcelPage> createState() => _IntercityParcelPageState();
}

class _IntercityParcelPageState extends State<IntercityParcelPage> {
  final _fromCity = TextEditingController(text: 'Шымкент');
  final _toCity = TextEditingController();
  final _pickup = TextEditingController();
  final _destination = TextEditingController();
  final _senderName = TextEditingController();
  final _senderPhone = TextEditingController();
  final _receiverName = TextEditingController();
  final _receiverPhone = TextEditingController();
  final _description = TextEditingController();
  final _weight = TextEditingController();
  final _price = TextEditingController();
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_fromCity, _toCity, _pickup, _destination, _senderName,
      _senderPhone, _receiverName, _receiverPhone, _description, _weight, _price]) {
      c.dispose();
    }
    super.dispose();
  }

  PlaceResult? _pickupPlace;
  PlaceResult? _destinationPlace;
  DateTime? _lastNominatimRequest;

  Future<void> _respectNominatimLimit() async {
    final now = DateTime.now();
    final last = _lastNominatimRequest;
    if (last != null) {
      final wait = const Duration(seconds: 1) - now.difference(last);
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    _lastNominatimRequest = DateTime.now();
  }

  String _addressTitle(Map<String, dynamic> address, String fallback) {
    String first(List<String> keys) {
      for (final key in keys) {
        final value = address[key]?.toString().trim() ?? '';
        if (value.isNotEmpty) return value;
      }
      return '';
    }
    final street = first(['road', 'pedestrian', 'residential', 'street', 'path']);
    final house = first(['house_number', 'housenumber']);
    if (street.isNotEmpty) return '$street${house.isEmpty ? '' : ', $house'}';
    return first(['name']).isNotEmpty ? first(['name']) : fallback;
  }

  Future<List<PlaceResult>> _searchAddresses(String value, String city) async {
    final query = value.trim();
    if (query.length < 3) return const [];
    final searchText = '$query, $city, Казахстан';
    final headers = const {
      'User-Agent': 'BakeTaxiPassenger/1.0',
      'Accept': 'application/json',
    };
    final results = <PlaceResult>[];
    final seen = <String>{};
    try {
      final uri = Uri.https('photon.komoot.io', '/api/', {
        'q': searchText, 'limit': '10', 'lang': 'ru',
      });
      final response = await http.get(uri, headers: headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final payload = jsonDecode(response.body) as Map<String, dynamic>;
        for (final feature in payload['features'] as List<dynamic>? ?? const []) {
          if (feature is! Map<String, dynamic>) continue;
          final props = feature['properties'] as Map<String, dynamic>? ?? {};
          final coords = (feature['geometry'] as Map<String, dynamic>?)?['coordinates'] as List<dynamic>?;
          if (coords == null || coords.length < 2) continue;
          final lon = (coords[0] as num).toDouble();
          final lat = (coords[1] as num).toDouble();
          if (!lat.isFinite || !lon.isFinite) continue;
          final street = props['street']?.toString().trim() ?? '';
          final house = props['housenumber']?.toString().trim() ?? '';
          final title = street.isNotEmpty
              ? '$street${house.isEmpty ? '' : ', $house'}'
              : (props['name']?.toString().trim() ?? '');
          if (title.isEmpty) continue;
          final key = '${lat.toStringAsFixed(5)}:${lon.toStringAsFixed(5)}';
          if (seen.add(key)) {
            final district = (props['district'] ?? props['city'] ?? props['town'] ?? city).toString();
            results.add(PlaceResult(title, LatLng(lat, lon), subtitle: district));
          }
        }
      }
    } catch (_) {}
    if (results.length < 3) {
      try {
        await _respectNominatimLimit();
        final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
          'q': searchText, 'format': 'jsonv2', 'limit': '8',
          'countrycodes': 'kz', 'addressdetails': '1',
          'accept-language': 'ru,kk',
        });
        final response = await http.get(uri, headers: headers)
            .timeout(const Duration(seconds: 12));
        if (response.statusCode == 200) {
          for (final raw in jsonDecode(response.body) as List<dynamic>) {
            if (raw is! Map<String, dynamic>) continue;
            final lat = double.tryParse(raw['lat']?.toString() ?? '');
            final lon = double.tryParse(raw['lon']?.toString() ?? '');
            if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) continue;
            final address = raw['address'] as Map<String, dynamic>? ?? {};
            final fallback = raw['name']?.toString() ??
                raw['display_name']?.toString().split(',').first ?? query;
            final title = _addressTitle(address, fallback);
            final key = '${lat.toStringAsFixed(5)}:${lon.toStringAsFixed(5)}';
            if (title.isNotEmpty && seen.add(key)) {
              final district = (address['city'] ?? address['town'] ??
                  address['village'] ?? city).toString();
              results.add(PlaceResult(title, LatLng(lat, lon), subtitle: district));
            }
          }
        }
      } catch (_) {}
    }
    return results.take(10).toList(growable: false);
  }

  Future<PlaceResult?> _geocode(String address, String city) async {
    final results = await _searchAddresses(address, city);
    return results.isEmpty ? null : results.first;
  }

  Future<PlaceResult?> _reverseParcelPoint(LatLng point, String city) async {
    try {
      await _respectNominatimLimit();
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'lat': point.latitude.toString(), 'lon': point.longitude.toString(),
        'format': 'jsonv2', 'addressdetails': '1', 'accept-language': 'ru,kk',
      });
      final response = await http.get(uri, headers: const {
        'User-Agent': 'BakeTaxiPassenger/1.0', 'Accept': 'application/json',
      }).timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final address = data['address'] as Map<String, dynamic>? ?? {};
      final fallback = data['name']?.toString() ??
          data['display_name']?.toString().split(',').first ?? 'Точка на карте';
      return PlaceResult(_addressTitle(address, fallback), point,
        subtitle: (address['city'] ?? address['town'] ?? address['village'] ??
            address['municipality'] ?? city).toString());
    } catch (_) {
      return null;
    }
  }

  Future<PlaceResult?> _pickParcelPoint(String city) async {
    PlaceResult? center;
    try {
      await _respectNominatimLimit();
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'q': '$city, Казахстан', 'format': 'jsonv2', 'limit': '1',
        'countrycodes': 'kz', 'accept-language': 'ru,kk',
      });
      final response = await http.get(uri, headers: const {
        'User-Agent': 'BakeTaxiPassenger/1.0', 'Accept': 'application/json',
      }).timeout(const Duration(seconds: 12));
      if (response.statusCode == 200) {
        final rows = jsonDecode(response.body) as List<dynamic>;
        if (rows.isNotEmpty) {
          final row = Map<String, dynamic>.from(rows.first as Map);
          final lat = double.tryParse(row['lat']?.toString() ?? '');
          final lon = double.tryParse(row['lon']?.toString() ?? '');
          if (lat != null && lon != null && lat.isFinite && lon.isFinite) {
            center = PlaceResult(city, LatLng(lat, lon));
          }
        }
      }
    } catch (_) {}
    center ??= city.toLowerCase() == 'шымкент'
        ? PlaceResult(city, const LatLng(42.3417, 69.5901)) : null;
    if (center == null || !mounted) {
      throw Exception('Не удалось открыть карту для города $city');
    }
    final selected = await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => MapPointPickerPage(
        initialPoint: center!.point, title: 'Точка в городе $city')),
    );
    if (selected == null) return null;
    return await _reverseParcelPoint(selected.point, city) ??
        PlaceResult('Точка на карте', selected.point, subtitle: city);
  }

  Future<void> _useParcelCurrentLocation() async {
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
        throw Exception('Разрешите доступ к геолокации');
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );
      final point = LatLng(position.latitude, position.longitude);
      final place = await _reverseParcelPoint(point, _fromCity.text.trim()) ??
          PlaceResult('Точка на карте', point, subtitle: _fromCity.text.trim());
      if (!mounted) return;
      setState(() {
        _pickupPlace = place;
        _pickup.text = place.title;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() =>
          _error = error.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _openParcelAddressPicker(bool destination) async {
    final city = (destination ? _toCity : _fromCity).text.trim();
    if (city.isEmpty) {
      setState(() => _error = destination
          ? 'Сначала укажите город доставки' : 'Укажите город отправления');
      return;
    }
    final controller = destination ? _destination : _pickup;
    final selected = await Navigator.of(context).push<PlaceResult>(
      MaterialPageRoute(fullscreenDialog: true, builder: (_) => _IntercityAddressPickerPage(
        city: city, initialText: controller.text,
        search: (query) => _searchAddresses(query, city),
        resolveManual: (query) async => await _geocode(query, city),
        pickOnMap: () => _pickParcelPoint(city))),
    );
    if (selected == null || !mounted) return;
    setState(() {
      controller.text = selected.title;
      if (destination) { _destinationPlace = selected; } else { _pickupPlace = selected; }
      _error = null;
    });
  }

  Widget _parcelAddressField(String label, TextEditingController controller,
      {required bool destination}) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Material(color: Colors.white, borderRadius: BorderRadius.circular(12),
      child: InkWell(borderRadius: BorderRadius.circular(12),
        onTap: () => _openParcelAddressPicker(destination),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 15),
          child: Row(children: [
            Icon(destination ? Icons.location_on_rounded : Icons.trip_origin_rounded,
              color: destination ? const Color(0xFFDA8B37) : const Color(0xFF31866B)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 11, color: _muted)),
              const SizedBox(height: 4),
              Text(controller.text.isEmpty ? 'Нажмите, чтобы найти адрес или выбрать на карте' : controller.text,
                maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                  color: controller.text.isEmpty ? _muted : _ink)),
            ])),
            const Icon(Icons.search_rounded, color: _muted),
            if (!destination)
              IconButton(
                tooltip: 'Моё местоположение',
                onPressed: _useParcelCurrentLocation,
                icon: const Icon(Icons.my_location_rounded, color: _ink),
              ),
            const Icon(Icons.map_outlined, color: _muted),
          ]),
        ),
      ),
    ),
  );

  Future<void> _send() async {
    final fromCity = _fromCity.text.trim();
    final toCity = _toCity.text.trim();
    final weight = double.tryParse(_weight.text.trim().replaceAll(',', '.'));
    final price = int.tryParse(_price.text.trim().replaceAll(' ', ''));
    if (fromCity.length < 2 || toCity.length < 2 ||
        fromCity.toLowerCase() == toCity.toLowerCase()) {
      setState(() => _error = 'Укажите разные города отправления и доставки');
      return;
    }
    if (_pickup.text.trim().isEmpty || _destination.text.trim().isEmpty ||
        _senderName.text.trim().isEmpty || _senderPhone.text.trim().length < 7 ||
        _receiverName.text.trim().isEmpty || _receiverPhone.text.trim().length < 7 ||
        _description.text.trim().isEmpty || weight == null || weight <= 0 || weight > 1000 ||
        price == null || price < 250 || price > 10000000) {
      setState(() => _error = 'Заполните адреса, контакты, описание, вес (до 1000 кг) и цену от 250 ₸');
      return;
    }
    if (!await ensurePassengerPhoneVerified(context)) return;
    setState(() { _sending = true; _error = null; });
    final repository = SupabaseBakeOrderRepository();
    try {
      final pickup = _pickupPlace ?? await _geocode(_pickup.text.trim(), fromCity);
      final destination = _destinationPlace ??
          await _geocode(_destination.text.trim(), toCity);
      if (pickup == null || destination == null) {
        throw Exception('Адрес не найден. Выберите подсказку или укажите точку на карте.');
      }
      final note = 'МЕЖГОРОД · ПОСЫЛКА\n'
          + 'Отправитель: ' + _senderName.text.trim() + ' · ' + _senderPhone.text.trim() + '\n'
          + 'Получатель: ' + _receiverName.text.trim() + ' · ' + _receiverPhone.text.trim() + '\n'
          + 'Вес: ' + weight.toString() + ' кг\n'
          + 'Описание: ' + _description.text.trim();
      final order = await repository.createOrder(BakeOrderRequest(
        id: 'bake-intercity-parcel-' + DateTime.now().microsecondsSinceEpoch.toString(),
        service: BakeServiceType.intercity,
        pickup: BakeGeoPoint(latitude: pickup.point.latitude, longitude: pickup.point.longitude,
          address: fromCity + ', ' + _pickup.text.trim()),
        destination: BakeGeoPoint(latitude: destination.point.latitude, longitude: destination.point.longitude,
          address: toCity + ', ' + _destination.text.trim()),
        createdAt: DateTime.now(),
        vehicleClass: 'Посылка',
        note: note,
        passengerName: _senderName.text.trim(),
        passengerPhone: _senderPhone.text.trim(),
        priceKzt: price,
        fromCity: fromCity,
        toCity: toCity,
        bookingMode: 'parcel',
        seatsCount: 1,
      ));
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('active_order_id', order.id);
      await prefs.setString('bake_taxi_intercity_order_id', order.id);
      await prefs.setString('bake_taxi_intercity_active_order_v1', jsonEncode(order.toJson()));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      repository.close();
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _field(TextEditingController controller, String label, {
    TextInputType keyboard = TextInputType.text, int lines = 1, int maxLength = 120,
    ValueChanged<String>? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(controller: controller, keyboardType: keyboard,
      minLines: lines, maxLines: lines, maxLength: maxLength, onChanged: onChanged,
      decoration: InputDecoration(labelText: label, filled: true, fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _page,
    appBar: AppBar(title: const Text('Межгород · Посылка'),
      backgroundColor: Colors.white, foregroundColor: _ink),
    body: ListView(padding: const EdgeInsets.all(14), children: [
      const Text('Маршрут', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      _field(_fromCity, 'Город отправления', maxLength: 100,
        onChanged: (_) { setState(() { _pickupPlace = null; _pickup.clear(); }); }),
      _parcelAddressField('Адрес забора посылки', _pickup, destination: false),
      _field(_toCity, 'Город доставки', maxLength: 100,
        onChanged: (_) { setState(() { _destinationPlace = null; _destination.clear(); }); }),
      _parcelAddressField('Адрес получателя', _destination, destination: true),
      const SizedBox(height: 4),
      const Text('Отправитель', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      _field(_senderName, 'Имя отправителя', maxLength: 80),
      _field(_senderPhone, 'Телефон отправителя', keyboard: TextInputType.phone, maxLength: 24),
      const Text('Получатель', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      _field(_receiverName, 'Имя получателя', maxLength: 80),
      _field(_receiverPhone, 'Телефон получателя', keyboard: TextInputType.phone, maxLength: 24),
      const Text('Посылка', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      _field(_description, 'Что внутри / описание', lines: 2, maxLength: 180),
      _field(_weight, 'Вес, кг', keyboard: const TextInputType.numberWithOptions(decimal: true), maxLength: 7),
      _field(_price, 'Ваша цена, ₸', keyboard: TextInputType.number, maxLength: 8),
      if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 10),
        child: Text(_error!, style: const TextStyle(color: Colors.red))),
      SizedBox(height: 52, child: FilledButton(
        onPressed: _sending ? null : _send,
        style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: _ink),
        child: _sending ? const CircularProgressIndicator()
          : const Text('Опубликовать посылку', style: TextStyle(fontWeight: FontWeight.w900)),
      )),
    ]),
  );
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
        child: TextField(
          controller:_controller,autofocus:true,textInputAction:TextInputAction.search,
          onChanged:_search,onSubmitted:(_)=>_useTypedAddress(),
          decoration:InputDecoration(
            hintText:'Улица, дом или ориентир',filled:true,fillColor:Colors.white,
            prefixIcon:const Icon(Icons.search_rounded),
            suffixIcon:Row(mainAxisSize:MainAxisSize.min,children:[
              if(_controller.text.isNotEmpty)IconButton(
                tooltip:'Очистить',onPressed:(){_controller.clear();_search('');},
                icon:const Icon(Icons.close_rounded)),
              IconButton(tooltip:'Выбрать на карте',onPressed:_openMap,
                icon:const Icon(Icons.map_outlined)),
            ]),
            contentPadding:const EdgeInsets.symmetric(vertical:14),
            border:OutlineInputBorder(borderRadius:BorderRadius.circular(13),borderSide:BorderSide.none),
          ),
        ),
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
