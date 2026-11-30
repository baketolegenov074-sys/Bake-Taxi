import 'package:flutter/material.dart';
import 'package:jibek_shared/jibek_shared.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'permissions/startup_permissions.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeJibekSupabase();
  runApp(const BakeTaxiOwnerApp());
}

const _ink = Color(0xFF172B3A);
const _muted = Color(0xFF718096);
const _yellow = Color(0xFFFFC928);
const _surface = Color(0xFFF5F7FA);

class BakeTaxiOwnerApp extends StatelessWidget {
  const BakeTaxiOwnerApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        builder: (context, child) {
          final systemScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(0.85, 1.05);
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(systemScale)),
            child: child ?? const SizedBox.shrink(),
          );
        },
        title: 'Bake Taxi Админ',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          scaffoldBackgroundColor: _surface,
          colorScheme: ColorScheme.fromSeed(seedColor: _yellow, brightness: Brightness.light,
            surface: Colors.white, primary: _ink),
          appBarTheme: const AppBarTheme(backgroundColor: _surface, foregroundColor: _ink,
            elevation: 0, centerTitle: false),
          cardTheme: CardThemeData(color: Colors.white, elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
          inputDecorationTheme: InputDecorationTheme(
            filled: true, fillColor: _surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
        home: const OwnerAuthGate(),
      );
}


class OwnerAuthGate extends StatefulWidget {
  const OwnerAuthGate({super.key});
  @override
  State<OwnerAuthGate> createState() => _OwnerAuthGateState();
}

class _OwnerAuthGateState extends State<OwnerAuthGate> {
  bool _checking = true;
  bool _authorized = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null || (user.email ?? '').toLowerCase() != 'baketolegenov074@gmail.com') {
      if (mounted) setState(() { _authorized = false; _checking = false; });
      return;
    }
    try {
      await client.rpc('claim_taxi_owner_admin');
      final row = await client.from('taxi_admins')
          .select('user_id').eq('user_id', user.id).maybeSingle();
      if (mounted) setState(() {
        _authorized = row != null;
        _checking = false;
        _error = row == null ? 'Администратор не зарегистрирован на сервере.' : null;
      });
    } catch (error) {
      if (mounted) setState(() { _authorized = false; _checking = false; _error = error.toString(); });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_authorized) return const OwnerShell();
    return OwnerEmailLogin(error: _error, onSignedIn: _check);
  }
}

class OwnerEmailLogin extends StatefulWidget {
  const OwnerEmailLogin({required this.onSignedIn, this.error, super.key});
  final VoidCallback onSignedIn;
  final String? error;
  @override
  State<OwnerEmailLogin> createState() => _OwnerEmailLoginState();
}

class _OwnerEmailLoginState extends State<OwnerEmailLogin> {
  final _code = TextEditingController();
  bool _sent = false;
  bool _busy = false;
  String? _message;

  @override
  void dispose() { _code.dispose(); super.dispose(); }

  Future<void> _sendCode() async {
    setState(() { _busy = true; _message = null; });
    try {
      await Supabase.instance.client.auth.signInWithOtp(
        email: 'baketolegenov074@gmail.com',
        shouldCreateUser: false,
      );
      if (mounted) setState(() { _sent = true; _message = 'Код отправлен на baketolegenov074@gmail.com'; });
    } catch (error) {
      if (mounted) setState(() => _message = 'Ошибка отправки: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _verifyCode() async {
    final code = _code.text.trim();
    if (code.length != 6) {
      setState(() => _message = 'Введите 6 цифр из письма');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      await Supabase.instance.client.auth.verifyOTP(
        email: 'baketolegenov074@gmail.com',
        token: code,
        type: OtpType.email,
      );
      widget.onSignedIn();
    } catch (error) {
      if (mounted) setState(() => _message = 'Код не принят: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(child: Center(child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Icon(Icons.admin_panel_settings_rounded, size: 64, color: _ink),
          const SizedBox(height: 18),
          const Text('BAKE TAXI', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900, color: _ink)),
          const SizedBox(height: 6),
          const Text('Вход владельца по коду из email', textAlign: TextAlign.center,
            style: TextStyle(color: _muted)),
          const SizedBox(height: 24),
          if (!_sent)
            FilledButton(
              onPressed: _busy ? null : _sendCode,
              style: FilledButton.styleFrom(backgroundColor: _yellow, foregroundColor: _ink,
                minimumSize: const Size.fromHeight(52)),
              child: Text(_busy ? 'Отправка…' : 'Получить код на email'),
            )
          else ...[
            TextField(controller: _code, keyboardType: TextInputType.number,
              maxLength: 6, decoration: const InputDecoration(labelText: 'Код из письма')),
            const SizedBox(height: 10),
            FilledButton(
              onPressed: _busy ? null : _verifyCode,
              style: FilledButton.styleFrom(backgroundColor: _yellow, foregroundColor: _ink,
                minimumSize: const Size.fromHeight(52)),
              child: Text(_busy ? 'Проверка…' : 'Войти'),
            ),
            TextButton(onPressed: _busy ? null : _sendCode, child: const Text('Отправить код повторно')),
          ],
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, textAlign: TextAlign.center, style: const TextStyle(color: _ink)),
          ],
          if (widget.error != null) ...[
            const SizedBox(height: 12),
            Text(widget.error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
          ],
        ]),
      ),
    ))),
  );
}

class OwnerShell extends StatefulWidget {
  const OwnerShell({super.key});
  @override
  State<OwnerShell> createState() => _OwnerShellState();
}

class _OwnerShellState extends State<OwnerShell> {
  int tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      requestBakeTaxiPermissions();
    });
  }
  final pages = const [OverviewPage(), DriversPage(), OrdersPage(), TariffsPage(), CashSosPage()];
  final labels = const ['Обзор', 'Водители', 'Заказы', 'Тарифы', 'Касса / SOS'];
  final icons = const [Icons.dashboard_rounded, Icons.groups_rounded, Icons.receipt_long_rounded,
    Icons.tune_rounded, Icons.account_balance_wallet_rounded];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Bake Taxi', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 21)),
        Text('КАБИНЕТ ВЛАДЕЛЬЦА • ШЫМКЕНТ',
          style: TextStyle(fontSize: 10, letterSpacing: 1.1, color: _muted)),
      ]),
      actions: [IconButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Сервер владельца пока не подключён'))),
        icon: const Icon(Icons.sync_rounded))],
    ),
    body: SafeArea(child: IndexedStack(index: tab, children: pages)),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab, onDestinationSelected: (v) => setState(() => tab = v),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      destinations: List.generate(5, (i) => NavigationDestination(
        icon: Icon(icons[i]), label: labels[i])),
    ),
  );
}

class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {this.subtitle, super.key});
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Text(title, style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w900, color: _ink)),
    if (subtitle != null) ...[const SizedBox(height: 5), Text(subtitle!, style: const TextStyle(color: _muted))],
  ]);
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10, top: 22),
    child: Text(text, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: _ink)));
}

class InfoBanner extends StatelessWidget {
  const InfoBanner(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: const Color(0xFFFFF5D9), borderRadius: BorderRadius.circular(16)),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Icon(Icons.info_outline_rounded, color: Color(0xFF9A6B00)),
      const SizedBox(width: 10), Expanded(child: Text(text, style: const TextStyle(color: Color(0xFF755514), height: 1.35))),
    ]));
}

class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    const PageTitle('Обзор', subtitle: 'Диспетчерская Bake Taxi'),
    const SizedBox(height: 18),
    const InfoBanner('Показатели и автомобили появятся после подключения рабочего API. Сейчас реальные данные не поступают.'),
    const SizedBox(height: 16),
    const Wrap(spacing: 10, runSpacing: 10, children: [
      MetricTile('Выручка за день', '— ₸', Icons.payments_outlined),
      MetricTile('Комиссия сервиса', '— ₸', Icons.percent_rounded),
      MetricTile('Водителей на линии', '—', Icons.local_taxi_rounded),
      MetricTile('Активных заказов', '—', Icons.route_rounded),
    ]),
    const SectionTitle('Карта Шымкента'),
    Container(height: 220, decoration: BoxDecoration(color: const Color(0xFFE9EEF2),
      borderRadius: BorderRadius.circular(22)),
      child: const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.map_outlined, size: 42, color: _muted),
        SizedBox(height: 8), Text('Карта и GPS водителей не подключены', style: TextStyle(color: _muted)),
      ]))),
    const SizedBox(height: 12),
    FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: _yellow, foregroundColor: _ink,
      minimumSize: const Size.fromHeight(52)),
      onPressed: () => _notice(context, 'Создание заказа станет доступно после подключения API заказов'),
      icon: const Icon(Icons.add), label: const Text('Создать заказ по телефону', style: TextStyle(fontWeight: FontWeight.w800))),
    const SectionTitle('Требуют внимания'),
    const EmptyPanel(icon: Icons.inbox_outlined, title: 'Новых заявок пока нет',
      detail: 'Заявки водителей и запросы на пополнение появятся здесь после подключения сервера.'),
  ]);
}

class MetricTile extends StatelessWidget {
  const MetricTile(this.title, this.value, this.icon, {super.key});
  final String title, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => SizedBox(width: (MediaQuery.sizeOf(context).width - 46) / 2,
    child: Card(child: Padding(padding: const EdgeInsets.all(15), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, color: const Color(0xFFB18400)), const SizedBox(height: 12),
        Text(value, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: _ink)),
        Text(title, style: const TextStyle(fontSize: 12, color: _muted)),
      ]))));
}

class DriversPage extends StatefulWidget {
  const DriversPage({super.key});
  @override
  State<DriversPage> createState() => _DriversPageState();
}

class _DriversPageState extends State<DriversPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _drivers = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) throw Exception('Нет сессии Supabase');
      final admin = await client.from('taxi_admins')
          .select('user_id').eq('user_id', user.id).maybeSingle();
      if (admin == null) {
        throw Exception('Нет прав администратора. ID аккаунта: ${user.id}');
      }
      final rows = await client.from('taxi_drivers')
          .select().order('updated_at', ascending: false);
      if (!mounted) return;
      setState(() => _drivers = List<Map<String, dynamic>>.from(rows));
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _setApproval(String userId, String status) async {
    try {
      await Supabase.instance.client.from('taxi_drivers').update({
        'approval_status': status,
        'is_online': false,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('user_id', userId);
      await _load();
    } catch (error) {
      if (mounted) _notice(context, 'Ошибка: $error');
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: ListView(padding: const EdgeInsets.all(18), children: [
      const PageTitle('Водители', subtitle: 'Заявки и подтверждение доступа'),
      const SizedBox(height: 16),
      if (_loading) const Center(child: CircularProgressIndicator()),
      if (_error != null) InfoBanner(_error!),
      if (!_loading && _error == null && _drivers.isEmpty)
        const EmptyPanel(icon: Icons.groups_outlined, title: 'Заявок пока нет',
          detail: 'Новые анкеты водителей появятся здесь. Потяните вниз для обновления.'),
      ..._drivers.map((driver) {
        final status = driver['approval_status']?.toString() ?? 'pending';
        final userId = driver['user_id'].toString();
        final services = (driver['services'] as List<dynamic>? ?? const []).join(', ');
        return Card(margin: const EdgeInsets.only(bottom: 10), child: Padding(
          padding: const EdgeInsets.all(14), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(userId, style: const TextStyle(fontWeight: FontWeight.w800, color: _ink)),
              const SizedBox(height: 5),
              Text('Статус: $status', style: const TextStyle(color: _muted)),
              Text('Услуги: ${services.isEmpty ? 'не выбраны' : services}',
                style: const TextStyle(color: _muted)),
              if (status != 'approved') Align(alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => _setApproval(userId, 'approved'),
                  child: const Text('Одобрить'),
                )),
              if (status == 'approved') Align(alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => _setApproval(userId, 'rejected'),
                  child: const Text('Отклонить доступ'),
                )),
            ],
          ),
        ));
      }),
    ]),
  );
}

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});
  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _orders = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final client = Supabase.instance.client;
      final user = client.auth.currentUser;
      if (user == null) throw Exception('Нет сессии Supabase');
      final admin = await client.from('taxi_admins')
          .select('user_id').eq('user_id', user.id).maybeSingle();
      if (admin == null) {
        throw Exception('Нет прав администратора. ID аккаунта: ${user.id}');
      }
      final rows = await client.from('taxi_orders')
          .select().order('created_at', ascending: false).limit(100);
      if (!mounted) return;
      setState(() => _orders = List<Map<String, dynamic>>.from(rows));
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: ListView(padding: const EdgeInsets.all(18), children: [
      const PageTitle('Заказы', subtitle: 'Все категории и статусы из Supabase'),
      const SizedBox(height: 16),
      if (_loading) const Center(child: CircularProgressIndicator()),
      if (_error != null) InfoBanner(_error!),
      if (!_loading && _error == null && _orders.isEmpty)
        const EmptyPanel(icon: Icons.receipt_long_outlined, title: 'Заказов пока нет',
          detail: 'Создайте тестовый заказ в приложении пассажира. Потяните вниз для обновления.'),
      ..._orders.map((order) {
        final pickup = Map<String, dynamic>.from(order['pickup'] as Map);
        final destination = Map<String, dynamic>.from(order['destination'] as Map);
        return Card(margin: const EdgeInsets.only(bottom: 10), child: ListTile(
          leading: const Icon(Icons.local_taxi_rounded, color: _ink),
          title: Text('${order['service']} · ${order['status']}',
            style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${pickup['address'] ?? 'Начало'} → ${destination['address'] ?? 'Конец'}\n'
            'Пассажир: ${order['passenger_id']}\nВодитель: ${order['driver_id'] ?? 'не назначен'}',
            maxLines: 4, overflow: TextOverflow.ellipsis),
          isThreeLine: true,
        ));
      }),
    ]),
  );
}

class TariffsPage extends StatefulWidget {
  const TariffsPage({super.key});
  @override
  State<TariffsPage> createState() => _TariffsPageState();
}

class _TariffsPageState extends State<TariffsPage> {
  final pin = TextEditingController();
  final fields = <String, TextEditingController>{
    'Такси · Эконом (₸/км)': TextEditingController(text: '120'),
    'Такси · Подача (₸)': TextEditingController(text: '300'),
    'Комфорт · надбавка (%)': TextEditingController(text: '15'),
    'Бизнес · надбавка (%)': TextEditingController(text: '30'),
    'Минивэн · базовая цена (₸)': TextEditingController(text: '2500'),
    'Минивэн · надбавка (%)': TextEditingController(text: '50'),
    'Межгород · место (₸)': TextEditingController(),
    'Межгород · весь салон (₸)': TextEditingController(),
    'Посылка · базовая цена (₸)': TextEditingController(),
    'Грузовой · подача (₸)': TextEditingController(),
    'Грузовой · цена за км (₸)': TextEditingController(),
    'Грузчики · доплата (₸)': TextEditingController(),
    'Эвакуатор · базовая цена (₸)': TextEditingController(),
    'Шиномонтаж · базовая цена (₸)': TextEditingController(),
    'Ускорение заказа (₸)': TextEditingController(text: '250'),
    'Комиссия сервиса (%)': TextEditingController(text: '10'),
  };
  bool unlocked = false;
  bool _showPin = false;
  @override
  void dispose() { pin.dispose(); for (final c in fields.values) { c.dispose(); } super.dispose(); }

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    const PageTitle('Тарифы', subtitle: 'Цены и комиссия сервиса'),
    const SizedBox(height: 16),
    const InfoBanner('Изменение цен должно проверяться сервером. PIN нельзя безопасно хранить внутри APK. Серверная проверка владельца ещё не подключена.'),
    const SectionTitle('Защищённый доступ владельца'),
    if (!unlocked) Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.lock_outline, size: 30, color: _ink),
        const SizedBox(height: 8),
        const Text('Редактирование заблокировано', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('Для настоящей проверки PIN сначала нужен защищённый сервер владельца.'),
        const SizedBox(height: 12),
        TextField(
          controller: pin,
          obscureText: !_showPin,
          keyboardType: TextInputType.visiblePassword,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'Пароль владельца',
            suffixIcon: IconButton(
              tooltip: _showPin ? 'Скрыть пароль' : 'Показать пароль',
              onPressed: () => setState(() => _showPin = !_showPin),
              icon: Icon(_showPin ? Icons.visibility_off : Icons.visibility),
            ),
          ),
        ),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: () => _notice(context, 'PIN не проверяется: серверная авторизация ещё не настроена'),
          child: const Text('Проверить PIN')),
      ])))
    else ...[
      const Text('Настройки тарифов', style: TextStyle(fontWeight: FontWeight.w800)),
      ...fields.entries.map((e) => Padding(padding: const EdgeInsets.only(top: 12),
        child: TextField(controller: e.value, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: e.key)))),
      const SizedBox(height: 16),
      FilledButton(onPressed: () => _notice(context, 'Публикация недоступна без сервера владельца'),
        child: const Text('Сохранить тарифы')),
    ],
  ]);

  void _notice(BuildContext context, String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
}

class CashSosPage extends StatelessWidget {
  const CashSosPage({super.key});
  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(18), children: [
    const PageTitle('Касса и SOS', subtitle: 'Финансы и безопасность'),
    const SectionTitle('Финансовый отчёт'),
    Wrap(spacing: 8, children: ['День', 'Неделя', 'Месяц'].map((s) => Chip(label: Text(s))).toList()),
    const SizedBox(height: 10),
    const MetricTile('Доход сервиса', '— ₸', Icons.trending_up_rounded),
    const SectionTitle('Сигналы SOS'),
    const EmptyPanel(icon: Icons.sos_rounded, title: 'Сигналов SOS нет',
      detail: 'Тревожные обращения водителей и пассажиров появятся после подключения канала SOS.'),
  ]);
}

class EmptyPanel extends StatelessWidget {
  const EmptyPanel({required this.icon, required this.title, required this.detail, super.key});
  final IconData icon;
  final String title, detail;
  @override
  Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(22),
    child: Column(children: [
      Icon(icon, size: 34, color: _muted), const SizedBox(height: 10),
      Text(title, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, color: _ink)),
      const SizedBox(height: 6), Text(detail, textAlign: TextAlign.center,
        style: const TextStyle(color: _muted, height: 1.35)),
    ])));
}

void _notice(BuildContext context, String text) => ScaffoldMessenger.of(context).showSnackBar(
  SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
