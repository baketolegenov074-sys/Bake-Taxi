import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _normalizeKzPhone(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length == 11 && digits.startsWith('8')) return '+7${digits.substring(1)}';
  if (digits.length == 11 && digits.startsWith('7')) return '+$digits';
  if (digits.length == 10) return '+7$digits';
  return raw.trim();
}

Future<bool> ensurePassengerPhoneVerified(BuildContext context) async {
  final client = Supabase.instance.client;
  try {
    if (client.auth.currentSession == null) await client.auth.signInAnonymously();
    final user = client.auth.currentUser;
    if (user == null) return false;
    final profile = await client.from('taxi_passengers').select('phone_verified,name,phone')
        .eq('user_id', user.id).maybeSingle();
    final prefs = await SharedPreferences.getInstance();
    if (profile?['phone_verified'] == true) {
      final verifiedName = (profile?['name'] ?? '').toString().trim();
      final verifiedPhone = (profile?['phone'] ?? '').toString().trim();
      if (verifiedName.isNotEmpty) await prefs.setString('bake_passenger_name', verifiedName);
      if (verifiedPhone.isNotEmpty) await prefs.setString('bake_passenger_phone', verifiedPhone);
      return true;
    }
    final name = TextEditingController(text: prefs.getString('bake_passenger_name') ?? '');
    final phone = TextEditingController(text: prefs.getString('bake_passenger_phone') ?? '');
    final code = TextEditingController();
    var requested = false;
    var busy = false;
    var info = '';
    var error = '';
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(builder: (dialogContext, setDialogState) {
        Future<void> requestCode() async {
          final cleanName = name.text.trim();
          final normalizedPhone = _normalizeKzPhone(phone.text);
          if (cleanName.isEmpty || !RegExp(r'^\+7[0-9]{10}$').hasMatch(normalizedPhone)) {
            setDialogState(() => error = 'Введите имя и номер Казахстана в формате +7XXXXXXXXXX.');
            return;
          }
          setDialogState(() { busy = true; error = ''; info = ''; });
          try {
            final response = await client.rpc('taxi_request_whatsapp_otp', params: {
              'p_phone': normalizedPhone, 'p_name': cleanName,
            });
            final data = Map<String, dynamic>.from(response as Map);
            if (data['success'] != true) {
              final reason = data['error']?.toString() ?? 'request_failed';
              throw Exception(reason == 'rate_limited'
                  ? 'Превышен лимит запросов. Повторите позже.'
                  : reason == 'wait_before_resending'
                      ? 'Подождите перед повторной отправкой.'
                      : 'Не удалось запросить код: $reason');
            }
            await prefs.setString('bake_passenger_name', cleanName);
            await prefs.setString('bake_passenger_phone', normalizedPhone);
            requested = true;
            final testCode = data['test_code']?.toString();
            setDialogState(() => info = testCode != null
                ? 'Тестовый код: $testCode'
                : 'Запрос кода поставлен в очередь WhatsApp. Фактическая доставка зависит от подключённого WhatsApp-шлюза.');
          } catch (e) {
            setDialogState(() => error = e.toString().replaceFirst('Exception: ', ''));
          } finally {
            setDialogState(() => busy = false);
          }
        }

        Future<void> verifyCode() async {
          final normalizedPhone = _normalizeKzPhone(phone.text);
          if (!requested || !RegExp(r'^[0-9]{4}$').hasMatch(code.text.trim())) {
            setDialogState(() => error = 'Запросите код и введите 4 цифры.');
            return;
          }
          setDialogState(() { busy = true; error = ''; });
          try {
            final response = await client.rpc('taxi_verify_whatsapp_otp', params: {
              'p_phone': normalizedPhone, 'p_code': code.text.trim(),
            });
            final data = Map<String, dynamic>.from(response as Map);
            if (data['success'] != true || data['phone_verified'] != true) {
              final reason = data['error']?.toString() ?? 'wrong_code';
              throw Exception(reason == 'wrong_code' ? 'Неверный код.' :
                  reason == 'code_expired' ? 'Срок действия кода истёк. Запросите новый.' :
                  'Не удалось подтвердить номер: $reason');
            }
            if (dialogContext.mounted) Navigator.pop(dialogContext, true);
          } catch (e) {
            setDialogState(() => error = e.toString().replaceFirst('Exception: ', ''));
          } finally {
            if (dialogContext.mounted) setDialogState(() => busy = false);
          }
        }

        return AlertDialog(
          title: const Text('Подтверждение номера'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: name, textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Имя')),
            TextField(controller: phone, keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Телефон (+7XXXXXXXXXX)')),
            if (requested) TextField(controller: code, keyboardType: TextInputType.number,
              maxLength: 4, decoration: const InputDecoration(labelText: 'Код из WhatsApp')),
            if (info.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(info, style: const TextStyle(color: Colors.green))),
            if (error.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8),
              child: Text(error, style: const TextStyle(color: Colors.red))),
          ])),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.pop(dialogContext, false),
              child: const Text('Позже')),
            if (!requested) FilledButton(onPressed: busy ? null : requestCode,
              child: Text(busy ? 'Запрос…' : 'Получить код в WhatsApp')),
            if (requested) TextButton(onPressed: busy ? null : requestCode,
              child: const Text('Отправить код повторно')),
            if (requested) FilledButton(onPressed: busy ? null : verifyCode,
              child: Text(busy ? 'Проверка…' : 'Подтвердить')),
          ],
        );
      }),
    );
    name.dispose(); phone.dispose(); code.dispose();
    return result == true;
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Проверка номера недоступна: $e')));
    return false;
  }
}

Future<bool> deletePassengerAccountWithConfirmation(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Удалить аккаунт и данные?'),
      content: const Text('Будут удалены учётная запись пассажира, профиль, история заказов и связанные персональные данные. Это действие нельзя отменить.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Отмена')),
        FilledButton.tonal(onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Удалить аккаунт')),
      ],
    ),
  );
  if (confirmed != true) return false;
  try {
    final client = Supabase.instance.client;
    final response = await client.functions.invoke('delete-passenger-account');
    if (response.status < 200 || response.status >= 300) {
      throw Exception('Сервер отклонил удаление (HTTP ${response.status}).');
    }
    try {
      await client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {
      // The server has already deleted this auth user; local sign-out still clears the device session.
    }
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      final lower = key.toLowerCase();
      if (lower.contains('passenger') || lower.contains('taxi_order') ||
          lower.contains('active_order') || lower.contains('favorite') ||
          lower.contains('intercity_order')) {
        await prefs.remove(key);
      }
    }
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Аккаунт и связанные данные удалены.')));
    return true;
  } catch (e) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Не удалось удалить аккаунт: $e')));
    return false;
  }
}
