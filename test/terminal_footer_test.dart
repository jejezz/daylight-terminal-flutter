import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/models/serial_settings.dart';
import 'package:daylight_terminal/state/serial_session.dart';
import 'package:daylight_terminal/state/terminal_session.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/terminal_bars.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'helpers/fake_serial.dart';

/// 터미널 아래 줄은 터미널의 최소 폭(360)과 큰 화면 글자 배율에서도 넘치지 않는다.
void main() {
  for (final scale in [1.0, 1.5]) {
    testWidgets('footer fits at the minimum terminal width, text scale $scale', (tester) async {
      final session = SerialSession(service: FakeSerialService());
      addTearDown(session.dispose);
      session.connect(const SerialSettings(portName: 'COM3'));
      await tester.pumpWidget(
        ChangeNotifierProvider<TerminalSession>.value(
          value: session,
          child: MaterialApp(
            theme: AppTheme.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('ko'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const Scaffold(body: Center(child: SizedBox(width: 360, child: TerminalFooter()))),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('자동 스크롤 멈추기'), findsOneWidget);

      session.setViewMode(SerialViewMode.hex);
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('Hex 저장 (고른 줄, 없으면 전체)'), findsOneWidget);
    });
  }
}
