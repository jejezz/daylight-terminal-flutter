import 'package:flutter/services.dart';

import '../state/sessions_controller.dart';
import 'diag_log.dart';

/// Windows가 전원을 끄거나 로그오프할 때의 알림. 창 닫기(`didRequestAppExit`)와 달라서 `windows/runner`가
/// `WM_QUERYENDSESSION`을 받아 이 채널로 알리고, 저장이 끝날 때까지 잠깐 기다린다.
const sessionEndChannel = MethodChannel('daylight_terminal/session_end');

void listenForSessionEnd(SessionsController sessions, {Future<void> Function()? alsoSave}) {
  sessionEndChannel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'save':
        final done = DiagLog.begin('sessionEnd.save');
        await sessions.saveForSessionEnd();
        await alsoSave?.call(); // 창 위치 (화면 분할처럼 이동 알림이 안 오는 경우가 있다)
        done();
      case 'cancel':
        DiagLog.log('sessionEnd.cancelled');
        sessions.sessionEndCancelled();
    }
  });
}
