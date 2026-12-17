import 'package:flutter/material.dart';

import '../services/special_chars.dart';

/// 라인 전송기 입력 칸의 컨트롤러. 문제 문자([SpecialChars])를 화면에서만 기호와 배경색으로 보여 준다 —
/// [text]는 그대로라서 복사·저장·전송에는 영향이 없다. 붙여넣기로 들어온 CRLF는 LF로 바꾼다.
class SenderController extends TextEditingController {
  /// 색을 칠하는 곳의 상한 (큰 파일에서 화면이 느려지지 않게).
  static const maxPainted = 3000;

  String? _scanned;
  List<SpecialChar> _found = const [];

  @override
  set value(TextEditingValue newValue) => super.value = _withoutCrlf(newValue);

  static TextEditingValue _withoutCrlf(TextEditingValue v) {
    if (!v.text.contains('\r\n')) return v;
    // 커서·선택 위치는 앞에서 빠진 CR의 수만큼 당긴다.
    int move(int offset) =>
        offset < 0 ? offset : SpecialChars.normalizeCrlf(v.text.substring(0, offset.clamp(0, v.text.length))).length;
    return TextEditingValue(
      text: SpecialChars.normalizeCrlf(v.text),
      selection: v.selection.copyWith(baseOffset: move(v.selection.baseOffset), extentOffset: move(v.selection.extentOffset)),
      composing: v.composing.isValid ? TextRange(start: move(v.composing.start), end: move(v.composing.end)) : v.composing,
    );
  }

  List<SpecialChar> get specials {
    if (_scanned != text) {
      _scanned = text;
      _found = SpecialChars.find(text);
    }
    return _found;
  }

  /// "정리"가 필요한 문자의 수.
  int get harmfulCount => specials.where((c) => c.harmful).length;

  /// 문제 문자를 정리한다. 실행 취소(Ctrl+Z)로 되돌릴 수 있다.
  void clean() {
    final result = SpecialChars.clean(text, selection.isValid ? selection.baseOffset : text.length);
    value = TextEditingValue(text: result.text, selection: TextSelection.collapsed(offset: result.cursor));
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final marks = specials;
    if (marks.isEmpty) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);

    final composing = withComposing && value.isComposingRangeValid && !value.composing.isCollapsed ? value.composing : null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final warn = TextStyle(
      backgroundColor: dark ? const Color(0x66D7A100) : const Color(0x80FFD54F),
      color: dark ? const Color(0xFFFFD166) : const Color(0xFF8A4B00),
    );
    final faint = TextStyle(color: Theme.of(context).colorScheme.outline);
    final tab = TextStyle(backgroundColor: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5));

    final children = <TextSpan>[];
    var done = 0;
    // 조합 중인 글에는 밑줄을 유지한다 (한글 등).
    void plain(int end) {
      if (composing != null && composing.start < end && composing.end > done) {
        final s = composing.start.clamp(done, end);
        final e = composing.end.clamp(done, end);
        if (s > done) children.add(TextSpan(text: text.substring(done, s)));
        children.add(TextSpan(text: text.substring(s, e), style: const TextStyle(decoration: TextDecoration.underline)));
        if (end > e) children.add(TextSpan(text: text.substring(e, end)));
      } else if (end > done) {
        children.add(TextSpan(text: text.substring(done, end)));
      }
      done = end;
    }

    for (final c in marks.take(maxPainted)) {
      plain(c.offset);
      children.add(TextSpan(
        text: c.glyph ?? text[c.offset],
        style: c.kind == SpecialKind.tab ? (c.harmful ? warn : tab) : (c.harmful ? warn : faint),
      ));
      done = c.offset + 1;
    }
    plain(text.length);
    return TextSpan(style: style, children: children);
  }
}
