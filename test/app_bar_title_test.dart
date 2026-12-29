import 'package:daylight_terminal/app_identity.dart';
import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/app_bar_title.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, {required bool elevated}) => tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          locale: const Locale('ko'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(960, 600), textScaler: TextScaler.linear(1.5)),
            child: Scaffold(appBar: AppBar(title: AppBarTitle(elevated: elevated))),
          ),
        ),
      );

  testWidgets('앱 바에 아이콘과 앱 이름을 보인다', (tester) async {
    await pump(tester, elevated: false);
    expect(tester.getSize(find.byType(Image)), const Size(32, 32));
    expect(find.text(AppIdentity.displayName), findsOneWidget);
    expect(find.text('관리자 모드'), findsNothing);
  });

  testWidgets('관리자 권한이면 앱 바에도 알려 준다', (tester) async {
    await pump(tester, elevated: true);
    expect(find.text('관리자 모드'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
