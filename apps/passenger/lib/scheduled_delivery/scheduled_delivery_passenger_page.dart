import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:bake_shared/bake_shared.dart';

class ScheduledDeliveryPassengerPage extends StatefulWidget {
  const ScheduledDeliveryPassengerPage({super.key});
  @override State<ScheduledDeliveryPassengerPage> createState()=>_ScheduledDeliveryPassengerPageState();
}

class _ScheduledDeliveryPassengerPageState extends State<ScheduledDeliveryPassengerPage> {
  final _repo=ScheduledLogisticsRepository();
  final _senderName=TextEditingController(),_senderPhone=TextEditingController(),_senderAddress=TextEditingController();
  final _recipientName=TextEditingController(),_recipientPhone=TextEditingController(),_recipientAddress=TextEditingController();
  final _description=TextEditingController(),_weight=TextEditingController(),_volume=TextEditingController();
  List<ScheduledCity> _cities=[];
  List<ScheduledDirection> _directions=[];
  List<Map<String,dynamic>> _parcels=[];
  String? _originId,_destinationId;
  double? _lat,_lng;
  bool _loading=true,_saving=false,_locating=false;
  RealtimeChannel? _channel;

  @override void initState(){super.initState();_load();_channel=Supabase.instance.client.channel('scheduled-customer-${Supabase.instance.client.auth.currentUser?.id??'guest'}')
    .onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'scheduled_parcels',callback:(_)=>_loadParcels())
    .onPostgresChanges(event:PostgresChangeEvent.insert,schema:'public',table:'scheduled_notifications',callback:(payload){
      final row=payload.newRecord;
      if(row['event_type']=='driver_arrived'&&mounted){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Водитель прибыл. Выйдите к двери или свяжитесь с водителем.'),duration:Duration(seconds:8)));
      }
      _loadParcels();
    }).subscribe();}
  @override void dispose(){if(_channel!=null)Supabase.instance.client.removeChannel(_channel!);for(final c in [_senderName,_senderPhone,_senderAddress,_recipientName,_recipientPhone,_recipientAddress,_description,_weight,_volume]){c.dispose();}super.dispose();}

  Future<void> _load()async{
    try{
      final values=await Future.wait([_repo.cities(),_repo.directions(),_repo.myParcels()]);
      if(!mounted)return;
      _cities=values[0] as List<ScheduledCity>;_directions=values[1] as List<ScheduledDirection>;_parcels=values[2] as List<Map<String,dynamic>>;
      final active=_cities.where((c)=>c.isEnabled).toList();
      _originId??=active.isEmpty?null:active.first.id;
      _destinationId??=_originId;
      setState(()=>_loading=false);
    }catch(e){if(mounted)setState(()=>_loading=false);_message('Не удалось загрузить плановую доставку: $e');}
  }
  Future<void> _loadParcels()async{try{final rows=await _repo.myParcels();if(mounted)setState(()=>_parcels=rows);}catch(_){}}
  void _message(String value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));}
  ScheduledDirection? get _selectedDirection{
    for(final d in _directions){if(d.originCityId==_originId&&d.destinationCityId==_destinationId)return d;}
    return null;
  }
  bool get _canOrder=>_selectedDirection?.isEnabled==true&&_cities.any((c)=>c.id==_originId&&c.isEnabled)&&_cities.any((c)=>c.id==_destinationId&&c.isEnabled);

  Future<void> _locate()async{
    setState(()=>_locating=true);
    try{
      if(!await Geolocator.isLocationServiceEnabled())throw Exception('Включите геолокацию');
      var permission=await Geolocator.checkPermission();
      if(permission==LocationPermission.denied)permission=await Geolocator.requestPermission();
      if(permission==LocationPermission.denied||permission==LocationPermission.deniedForever)throw Exception('Нет доступа к геолокации');
      final p=await Geolocator.getCurrentPosition();
      setState((){_lat=p.latitude;_lng=p.longitude;});
      _message('Координаты получателя добавлены');
    }catch(e){_message(e.toString().replaceFirst('Exception: ',''));}
    finally{if(mounted)setState(()=>_locating=false);}
  }

  Future<void> _create()async{
    if(!_canOrder){_message('Это направление пока недоступно');return;}
    if(_senderName.text.trim().length<2||_senderPhone.text.trim().length<7||_senderAddress.text.trim().length<5||
      _recipientName.text.trim().length<2||_recipientPhone.text.trim().length<7||_recipientAddress.text.trim().length<5){
      _message('Заполните отправителя, получателя и оба адреса');return;
    }
    setState(()=>_saving=true);
    try{
      await _repo.createParcel(originCityId:_originId!,destinationCityId:_destinationId!,directionId:_selectedDirection!.id,
        senderName:_senderName.text.trim(),senderPhone:_senderPhone.text.trim(),senderAddress:_senderAddress.text.trim(),
        recipientName:_recipientName.text.trim(),recipientPhone:_recipientPhone.text.trim(),recipientAddress:_recipientAddress.text.trim(),
        recipientLat:_lat,recipientLng:_lng,description:_description.text.trim(),
        weightKg:double.tryParse(_weight.text.replaceAll(',','.')),volumeM3:double.tryParse(_volume.text.replaceAll(',','.')));
      _senderAddress.clear();_recipientAddress.clear();_description.clear();_weight.clear();_volume.clear();_lat=null;_lng=null;
      await _loadParcels();_message('Посылка добавлена в ближайший день сбора');
    }catch(e){_message('Не удалось создать заказ: $e');}
    finally{if(mounted)setState(()=>_saving=false);}
  }

  Future<void> _confirm(Map<String,dynamic> parcel)async{
    try{await _repo.confirmDelivery(parcel['id'].toString());await _loadParcels();_message('Получение подтверждено');}
    catch(e){_message('Не удалось подтвердить получение: $e');}
  }
  String _status(String s)=>switch(s){
    'awaiting_collection'=>'Ожидает дня сбора','collection_day'=>'День сбора','prepared'=>'Подготовлена к отправке',
    'assigned_to_trip'=>'Назначен рейс','in_transit'=>'В пути','at_door'=>'Водитель на месте',
    'delivered'=>'Получена','failed_delivery'=>'Не доставлена','returning'=>'Возврат','returned'=>'Возвращена','cancelled'=>'Отменена',_=>s};

  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Плановая доставка до двери')),
    body:_loading?const Center(child:CircularProgressIndicator()):RefreshIndicator(onRefresh:_load,child:ListView(
      padding:const EdgeInsets.all(16),children:[
        Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Text('Отправить заранее',style:TextStyle(fontSize:19,fontWeight:FontWeight.w900)),
          const SizedBox(height:6),
          const Text('Заказы собираются по расписанию и отправляются общим рейсом. Получатель забирает посылку у двери.',style:TextStyle(color:Colors.black54)),
          const SizedBox(height:14),
          DropdownButtonFormField<String>(value:_originId,decoration:const InputDecoration(labelText:'Город отправления'),items:_cities.map((c)=>DropdownMenuItem(value:c.id,enabled:c.isEnabled,child:Text(c.isEnabled?c.name:'${c.name} — скоро включится'))).toList(),onChanged:(v)=>setState(()=>_originId=v)),
          const SizedBox(height:10),
          DropdownButtonFormField<String>(value:_destinationId,decoration:const InputDecoration(labelText:'Город доставки'),items:_cities.map((c)=>DropdownMenuItem(value:c.id,enabled:c.isEnabled,child:Text(c.isEnabled?c.name:'${c.name} — скоро включится'))).toList(),onChanged:(v)=>setState(()=>_destinationId=v)),
          if(_selectedDirection!=null&&!_selectedDirection!.isEnabled)const Padding(padding:EdgeInsets.only(top:8),child:Text('Скоро включится — заказ пока недоступен',style:TextStyle(color:Colors.orange,fontWeight:FontWeight.w700))),
          const SizedBox(height:14),
          const Text('Отправитель',style:TextStyle(fontWeight:FontWeight.w800)),
          TextField(controller:_senderName,decoration:const InputDecoration(labelText:'Имя отправителя')),
          TextField(controller:_senderPhone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Телефон отправителя')),
          TextField(controller:_senderAddress,decoration:const InputDecoration(labelText:'Адрес отправления')),
          const SizedBox(height:12),
          const Text('Получатель',style:TextStyle(fontWeight:FontWeight.w800)),
          TextField(controller:_recipientName,decoration:const InputDecoration(labelText:'Имя получателя')),
          TextField(controller:_recipientPhone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Телефон получателя')),
          TextField(controller:_recipientAddress,decoration:const InputDecoration(labelText:'Домашний адрес доставки')),
          OutlinedButton.icon(onPressed:_locating?null:_locate,icon:const Icon(Icons.my_location),label:Text(_locating?'Определяем…':_lat==null?'Добавить GPS (если вы на адресе получателя)':'GPS получателя добавлен')),
          TextField(controller:_description,decoration:const InputDecoration(labelText:'Описание посылки (необязательно)')),
          Row(children:[Expanded(child:TextField(controller:_weight,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Вес, кг'))),const SizedBox(width:10),Expanded(child:TextField(controller:_volume,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Объём, м³')))]),
          const SizedBox(height:14),
          SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:_saving||!_canOrder?null:_create,icon:const Icon(Icons.inventory_2_outlined),label:Text(_saving?'Создание…':'Оформить плановую доставку'))),
          const SizedBox(height:6),
          const Text('День сбора назначается автоматически по расписанию города.',style:TextStyle(fontSize:12,color:Colors.black54)),
        ]))),
        const SizedBox(height:12),
        const Text('Мои плановые посылки',style:TextStyle(fontSize:18,fontWeight:FontWeight.w900)),
        if(_parcels.isEmpty)const Padding(padding:EdgeInsets.all(18),child:Text('Пока нет плановых посылок')),
        ..._parcels.map((p){
          final status=(p['status']??'').toString();
          return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text((p['recipient_address']??'Адрес не указан').toString(),style:const TextStyle(fontWeight:FontWeight.w800)),
            Text('Получатель: ${p['recipient_name']??'—'} · ${p['recipient_phone']??''}'),
            Text('Сбор: ${p['collection_date']??'—'}'),
            const SizedBox(height:6),
            Text(_status(status),style:TextStyle(fontWeight:FontWeight.w800,color:status=='at_door'?Colors.deepOrange:status=='delivered'?Colors.green:const Color(0xFF10243A))),
            if(status=='at_door')Padding(padding:const EdgeInsets.only(top:8),child:SizedBox(width:double.infinity,child:FilledButton(onPressed:()=>_confirm(p),child:const Text('Подтвердить получение')))),
            if((p['failure_reason']??'').toString().isNotEmpty)Text('Причина: ${p['failure_reason']}'),
          ])));
        }),
      ])),
  );
}
