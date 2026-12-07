import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'owner_admin_console.dart';

class DriverDocumentsPage extends StatefulWidget {
  const DriverDocumentsPage({super.key});
  @override State<DriverDocumentsPage> createState() => _DriverDocumentsPageState();
}

class _DriverDocumentsPageState extends State<DriverDocumentsPage> {
  final db = Supabase.instance.client;
  List<Map<String,dynamic>> rows = [];
  bool busy = true;
  RealtimeChannel? channel;

  static const docs = <(String,String)>[
    ('driver_license_front_url','Водительское удостоверение · лицевая сторона'),
    ('driver_license_back_url','Водительское удостоверение · обратная сторона'),
    ('car_reg_front_url','Техпаспорт · лицевая сторона'),
    ('car_reg_back_url','Техпаспорт · обратная сторона'),
    ('car_photo_url','Автомобиль с государственным номером'),
  ];

  @override void initState() {
    super.initState();
    load();
    channel = db.channel('owner-driver-document-review')
      .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public',
        table: 'taxi_drivers', callback: (_) => load()).subscribe();
  }

  @override void dispose() {
    if (channel != null) db.removeChannel(channel!);
    super.dispose();
  }

  Future<void> load() async {
    try {
      final result = await db.rpc('taxi_owner_list_driver_documents');
      if (mounted) setState(() => rows = (result as List)
        .map((x) => Map<String,dynamic>.from(x as Map))
        .where((x) => x['verification_status'] == 'pending').toList());
    } catch (e) {
      if (mounted) sayOwnerError(context, e, action: 'Загрузка документов');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<String?> signedUrl(dynamic value) async {
    final path = (value ?? '').toString();
    if (path.isEmpty) return null;
    if (path.startsWith('https://')) return path;
    final result = await db.storage.from('driver-docs').createSignedUrl(path, 1800);
    return result;
  }

  void viewPhoto(String title, String url) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(child: InteractiveViewer(
        minScale: 0.6, maxScale: 5,
        child: Image.network(url, fit: BoxFit.contain,
          errorBuilder: (_,__,___) => const Text('Не удалось загрузить фотографию')),
      )),
    )));
  }

  Future<void> decide(Map<String,dynamic> row, bool approve) async {
    String? reason;
    if (!approve) {
      reason = await askAdminReason(context, title: 'Причина отклонения документов');
      if (reason == null) return;
    }
    final pin = await askOwnerPin(context);
    if (pin == null) return;
    try {
      await db.rpc(approve ? 'taxi_owner_approve_driver_documents' : 'taxi_owner_reject_driver_documents',
        params: approve
          ? {'p_pin': pin, 'p_driver_id': row['user_id']}
          : {'p_pin': pin, 'p_driver_id': row['user_id'], 'p_reason': reason});
      await load();
      if (mounted) say(context, approve ? 'Документы одобрены' : 'Документы отклонены');
    } catch (e) {
      if (mounted) sayOwnerError(context, e, action: 'Проверка документов');
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: load,
    child: ListView(padding: const EdgeInsets.all(16), children: [
      head('Документы водителей', 'Новые заявки · просмотр фотографий с увеличением'),
      if (busy) const LinearProgressIndicator(),
      if (!busy && rows.isEmpty) const Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: Text('Новых заявок нет')),
      ),
      ...rows.map((row) => Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.person_pin_circle, size: 34, color: ink),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((row['driver_name'] ?? 'Водитель').toString(),
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                Text('${row['driver_phone'] ?? 'Телефон не указан'} · ${row['vehicle_plate'] ?? 'Номер не указан'}'),
              ])),
              const Chip(label: Text('На проверке'), backgroundColor: Color(0xFFFFE8B0)),
            ]),
            Text('${row['vehicle_make'] ?? ''} · ${row['vehicle_color'] ?? ''}'),
            const SizedBox(height: 8),
            ...docs.map((doc) => FutureBuilder<String?>(
              future: signedUrl(row[doc.$1]),
              builder: (context, snapshot) {
                final url = snapshot.data;
                return Card(
                  color: const Color(0xFFF5F7FA),
                  child: ListTile(
                    leading: const Icon(Icons.photo_camera_back_rounded, color: ink, size: 30),
                    title: Text(doc.$2, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                    subtitle: Text(snapshot.connectionState == ConnectionState.waiting
                      ? 'Загрузка…' : (url == null ? 'Фото отсутствует' : 'Нажмите для просмотра и увеличения')),
                    trailing: const Icon(Icons.zoom_in),
                    onTap: url == null ? null : () => viewPhoto(doc.$2, url),
                  ),
                );
              },
            )),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              FilledButton.icon(
                onPressed: () => decide(row, true),
                icon: const Icon(Icons.check_circle_outline),
                label: const Text('Одобрить'),
                style: FilledButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
              ),
              OutlinedButton.icon(
                onPressed: () => decide(row, false),
                icon: const Icon(Icons.cancel_outlined),
                label: const Text('Отклонить'),
              ),
            ]),
          ]),
        ),
      )),
    ]),
  );
}
