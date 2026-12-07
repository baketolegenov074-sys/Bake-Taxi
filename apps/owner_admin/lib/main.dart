import 'dart:async';
import 'package:flutter/material.dart';
import 'package:bake_shared/bake_shared.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'permissions/startup_permissions.dart';
import 'owner_admin_console.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeBakeSupabase(createAnonymousSession: true);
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
      navigationBarTheme: NavigationBarThemeData(
        labelTextStyle: WidgetStatePropertyAll(const TextStyle(fontSize: 9.5))),
      inputDecorationTheme: InputDecorationTheme(
        filled: true, fillColor: _surface,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none)),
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
  final _pinController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _checkSession();
  }

  @override
  void dispose() {
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _checkSession() async {
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentSession == null) {
        await client.auth.signInAnonymously();
      }
      final user = client.auth.currentUser;
      if (user == null || !user.isAnonymous) {
        throw Exception('Не удалось получить анонимную сессию Supabase.');
      }
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool('owner_admin_authorized') == true &&
          prefs.getString('owner_admin_uid') == user.id;
      if (saved) {
        final row = await client.from('taxi_admins')
            .select('user_id').eq('user_id', user.id).maybeSingle();
        if (row != null) {
          if (mounted) setState(() { _authorized = true; _checking = false; });
          return;
        }
        await prefs.remove('owner_admin_authorized');
        await prefs.remove('owner_admin_uid');
      }
      if (mounted) setState(() { _authorized = false; _checking = false; });
    } catch (error) {
      if (mounted) setState(() {
        _error = error.toString();
        _checking = false;
      });
    }
  }

  Future<void> _unlock() async {
    final pin = _pinController.text.trim();
    if (pin.isEmpty) {
      setState(() => _error = 'Введите мастер-пароль.');
      return;
    }
    setState(() { _checking = true; _error = null; });
    try {
      final client = Supabase.instance.client;
      if (client.auth.currentSession == null) {
        await client.auth.signInAnonymously();
      }
      final user = client.auth.currentUser;
      if (user == null || !user.isAnonymous) {
        throw Exception('Нет анонимной сессии Supabase.');
      }
      final claim = await client.rpc('claim_taxi_owner_admin',
          params: {'p_pin': pin});
      if (claim != true) {
        throw Exception('Неверный мастер-пароль.');
      }
      final verified = await client.rpc('taxi_owner_verify_pin',
          params: {'p_pin': pin});
      if (verified != true) {
        throw Exception('Сервер не подтвердил права владельца.');
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('owner_admin_authorized', true);
      await prefs.setString('owner_admin_uid', user.id);
      if (mounted) setState(() { _authorized = true; _checking = false; });
    } on AuthException catch (error) {
      if (mounted) setState(() {
        _error = 'Ошибка Supabase Auth: ${error.message}';
        _checking = false;
      });
    } catch (error) {
      if (mounted) setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
        _checking = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_authorized) return const OwnerShell();
    return Scaffold(
      body: SafeArea(child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420),
          child: Column(mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Icon(Icons.admin_panel_settings_rounded, size: 68, color: _ink),
            const SizedBox(height: 18),
            const Text('BAKE TAXI', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900, color: _ink)),
            const SizedBox(height: 8),
            const Text('Вход владельца', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 17, color: _muted)),
            const SizedBox(height: 24),
            TextField(
              controller: _pinController,
              obscureText: true,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _unlock(),
              decoration: const InputDecoration(
                hintText: 'Мастер-пароль',
                prefixIcon: Icon(Icons.lock_outline_rounded),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _unlock,
              style: FilledButton.styleFrom(backgroundColor: _yellow,
                foregroundColor: _ink, minimumSize: const Size.fromHeight(52)),
              child: const Text('Войти в кабинет'),
            ),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red)),
            ],
          ])),
      ))),
    );
  }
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
  final pages = const [OverviewPage(), DriversPage(), OrdersPage(), TariffsPage(), CashSosPage(), ModerationPage(), PassengersPage(), SupportPage()];
  final labels = const ['Обзор', 'Водители', 'Заказы', 'Тарифы', 'Касса', 'Метки', 'Пассажиры', 'Поддержка'];
  final icons = const [Icons.dashboard_rounded, Icons.groups_rounded, Icons.receipt_long_rounded,
    Icons.tune_rounded, Icons.account_balance_wallet_rounded, Icons.fact_check_outlined, Icons.people_alt_outlined, Icons.support_agent];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Bake Taxi', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 21)),
        Text('КАБИНЕТ ВЛАДЕЛЬЦА • ШЫМКЕНТ',
          style: TextStyle(fontSize: 10, letterSpacing: 1.1, color: _muted)),
      ]),
      actions: const [],
    ),
    body: SafeArea(child: IndexedStack(index: tab, children: pages)),
    bottomNavigationBar: NavigationBar(
      selectedIndex: tab, onDestinationSelected: (v) => setState(() => tab = v),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      destinations: List.generate(pages.length, (i) => NavigationDestination(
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
