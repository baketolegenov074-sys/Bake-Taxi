import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class DriverUiBuilderPage extends StatefulWidget {
  const DriverUiBuilderPage({super.key});

  @override
  State<DriverUiBuilderPage> createState() => _DriverUiBuilderPageState();
}

class _DriverUiBuilderPageState extends State<DriverUiBuilderPage> {
  static const _actions = <({String id, String title, String icon, String description})>[
    (id: 'orders', title: 'Заказы', icon: '▣', description: 'Открыть рабочий экран заказов'),
    (id: 'money', title: 'Доход', icon: '₸', description: 'Открыть доход и баланс'),
    (id: 'intercity', title: 'Межгород', icon: '⇄', description: 'Открыть междугородние заказы'),
    (id: 'profile', title: 'Профиль', icon: '●', description: 'Открыть кабинет водителя'),
  ];

  List<Map<String, dynamic>> _items = [];
  bool _loading = true;
  bool _saving = false;
  bool _loadedFromServer = false;
  String? _loadError;

  SupabaseClient get _db => Supabase.instance.client;

  List<Map<String, dynamic>> _defaults() => [
    {'id': 'orders', 'label': 'Заказы', 'action': 'orders', 'icon': '▣', 'visible': true},
    {'id': 'money', 'label': 'Доход', 'action': 'money', 'icon': '₸', 'visible': true},
    {'id': 'intercity', 'label': 'Межгород', 'action': 'intercity', 'icon': '⇄', 'visible': true},
    {'id': 'profile', 'label': 'Профиль', 'action': 'profile', 'icon': '●', 'visible': true},
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final row = await _db
          .from('taxi_driver_ui_config')
          .select('layout')
          .eq('config_id', true)
          .maybeSingle();
      final raw = row?['layout'];
      final parsed = raw is List
          ? raw.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList()
          : <Map<String, dynamic>>[];
      final valid = parsed.where((item) =>
          _actions.any((action) => action.id == item['action']) &&
          (item['id']?.toString().isNotEmpty ?? false)).toList();
      if (!valid.any((item) => item['action'] == 'orders')) {
        valid.insert(0, _defaults().first);
      }
      for (final item in valid) {
        if (item['action'] == 'orders') item['visible'] = true;
      }
      if (mounted) {
        setState(() {
          _items = valid.isEmpty ? _defaults() : valid;
          _loadedFromServer = row != null;
          _loading = false;
          _loadError = row == null
              ? 'Настройка на сервере ещё не создана. Примените миграцию 048.'
              : null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _items = _defaults();
          _loading = false;
          _loadError = 'Не удалось загрузить настройки: $error';
        });
      }
    }
  }

  ({String title, String icon}) _action(String id) {
    final item = _actions.firstWhere((action) => action.id == id, orElse: () => _actions.first);
    return (title: item.title, icon: item.icon);
  }

  Future<void> _editItem({Map<String, dynamic>? existing}) async {
    if (_items.length >= 5 && existing == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('На нижней панели можно разместить не более пяти кнопок.')),
      );
      return;
    }
    final labelController = TextEditingController(text: existing?['label']?.toString() ?? '');
    final iconController = TextEditingController(text: existing?['icon']?.toString() ?? '●');
    var actionId = existing?['action']?.toString() ?? 'orders';
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Новая кнопка' : 'Настроить кнопку'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: labelController,
                  maxLength: 18,
                  decoration: const InputDecoration(labelText: 'Название кнопки'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  value: actionId,
                  decoration: const InputDecoration(labelText: 'Действие кнопки'),
                  items: _actions.map((action) => DropdownMenuItem(
                    value: action.id,
                    child: Text(action.title),
                  )).toList(),
                  onChanged: (value) {
                    if (value != null) setDialogState(() {
                      actionId = value;
                      if (iconController.text.trim().isEmpty ||
                          _actions.any((action) => action.icon == iconController.text.trim())) {
                        iconController.text = _action(value).icon;
                      }
                    });
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: iconController,
                  maxLength: 3,
                  decoration: const InputDecoration(
                    labelText: 'Значок (1–3 символа)',
                    helperText: 'Например: ★, ☎, ₸, ⇄',
                  ),
                ),
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _actions.firstWhere((item) => item.id == actionId).description,
                    style: const TextStyle(color: Colors.black54, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Отмена')),
            FilledButton(
              onPressed: () {
                final label = labelController.text.trim();
                final icon = iconController.text.trim();
                if (label.isEmpty || icon.isEmpty) return;
                Navigator.pop(dialogContext, {
                  'label': label,
                  'action': actionId,
                  'icon': icon,
                });
              },
              child: const Text('Сохранить'),
            ),
          ],
        ),
      ),
    );
    labelController.dispose();
    iconController.dispose();
    if (result == null || !mounted) return;
    setState(() {
      if (existing == null) {
        _items.add({
          'id': 'custom_${DateTime.now().microsecondsSinceEpoch}',
          ...result,
          'visible': true,
        });
      } else {
        final index = _items.indexWhere((item) => item['id'] == existing['id']);
        if (index >= 0) _items[index] = {..._items[index], ...result};
      }
    });
  }

  void _removeItem(Map<String, dynamic> item) {
    if (item['action'] == 'orders') return;
    setState(() => _items.removeWhere((entry) => entry['id'] == item['id']));
  }

  Future<void> _save() async {
    if (!_loadedFromServer || _saving) return;
    if (!_items.any((item) => item['action'] == 'orders' && item['visible'] == true)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Кнопка «Заказы» должна оставаться на панели.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final uid = _db.auth.currentUser?.id;
      final row = await _db.from('taxi_driver_ui_config').update({
        'layout': _items,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
        'updated_by': uid,
      }).eq('config_id', true).select('config_id').maybeSingle();
      if (row == null) throw Exception('Сервер не подтвердил сохранение. Проверьте права владельца и миграцию 048.');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Макет сохранён. Водители получат его при следующей загрузке настроек.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось сохранить: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = _items.where((item) => item['visible'] != false).toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFEAF2FF),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, color: Color(0xFF245A9A)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Создавайте кнопки с любым названием и назначайте им уже работающие действия водителя. Новые возможности, которых ещё нет в APK, этим редактором не создаются.',
                  style: TextStyle(color: Color(0xFF183B63), height: 1.35),
                ),
              ),
            ],
          ),
        ),
        if (_loadError != null) ...[
          const SizedBox(height: 10),
          Text(_loadError!, style: const TextStyle(color: Colors.redAccent)),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            const Expanded(
              child: Text('Предпросмотр панели', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
            ),
            OutlinedButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Обновить'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF10243B),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            children: [
              const Row(
                children: [
                  Text('BAKE TAXI', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
                  Spacer(),
                  Icon(Icons.gps_fixed, color: Color(0xFF6BD59A), size: 17),
                  SizedBox(width: 5),
                  Text('GPS', style: TextStyle(color: Colors.white70, fontSize: 11)),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                height: 135,
                decoration: BoxDecoration(color: const Color(0xFF203B59), borderRadius: BorderRadius.circular(14)),
                child: const Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.map_outlined, color: Colors.white70, size: 38),
                    SizedBox(height: 6),
                    Text('Карта водителя', style: TextStyle(color: Colors.white70)),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(13)),
                child: Row(
                  children: [
                    for (final item in visible)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(item['icon']?.toString() ?? '●', style: const TextStyle(fontSize: 18)),
                              const SizedBox(height: 3),
                              Text(
                                item['label']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            const Expanded(
              child: Text('Кнопки водителя', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            FilledButton.icon(
              onPressed: _loading || _items.length >= 5 ? null : () => _editItem(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Создать'),
            ),
          ],
        ),
        const SizedBox(height: 5),
        const Text('Перетаскивайте кнопки за значок справа. Нажмите карандаш, чтобы изменить название, значок или действие.'),
        const SizedBox(height: 10),
        if (_loading) const Center(child: Padding(
          padding: EdgeInsets.all(20),
          child: CircularProgressIndicator(),
        )),
        if (!_loading)
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            itemCount: _items.length,
            onReorder: (oldIndex, newIndex) {
              setState(() {
                if (newIndex > oldIndex) newIndex--;
                final item = _items.removeAt(oldIndex);
                _items.insert(newIndex, item);
              });
            },
            itemBuilder: (context, index) {
              final item = _items[index];
              final required = item['action'] == 'orders';
              final isVisible = item['visible'] != false;
              final action = _action(item['action'].toString());
              return Card(
                key: ValueKey(item['id']),
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: const Color(0xFFEAF2FF),
                    child: Text(item['icon']?.toString() ?? action.icon),
                  ),
                  title: Text(item['label']?.toString() ?? action.title,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Действие: ${action.title}${required ? ' · обязательная кнопка' : ''}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Изменить',
                        onPressed: _loading ? null : () => _editItem(existing: item),
                        icon: const Icon(Icons.edit_outlined),
                      ),
                      IconButton(
                        tooltip: isVisible ? 'Скрыть' : 'Показать',
                        onPressed: required ? null : () => setState(() => item['visible'] = !isVisible),
                        icon: Icon(isVisible ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                      ),
                      IconButton(
                        tooltip: 'Удалить',
                        onPressed: required ? null : () => _removeItem(item),
                        icon: Icon(Icons.delete_outline, color: required ? Colors.black26 : Colors.redAccent),
                      ),
                      ReorderableDragStartListener(
                        index: index,
                        child: const Padding(
                          padding: EdgeInsets.all(8),
                          child: Icon(Icons.drag_handle, color: Colors.black54),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _loading || _saving || !_loadedFromServer ? null : _save,
          icon: _saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.cloud_upload_outlined),
          label: Text(_saving ? 'Сохранение…' : 'Сохранить и опубликовать'),
        ),
        const SizedBox(height: 8),
        const Text(
          'В APK уже есть действия «Заказы», «Доход», «Межгород» и «Профиль». Здесь меняется только набор кнопок, подписи и порядок. При недоступности настроек APK продолжает показывать стандартную панель.',
          style: TextStyle(color: Colors.black54, fontSize: 12, height: 1.35),
        ),
      ],
    );
  }
}
