import 'dart:async';

import 'package:daylight_terminal/services/profile_store.dart';
import 'package:daylight_terminal/services/secret_store.dart';
import 'package:daylight_terminal/state/terminal_session.dart';

/// 모든 테스트: 탐색기 자동 새로 고침 타이머를 끈다 (`test/auto_refresh_test.dart`만 켠다).
/// 저장한 비밀번호는 메모리에만 둔다 (실제 키체인·DPAPI를 건드리지 않게).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TerminalSession.autoRefreshEnabled = false;
  ProfileStore.secretStoreFactory = (_) => MemorySecretStore();
  await testMain();
}
