import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

final ValueNotifier<Locale> passengerAppLocale = ValueNotifier(const Locale('ru'));
final ValueNotifier<bool> passengerSoundEnabled = ValueNotifier(true);

Future<void> initializePassengerAppSettings() async {
  final prefs = await SharedPreferences.getInstance();
  final language = prefs.getString('bake_passenger_language') ?? 'ru';
  passengerAppLocale.value = Locale(language == 'kk' ? 'kk' : 'ru');
  passengerSoundEnabled.value = prefs.getBool('bake_passenger_sound_enabled') ?? true;
}

String passengerText(BuildContext context, String russian, String kazakh) =>
    Localizations.localeOf(context).languageCode == 'kk' ? kazakh : russian;

class PassengerSettingsPage extends StatelessWidget {
  const PassengerSettingsPage({super.key});

  Future<void> _setLanguage(String code) async {
    passengerAppLocale.value = Locale(code);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('bake_passenger_language', code);
  }

  Future<void> _setSound(bool enabled) async {
    passengerSoundEnabled.value = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('bake_passenger_sound_enabled', enabled);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF5F7FA),
    appBar: AppBar(
      title: Text(passengerText(context, 'Настройки', 'Баптаулар')),
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF172B3A),
      elevation: 0,
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Colors.white,
          child: ValueListenableBuilder<Locale>(
            valueListenable: passengerAppLocale,
            builder: (context, locale, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    passengerText(context, 'Язык приложения', 'Қолданба тілі'),
                    style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                  ),
                ),
                RadioListTile<String>(
                  value: 'ru',
                  groupValue: locale.languageCode,
                  onChanged: (value) { if (value != null) _setLanguage(value); },
                  title: const Text('Русский'),
                ),
                RadioListTile<String>(
                  value: 'kk',
                  groupValue: locale.languageCode,
                  onChanged: (value) { if (value != null) _setLanguage(value); },
                  title: const Text('Қазақша'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          color: Colors.white,
          child: ValueListenableBuilder<bool>(
            valueListenable: passengerSoundEnabled,
            builder: (context, enabled, _) => SwitchListTile(
              value: enabled,
              onChanged: _setSound,
              secondary: const Icon(Icons.volume_up_rounded),
              title: Text(passengerText(context, 'Звуковые уведомления', 'Дыбыстық хабарландырулар')),
              subtitle: Text(passengerText(
                context,
                'Звук при принятии заказа и изменении статуса поездки',
                'Тапсырыс қабылданғанда және сапар күйі өзгергенде дыбыс',
              )),
            ),
          ),
        ),
      ],
    ),
  );
}
