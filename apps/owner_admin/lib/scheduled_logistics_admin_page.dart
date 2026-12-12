import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:bake_shared/bake_shared.dart';

extension _ScheduledFirstOrNull<T> on Iterable<T> { T? get firstOrNull { final it=iterator; return it.moveNext()?it.current:null; } }

class ScheduledLogisticsAdminPage extends StatefulWidget {
  const ScheduledLogisticsAdminPage({super.key,required this.pinProvider});
  final String Function() pinProvider;
  @override State<ScheduledLogisticsAdminPage> createState()=>_ScheduledLogisticsAdminPageState();
}

class _ScheduledLogisticsAdminPageState extends State<ScheduledLogisticsAdminPage> with SingleTickerProviderStateMixin {
  final _repo=ScheduledLogisticsRepository();
  final _db=Supabase.instance.client;
  List<ScheduledCity> _cities=[];
  List<ScheduledDirection> _directions=[];
  List<Map<String,dynamic>> _queue=[],_trips=[],_zones=[],_drivers=[],_schedules=[];
  bool _loading=true;
  String _filter='Все';

  @override void initState(){super.initState();_load();}
  void _message(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s)));}
  Future<void> _load()async{
    try{
      final r=await Future.wait<dynamic>([_repo.cities(),_repo.directions(),_repo.adminQueue(),_repo.adminTrips(),_repo.adminZones(),_repo.adminDrivers(),_repo.adminSchedules()]);
      if(!mounted)return;
      setState((){_cities=r[0] as List<ScheduledCity>;_directions=r[1] as List<ScheduledDirection>;_queue=r[2] as List<Map<String,dynamic>>;_trips=r[3] as List<Map<String,dynamic>>;_zones=r[4] as List<Map<String,dynamic>>;_drivers=r[5] as List<Map<String,dynamic>>;_schedules=r[6] as List<Map<String,dynamic>>;_loading=false;});
    }catch(e){if(mounted)setState(()=>_loading=false);_message('Ошибка загрузки логистики: $e');}
  }
  String _city(String? id)=>_cities.where((x)=>x.id==id).map((x)=>x.name).firstOrNull??'Город не выбран';
  String _zone(String? id)=>_zones.where((x)=>x['id'].toString()==id).map((x)=>(x['name']??'').toString()).firstOrNull??'Без сектора';
  String _driver(String? id)=>_drivers.where((x)=>x['user_id'].toString()==id).map((x)=>(x['driver_name']??x['driver_phone']??id??'Водитель').toString()).firstOrNull??'Водитель';
  String _parcelStatus(String s)=>switch(s){'awaiting_collection'=>'Ожидает сбора','collection_day'=>'День сбора','prepared'=>'Подготовлена','assigned_to_trip'=>'Назначена в рейс','in_transit'=>'В пути','at_door'=>'У двери','delivered'=>'Получена','failed_delivery'=>'Не доставлена','returning'=>'Возврат','returned'=>'Возвращена','cancelled'=>'Отменена',_=>s};
  List<Map<String,dynamic>> get _filteredQueue=>_queue.where((p)=>_filter=='Все'||p['status']==_filter).toList();

  Future<void> _assignZone(Map<String,dynamic> parcel)async{
    final options=_zones.where((z)=>z['city_id']==parcel['destination_city_id']&&z['is_enabled']!=false).toList();
    if(options.isEmpty){_message('Сначала создайте геозону для этого города');return;}
    String zoneId=options.first['id'].toString();
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,setD)=>AlertDialog(
      title:const Text('Назначить сектор'),
      content:DropdownButtonFormField<String>(value:zoneId,items:options.map((z)=>DropdownMenuItem(value:z['id'].toString(),child:Text(z['name'].toString()))).toList(),onChanged:(v)=>setD(()=>zoneId=v??zoneId)),
      actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Сохранить'))],
    )));
    if(ok==true){try{await _repo.assignZone(widget.pinProvider(),parcel['id'].toString(),zoneId);await _load();}catch(e){_message('Не удалось назначить сектор: $e');}}
  }

  Future<void> _createTrip()async{
    if(_cities.isEmpty||_drivers.isEmpty){_message('Нет городов или проверенных водителей');return;}
    String cityId=_cities.first.id,driverId=_drivers.first['user_id'].toString();
    String? zoneId;
    final selected=<String>{};
    DateTime departure=DateTime.now().add(const Duration(days:1));
    final firstSchedule=_schedules.where((s)=>s['city_id']==cityId).firstOrNull;
    final firstTime=(firstSchedule?['departure_time']??'08:00').toString().split(':');
    departure=DateTime(departure.year,departure.month,departure.day,int.tryParse(firstTime[0])??8,firstTime.length>1?(int.tryParse(firstTime[1])??0):0);
    final eligible=_queue.where((p)=>['awaiting_collection','collection_day','prepared'].contains(p['status'])).toList();
    if(eligible.isEmpty){_message('Очередь пока пуста');return;}
    final ok=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(context,setDialogState){
      final candidates=eligible.where((p)=>p['destination_city_id']==cityId&&(zoneId==null||p['zone_id']==zoneId)).toList();
      return AlertDialog(
        title:const Text('Создать рейс'),
        content:SizedBox(width:520,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
          DropdownButtonFormField<String>(value:cityId,decoration:const InputDecoration(labelText:'Город доставки'),items:_cities.map((c)=>DropdownMenuItem(value:c.id,child:Text(c.name))).toList(),onChanged:(v)=>setDialogState((){cityId=v??cityId;zoneId=null;final schedule=_schedules.where((s)=>s['city_id']==cityId).firstOrNull;final t=(schedule?['departure_time']??'08:00').toString().split(':');departure=DateTime(departure.year,departure.month,departure.day,int.tryParse(t[0])??8,t.length>1?(int.tryParse(t[1])??0):0);})),
          const SizedBox(height:8),
          DropdownButtonFormField<String>(value:zoneId,decoration:const InputDecoration(labelText:'Геозона / сектор'),items:[const DropdownMenuItem<String>(value:null,child:Text('Все сектора')),..._zones.where((z)=>z['city_id']==cityId).map((z)=>DropdownMenuItem(value:z['id'].toString(),child:Text(z['name'].toString())))],onChanged:(v)=>setDialogState(()=>zoneId=v)),
          const SizedBox(height:8),
          DropdownButtonFormField<String>(value:driverId,decoration:const InputDecoration(labelText:'Водитель'),items:_drivers.map((d)=>DropdownMenuItem(value:d['user_id'].toString(),child:Text((d['driver_name']??d['driver_phone']??'Водитель').toString()))).toList(),onChanged:(v)=>setDialogState(()=>driverId=v??driverId)),
          ListTile(contentPadding:EdgeInsets.zero,title:Text('Выезд: ${departure.toLocal().toString().substring(0,16)}'),trailing:const Icon(Icons.schedule),onTap:()async{final date=await showDatePicker(context:context,initialDate:departure.isBefore(DateTime.now())?DateTime.now():departure,firstDate:DateTime.now(),lastDate:DateTime.now().add(const Duration(days:60)));if(date==null)return;final time=await showTimePicker(context:context,initialTime:TimeOfDay.fromDateTime(departure));if(time!=null)setDialogState(()=>departure=DateTime(date.year,date.month,date.day,time.hour,time.minute));}),
          const Divider(),
          Align(alignment:Alignment.centerLeft,child:Text('Посылки: ${candidates.length}',style:const TextStyle(fontWeight:FontWeight.w800))),
          ...candidates.map((p)=>CheckboxListTile(dense:true,contentPadding:EdgeInsets.zero,value:selected.contains(p['id'].toString()),title:Text((p['recipient_name']??'Получатель').toString()),subtitle:Text((p['recipient_address']??'').toString(),maxLines:2,overflow:TextOverflow.ellipsis),onChanged:(v)=>setDialogState(()=>v==true?selected.add(p['id'].toString()):selected.remove(p['id'].toString())))),
        ]))),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:const Text('Отмена')),FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(dialogContext,true),child:Text('Назначить ${selected.length}'))],
      );
    }));
    if(ok!=true)return;
    try{
      final schedule=_schedules.where((s)=>s['city_id']==cityId).firstOrNull;
      await _repo.createTrip(pin:widget.pinProvider(),cityId:cityId,zoneId:zoneId,driverId:driverId,scheduleId:schedule?['id']?.toString(),departureAt:departure,parcelIds:selected.toList());
      await _load();_message('Рейс создан и назначен водителю');
    }catch(e){_message('Не удалось создать рейс: $e');}
  }

  Future<void> _addCity()async{
    final name=TextEditingController(),region=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Добавить город'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:name,decoration:const InputDecoration(labelText:'Название города')),TextField(controller:region,decoration:const InputDecoration(labelText:'Область / регион'))]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Добавить'))]));
    if(ok==true&&name.text.trim().isNotEmpty){try{await _repo.addCity(name.text.trim(),region.text.trim());final city=await _db.from('scheduled_cities').select('id').eq('name',name.text.trim()).single();await _repo.saveSchedule({'city_id':city['id'],'timezone':'Asia/Almaty','active_weekdays':[1,2,3,4,5,6,7],'collection_cutoff_time':'18:00','departure_time':'08:00','delivery_window_start':'09:00','delivery_window_end':'20:00','is_enabled':true});await _load();}catch(e){_message('Ошибка: $e');}}
    name.dispose();region.dispose();
  }
  Future<void> _addDirection()async{
    if(_cities.length<1)return;
    String from=_cities.first.id,to=_cities.first.id;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,setD)=>AlertDialog(title:const Text('Добавить направление'),content:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(value:from,decoration:const InputDecoration(labelText:'Откуда'),items:_cities.map((x)=>DropdownMenuItem(value:x.id,child:Text(x.name))).toList(),onChanged:(v)=>setD(()=>from=v??from)),
      DropdownButtonFormField<String>(value:to,decoration:const InputDecoration(labelText:'Куда'),items:_cities.map((x)=>DropdownMenuItem(value:x.id,child:Text(x.name))).toList(),onChanged:(v)=>setD(()=>to=v??to)),
    ]),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Создать'))])));
    if(ok==true){try{await _db.from('scheduled_directions').upsert({'origin_city_id':from,'destination_city_id':to,'is_enabled':false,'display_message':'Скоро включится'},onConflict:'origin_city_id,destination_city_id');await _load();}catch(e){_message('Ошибка: $e');}}
  }
  Future<void> _addZone()async{
    if(_cities.isEmpty)return;
    String cityId=_cities.first.id;final name=TextEditingController(),polygon=TextEditingController();
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,setD)=>AlertDialog(title:const Text('Добавить геозону'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(value:cityId,items:_cities.map((x)=>DropdownMenuItem(value:x.id,child:Text(x.name))).toList(),onChanged:(v)=>setD(()=>cityId=v??cityId)),
      TextField(controller:name,decoration:const InputDecoration(labelText:'Название сектора')),
      TextField(controller:polygon,maxLines:4,decoration:const InputDecoration(labelText:'GeoJSON Polygon (необязательно)',hintText:'{"type":"Polygon","coordinates":[[[долгота,широта],...]]}')),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Сохранить'))])));
    if(ok==true&&name.text.trim().isNotEmpty){try{await _repo.addZone(cityId,name.text.trim(),polygon.text);await _load();}catch(e){_message('GeoJSON или зона некорректны: $e');}}
    name.dispose();polygon.dispose();
  }
  Future<void> _editSchedule(Map<String,dynamic>? schedule,ScheduledCity city)async{
    final cutoff=TextEditingController(text:(schedule?['collection_cutoff_time']??'18:00').toString().substring(0,5));
    final departure=TextEditingController(text:(schedule?['departure_time']??'08:00').toString().substring(0,5));
    final start=TextEditingController(text:(schedule?['delivery_window_start']??'09:00').toString().substring(0,5));
    final end=TextEditingController(text:(schedule?['delivery_window_end']??'20:00').toString().substring(0,5));
    bool enabled=schedule?['is_enabled']!=false;
    final ok=await showDialog<bool>(context:context,builder:(c)=>StatefulBuilder(builder:(c,setD)=>AlertDialog(title:Text('Расписание · ${city.name}'),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      TextField(controller:cutoff,decoration:const InputDecoration(labelText:'Закрытие дня сбора (ЧЧ:ММ)')),
      TextField(controller:departure,decoration:const InputDecoration(labelText:'Отправка рейса (ЧЧ:ММ)')),
      TextField(controller:start,decoration:const InputDecoration(labelText:'Начало доставки')),
      TextField(controller:end,decoration:const InputDecoration(labelText:'Окончание доставки')),
      SwitchListTile(value:enabled,title:const Text('Расписание активно'),onChanged:(v)=>setD(()=>enabled=v)),
    ])),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Сохранить'))])));
    if(ok==true){try{await _repo.saveSchedule({'city_id':city.id,'timezone':'Asia/Almaty','active_weekdays':[1,2,3,4,5,6,7],'collection_cutoff_time':cutoff.text,'departure_time':departure.text,'delivery_window_start':start.text,'delivery_window_end':end.text,'is_enabled':enabled});await _load();}catch(e){_message('Ошибка расписания: $e');}}
    for(final c in [cutoff,departure,start,end]){c.dispose();}
  }

  @override Widget build(BuildContext context)=>_loading?const Center(child:CircularProgressIndicator()):DefaultTabController(length:4,child:Column(children:[
    const Material(color:Colors.white,child:TabBar(isScrollable:true,tabs:[Tab(text:'Посылки'),Tab(text:'Рейсы'),Tab(text:'Города и зоны'),Tab(text:'Расписание')])),
    Expanded(child:TabBarView(children:[
      _queueTab(),_tripsTab(),_citiesTab(),_scheduleTab(),
    ])),
  ]));

  Widget _queueTab()=>RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(14),children:[
    Row(children:[const Expanded(child:Text('Очередь плановых посылок',style:TextStyle(fontWeight:FontWeight.w900,fontSize:18))),IconButton(onPressed:_load,icon:const Icon(Icons.refresh))]),
    DropdownButtonFormField<String>(value:_filter,decoration:const InputDecoration(labelText:'Фильтр статуса'),items:['Все','awaiting_collection','collection_day','prepared','assigned_to_trip','in_transit','at_door','delivered','failed_delivery'].map((s)=>DropdownMenuItem(value:s,child:Text(s=='Все'?'Все':_parcelStatus(s)))).toList(),onChanged:(v)=>setState(()=>_filter=v??'Все')),
    const SizedBox(height:8),
    FilledButton.icon(onPressed:_createTrip,icon:const Icon(Icons.route),label:const Text('Сформировать рейс из очереди')),
    const SizedBox(height:8),
    if(_filteredQueue.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('Посылок нет')),
    ..._filteredQueue.map((p)=>Card(child:Column(children:[
      ListTile(
        leading:const Icon(Icons.inventory_2_outlined),
        title:Text((p['recipient_name']??'Получатель').toString(),style:const TextStyle(fontWeight:FontWeight.w800)),
        subtitle:Text('${_city(p['destination_city_id']?.toString())} · ${_zone(p['zone_id']?.toString())}\n${p['recipient_address']??''}\nСбор: ${p['collection_date']??'—'}',maxLines:4,overflow:TextOverflow.ellipsis),
        isThreeLine:true,trailing:Text(_parcelStatus((p['status']??'').toString()),style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700)),
      ),
      if(['awaiting_collection','collection_day','prepared'].contains(p['status']))
        Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>_assignZone(p),icon:const Icon(Icons.grid_view,size:16),label:const Text('Назначить сектор'))),
    ]))),
  ]));

  Widget _tripsTab()=>RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(14),children:[
    Row(children:[const Expanded(child:Text('Назначенные рейсы',style:TextStyle(fontWeight:FontWeight.w900,fontSize:18))),IconButton(onPressed:_load,icon:const Icon(Icons.refresh))]),
    ..._trips.map((t)=>Card(child:ListTile(leading:const Icon(Icons.local_shipping_outlined),title:Text(_city(t['city_id']?.toString()),style:const TextStyle(fontWeight:FontWeight.w800)),subtitle:Text('${_zone(t['zone_id']?.toString())} · ${_driver(t['driver_id']?.toString())}\n${t['departure_at']??''}'),isThreeLine:true,trailing:Text((t['status']??'').toString())))),
  ]));

  Widget _citiesTab()=>RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(14),children:[
    Wrap(spacing:8,runSpacing:8,children:[
      OutlinedButton.icon(onPressed:_addCity,icon:const Icon(Icons.add_location_alt),label:const Text('Город')),
      OutlinedButton.icon(onPressed:_addDirection,icon:const Icon(Icons.alt_route),label:const Text('Направление')),
      OutlinedButton.icon(onPressed:_addZone,icon:const Icon(Icons.map_outlined),label:const Text('Геозона')),
    ]),
    const Text('Города',style:TextStyle(fontWeight:FontWeight.w900,fontSize:17)),
    ..._cities.map((c)=>Card(child:SwitchListTile(value:c.isEnabled,title:Text(c.name,style:const TextStyle(fontWeight:FontWeight.w800)),subtitle:Text(c.isEnabled?'Заказы доступны':'Скоро включится'),onChanged:(v)async{try{await _repo.setCityEnabled(c.id,v);await _load();}catch(e){_message('Ошибка: $e');}}))),
    const SizedBox(height:12),const Text('Направления',style:TextStyle(fontWeight:FontWeight.w900,fontSize:17)),
    ..._directions.map((d)=>Card(child:SwitchListTile(value:d.isEnabled,title:Text('${_city(d.originCityId)} → ${_city(d.destinationCityId)}'),subtitle:Text(d.isEnabled?'Доступно':'Скоро включится'),onChanged:(v)async{try{await _repo.setDirectionEnabled(d.id,v);await _load();}catch(e){_message('Ошибка: $e');}}))),
    const SizedBox(height:12),const Text('Геозоны',style:TextStyle(fontWeight:FontWeight.w900,fontSize:17)),
    ..._zones.map((z)=>Card(child:ListTile(leading:const Icon(Icons.grid_view),title:Text((z['name']??'').toString()),subtitle:Text(_city(z['city_id']?.toString())),trailing:Icon(z['polygon_geojson']==null?Icons.edit_location_alt_outlined:Icons.check_circle,color:z['polygon_geojson']==null?Colors.orange:Colors.green)))),
  ]));

  Widget _scheduleTab()=>RefreshIndicator(onRefresh:_load,child:ListView(padding:const EdgeInsets.all(14),children:[
    const Text('Время дня сбора и отправки рейсов',style:TextStyle(fontSize:18,fontWeight:FontWeight.w900)),
    ..._cities.map((c){final s=_schedules.where((x)=>x['city_id']==c.id).firstOrNull;return Card(child:ListTile(leading:const Icon(Icons.schedule),title:Text(c.name,style:const TextStyle(fontWeight:FontWeight.w800)),subtitle:Text(s==null?'Расписание не задано':'Сбор до ${s['collection_cutoff_time']} · выезд ${s['departure_time']} · ${s['is_enabled']==true?'активно':'выключено'}'),trailing:IconButton(icon:const Icon(Icons.edit),onPressed:()=>_editSchedule(s,c))));}),
  ]));
}
