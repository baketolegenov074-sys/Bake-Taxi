import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:bake_shared/bake_shared.dart';

class ScheduledDeliveryDriverPage extends StatefulWidget {
  const ScheduledDeliveryDriverPage({super.key});
  @override State<ScheduledDeliveryDriverPage> createState()=>_ScheduledDeliveryDriverPageState();
}

class _ScheduledDeliveryDriverPageState extends State<ScheduledDeliveryDriverPage> {
  final _repo=ScheduledLogisticsRepository();
  final _optimizer=ScheduledRouteOptimizer();
  List<Map<String,dynamic>> _trips=[];
  final Map<String,List<Map<String,dynamic>>> _stops={};
  bool _loading=true;
  String? _workingTrip;
  RealtimeChannel? _channel;

  @override void initState(){super.initState();_load();_channel=Supabase.instance.client.channel('scheduled-driver-live')
    .onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'scheduled_parcels',callback:(_)=>_load())
    .onPostgresChanges(event:PostgresChangeEvent.all,schema:'public',table:'scheduled_trips',callback:(_)=>_load()).subscribe();}
  @override void dispose(){if(_channel!=null)Supabase.instance.client.removeChannel(_channel!);super.dispose();}
  void _message(String value){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(value)));}
  Future<void> _load()async{
    try{
      final trips=await _repo.driverTrips();_stops.clear();
      for(final t in trips){_stops[t['id'].toString()]=await _repo.tripStops(t['id'].toString());}
      if(mounted)setState(()=>_trips=trips);
    }catch(e){_message('Не удалось загрузить рейсы: $e');}
    finally{if(mounted)setState(()=>_loading=false);}
  }
  ScheduledParcel? _parcel(Map<String,dynamic> stop){
    final raw=stop['scheduled_parcels'];if(raw is! Map)return null;
    return ScheduledParcel.fromMap(Map<String,dynamic>.from(raw));
  }
  String _status(String s)=>switch(s){
    'awaiting_collection'=>'Ожидает сбора','collection_day'=>'День сбора','prepared'=>'Подготовлена',
    'assigned_to_trip'=>'Назначена в рейс','in_transit'=>'В пути','at_door'=>'Вы на месте — ждём клиента',
    'delivered'=>'Получена клиентом','failed_delivery'=>'Не доставлена',_=>s};
  Future<void> _optimize(String tripId,{bool showMessage=true})async{
    final rows=_stops[tripId]??[];
    final parcels=rows.map(_parcel).whereType<ScheduledParcel>().toList();
    if(parcels.isEmpty)return;
    if(parcels.any((p)=>p.recipientLat==null||p.recipientLng==null)){
      if(showMessage)_message('Для части адресов нет GPS. Порядок остановок оставлен диспетчером.');
      return;
    }
    try{
      final position=await Geolocator.getCurrentPosition();
      final result=await _optimizer.optimize(startLat:position.latitude,startLng:position.longitude,parcels:parcels);
      if(result==null)return;
      await _repo.saveRoute(tripId,result);
      await _load();
      if(showMessage)_message('Маршрут оптимизирован: ${result.orderedParcels.length} остановок · ${result.distanceKm.toStringAsFixed(1)} км');
    }catch(e){if(showMessage)_message('Не удалось оптимизировать маршрут: $e');}
  }
  Future<void> _start(Map<String,dynamic> trip)async{
    final id=trip['id'].toString();setState(()=>_workingTrip=id);
    try{
      await _optimize(id,showMessage:false);
      await _repo.startTrip(id);await _load();_message('Рейс начат');
    }catch(e){_message('Не удалось начать рейс: $e');}
    finally{if(mounted)setState(()=>_workingTrip=null);}
  }
  Future<void> _arrive(String parcelId)async{
    try{await _repo.arrive(parcelId);await _load();_message('Прибытие отмечено. Клиент получил уведомление.');}
    catch(e){_message('Не удалось отметить прибытие: $e');}
  }
  Future<void> _failure(String parcelId)async{
    final controller=TextEditingController();
    final reason=await showDialog<String>(context:context,builder:(c)=>AlertDialog(
      title:const Text('Причина недоставки'),
      content:TextField(controller:controller,autofocus:true,maxLines:3,decoration:const InputDecoration(hintText:'Клиента нет, неверный адрес…')),
      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:const Text('Отмена')),FilledButton(onPressed:()=>Navigator.pop(c,controller.text.trim()),child:const Text('Сохранить'))],
    ));
    controller.dispose();if(reason==null||reason.trim().length<3)return;
    try{await _repo.reportFailure(parcelId,reason);await _load();_message('Причина недоставки сохранена');}
    catch(e){_message('Ошибка: $e');}
  }
  Future<void> _navigateTrip(List<Map<String,dynamic>> stops)async{
    final parcels=stops.map(_parcel).whereType<ScheduledParcel>().where((p)=>p.recipientLat!=null&&p.recipientLng!=null).toList();
    if(parcels.length<2){_message('Для общего маршрута нужны GPS-координаты минимум двух адресов');return;}
    try{
      final current=await Geolocator.getCurrentPosition();
      final destination=parcels.last;
      final waypoints=parcels.take(parcels.length-1).map((p)=>'${p.recipientLat},${p.recipientLng}').join('|');
      final uri=Uri.https('www.google.com','/maps/dir/',{
        'api':'1','origin':'${current.latitude},${current.longitude}',
        'destination':'${destination.recipientLat},${destination.recipientLng}',
        'waypoints':waypoints,'travelmode':'driving',
      });
      if(!await launchUrl(uri,mode:LaunchMode.externalApplication))_message('Не удалось открыть маршрут');
    }catch(e){_message('Не удалось определить текущее местоположение: $e');}
  }
  Future<void> _navigate(ScheduledParcel parcel)async{
    if(parcel.recipientLat==null||parcel.recipientLng==null){_message('У адреса нет GPS-координат');return;}
    final uri=Uri.parse('https://www.google.com/maps/dir/?api=1&destination=${parcel.recipientLat},${parcel.recipientLng}&travelmode=driving');
    if(!await launchUrl(uri,mode:LaunchMode.externalApplication))_message('Не удалось открыть навигацию');
  }

  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Плановые рейсы'),actions:[IconButton(onPressed:_load,icon:const Icon(Icons.refresh))]),
    body:_loading?const Center(child:CircularProgressIndicator()):RefreshIndicator(onRefresh:_load,child:ListView(
      padding:const EdgeInsets.all(14),children:[
        const Card(child:Padding(padding:EdgeInsets.all(14),child:Text('Здесь отображаются только назначенные вам плановые рейсы. После прибытия клиент сам подтверждает получение посылки.',style:TextStyle(fontWeight:FontWeight.w600)))),
        if(_trips.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Center(child:Text('Плановых рейсов пока нет'))),
        ..._trips.map((trip){
          final id=trip['id'].toString();final status=(trip['status']??'').toString();final stops=_stops[id]??[];
          return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Рейс · ${trip['service_date']??''}',style:const TextStyle(fontSize:17,fontWeight:FontWeight.w900)),
            Text('Выезд: ${trip['departure_at']??'—'}'),
            Text('Статус: $status · Посылок: ${stops.length}'),
            if((trip['total_distance_km'] as num?)!=null)Text('Маршрут: ${(trip['total_distance_km'] as num).toStringAsFixed(1)} км'),
            if(stops.length>1)Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>_navigateTrip(stops),icon:const Icon(Icons.map_outlined),label:const Text('Открыть весь маршрут'))),
            if(status=='assigned'||status=='ready')Padding(padding:const EdgeInsets.only(top:10),child:SizedBox(width:double.infinity,child:FilledButton.icon(
              onPressed:_workingTrip==id?null:()=>_start(trip),icon:const Icon(Icons.play_arrow),label:Text(_workingTrip==id?'Подготовка маршрута…':'Оптимизировать и начать рейс')))),
            const Divider(height:22),
            ...stops.map((stop){
              final p=_parcel(stop);if(p==null)return const SizedBox.shrink();
              final parcelStatus=p.status;
              return Padding(padding:const EdgeInsets.only(bottom:12),child:Container(
                padding:const EdgeInsets.all(12),decoration:BoxDecoration(color:const Color(0xFFF5F7FA),borderRadius:BorderRadius.circular(14)),
                child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Row(children:[CircleAvatar(radius:14,child:Text('${stop['stop_order']??'—'}',style:const TextStyle(fontSize:11))),const SizedBox(width:8),Expanded(child:Text(p.recipientName,style:const TextStyle(fontWeight:FontWeight.w800))),Text(_status(parcelStatus),style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700))]),
                  const SizedBox(height:5),Text(p.recipientAddress),Text(p.recipientPhone,style:const TextStyle(color:Colors.black54)),
                  Wrap(spacing:8,children:[
                    TextButton.icon(onPressed:()=>_navigate(p),icon:const Icon(Icons.navigation,size:17),label:const Text('Навигация')),
                    if(status=='in_progress'&&parcelStatus=='in_transit')FilledButton.tonal(onPressed:()=>_arrive(p.id),child:const Text('Я на месте')),
                    if(status=='in_progress'&&(parcelStatus=='at_door'||parcelStatus=='in_transit'))TextButton(onPressed:()=>_failure(p.id),child:const Text('Не доставлена')),
                  ]),
                  if(parcelStatus=='at_door')const Text('Ожидается подтверждение клиента. Не закрывайте посылку самостоятельно.',style:TextStyle(color:Colors.deepOrange,fontSize:12)),
                  if(p.failureReason!=null&&p.failureReason!.isNotEmpty)Text('Причина: ${p.failureReason}'),
                ]),
              ));
            }),
          ])));
        }),
      ])),
  );
}
