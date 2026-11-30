import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/models/ssh_profile.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/tab_store.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/restore_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _profile = SshProfile(id: 'p', host: 'h', port: 22, username: 'u', name: 'web-01');

/// 시작할 때 "지난번 작업을 되살릴까요?" 창.
void main() {
  Future<bool?> show(WidgetTester tester, SavedTabs saved) async {
    SharedPreferences.setMockInitialValues({});
    final sessions = SessionsController(await ProfileStore.load());
    addTearDown(sessions.dispose);
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ko'),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<bool>(
              context: context,
              builder: (_) => RestoreSessionDialog(saved: saved, sessions: sessions),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('lists the tabs, warns about unsaved text, and returns the choice', (tester) async {
    final saved = SavedTabs([
      const SavedSshTab(
        _profile,
        state: {
          'sender': {'modified': true, 'draft': 't0-sender.txt'},
        },
      ),
    ], 0);
    await show(tester, saved);
    expect(find.text('지난번 작업을 되살릴까요?'), findsOneWidget);
    expect(find.textContaining('web-01'), findsOneWidget);
    expect(find.textContaining('저장하지 않은 글 1개'), findsOneWidget);
    await tester.tap(find.text('새로 시작'));
    await tester.pumpAndSettle();
    expect(find.text('지난번 작업을 되살릴까요?'), findsNothing);
  });

  testWidgets('no warning when nothing unsaved', (tester) async {
    await show(tester, const SavedTabs([SavedSshTab(_profile)], 0));
    expect(find.textContaining('저장하지 않은 글'), findsNothing);
    await tester.tap(find.text('되살리기'));
    await tester.pumpAndSettle();
  });
}
