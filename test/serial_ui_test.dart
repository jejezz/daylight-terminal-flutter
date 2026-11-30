import 'dart:io';

import 'package:daylight_terminal/l10n/app_localizations.dart';
import 'package:daylight_terminal/models/serial_settings.dart';
import 'package:daylight_terminal/screens/home_screen.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/settings/app_settings.dart';
import 'package:daylight_terminal/settings/terminal_prefs.dart';
import 'package:daylight_terminal/state/serial_session.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/state/terminal_session.dart';
import 'package:daylight_terminal/theme/app_theme.dart';
import 'package:daylight_terminal/widgets/hex_view.dart';
import 'package:daylight_terminal/widgets/line_sender.dart';
import 'package:daylight_terminal/widgets/local_folder_pane.dart';
import 'package:daylight_terminal/widgets/serial_connect_panel.dart';
import 'package:daylight_terminal/widgets/terminal_pane.dart';
import 'package:flutter/material.dart';
import 'package:daylight_terminal/theme/phosphor_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_serial.dart';

void main() {
  late FakeSerialService serial;

  setUp(() => serial = FakeSerialService());

  Future<SessionsController> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    SharedPreferences.setMockInitialValues({});
    final sessions = SessionsController(await ProfileStore.load(), serialFactory: () => serial);
    final settings = await AppSettings.load();
    final prefs = await TerminalPrefs.load();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SessionsController>.value(value: sessions),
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
    return sessions;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  testWidgets('the + menu opens a serial tab that shows the port form first', (tester) async {
    final sessions = await pumpApp(tester);
    await tester.tap(find.byTooltip('새 연결'));
    await settle(tester);
    await tester.tap(find.ancestor(of: find.text('시리얼 포트'), matching: find.byType(PopupMenuItem<Object>)));
    await settle(tester);

    expect(sessions.sessions, hasLength(2));
    expect(sessions.current, isA<SerialSession>());
    expect(find.byType(SerialConnectPanel), findsOneWidget);
    expect(find.byType(TerminalPane), findsNothing);
    expect(find.byIcon(PhosphorIconsDuotone.usb), findsWidgets); // 탭 아이콘
    expect(find.text('새 시리얼 연결'), findsOneWidget); // 이름 없는 탭은 종류를 알려 준다
  });

  testWidgets('the connect form on an empty SSH tab can turn it into a serial tab', (tester) async {
    final sessions = await pumpApp(tester);
    await tester.ensureVisible(find.text('시리얼 연결'));
    await tester.tap(find.text('시리얼 연결'));
    await settle(tester);
    expect(sessions.sessions, hasLength(1)); // 빈 탭을 그 자리에서 바꾼다
    expect(sessions.current, isA<SerialSession>());
  });

  testWidgets('the form connects with the chosen port and line settings', (tester) async {
    final session = SerialSession(service: serial);
    addTearDown(session.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<SerialSession>.value(
        value: session,
        child: MaterialApp(
          theme: AppTheme.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ko'),
          home: Scaffold(body: SerialConnectPanel(portLister: () => ['COM3', 'COM4'])),
        ),
      ),
    );

    // 포트를 고르기 전에는 연결할 수 없다.
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);

    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('COM4').last);
    await tester.pumpAndSettle();
    session
      ..setPendingParity(SerialParity.odd)
      ..setPendingStopBits(2);
    await tester.pump();

    await tester.enterText(find.byType(TextField), '9600');
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();

    expect(session.connected, isTrue);
    final used = serial.openedWith!;
    expect((used.portName, used.baudRate, used.parity, used.stopBits), ('COM4', 9600, SerialParity.odd, 2));
  });

  testWidgets('a connected serial tab shows folder view, terminal, bar, sender and can switch to hex', (tester) async {
    // 진짜 파일 입출력은 가짜 시계 밖(runAsync)에서 해야 끝난다.
    final tmp = (await tester.runAsync(() => Directory.systemTemp.createTemp('dt_serial_ui_')))!;
    addTearDown(() => tmp.deleteSync(recursive: true));
    File('${tmp.path}${Platform.pathSeparator}log.txt').writeAsStringSync('x');

    final sessions = await pumpApp(tester);
    final session = sessions.addSerial();
    await tester.runAsync(() => session.loadFolder(tmp.path));
    session.connect(const SerialSettings(portName: 'COM3'));
    await settle(tester);

    expect(find.byType(LocalFolderPane), findsOneWidget);
    expect(find.byType(TerminalPane), findsOneWidget);
    expect(find.byType(LineSender), findsOneWidget);
    expect(find.text('log.txt'), findsOneWidget);
    // 셸이 없으니 "터미널을 이 폴더로 이동" 메뉴는 없다.
    expect(find.byIcon(PhosphorIconsDuotone.arrowsLeftRight), findsNothing);

    serial.emitBytes([0x41, 0x42]);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await settle(tester);
    expect(find.text('수신 4 바이트'), findsNothing); // 깨우는 Enter는 보낸 것이지 받은 것이 아니다
    expect(find.text('수신 2 바이트'), findsOneWidget);

    await tester.tap(find.byTooltip('Hex 보기'));
    await settle(tester);
    expect(find.byType(HexView), findsOneWidget);
    expect(find.textContaining('41 42'), findsOneWidget);
    expect(session.status, SessionStatus.connected);
  });

  testWidgets('the first tab offers everything; a tab opened from the + menu as SSH shows only the SSH form', (
    tester,
  ) async {
    await pumpApp(tester);
    // 처음 탭: SSH 폼 + 시리얼 + (셸이 있으면) 로컬 셸 구역.
    expect(find.text('서버에 연결'), findsOneWidget);
    expect(find.text('시리얼 연결'), findsOneWidget);

    await tester.tap(find.byTooltip('새 연결'));
    await settle(tester);
    await tester.tap(find.ancestor(of: find.text('SSH 연결'), matching: find.byType(PopupMenuItem<Object>)));
    await settle(tester);
    // 새 탭(SSH)에는 시리얼 버튼이 없다.
    expect(find.text('서버에 연결'), findsOneWidget);
    expect(find.text('시리얼 연결'), findsNothing);
    expect(find.text('새 SSH 연결'), findsOneWidget); // 탭 이름
    expect(find.text('새 연결'), findsOneWidget); // 처음 탭
  });

  testWidgets('disconnecting keeps the layout and the sender text; only the terminal area becomes the connect form', (
    tester,
  ) async {
    final sessions = await pumpApp(tester);
    final session = sessions.addSerial();
    session.connect(const SerialSettings(portName: 'COM3'));
    await settle(tester);
    await tester.enterText(find.descendant(of: find.byType(LineSender), matching: find.byType(TextField)), 'AT\nATI');
    await tester.pump();

    // 연결 끊기 버튼은 터미널 위(시리얼 도구 줄)에 있다.
    await tester.tap(find.byTooltip('연결 끊기'));
    await settle(tester);
    expect(session.connected, isFalse);
    expect(find.byType(SerialConnectPanel), findsOneWidget); // 터미널 자리에
    expect(find.byType(TerminalPane), findsNothing);
    expect(find.byType(LineSender), findsOneWidget); // 그대로 남는다
    expect(find.byType(LocalFolderPane), findsOneWidget);
    expect(session.senderScript.controller.text, 'AT\nATI');
    expect(find.text('AT\nATI'), findsOneWidget);

    // 장치가 뽑혀도 같다.
    session.connect(const SerialSettings(portName: 'COM3'));
    await settle(tester);
    expect(find.byType(TerminalPane), findsOneWidget);
    await serial.endStream();
    await settle(tester);
    expect(find.byType(SerialConnectPanel), findsOneWidget);
    expect(find.byType(LineSender), findsOneWidget);
    expect(session.senderScript.controller.text, 'AT\nATI');
  });

  testWidgets('closing a tab with more than 100K unsaved sender characters asks first', (tester) async {
    final sessions = await pumpApp(tester);
    final session = sessions.addSerial();
    session.connect(const SerialSettings(portName: 'COM3'));
    await settle(tester);
    session.senderScript.controller.text = 'x' * 100000;
    await tester.pump();

    await tester.tap(find.byTooltip(RegExp('^탭 닫기')).last);
    await settle(tester);
    expect(find.text('저장하지 않은 큰 내용이 있습니다'), findsOneWidget);
    expect(find.textContaining('100K'), findsOneWidget);
    await tester.tap(find.text('돌아가서 저장'));
    await settle(tester);
    expect(sessions.sessions, contains(session));

    await tester.tap(find.byTooltip(RegExp('^탭 닫기')).last);
    await settle(tester);
    await tester.tap(find.text('저장하지 않고 닫기'));
    await settle(tester);
    expect(sessions.sessions, isNot(contains(session)));
  });

  testWidgets('a small unsaved script closes without asking', (tester) async {
    final sessions = await pumpApp(tester);
    final session = sessions.addSerial();
    session.connect(const SerialSettings(portName: 'COM3'));
    await settle(tester);
    session.senderScript.controller.text = 'short';
    await tester.pump();
    await tester.tap(find.byTooltip(RegExp('^탭 닫기')).last);
    await settle(tester);
    expect(find.text('저장하지 않은 큰 내용이 있습니다'), findsNothing);
    expect(sessions.sessions, isNot(contains(session)));
  });
}
