import 'package:supabase_flutter/supabase_flutter.dart';

import 'order_repository.dart';

const jibekSupabaseUrl = 'https://cnyshqvdonqhkkcqgucf.supabase.co';
const jibekSupabasePublishableKey = 'sb_publishable_E3GcVNj3AdFcfsKtMb1Bog_m1ZMrgpZ';

// Keep the startup failure so the driver sees the real Auth/network reason
// when attempting to go online, while the offline map can still open.
String? jibekSupabaseStartupError;

Future<void> initializeJibekSupabase() async {
  await Supabase.initialize(
    url: jibekSupabaseUrl,
    publishableKey: jibekSupabasePublishableKey,
  );
  final client = Supabase.instance.client;
  if (client.auth.currentSession == null) {
    try {
      await client.auth.signInAnonymously();
      jibekSupabaseStartupError = null;
    } catch (error) {
      jibekSupabaseStartupError = error.toString();
    }
  }
}

Future<String> requireJibekUserId() async {
  final client = Supabase.instance.client;
  if (client.auth.currentUser == null) {
    try {
      await client.auth.signInAnonymously();
      jibekSupabaseStartupError = null;
    } catch (error) {
      final detail = error is AuthException ? error.message : error.toString();
      final hint = error is AuthException
          ? ' Проверьте, включён ли Anonymous Sign-ins в Supabase Auth.'
          : '';
      throw JibekApiException('Ошибка авторизации Supabase: $detail.$hint');
    }
  }
  final user = client.auth.currentUser;
  if (user == null) {
    final detail = jibekSupabaseStartupError;
    throw JibekApiException(detail == null
        ? 'Supabase не выдал подтверждённую пользовательскую сессию.'
        : 'Нет сессии Supabase: $detail');
  }
  return user.id;
}
