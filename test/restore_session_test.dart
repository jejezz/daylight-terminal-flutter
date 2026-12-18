import 'dart:io';

import 'package:daylight_terminal/models/local_shell.dart';
import 'package:daylight_terminal/models/serial_settings.dart';
import 'package:daylight_terminal/models/ssh_profile.dart';
import 'package:daylight_terminal/services/draft_store.dart';
import 'package:daylight_terminal/services/local_shell_finder.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/remote_text_file.dart';
import 'package:daylight_terminal/services/tab_store.dart';
import 'package:daylight_terminal/settings/restore_prefs.dart';
import 'package:daylight_terminal/state/local_shell_session.dart';
import 'package:daylight_terminal/state/remote_editor_controller.dart';
import 'package:daylight_terminal/state/serial_session.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/state/ssh_session_provider.dart';
import 'package:daylight_terminal/state/terminal_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_pty.dart';
import 'helpers/fake_remote_fs.dart';
import 'helpers/fake_serial.dart';

const _bash = LocalShell(id: 'bash', name: 'bash', executable: '/bin/bash', kind: ShellKind.posix);

class _FixedFinder extends LocalShellFinder {
  @override
  Future<List<LocalShell>> find() async => const [_bash];
}

/// 앱을 끝낼 때 탭 안의 글·연결 상태를 적어 두고, 다시 켤 때 되살리기 (제안 2).
void main() {
  late Directory tmp;
  late DraftStore drafts;
  late FakePtyFactory ptys;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('dt_restore_session_');
    drafts = DraftStore(Directory(p.join(tmp.path, 'drafts')));
    ptys = FakePtyFactory();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  Future<SessionsController> launch({
    Future<bool> Function(SavedTabs)? ask,
    FakeSerialService? serial,
    List<String> ports = const [],
  }) async {
    final c = SessionsController(
      await ProfileStore.load(),
      shellFinder: _FixedFinder(),
      ptyFactory: ptys.call,
      serialFactory: serial == null ? null : () => serial,
      serialPorts: () => ports,
      tabStore: await TabStore.load(),
      restorePrefs: await RestorePrefs.load(),
      draftStore: drafts,
    )..askRestore = ask;
    await c.loadShells();
    await c.restoreTabs();
    return c;
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));

  test('a local tab brings back the terminal screen, the sender script and the editor files', () async {
    final file = File(p.join(tmp.path, 'notes.txt'))..writeAsStringSync('one\n');
    final first = await launch();
    final local = first.addLocal(_bash)!;
    await settle();
    local.terminal.write('previous output line\r\n');
    local.senderScript.controller.text = 'echo 1\necho 2';
    local.setExplorerVisible(false);
    local.paneSizes
      ..explorerWidth = 410
      ..senderHeight = 230
      ..editorWidth = 520
      ..senderWidth = 340
      ..editorHeight = 260;
    final editor = local.editor;
    final doc = await editor.open(file.path);
    doc.text.text = 'one changed\n';
    editor.newDocument().text.text = 'a brand new draft';
    await first.prepareForExit();
    // 끝내는 중에 늦게 오는 알림이 있어도 저장해 둔 상태를 덮지 않는다.
    local.setLineEnding(local.lineEnding);
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(SavedTabs.decode(drafts.readSession())!.tabs.single.state, isNotNull);
    first.dispose();
    expect(drafts.directory.existsSync(), isTrue);

    final second = await launch();
    await settle();
    final restored = second.sessions.single as LocalShellSession;
    expect(restored.explorerVisible, isFalse, reason: '접어 둔 탐색기는 접힌 채로');
    expect(restored.paneSizes.toJson().values, [410, 230, 520, 340, 260]);
    expect(restored.bufferText(), contains('previous output line'));
    expect(restored.senderScript.controller.text, 'echo 1\necho 2');
    expect(restored.senderScript.modified, isTrue);
    expect(restored.showsLayout, isTrue);

    final docs = restored.editor.documents;
    expect(docs, hasLength(2));
    expect(docs[0].path, file.path);
    expect(docs[0].text.text, 'one changed\n');
    expect(docs[0].modified, isTrue);
    expect(docs[1].isNew, isTrue);
    expect(docs[1].text.text, 'a brand new draft');
    second.dispose();
  });

  test('a file that changed on disk in between is not silently overwritten', () async {
    final file = File(p.join(tmp.path, 'conf.ini'))..writeAsStringSync('a=1\n');
    final first = await launch();
    final local = first.addLocal(_bash)!;
    await settle();
    (await local.editor.open(file.path)).text.text = 'a=2\n';
    await first.prepareForExit();
    first.dispose();

    // 다른 프로그램이 그사이 고쳤다.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    file.writeAsStringSync('a=1\nb=1\n');

    final second = await launch();
    await settle();
    expect(second.sessions.single.explorerVisible, isTrue, reason: '펼쳐 둔 것은 펼친 채로');
    final editor = (second.sessions.single as LocalShellSession).editor;
    final doc = editor.documents.single;
    expect(doc.text.text, 'a=2\n');
    final result = await editor.save(doc);
    expect(result.status, RemoteSaveStatus.conflict);
    expect(file.readAsStringSync(), 'a=1\nb=1\n');
    second.dispose();
  });

  test('"start fresh" restores nothing and forgets the saved tabs and drafts', () async {
    final first = await launch();
    first.addLocal(_bash)!.senderScript.controller.text = 'secret script';
    await settle();
    await first.prepareForExit();
    first.dispose();

    SavedTabs? asked;
    final second = await launch(
      ask: (saved) async {
        asked = saved;
        return false;
      },
    );
    expect(asked?.tabs, hasLength(1));
    expect(second.sessions.single, isNot(isA<LocalShellSession>()));
    expect(drafts.directory.existsSync(), isFalse);
    second.dispose();

    final third = await launch();
    expect(third.sessions.single, isNot(isA<LocalShellSession>()), reason: '기록도 지웠다');
    third.dispose();
  });

  test('"always" restores without asking', () async {
    await (await RestorePrefs.load()).setMode(RestoreMode.always);
    final first = await launch();
    first.addLocal(_bash)!;
    await settle();
    await first.prepareForExit();
    first.dispose();

    var asked = false;
    final second = await launch(
      ask: (_) async {
        asked = true;
        return false;
      },
    );
    expect(asked, isFalse);
    expect(second.sessions.single, isA<LocalShellSession>());
    second.dispose();
  });

  test('a serial tab that was open reopens only when its port is there', () async {
    final first = await launch(serial: FakeSerialService());
    final serial = first.addSerial();
    serial.connect(const SerialSettings(portName: 'COM7'));
    await settle();
    expect(serial.connected, isTrue);
    await first.prepareForExit();
    first.dispose();

    final missing = await launch(serial: FakeSerialService(), ports: const ['COM1']);
    await settle();
    expect((missing.sessions.single as SerialSession).connected, isFalse);
    expect((missing.sessions.single as SerialSession).showsLayout, isTrue, reason: '연결 폼은 터미널 자리에');
    await missing.prepareForExit();
    missing.dispose();

    // 위에서 끝낼 때 연결되어 있지 않았으므로, 다시 연결된 상태로 저장해 둔다.
    final again = await launch(serial: FakeSerialService());
    (again.sessions.single as SerialSession).connect(const SerialSettings(portName: 'COM7'));
    await settle();
    await again.prepareForExit();
    again.dispose();

    final present = await launch(serial: FakeSerialService(), ports: const ['COM7']);
    await settle();
    expect((present.sessions.single as SerialSession).connected, isTrue);
    present.dispose();
  });

  test('restore mode: default is ask, the old "off" setting becomes never', () async {
    expect((await RestorePrefs.load()).mode, RestoreMode.ask);
    SharedPreferences.setMockInitialValues({'restore_tabs': false});
    expect((await RestorePrefs.load()).mode, RestoreMode.never);
    final prefs = await RestorePrefs.load();
    await prefs.setMode(RestoreMode.always);
    expect((await RestorePrefs.load()).mode, RestoreMode.always);
  });

  test('server files reopen after connecting; untitled drafts come back at once', () async {
    final fs = FakeRemoteFs()..put('/etc/app.conf', 'x=1\n'.codeUnits);
    final editor = RemoteEditorController(() => fs);
    await editor.restoreDocuments([
      const RestoredDocument(path: '/etc/app.conf', text: 'x=2\n', modified: true),
      const RestoredDocument(path: '/gone.txt', text: 'kept\n', modified: true),
      const RestoredDocument(path: '/gone2.txt'),
      const RestoredDocument(text: 'new one', suggestedName: 'todo.md'),
    ]);
    final docs = editor.documents;
    expect(docs.map((d) => d.path), ['/etc/app.conf', null, null]);
    expect(docs[0].text.text, 'x=2\n');
    expect(docs[1].text.text, 'kept\n', reason: '없어진 파일의 저장하지 않은 글은 새 파일로 남는다');
    expect(docs[1].suggestedName, 'gone.txt');
    expect(docs[2].suggestedName, 'todo.md');
    editor.dispose();
  });

  test('an SSH tab that was connected reconnects with its saved password and retries; one without stays put', () async {
    // 아무도 듣지 않는 포트: 연결은 거부된다 (시도했는지와 다시 해 보는지만 본다).
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    SessionsController.autoConnectRetryDelays = const [Duration(milliseconds: 50)];
    addTearDown(() => SessionsController.autoConnectRetryDelays = const [Duration(seconds: 3), Duration(seconds: 8)]);

    final withPassword = SshProfile(id: 'a', host: '127.0.0.1', port: port, username: 'u');
    final withoutPassword = SshProfile(id: 'b', host: '127.0.0.1', port: port, username: 'u');
    SharedPreferences.setMockInitialValues({
      'open_tabs': SavedTabs([
        SavedSshTab(withPassword, state: const {'connected': true}),
        SavedSshTab(withoutPassword, state: const {'connected': true}),
      ], 0).encode(),
    });
    final store = await ProfileStore.load();
    await store.saveSecret('a', const SshSecret(password: 'pw'));
    final c = SessionsController(
      store,
      tabStore: await TabStore.load(),
      restorePrefs: await RestorePrefs.load(),
      draftStore: drafts,
    );
    await c.restoreTabs();
    final a = c.sessions[0] as SshSessionProvider;
    final b = c.sessions[1] as SshSessionProvider;
    // 저장한 비밀번호를 읽은 뒤 연결을 시작한다.
    for (var i = 0; i < 50 && a.status == SessionStatus.idle; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(a.status, isNot(SessionStatus.idle));
    expect(a.profile?.id, 'a');

    // 거부되면 한 번 더 해 보고(재시도 1번), 그래도 안 되면 오류로 남는다.
    var sawError = false;
    var retried = false;
    for (var i = 0; i < 200; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      if (a.status == SessionStatus.error) sawError = true;
      if (sawError && a.status == SessionStatus.connecting) retried = true;
      if (retried && a.status == SessionStatus.error) break;
    }
    expect(retried, isTrue);
    expect(a.status, SessionStatus.error);
    expect(b.status, SessionStatus.idle, reason: '비밀번호가 없으면 다시 연결 폼에서 사용자가 넣는다');
    c.dispose();
  });
}
