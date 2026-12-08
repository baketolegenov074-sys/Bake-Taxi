import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'owner_admin_console.dart';

class DriverDocumentsPage extends StatefulWidget {
  const DriverDocumentsPage({super.key});
  @override State<DriverDocumentsPage> createState()=>_DriverDocumentsPageState();
}
class _DriverDocumentsPageState extends State<DriverDocumentsPage> with SingleTickerProviderStateMixin {
  final db=Supabase.instance.client;
  late final TabController tabs=TabController(length:2,vsync:this);
  List<Map<String,dynamic>> rows=[];
  bool busy=true;
  RealtimeChannel? channel;
  static const docs=< (String,String) >[
    ('driver_license_front_url','Водительское удостоверение'),
    ('car_reg_front_url','Техпаспорт автомобиля'),
    ('car_photo_url','Автомобиль с государственным номером'),
  ];
  @override void initState(){
    super.initState(); load();
    channel=db.channel('owner-driver-document-review')
      .onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'taxi_drivers',callback:(_)=>load()).subscribe();
  }
  @override void dispose(){tabs.dispose();if(channel!=null)db.removeChannel(channel!);super.dispose();}
  Future<void> load() async {
    try {
      final result=await db.rpc('taxi_owner_list_driver_documents');
      if(mounted)setState(()=>rows=(result as List).map((x)=>Map<String,dynamic>.from(x as Map)).toList());
    } catch(e) { if(mounted)sayOwnerError(context,e,action:'Загрузка документов'); }
    finally { if(mounted)setState(()=>busy=false); }
  }
  Future<String?> signedUrl(dynamic value) async {
    final path=(value??'').toString();
    if(path.isEmpty)return null;
    if(path.startsWith('https://'))return path;
    return db.storage.from('driver-docs').createSignedUrl(path,1800);
  }
  void viewPhoto(String title,String url) {
    Navigator.of(context).push(MaterialPageRoute(builder:(_)=>Scaffold(
      appBar:AppBar(title:Text(title)),
      body:Center(child:InteractiveViewer(minScale:0.6,maxScale:6,
        child:Image.network(url,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Text('Не удалось загрузить фотографию')))),
    )));
  }
  Future<void> decide(Map<String,dynamic> row,bool approve) async {
    String? reason;
    if(!approve){reason=await askAdminReason(context,title:'Причина отклонения документов');if(reason==null)return;}
    final pin=await askOwnerPin(context);if(pin==null)return;
    try {
      await db.rpc(approve?'taxi_owner_approve_driver_documents':'taxi_owner_reject_driver_documents',
        params:approve?{'p_pin':pin,'p_driver_id':row['user_id']}:{'p_pin':pin,'p_driver_id':row['user_id'],'p_reason':reason});
      await load();
      if(mounted)say(context,approve?'Документы одобрены':'Документы отклонены');
    } catch(e) { if(mounted)sayOwnerError(context,e,action:'Проверка документов'); }
  }
  Widget photoCard(Map<String,dynamic> row,(String,String) doc)=>FutureBuilder<String?>(
    future:signedUrl(row[doc.$1]),
    builder:(context,snapshot){
      final url=snapshot.data;
      return Card(color:const Color(0xFFF4F6F8),child:InkWell(
        onTap:url==null?null:()=>viewPhoto(doc.$2,url),
        child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          if(url!=null)
            ClipRRect(borderRadius:const BorderRadius.vertical(top:Radius.circular(12)),
              child:Image.network(url,height:155,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const SizedBox(height:155,child:Center(child:Text('Ошибка загрузки')))))
          else const SizedBox(height:155,child:Center(child:Icon(Icons.image_not_supported_outlined,size:34))),
          Padding(padding:const EdgeInsets.all(10),child:Text(
            snapshot.connectionState==ConnectionState.waiting?'Загрузка…':doc.$2,
            style:const TextStyle(fontWeight:FontWeight.w700,fontSize:12))),
        ]),
      ));
    },
  );
  Widget buildList(String status) {
    final visible=rows.where((row)=>row['verification_status']==status).toList();
    if(visible.isEmpty)return const Center(child:Text('Нет заявок'));
    return ListView(padding:const EdgeInsets.all(12),children:visible.map((row)=>Card(
      margin:const EdgeInsets.only(bottom:14),
      child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text((row['driver_name']??'Водитель').toString(),style:const TextStyle(fontWeight:FontWeight.w900,fontSize:18)),
        const SizedBox(height:4),
        Text('\${row['driver_phone']??'Телефон не указан'} · \${row['vehicle_plate']??'Номер не указан'}'),
        const SizedBox(height:10),
        LayoutBuilder(builder:(context,box)=>GridView.count(
          crossAxisCount:box.maxWidth>650?3:1,shrinkWrap:true,physics:const NeverScrollableScrollPhysics(),
          childAspectRatio:box.maxWidth>650?1.05:2.1,crossAxisSpacing:8,mainAxisSpacing:8,
          children:docs.map((doc)=>photoCard(row,doc)).toList())),
        if(status=='pending')...[
          const SizedBox(height:8),
          Wrap(spacing:8,children:[
            FilledButton.icon(onPressed:()=>decide(row,true),icon:const Icon(Icons.check_circle_outline),
              label:const Text('Одобрить'),style:FilledButton.styleFrom(backgroundColor:Colors.green,foregroundColor:Colors.white)),
            OutlinedButton.icon(onPressed:()=>decide(row,false),icon:const Icon(Icons.cancel_outlined),label:const Text('Отклонить')),
          ]),
        ],
      ])),
    )).toList());
  }
  @override Widget build(BuildContext context)=>Column(children:[
    Padding(padding:const EdgeInsets.fromLTRB(16,12,16,0),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      head('Фотоконтроль водителей','Проверка только трёх обязательных фотографий'),
      TabBar(controller:tabs,labelColor:ink,tabs:const[Tab(text:'Новые заявки'),Tab(text:'Одобрено')]),
    ])),
    if(busy)const LinearProgressIndicator(),
    Expanded(child:TabBarView(controller:tabs,children:[buildList('pending'),buildList('approved')])),
  ]);
}
