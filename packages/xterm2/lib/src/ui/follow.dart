import 'package:flutter/foundation.dart';

/// 새 출력을 따라 맨 아래로 스크롤할지(자동 스크롤)의 상태. Logcat처럼, 사용자가 위로 스크롤하거나 [pause]하면 보던
/// 자리에 머물고, 맨 아래까지 내리거나 [resume]하면(키 입력도) 다시 따라간다.
///
/// 보는 쪽(터미널 렌더 객체 등)이 [report]로 지금 상태를 알리고, UI는 이 객체를 들어 상태를 보여 주고 바꾼다.
class TerminalFollow extends ChangeNotifier {
  bool _paused = false;
  bool _following = true;
  int _newLines = 0;
  int _resumeGeneration = 0;

  /// 사용자가 일시 정지를 켰는가 (맨 아래에 있어도 따라가지 않는다).
  bool get paused => _paused;

  /// 지금 새 출력을 따라가고 있는가.
  bool get following => _following;

  /// 따라가기를 멈춘 뒤 새로 쌓인 줄 수.
  int get newLines => _newLines;

  /// [resume]을 부를 때마다 늘어난다 — 보는 쪽이 이 값이 바뀌면 맨 아래로 간다.
  int get resumeGeneration => _resumeGeneration;

  /// 지금 자리에서 멈춘다.
  void pause() {
    if (_paused) return;
    _paused = true;
    _following = false;
    notifyListeners();
  }

  /// 맨 아래로 가서 다시 따라간다.
  void resume() {
    if (!_paused && _following) return;
    _paused = false;
    _following = true;
    _newLines = 0;
    _resumeGeneration++;
    notifyListeners();
  }

  /// 멈춰 있으면 [resume], 따라가고 있으면 [pause].
  void toggle() => _following ? pause() : resume();

  /// 보는 쪽에서: 사용자가 맨 아래까지 스크롤했으니 일시 정지를 푼다. 알리지 않는다 — 이어지는 [report]가 알린다.
  void reachedBottom() => _paused = false;

  /// 보는 쪽에서 지금 상태를 알린다. 바뀐 것이 있을 때만 알린다.
  void report({required bool following, required int newLines}) {
    if (following == _following && newLines == _newLines) return;
    _following = following;
    _newLines = newLines;
    notifyListeners();
  }
}
