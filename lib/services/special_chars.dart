/// 라인 전송기의 글에서 눈에 안 보이거나 다른 문자와 헷갈려, 터미널로 보내면 오류를 내는 문자를 찾고 정리한다.
/// 대상은 모두 UTF-16 코드 단위 하나라서, 화면에서 기호 하나로 바꿔 그려도 커서 위치가 어긋나지 않는다.
library;

enum SpecialKind {
  /// 일반 공백처럼 보이는 다른 공백 (NBSP, 전각 공백 등).
  space,

  /// 화면에 안 보이는 문자 (폭 없는 공백, BOM, 방향 제어, 제어 문자, 혼자 남은 CR).
  invisible,

  /// 줄 끝에 남은 공백·탭.
  trailing,

  /// 탭 (정상인 문자라 색만 입힌다).
  tab,

  /// ASCII가 아닌 따옴표와 줄표.
  lookalike,
}

class SpecialChar {
  const SpecialChar(this.offset, this.kind, {this.harmful = true});

  final int offset;
  final SpecialKind kind;

  /// 알림에 세고 "정리"가 필요한가. 탭과, `\` 뒤가 아닌 줄 끝 공백은 보여 주기만 한다
  /// (글을 치는 중에 공백마다 알림이 뜨지 않도록).
  final bool harmful;

  /// 원래 문자 대신 그릴 기호. null이면 글자는 그대로 두고 배경색만 입힌다.
  String? get glyph => switch (kind) {
    SpecialKind.space => '␣',
    SpecialKind.invisible => '¦',
    SpecialKind.trailing => '·',
    SpecialKind.tab || SpecialKind.lookalike => null,
  };
}

abstract final class SpecialChars {
  /// 여러 줄을 붙여넣을 때 딸려 온 CRLF를 LF로 바꾼다. 보낼 때의 줄 끝은 따로 고르므로 OS와 상관없이 안전하다.
  /// 혼자 있는 CR은 바꾸지 않고 표시만 한다.
  static String normalizeCrlf(String text) => text.replaceAll('\r\n', '\n');

  static const _quotesAndDashes = <int, String>{
    0x2018: "'", 0x2019: "'", 0x201A: "'", 0x201B: "'",
    0x201C: '"', 0x201D: '"', 0x201E: '"', 0x201F: '"',
    0x2010: '-', 0x2011: '-', 0x2012: '-', 0x2013: '-', 0x2014: '--', 0x2015: '--', 0x2212: '-', //
  };

  static bool _isSpecialSpace(int c) =>
      c == 0x00A0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x202F || c == 0x205F || c == 0x3000;

  static bool _isInvisible(int c) =>
      (c < 0x20 && c != 0x09 && c != 0x0A) ||
      (c >= 0x7F && c <= 0x9F) ||
      c == 0x00AD ||
      (c >= 0x200B && c <= 0x200F) ||
      (c >= 0x2028 && c <= 0x202E) ||
      (c >= 0x2060 && c <= 0x2064) ||
      (c >= 0x2066 && c <= 0x206F) ||
      c == 0xFEFF ||
      // HTML 메일·워드에서 복사할 때 섞여 오는 것들: 결합 문자 연결자, 아랍 방향 표시, 몽골 모음 구분자,
      // 한글 채움 문자, 각주·객체 자리 표시자.
      c == 0x034F ||
      c == 0x061C ||
      c == 0x180E ||
      c == 0x115F ||
      c == 0x1160 ||
      c == 0x3164 ||
      c == 0xFFA0 ||
      (c >= 0xFFF9 && c <= 0xFFFC);

  /// 이모지를 잇는 ZWJ(👨‍👩‍👧)는 지우면 이모지가 갈라지므로 문제 문자로 보지 않는다.
  static bool _joinsEmoji(String text, int i) {
    if (i == 0 || i + 1 >= text.length) return false;
    bool symbol(int c) => (c >= 0x2600 && c <= 0x27BF);
    final before = text.codeUnitAt(i - 1);
    final after = text.codeUnitAt(i + 1);
    return ((before >= 0xDC00 && before <= 0xDFFF) || before == 0xFE0F || symbol(before)) &&
        ((after >= 0xD800 && after <= 0xDBFF) || symbol(after));
  }

  /// [text]에서 표시할 문자들 (앞에서부터).
  static List<SpecialChar> find(String text) {
    final found = <SpecialChar>[];
    var lineStart = 0;
    while (lineStart <= text.length) {
      var lineEnd = text.indexOf('\n', lineStart);
      if (lineEnd == -1) lineEnd = text.length;

      // 줄 끝의 공백·탭이 시작하는 곳. 그 앞이 `\`면 줄 잇기가 깨지므로 문제다.
      var tail = lineEnd;
      while (tail > lineStart && (text.codeUnitAt(tail - 1) == 0x20 || text.codeUnitAt(tail - 1) == 0x09)) {
        tail--;
      }
      final afterBackslash = tail > lineStart && text.codeUnitAt(tail - 1) == 0x5C;

      for (var i = lineStart; i < lineEnd; i++) {
        final c = text.codeUnitAt(i);
        if (i >= tail) {
          found.add(SpecialChar(i, c == 0x09 ? SpecialKind.tab : SpecialKind.trailing, harmful: afterBackslash));
        } else if (c == 0x09) {
          found.add(SpecialChar(i, SpecialKind.tab, harmful: false));
        } else if (c < 0x7F && c >= 0x20) {
          continue;
        } else if (_isSpecialSpace(c)) {
          found.add(SpecialChar(i, SpecialKind.space));
        } else if (_isInvisible(c)) {
          if (c == 0x200D && _joinsEmoji(text, i)) continue;
          found.add(SpecialChar(i, SpecialKind.invisible));
        } else if (_quotesAndDashes.containsKey(c)) {
          found.add(SpecialChar(i, SpecialKind.lookalike));
        }
      }
      lineStart = lineEnd + 1;
    }
    return found;
  }

  /// 특수 공백은 공백으로, 따옴표·줄표는 ASCII로 바꾸고, 안 보이는 문자와 줄 끝 공백은 지운다.
  /// 혼자 있는 CR과 유니코드 줄 구분 문자는 줄바꿈이 된다. [cursor]는 바뀐 글에서의 같은 자리로 옮긴다.
  static ({String text, int cursor}) clean(String text, int cursor) {
    final out = StringBuffer();
    var newCursor = -1;

    // 줄 끝 공백은 다른 문자를 바꾼 뒤에야 알 수 있어서(NBSP, 뒤에 붙은 폭 없는 문자) 모아 두었다가 글자가 오면 쓴다.
    var pending = '';
    for (var i = 0; i < text.length; i++) {
      if (i == cursor) newCursor = out.length + pending.length;
      final c = text.codeUnitAt(i);
      var piece = text[i];
      if (_isSpecialSpace(c)) {
        piece = ' ';
      } else if (c == 0x0D || c == 0x2028 || c == 0x2029) {
        piece = '\n';
      } else if (_isInvisible(c) && !(c == 0x200D && _joinsEmoji(text, i))) {
        piece = '';
      } else {
        piece = _quotesAndDashes[c] ?? piece;
      }

      if (piece == ' ' || piece == '\t') {
        pending += piece;
      } else if (piece == '\n') {
        pending = '';
        out.write(piece);
      } else if (piece.isNotEmpty) {
        out
          ..write(pending)
          ..write(piece);
        pending = '';
      }
    }
    final result = out.toString();
    if (newCursor < 0 || newCursor > result.length) newCursor = result.length;
    return (text: result, cursor: newCursor);
  }
}
