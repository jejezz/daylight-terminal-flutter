/// 한 탭의 칸 크기(사용자가 구분선을 끌어 정한 값). 화면은 창 크기에 맞춰 좁혀 그리지만 여기 값은 그대로 둔다.
/// 지난번 작업을 되살릴 때 같이 돌아온다 (`TabStateCodec`의 `sizes`).
class PaneSizes {
  /// 왼쪽 탐색기의 폭.
  double explorerWidth = 320;

  /// 터미널 아래 LineSender의 높이와 오른쪽 편집기의 폭 (보통 배치).
  double senderHeight = 160;
  double editorWidth = 460;

  /// LineSender와 편집기 자리를 바꿨을 때: 오른쪽 LineSender의 폭과 터미널 아래 편집기의 높이.
  double senderWidth = 380;
  double editorHeight = 300;

  Map<String, Object?> toJson() => {
    'explorerWidth': explorerWidth,
    'senderHeight': senderHeight,
    'editorWidth': editorWidth,
    'senderWidth': senderWidth,
    'editorHeight': editorHeight,
  };

  /// [json]에서 읽는다. 없거나 이상한 값(숫자가 아니거나 0 이하)은 지금 값을 둔다.
  void apply(Object? json) {
    if (json is! Map) return;
    double read(String key, double current) {
      final v = json[key];
      return v is num && v.isFinite && v > 0 ? v.toDouble() : current;
    }

    explorerWidth = read('explorerWidth', explorerWidth);
    senderHeight = read('senderHeight', senderHeight);
    editorWidth = read('editorWidth', editorWidth);
    senderWidth = read('senderWidth', senderWidth);
    editorHeight = read('editorHeight', editorHeight);
  }
}
