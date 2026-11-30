import 'package:flutter/widgets.dart';

/// LineSender의 글과 연결된 파일. 화면(위젯)이 아니라 탭(세션)이 들고 있어서, 연결이 끊기거나 화면 구성이 바뀌어
/// LineSender 위젯이 다시 만들어져도 글이 남는다.
class SenderScript {
  final controller = TextEditingController();

  /// 편집 중인 파일. 아직 저장한 적 없는 새 스크립트면 null.
  String? path;

  /// 파일에 저장된(또는 방금 불러온) 내용과 그 파일의 줄바꿈.
  String savedText = '';
  String eol = '\n';

  /// 서버 파일을 끌어와서 연 경우 — 열린 것은 임시 사본이라 저장해도 서버에 반영되지 않는다.
  bool remoteCopy = false;

  /// 끝에 붙은 빈 줄은 무시하고 비교한다 — 마지막 줄을 보내면 자동으로 새 줄이 붙는데, 그것만으로 "변경됨"이
  /// 되면 스크립트를 끝까지 실행할 때마다 저장하라는 표시가 뜨기 때문이다.
  static String trimEnd(String s) => s.replaceFirst(RegExp(r'\n+$'), '');

  /// 저장하지 않은 변경이 있는가.
  bool get modified => path != null ? trimEnd(controller.text) != trimEnd(savedText) : controller.text.isNotEmpty;

  void dispose() => controller.dispose();
}
