import 'dart:async';
import 'package:flutter/material.dart';
import 'package:bake_shared/bake_shared.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'permissions/startup_permissions.dart';
import 'owner_admin_console.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeBakeSupabase(createAnonymousSession: true);
  runApp(const BakeTaxiOwnerApp());
}

const _ink = Color(0xFF172B3A);
const _muted = Color(0xFF718096);
const _yellow = Color(0xFFFFC928);
const _surface = Color(0xFFF5F7FA);

class BakeTaxiOwnerApp extends StatelessWidget {
  const BakeTaxiOwnerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Bake Taxi Админ',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      useMaterial3: true,
      scaffoldBackgroundColor: _surface,
      colorScheme: ColorScheme.fromSeed(seedColor: _yellow, brightness: Brightness.light,
        surface: Colors.white, primary: _ink),
      appBarTheme: const AppBarTheme(backgroundColor: _surface, foregroundColor: _ink,
        elevation: 0, centerTitle: false),
      cardTheme: CardThemeData(color: Colors.white, elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
      navigationBarTheme: NavigationBarThemeData(
        labelTextStyle: WidgetStatePropertyAll(const TextStyle(fontSize: 9.5))),
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: _surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none)),
    ),
    home: const OwnerAuthGate(),
  );
}

class OwnerAuthGate extends StatefulWidget {
  const OwnerAuthGate({super.key});
  @override
  State<OwnerAuthGate> createState() => _OwnerAuthGateState();
}

class _OwnerAuthGateState extends State<OwnerAuthGate> {
  bool _checking = true;
  bool _authorized = false;
  String? _error;
  final _pinController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _checkSession();
  }

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _checkSession() async {
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentSession == null) {
        await client.auth.signInAnonymously();
      }
      final user = client.auth.currentUser;
      if (user == null || !user.isAnonymous) {
        throw Exception('Не удалось получить анонимную сессию Supabase.');
      }
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool('owner_admin_authorized') == true &&
          prefs.getString('owner_admin_uid') == user.id;
      if (saved) {
        final row = await client.from('taxi_admins')
            .select('user_id').eq('user_id', user.id).maybeSingle();
        if (row != null) {
          if (mounted) setState(() { _authorized = true; _checking = false; });
          return;
        }
        await prefs.remove('owner_admin_authorized');
        await prefs.remove('owner_admin_uid');
      }
      if (mounted) setState(() { _authorized = false; _checking = false; });
    } catch (error) {
      if (mounted) setState(() {
        _error = error.toString();
        _checking = false;
      });
    }
  }

  Future<void> _unlock() async {
    final pin = _pinController.text.trim();
    if (pin.isEmpty) {
      setState(() => _error = 'Введите мастер-пароль.');
      return;
    }
    setState(() { _checking = true; _error = null; });
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentSession == null) {
        await client.auth.signInAnonymously();
      }
      final user = client.auth.currentUser;
      if (user == null || !user.isAnonymous) {
        throw Exception('Нет анонимной сессии Supabase.');
      }
      final claim = await client.rpc('claim_taxi_owner_admin',
          params: {'p_pin': pin});
      if (claim != true) {
        throw Exception('Неверный мастер-пароль.');
      }
      final verified = await client.rpc('taxi_owner_verify_pin',
          params: {'p_pin': pin});
      if (verified != true) {
        throw Exception('Сервер не подтвердил права владельца.');
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('owner_admin_authorized', true);
      await prefs.setString('owner_admin_uid', user.id);
      if (mounted) setState(() { _authorized = true; _checking = false; });
    } on AuthException catch (error) {
      if (mounted) setState(() {
        _error = 'Ошибка Supabase Auth: ${error.message}';
        _checking = false;
      });
    } catch (error) {
      if (mounted) setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_authorized) return const OwnerShell();
    return Scaffold(
      body: SafeArea(child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Icon(Icons.admin_panel_settings_rounded, size: 68, color: _ink),
            const SizedBox(height: 18),
            const Text('BAKE TAXI', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900, color: _ink)),
            const SizedBox(height: 8),
            const Text('Вход владельца', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, color: _muted)),
            const SizedBox(height: 24),
            TextField(
              controller: _pinController,
              obscureText: true,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _unlock(),
              decoration: const InputDecoration(
                hintText: 'Мастер-пароль',
                prefixIcon: Icon(Icons.lock_outline_rounded),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _unlock,
              style: FilledButton.styleFrom(backgroundColor: _yellow,
                foregroundColor: _ink, minimumSize: const Size.fromHeight(52)),
              child: const Text('Войти в кабинет'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red)),
            ],
          ])),
      ))),
    );
  }
}

class OwnerShell extends StatefulWidget {
  const OwnerShell({super.key});
  @override State<OwnerShell> createState()=>_OwnerShellState();
}
class _OwnerShellState extends State<OwnerShell>{
  int tab=0;
  final pages=const [OverviewPage(),PeopleHubPage(),OrdersPage(),TariffsPage(),CenterHubPage()];
  final labels=const ['Обзор','Люди','Заказы','Тарифы','Центр'];
  final icons=const [Icons.dashboard_rounded,Icons.groups_rounded,Icons.receipt_long_rounded,Icons.tune_rounded,Icons.hub_rounded];
  @override void initState(){super.initState();WidgetsBinding.instance.addPostFrameCallback((_)=>requestBakeTaxiPermissions());}
  @override Widget build(BuildContext context){
    final wide=MediaQuery.sizeOf(context).width>=900;
    return Scaffold(
      appBar:AppBar(title:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Bake Taxi',style:TextStyle(fontWeight:FontWeight.w900,fontSize:21)),
        Text('КАБИНЕТ ВЛАДЕЛЬЦА • ШЫМКЕНТ',style:TextStyle(fontSize:10,letterSpacing:1.1,color:_muted)),
      ])),
      body:SafeArea(child:wide?Row(children:[
        NavigationRail(extended:true,selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),
          destinations:List.generate(5,(i)=>NavigationRailDestination(icon:Icon(icons[i]),label:Text(labels[i])))),
        const VerticalDivider(width:1),
        Expanded(child:Row(children:[
          Expanded(flex:7,child:IndexedStack(index:tab,children:pages)),
          const VerticalDivider(width:1),
          const SizedBox(width:300,child:OwnerDispatchSidePanel()),
        ])),
      ]):IndexedStack(index:tab,children:pages)),
      bottomNavigationBar:wide?null:NavigationBar(
        height:68,selectedIndex:tab,onDestinationSelected:(v)=>setState(()=>tab=v),
        labelBehavior:NavigationDestinationLabelBehavior.alwaysShow,
        destinations:List.generate(5,(i)=>NavigationDestination(icon:Icon(icons[i]),label:labels[i])),
      ),
    );
  }
}
class PeopleHubPage extends StatelessWidget{
  const PeopleHubPage({super.key});
  @override Widget build(BuildContext context)=>DefaultTabController(length:2,child:Column(children:[
    const Material(color:Colors.white,child:TabBar(tabs:[Tab(text:'Водители'),Tab(text:'Пассажиры')])),
    const Expanded(child:TabBarView(children:[DriversPage(),PassengersPage()])),
  ]));
}
class CenterHubPage extends StatelessWidget{
  const CenterHubPage({super.key});
  @override Widget build(BuildContext context)=>DefaultTabController(length:4,child:Column(children:[
    const Material(color:Colors.white,child:TabBar(isScrollable:true,tabs:[
      Tab(text:'Метки'),Tab(text:'Поддержка'),Tab(text:'Касса'),Tab(text:'Спрос и рассылки'),
    ])),
    const Expanded(child:TabBarView(children:[ModerationPage(),SupportPage(),CashSosPage(),DemandAnnouncementsPage()])),
  ]));
}
class OwnerDispatchSidePanel extends StatefulWidget{
  const OwnerDispatchSidePanel({super.key});
  @override State<OwnerDispatchSidePanel> createState()=>_OwnerDispatchSidePanelState();
}
class _OwnerDispatchSidePanelState extends State<OwnerDispatchSidePanel> with SingleTickerProviderStateMixin{
  late final TabController tabs=TabController(length:3,vsync:this);
  List<Map<String,dynamic>> drivers=[],passengers=[],orders=[];
  Map<String,dynamic>? selected;
  String selectedKind='Заказ';
  Timer? timer;
  @override void initState(){super.initState();load();timer=Timer.periodic(const Duration(seconds:8),(_)=>load());}
  @override void dispose(){timer?.cancel();tabs.dispose();super.dispose();}
  Future<void>load()async{
    try{
      final results=await Future.wait([
        Supabase.instance.client.rpc('taxi_owner_list_drivers'),
        Supabase.instance.client.rpc('taxi_owner_list_passengers'),
        Supabase.instance.client.from('taxi_orders').select().order('created_at',ascending:false).limit(25),
      ]);
      if(!mounted)return;
      setState((){
        drivers=(results[0] as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
        passengers=(results[1] as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
        orders=(results[2] as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
      });
    }catch(_){}
  }
  Widget list(List<Map<String,dynamic>> rows,String kind){
    if(rows.isEmpty)return const Center(child:Text('Нет данных'));
    return ListView.builder(itemCount:rows.length,itemBuilder:(c,i){
      final x=rows[i];
      final title=kind=='Водитель'?(x['driver_name']??'Водитель').toString():kind=='Пассажир'?(x['name']??'Пассажир').toString():'Заказ · '+(x['status']??'').toString();
      return ListTile(dense:true,selected:selected!=null&&(selected!['id']??selected!['user_id'])==(x['id']??x['user_id'])&&selectedKind==kind,
        title:Text(title,maxLines:1,overflow:TextOverflow.ellipsis),
        subtitle:Text(kind=='Заказ'?'\u0024{x['payment_status']??'unpaid'} · \u0024{x['price_kzt']??0} ₸':(x['driver_phone']??x['phone']??'').toString()),
        onTap:()=>setState((){selected=x;selectedKind=kind;}));
    });
  }
  @override Widget build(BuildContext context)=>Column(children:[
    const Padding(padding:EdgeInsets.all(12),child:Text('Диспетчер · выбранная карточка',style:TextStyle(fontWeight:FontWeight.w900))),
    TabBar(controller:tabs,isScrollable:true,tabs:[Tab(text:'Заказы \u0024{orders.length}'),Tab(text:'Водители \u0024{drivers.length}'),Tab(text:'Пассажиры \u0024{passengers.length}')]),
    SizedBox(height:270,child:TabBarView(controller:tabs,children:[list(orders,'Заказ'),list(drivers,'Водитель'),list(passengers,'Пассажир')])),
    const Divider(),
    Expanded(child:Padding(padding:const EdgeInsets.all(14),child:selected==null
      ?const Center(child:Text('Выберите заказ или человека'))
      :ListView(children:[
        Text(selectedKind,style:const TextStyle(color:_muted)),
        Text((selected!['driver_name']??selected!['name']??'Заказ').toString(),style:const TextStyle(fontSize:19,fontWeight:FontWeight.w900)),
        const SizedBox(height:8),
        ...selected!.entries.where((e)=>!['pickup','destination','documents'].contains(e.key)).take(12).map((e)=>Padding(
          padding:const EdgeInsets.symmetric(vertical:3),child:Text('\u0024{e.key}: \u0024{e.value}',maxLines:2,overflow:TextOverflow.ellipsis))),
      ]))),
  ]);
}
class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {this.subtitle, super.key});
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: _ink)),
    if (subtitle != null) ...[const SizedBox(height: 5), Text(subtitle!, style: const TextStyle(color: _muted))],
  ]);
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10, top: 22),
    child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)));
}

class InfoBanner extends StatelessWidget {
  const InfoBanner(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: const Color(0xFFFFF5D9), borderRadius: BorderRadius.circular(16)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Icon(Icons.info_outline_rounded, color: Color(0xFF9A6B00)),
      const SizedBox(width: 10), Expanded(child: Text(text, style: const TextStyle(color: Color(0xFF755514), height: 1.35))),
    ]));
}
