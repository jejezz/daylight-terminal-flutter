import 'dart:io';

import 'package:daylight_terminal/models/line_ending.dart';
import 'package:daylight_terminal/models/local_shell.dart';
import 'package:daylight_terminal/models/ssh_profile.dart';
import 'package:daylight_terminal/services/draft_store.dart';
import 'package:daylight_terminal/services/local_shell_finder.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/restore_history.dart';
import 'package:daylight_terminal/services/session_end.dart';
import 'package:daylight_terminal/services/tab_store.dart';
import 'package:daylight_terminal/settings/restore_prefs.dart';
import 'package:daylight_terminal/state/local_shell_session.dart';
import 'package:daylight_terminal/state/serial_session.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/state/ssh_session_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/fake_pty.dart';

const _bash = LocalShell(id: 'bash', name: 'bash', executable: '/bin/bash', kind: ShellKind.posix);

class _Finder extends LocalShellFinder {
  @override
  Future<List<LocalShell>> find() async => const [_bash];
}

/// 전원이 꺼지거나 앱이 죽어도 남도록: 실행 중 자동 저장, 안전한 쓰기, OS 종료 알림.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late DraftStore drafts;
  final ptys = FakePtyFactory();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('dt_autosave_');
    drafts = DraftStore(Directory(p.join(tmp.path, 'drafts')));
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => tmp.delete(recursive: true));

  Future<void> wait([int ms = 200]) => Future<void>.delayed(Duration(milliseconds: ms));

  Future<SessionsController> launch({Duration every = Duration.zero}) async {
    final c =
        SessionsController(
            await ProfileStore.load(),
            shellFinder: _Finder(),
            ptyFactory: ptys.call,
            tabStore: await TabStore.load(),
            restorePrefs: await RestorePrefs.load(),
            draftStore: DraftStore(drafts.directory),
          )
          ..autoSaveInterval = every;
    await c.loadShells();
    await c.restoreTabs();
    await wait();
    return c;
  }

  LocalShellSession fill(SessionsController c) {
    final s = c.addLocal(_bash)!;
    s.senderScript.controller.text = 'typed while running';
    s.editor.newDocument().text.text = 'unsaved draft';
    s.terminal.write('some output\r\n');
    return s;
  }

  void expectFilled(SessionsController c) {
    final s = c.sessions.single as LocalShellSession;
    expect(s.senderScript.controller.text, 'typed while running');
    expect(s.editor.documents.single.text.text, 'unsaved draft');
    expect(s.bufferText(), contains('some output'));
  }

  test('typing is saved while running, so a kill loses nothing — also twice in a row', () async {
    const every = Duration(milliseconds: 100);
    final first = await launch(every: every);
    fill(first);
    await wait(400);
    first.dispose(); // 종료 처리 없음

    final second = await launch(every: every);
    expectFilled(second);
    second.dispose(); // 되살린 직후에 다시 죽어도

    final third = await launch();
    expectFilled(third);
    third.dispose();
  });

  test('the settings keep only the tab list; old drafts and temp files are removed', () async {
    final first = await launch(every: const Duration(milliseconds: 100));
    final s = fill(first);
    await wait(300);
    s.senderScript.controller.text = 'changed';
    await wait(300);

    expect((await TabStore.load()).read()!.tabs.single.state, isNull);
    final names = [for (final f in drafts.directory.listSync()) p.basename(f.path)];
    expect(names.where((n) => n.contains('-sender-')), hasLength(1));
    expect(names.where((n) => n.endsWith('.tmp')), isEmpty);
    expect(names, contains(DraftStore.sessionFile));
    first.dispose();
  });

  test('a shutdown notice saves at once and later changes do not overwrite it', () async {
    final first = await launch();
    listenForSessionEnd(first);
    final s = fill(first);

    Future<void> send(String method) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          sessionEndChannel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall(method)),
          (_) {},
        );

    await send('save');
    s.senderScript.controller.text = 'after the shells were killed';
    await first.saveTabsNow();
    expect(File(p.join(drafts.directory.path, DraftStore.sessionFile)).existsSync(), isTrue);
    first.dispose();

    final second = await launch();
    expectFilled(second);
    second.dispose();
  });

  test('layout choices come back: collapsed editor, tab order and selection, footer and serial settings', () async {
    const profile = SshProfile(id: 'x', host: '127.0.0.1', port: 1, username: 'u');
    drafts.directory.createSync(recursive: true);
    for (final n in ['a.txt', 'b.txt']) {
      File(p.join(drafts.directory.path, n)).writeAsStringSync(n);
    }
    SavedSshTab tab(Map<String, Object?> editor) =>
        SavedSshTab(profile, state: {'connected': true, 'explorer': false, 'editor': editor});
    SharedPreferences.setMockInitialValues({
      'open_tabs': SavedTabs([
        tab({'visible': false, 'current': -1, 'docs': <Object?>[]}),
        tab({
          'visible': true,
          'current': 0,
          'docs': [
            {'path': '/etc/a', 'modified': true, 'draft': 'a.txt'},
            {'modified': true, 'draft': 'b.txt'},
          ],
        }),
      ], 1).encode(),
    });

    for (var run = 0; run < 2; run++) {
      final c = await launch();
      expect(c.selected, 1);
      expect(c.sessions[0].editor!.visible, isFalse, reason: 'run $run');
      expect(c.sessions[0].explorerVisible, isFalse);
      if (run == 0) {
        c.addSerial()
          ..setViewMode(SerialViewMode.hex)
          ..setLocalEcho(true)
          ..setLineEnding(LineEnding.cr)
          ..setPendingPort('COM7');
        c.select(1);
      } else {
        final serial = c.sessions[2] as SerialSession;
        expect(serial.viewMode, SerialViewMode.hex);
        expect(serial.localEcho, isTrue);
        expect(serial.lineEnding, LineEnding.cr);
      }
      await c.prepareForExit();
      c.dispose();
      final editor = SavedTabs.decode(drafts.readSession())!.tabs[1].state!['editor'] as Map;
      expect([for (final d in editor['docs'] as List) (d as Map)['path']], ['/etc/a', null]);
      expect(editor['current'], 0);
    }
  });

  test('the history says how the last run ended and whether everything came back', () async {
    void start() => RestoreHistory.init(directory: Directory(p.join(tmp.path, 'logs')), version: 't');
    String read() => File(p.join(tmp.path, 'logs', RestoreHistory.fileName)).readAsStringSync();
    addTearDown(RestoreHistory.reset);

    start();
    final first = await launch(every: const Duration(milliseconds: 100));
    final file = File(p.join(tmp.path, 'notes.txt'))..writeAsStringSync('one');
    final s = fill(first);
    s.setExplorerVisible(false);
    (await s.editor.open(file.path)).text.text = 'two';
    await wait(400);
    first.dispose(); // 종료 처리 없음

    start();
    final second = await launch();
    expect(read(), contains('정상 종료가 아님'));
    expect(read(), contains('결과: 정상'));
    expect(read(), isNot(contains('문제:')));
    expect(read(), isNot(contains('unsaved draft')), reason: '글의 내용은 남기지 않는다');
    await second.prepareForExit();
    second.dispose();

    // 저장 파일 하나가 없어지면 알려 준다.
    drafts.directory.listSync().whereType<File>().firstWhere((f) => f.path.contains('-sender-')).deleteSync();
    start();
    final third = await launch();
    expect(read(), contains('창을 닫아 정상 종료'));
    expect(read(), contains('문제: 라인 전송기의 저장 파일이 없음'));
    expect(read(), contains('결과: 문제 1건'));
    third.dispose();
  });

  test('server edits survive an exit before the SSH tab reconnects', () async {
    const profile = SshProfile(id: 'x', host: '127.0.0.1', port: 1, username: 'u');
    drafts.directory.createSync(recursive: true);
    File(p.join(drafts.directory.path, 'old.txt')).writeAsStringSync('unsaved server edit');
    SharedPreferences.setMockInitialValues({
      'open_tabs': const SavedTabs([
        SavedSshTab(
          profile,
          state: {
            'connected': true,
            'remotePath': '/srv',
            'editor': {
              'visible': true,
              'current': 0,
              'docs': [
                {'path': '/etc/app.conf', 'modified': true, 'draft': 'old.txt', 'size': 3, 'mtime': 7},
              ],
            },
          },
        ),
      ], 0).encode(),
    });

    for (var run = 0; run < 2; run++) {
      final c = await launch();
      expect((c.sessions.single as SshSessionProvider).editor.pendingRestore.single.text, 'unsaved server edit');
      await c.prepareForExit();
      c.dispose();
      final state = SavedTabs.decode(drafts.readSession())!.tabs.single.state!;
      expect(state['remotePath'], '/srv');
      final doc = ((state['editor'] as Map)['docs'] as List).single as Map;
      expect(doc['path'], '/etc/app.conf');
      expect(doc['mtime'], 7);
      expect(drafts.read(doc['draft'] as String), 'unsaved server edit');
    }
  });
}
