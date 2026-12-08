import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DriverDocumentsPage extends StatefulWidget {
  const DriverDocumentsPage({super.key});
  @override State<DriverDocumentsPage> createState() => _DriverDocumentsPageState();
}
class _DriverDocumentsPageState extends State<DriverDocumentsPage> {
  static const navy = Color(0xFF10243A), gold = Color(0xFFFFD400);
  static const items = <String,String>{
    'license':'Водительское удостоверение',
    'registration':'Техпаспорт автомобиля',
    'car':'Фото автомобиля с госномером',
  };
  final picker = ImagePicker();
  final photos = <String,Uint8List>{};
  final quality = <String,String>{};
  bool busy = false;
  String? error;

  Future<String?> checkQuality(Uint8List bytes) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(bytes);
      image = (await codec.getNextFrame()).image;
      if (image.width < 600 || image.height < 400) return 'Низкое разрешение. Переснимите ближе.';
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return 'Не удалось проверить фото.';
      final pixels = data.buffer.asUint8List();
      final step = (image.width ~/ 180).clamp(1,12);
      double light = 0, edges = 0;
      int count = 0;
      for (int y=step; y<image.height-step; y+=step*2) {
        for (int x=step; x<image.width-step; x+=step*2) {
          int gray(int px,int py) {
            final i=(py*image.width+px)*4;
            return (pixels[i]*299+pixels[i+1]*587+pixels[i+2]*114)~/1000;
          }
          light += gray(x,y);
          edges += (gray(x+step,y)-gray(x-step,y)).abs();
          edges += (gray(x,y+step)-gray(x,y-step)).abs();
          count++;
        }
      }
      if (count==0) return 'Не удалось проверить фото.';
      light/=count; edges/=count*2;
      if (light<48) return 'Слишком темно. Переснимите при хорошем освещении.';
      if (light>218) return 'Слишком светло. Уберите блики.';
      if (edges<7) return 'Фото размыто. Зафиксируйте телефон и переснимите.';
      return null;
    } catch (_) {
      return 'Не удалось проверить фото.';
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  Future<void> takePhoto(String key) async {
    final file=await picker.pickImage(source:ImageSource.camera,maxWidth:2200,maxHeight:2200,imageQuality:88);
    if (file==null) return;
    final bytes=await file.readAsBytes();
    final issue=await checkQuality(bytes);
    if (!mounted) return;
    setState(() {
      quality[key]=issue??'Качество подходит';
      if (issue==null) { photos[key]=bytes; } else { photos.remove(key); }
    });
  }

  Future<void> submit() async {
    if (photos.length!=3) { setState(()=>error='Нужны все 3 фотографии.'); return; }
    final client=Supabase.instance.client;
    final uid=client.auth.currentUser?.id;
    if (uid==null) { setState(()=>error='Сессия водителя не найдена. Войдите повторно.'); return; }
    setState(() { busy=true; error=null; });
    try {
      final stamp=DateTime.now().microsecondsSinceEpoch;
      final paths=<String,String>{};
      for (final entry in photos.entries) {
        final name=switch(entry.key) {
          'license'=>'license',
          'registration'=>'registration',
          _=>'car',
        };
        final path='$uid/\${stamp}_$name.jpg';
        await client.storage.from('driver-docs').uploadBinary(
          path,entry.value,
          fileOptions:const FileOptions(contentType:'image/jpeg',upsert:true),
        );
        paths[entry.key]=path;
      }
      await client.rpc('taxi_driver_submit_documents',params:{
        'p_driver_license_front_url':paths['license'],
        'p_car_reg_front_url':paths['registration'],
        'p_car_photo_url':paths['car'],
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Фотографии отправлены на проверку автопарку.')));
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(()=>error='Не удалось отправить документы: $e');
    } finally {
      if (mounted) setState(()=>busy=false);
    }
  }

  @override Widget build(BuildContext context)=>Scaffold(
    backgroundColor:const Color(0xFFF5F6F8),
    appBar:AppBar(title:const Text('Документы и фотоконтроль'),backgroundColor:Colors.white,foregroundColor:navy,elevation:0),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Для выхода на линию нужны 3 чёткие фотографии. Снимайте документы целиком, без бликов и теней.',style:TextStyle(color:navy,height:1.4)),
      const SizedBox(height:14),
      for(final entry in items.entries)
        Card(color:Colors.white,margin:const EdgeInsets.only(bottom:12),child:Padding(
          padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text(entry.value,style:const TextStyle(fontWeight:FontWeight.w800,color:navy)),
            const SizedBox(height:10),
            if(photos[entry.key]!=null)
              ClipRRect(borderRadius:BorderRadius.circular(12),child:Image.memory(photos[entry.key]!,height:170,fit:BoxFit.cover))
            else
              Container(height:120,decoration:BoxDecoration(color:const Color(0xFFF0F2F5),borderRadius:BorderRadius.circular(12)),child:const Icon(Icons.photo_camera_outlined,size:42,color:Color(0xFF7A8795))),
            const SizedBox(height:8),
            Text(quality[entry.key]??'Фото ещё не сделано',style:TextStyle(
              color:quality[entry.key]=='Качество подходит'?Colors.green:(quality[entry.key]==null?Colors.blueGrey:Colors.red),
              fontWeight:FontWeight.w600)),
            const SizedBox(height:8),
            OutlinedButton.icon(onPressed:busy?null:()=>takePhoto(entry.key),icon:const Icon(Icons.camera_alt_outlined),
              label:Text(photos.containsKey(entry.key)?'Переснять':'Сфотографировать')),
          ]),
        )),
      if(error!=null) Padding(padding:const EdgeInsets.only(bottom:10),child:Text(error!,style:const TextStyle(color:Colors.red))),
      FilledButton(onPressed:busy||photos.length!=3?null:submit,
        style:FilledButton.styleFrom(backgroundColor:gold,foregroundColor:navy,padding:const EdgeInsets.symmetric(vertical:15)),
        child:busy?const SizedBox(width:20,height:20,child:CircularProgressIndicator(strokeWidth:2)):
          const Text('Отправить на проверку',style:TextStyle(fontWeight:FontWeight.w900))),
    ]),
  );
}
