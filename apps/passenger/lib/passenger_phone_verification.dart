import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

String _normalizeKzPhone(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.length == 11 && digits.startsWith('8')) return '+7${digits.substring(1)}';
  if (digits.length == 11 && digits.startsWith('7')) return '+$digits';
  if (digits.length == 10) return '+7$digits';
  return raw.trim();
}

Future<bool> ensurePassengerPhone(BuildContext context) async {
  final client = Supabase.instance.client;
  try {
    if (client.auth.currentUser == null) {
      await client.auth.signInAnonymously();
    }
    final user = client.auth.currentUser;
    if (user == null) return false;

    final profile = await client
        .from('taxi_passengers')
        .select('name,phone')
        .eq('user_id', user.id)
        .maybeSingle();
    final prefs = await SharedPreferences.getInstance();
    final savedPhone = _normalizeKzPhone((profile?['phone'] ?? '').toString());
    if (RegExp(r'^\+7[0-9]{10}$').hasMatch(savedPhone)) {
      final savedName = (profile?['name'] ?? user.userMetadata?['full_name'] ??
              user.userMetadata?['name'] ?? '')
          .toString().trim();
      if (savedName.isNotEmpty) {
        await prefs.setString('bake_passenger_name', savedName);
      }
      await prefs.setString('bake_passenger_phone', savedPhone);
      return true;
    }

    final metadataName = (user.userMetadata?['full_name'] ??
            user.userMetadata?['name'] ?? '')
        .toString().trim();
    final name = TextEditingController(
      text: (profile?['name'] ?? prefs.getString('bake_passenger_name') ??
              metadataName).toString(),
    );
    final phone = TextEditingController(
      text: prefs.getString('bake_passenger_phone') ?? '',
    );
    var busy = false;
    var error = '';

    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          Future<void> savePhone() async {
            final cleanName = name.text.trim().isEmpty
                ? metadataName
                : name.text.trim();
            final normalized = _normalizeKzPhone(phone.text);
            if (!RegExp(r'^\+7[0-9]{10}$').hasMatch(normalized)) {
              setSheetState(() => error =
                  'Введите номер Казахстана в формате +7XXXXXXXXXX.');
              return;
            }
            setSheetState(() { busy = true; error = ''; });
            try {
              await client.rpc('taxi_passenger_touch', params: {
                'p_name': cleanName,
                'p_phone': normalized,
                'p_platform': kIsWeb ? 'ios_web' : 'android',
              });
              await prefs.setString('bake_passenger_name', cleanName);
              await prefs.setString('bake_passenger_phone', normalized);
              if (sheetContext.mounted) {
                Navigator.pop(sheetContext, true);
              }
            } catch (e) {
              setSheetState(() => error =
                  'Не удалось сохранить номер: ${e.toString().replaceFirst('Exception: ', '')}');
            } finally {
              if (sheetContext.mounted) {
                setSheetState(() => busy = false);
              }
            }
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text('Укажите номер телефона',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    const Text('Без сохранённого номера оформить заказ нельзя. Код подтверждения пока не требуется.'),
                    const SizedBox(height: 16),
                    TextField(
                      controller: name,
                      textCapitalization: TextCapitalization.words,
                      decoration: const InputDecoration(
                        labelText: 'Имя',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: phone,
                      keyboardType: TextInputType.phone,
                      autofocus: true,
                      decoration: const InputDecoration(
                        labelText: 'Телефон (+7XXXXXXXXXX)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (error.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(error, style: TextStyle(
                        color: Theme.of(sheetContext).colorScheme.error,
                      )),
                    ],
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: busy ? null : savePhone,
                      child: Text(busy ? 'Сохранение…' : 'Сохранить номер'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    name.dispose();
    phone.dispose();
    return result == true;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось проверить профиль: $e')),
      );
    }
    return false;
  }
}

// Kept as a compatibility alias for existing order-entry points.
Future<bool> ensurePassengerPhoneVerified(BuildContext context) =>
    ensurePassengerPhone(context);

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
    } catch (_) {}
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
