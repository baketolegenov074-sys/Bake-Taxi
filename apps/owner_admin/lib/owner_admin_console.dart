import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'owner_admin_documents.dart';
import 'driver_ui_builder_page.dart';
import 'scheduled_logistics_admin_page.dart';
final db=Supabase.instance.client;
const ink=Color(0xFF172B3A),muted=Color(0xFF718096),yellow=Color(0xFFFFC928),center=LatLng(42.3417,69.5901);
String cash(dynamic x)=>((x as num?)?.round()??0).toString()+' ₸';
void say(BuildContext c,String x)=>ScaffoldMessenger.of(c).showSnackBar(SnackBar(content:Text(x)));
class SessionPinStore { static String? pin; }

Future<String?> askOwnerPin(BuildContext context) async {
  final value=SessionPinStore.pin;
  if(value==null||value.isEmpty){
    if(context.mounted)say(context,'PIN-сессия не активна. Выполните вход заново.');
    return null;
  }
  return value;
}

Future<String?> askFreshOwnerPin(BuildContext context) async {
  final controller=TextEditingController();
  final value=await showDialog<String>(context:context,builder:(c)=>AlertDialog(
    title:const Text('Повторное подтверждение PIN'),
    content:TextField(controller:controller,obscureText:true,keyboardType:TextInputType.visiblePassword,
      decoration:const InputDecoration(labelText:'Введите PIN владельца')),
    actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Отмена')),
      FilledButton(onPressed:()=>Navigator.pop(c,controller.text.trim()),child:const Text('Подтвердить'))]));
  controller.dispose();
  if(value==null||value.isEmpty)return null;
  try{
    final verified=await db.rpc('taxi_owner_verify_pin',params:{'p_pin':value});
    if(verified!=true){if(context.mounted)say(context,'Неверный PIN');return null;}
    SessionPinStore.pin=value;
    return value;
  }catch(e){if(context.mounted)sayOwnerError(context,e,action:'Проверка PIN');return null;}
}
Future<String?> askAdminReason(BuildContext context,{String title='Причина'}) async {
  final controller=TextEditingController();
  final result=await showDialog<String>(context:context,builder:(c)=>AlertDialog(
    title:Text(title),content:TextField(controller:controller,minLines:2,maxLines:4,decoration:const InputDecoration(hintText:'Укажите причину')),
    actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Отмена')),
      FilledButton(onPressed:()=>Navigator.pop(c,controller.text.trim()),child:const Text('Продолжить'))]));
  controller.dispose();
  return result?.trim().isNotEmpty==true?result!.trim():null;
}
bool isOwnerNetworkError(Object error) =>
    error is http.ClientException ||
    error.toString().contains('SocketException') ||
    error is TimeoutException;
void sayOwnerError(BuildContext context, Object error, {String? action}) {
  if (!context.mounted) return;
  final message = isOwnerNetworkError(error)
      ? 'Ошибка сети. Проверьте интернет и повторите попытку'
      : (action == null ? 'Ошибка: ' : '$action: ') +
          error.toString().replaceFirst('Exception: ', '');
  say(context, message);
}
void reportBackgroundError(BuildContext context, Object error, String action) {
  if (!context.mounted || isOwnerNetworkError(error)) return;
  say(context, 'Не удалось обновить данные: ' + action);
}
DateTime today(){final n=DateTime.now();return DateTime(n.year,n.month,n.day).toUtc();}
Widget head(String a,[String? b])=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:const TextStyle(fontSize:25,fontWeight:FontWeight.w900,color:ink)),if(b!=null)Text(b,style:const TextStyle(color:muted))]);
Widget sec(String x)=>Padding(padding:const EdgeInsets.only(top:18,bottom:8),child:Text(x,style:const TextStyle(fontSize:17,fontWeight:FontWeight.w800)));
Widget metric(BuildContext c,String x,dynamic y,IconData i)=>SizedBox(width:(MediaQuery.sizeOf(c).width-48)/2,child:Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Icon(i,color:Colors.orange),Text(y.toString(),style:const TextStyle(fontSize:22,fontWeight:FontWeight.w900)),Text(x,style:const TextStyle(color:muted,fontSize:12))]))));
String vehicleCategoryLabel(dynamic raw) => const {
  'passenger':'Легковой автомобиль',
  'cargo':'Грузовой автомобиль',
  'moped':'Мопед / мотоцикл',
  'tow_truck':'Эвакуатор',
}[(raw??'passenger').toString()] ?? 'Легковой автомобиль';
String service(dynamic s)=>const {'cityTaxi':'Такси','intercity':'Междугород','parcel':'Доставка','freight':'Грузовой','towTruck':'Эвакуатор','mobileTire':'Шиномонтаж','comfortPlus':'Комфорт+','business':'Комфорт+','Бизнес':'Комфорт+','Посылка':'Доставка'}[s]??s.toString();
Future<int> fare(LatLng a,LatLng b,String tariff)async{const d=Distance();final km=d.as(LengthUnit.Kilometer,a,b);final mult=tariff=='Комфорт+'?1.5:tariff=='Комфорт'?1.25:1.0;final min=tariff=='Комфорт+'?700:tariff=='Комфорт'?550:450;return (250+km*100*mult).round().clamp(min,1000000).toInt();}
const mapPointLabels = <String,String>{
  'speed_camera':'Камера «Сергек»','sergek_camera':'Камера «Сергек»',
  'speed_limit_40':'Ограничение 40 км/ч','speed_limit_60':'Ограничение 60 км/ч',
  'crosswalk':'Пешеходный переход','pedestrian_crossing':'Пешеходный переход',
  'traffic_light':'Светофор','speed_bump':'Лежачий полицейский',
  'police':'Пост ДПС','road_works':'Дорожные работы','no_turn':'Запрещённый поворот',
};
IconData pIcon(dynamic x)=>const {
  'speed_camera':Icons.videocam_rounded,'sergek_camera':Icons.videocam_rounded,
  'speed_limit_40':Icons.speed_rounded,'speed_limit_60':Icons.speed_rounded,
  'crosswalk':Icons.directions_walk_rounded,'pedestrian_crossing':Icons.directions_walk_rounded,
  'traffic_light':Icons.traffic_rounded,'speed_bump':Icons.warning_amber_rounded,
  'police':Icons.local_police_rounded,'road_works':Icons.construction_rounded,
  'no_turn':Icons.turn_right_rounded,
}[x]??Icons.place_rounded;
Color pColor(dynamic x)=>const {
  'speed_camera':Colors.red,'sergek_camera':Colors.red,
  'speed_limit_40':Colors.deepOrange,'speed_limit_60':Colors.deepOrange,
  'crosswalk':Colors.blue,'pedestrian_crossing':Colors.blue,
  'traffic_light':Colors.amber,'speed_bump':Colors.purple,
  'police':Colors.indigo,'road_works':Colors.orange,'no_turn':Colors.redAccent,
}[x]??Colors.blueGrey;
class OwnerMap extends StatelessWidget{const OwnerMap({super.key,required this.layers,this.tap,this.initialCenter=center,this.initialZoom=12.5});final List<Widget>layers;final void Function(TapPosition,LatLng)?tap;final LatLng initialCenter;final double initialZoom;@override Widget build(BuildContext c)=>ClipRRect(borderRadius:BorderRadius.circular(18),child:FlutterMap(options:MapOptions(initialCenter:initialCenter,initialZoom:initialZoom,onTap:tap),children:[TileLayer(urlTemplate:'https://tile.openstreetmap.org/{z}/{x}/{y}.png',userAgentPackageName:'kz.baketaxi.owneradmin'),...layers]));}

class OverviewPage extends StatefulWidget{const OverviewPage({super.key});@override State<OverviewPage>createState()=>_Overview();}
class _Overview extends State<OverviewPage>{Timer?t;Map<String,dynamic>s={};List<Map<String,dynamic>>d=[],mapPoints=[];bool busy=false;@override void initState(){super.initState();load();t=Timer.periodic(const Duration(seconds:5),(_)=>load());}@override void dispose(){t?.cancel();super.dispose();}
Future<void>load()async{if(busy)return;busy=true;try{final statsResult=await db.rpc('taxi_owner_dashboard_stats',params:{'p_day_start':today().toIso8601String()});final driverResult=await db.rpc('taxi_owner_list_drivers');final pointsResult=await db.from('taxi_map_points').select().eq('status','approved').limit(300);if(mounted){setState((){s=Map<String,dynamic>.from(statsResult as Map);d=(driverResult as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();mapPoints=List<Map<String,dynamic>>.from(pointsResult as List);});}}catch(e){if(mounted&&s.isEmpty)reportBackgroundError(context,e,'обзор');}finally{busy=false;}}
Future<LatLng>geo(String q)async{final u=Uri.https('nominatim.openstreetmap.org','/search',{'q':q+', Шымкент, Казахстан','format':'json','limit':'1','countrycodes':'kz'});final r=await http.get(u,headers:{'User-Agent':'BakeTaxiOwnerAdmin/1.0'});final a=jsonDecode(r.body) as List;if(a.isEmpty)throw Exception('Адрес не найден: '+q);return LatLng(double.parse(a.first['lat']),double.parse(a.first['lon']));}
Future<void>newOrder()async{final a=TextEditingController(),b=TextEditingController(),p=TextEditingController(),n=TextEditingController();String tariff='Эконом';await showDialog<void>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,setDialogState)=>AlertDialog(title:const Text('Создать заказ по телефону'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:a,decoration:const InputDecoration(labelText:'Откуда')),TextField(controller:b,decoration:const InputDecoration(labelText:'Куда')),DropdownButtonFormField<String>(value:tariff,items:const ['Эконом','Комфорт','Комфорт+'].map((x)=>DropdownMenuItem(value:x,child:Text(x))).toList(),onChanged:(x)=>setDialogState(()=>tariff=x??'Эконом')),TextField(controller:p,decoration:const InputDecoration(labelText:'Телефон клиента')),TextField(controller:n,decoration:const InputDecoration(labelText:'Комментарий'))])),actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('Отмена')),FilledButton(onPressed:()async{try{if(a.text.trim().isEmpty||b.text.trim().isEmpty||p.text.trim().length<7)throw Exception('Заполните адреса и телефон');final pickup=await geo(a.text.trim());final destination=await geo(b.text.trim());final price=await fare(pickup,destination,tariff);await db.rpc('taxi_owner_create_order',params:{'p_pickup':{'address':a.text.trim(),'latitude':pickup.latitude,'longitude':pickup.longitude},'p_destination':{'address':b.text.trim(),'latitude':destination.latitude,'longitude':destination.longitude},'p_service':'cityTaxi','p_vehicle_class':tariff,'p_passenger_phone':p.text.trim(),'p_note':n.text.trim(),'p_price_kzt':price});if(dialogContext.mounted)Navigator.pop(dialogContext);if(mounted)say(context,'Заказ создан: '+price.toString()+' ₸');}catch(e){if(mounted)sayOwnerError(context,e,action:'Создание заказа');}},child:const Text('Создать'))])));a.dispose();b.dispose();p.dispose();n.dispose();}
void showDriver(Map x){final phone=(x['driver_phone']??'').toString();showModalBottomSheet(context:context,builder:(c)=>Padding(padding:const EdgeInsets.all(18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text((x['driver_name']??'Водитель').toString(),style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),Text('Телефон: '+phone),Text('Авто: '+(x['vehicle_make']??'—').toString()+' '+(x['vehicle_color']??'').toString()),Text('Госномер: '+(x['vehicle_plate']??'—').toString()),Text(x['is_online']==true?'На линии':'Не на линии'),if(phone.isNotEmpty)FilledButton(onPressed:()=>launchUrl(Uri(scheme:'tel',path:phone)),child:const Text('Позвонить'))])));}
@override Widget build(BuildContext c){final on=d.where((x)=>x['is_online']==true&&x['is_blocked']!=true&&x['location_lat']!=null&&x['location_lon']!=null&&x['location_updated_at']!=null&&DateTime.tryParse(x['location_updated_at'].toString())?.isAfter(DateTime.now().toUtc().subtract(const Duration(seconds:90)))==true).toList();final m=on.map((x)=>Marker(point:LatLng((x['location_lat'] as num).toDouble(),(x['location_lon'] as num).toDouble()),child:GestureDetector(onTap:()=>showDriver(x),child:const Icon(Icons.local_taxi,color:Colors.green,size:34)))).toList();return RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(18),children:[head('Обзор','Диспетчерская Шымкента · GPS 5 секунд'),Wrap(spacing:10,runSpacing:10,children:[metric(c,'Выручка за день',cash(s['revenue_today_kzt']),Icons.payments),metric(c,'Комиссия сервиса',cash(s['commission_today_kzt']),Icons.percent),metric(c,'Водителей на линии',s['drivers_online']??0,Icons.local_taxi),metric(c,'Активных заказов',s['active_orders']??0,Icons.route)]),sec('Диспетчерская · Шымкент'),
LayoutBuilder(builder:(context,box){
  final roadMarkers=mapPoints.map((p)=>Marker(point:LatLng((p['latitude'] as num).toDouble(),(p['longitude'] as num).toDouble()),width:36,height:36,child:Icon(pIcon(p['category']),color:pColor(p['category']),size:26))).toList();final map=OwnerMap(layers:[MarkerLayer(markers:[...m,...roadMarkers])]);
  return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    SizedBox(height:box.maxWidth>=900?420:300,child:map),
    const SizedBox(height:12),
    const SmartTrafficPanel(),
    sec('Разделы кабинета'),
    const OwnerQuickTiles(),
  ]);
}),
FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:yellow,foregroundColor:ink),onPressed:newOrder,icon:const Icon(Icons.add),label:const Text('Создать заказ по телефону'))
]));}}

class OwnerQuickTiles extends StatefulWidget{const OwnerQuickTiles({super.key});@override State<OwnerQuickTiles>createState()=>_OwnerQuickTilesState();}
class _OwnerQuickTilesState extends State<OwnerQuickTiles>{
  Map<String,int> counts={};bool loading=true;Timer? timer;
  @override void initState(){super.initState();load();timer=Timer.periodic(const Duration(seconds:10),(_)=>load());}
  @override void dispose(){timer?.cancel();super.dispose();}
  Future<void>load()async{try{
    final r=await Future.wait<dynamic>(<Future<dynamic>>[
      db.rpc('taxi_owner_list_driver_documents'),
      db.from('taxi_map_points').select('id').eq('status','pending'),
      db.rpc('taxi_owner_list_drivers'),
      db.rpc('taxi_owner_list_passengers'),
      db.from('taxi_orders').select('id').inFilter('status',['searching','accepted','driverArriving','inProgress']),
      db.rpc('taxi_owner_list_vehicle_applications'),
    ]);
    if(mounted)setState(()=>counts={
      'docs':(r[0] as List).where((x)=>(x as Map)['verification_status']=='pending').length,
      'points':(r[1] as List).length,'drivers':(r[2] as List).length,
      'passengers':(r[3] as List).length,'orders':(r[4] as List).length,
      'vehicles':(r[5] as List).where((x)=>(x as Map)['status']=='pending').length,
    });
  }catch(_){ }finally{if(mounted)setState(()=>loading=false);}}
  void open(BuildContext c,String title,Widget page)=>Navigator.of(c).push(MaterialPageRoute(builder:(_)=>OwnerSectionScaffold(title:title,child:page)));
  @override Widget build(BuildContext c){
    final items=<({String title,String key,IconData icon,Color color,Widget page})>[
      (title:'Водители',key:'drivers',icon:Icons.local_taxi,color:Colors.blue,page:const DriversPage()),
      (title:'Документы (новые)',key:'docs',icon:Icons.fact_check,color:Colors.deepOrange,page:const DriverDocumentsPage()),
      (title:'Автомобили',key:'vehicles',icon:Icons.directions_car_filled,color:Colors.indigo,page:const VehicleApplicationsPage()),
      (title:'Пассажиры',key:'passengers',icon:Icons.people_alt,color:Colors.teal,page:const PassengersPage()),
      (title:'Заказы',key:'orders',icon:Icons.receipt_long,color:Colors.indigo,page:const OrdersPage()),
      (title:'Тарифы',key:'',icon:Icons.price_change,color:Colors.purple,page:const TariffsPage()),
      (title:'Способы оплаты',key:'',icon:Icons.payments_outlined,color:Colors.green,page:const PaymentMethodsPage()),
      (title:'Конструктор водителя',key:'',icon:Icons.dashboard_customize_rounded,color:Colors.blueGrey,page:const DriverUiBuilderPage()),
      (title:'Межгород',key:'',icon:Icons.route_rounded,color:Colors.deepPurple,page:const IntercityRoutesPage()),
      (title:'Посылки междугород',key:'',icon:Icons.inventory_2_rounded,color:Colors.orange,page:const IntercityParcelAdminPage()),
      (title:'Логистика · плановая доставка',key:'scheduled_logistics',icon:Icons.local_shipping_rounded,color:Colors.teal,page:ScheduledLogisticsAdminPage(pinProvider:()=>SessionPinStore.pin??'')),
      (title:'Метки и камеры',key:'points',icon:Icons.traffic,color:Colors.red,page:const ModerationPage()),
      (title:'Поддержка',key:'',icon:Icons.support_agent,color:Colors.cyan,page:const SupportPage()),
      (title:'Касса и ЧС',key:'',icon:Icons.account_balance_wallet,color:Colors.green,page:const CashSosPage()),
      (title:'Спрос и рассылки',key:'',icon:Icons.campaign,color:Colors.amber,page:const DemandAnnouncementsPage()),
    ];
    return LayoutBuilder(builder:(context,box){
      final columns=(box.maxWidth/165).floor().clamp(2,5).toInt();
      return GridView.builder(shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),
        itemCount:items.length,gridDelegate:SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount:columns,crossAxisSpacing:12,mainAxisSpacing:12,childAspectRatio:1.05),
        itemBuilder:(context,index){final item=items[index];final count=counts[item.key]??0;
          return InkWell(onTap:()=>open(context,item.title,item.page),borderRadius:BorderRadius.circular(20),
            child:Card(child:Stack(children:[
              Positioned.fill(child:Padding(padding:const EdgeInsets.all(14),child:Column(
                crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
                  Container(width:48,height:48,decoration:BoxDecoration(color:item.color.withOpacity(.12),borderRadius:BorderRadius.circular(15)),
                    child:Icon(item.icon,color:item.color,size:28)),
                  Text(item.title,style:const TextStyle(fontWeight:FontWeight.w800,fontSize:14)),
                ]))),
              if(count>0)Positioned(right:8,top:8,child:Container(
                padding:const EdgeInsets.symmetric(horizontal:8,vertical:4),
                decoration:const BoxDecoration(color:Colors.red,shape:BoxShape.circle),
                child:Text(count>99?'99+':count.toString(),style:const TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w900)))),
            ])));
        });
    });
  }
}
class OwnerSectionScaffold extends StatelessWidget{
  const OwnerSectionScaffold({super.key,required this.title,required this.child});
  final String title;final Widget child;
  @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(
    leading:IconButton(icon:const Icon(Icons.arrow_back),tooltip:'Назад',onPressed:()=>Navigator.of(c).maybePop()),
    title:Text(title,style:const TextStyle(fontWeight:FontWeight.w800))),
    body:SafeArea(child:child));
}

class DriversPage extends StatefulWidget{const DriversPage({super.key});@override State<DriversPage>createState()=>_Drivers();}
class _Drivers extends State<DriversPage>{List<Map<String,dynamic>>rows=[];String filter='Все';bool busy=true;RealtimeChannel? channel;@override void initState(){super.initState();load();channel=db.channel('owner-drivers').onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'taxi_drivers',callback:(_)=>load()).subscribe();}@override void dispose(){if(channel!=null)db.removeChannel(channel!);super.dispose();}Future<void>load()async{try{final r=await db.rpc('taxi_owner_list_drivers');if(mounted)setState(()=>rows=(r as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList());}catch(e){if(mounted)reportBackgroundError(context,e,'список водителей');}finally{if(mounted)setState(()=>busy=false);}}
Future<void>setVipPriority(Map d,bool enabled)async{
  final pin=await askOwnerPin(context);if(pin==null)return;
  try{
    await db.rpc('taxi_owner_set_driver_vip',params:{
      'p_pin':pin,'p_driver_id':d['user_id'],'p_enabled':enabled,
    });
    await load();
  }catch(e){if(mounted)sayOwnerError(context,e);}
}
Future<void>docs(Map d)async{final items=d['documents'] as List? ?? [];final photo=(d['driver_photo_url']??'').toString();await showModalBottomSheet<void>(context:context,showDragHandle:true,builder:(c)=>ListView(shrinkWrap:true,padding:const EdgeInsets.all(16),children:[Text('Документы · '+(d['driver_name']??'Водитель').toString(),style:const TextStyle(fontSize:19,fontWeight:FontWeight.bold)),if(photo.isNotEmpty)Image.network(photo,height:180,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Text('Фото недоступно')),if(items.isEmpty)const Text('Документы не приложены'),...items.map((x){final v=x is Map?(x['url']??x['path']??x['name']??jsonEncode(x)).toString():x.toString();return ListTile(title:Text(v),onTap:()=>launchUrl(Uri.tryParse(v)??Uri(),mode:LaunchMode.externalApplication));})]));}
Future<void>balance(Map d,bool add)=>adjust(d,add);
Future<void>block(Map d,bool allowed)async{
  final pin=await askOwnerPin(context);if(pin==null)return;
  final reason=allowed?'Доступ открыт':await askAdminReason(context,title:'Причина закрытия доступа');
  if(!allowed&&reason==null)return;
  try{await db.rpc('taxi_owner_set_access',params:{'p_pin':pin,'p_target_role':'driver','p_target_id':d['user_id'],'p_allowed':allowed,'p_reason':reason??'Решение администрации'});await load();}
  catch(e){if(mounted)sayOwnerError(context,e);}
}
Future<void>deleteDriver(Map d)async{
  if(await confirmOwnerDelete(context,'Удалить профиль водителя? Заказы и финансовая история сохранятся.')!=true)return;
  try{
    await db.rpc('taxi_owner_delete_driver',params:{'p_id':d['user_id']});
    await load();
    if(mounted)say(context,'Профиль водителя удалён');
  }catch(e){if(mounted)sayOwnerError(context,e,action:'Удаление водителя');}
}
Future<void>takeOffline(Map d)async{
  final pin=await askOwnerPin(context);if(pin==null)return;
  try{await db.rpc('taxi_owner_take_driver_offline',params:{'p_pin':pin,'p_driver_id':d['user_id']});await load();}
  catch(e){if(mounted)sayOwnerError(context,e);}
}
Future<void>warnDriver(Map d)async{
  final reason=await askAdminReason(context,title:'Предупреждение водителю');if(reason==null)return;
  final pin=await askOwnerPin(context);if(pin==null)return;
  try{await db.rpc('taxi_owner_send_warning',params:{'p_pin':pin,'p_target_role':'driver','p_target_id':d['user_id'],'p_type':'warning','p_reason':reason});await load();}
  catch(e){if(mounted)sayOwnerError(context,e);}
}
Future<void>adjust(Map d,bool add)async{final a=TextEditingController(),r=TextEditingController(text:'Kaspi / комиссия парка');await showDialog(context:context,builder:(c)=>AlertDialog(title:Text(add?'Пополнить баланс':'Списать'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:a,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Сумма ₸')),TextField(controller:r,decoration:const InputDecoration(labelText:'Основание'))]),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Отмена')),FilledButton(onPressed:()async{final n=int.tryParse(a.text);if(n==null||n<=0)return;try{final freshPin=await askFreshOwnerPin(context);if(freshPin==null)return;await db.rpc('taxi_owner_adjust_driver_balance',params:{'p_driver_id':d['user_id'],'p_amount_kzt':add?n:-n,'p_reason':r.text});if(c.mounted)Navigator.pop(c);await load();}catch(e){sayOwnerError(context,e);}},child:const Text('Подтвердить'))]));a.dispose();r.dispose();}
Future<void>approve(Map d,String status)async{
  final pin=await askOwnerPin(context);if(pin==null)return;
  try{
    if(status=='approved'){
      await db.rpc('taxi_owner_approve_driver_documents',params:{'p_pin':pin,'p_driver_id':d['user_id']});
    }else{
      final reason=await askAdminReason(context,title:'Причина отклонения документов');if(reason==null)return;
      await db.rpc('taxi_owner_reject_driver_documents',params:{'p_pin':pin,'p_driver_id':d['user_id'],'p_reason':reason});
    }
    await load();
  }catch(e){if(mounted)sayOwnerError(context,e);}
}
Widget driverCard(Map d){
  final blocked=d['is_blocked']==true;
  final approved=d['approval_status']=='approved';
  final categories=(d['services'] as List? ?? []).map(service).join(', ');
  return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text((d['driver_name']??'ФИО не заполнено').toString(),style:const TextStyle(fontWeight:FontWeight.bold)),
    Text('Телефон: '+(d['driver_phone']??'—').toString()),
    Text('Авто: '+(d['vehicle_make']??'—').toString()+' · '+(d['vehicle_color']??'').toString()+' · '+(d['vehicle_plate']??'—').toString()+' · '+(d['vehicle_year']??'год не указан').toString()),
    Text('Категория: '+vehicleCategoryLabel(d['vehicle_category'])),
    Text('Разрешённые тарифы: '+((d['allowed_tariffs'] as List? ?? []).join(', '))),
    Text('Категории услуг: '+categories),
    Text('Баланс: '+cash(d['balance_kzt'])+' · Приоритет: ${d['priority_score']??0} · Отмен сегодня: ${d['cancels_today']??0}'),
    SwitchListTile(
      contentPadding:EdgeInsets.zero,
      title:const Text('VIP-приоритет · 1-я очередь заказов',style:TextStyle(fontWeight:FontWeight.w900,color:Color(0xFF9A6500))),
      subtitle:const Text('Эксклюзивное предложение на 10 секунд'),
      activeColor:Colors.amber.shade800,
      value:d['vip_priority']==true,
      onChanged:(value)=>setVipPriority(d,value),
    ),
    Wrap(children:[
      if(!approved) TextButton(onPressed:()=>approve(d,'approved'),child:const Text('Одобрить')),
      if(d['approval_status']=='pending') TextButton(onPressed:()=>approve(d,'rejected'),child:const Text('Отклонить')),
      TextButton(onPressed:()=>docs(d),child:const Text('Фото / документы')),
      TextButton(onPressed:()=>adjust(d,true),child:const Text('+ Пополнить баланс')),
      TextButton(onPressed:()=>adjust(d,false),child:const Text('− Списать')),
    ]),
    Text(blocked?'Заблокирован':'Допущен к заказам'),
    Wrap(spacing:4,children:[
      TextButton(onPressed:()=>warnDriver(d),child:const Text('Предупреждение 🟨')),
      TextButton(onPressed:()=>block(d,false),child:const Text('Закрыть доступ')),
      TextButton(onPressed:()=>block(d,true),child:const Text('Открыть доступ')),
      TextButton(onPressed:()=>takeOffline(d),child:const Text('Снять с линии')),
      TextButton.icon(onPressed:()=>deleteDriver(d),icon:const Icon(Icons.delete_outline,color:Colors.red),label:const Text('Удалить профиль')),
    ]),
  ])));
}
@override Widget build(BuildContext c){final l=rows.where((x)=>filter=='Все'||(filter=='На проверке'&&x['approval_status']=='pending')||(filter=='Активные'&&x['approval_status']=='approved')||(filter=='Заблокированные'&&x['is_blocked']==true)).toList();return RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(18),children:[head('Водители','Модерация, баланс, категории и блокировка'),Wrap(children:['Все','На проверке','Активные','Заблокированные'].map((x)=>ChoiceChip(label:Text(x),selected:filter==x,onSelected:(_)=>setState(()=>filter=x))).toList()),if(busy)const LinearProgressIndicator(),...l.map(driverCard)]));}}

String ownerOrderStatus(Object? raw)=>switch(raw?.toString()){
  'inProgress' || 'in_progress'=>'В пути',
  'completed'=>'Завершён',
  'cancelled'=>'Отменён',
  'searching' || 'new'=>'Поиск машины',
  'accepted'=>'Водитель найден',
  'driverArriving'=>'Водитель едет',
  'arrived'=>'Водитель на месте',
  _=>(raw??'—').toString(),
};
class OrdersPage extends StatefulWidget{const OrdersPage({super.key});@override State<OrdersPage>createState()=>_Orders();}
class _Orders extends State<OrdersPage>{List<Map<String,dynamic>>orders=[],drivers=[];String filter='Активные';bool busy=true;RealtimeChannel?channel;@override void initState(){super.initState();load();channel=db.channel('owner-orders-live').onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'taxi_orders',callback:(_)=>load()).onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'taxi_drivers',callback:(_)=>load()).subscribe();}@override void dispose(){if(channel!=null)db.removeChannel(channel!);super.dispose();}
Future<void>load()async{try{final orderResult=await db.from('taxi_orders').select().order('created_at',ascending:false).limit(200);final driverResult=await db.rpc('taxi_owner_list_drivers');if(mounted){setState((){orders=List<Map<String,dynamic>>.from(orderResult as List);drivers=(driverResult as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();});}}catch(e){if(mounted)reportBackgroundError(context,e,'фоновое обновление');}finally{if(mounted)setState(()=>busy=false);}}
Future<void>cancel(Map o)async{try{await db.rpc('taxi_owner_cancel_order',params:{'p_order_id':o['id']});await load();}catch(e){sayOwnerError(context,e);}}
Future<void>deleteOrder(Map o)async{if(await confirmOwnerDelete(context,'Удалить заказ?')!=true)return;try{await db.rpc('taxi_owner_delete_order',params:{'p_id':o['id']});await load();}catch(e){sayOwnerError(context,e);}}
Future<void>markUnpaidAndBlacklist(Map o)async{
  final reason=await askAdminReason(context,title:'Неоплаченный заказ · причина ЧС');if(reason==null)return;
  final pin=await askOwnerPin(context);if(pin==null)return;
  try{await db.rpc('taxi_owner_mark_order_unpaid_and_blacklist',params:{'p_pin':pin,'p_order_id':o['id'],'p_reason':reason});await load();}
  catch(e){if(mounted)sayOwnerError(context,e);}
}
Future<void>assign(Map o)async{final free=drivers.where((d)=>d['approval_status']=='approved'&&d['is_online']==true&&d['is_blocked']!=true&&(d['services'] as List? ?? []).contains(o['service'])&&!orders.any((x)=>x['driver_id']==d['user_id']&&['accepted','driverArriving','inProgress'].contains(x['status']))).toList();if(free.isEmpty){say(context,'Свободных водителей нет');return;}String selected=free.first['user_id'].toString();await showDialog<void>(context:context,builder:(c)=>StatefulBuilder(builder:(c,ss)=>AlertDialog(title:const Text('Назначить водителя'),content:DropdownButtonFormField<String>(value:selected,items:free.map((d)=>DropdownMenuItem(value:d['user_id'].toString(),child:Text((d['driver_name']??'Водитель').toString()+' · '+(d['vehicle_plate']??'—').toString()))).toList(),onChanged:(v)=>ss(()=>selected=v??selected)),actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Отмена')),FilledButton(onPressed:()async{try{await db.rpc('taxi_owner_assign_driver',params:{'p_order_id':o['id'],'p_driver_id':selected});if(c.mounted)Navigator.pop(c);await load();}catch(e){sayOwnerError(context,e);}},child:const Text('Назначить'))])));}
bool isIntercityOrder(Map o)=>
    o['service']=='intercity'||o['is_intercity']==true||o['tariff']=='intercity';
String intercityDeparture(Map o){
  final raw=o['scheduled_at'];
  if(raw==null||raw.toString().trim().isEmpty)return 'Ближайшее';
  final parsed=DateTime.tryParse(raw.toString());
  if(parsed==null)return raw.toString();
  final local=parsed.toLocal();
  String two(int n)=>n.toString().padLeft(2,'0');
  return '${two(local.day)}.${two(local.month)}.${local.year} · ${two(local.hour)}:${two(local.minute)}';
}
Widget orderCard(Map o){
  final pickup=o['pickup'] is Map?Map<String,dynamic>.from(o['pickup'] as Map):<String,dynamic>{};
  final destination=o['destination'] is Map?Map<String,dynamic>.from(o['destination'] as Map):<String,dynamic>{};
  Map<String,dynamic>? assignedDriver;
  for(final d in drivers){if(d['user_id'].toString()==(o['driver_id']??'').toString())assignedDriver=d;}
  final driverName=assignedDriver==null?'не назначен':(assignedDriver['driver_name']??'Водитель').toString();
  final driverPhone=(assignedDriver?['driver_phone']??assignedDriver?['phone']??'—').toString();
  final active=['searching','accepted','driverArriving','arrived','inProgress'].contains(o['status']);
  if(isIntercityOrder(o)){
    final isParcel=o['booking_mode']=='parcel';
    final mode=isParcel?'Посылка':o['booking_mode']=='salon'?'Весь салон':'По местам • ${(o['seats_count']??1).toString()} чел.';
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(isParcel?'МЕЖГОРОД · ПОСЫЛКА':'МЕЖГОРОД · ${ownerOrderStatus(o['status'])}',style:const TextStyle(fontWeight:FontWeight.w900,fontSize:15)),
      Text('Пассажир: ${(o['passenger_name']??'Не указано').toString()} · ${(o['passenger_phone']??'—').toString()}'),
      Text('Водитель: $driverName · $driverPhone'),
      Text('Точка А: ${(pickup['address']??o['from_address']??'—').toString()}'),
      Text('Точка Б: ${(destination['address']??o['to_address']??'—').toString()}'),
      Text('Формат: $mode'),
      if(isParcel&&(o['note']??'').toString().trim().isNotEmpty) Text('Данные посылки: ${o['note']}'),
      if(!isParcel) Text('Выезд: ${intercityDeparture(o)}'),
      Text('Стоимость: ${cash(o['price_kzt'])}'),
      if(o['owner_unpaid_marked_at']!=null&&o['payment_status']!='paid') const Text('ДОЛГ: ПАССАЖИР НЕ ОПЛАТИЛ',style:TextStyle(fontWeight:FontWeight.w900,color:Colors.red)),
      if(o['status']=='searching'&&o['driver_id']==null) TextButton(onPressed:()=>assign(o),child:const Text('Назначить водителя')),
      if(active) TextButton(onPressed:()=>cancel(o),child:const Text('Отменить заказ')),
      if(o['status']=='completed'||o['status']=='cancelled') TextButton(onPressed:()=>deleteOrder(o),child:const Text('Удалить заказ')),
    ])));
  }
  return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(service(o['service'])+' · '+ownerOrderStatus(o['status'])+' · '+cash(o['price_kzt']),style:const TextStyle(fontWeight:FontWeight.bold)),
    Text((pickup['address']??'Откуда').toString()+' → '+(destination['address']??'Куда').toString()),
    Text('Телефон: '+(o['passenger_phone']??'—').toString()),
    Text('Водитель: '+driverName),
    if(o['owner_unpaid_marked_at']!=null&&o['payment_status']!='paid') const Text('ДОЛГ: ПАССАЖИР НЕ ОПЛАТИЛ',
      style:TextStyle(fontWeight:FontWeight.w900,color:Colors.red)),
    if(o['status']=='completed'&&o['payment_status']!='paid'&&o['owner_unpaid_marked_at']==null) TextButton(
      onPressed:()=>markUnpaidAndBlacklist(o),
      child:const Text('Пассажир не оплатил (В ЧС)'),
    ),
    if(o['status']=='searching'&&o['driver_id']==null) TextButton(onPressed:()=>assign(o),child:const Text('Назначить водителя')),
    if(active) TextButton(onPressed:()=>cancel(o),child:const Text('Отменить заказ')),
    if(o['status']=='completed'||o['status']=='cancelled') TextButton(onPressed:()=>deleteOrder(o),child:const Text('Удалить заказ')),
  ])));
}
@override Widget build(BuildContext c){
  final l=orders.where((o)=>filter=='Межгород'?isIntercityOrder(o):
    !isIntercityOrder(o)&&(filter=='Активные'?['searching','accepted','driverArriving','arrived','inProgress'].contains(o['status']):
    filter=='Завершённые'?o['status']=='completed':o['status']=='cancelled')).toList();
  return RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(18),children:[
    head('Заказы','Активные, завершённые, отменённые и межгород'),
    Wrap(spacing:6,runSpacing:6,children:['Активные','Завершённые','Отменённые','Межгород'].map((x)=>ChoiceChip(label:Text(x),selected:filter==x,onSelected:(_)=>setState(()=>filter=x))).toList()),
    if(busy)const LinearProgressIndicator(),...l.map(orderCard)
  ]));
}}

class VehicleApplicationsPage extends StatefulWidget {
  const VehicleApplicationsPage({super.key});
  @override State<VehicleApplicationsPage> createState()=>_VehicleApplicationsPageState();
}

class _VehicleApplicationsPageState extends State<VehicleApplicationsPage> {
  List<Map<String,dynamic>> rows=[];
  List<Map<String,dynamic>> drivers=[];
  bool loading=true;
  String filter='На проверке';

  @override void initState(){super.initState();load();}
  Future<void> load() async {
    try {
      final result=await Future.wait<dynamic>([
        db.rpc('taxi_owner_list_vehicle_applications'),
        db.rpc('taxi_owner_list_drivers'),
      ]);
      if(mounted)setState((){
        rows=(result[0] as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
        drivers=(result[1] as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
      });
    } catch(e) {
      if(mounted)sayOwnerError(context,e,action:'Заявки автомобилей');
    } finally {if(mounted)setState(()=>loading=false);}
  }

  Future<String> signedPhoto(String path) =>
      db.storage.from('driver-docs').createSignedUrl(path,3600);

  Widget photo(String label,String path) {
    if(path.isEmpty)return const SizedBox.shrink();
    return FutureBuilder<String>(
      future:signedPhoto(path),
      builder:(context,snapshot)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(label,style:const TextStyle(fontWeight:FontWeight.w700)),
        const SizedBox(height:6),
        if(snapshot.hasError)const Text('Фото не удалось открыть')
        else if(!snapshot.hasData)const SizedBox(height:80,child:Center(child:CircularProgressIndicator()))
        else ClipRRect(borderRadius:BorderRadius.circular(12),child:Image.network(snapshot.data!,height:170,width:double.infinity,fit:BoxFit.contain,
          errorBuilder:(_,__,___)=>const SizedBox(height:70,child:Center(child:Text('Фото недоступно'))))),
        const SizedBox(height:12),
      ]),
    );
  }

  Future<void> reject(Map<String,dynamic> app) async {
    final pin=await askOwnerPin(context);if(pin==null)return;
    final reason=await askAdminReason(context,title:'Причина отклонения автомобиля');
    if(reason==null)return;
    try {
      await db.rpc('taxi_owner_reject_vehicle_application',params:{
        'p_application_id':app['id'],'p_reason':reason,
      });
      await load();
      if(mounted)say(context,'Заявка отклонена. Действующий автомобиль не изменён.');
    } catch(e) {if(mounted)sayOwnerError(context,e,action:'Отклонение автомобиля');}
  }

  Future<void> approve(Map<String,dynamic> app) async {
    final pin=await askOwnerPin(context);if(pin==null)return;
    final year=(app['vehicle_year'] as num?)?.toInt()??0;
    List<Map<String,dynamic>> tariffs=[];
    try {
      final result=await db.from('taxi_service_tariffs')
        .select('id,title,service,min_vehicle_year,is_enabled')
        .eq('is_enabled',true).lte('min_vehicle_year',year).order('sort_order');
      tariffs=(result as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
    } catch(e) {if(mounted)sayOwnerError(context,e,action:'Загрузка тарифов');return;}

    String category=(app['vehicle_category']??'passenger').toString();
    bool eligibleForCategory(Map<String,dynamic> tariff,String vehicleCategory) {
      final id=(tariff['id']??'').toString();
      return switch(vehicleCategory) {
        'tow_truck' => id=='tow_truck',
        'moped' => id=='moped_courier'||id=='delivery',
        'cargo' => id=='freight'||id=='delivery',
        'minivan' => id=='minivan'||id=='delivery'||id=='intercity',
        _ => id=='econom'||id=='comfort'||id=='comfort_plus'||id=='sober_driver'||id=='delivery'||id=='intercity',
      };
    }
    final selected=<String>{
      ...tariffs.where((t)=>eligibleForCategory(t,category)).map((t)=>(t['id']??'').toString()),
    };
    final confirmed=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(
      builder:(dialogContext,setDialogState)=>AlertDialog(
        title:const Text('Одобрение автомобиля'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('${app['vehicle_make']} · ${app['vehicle_year']} г. · ${app['vehicle_plate']}'),
          const SizedBox(height:12),
          DropdownButtonFormField<String>(
            value:category,
            decoration:const InputDecoration(labelText:'Категория'),
            items:const [
              DropdownMenuItem(value:'passenger',child:Text('Легковой автомобиль')),
              DropdownMenuItem(value:'minivan',child:Text('Минивэн')),
              DropdownMenuItem(value:'cargo',child:Text('Грузовой автомобиль')),
              DropdownMenuItem(value:'moped',child:Text('Мопед / мотокурьер')),
              DropdownMenuItem(value:'tow_truck',child:Text('Эвакуатор')),
            ],
            onChanged:(value)=>setDialogState((){
              category=value??'passenger';
              selected
                ..clear()
                ..addAll(tariffs.where((t)=>eligibleForCategory(t,category))
                  .map((t)=>(t['id']??'').toString()));
            }),
          ),
          const SizedBox(height:12),
          const Text('Разрешённые тарифы',style:TextStyle(fontWeight:FontWeight.w800)),
          if(tariffs.isEmpty)const Padding(padding:EdgeInsets.all(8),child:Text('Нет включённых тарифов, подходящих по году выпуска.')),
          ...tariffs.where((t)=>eligibleForCategory(t,category)).map((t){
            final id=(t['id']??'').toString();
            return CheckboxListTile(
              dense:true,contentPadding:EdgeInsets.zero,
              title:Text((t['title']??id).toString()),
              subtitle:Text('Минимальный год: ${t['min_vehicle_year']}'),
              value:selected.contains(id),
              onChanged:(checked)=>setDialogState((){
                if(checked==true)selected.add(id);else selected.remove(id);
              }),
            );
          }),
          if(category=='tow_truck'&&!tariffs.any((t)=>t['id']=='tow_truck'))
            const Text('Тариф эвакуатора выключен. Сначала включите его в разделе «Тарифы».',style:TextStyle(color:Colors.red)),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:const Text('Отмена')),
          FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(dialogContext,true),child:const Text('Одобрить')),
        ],
      ),
    ));
    if(confirmed!=true)return;
    try {
      await db.rpc('taxi_owner_approve_vehicle_application',params:{
        'p_application_id':app['id'],
        'p_vehicle_category':category,
        'p_allowed_tariffs':selected.toList(),
      });
      await load();
      if(mounted)say(context,'Автомобиль одобрен. Назначенные тарифы закреплены за водителем.');
    } catch(e) {if(mounted)sayOwnerError(context,e,action:'Одобрение автомобиля');}
  }

  Future<void> changeTariffs(Map<String,dynamic> driver) async {
    final pin=await askOwnerPin(context);if(pin==null)return;
    final year=(driver['vehicle_year'] as num?)?.toInt()??0;
    if(year<1900) {
      if(mounted)say(context,'Год автомобиля не указан. Водитель должен отправить новую заявку с документами.');
      return;
    }
    List<Map<String,dynamic>> tariffs=[];
    try {
      final result=await db.from('taxi_service_tariffs')
        .select('id,title,min_vehicle_year,is_enabled')
        .eq('is_enabled',true).lte('min_vehicle_year',year).order('sort_order');
      tariffs=(result as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
    } catch(e) {if(mounted)sayOwnerError(context,e,action:'Загрузка тарифов');return;}
    var category=(driver['vehicle_category']??'passenger').toString();
    final current=driver['allowed_tariffs'] is List
      ? (driver['allowed_tariffs'] as List).map((x)=>x.toString()).toSet()
      : <String>{};
    final selected=<String>{...current.where((id)=>tariffs.any((t)=>t['id']==id))};
    final confirmed=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(
      builder:(dialogContext,setDialogState)=>AlertDialog(
        title:const Text('Допуск автомобиля к тарифам'),
        content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text('${driver['vehicle_make']??'Автомобиль'} · ${driver['vehicle_year']} г.'),
          DropdownButtonFormField<String>(
            value:category,
            decoration:const InputDecoration(labelText:'Категория'),
            items:const [
              DropdownMenuItem(value:'passenger',child:Text('Легковой автомобиль')),
              DropdownMenuItem(value:'minivan',child:Text('Минивэн')),
              DropdownMenuItem(value:'cargo',child:Text('Грузовой автомобиль')),
              DropdownMenuItem(value:'moped',child:Text('Мопед / мотокурьер')),
              DropdownMenuItem(value:'tow_truck',child:Text('Эвакуатор')),
            ],
            onChanged:(value)=>setDialogState((){
              category=value??'passenger';
              selected.clear();
              final preferred=switch(category) {
                'tow_truck'=>'tow_truck',
                'cargo'=>'freight',
                'moped'=>'moped_courier',
                'minivan'=>'minivan',
                _=>'econom',
              };
              if(tariffs.any((t)=>t['id']==preferred))selected.add(preferred);
            }),
          ),
          const SizedBox(height:10),
          ...tariffs.where((t){
            final id=(t['id']??'').toString();
            return switch(category) {
              'tow_truck' => id=='tow_truck',
              'moped' => id=='moped_courier'||id=='delivery',
              'cargo' => id=='freight'||id=='delivery',
              'minivan' => id=='minivan'||id=='delivery'||id=='intercity',
              _ => id=='econom'||id=='comfort'||id=='comfort_plus'||id=='sober_driver'||id=='delivery'||id=='intercity',
            };
          }).map((t){
            final id=(t['id']??'').toString();
            return CheckboxListTile(
              dense:true,contentPadding:EdgeInsets.zero,
              title:Text((t['title']??id).toString()),
              subtitle:Text('Минимальный год: ${t['min_vehicle_year']}'),
              value:selected.contains(id),
              onChanged:(checked)=>setDialogState((){
                if(checked==true)selected.add(id);else selected.remove(id);
              }),
            );
          }),
          if(tariffs.isEmpty)const Text('Нет включённых тарифов для этого года выпуска.'),
        ])),
        actions:[
          TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:const Text('Отмена')),
          FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(dialogContext,true),child:const Text('Сохранить допуск')),
        ],
      ),
    ));
    if(confirmed!=true)return;
    try {
      await db.rpc('taxi_owner_set_driver_tariffs',params:{
        'p_driver_id':driver['user_id'],
        'p_vehicle_category':category,
        'p_allowed_tariffs':selected.toList(),
      });
      await load();
      if(mounted)say(context,'Допуск обновлён. Водитель должен повторно выйти на линию.');
    } catch(e) {if(mounted)sayOwnerError(context,e,action:'Изменение допуска автомобиля');}
  }

  Widget currentVehicleCard(Map<String,dynamic> driver) {
    final make=(driver['vehicle_make']??'').toString();
    final year=(driver['vehicle_year'] as num?)?.toInt();
    final tariffs=driver['allowed_tariffs'] is List
      ? (driver['allowed_tariffs'] as List).join(', ')
      : 'не назначены';
    final approved=driver['approval_status']=='approved'&&driver['verification_status']=='approved'&&driver['is_blocked']!=true;
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[
          Expanded(child:Text((driver['driver_name']??'Водитель').toString(),style:const TextStyle(fontSize:16,fontWeight:FontWeight.w800))),
          Chip(label:Text(approved?'Допущен':'Не допущен')),
        ]),
        Text((driver['driver_phone']??'Телефон не указан').toString()),
        Text(make.isEmpty?'Автомобиль не зарегистрирован':'$make · ${driver['vehicle_color']??''} · ${driver['vehicle_plate']??'—'}'),
        Text('Год: ${year??'не указан'} · Категория: ${vehicleCategoryLabel(driver['vehicle_category'])}'),
        Text('Разрешённые тарифы: $tariffs'),
        Text('Статус: ${driver['is_online']==true?'На линии':'Не на линии'} · ${driver['is_blocked']==true?'Заблокирован':'Не заблокирован'}'),
        if(year==null)const Padding(padding:EdgeInsets.only(top:6),child:Text('Нет года выпуска. Требуется заявка с документами; выход на линию закрыт.',style:TextStyle(color:Colors.red))),
        Align(alignment:Alignment.centerRight,child:TextButton.icon(
          onPressed:year==null?null:()=>changeTariffs(driver),
          icon:const Icon(Icons.tune),label:const Text('Настроить тарифы'),
        )),
      ],
    )));
  }

  Widget applicationCard(Map<String,dynamic> app) {
    final pending=app['status']=='pending';
    final current='${app['current_vehicle_make']??'—'} ${app['current_vehicle_year']??''} · ${app['current_vehicle_plate']??'—'}';
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[
          Expanded(child:Text((app['driver_name']??'Водитель').toString(),style:const TextStyle(fontSize:17,fontWeight:FontWeight.w900))),
          Chip(label:Text(pending?'На проверке':app['status']=='approved'?'Одобрено':'Отклонено')),
        ]),
        Text((app['driver_phone']??'Телефон не указан').toString()),
        const Divider(height:20),
        Text('Заявленный автомобиль',style:const TextStyle(fontWeight:FontWeight.w800)),
        Text('${app['vehicle_make']} · ${app['vehicle_color']} · ${app['vehicle_plate']}'),
        Text('Год: ${app['vehicle_year']} · Категория: ${vehicleCategoryLabel(app['vehicle_category'])}'),
        if((app['current_vehicle_make']??'').toString().isNotEmpty)
          Padding(padding:const EdgeInsets.only(top:6),child:Text('Сейчас активен: $current',style:const TextStyle(color:muted))),
        if((app['rejection_reason']??'').toString().isNotEmpty)
          Padding(padding:const EdgeInsets.only(top:6),child:Text('Причина: ${app['rejection_reason']}',style:const TextStyle(color:Colors.red))),
        const SizedBox(height:12),
        photo('Водительское удостоверение',(app['driver_license_front_url']??'').toString()),
        photo('Техпаспорт автомобиля',(app['car_reg_front_url']??'').toString()),
        photo('Автомобиль с госномером',(app['car_photo_url']??'').toString()),
        if(pending)Wrap(spacing:8,children:[
          FilledButton.icon(onPressed:()=>approve(app),icon:const Icon(Icons.check),label:const Text('Одобрить')),
          OutlinedButton.icon(onPressed:()=>reject(app),icon:const Icon(Icons.close),label:const Text('Отклонить')),
        ]),
      ],
    )));
  }

  @override Widget build(BuildContext context) {
    final visible=rows.where((x)=>filter=='Все заявки'||(filter=='На проверке'&&x['status']=='pending')||(filter=='Одобрено'&&x['status']=='approved')||(filter=='Отклонено'&&x['status']=='rejected')).toList();
    return RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
      head('Контроль автомобилей','Заявки на замену, действующие автомобили и допуск к тарифам.'),
      Wrap(spacing:6,children:['На проверке','Текущие авто','Все заявки','Одобрено','Отклонено'].map((x)=>ChoiceChip(
        label:Text('$x${x=='На проверке'?' · ${rows.where((r)=>r['status']=='pending').length}':''}'),
        selected:filter==x,onSelected:(_)=>setState(()=>filter=x))).toList()),
      if(loading)const LinearProgressIndicator(),
      if(filter=='Текущие авто')...drivers.map(currentVehicleCard),
      if(filter!='Текущие авто'&&visible.isEmpty&&!loading)
        const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('Заявок в этом разделе нет.'))),
      if(filter!='Текущие авто')...visible.map(applicationCard),
    ]));
  }
}

class PaymentMethodsPage extends StatefulWidget{
  const PaymentMethodsPage({super.key});
  @override State<PaymentMethodsPage> createState()=>_PaymentMethodsPageState();
}
class _PaymentMethodsPageState extends State<PaymentMethodsPage>{
  bool cashEnabled=true,cardEnabled=true,transferEnabled=true,busy=true,saving=false;
  @override void initState(){super.initState();load();}
  Future<void> load() async {
    try{
      final row=await db.from('taxi_payment_config').select().eq('config_id',true).maybeSingle();
      if(row!=null&&mounted)setState((){
        cashEnabled=row['cash_enabled']==true;
        cardEnabled=row['card_enabled']==true;
        transferEnabled=row['transfer_enabled']==true;
      });
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Загрузка способов оплаты');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void> save() async {
    final pin=await askOwnerPin(context);if(pin==null)return;
    setState(()=>saving=true);
    try{
      final verified=await db.rpc('taxi_owner_verify_pin',params:{'p_pin':pin});
      if(verified!=true){if(mounted)say(context,'Неверный PIN');return;}
      await db.from('taxi_payment_config').update({
        'cash_enabled':cashEnabled,
        'card_enabled':cardEnabled,
        'transfer_enabled':transferEnabled,
        'updated_at':DateTime.now().toUtc().toIso8601String(),
      }).eq('config_id',true);
      if(mounted)say(context,'Способы оплаты сохранены');
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Сохранение способов оплаты');}
    finally{if(mounted)setState(()=>saving=false);}
  }
  @override Widget build(BuildContext context)=>ListView(padding:const EdgeInsets.all(16),children:[
    head('Способы оплаты','В пассажирском приложении отображаются только включённые варианты'),
    if(busy)const LinearProgressIndicator(),
    SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Наличные'),subtitle:const Text('Оплата водителю наличными'),value:cashEnabled,onChanged:busy||saving?null:(v)=>setState(()=>cashEnabled=v)),
    SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Карта'),subtitle:const Text('Оплата картой напрямую водителю'),value:cardEnabled,onChanged:busy||saving?null:(v)=>setState(()=>cardEnabled=v)),
    SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Перевод'),subtitle:const Text('Перевод на карту или счёт любого банка'),value:transferEnabled,onChanged:busy||saving?null:(v)=>setState(()=>transferEnabled=v)),
    const SizedBox(height:12),
    FilledButton.icon(onPressed:busy||saving?null:save,icon:const Icon(Icons.save),label:Text(saving?'Сохранение…':'Сохранить через PIN')),
  ]);
}

class TariffsPage extends StatefulWidget{const TariffsPage({super.key});@override State<TariffsPage>createState()=>_Tariffs();}
class _Tariffs extends State<TariffsPage>{
  final pin=TextEditingController();
  final f={for(final k in ['commission_percent','economy_pickup_kzt','economy_per_km_kzt','economy_min_kzt','comfort_multiplier','comfort_min_kzt','comfort_plus_multiplier','comfort_plus_min_kzt','minimum_driver_balance_kzt'])k:TextEditingController()};
  final Map<String,Map<String,TextEditingController>> editors={};
  bool open=false,busy=false;
  String initialCommission='';
  List<Map<String,dynamic>> tariffRows=[];
  List<Map<String,dynamic>> driverRows=[];
  Timer? driverCountTimer;
  final clientMinVersion=TextEditingController(text:'1.0.0');
  final clientUpdateUrl=TextEditingController();
  final driverMinVersion=TextEditingController(text:'1.0.0');
  final driverUpdateUrl=TextEditingController();
  bool clientForceUpdate=false,driverForceUpdate=false;
  final trafficRed=TextEditingController(text:'12');
  final trafficYellow=TextEditingController(text:'25');
  final trafficTtl=TextEditingController(text:'15');
  bool trafficAutoEnabled=true;
  @override void initState(){
    super.initState();
    driverCountTimer=Timer.periodic(const Duration(seconds:20),(_){if(open)loadDriverCounts();});
    final cached=SessionPinStore.pin;
    if(cached!=null&&cached.isNotEmpty){pin.text=cached;open=true;WidgetsBinding.instance.addPostFrameCallback((_)=>verify());}
  }
  @override void dispose(){driverCountTimer?.cancel();clientMinVersion.dispose();clientUpdateUrl.dispose();driverMinVersion.dispose();driverUpdateUrl.dispose();trafficRed.dispose();trafficYellow.dispose();trafficTtl.dispose();pin.dispose();for(final x in f.values)x.dispose();for(final row in editors.values){for(final c in row.values){c.dispose();}}super.dispose();}
  Future<void>verify()async{
    final currentPin=SessionPinStore.pin??pin.text.trim();if(currentPin.isEmpty)return;
    setState(()=>busy=true);
    try{final ok=await db.rpc('taxi_owner_verify_pin',params:{'p_pin':currentPin});
      if(ok==true){
        SessionPinStore.pin=currentPin;pin.text=currentPin;
        final settings=await db.rpc('taxi_owner_get_settings') as Map;
        for(final k in f.keys){f[k]!.text=settings[k].toString();}
        initialCommission=(settings['commission_percent']??'').toString();
        await loadTariffs();await loadDriverCounts();await loadExtendedSettings();
        if(mounted)setState(()=>open=true);
      }else{if(mounted){setState(()=>open=false);say(context,'Неверный PIN');}}
    }catch(e){if(mounted)sayOwnerError(context,e);}finally{if(mounted)setState(()=>busy=false);}
  }
  Future<void>loadTariffs()async{
    final r=await db.from('taxi_service_tariffs').select().order('sort_order');
    tariffRows=List<Map<String,dynamic>>.from(r as List);
    for(final row in tariffRows){
      final id=row['id'].toString();
      final old=editors[id];
      if(old==null){editors[id]={
        'base':TextEditingController(text:row['base_price_kzt'].toString()),
        'km':TextEditingController(text:row['per_km_kzt'].toString()),
        'min':TextEditingController(text:row['minimum_price_kzt'].toString()),
      };}
      else{old['base']!.text=row['base_price_kzt'].toString();old['km']!.text=row['per_km_kzt'].toString();old['min']!.text=row['minimum_price_kzt'].toString();}
    }
  }
  Future<void>loadDriverCounts()async{
    try{
      try{
        final result=await db.from('taxi_drivers').select('user_id,active_tariffs,is_online,approval_status,is_blocked');
        driverRows=(result as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
      }catch(_){
        final result=await db.rpc('taxi_owner_list_drivers');
        driverRows=(result as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
      }
      if(mounted)setState((){});
    }catch(e){if(mounted)reportBackgroundError(context,e,'счётчики водителей');}
  }
  static const tariffCodes=<String,String>{
    'Эконом':'econom','Комфорт':'comfort','Комфорт+':'comfort_plus','Минивэн':'minivan',
    'Трезвый водитель':'sober_driver','Курьер (Мопед)':'moped_courier','Доставка':'delivery',
    'Грузовой':'freight','Межгород':'intercity','Эвакуатор':'tow_truck','Шиномонтаж':'mobile_tire',
  };
  int tariffDriverCount(String title,{required bool onlineOnly}){
    final code=tariffCodes[title];
    return driverRows.where((driver){
      final approved=driver['approval_status']=='approved'&&driver['is_blocked']!=true;
      final active=(driver['active_tariffs'] is List)
          ? (driver['active_tariffs'] as List).contains(code)
          : (driver['services'] is List && (driver['services'] as List).any((x)=>x.toString()==title||x.toString()==code));
      return approved&&active&&(!onlineOnly||driver['is_online']==true);
    }).length;
  }
  Future<void>loadExtendedSettings()async{
    try{
      final raw=await db.rpc('taxi_public_app_settings');
      final s=Map<String,dynamic>.from(raw as Map);
      clientMinVersion.text=(s['client_min_version']??'1.0.0').toString();
      clientUpdateUrl.text=(s['client_update_url']??'').toString();
      clientForceUpdate=s['client_force_update']==true;
      driverMinVersion.text=(s['driver_min_version']??'1.0.0').toString();
      driverUpdateUrl.text=(s['driver_update_url']??'').toString();
      driverForceUpdate=s['driver_force_update']==true;
      trafficAutoEnabled=s['traffic_auto_enabled']!=false;
      trafficRed.text=(s['traffic_red_speed_kmh']??12).toString();
      trafficYellow.text=(s['traffic_yellow_speed_kmh']??25).toString();
      trafficTtl.text=(s['traffic_ttl_minutes']??15).toString();
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Загрузка настроек приложений');}
  }
  Future<void>saveExtendedSettings()async{
    final ownerPin=await askOwnerPin(context);if(ownerPin==null)return;
    try{
      final latest=Map<String,dynamic>.from(await db.rpc('taxi_public_app_settings') as Map);
      await db.rpc('taxi_owner_save_app_settings',params:{
        'p_pin':ownerPin,'p_client_min_version':clientMinVersion.text.trim(),
        'p_client_update_url':clientUpdateUrl.text.trim(),'p_client_force_update':clientForceUpdate,
        'p_driver_min_version':driverMinVersion.text.trim(),'p_driver_update_url':driverUpdateUrl.text.trim(),
        'p_driver_force_update':driverForceUpdate,'p_traffic_auto_enabled':latest['traffic_auto_enabled']!=false,
        'p_traffic_red_speed_kmh':latest['traffic_red_speed_kmh']??12,
        'p_traffic_yellow_speed_kmh':latest['traffic_yellow_speed_kmh']??25,
        'p_traffic_ttl_minutes':latest['traffic_ttl_minutes']??15,
      });
      if(mounted)say(context,'Версии приложений сохранены');
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Сохранение настроек приложений');}
  }
  Future<void>showDownloadQr()async{
    await loadExtendedSettings();
    if(!mounted)return;
    final passenger=clientUpdateUrl.text.trim().isNotEmpty
        ?clientUpdateUrl.text.trim():'https://baketolegenov074-sys.github.io/Bake/';
    final driver=driverUpdateUrl.text.trim().isNotEmpty
        ?driverUpdateUrl.text.trim():'https://github.com/baketolegenov074-sys/Bake-Taxi/releases/latest/download/DriverTaxi.apk';
    await showDialog<void>(context:context,builder:(dialog)=>AlertDialog(
      title:const Text('QR-коды для скачивания'),
      content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Text('Пассажиры',style:TextStyle(fontWeight:FontWeight.w800)),
        QrImageView(data:passenger,size:190,backgroundColor:Colors.white),
        SelectableText(passenger,textAlign:TextAlign.center,style:const TextStyle(fontSize:10)),
        const Divider(height:24),
        const Text('Водители',style:TextStyle(fontWeight:FontWeight.w800)),
        QrImageView(data:driver,size:190,backgroundColor:Colors.white),
        SelectableText(driver,textAlign:TextAlign.center,style:const TextStyle(fontSize:10)),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:const Text('Закрыть'))],
    ));
  }
  Future<void>saveTariff(Map<String,dynamic> row,{bool? enabled})async{
    try{
      final e=editors[row['id'].toString()]!;
      await db.rpc('taxi_owner_update_tariff',params:{
        'p_pin':SessionPinStore.pin??pin.text.trim(),'p_id':row['id'],
        'p_base_price_kzt':int.parse(e['base']!.text),
        'p_per_km_kzt':int.parse(e['km']!.text),
        'p_minimum_price_kzt':int.parse(e['min']!.text),
        'p_is_enabled':enabled??(row['is_enabled']==true),
      });
      await loadTariffs();if(mounted)setState((){});if(mounted)say(context,'Тариф сохранён');
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Сохранение тарифа');}
  }
  Future<void>saveSettings()async{
    final commission=f['commission_percent']!.text.trim();
    final commissionChanged=double.tryParse(commission)!=double.tryParse(initialCommission);
    final ownerPin=commissionChanged?await askFreshOwnerPin(context):(SessionPinStore.pin??pin.text.trim());
    if(ownerPin==null||ownerPin.isEmpty)return;
    try{await db.rpc('taxi_owner_save_settings',params:{
      'p_pin':ownerPin,'p_commission_percent':double.parse(commission),
      'p_economy_pickup_kzt':int.parse(f['economy_pickup_kzt']!.text),
      'p_economy_per_km_kzt':int.parse(f['economy_per_km_kzt']!.text),
      'p_economy_min_kzt':int.parse(f['economy_min_kzt']!.text),
      'p_comfort_multiplier':double.parse(f['comfort_multiplier']!.text),
      'p_comfort_min_kzt':int.parse(f['comfort_min_kzt']!.text),
      'p_comfort_plus_multiplier':double.parse(f['comfort_plus_multiplier']!.text),
      'p_comfort_plus_min_kzt':int.parse(f['comfort_plus_min_kzt']!.text),
      'p_minimum_driver_balance_kzt':int.parse(f['minimum_driver_balance_kzt']!.text),
    });
      initialCommission=commission;
      if(mounted)say(context,'Настройки сохранены');
    }catch(e){if(mounted)sayOwnerError(context,e);}
  }
  Future<void>changePin()async{
    final old=TextEditingController(),next=TextEditingController(),confirm=TextEditingController();
    await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('Сменить PIN владельца'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:old,obscureText:true,keyboardType:TextInputType.visiblePassword,decoration:const InputDecoration(labelText:'Текущий PIN')),
        TextField(controller:next,obscureText:true,keyboardType:TextInputType.visiblePassword,decoration:const InputDecoration(labelText:'Новый PIN · 4–12 цифр')),
        TextField(controller:confirm,obscureText:true,keyboardType:TextInputType.visiblePassword,decoration:const InputDecoration(labelText:'Повторите PIN'))]),
      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Отмена')),
        FilledButton(onPressed:()async{
          if(next.text.length<4||next.text.length>12||next.text!=confirm.text){say(context,'PIN не совпадает или длина недопустима');return;}
          try{final ok=await db.rpc('taxi_owner_change_pin',params:{'p_current_pin':old.text,'p_new_pin':next.text});
            if(ok==true){pin.text=next.text;SessionPinStore.pin=next.text;if(c.mounted)Navigator.pop(c);say(context,'PIN изменён');}
            else{say(context,'Текущий PIN неверен');}
          }catch(e){sayOwnerError(context,e);}
        },child:const Text('Сменить'))]));old.dispose();next.dispose();confirm.dispose();
  }
  Widget field(String label,String k)=>TextField(controller:f[k],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:label));
  Widget tariffCard(Map<String,dynamic> row){
    final e=editors[row['id'].toString()]!;
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text(row['title'].toString(),style:const TextStyle(fontWeight:FontWeight.w900,fontSize:17))),
        Switch(value:row['is_enabled']==true,onChanged:(v)=>saveTariff(row,enabled:v))]),
      Text(row['service'].toString(),style:const TextStyle(color:muted,fontSize:12)),
      Text('На линии: ${tariffDriverCount(row['title'].toString(),onlineOnly:true)} • Подключено: ${tariffDriverCount(row['title'].toString(),onlineOnly:false)}',
        style:const TextStyle(color:muted,fontSize:12,fontWeight:FontWeight.w700)),
      Wrap(spacing:8,runSpacing:8,children:[
        SizedBox(width:145,child:TextField(controller:e['base'],keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Подача · ₸'))),
        SizedBox(width:145,child:TextField(controller:e['km'],keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'За км · ₸'))),
        SizedBox(width:145,child:TextField(controller:e['min'],keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Минимум · ₸'))),
      ]),
      Align(alignment:Alignment.centerRight,child:FilledButton.tonal(onPressed:()=>saveTariff(row),child:const Text('Сохранить тариф'))),
    ])));
  }
  @override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.all(18),children:[
    head('Тарифы','Единый каталог · 11 услуг · PIN владельца'),
    if(!open)Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(children:[
      TextField(controller:pin,obscureText:true,decoration:const InputDecoration(labelText:'PIN владельца')),
      FilledButton(onPressed:busy?null:verify,child:Text(busy?'Проверка…':'Разблокировать')),
    ]))) else ...[
      const GazelleTariffsSection(),
      sec('Все тарифы · подача / километр / минимум / доступность'),
      ...tariffRows.map(tariffCard),
      sec('Комиссия и баланс парка'),
      field('Комиссия (%)','commission_percent'),
      FilledButton(onPressed:saveSettings,child:const Text('Сохранить настройки парка')),
      TextButton(onPressed:changePin,child:const Text('Сменить PIN владельца')),
      sec('Версии и обновления приложений'),
      TextField(controller:clientMinVersion,decoration:const InputDecoration(labelText:'Пассажир · минимальная версия')),
      TextField(controller:clientUpdateUrl,keyboardType:TextInputType.url,decoration:const InputDecoration(labelText:'Пассажир · ссылка обновления / PWA')),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Пассажир · обязательное обновление'),value:clientForceUpdate,onChanged:(v)=>setState(()=>clientForceUpdate=v)),
      const Divider(),
      TextField(controller:driverMinVersion,decoration:const InputDecoration(labelText:'Водитель · минимальная версия')),
      TextField(controller:driverUpdateUrl,keyboardType:TextInputType.url,decoration:const InputDecoration(labelText:'Водитель · ссылка обновления APK')),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Водитель · обязательное обновление'),value:driverForceUpdate,onChanged:(v)=>setState(()=>driverForceUpdate=v)),
      FilledButton.icon(onPressed:saveExtendedSettings,icon:const Icon(Icons.save),label:const Text('Сохранить версии через PIN')),
      OutlinedButton.icon(onPressed:showDownloadQr,icon:const Icon(Icons.qr_code_2),label:const Text('QR-коды для скачивания')),
    ],
  ]);
}



class GazelleTariffsSection extends StatefulWidget {
  const GazelleTariffsSection({super.key});
  @override State<GazelleTariffsSection> createState() => _GazelleTariffsSectionState();
}
class _GazelleTariffsSectionState extends State<GazelleTariffsSection> {
  static const _codes = ['small','medium','large'];
  static const _titles = {'small':'Малый груз','medium':'Средний груз','large':'Большой груз'};
  final Map<String,Map<String,TextEditingController>> _fields = {};
  final Map<String,bool> _enabled = {};
  final Map<String,Map<String,dynamic>> _rows = {};
  bool _loading = true;
  @override void initState() { super.initState(); _load(); }
  @override void dispose() { for(final row in _fields.values){for(final c in row.values){c.dispose();}} super.dispose(); }
  Future<void> _load() async {
    final pin=await askOwnerPin(context);
    if(pin==null){if(mounted)setState(()=>_loading=false);return;}
    try{
      final result=await db.rpc('taxi_owner_list_gazelle_tariffs',params:{'p_pin':pin});
      for(final raw in result as List){
        final row=Map<String,dynamic>.from(raw as Map);final code=row['code'].toString();_rows[code]=row;
        final values=<String,String>{'weight':row['max_weight_kg'].toString(),'volume':row['max_volume_m3'].toString(),'base':row['base_price_kzt'].toString(),'km':row['per_km_kzt'].toString(),'wc':row['weight_coefficient'].toString(),'vc':row['volume_coefficient'].toString()};
        final existing=_fields[code];
        if(existing==null){_fields[code]={for(final e in values.entries)e.key:TextEditingController(text:e.value)};}
        else{for(final e in values.entries){existing[e.key]!.text=e.value;}}
        _enabled[code]=row['is_enabled']==true;
      }
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Загрузка тарифов Газели');}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  Future<void> _save(String code) async {
    final pin=await askOwnerPin(context);if(pin==null)return;final e=_fields[code]!;
    final weight=int.tryParse(e['weight']!.text.trim()),base=int.tryParse(e['base']!.text.trim()),km=int.tryParse(e['km']!.text.trim());
    final volume=double.tryParse(e['volume']!.text.trim().replaceAll(',','.')),wc=double.tryParse(e['wc']!.text.trim().replaceAll(',','.')),vc=double.tryParse(e['vc']!.text.trim().replaceAll(',','.'));
    if(weight==null||base==null||km==null||volume==null||wc==null||vc==null||weight<=0||base<0||km<0||volume<=0||wc<=0||vc<=0){say(context,'Проверьте числовые значения тарифа');return;}
    try{
      await db.rpc('taxi_owner_save_gazelle_tariff',params:{'p_pin':pin,'p_code':code,'p_max_weight_kg':weight,'p_max_volume_m3':volume,'p_base_price_kzt':base,'p_per_km_kzt':km,'p_weight_coefficient':wc,'p_volume_coefficient':vc,'p_is_enabled':_enabled[code]??false});
      await _load();if(mounted)say(context,'${_titles[code]} сохранён');
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Сохранение тарифа Газели');}
  }
  Widget _field(String code,String key,String label)=>SizedBox(width:128,child:TextField(controller:_fields[code]![key],keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:InputDecoration(labelText:label,isDense:true)));
  Widget _card(String code){final row=_rows[code]??{};return SizedBox(width:310,child:Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Expanded(child:Text(_titles[code]!,style:const TextStyle(fontSize:17,fontWeight:FontWeight.w900))),Switch(value:_enabled[code]??false,onChanged:(v)=>setState(()=>_enabled[code]=v))]),
    Text('Версия: ${row['version']??1}',style:const TextStyle(color:muted,fontSize:11)),
    Wrap(spacing:8,runSpacing:2,children:[_field(code,'weight','Вес · кг'),_field(code,'volume','Объём · м³'),_field(code,'base','База · ₸'),_field(code,'km','За км · ₸'),_field(code,'wc','Коэф. веса'),_field(code,'vc','Коэф. объёма')]),
    const SizedBox(height:10),SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:_loading?null:()=>_save(code),icon:const Icon(Icons.save),label:const Text('Сохранить'))),
  ]))));}
  @override Widget build(BuildContext context)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    sec('Газель · три грузовых тарифа'),
    const Text('Лимиты и цены применяются к новым заказам после сохранения.',style:TextStyle(color:muted,fontSize:12)),
    if(_loading)const LinearProgressIndicator(),
    SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[for(final code in _codes)if(_fields.containsKey(code))_card(code)])),
  ]);
}

class IntercityParcelAdminPage extends StatefulWidget {
  const IntercityParcelAdminPage({super.key});
  @override
  State<IntercityParcelAdminPage> createState() => _IntercityParcelAdminPageState();
}

class _IntercityParcelAdminPageState extends State<IntercityParcelAdminPage> {
  bool _enabled = true;
  bool _loading = true;
  List<Map<String, dynamic>> _orders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await Future.wait<dynamic>([
        db.rpc('taxi_intercity_parcels_enabled'),
        db.rpc('taxi_owner_list_intercity_parcels'),
      ]);
      if (!mounted) return;
      setState(() {
        _enabled = result[0] == true;
        _orders = (result[1] as List)
            .map((x) => Map<String, dynamic>.from(x as Map)).toList();
      });
    } catch (error) {
      if (mounted) sayOwnerError(context, error, action: 'Загрузка междугородних посылок');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setEnabled(bool value) async {
    final pin = await askOwnerPin(context);
    if (pin == null) return;
    setState(() => _loading = true);
    try {
      await db.rpc('taxi_owner_set_intercity_parcels_enabled', params: {
        'p_pin': pin,
        'p_enabled': value,
      });
      if (!mounted) return;
      setState(() => _enabled = value);
      say(context, value ? 'Приём междугородних посылок включён'
          : 'Приём новых междугородних посылок остановлен');
      await _load();
    } catch (error) {
      if (mounted) sayOwnerError(context, error, action: 'Изменение настройки посылок');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: ListView(padding: const EdgeInsets.all(18), children: [
      head('Междугородние посылки',
        'Все отправления, статусы и управление приёмом новых заказов'),
      Card(child: SwitchListTile(
        title: Text(_enabled ? 'Приём посылок включён' : 'Приём посылок отключён',
          style: const TextStyle(fontWeight: FontWeight.w900)),
        subtitle: const Text('Отключение блокирует только новые междугородние посылки. История и локальная доставка сохраняются.'),
        value: _enabled,
        onChanged: _loading ? null : _setEnabled,
      )),
      const SizedBox(height: 8),
      Text('История заказов: ${_orders.length}',
        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      if (_loading) const LinearProgressIndicator(),
      if (!_loading && _orders.isEmpty)
        const Padding(padding: EdgeInsets.all(20),
          child: Text('Междугородних посылок пока нет')),
      ..._orders.map((o) {
        final pickup = o['pickup'] is Map
            ? Map<String, dynamic>.from(o['pickup'] as Map) : <String, dynamic>{};
        final destination = o['destination'] is Map
            ? Map<String, dynamic>.from(o['destination'] as Map) : <String, dynamic>{};
        return Card(margin: const EdgeInsets.only(bottom: 10),
          child: Padding(padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('ПОСЫЛКА · ${ownerOrderStatus(o['status'])}',
                style: const TextStyle(fontWeight: FontWeight.w900)),
              Text('${o['from_city'] ?? '—'} → ${o['to_city'] ?? '—'}',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              Text('${pickup['address'] ?? 'Точка отправления'} → ${destination['address'] ?? 'Точка доставки'}'),
              Text('Отправитель: ${o['passenger_name'] ?? '—'} · ${o['passenger_phone'] ?? '—'}'),
              Text('Цена: ${cash(o['price_kzt'])}'),
              if ((o['note'] ?? '').toString().isNotEmpty)
                Text(o['note'].toString()),
              Text('Водитель: ${o['driver_id'] ?? 'не назначен'}',
                style: const TextStyle(color: muted, fontSize: 12)),
            ]),
          ),
        );
      }),
      OutlinedButton.icon(
        onPressed: _loading ? null : _load,
        icon: const Icon(Icons.refresh),
        label: const Text('Обновить'),
      ),
    ]),
  );
}

class IntercityRoutesPage extends StatefulWidget{
  const IntercityRoutesPage({super.key});
  @override State<IntercityRoutesPage> createState()=>_IntercityRoutesPageState();
}
class _IntercityRoutesPageState extends State<IntercityRoutesPage>{
  static const destinations=<String>['Сарыагаш','Туркестан','Кентау','Арысь','Ленгер','Жетысай','Ташкент','Тараз'];
  List<Map<String,dynamic>> rows=[];
  final Map<String,TextEditingController> seatControllers={};
  final Map<String,TextEditingController> salonControllers={};
  bool busy=true;
  String keyOf(Map<String,dynamic> row)=>'${row['from_city']}::${row['to_city']}';
  @override void initState(){super.initState();load();}
  @override void dispose(){for(final x in seatControllers.values){x.dispose();}for(final x in salonControllers.values){x.dispose();}super.dispose();}
  Map<String,dynamic> starter(String city,int order)=>{'id':null,'from_city':'Шымкент','to_city':city,'seat_price_kzt':0,'full_salon_price_kzt':0,'is_active':true,'allow_shared':true,'allow_full_salon':true,'sort_order':order};
  void syncControllers(){for(final row in rows){final key=keyOf(row);seatControllers.putIfAbsent(key,()=>TextEditingController());salonControllers.putIfAbsent(key,()=>TextEditingController());seatControllers[key]!.text=(row['seat_price_kzt']??0).toString();salonControllers[key]!.text=(row['full_salon_price_kzt']??0).toString();row['allow_shared']??=true;row['allow_full_salon']??=true;}}
  Future<void> load()async{
    if(mounted)setState(()=>busy=true);
    try{
      final result=await db.from('intercity_routes').select().order('sort_order').order('from_city');
      final loaded=List<Map<String,dynamic>>.from(result as List);
      final byCity=<String,Map<String,dynamic>>{
        for(final row in loaded)row['to_city'].toString().toLowerCase():row,
      };
      rows=[
        for(var i=0;i<destinations.length;i++)
          byCity.remove(destinations[i].toLowerCase())??starter(destinations[i],i+1),
        ...byCity.values,
      ];
      syncControllers();if(mounted)setState(()=>busy=false);
    }catch(e){if(mounted){setState(()=>busy=false);sayOwnerError(context,e,action:'Загрузка направлений');}}
  }
  Future<void> addCity()async{
    final controller=TextEditingController();
    final city=await showDialog<String>(context:context,builder:(d)=>AlertDialog(
      title:const Text('Добавить город'),content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'Город назначения')),
      actions:[TextButton(onPressed:()=>Navigator.pop(d),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(d,controller.text.trim()),child:const Text('Добавить'))]));
    controller.dispose();if(city==null||city.isEmpty)return;
    if(rows.any((x)=>(x['to_city']??'').toString().toLowerCase()==city.toLowerCase())){if(mounted)say(context,'Такое направление уже есть');return;}
    final row=starter(city,rows.length+1);setState(()=>rows=[...rows,row]);syncControllers();
  }
  Future<void> editCity(Map<String,dynamic> row)async{
    final oldCity=(row['to_city']??'').toString();
    final controller=TextEditingController(text:oldCity);
    final city=await showDialog<String>(context:context,builder:(d)=>AlertDialog(
      title:const Text('Изменить название города'),
      content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'Новое название города')),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(d),child:const Text('Отмена')),
        FilledButton.icon(onPressed:()=>Navigator.pop(d,controller.text.trim()),icon:const Icon(Icons.save),label:const Text('Сохранить')),
      ]));
    controller.dispose();
    if(city==null||city.isEmpty||city==oldCity)return;
    if(rows.any((x)=>!identical(x,row)&&(x['to_city']??'').toString().toLowerCase()==city.toLowerCase())){
      if(mounted)say(context,'Такое направление уже есть');return;
    }
    final oldKey=keyOf(row);
    final id=row['id'];
    final pin=id==null?null:await askOwnerPin(context);
    if(id!=null&&pin==null)return;
    try{
      if(id!=null){
        await db.rpc('taxi_owner_upsert_intercity_route',params:{
          'p_pin':pin,'p_id':id,'p_from_city':row['from_city'],'p_to_city':city,
          'p_seat_price_kzt':row['seat_price_kzt']??0,
          'p_full_salon_price_kzt':row['full_salon_price_kzt']??0,
          'p_is_active':row['is_active']==true,
          'p_sort_order':row['sort_order']??rows.indexOf(row)+1,
          'p_allow_shared':row['allow_shared']==true,
          'p_allow_full_salon':row['allow_full_salon']==true,
        });
      }
      setState((){
        row['to_city']=city;
        final newKey=keyOf(row);
        if(seatControllers.containsKey(oldKey)){
          seatControllers[newKey]=seatControllers.remove(oldKey)!;
        }
        if(salonControllers.containsKey(oldKey)){
          salonControllers[newKey]=salonControllers.remove(oldKey)!;
        }
      });
      if(mounted)say(context,'Название города изменено');
      await load();
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Изменение города');}
  }
  Future<void> saveRoute(Map<String,dynamic> row)async{
    final key=keyOf(row),seat=int.tryParse(seatControllers[key]?.text.trim()??''),salon=int.tryParse(salonControllers[key]?.text.trim()??'');
    if(seat==null||salon==null||seat<=0||salon<=0){say(context,'Укажите обе цены больше нуля');return;}
    final sharedEnabled=row['allow_shared']==true;
    final salonEnabled=row['allow_full_salon']==true;
    final routeEnabled=sharedEnabled||salonEnabled;
    final pin=await askOwnerPin(context);if(pin==null)return;
    try{
      await db.rpc('taxi_owner_upsert_intercity_route',params:{
        'p_pin':pin,'p_id':row['id'],'p_from_city':row['from_city'],'p_to_city':row['to_city'],
        'p_seat_price_kzt':seat,'p_full_salon_price_kzt':salon,'p_is_active':routeEnabled,
        'p_sort_order':row['sort_order']??rows.indexOf(row)+1,
        'p_allow_shared':sharedEnabled,'p_allow_full_salon':salonEnabled,
      });
      await load();if(mounted)say(context,'Маршрут сохранён');
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Сохранение маршрута');}
  }
  Widget formatTile({required String title,required bool enabled,required ValueChanged<bool> onChanged,required TextEditingController controller,required String priceLabel}){
    return Expanded(child:Container(
      padding:const EdgeInsets.all(10),
      decoration:BoxDecoration(color:const Color(0xFFF7F9FC),borderRadius:BorderRadius.circular(16),border:Border.all(color:const Color(0xFFE2E8F0))),
      child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(title,maxLines:1,softWrap:false,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:13,fontWeight:FontWeight.w800,color:ink)),
        const SizedBox(height:4),
        Row(children:[
          Switch.adaptive(value:enabled,onChanged:onChanged),
          Text(enabled?'Вкл':'Выкл',style:TextStyle(fontSize:12,fontWeight:FontWeight.w700,color:enabled?Colors.green.shade700:muted)),
        ]),
        TextField(controller:controller,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:priceLabel,labelStyle:const TextStyle(fontSize:11.5),floatingLabelStyle:const TextStyle(fontSize:11.5),isDense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:12))),
      ]),
    ));
  }
  Widget routeCard(Map<String,dynamic> row){
    final key=keyOf(row);
    return Card(margin:const EdgeInsets.only(bottom:12),child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        Expanded(child:Text('${row['from_city']} — ${row['to_city']}',style:const TextStyle(fontWeight:FontWeight.w900,fontSize:16))),
        IconButton(tooltip:'Изменить название города',onPressed:()=>editCity(row),icon:const Icon(Icons.edit_rounded)),
      ]),
      const SizedBox(height:12),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        formatTile(title:'С попутчиками',enabled:row['allow_shared']==true,onChanged:(v)=>setState(()=>row['allow_shared']=v),controller:seatControllers[key]!,priceLabel:'За 1 место (₸)'),
        const SizedBox(width:10),
        formatTile(title:'Весь салон',enabled:row['allow_full_salon']==true,onChanged:(v)=>setState(()=>row['allow_full_salon']=v),controller:salonControllers[key]!,priceLabel:'Весь салон (₸)'),
      ]),
      const SizedBox(height:12),
      SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:()=>saveRoute(row),icon:const Icon(Icons.save_rounded),label:const Text('Сохранить'))),
    ])));
  }
  @override Widget build(BuildContext context)=>RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
    head('Направления Межгорода','Маршруты из Шымкента · цены и доступность для пассажиров'),
    const SizedBox(height:10),SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:addCity,icon:const Icon(Icons.add),label:const Text('Добавить город'))),
    if(busy)const LinearProgressIndicator(),if(!busy&&rows.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('Направлений пока нет')),...rows.map(routeCard),
  ]));
}

class DemandAnnouncementsPage extends StatefulWidget{const DemandAnnouncementsPage({super.key});@override State<DemandAnnouncementsPage>createState()=>_DemandAnnouncementsPageState();}
class _DemandAnnouncementsPageState extends State<DemandAnnouncementsPage>{
  final multiplier=TextEditingController(text:'1.0'),bonus=TextEditingController(text:'0'),label=TextEditingController(text:'Обычный спрос');
  final title=TextEditingController(),body=TextEditingController();
  String audience='all';bool enabled=false,busy=false;
  @override void initState(){super.initState();load();}
  @override void dispose(){multiplier.dispose();bonus.dispose();label.dispose();title.dispose();body.dispose();super.dispose();}
  Future<void>load()async{try{final r=await db.rpc('taxi_user_get_demand') as Map;if(mounted)setState((){multiplier.text=(r['surge_multiplier']??1).toString();bonus.text=(r['surge_bonus']??0).toString();label.text=(r['surge_label']??'Обычный спрос').toString();enabled=double.tryParse(multiplier.text)!>1||int.tryParse(bonus.text)!>0;});}catch(e){if(mounted)sayOwnerError(context,e);}}
  Future<void>saveDemand()async{final pin=await askOwnerPin(context);if(pin==null)return;try{await db.rpc('taxi_owner_set_demand',params:{'p_pin':pin,'p_surge_multiplier':double.parse(multiplier.text),'p_surge_bonus':int.parse(bonus.text),'p_surge_label':label.text});if(mounted)say(context,'Повышенный спрос обновлён');}catch(e){if(mounted)sayOwnerError(context,e);}}
  Future<void>sendAnnouncement()async{final pin=await askOwnerPin(context);if(pin==null)return;try{await db.rpc('taxi_owner_send_announcement',params:{'p_pin':pin,'p_audience':audience,'p_title':title.text,'p_body':body.text});title.clear();body.clear();if(mounted)say(context,'Объявление отправлено');}catch(e){if(mounted)sayOwnerError(context,e);}}
  @override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.all(18),children:[
    head('Спрос и рассылки','Управление спросом и объявлениями парка'),
    sec('Повышенный спрос · погода / час пик'),
    SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Повышенный спрос'),subtitle:Text(enabled?'Активен':'Обычный режим'),value:enabled,onChanged:(v){setState((){enabled=v;if(!v){multiplier.text='1.0';bonus.text='0';label.text='Обычный спрос';}else{if(double.tryParse(multiplier.text)!<=1)multiplier.text='1.25';label.text='Погода / Час пик';}});}),
    TextField(controller:multiplier,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Множитель тарифа · 1.0–10.0')),
    TextField(controller:bonus,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Бонус водителю · ₸')),
    TextField(controller:label,decoration:const InputDecoration(labelText:'Подпись спроса')),
    FilledButton(onPressed:saveDemand,child:const Text('Сохранить спрос')),
    sec('Рассылка объявлений'),
    DropdownButtonFormField<String>(value:audience,decoration:const InputDecoration(labelText:'Получатели'),items:const [
      DropdownMenuItem(value:'all',child:Text('Всем пользователям')),
      DropdownMenuItem(value:'drivers',child:Text('Только водителям')),
      DropdownMenuItem(value:'passengers',child:Text('Только пассажирам')),
    ],onChanged:(v)=>setState(()=>audience=v??'all')),
    TextField(controller:title,decoration:const InputDecoration(labelText:'Заголовок')),
    TextField(controller:body,minLines:3,maxLines:6,decoration:const InputDecoration(labelText:'Текст объявления')),
    FilledButton.icon(onPressed:sendAnnouncement,icon:const Icon(Icons.send),label:const Text('Отправить объявление')),
  ]);
}

class SmartTrafficPanel extends StatefulWidget{
  const SmartTrafficPanel({super.key});
  @override State<SmartTrafficPanel> createState()=>_SmartTrafficPanelState();
}
class _SmartTrafficPanelState extends State<SmartTrafficPanel>{
  List<Map<String,dynamic>> segments=[];
  bool autoEnabled=true,placing=false;
  String level='red';
  LatLng? firstPoint;
  final red=TextEditingController(text:'12'),yellow=TextEditingController(text:'25'),ttl=TextEditingController(text:'15');
  Map<String,dynamic> appSettings={};
  @override void initState(){super.initState();load();}
  @override void dispose(){red.dispose();yellow.dispose();ttl.dispose();super.dispose();}
  Future<void> load()async{
    try{
      final results=await Future.wait<dynamic>([
        db.from('traffic_segments').select().gt('expires_at',DateTime.now().toUtc().toIso8601String()).order('updated_at',ascending:false).limit(300),
        db.rpc('taxi_public_app_settings'),
      ]);
      if(!mounted)return;
      appSettings=Map<String,dynamic>.from(results[1] as Map);
      setState((){
        segments=(results[0] as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList();
        autoEnabled=appSettings['traffic_auto_enabled']!=false;
        red.text=(appSettings['traffic_red_speed_kmh']??12).toString();
        yellow.text=(appSettings['traffic_yellow_speed_kmh']??25).toString();
        ttl.text=(appSettings['traffic_ttl_minutes']??15).toString();
      });
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Загрузка пробок');}
  }
  Color color(Map<String,dynamic> x)=>x['level']=='red'?Colors.red:x['level']=='closed'?Colors.purple:Colors.amber;
  Future<void> saveSettings()async{
    final pin=await askOwnerPin(context);if(pin==null)return;
    try{
      appSettings=Map<String,dynamic>.from(await db.rpc('taxi_public_app_settings') as Map);
      await db.rpc('taxi_owner_save_app_settings',params:{
        'p_pin':pin,'p_client_min_version':appSettings['client_min_version']??'1.0.0',
        'p_client_update_url':appSettings['client_update_url'],'p_client_force_update':appSettings['client_force_update']==true,
        'p_driver_min_version':appSettings['driver_min_version']??'1.0.0','p_driver_update_url':appSettings['driver_update_url'],
        'p_driver_force_update':appSettings['driver_force_update']==true,'p_traffic_auto_enabled':autoEnabled,
        'p_traffic_red_speed_kmh':int.parse(red.text),'p_traffic_yellow_speed_kmh':int.parse(yellow.text),
        'p_traffic_ttl_minutes':int.parse(ttl.text),
      });
      await load();if(mounted)say(context,'Параметры умной пробки сохранены');
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Сохранение параметров пробок');}
  }
  Future<void> addPoint(LatLng point)async{
    if(!placing)return;
    if(firstPoint==null){setState(()=>firstPoint=point);say(context,'Начало отмечено. Нажмите карту ещё раз для конца отрезка.');return;}
    final start=firstPoint!;final pin=await askOwnerPin(context);
    if(pin==null){setState(()=>firstPoint=null);return;}
    try{
      await db.rpc('taxi_owner_add_traffic_segment',params:{
        'p_pin':pin,'p_lat':start.latitude,'p_lng':start.longitude,
        'p_to_lat':point.latitude,'p_to_lng':point.longitude,'p_level':level,
      });
      if(mounted)setState(()=>firstPoint=null);
      await load();if(mounted)say(context,'Отрезок пробки добавлен');
    }catch(e){if(mounted)sayOwnerError(context,e,action:'Добавление пробки');}
  }
  Future<void> clearAll()async{
    final yes=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(
      title:const Text('Очистить все пробки?'),content:const Text('Будут удалены автоматические и установленные вручную отрезки.'),
      actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Очистить'))]));
    if(yes!=true)return;final pin=await askOwnerPin(context);if(pin==null)return;
    try{final count=await db.rpc('taxi_owner_clear_traffic',params:{'p_pin':pin});await load();if(mounted)say(context,'Удалено пробок: $count');}
    catch(e){if(mounted)sayOwnerError(context,e,action:'Очистка пробок');}
  }
  @override Widget build(BuildContext context){
    final lines=segments.where((x)=>x['to_lat'] is num&&x['to_lng'] is num).map((x)=>Polyline(
      points:[LatLng((x['lat'] as num).toDouble(),(x['lng'] as num).toDouble()),LatLng((x['to_lat'] as num).toDouble(),(x['to_lng'] as num).toDouble())],
      strokeWidth:7,color:color(x))).toList();
    final markers=segments.map((x)=>Marker(point:LatLng((x['lat'] as num).toDouble(),(x['lng'] as num).toDouble()),width:30,height:30,
      child:Icon(x['level']=='closed'?Icons.block_rounded:Icons.traffic_rounded,color:color(x),size:26))).toList();
    return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      const Text('Умная пробка',style:TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Авто-пробки по GPS'),subtitle:Text(autoEnabled?'Включено':'Выключено'),value:autoEnabled,onChanged:(v)=>setState(()=>autoEnabled=v)),
      Wrap(spacing:10,runSpacing:8,children:[
        SizedBox(width:130,child:TextField(controller:red,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Красный порог · км/ч'))),
        SizedBox(width:130,child:TextField(controller:yellow,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Жёлтый порог · км/ч'))),
        SizedBox(width:130,child:TextField(controller:ttl,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Срок · минуты'))),
      ]),
      Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:saveSettings,icon:const Icon(Icons.save),label:const Text('Сохранить пороги через PIN'))),
      const Divider(),const Text('Поставить пробку / перекрытие на карте',style:TextStyle(fontWeight:FontWeight.w800)),
      DropdownButtonFormField<String>(value:level,decoration:const InputDecoration(labelText:'Тип отрезка'),items:const [
        DropdownMenuItem(value:'yellow',child:Text('Жёлтая пробка')),DropdownMenuItem(value:'red',child:Text('Красная пробка')),
        DropdownMenuItem(value:'closed',child:Text('Перекрытие')),
      ],onChanged:(v)=>setState(()=>level=v??level)),
      SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Режим установки на карте'),subtitle:Text(placing?'Нажмите две точки: начало и конец':'Выключен'),value:placing,onChanged:(v)=>setState((){placing=v;firstPoint=null;})),
      if(firstPoint!=null)const Text('Начальная точка выбрана — укажите конец отрезка.',style:TextStyle(color:Colors.deepOrange)),
      SizedBox(height:280,child:OwnerMap(tap:placing?(_,p)=>addPoint(p):null,layers:[
        if(lines.isNotEmpty)PolylineLayer(polylines:lines),MarkerLayer(markers:markers),
        if(firstPoint!=null)MarkerLayer(markers:[Marker(point:firstPoint!,child:const Icon(Icons.flag,color:Colors.blue,size:30))]),
      ])),
      Row(children:[Text('Активных отрезков: ${segments.length}',style:const TextStyle(fontWeight:FontWeight.w700)),const Spacer(),IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),
      SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:clearAll,icon:const Icon(Icons.delete_sweep_outlined),label:const Text('Очистить все пробки'))),
    ])));
  }
}

class CashSosPage extends StatefulWidget{const CashSosPage({super.key});@override State<CashSosPage>createState()=>_CashSos();}
class _CashSos extends State<CashSosPage>{String period='День',category='sergek_camera';Map<String,dynamic>report={};List<Map<String,dynamic>>sos=[],points=[];RealtimeChannel?channel;bool busy=true,showMap=false;@override void initState(){super.initState();load();channel=db.channel('owner-sos').onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'taxi_sos_alerts',callback:(_)=>loadSos()).subscribe();}@override void dispose(){if(channel!=null)db.removeChannel(channel!);super.dispose();}
DateTime get start{final n=DateTime.now();if(period=='Неделя')return DateTime(n.year,n.month,n.day).subtract(Duration(days:n.weekday-1)).toUtc();if(period=='Месяц')return DateTime(n.year,n.month,1).toUtc();return today();}
Future<void>load()async{try{final reportResult=await db.rpc('taxi_owner_financial_report',params:{'p_period_start':start.toIso8601String()});final sosResult=await db.from('taxi_sos_alerts').select().order('created_at',ascending:false).limit(50);final pointsResult=await db.from('taxi_map_points').select().order('created_at',ascending:false);if(mounted){setState((){report=Map<String,dynamic>.from(reportResult as Map);sos=List<Map<String,dynamic>>.from(sosResult as List);points=List<Map<String,dynamic>>.from(pointsResult as List);});}}catch(e){if(mounted)sayOwnerError(context,e);}finally{if(mounted)setState(()=>busy=false);}}
Future<void>loadSos()async{try{final r=await db.from('taxi_sos_alerts').select().order('created_at',ascending:false).limit(50);if(mounted)setState(()=>sos=List<Map<String,dynamic>>.from(r));}catch(e){if(mounted)reportBackgroundError(context,e,'SOS');}}
Future<void>add(LatLng p)async{final pin=await askOwnerPin(context);if(pin==null)return;try{await db.rpc('taxi_owner_add_map_point',params:{'p_pin':pin,'p_category':category,'p_title':mapPointLabels[category]??category,'p_latitude':p.latitude,'p_longitude':p.longitude});await load();if(mounted)say(context,'Метка опубликована в DriverTaxi');}catch(e){sayOwnerError(context,e);}}
Future<void>del(String id)async{final pin=await askOwnerPin(context);if(pin==null)return;try{await db.rpc('taxi_owner_delete_map_point',params:{'p_pin':pin,'p_point_id':id});await load();}catch(e){sayOwnerError(context,e);}}
Future<void>resolve(String id)async{await db.rpc('taxi_owner_resolve_sos',params:{'p_alert_id':id});await loadSos();}
@override Widget build(BuildContext c){final markers=points.map((p)=>Marker(point:LatLng((p['latitude'] as num).toDouble(),(p['longitude'] as num).toDouble()),width:42,height:42,child:GestureDetector(onTap:()=>del(p['id'].toString()),child:Icon(pIcon(p['category']),color:Colors.deepOrange,size:30)))).toList();return RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(18),children:[head('Касса / SOS','Финансы и безопасность'),sec('Финансовый отчёт'),Wrap(children:['День','Неделя','Месяц'].map((x)=>ChoiceChip(label:Text(x),selected:period==x,onSelected:(_){setState(()=>period=x);load();})).toList()),if(busy)const LinearProgressIndicator(),Wrap(spacing:8,runSpacing:8,children:[metric(c,'Завершено',report['completed_orders']??0,Icons.receipt),metric(c,'Выручка',cash(report['revenue_kzt']),Icons.payments),metric(c,'Комиссия парка',cash(report['commission_kzt']),Icons.account_balance_wallet)]),sec('SOS · реальное время'),...sos.map((x)=>Card(child:ListTile(leading:const Icon(Icons.sos,color:Colors.red),title:Text('Водитель '+x['driver_id'].toString()),subtitle:Text((x['message']??'SOS').toString()),trailing:x['status']=='new'?IconButton(onPressed:()=>resolve(x['id'].toString()),icon:const Icon(Icons.check)):const Text('Закрыт')))),sec('Камеры и знаки'),SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Слой камер и знаков'),value:showMap,onChanged:(v)=>setState(()=>showMap=v)),if(showMap)...[DropdownButtonFormField<String>(value:category,items:const [DropdownMenuItem(value:'speed_camera',child:Text('Камера «Сергек»')),DropdownMenuItem(value:'speed_limit_40',child:Text('Ограничение 40 км/ч')),DropdownMenuItem(value:'speed_limit_60',child:Text('Ограничение 60 км/ч')),DropdownMenuItem(value:'crosswalk',child:Text('Пешеходный переход')),DropdownMenuItem(value:'traffic_light',child:Text('Светофор')),DropdownMenuItem(value:'speed_bump',child:Text('Лежачий полицейский')),DropdownMenuItem(value:'police',child:Text('Пост ДПС')),DropdownMenuItem(value:'road_works',child:Text('Дорожные работы')),DropdownMenuItem(value:'no_turn',child:Text('Запрещённый поворот'))],onChanged:(v)=>setState(()=>category=v??category)),const Text('Нажмите карту для добавления, значок — для удаления.',style:TextStyle(color:muted)),SizedBox(height:330,child:OwnerMap(tap:(_,p)=>add(p),layers:[MarkerLayer(markers:markers)])),Text('Точек в базе: '+points.length.toString()),const SizedBox(height:12),const SmartTrafficPanel()]]));}}


class ModerationPage extends StatefulWidget{const ModerationPage({super.key});@override State<ModerationPage>createState()=>_ModerationPage();}
class _ModerationPage extends State<ModerationPage>{
  List<Map<String,dynamic>>points=[],reports=[];bool busy=true;String category='speed_camera';
  @override void initState(){super.initState();load();}
  Future<void>load()async{try{
    final a=await db.from('taxi_map_points').select().order('created_at',ascending:false);
    final b=await db.from('road_reports').select().order('created_at',ascending:false);
    if(mounted)setState((){points=List<Map<String,dynamic>>.from(a as List);reports=List<Map<String,dynamic>>.from(b as List);});
  }catch(e){if(mounted)sayOwnerError(context,e);}finally{if(mounted)setState(()=>busy=false);}}
  Future<void>reviewPoint(Map x,String status)async{
    final pin=await askOwnerPin(context);if(pin==null)return;
    try{await db.rpc('taxi_owner_review_map_point',params:{'p_pin':pin,'p_id':x['id'],'p_status':status});await load();}
    catch(e){if(mounted)sayOwnerError(context,e);}
  }
  Future<void>deletePoint(Map x)async{
    if(await confirmOwnerDelete(context,'Удалить дорожную метку или камеру?')!=true)return;
    final pin=await askOwnerPin(context);if(pin==null)return;
    try{await db.rpc('taxi_owner_delete_map_point',params:{'p_pin':pin,'p_point_id':x['id']});await load();}
    catch(e){if(mounted)sayOwnerError(context,e);}
  }
  Future<void>addPoint(LatLng point)async{
    final pin=await askOwnerPin(context);if(pin==null)return;
    try{
      await db.rpc('taxi_owner_add_map_point',params:{
        'p_pin':pin,'p_category':category,'p_title':mapPointLabels[category]??category,
        'p_latitude':point.latitude,'p_longitude':point.longitude
      });
      await load();
      if(mounted)say(context,'Метка опубликована и сразу доступна в DriverTaxi');
    }catch(e){if(mounted)sayOwnerError(context,e);}
  }
  void showPoint(Map x){
    final point=LatLng((x['latitude'] as num).toDouble(),(x['longitude'] as num).toDouble());
    showDialog<void>(context:context,builder:(c)=>AlertDialog(
      title:Text(mapPointLabels[x['category']]??(x['title']??'Дорожный объект').toString()),
      content:SizedBox(width:560,height:420,child:Column(children:[
        Expanded(child:OwnerMap(initialCenter:point,initialZoom:16,layers:[MarkerLayer(markers:[
          Marker(point:point,width:52,height:52,child:Icon(pIcon(x['category']),color:pColor(x['category']),size:42)),
        ])])),
        const SizedBox(height:8),
        Text('${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}'),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Закрыть'))],
    ));
  }
  Future<void>reviewReport(Map x,String status)async{try{await db.rpc('taxi_owner_review_road_report',params:{'p_id':x['id'],'p_status':status});await load();}catch(e){if(mounted)sayOwnerError(context,e);}}
  Widget pointCard(Map x){
    final category=(x['category']??'').toString();
    final pending=x['status']=='pending';
    final point=LatLng((x['latitude'] as num).toDouble(),(x['longitude'] as num).toDouble());
    return Card(child:Padding(padding:const EdgeInsets.all(12),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Container(width:58,height:58,decoration:BoxDecoration(color:pColor(category).withOpacity(.12),borderRadius:BorderRadius.circular(16)),
        child:Icon(pIcon(category),color:pColor(category),size:34)),
      const SizedBox(width:12),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(mapPointLabels[category]??(x['title']??category).toString(),style:const TextStyle(fontWeight:FontWeight.w900,fontSize:15)),
        Text('${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}',style:const TextStyle(color:muted,fontSize:12)),
        const SizedBox(height:4),
        Wrap(spacing:6,runSpacing:4,children:[
          Chip(label:Text(pending?'Новая':x['status']=='approved'?'Одобрена':'Отклонена'),
            backgroundColor:pending?const Color(0xFFFFE0E0):const Color(0xFFE8F5E9)),
          TextButton.icon(onPressed:()=>showPoint(x),icon:const Icon(Icons.map_outlined),label:const Text('На карте')),
          if(pending)TextButton.icon(onPressed:()=>reviewPoint(x,'approved'),icon:const Icon(Icons.check_circle,color:Colors.green),label:const Text('Одобрить')),
          if(pending)TextButton.icon(onPressed:()=>reviewPoint(x,'rejected'),icon:const Icon(Icons.close,color:Colors.red),label:const Text('Отклонить')),
          IconButton(tooltip:'Удалить',onPressed:()=>deletePoint(x),icon:const Icon(Icons.delete_outline,color:Colors.red)),
        ]),
      ])),
    ])));
  }
  @override Widget build(BuildContext c)=>RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[
    head('Метки и камеры','Проверка дорожных объектов · опубликованные точки сразу видны водителям'),
    if(busy)const LinearProgressIndicator(),
    sec('Добавить дорожный объект'),
    DropdownButtonFormField<String>(value:category,items:const [
      DropdownMenuItem(value:'speed_camera',child:Text('Камера «Сергек»')),
      DropdownMenuItem(value:'speed_limit_40',child:Text('Ограничение 40 км/ч')),
      DropdownMenuItem(value:'speed_limit_60',child:Text('Ограничение 60 км/ч')),
      DropdownMenuItem(value:'crosswalk',child:Text('Пешеходный переход')),
      DropdownMenuItem(value:'traffic_light',child:Text('Светофор')),
      DropdownMenuItem(value:'speed_bump',child:Text('Лежачий полицейский')),
      DropdownMenuItem(value:'police',child:Text('Пост ДПС')),
      DropdownMenuItem(value:'road_works',child:Text('Дорожные работы')),
      DropdownMenuItem(value:'no_turn',child:Text('Запрещённый поворот')),
    ],onChanged:(v)=>setState(()=>category=v??category)),
    const Text('Выберите тип и нажмите на карту. Новая метка публикуется после PIN владельца.',style:TextStyle(color:muted)),
    SizedBox(height:280,child:OwnerMap(tap:(_,point)=>addPoint(point),layers:[MarkerLayer(markers:points.map((p)=>Marker(
      point:LatLng((p['latitude'] as num).toDouble(),(p['longitude'] as num).toDouble()),
      width:38,height:38,child:Icon(pIcon(p['category']),color:pColor(p['category']),size:28)
    )).toList())])),
    sec('Метки карты · ${points.length}'),
    ...points.map(pointCard),
    sec('Дорожные сообщения'),
    ...reports.map((x)=>Card(child:ListTile(
      title:Text((x['title']??x['type']??'Сообщение').toString()),
      subtitle:Text('${x['moderation_status']??x['status']} · ${x['address']??''}'),
      trailing:Wrap(children:[
        if((x['moderation_status']??'pending')=='pending')IconButton(onPressed:()=>reviewReport(x,'approved'),icon:const Icon(Icons.check,color:Colors.green)),
        IconButton(onPressed:()=>reviewReport(x,'rejected'),icon:const Icon(Icons.close,color:Colors.red)),
      ]),
    ))),
  ]));
}
Future<bool?> confirmOwnerDelete(BuildContext context,String title)=>showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(title),content:const Text('Действие нельзя отменить.'),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Удалить'))]));
class PassengersPage extends StatefulWidget{const PassengersPage({super.key});@override State<PassengersPage>createState()=>_PassengersPage();}
class _PassengersPage extends State<PassengersPage>{List<Map<String,dynamic>>rows=[];bool busy=true;@override void initState(){super.initState();load();}Future<void>load()async{try{final r=await db.rpc('taxi_owner_list_passengers');if(mounted)setState(()=>rows=(r as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList());}catch(e){if(mounted)sayOwnerError(context,e);}finally{if(mounted)setState(()=>busy=false);}}
Future<void>del(Map x)async{if(await confirmOwnerDelete(context,'Удалить пассажира?')!=true)return;try{await db.rpc('taxi_owner_delete_passenger',params:{'p_id':x['user_id']});await load();}catch(e){if(mounted)sayOwnerError(context,e);}}
Future<void>access(Map x,bool allowed)async{
  final pin=await askOwnerPin(context);if(pin==null)return;
  final reason=allowed?'Доступ открыт':await askAdminReason(context,title:'Причина закрытия доступа');
  if(!allowed&&reason==null)return;
  try{await db.rpc('taxi_owner_set_access',params:{'p_pin':pin,'p_target_role':'passenger','p_target_id':x['user_id'],'p_allowed':allowed,'p_reason':reason??'Решение администрации'});await load();}
  catch(e){if(mounted)sayOwnerError(context,e);}
}
Future<void>warn(Map x)async{
  final reason=await askAdminReason(context,title:'Предупреждение пассажиру');if(reason==null)return;
  final pin=await askOwnerPin(context);if(pin==null)return;
  try{await db.rpc('taxi_owner_send_warning',params:{'p_pin':pin,'p_target_role':'passenger','p_target_id':x['user_id'],'p_type':'warning','p_reason':reason});await load();}
  catch(e){if(mounted)sayOwnerError(context,e);}
}
@override Widget build(BuildContext c)=>RefreshIndicator(onRefresh:load,child:ListView(padding:const EdgeInsets.all(16),children:[head('Пассажиры','Android и iPhone / Web'),if(busy)const LinearProgressIndicator(),...rows.map((x){final phone=(x['phone']??'').toString();return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
  Text((x['name']??'Пассажир').toString(),style:const TextStyle(fontWeight:FontWeight.bold)),
  Text('${x['platform']} · Заказов: ${x['orders_count']} · ${phone.isEmpty?'телефон не указан':phone} · Отмен сегодня: ${x['cancels_today']??0}'),
  if(x['is_blacklisted']==true)Text('ЧЁРНЫЙ СПИСОК · ${x['blacklist_reason']??''}',style:const TextStyle(color:Colors.red,fontWeight:FontWeight.bold)),
  Wrap(children:[
    if(phone.isNotEmpty)IconButton(onPressed:()=>launchUrl(Uri(scheme:'tel',path:phone)),icon:const Icon(Icons.call)),
    TextButton(onPressed:()=>warn(x),child:const Text('Предупреждение 🟨')),
    TextButton(onPressed:()=>access(x,false),child:const Text('Закрыть доступ')),
    TextButton(onPressed:()=>access(x,true),child:const Text('Открыть доступ')),
    IconButton(onPressed:()=>del(x),icon:const Icon(Icons.delete_outline)),
  ])
])));})]));}
class SupportPage extends StatefulWidget {
  const SupportPage({super.key});
  @override State<SupportPage> createState() => _SupportPage();
}
class _SupportPage extends State<SupportPage> {
  List<Map<String,dynamic>> rows = [];
  bool busy = true, contactsBusy=true, savingContacts=false;
  final phoneController=TextEditingController(), whatsappController=TextEditingController(), telegramController=TextEditingController();
  @override void initState() { super.initState(); load(); loadContacts(); }
  @override void dispose(){phoneController.dispose();whatsappController.dispose();telegramController.dispose();super.dispose();}
  Future<void> loadContacts() async {
    try {
      final r=await db.rpc('taxi_public_support_contacts');
      final x=Map<String,dynamic>.from(r as Map);
      phoneController.text=(x['support_phone']??'').toString();
      whatsappController.text=(x['support_whatsapp']??'').toString();
      telegramController.text=(x['support_telegram']??'').toString();
    } catch(e){if(mounted)sayOwnerError(context,e);}
    finally{if(mounted)setState(()=>contactsBusy=false);}
  }
  Future<void> saveContacts() async {
    final pin=await askOwnerPin(context);if(pin==null)return;
    setState(()=>savingContacts=true);
    try{
      await db.rpc('taxi_owner_save_support_contacts',params:{
        'p_pin':pin,'p_support_phone':phoneController.text.trim(),
        'p_support_whatsapp':whatsappController.text.trim(),'p_support_telegram':telegramController.text.trim(),
      });
      if(mounted)say(context,'Контакты диспетчера сохранены');
    }catch(e){if(mounted)sayOwnerError(context,e);}
    finally{if(mounted)setState(()=>savingContacts=false);}
  }
  Future<void> load() async {
    try {
      final r = await db.rpc('taxi_owner_list_support_tickets');
      if (mounted) setState(() => rows = (r as List).map((x) => Map<String,dynamic>.from(x as Map)).toList());
    } catch (e) { if (mounted) sayOwnerError(context,e); }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> reply(Map x) async {
    final controller = TextEditingController();
    await showDialog<void>(context:context,builder:(d)=>AlertDialog(
      title:const Text('Ответить на обращение'),
      content:TextField(controller:controller,minLines:3,maxLines:6,decoration:const InputDecoration(hintText:'Ответ владельца')),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(d),child:const Text('Отмена')),
        FilledButton(onPressed:() async {
          try {
            await db.rpc('taxi_owner_reply_support',params:{'p_id':x['id'],'p_reply':controller.text,'p_close':false});
            if(d.mounted) Navigator.pop(d);
            await load();
          } catch(e) { if(mounted) sayOwnerError(context,e); }
        },child:const Text('Отправить'))
      ]));
    controller.dispose();
  }
  Future<void> close(Map x) async {
    try { await db.rpc('taxi_owner_close_support',params:{'p_id':x['id']}); await load(); }
    catch(e) { if(mounted) sayOwnerError(context,e); }
  }
  Future<void> del(Map x) async {
    if(await confirmOwnerDelete(context,'Удалить обращение?')!=true) return;
    try { await db.rpc('taxi_owner_delete_support',params:{'p_id':x['id']}); await load(); }
    catch(e) { if(mounted) sayOwnerError(context,e); }
  }
  @override Widget build(BuildContext c) => RefreshIndicator(
    onRefresh:load,
    child:ListView(padding:const EdgeInsets.all(16),children:[
      head('Поддержка','Обращения пассажиров и водителей'),
      if(busy||contactsBusy) const LinearProgressIndicator(),
      Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        const Text('Контакты диспетчера для клиентов и водителей',style:TextStyle(fontWeight:FontWeight.w900,fontSize:15)),
        TextField(controller:phoneController,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Телефон')),
        TextField(controller:whatsappController,decoration:const InputDecoration(labelText:'WhatsApp')),
        TextField(controller:telegramController,decoration:const InputDecoration(labelText:'Telegram')),
        const SizedBox(height:8),
        FilledButton.icon(onPressed:savingContacts?null:saveContacts,icon:const Icon(Icons.save),label:Text(savingContacts?'Сохранение…':'Сохранить')),
      ]))),
      if(rows.isEmpty&&!busy) const Card(child:Padding(padding:EdgeInsets.all(18),child:Center(child:Text('Новых обращений пока нет')))),
      ...rows.map((x)=>Card(
        child:Padding(
          padding:const EdgeInsets.all(12),
          child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('${x['sender_role']} · ${x['sender_name']??'Без имени'} · ${x['sender_phone']??''}',style:const TextStyle(fontWeight:FontWeight.bold)),
            Text((x['message']??'').toString()),
            if((x['admin_reply']??'').toString().isNotEmpty) Text('Ответ: ${x['admin_reply']}'),
            Text('Статус: ${x['status']}'),
            Wrap(children:[
              TextButton(onPressed:()=>reply(x),child:const Text('Ответить')),
              TextButton(onPressed:()=>close(x),child:const Text('Закрыть')),
              TextButton(onPressed:()=>del(x),child:const Text('Удалить'))
            ])
          ])
        )
      ))
    ])
  );
}
