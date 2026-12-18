import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// 지난번 작업이 제대로 저장되고 되살아났는지를 사람이 읽을 수 있게 남기는 기록 (`복원기록.log`).
///
/// 진단 기록(`DiagLog`)은 클릭·프레임까지 남겨 금방 밀려나므로 따로 둔다. 글의 내용과 서버 주소는 남기지 않고
/// 글자 수와 파일 이름만 남긴다. 이 PC의 파일 하나에만 쓰고 어디로도 보내지 않는다. [init]을 부르기 전에는 아무것도
/// 하지 않는다 (테스트 대부분은 부르지 않는다).
///
/// 지난 실행이 어떻게 끝났는지는 `restore-run.txt`로 안다: 켤 때 `running`을 적고, 정상적으로 끝나면 바꿔 적는다.
/// 다음에 켤 때도 `running`이면 강제 종료·전원 차단·충돌이다.
class RestoreHistory {
  RestoreHistory._(this._file, this._marker, this._maxBytes);

  static RestoreHistory? _instance;
  static const fileName = '복원기록.log';
  static const markerName = 'restore-run.txt';

  final File _file;
  final File _marker;
  final int _maxBytes;

  static String? get path => _instance?._file.path;

  /// [lastSaved]는 저장해 둔 것을 마지막으로 쓴 시각 (없으면 null).
  static void init({required Directory directory, required String version, DateTime? lastSaved, int maxBytes = 256 * 1024}) {
    try {
      directory.createSync(recursive: true);
      final history = RestoreHistory._(
        File(p.join(directory.path, fileName)),
        File(p.join(directory.path, markerName)),
        maxBytes,
      );
      final previous = history._marker.existsSync() ? history._marker.readAsStringSync() : null;
      _instance = history;
      log('=== 복원기록: 시작 (버전 $version)');
      log(switch (previous) {
        null => '지난 실행: 기록 없음',
        'exit' => '지난 실행: 창을 닫아 정상 종료',
        'sessionEnd' => '지난 실행: PC 전원 종료·로그오프 알림을 받고 저장한 뒤 종료',
        'sessionEndStarted' => '문제: 지난 실행은 전원 종료 알림을 받았지만 저장을 마치지 못함',
        _ => '지난 실행: 정상 종료가 아님 (강제 종료·전원 차단·충돌, 또는 앱을 두 개 띄움) — 자동 저장한 것으로 되살림',
      });
      if (lastSaved != null) log('마지막 저장 시각: ${_time(lastSaved)}');
      mark('running');
    } catch (e) {
      _instance = null;
      debugPrint('RestoreHistory init failed: $e');
    }
  }

  @visibleForTesting
  static void reset() => _instance = null;

  /// 이번 실행의 상태를 적는다 (`running`, `exit`, `sessionEnd`, `sessionEndStarted`).
  static void mark(String state) {
    try {
      _instance?._marker.writeAsStringSync(state, flush: true);
    } catch (_) {}
  }

  static String _time(DateTime t) => t.toIso8601String().substring(0, 19).replaceFirst('T', ' ');

  static void log(String line) {
    final i = _instance;
    if (i == null) return;
    try {
      if (i._file.existsSync() && i._file.lengthSync() > i._maxBytes) {
        i._file.renameSync('${i._file.path}.1'); // 이전 것은 하나만 남긴다
      }
      // 메모장에서 한글이 깨지지 않게 UTF-8 (writeAsString의 기본).
      i._file.writeAsStringSync('${_time(DateTime.now())}  $line\r\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // 기록 때문에 앱이 영향을 받으면 안 된다.
    }
  }
}
