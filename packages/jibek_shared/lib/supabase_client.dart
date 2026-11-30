import 'package:supabase_flutter/supabase_flutter.dart';

import 'order_repository.dart';

const jibekSupabaseUrl = 'https://cnyshqvdonqhkkcqgucf.supabase.co';
const jibekSupabasePublishableKey = 'sb_publishable_E3GcVNj3AdFcfsKtMb1Bog_m1ZMrgpZ';

Future<void> initializeJibekSupabase() async {
  await Supabase.initialize(
    url: jibekSupabaseUrl,
    publishableKey: jibekSupabasePublishableKey,
  );
  final client = Supabase.instance.client;
  if (client.auth.currentSession == null) {
    // Anonymous Auth creates a real JWT identity; the public API key alone
    // is never used as a user identity.
    try {
      await client.auth.signInAnonymously();
    } on AuthException {
      // Keep maps and other offline UI usable if anonymous sign-in is disabled.
      // Order operations will report the missing session explicitly.
    }
  }
}

Future<String> requireJibekUserId() async {
  final client = Supabase.instance.client;
  if (client.auth.currentUser == null) {
    try {
      await client.auth.signInAnonymously();
    } on AuthException catch (error) {
      throw JibekApiException(
        'Не удалось войти в Supabase: ${error.message}. '
        'Включите Anonymous Sign-ins в настройках Auth.',
      );
    }
  }
  final user = client.auth.currentUser;
  if (user == null) {
    throw const JibekApiException('Нет подтверждённой сессии Supabase');
  }
  return user.id;
}
