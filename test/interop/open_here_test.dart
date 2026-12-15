import 'dart:io';

import 'package:daylight_terminal/main.dart' show parseCwdArg;
import 'package:daylight_terminal/models/local_shell.dart';
import 'package:daylight_terminal/services/local_shell_finder.dart';
import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/state/local_shell_session.dart';
import 'package:daylight_terminal/state/sessions_controller.dart';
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
