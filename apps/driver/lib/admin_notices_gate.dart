import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AdminNoticesGate extends StatefulWidget {
  const AdminNoticesGate({super.key, required this.child});
  final Widget child;
  @override State<AdminNoticesGate> createState()=>_AdminNoticesGateState();
}
class _AdminNoticesGateState extends State<AdminNoticesGate>{
  Timer? _timer;
  bool _blocked=false,_loading=false,_dialogOpen=false;
  String _blockReason='Доступ ограничен администрацией';
  double _surgeMultiplier=1;
  int _surgeBonus=0;
  String _surgeLabel='Обычный спрос';
  final Set<String> _shown=<String>{};
  @override void initState(){super.initState();WidgetsBinding.instance.addPostFrameCallback((_)=>_refresh());_timer=Timer.periodic(const Duration(seconds:30),(_)=>_refresh());}
  @override void dispose(){_timer?.cancel();super.dispose();}
  Future<void> _refresh()async{
    if(_loading||!mounted)return;_loading=true;
    try{
      final client=Supabase.instance.client;
      final raw=await client.rpc('taxi_user_get_admin_notices');
      final data=Map<String,dynamic>.from(raw as Map);
      if(!mounted)return;
      setState((){_blocked=data['blocked']==true;_blockReason=(data['block_reason']??'Доступ ограничен администрацией').toString();});
      final demand=await client.rpc('taxi_user_get_demand');
      if(mounted){final d=Map<String,dynamic>.from(demand as Map);setState((){_surgeMultiplier=(d['surge_multiplier'] as num?)?.toDouble()??1;_surgeBonus=(d['surge_bonus'] as num?)?.toInt()??0;_surgeLabel=(d['surge_label']??'Повышенный спрос').toString();});}
      if(!_blocked&&mounted)await _showNotices(client,data);
    }catch(_){
      // Notices are optional during network outages; the app remains usable.
    }finally{_loading=false;}
  }
  Future<void> _showNotices(SupabaseClient client,Map<String,dynamic> data)async{
    if(_dialogOpen||!mounted)return;
    final warnings=(data['warnings'] as List? ?? const []).cast<Map>();
    final announcements=(data['announcements'] as List? ?? const []).cast<Map>();
    for(final item in warnings){
      final id=(item['id']??'').toString();if(id.isEmpty||_shown.contains(id))continue;
      _shown.add(id);_dialogOpen=true;
      await showDialog<void>(context:context,barrierDismissible:false,builder:(c)=>AlertDialog(
        title:const Text('Предупреждение от администрации'),
        content:Text((item['reason']??'Ознакомьтесь с уведомлением парка').toString()),
        actions:[FilledButton(onPressed:()async{try{await client.rpc('taxi_user_ack_warning',params:{'p_warning_id':id});}catch(_){}if(c.mounted)Navigator.pop(c);},child:const Text('Ознакомлен'))],
      ));
      _dialogOpen=false;
      if(!mounted)return;
    }
    for(final item in announcements){
      final id=(item['id']??'').toString();if(id.isEmpty||_shown.contains(id))continue;
      _shown.add(id);_dialogOpen=true;
      await showDialog<void>(context:context,barrierDismissible:false,builder:(c)=>AlertDialog(
        title:Text((item['title']??'Объявление парка').toString()),
        content:SingleChildScrollView(child:Text((item['body']??'').toString())),
        actions:[FilledButton(onPressed:()async{try{await client.rpc('taxi_user_ack_announcement',params:{'p_announcement_id':id});}catch(_){}if(c.mounted)Navigator.pop(c);},child:const Text('Ознакомлен'))],
      ));
      _dialogOpen=false;
      if(!mounted)return;
    }
  }
  @override Widget build(BuildContext context){
    if(_blocked)return Scaffold(backgroundColor:const Color(0xFF101D2C),body:SafeArea(child:Center(child:Padding(
      padding:const EdgeInsets.all(28),child:Column(mainAxisSize:MainAxisSize.min,children:[
        const Icon(Icons.lock_rounded,color:Colors.orangeAccent,size:64),
        const SizedBox(height:18),const Text('ДОСТУП ЗАКРЫТ',style:TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.w900)),
        const SizedBox(height:12),Text(_blockReason,textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:16)),
      ]),
    ))));
    return Stack(children:[
      widget.child,
      if(_surgeMultiplier>1||_surgeBonus>0)Positioned(left:10,right:10,top:MediaQuery.paddingOf(context).top+6,child:Material(
        elevation:4,borderRadius:BorderRadius.circular(14),color:const Color(0xFFFFF1C2),
        child:Padding(padding:const EdgeInsets.symmetric(horizontal:14,vertical:9),child:Text(
          '$_surgeLabel · ×${_surgeMultiplier.toStringAsFixed(2)} · бонус ${_surgeBonus} ₸',
          textAlign:TextAlign.center,style:const TextStyle(fontWeight:FontWeight.w800,color:Color(0xFF674900)),
        )),
      )),
    ]);
  }
}
