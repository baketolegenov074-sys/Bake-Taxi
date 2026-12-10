import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class PassengerGoogleAuthGate extends StatefulWidget {
  const PassengerGoogleAuthGate({super.key, required this.child});
  final Widget child;

  @override
  State<PassengerGoogleAuthGate> createState() => _PassengerGoogleAuthGateState();
}

class _PassengerGoogleAuthGateState extends State<PassengerGoogleAuthGate> {
  bool _busy = false;
  String? _error;
  final _client = Supabase.instance.client;

  Future<void> _signInWithGoogle() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      const redirect = 'baketaxi://login-callback';
      final user = _client.auth.currentUser;
      if (user != null && user.isAnonymous) {
        await _client.auth.linkIdentity(
          OAuthProvider.google,
          redirectTo: kIsWeb ? null : redirect,
          authScreenLaunchMode: kIsWeb
              ? LaunchMode.platformDefault
              : LaunchMode.externalApplication,
        );
      } else {
        await _client.auth.signInWithOAuth(
          OAuthProvider.google,
          redirectTo: kIsWeb ? null : redirect,
          authScreenLaunchMode: kIsWeb
              ? LaunchMode.platformDefault
              : LaunchMode.externalApplication,
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: _client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final user = _client.auth.currentUser;
        if (user != null && !user.isAnonymous) return widget.child;
        final metadata = user?.userMetadata ?? const <String, dynamic>{};
        return Scaffold(
          backgroundColor: const Color(0xFFF7F7F5),
          body: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(28),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.local_taxi_rounded,
                          size: 64, color: Color(0xFF10243A)),
                      const SizedBox(height: 18),
                      const Text('Bake Taxi',
                          style: TextStyle(fontSize: 28,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF10243A))),
                      const SizedBox(height: 8),
                      const Text('Войдите через Google, чтобы заказывать поездки.',
                          textAlign: TextAlign.center),
                      if ((metadata['email'] ?? '').toString().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(metadata['email'].toString(),
                            style: const TextStyle(color: Colors.black54)),
                      ],
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: _busy ? null : _signInWithGoogle,
                          icon: const Icon(Icons.login),
                          label: Text(_busy ? 'Открываем Google…' : 'Войти через Google'),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 14),
                        Text(_error!, textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
