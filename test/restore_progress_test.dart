import 'dart:async';

import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/models/ssh_profile.dart';
import 'package:daylight_terminal/screens/home_screen.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/tab_store.dart';
import 'package:daylight_terminal/settings/app_settings.dart';
import 'package:daylight_terminal/settings/restore_prefs.dart';
import 'package:daylight_terminal/settings/terminal_prefs.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/restore_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _one = SshProfile(id: '1', host: 'a.example', port: 22, username: 'u', name: 'web-01');
const _two = SshProfile(id: '2', host: 'b.example', port: 22, username: 'u', name: 'db-01');

/// 되살리는 동안의 진행 표시.
void main() {
  Future<SessionsController> controller() async {
    SharedPreferences.setMockInitialValues({
      'open_tabs': SavedTabs([const SavedSshTab(_one), const SavedSshTab(_two)], 0).encode(),
    });
    return SessionsController(
      await ProfileStore.load(),
      tabStore: await TabStore.load(),
      restorePrefs: await RestorePrefs.load(),
    );
  }

  testWidgets('shows a progress overlay tab by tab and removes it when done', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final c = await controller();
    final steps = <Completer<void>>[];
    c.yieldToUi = () {
      final step = Completer<void>();
      steps.add(step);
      return step.future;
    };
    final settings = await AppSettings.load();
    final prefs = await TerminalPrefs.load();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SessionsController>.value(value: c),
          ChangeNotifierProvider<TerminalPrefs>.value(value: prefs),
        ],
        child: AppSettingsScope(
          settings: settings,
          child: MaterialApp(
            theme: AppTheme.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('ko'),
            home: HomeScreen(onAbout: () {}),
          ),
        ),
      ),
    );
    expect(find.byType(RestoreOverlay), findsNothing);

    final done = c.restoreTabs();
    await tester.pump();
    expect(find.byType(RestoreOverlay), findsOneWidget);
    expect(find.text('지난번 작업을 되살리는 중입니다…'), findsOneWidget);

    final seen = <String>[];
    var released = 0;
    while (c.restoreProgress != null && released < 20) {
      steps[released++].complete();
      await tester.pump();
      for (final label in ['1/2 · web-01', '2/2 · db-01']) {
        if (find.text(label).evaluate().isNotEmpty && !seen.contains(label)) seen.add(label);
      }
    }
    await done;
    await tester.pump();

    expect(seen, ['1/2 · web-01', '2/2 · db-01']);
    expect(find.byType(RestoreOverlay), findsNothing);
    expect(c.sessions, hasLength(2));
    expect(c.selected, 0, reason: '지난번에 보던 탭');
  });

  testWidgets('the overlay stays for the minimum time even when restoring is instant', (tester) async {
    final c = await controller();
    c.minimumProgressTime = const Duration(seconds: 2);
    var finished = false;
    unawaited(c.restoreTabs().then((_) => finished = true));
    await tester.pump(const Duration(milliseconds: 1900));
    expect(c.sessions, hasLength(2), reason: '탭은 이미 되살아났다');
    expect(c.restoreProgress, isNotNull, reason: '그래도 진행 표시는 아직 보인다');
    expect(finished, isFalse);

    await tester.pump(const Duration(milliseconds: 200));
    expect(c.restoreProgress, isNull);
    expect(finished, isTrue);
    await tester.pump(const Duration(seconds: 2)); // 남은 저장 타이머
    c.dispose();
  });

  test('quitting while restoring stops and keeps what was saved', () async {
    final c = await controller();
    final gate = Completer<void>();
    var calls = 0;
    // 첫 탭을 올린 뒤에 멈춰 세운다.
    c.yieldToUi = () => ++calls < 3 ? Future<void>.value() : gate.future;
    final done = c.restoreTabs();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(c.sessions, hasLength(1));

    await c.prepareForExit();
    gate.complete();
    await done;
    expect(c.restoreProgress, isNull);
    expect(c.sessions, hasLength(1), reason: '두 번째 탭은 만들지 않는다');
    expect((await TabStore.load()).read()!.tabs, hasLength(2), reason: '저장해 둔 목록은 그대로');
    c.dispose();
  });
}
