import 'package:flutter/material.dart';

final ValueNotifier<Locale> appLocale = ValueNotifier(const Locale('my'));

String appText(BuildContext context, String english, String myanmar) {
  return Localizations.localeOf(context).languageCode == 'en'
      ? english
      : myanmar;
}

class LanguageToggleButton extends StatelessWidget {
  const LanguageToggleButton({super.key});

  @override
  Widget build(BuildContext context) {
    final isEnglish = Localizations.localeOf(context).languageCode == 'en';
    return IconButton(
      tooltip: isEnglish ? 'Switch to Myanmar' : 'Switch to English',
      onPressed: () {
        appLocale.value = Locale(isEnglish ? 'my' : 'en');
      },
      icon: const Icon(Icons.translate),
    );
  }
}
