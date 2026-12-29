import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/models/ssh_profile.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/secret_store.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/state/ssh_session_provider.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/connect_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _profile = SshProfile(id: '7', host: 'h.example', port: 22, username: 'me');

/// "비밀번호도 저장" 체크박스 (접속 폼).
void main() {
  Future<(SshSessionProvider, ProfileStore)> pump(WidgetTester tester, {SecretStore? secrets}) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});
    final store = await ProfileStore.load(secrets: secrets);
    await store.saveProfile(_profile);
    final session = SshSessionProvider(store)..prefill(_profile);
    addTearDown(session.dispose);
    final sessions = SessionsController(store);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SessionsController>.value(value: sessions),
          ChangeNotifierProvider<SshSessionProvider>.value(value: session),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ko'),
          home: const Scaffold(body: ConnectPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (session, store);
  }

  CheckboxListTile box(WidgetTester tester) =>
      tester.widget<CheckboxListTile>(find.byKey(const ValueKey('connect-save-password')));

  testWidgets('a prefilled server puts the cursor in the password box', (tester) async {
    await pump(tester);
    final focused = tester.widgetList<EditableText>(find.byType(EditableText)).where((e) => e.focusNode.hasFocus);
    expect(focused.single.obscureText, isTrue);
  });

  testWidgets('off by default when nothing is saved', (tester) async {
    await pump(tester);
    expect(box(tester).value, isFalse);
    expect(box(tester).onChanged, isNotNull);
  });

  testWidgets('a saved password is filled in and the box is ticked', (tester) async {
    final memory = MemorySecretStore();
    SharedPreferences.setMockInitialValues({});
    final pre = await ProfileStore.load(secrets: memory);
    await pre.saveSecret('7', const SshSecret(password: 'pw'));
    final ids = (await SharedPreferences.getInstance()).getStringList('ssh_saved_secrets');

    // 같은 보관소와 저장 목록으로 다시 연다.
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({'ssh_saved_secrets': ids!});
    final store = await ProfileStore.load(secrets: memory);
    await store.saveProfile(_profile);
    final session = SshSessionProvider(store)..prefill(_profile);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SessionsController>.value(value: SessionsController(store)),
          ChangeNotifierProvider<SshSessionProvider>.value(value: session),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ko'),
          home: const Scaffold(body: ConnectPanel()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(box(tester).value, isTrue);
    final password = tester.widgetList<TextField>(find.byType(TextField)).firstWhere((f) => f.obscureText);
    expect(password.controller!.text, 'pw');
  });

  testWidgets('unticking "save this connection" disables the password box', (tester) async {
    await pump(tester);
    await tester.tap(find.text('이 접속 정보 저장'));
    await tester.pump();
    expect(box(tester).onChanged, isNull);
    expect(box(tester).value, isFalse);
  });

  testWidgets('without a secure store the box is disabled and says why', (tester) async {
    await pump(tester, secrets: MemorySecretStore(available: false));
    expect(box(tester).onChanged, isNull);
    expect(find.textContaining('비밀번호를 저장할 수 없습니다'), findsOneWidget);
  });
}
