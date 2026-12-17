import 'dart:convert';

import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/settings/terminal_prefs.dart';
import 'package:daylight_terminal/state/remote_editor_controller.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/remote_editor_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_remote_fs.dart';

void main() {
  late FakeRemoteFs fs;
  late RemoteEditorController controller;
  late TerminalPrefs prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await TerminalPrefs.load();
    fs = FakeRemoteFs()
      ..put('/a.conf', utf8.encode('port=22\nPort=23\n# port\n'))
      ..put('/b.conf', utf8.encode('port\n'));
    controller = RemoteEditorController(() => fs);
  });

  tearDown(() => controller.dispose());

  Future<void> pumpPane(WidgetTester tester, {double width = 1000}) async {
    tester.view.physicalSize = Size(width, 500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      ChangeNotifierProvider<TerminalPrefs>.value(
        value: prefs,
        child: MaterialApp(
          theme: AppTheme.dark(),
          locale: const Locale('ko'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: RemoteEditorPane(controller: controller)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  String count(WidgetTester tester) => tester.widget<Text>(find.byKey(const ValueKey('find-count'))).data!;

  Future<void> type(WidgetTester tester, String key, String text) async {
    await tester.enterText(find.byKey(ValueKey(key)), text);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.pumpAndSettle();
  }

  testWidgets('Ctrl+F finds and shows "which / how many"; Enter and F3 step around', (tester) async {
    final doc = await controller.open('/a.conf');
    await pumpPane(tester);
    await ctrl(tester, LogicalKeyboardKey.keyF);
    await type(tester, 'find-query', 'port');
    expect(count(tester), '1/3');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(count(tester), '2/3');
    expect(doc.text.selection, const TextSelection(baseOffset: 8, extentOffset: 12));
    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.sendKeyEvent(LogicalKeyboardKey.f3);
    await tester.pumpAndSettle();
    expect(count(tester), '1/3', reason: '끝에서 처음으로');
    await tap(tester, 'find-previous');
    expect(count(tester), '3/3');

    await tap(tester, 'find-case');
    expect(count(tester), endsWith('/2'));
    await type(tester, 'find-query', 'nothing');
    expect(count(tester), '없음');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('find-query')), findsNothing);
    expect(doc.text.shownMatches, isEmpty);
    expect(doc.modified, isFalse);
  });

  testWidgets('Ctrl+H replaces one, then all', (tester) async {
    final doc = await controller.open('/a.conf');
    await pumpPane(tester);
    await ctrl(tester, LogicalKeyboardKey.keyH);
    await type(tester, 'find-query', 'port');
    await type(tester, 'find-replacement', 'Port_port');

    await tap(tester, 'find-replace');
    expect(doc.text.text, 'Port_port=22\nPort=23\n# port\n');
    // 바꾼 글 안의 port는 건너뛰고 다음 줄을 가리킨다.
    expect(count(tester), '3/4');
    expect(doc.modified, isTrue);

    await type(tester, 'find-query', '=');
    await type(tester, 'find-replacement', ': ');
    await tap(tester, 'find-replace-all');
    expect(doc.text.text, 'Port_port: 22\nPort: 23\n# port\n');
    expect(find.text('2곳을 바꿨습니다'), findsOneWidget);
    expect(count(tester), '없음');
  });

  testWidgets('switching files searches the shown file; editing the text updates the count', (tester) async {
    final a = await controller.open('/a.conf');
    await pumpPane(tester);
    await ctrl(tester, LogicalKeyboardKey.keyF);
    await type(tester, 'find-query', 'port');

    final b = await controller.open('/b.conf');
    await tester.pumpAndSettle();
    expect(count(tester), '1/1');
    expect(a.text.shownMatches, isEmpty);

    b.text.text = 'port port';
    await tester.pumpAndSettle();
    expect(count(tester), endsWith('/2'));

    controller.close(b);
    await tester.pumpAndSettle();
    expect(count(tester), endsWith('/3'));
    controller.close(a);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('find-query')), findsNothing);
  });

  testWidgets('a far match is scrolled into view; the bar fits the narrowest pane', (tester) async {
    fs.put('/long.txt', utf8.encode('${'x\n' * 300}${' ' * 400}needle\n'));
    await controller.open('/long.txt');
    await pumpPane(tester, width: 260);
    await ctrl(tester, LogicalKeyboardKey.keyH);
    await type(tester, 'find-query', 'needle');
    final scrolls = tester
        .stateList<ScrollableState>(find.descendant(of: find.byType(TextField).last, matching: find.byType(Scrollable)))
        .toList();
    expect(scrolls, isNotEmpty);
    final field = tester.widgetList<TextField>(find.byType(TextField)).singleWhere((f) => f.expands);
    expect(field.scrollController!.offset, greaterThan(1000));
    final horizontal = tester
        .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .singleWhere((s) => s.scrollDirection == Axis.horizontal);
    expect(horizontal.controller!.offset, greaterThan(1000));
    expect(tester.takeException(), isNull);
  });
}
