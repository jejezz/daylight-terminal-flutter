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
import 'package:flutter/services.dart';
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

  testWidgets('the form polls the port list only while its tab is visible', (tester) async {
    // 가려진 탭의 폼도 트리에 남는다. 늘 읽으면 연결 안 한 시리얼 탭 하나가 하루 종일 CPU를 썼다.
    final session = SerialSession(service: serial);
    addTearDown(session.dispose);
    var ports = ['COM3'];
    var reads = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider<SerialSession>.value(
        value: session,
        child: MaterialApp(
          theme: AppTheme.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('ko'),
          home: Scaffold(
            body: SerialConnectPanel(
              portLister: () {
                reads++;
                return ports;
              },
            ),
          ),
        ),
      ),
    );
    expect(reads, 1); // 처음 한 번은 읽는다

    await tester.pump(const Duration(seconds: 10));
    expect(reads, 1, reason: 'a hidden tab must not poll');

    session.setActive(true);
    await tester.pump();
    expect(reads, 2, reason: 'becoming visible reads at once');
    ports = ['COM3', 'COM7'];
    await tester.pump(SerialConnectPanel.pollInterval);
    expect(reads, 3);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    expect(find.text('COM7'), findsWidgets); // 새로 꽂은 장치가 목록에 들어왔다
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    session.setActive(false);
    final before = reads;
    await tester.pump(const Duration(seconds: 10));
    expect(reads, before, reason: 'polling stops when the tab is hidden again');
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

  testWidgets('hex view: holds while scrolled up, selects rows and copies them', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final sessions = await pumpApp(tester);
    final session = sessions.addSerial();
    session.connect(const SerialSettings(portName: 'COM3'));
    session.setViewMode(SerialViewMode.hex);
    await settle(tester);
    serial.emit('A' * 16 * 200);
    await settle(tester);

    ScrollController controller() =>
        tester.widget<ListView>(find.byKey(const ValueKey('hex-rows'))).controller!;
    expect(controller().offset, closeTo(controller().position.maxScrollExtent, 1));
    expect(find.byKey(const ValueKey('jump-to-bottom')), findsNothing);

    controller().jumpTo(0);
    await settle(tester);
    serial.emit('B' * 16 * 10);
    await settle(tester);
    expect(controller().offset, 0, reason: '위를 보는 동안은 끌려 내려가지 않는다');
    expect(find.text('맨 아래로 (새 출력 10줄)'), findsOneWidget);

    // 첫 두 줄을 골라(클릭, Shift+클릭) 복사한다.
    await tester.tap(find.textContaining('00000000  41'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.textContaining('00000010  41'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expect(session.hexView.selection, (first: 0, last: 1));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await settle(tester);
    expect(copied.last.trim().split('\n'), hasLength(2));
    expect(copied.last, startsWith('00000000  41 41'));

    // 아래 줄의 복사 메뉴: Hex 값만.
    await tester.tap(find.byTooltip('Hex 복사 (고른 줄, 없으면 전체)'));
    await settle(tester);
    await tester.tap(find.text('Hex 값만 복사'));
    await settle(tester);
    expect(copied.last.split(RegExp(r'\s+')), List.filled(32, '41'));

    await tester.tap(find.byKey(const ValueKey('jump-to-bottom')));
    await settle(tester);
    expect(controller().offset, closeTo(controller().position.maxScrollExtent, 1));
    expect(find.byKey(const ValueKey('jump-to-bottom')), findsNothing);

    // 아래 줄의 버튼으로 맨 아래에서도 멈춘다.
    await tester.tap(find.byKey(const ValueKey('follow-toggle')));
    await settle(tester);
    final held = controller().offset;
    serial.emit('C' * 16 * 5);
    await settle(tester);
    expect(controller().offset, held);

    // 터미널 보기에 다녀와도 보던 자리에 있다.
    session.setViewMode(SerialViewMode.terminal);
    await settle(tester);
    session.setViewMode(SerialViewMode.hex);
    await settle(tester);
    expect(controller().offset, closeTo(held, 1));
  });
}
