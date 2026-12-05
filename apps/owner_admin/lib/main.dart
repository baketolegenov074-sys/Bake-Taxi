import 'dart:async';
import 'package:flutter/material.dart';
import 'package:bake_shared/bake_shared.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'permissions/startup_permissions.dart';
import 'owner_admin_console.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeBakeSupabase(createAnonymousSession: false);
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
          navigationBarTheme: NavigationBarThemeData(
            labelTextStyle: WidgetStatePropertyAll(const TextStyle(fontSize: 9.5)),
          ),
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
  StreamSubscription<AuthState>? _authSubscription;

  @override
  void initState() {
    super.initState();
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.signedIn ||
          state.event == AuthChangeEvent.tokenRefreshed) {
        _check();
      }
    });
    _check();
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null || user.isAnonymous ||
        (user.email ?? '').toLowerCase() != 'baketolegenov074@gmail.com') {
      if (mounted) setState(() {
        _authorized = false;
        _checking = false;
        _error = user != null && !user.isAnonymous
            ? 'Войдите с разрешённого email владельца.'
            : null;
      });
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
      if (mounted) setState(() {
        _authorized = false;
        _checking = false;
        _error = error.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_authorized) return const OwnerShell();
    return OwnerEmailLogin(error: _error);
  }
}

class OwnerEmailLogin extends StatefulWidget {
  const OwnerEmailLogin({this.error, super.key});
  final String? error;
  @override
  State<OwnerEmailLogin> createState() => _OwnerEmailLoginState();
}

class _OwnerEmailLoginState extends State<OwnerEmailLogin> {
  final _passwordController = TextEditingController();
  bool _busy = false;
  bool _obscurePassword = true;
  String? _message;

  @override
  void dispose() {
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    final password = _passwordController.text;
    if (password.isEmpty) {
      setState(() => _message = 'Введите пароль.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      final auth = Supabase.instance.client.auth;
      final current = auth.currentUser;
      if (current != null && current.isAnonymous) {
        await auth.signOut();
      }
      await auth.signInWithPassword(
        email: 'baketolegenov074@gmail.com',
        password: password,
      );
      if (mounted) setState(() => _message = 'Проверка доступа…');
    } on AuthException catch (error) {
      if (mounted) setState(() => _message =
          error.message.toLowerCase().contains('invalid login credentials')
              ? 'Неверный пароль или пароль ещё не установлен.'
              : 'Ошибка входа: ${error.message}');
    } catch (error) {
      if (mounted) setState(() => _message = 'Ошибка входа: $error');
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
          const Text('Вход владельца по паролю', textAlign: TextAlign.center,
            style: TextStyle(color: _muted)),
          const SizedBox(height: 24),
          const Text('baketolegenov074@gmail.com',
            textAlign: TextAlign.center, style: TextStyle(color: _ink, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          TextField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _busy ? null : _signIn(),
            decoration: InputDecoration(
              hintText: 'Пароль',
              prefixIcon: const Icon(Icons.lock_outline),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(_obscurePassword ? Icons.visibility : Icons.visibility_off),
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _signIn,
            style: FilledButton.styleFrom(backgroundColor: _yellow, foregroundColor: _ink,
              minimumSize: const Size.fromHeight(52)),
            child: Text(_busy ? 'Вход…' : 'Войти'),
          ),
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
      actions: const [],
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

