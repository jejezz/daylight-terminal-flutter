import 'dart:convert';

import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/secret_store.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/address_book_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _saved = [
  {'id': '1', 'host': 'a.example', 'port': 22, 'username': 'root', 'name': 'Web', 'group': 'Prod', 'note': 'nginx'},
  {'id': '2', 'host': 'b.example', 'port': 2200, 'username': 'ubuntu', 'group': 'Prod'},
  {'id': '3', 'host': 'c.example', 'port': 22, 'username': 'me', 'name': 'Home NAS'},
];

Future<(SessionsController, ProfileStore)> _pump(
  WidgetTester tester, {
  Object? profiles = _saved,
  Map<String, String> passwords = const {},
}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  SharedPreferences.setMockInitialValues({if (profiles != null) 'ssh_profiles': jsonEncode(profiles)});
  final store = await ProfileStore.load();
  for (final e in passwords.entries) {
    await store.saveSecret(e.key, SshSecret(password: e.value));
  }
  final sessions = SessionsController(store);
  await tester.pumpWidget(
    ChangeNotifierProvider<SessionsController>.value(
      value: sessions,
      child: MaterialApp(
        theme: AppTheme.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('ko'),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(onPressed: () => showAddressBook(context), child: const Text('open')),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return (sessions, store);
}

void main() {
  testWidgets('lists connections grouped, ungrouped last, with names or user@host', (tester) async {
    await _pump(tester);
    expect(find.text('주소록'), findsOneWidget);
    expect(find.text('Prod'), findsOneWidget);
    expect(find.text('그룹 없음'), findsOneWidget);
    expect(find.text('Web'), findsOneWidget); // 이름이 있으면 이름
    expect(find.text('ubuntu@b.example:2200'), findsWidgets); // 이름이 없으면 user@host(:port)
    expect(find.textContaining('nginx'), findsOneWidget);
    // Prod 그룹이 '그룹 없음'보다 먼저 나온다.
    expect(tester.getTopLeft(find.text('Prod')).dy, lessThan(tester.getTopLeft(find.text('그룹 없음')).dy));
  });

  testWidgets('search filters by name, host, group and note', (tester) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField).first, 'nas');
    await tester.pump();
    expect(find.text('Home NAS'), findsOneWidget);
    expect(find.text('Web'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'prod');
    await tester.pump();
    expect(find.text('Web'), findsOneWidget);
    expect(find.text('Home NAS'), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'zzz');
    await tester.pump();
    expect(find.text('검색 결과가 없습니다'), findsOneWidget);
  });

  testWidgets('add a new connection and it is persisted without any secret', (tester) async {
    final (_, store) = await _pump(tester, profiles: null);
    expect(find.textContaining('저장된 접속이 없습니다'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '새 접속'));
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), 'My Server'); // 이름
    await tester.enterText(fields.at(1), 'Lab'); // 그룹
    await tester.enterText(fields.at(2), '10.0.0.5'); // 호스트
    await tester.enterText(fields.at(4), 'dev'); // 사용자
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();

    expect(find.text('My Server'), findsOneWidget);
    final p = store.profiles().single;
    expect((p.name, p.group, p.host, p.port, p.username), ('My Server', 'Lab', '10.0.0.5', 22, 'dev'));
    expect(p.toJson().keys, isNot(contains('password')));
  });

  testWidgets('save is disabled until host and user are filled', (tester) async {
    await _pump(tester, profiles: null);
    await tester.tap(find.widgetWithText(FilledButton, '새 접속'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, '저장')).onPressed, isNull);
  });

  testWidgets('edit keeps the id and delete asks first', (tester) async {
    final (_, store) = await _pump(tester);
    await tester.tap(find.byTooltip('편집').first);
    await tester.pumpAndSettle();
    final fields = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(fields.at(0), 'Renamed');
    await tester.tap(find.widgetWithText(FilledButton, '저장'));
    await tester.pumpAndSettle();
    expect(store.profiles(), hasLength(3));
    expect(store.profiles().map((p) => p.name), contains('Renamed'));

    await tester.tap(find.byTooltip('삭제').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '취소')); // 취소하면 남는다
    await tester.pumpAndSettle();
    expect(store.profiles(), hasLength(3));

    await tester.tap(find.byTooltip('삭제').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '삭제'));
    await tester.pumpAndSettle();
    expect(store.profiles(), hasLength(2));
  });

  testWidgets('connecting asks for the password and cancel changes nothing', (tester) async {
    final (sessions, _) = await _pump(tester);
    await tester.tap(find.byTooltip('연결').first);
    await tester.pumpAndSettle();
    expect(find.text('"비밀번호도 저장"을 고를 때만 저장됩니다'), findsOneWidget);
    // 비밀번호 저장은 기본으로 꺼져 있다.
    final save = tester.widget<CheckboxListTile>(find.byKey(const ValueKey('prompt-save-password')));
    expect(save.value, isFalse);
    expect(save.onChanged, isNotNull);
    await tester.tap(find.widgetWithText(TextButton, '취소'));
    await tester.pumpAndSettle();
    expect(sessions.sessions, hasLength(1));
    expect(find.text('주소록'), findsOneWidget); // 주소록은 열려 있다
  });

  testWidgets('a saved password is marked and can be forgotten; deleting the profile removes it too', (tester) async {
    final (_, store) = await _pump(tester, passwords: {'1': 'pw'});
    expect(find.byTooltip('비밀번호 저장됨 — 눌러서 지우기'), findsOneWidget);
    expect((await store.secretFor('1'))?.password, 'pw');

    await tester.tap(find.byTooltip('비밀번호 저장됨 — 눌러서 지우기'));
    await tester.pumpAndSettle();
    expect(store.hasSecret('1'), isFalse);
    expect(await store.secretFor('1'), isNull);
    expect(find.byTooltip('비밀번호 저장됨 — 눌러서 지우기'), findsNothing);

    await store.saveSecret('2', const SshSecret(password: 'x', passphrase: 'y'));
    await store.deleteProfile('2');
    expect(store.hasSecret('2'), isFalse);
  });

  test('secrets never go into the profile list, and an empty secret is not stored', () async {
    SharedPreferences.setMockInitialValues({});
    final memory = MemorySecretStore();
    final store = await ProfileStore.load(secrets: memory);
    await store.saveSecret('9', const SshSecret(password: 'p1', passphrase: 'k1'));
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys()) {
      expect('${prefs.get(k)}', isNot(contains('p1')));
    }
    final back = await store.secretFor('9');
    expect((back?.password, back?.passphrase), ('p1', 'k1'));
    await store.saveSecret('9', const SshSecret());
    expect(store.hasSecret('9'), isFalse);
    expect(memory.values, isEmpty);
  });

  test('without a secure store nothing can be saved', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await ProfileStore.load(secrets: MemorySecretStore(available: false));
    expect(store.canSaveSecrets, isFalse);
    expect(await store.saveSecret('1', const SshSecret(password: 'p')), isFalse);
    expect(store.hasSecret('1'), isFalse);
  });
}
