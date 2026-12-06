// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:orbit_chat/auth_page.dart';
import 'package:orbit_chat/app_language.dart';
import 'package:orbit_chat/app_theme.dart';

void main() {
  test('post text colors remain readable without a color fill', () {
    final names = postTextColorSwatches.keys;
    for (final brightness in Brightness.values) {
      final background = brightness == Brightness.dark
          ? Colors.black
          : Colors.white;
      for (final name in names) {
        final foreground = postComposerTextColorFor(
          name,
          brightness,
        ).computeLuminance();
        final backgroundLuminance = background.computeLuminance();
        final lighter = foreground > backgroundLuminance
            ? foreground
            : backgroundLuminance;
        final darker = foreground > backgroundLuminance
            ? backgroundLuminance
            : foreground;
        expect((lighter + 0.05) / (darker + 0.05), greaterThanOrEqualTo(4.5));
      }
    }
  });

  testWidgets('shows signup form and switches to login', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('my'),
        supportedLocales: [Locale('en'), Locale('my')],
        localizationsDelegates: [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: AuthPage(),
      ),
    );

    expect(find.text('အကောင့်ဖွင့်ရန်'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(5));

    await tester.tap(find.text('ဝင်ရန်'));
    await tester.pumpAndSettle();

    expect(find.byType(TextFormField), findsNWidgets(2));
  });

  testWidgets('language toggle switches between Myanmar and English', (
    WidgetTester tester,
  ) async {
    appLocale.value = const Locale('my');
    await tester.pumpWidget(
      ValueListenableBuilder<Locale>(
        valueListenable: appLocale,
        builder: (context, locale, _) => MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('my')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          home: Scaffold(
            appBar: AppBar(actions: const [LanguageToggleButton()]),
            body: Builder(
              builder: (context) => Text(appText(context, 'English', 'မြန်မာ')),
            ),
          ),
        ),
      ),
    );

    expect(find.text('မြန်မာ'), findsOneWidget);
    await tester.tap(find.byType(LanguageToggleButton));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    appLocale.value = const Locale('my');
  });
}
