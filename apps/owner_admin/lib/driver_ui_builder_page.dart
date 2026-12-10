import 'package:flutter/material.dart';

class DriverUiBuilderPage extends StatefulWidget {
  const DriverUiBuilderPage({super.key});

  @override
  State<DriverUiBuilderPage> createState() => _DriverUiBuilderPageState();
}

class _DriverUiBuilderPageState extends State<DriverUiBuilderPage> {
  static const _lockedIds = {'orders', 'online', 'active_order'};
  static const _catalog = <({String id, String title, IconData icon})>[
    (id: 'orders', title: 'Заказы', icon: Icons.local_taxi_rounded),
    (id: 'money', title: 'Доход', icon: Icons.account_balance_wallet_rounded),
    (id: 'intercity', title: 'Межгород', icon: Icons.route_rounded),
    (id: 'profile', title: 'Профиль', icon: Icons.person_rounded),
    (id: 'support', title: 'Поддержка', icon: Icons.support_agent_rounded),
    (id: 'navigation', title: 'Навигация', icon: Icons.navigation_rounded),
    (id: 'online', title: 'Выход на линию', icon: Icons.power_settings_new_rounded),
    (id: 'active_order', title: 'Действия заказа', icon: Icons.assignment_turned_in_rounded),
  ];

  late List<String> _items = ['orders', 'money', 'intercity', 'profile', 'online'];
  final Set<String> _hidden = {};

  ({String id, String title, IconData icon}) _definition(String id) =>
      _catalog.firstWhere((item) => item.id == id);

  Future<void> _addFunction() async {
    final available = _catalog.where((item) => !_items.contains(item.id)).toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Все доступные элементы уже добавлены')),
      );
      return;
    }
    final selected = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(
              title: Text('Добавить функцию', style: TextStyle(fontWeight: FontWeight.w800)),
              subtitle: Text('Каталог заранее реализованных функций'),
            ),
            ...available.map((item) => ListTile(
              leading: Icon(item.icon),
              title: Text(item.title),
              trailing: const Icon(Icons.add_circle_outline),
              onTap: () => Navigator.pop(sheetContext, item.id),
            )),
          ],
        ),
      ),
    );
    if (selected != null && mounted) setState(() => _items.add(selected));
  }

  void _toggleVisibility(String id, bool visible) {
    setState(() {
      if (visible) {
        _hidden.remove(id);
      } else {
        _hidden.add(id);
      }
    });
  }

  void _resetDraft() {
    setState(() {
      _items = ['orders', 'money', 'intercity', 'profile', 'online'];
      _hidden.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final visibleItems = _items.where((id) => !_hidden.contains(id)).toList();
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
                  'Это отдельный редактор макета. Перестановка, скрытие и добавление здесь пока работают как предварительный просмотр; публикация на телефоны водителей подключается отдельным серверным этапом.',
                  style: TextStyle(color: Color(0xFF183B63), height: 1.35),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            const Expanded(
              child: Text('Экран водителя', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            ),
            OutlinedButton.icon(
              onPressed: _resetDraft,
              icon: const Icon(Icons.restart_alt, size: 18),
              label: const Text('Сбросить'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Center(
          child: Container(
            width: 310,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF10243B),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: const Color(0xFF263F5C), width: 5),
              boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 18, offset: Offset(0, 8))],
            ),
            child: Column(
              children: [
                Container(
                  width: 58,
                  height: 5,
                  decoration: BoxDecoration(color: Colors.white30, borderRadius: BorderRadius.circular(8)),
                ),
                const SizedBox(height: 16),
                const Row(
                  children: [
                    Text('BAKE TAXI', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 1)),
                    Spacer(),
                    Icon(Icons.gps_fixed, color: Color(0xFF6BD59A), size: 17),
                    SizedBox(width: 5),
                    Text('GPS', style: TextStyle(color: Colors.white70, fontSize: 11)),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  height: 175,
                  decoration: BoxDecoration(
                    color: const Color(0xFF203B59),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.map_outlined, color: Colors.white70, size: 42),
                        SizedBox(height: 7),
                        Text('Карта водителя', style: TextStyle(color: Colors.white70)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 7,
                  runSpacing: 7,
                  children: [
                    for (final id in visibleItems.where((id) => id != 'online' && id != 'active_order'))
                      _PreviewChip(item: _definition(id)),
                  ],
                ),
                if (visibleItems.contains('online')) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    decoration: BoxDecoration(color: const Color(0xFF287B52), borderRadius: BorderRadius.circular(12)),
                    child: const Text('Выйти на линию', textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                  ),
                ],
                if (visibleItems.contains('active_order')) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(color: const Color(0xFF245A9A), borderRadius: BorderRadius.circular(12)),
                    child: const Text('Действия активного заказа', textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            const Expanded(
              child: Text('Элементы интерфейса', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            ),
            FilledButton.icon(
              onPressed: _addFunction,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Добавить'),
            ),
          ],
        ),
        const SizedBox(height: 5),
        const Text('Перетаскивайте строки за значок справа, чтобы менять порядок.',
          style: TextStyle(color: Colors.black54)),
        const SizedBox(height: 10),
        if (_items.isEmpty)
          const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('Добавьте функцию из каталога.'))),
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
            final id = _items[index];
            final item = _definition(id);
            final locked = _lockedIds.contains(id);
            final isVisible = !_hidden.contains(id);
            return Card(
              key: ValueKey(id),
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: const Color(0xFFEAF2FF),
                  child: Icon(item.icon, color: const Color(0xFF245A9A)),
                ),
                title: Text(item.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(locked ? 'Обязательный элемент' : 'Можно скрыть или удалить'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: isVisible ? 'Скрыть в макете' : 'Показать в макете',
                      onPressed: locked ? null : () => _toggleVisibility(id, !isVisible),
                      icon: Icon(isVisible ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                    ),
                    if (!locked)
                      IconButton(
                        tooltip: 'Удалить из макета',
                        onPressed: () => setState(() {
                          _items.remove(id);
                          _hidden.remove(id);
                        }),
                        icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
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
        const SizedBox(height: 10),
        const Text(
          'Обязательные элементы нельзя удалить или скрыть. Настройки этого макета пока не отправляются в приложение водителя.',
          style: TextStyle(color: Colors.black54, fontSize: 12, height: 1.35),
        ),
      ],
    );
  }
}

class _PreviewChip extends StatelessWidget {
  const _PreviewChip({required this.item});
  final ({String id, String title, IconData icon}) item;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
    decoration: BoxDecoration(color: const Color(0xFF284969), borderRadius: BorderRadius.circular(10)),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(item.icon, color: Colors.white, size: 18),
        const SizedBox(height: 4),
        Text(item.title, style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700)),
      ],
    ),
  );
}
