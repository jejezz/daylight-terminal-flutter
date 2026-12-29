import 'dart:io';

import 'package:daylight_terminal/main.dart' show parseCwdArg, parseSshArg;
import 'package:daylight_terminal/models/local_shell.dart';
import 'package:daylight_terminal/models/ssh_profile.dart';
import 'package:daylight_terminal/services/local_shell_finder.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/secret_store.dart';
import 'package:daylight_terminal/state/local_shell_session.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
import 'package:daylight_terminal/state/ssh_session_provider.dart';
import 'package:daylight_terminal/state/terminal_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_pty.dart';

const _bash = LocalShell(id: 'bash', name: 'bash', executable: '/bin/bash', kind: ShellKind.posix);

class _FixedFinder extends LocalShellFinder {
  @override
  Future<List<LocalShell>> find() async => const [_bash];
}

void main() {
  group('parseCwdArg', () {
    test('--cwd 다음 인자를 폴더로 읽는다', () {
      expect(parseCwdArg(['--cwd', r'C:\work']), r'C:\work');
      expect(parseCwdArg(['--cwd=/home/a b']), '/home/a b');
    });

    test('없거나 비어 있으면 null', () {
      expect(parseCwdArg([]), isNull);
      expect(parseCwdArg(['--cwd']), isNull);
      expect(parseCwdArg(['--cwd', '']), isNull);
      expect(parseCwdArg(['--cwd=']), isNull);
    });
  });

  group('parseSshArg', () {
    test('user@host:port를 읽는다', () {
      const want = (username: 'me', host: '10.0.0.5', port: 2222);
      expect(parseSshArg(['--ssh', 'me@10.0.0.5:2222']), want);
      expect(parseSshArg(['--ssh=me@10.0.0.5:2222']), want);
      expect(parseSshArg(['--ssh', 'me@box']), (username: 'me', host: 'box', port: 22));
      expect(parseSshArg(['--ssh', 'me@corp@box:22']), (username: 'me@corp', host: 'box', port: 22));
    });

    test('IPv6 주소', () {
      expect(parseSshArg(['--ssh', 'me@[fe80::1]:2222']), (username: 'me', host: 'fe80::1', port: 2222));
      expect(parseSshArg(['--ssh', 'me@[fe80::1]']), (username: 'me', host: 'fe80::1', port: 22));
      expect(parseSshArg(['--ssh', 'me@fe80::1']), (username: 'me', host: 'fe80::1', port: 22));
    });

    test('없거나 알아볼 수 없으면 null', () {
      for (final args in [
        <String>[],
        ['--ssh'],
        ['--ssh='],
        ['--ssh', 'box'],
        ['--ssh', '@box'],
        ['--ssh', 'me@'],
        ['--ssh', 'me@:22'],
        ['--ssh', 'me@box:'],
        ['--ssh', 'me@box:0'],
        ['--ssh', 'me@box:70000'],
        ['--ssh', 'me@[fe80::1'],
        ['--ssh', 'me@box -x'],
      ]) {
        expect(parseSshArg(args), isNull, reason: '$args');
      }
    });
  });

  group('addSshTo', () {
    const saved = SshProfile(id: '7', host: '127.0.0.1', port: 1, username: 'me', name: '내 서버');

    Future<SessionsController> controller({bool secret = false}) async {
      SharedPreferences.setMockInitialValues({});
      SessionsController.autoConnectRetryDelays = const [];
      addTearDown(() => SessionsController.autoConnectRetryDelays = const [Duration(seconds: 3), Duration(seconds: 8)]);
      final store = await ProfileStore.load(secrets: MemorySecretStore());
      await store.saveProfile(saved);
      if (secret) await store.saveSecret('7', const SshSecret(password: 'pw'));
      return SessionsController(store, shellFinder: _FixedFinder(), ptyFactory: FakePtyFactory().call);
    }

    test('모르는 서버면 채워진 폼을 보이고 연결하지 않는다', () async {
      final c = await controller();
      final s = c.addSshTo(username: 'root', host: '10.0.0.5', port: 2222);
      await pumpEventQueue();
      expect(c.current, same(s));
      expect(s.profile!.address, 'root@10.0.0.5:2222');
      expect(s.status, SessionStatus.idle);
      expect(c.store.profiles(), hasLength(1), reason: '주소록에 멋대로 더하지 않는다');
    });

    test('주소록에 같은 서버가 있으면 그 접속을 쓴다', () async {
      final c = await controller();
      final s = c.addSshTo(username: 'me', host: '127.0.0.1', port: 1);
      await pumpEventQueue();
      expect(s.profile!.id, '7');
      expect(s.status, SessionStatus.idle, reason: '저장한 비밀번호가 없으면 묻는다');
    });

    test('저장한 비밀번호가 있으면 바로 연결한다', () async {
      final c = await controller(secret: true);
      final s = c.addSshTo(username: 'me', host: '127.0.0.1', port: 1);
      final seen = <SessionStatus>{};
      s.addListener(() => seen.add(s.status));
      await pumpEventQueue();
      expect(seen, contains(SessionStatus.connecting));
    });

    test('처음 켠 빈 탭은 그 자리를 쓰고, 쓰던 탭은 남긴다', () async {
      final c = await controller();
      expect(c.sessions, hasLength(1));
      final first = c.addSshTo(username: 'root', host: 'a', port: 22);
      expect(c.sessions, [first]);
      final second = c.addSshTo(username: 'root', host: 'b', port: 22);
      expect(c.sessions, [first, second]);
      expect(c.current, same(second));
    });
  });

  group('addLocalAt', () {
    late Directory tmp;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tmp = Directory.systemTemp.createTempSync('dt_cwd_');
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    Future<SessionsController> controller() async {
      final c = SessionsController(
        await ProfileStore.load(),
        shellFinder: _FixedFinder(),
        ptyFactory: FakePtyFactory().call,
      );
      await c.loadShells();
      return c;
    }

    test('그 폴더에서 시작하는 셸 탭을 연다', () async {
      final c = await controller();
      final session = c.addLocalAt(tmp.path)!;
      expect(session, isA<LocalShellSession>());
      expect(session.folderPath, tmp.path);
      expect(c.current, same(session));
    });

    test('없는 폴더면 기본 시작 폴더로 연다', () async {
      final c = await controller();
      final session = c.addLocalAt('${tmp.path}${Platform.pathSeparator}nope')!;
      expect(session.folderPath, LocalShellSession.homeDirectory());
    });
  });
}
