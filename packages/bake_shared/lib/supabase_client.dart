import 'package:supabase_flutter/supabase_flutter.dart';

import 'order_repository.dart';

const bakeSupabaseUrl = 'https://cnyshqvdonqhkkcqgucf.supabase.co';
const bakeSupabasePublishableKey = 'sb_publishable_E3GcVNj3AdFcfsKtMb1Bog_m1ZMrgpZ';

// Keep the startup failure so the driver sees the real Auth/network reason
// when attempting to go online, while the offline map can still open.
String? bakeSupabaseStartupError;

Future<void> initializeBakeSupabase({bool createAnonymousSession = true}) async {
  await Supabase.initialize(
    url: bakeSupabaseUrl,
    publishableKey: bakeSupabasePublishableKey,
  );
  final client = Supabase.instance.client;
  if (createAnonymousSession && client.auth.currentSession == null) {
    try {
      await client.auth.signInAnonymously();
      bakeSupabaseStartupError = null;
    } catch (error) {
      bakeSupabaseStartupError = error.toString();
    }
  }
}

Future<String> requireBakeUserId() async {
  final client = Supabase.instance.client;
  if (client.auth.currentUser == null) {
    try {
      await client.auth.signInAnonymously();
      bakeSupabaseStartupError = null;
    } catch (error) {
      final detail = error is AuthException ? error.message : error.toString();
      final hint = error is AuthException
          ? ' Проверьте, включён ли Anonymous Sign-ins в Supabase Auth.'
          : '';
      throw BakeApiException('Ошибка авторизации Supabase: $detail.$hint');
    }
  }
  final user = client.auth.currentUser;
  if (user == null) {
    final detail = bakeSupabaseStartupError;
    throw BakeApiException(detail == null
        ? 'Supabase не выдал подтверждённую пользовательскую сессию.'
        : 'Нет сессии Supabase: $detail');
  }
  return user.id;
}
