import 'package:flutter/material.dart';

const appYellow = Color(0xFFFFC107);
const appGreen = Color(0xFF2E7D32);
const appRed = Color(0xFFD32F2F);

const postTextColorSwatches = <String, Color>{
  'white': Colors.white,
  'black': Colors.black,
  'blue': Colors.blue,
  'red': Colors.red,
  'green': Colors.green,
};

String? postTextColorName(dynamic storedValue) {
  if (storedValue is String && postTextColorSwatches.containsKey(storedValue)) {
    return storedValue;
  }
  if (storedValue is num) {
    return Color(storedValue.toInt()).computeLuminance() >= 0.5
        ? 'white'
        : 'black';
  }
  return null;
}

Color postTextColorFor(String name, Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  return switch (name) {
    'white' => Colors.white,
    'black' => Colors.black,
    'blue' => isDark ? const Color(0xFF90CAF9) : const Color(0xFF0D47A1),
    'red' => isDark ? const Color(0xFFEF9A9A) : const Color(0xFFB71C1C),
    'green' => isDark ? const Color(0xFFA5D6A7) : const Color(0xFF1B5E20),
    _ => isDark ? Colors.white : Colors.black,
  };
}

Color postComposerTextColorFor(String name, Brightness brightness) {
  if (name == 'white' && brightness == Brightness.light) return Colors.black;
  if (name == 'black' && brightness == Brightness.dark) return Colors.white;
  return postTextColorFor(name, brightness);
}

final ValueNotifier<ThemeMode> appThemeMode = ValueNotifier(ThemeMode.dark);
