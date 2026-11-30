import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:xterm2/ui.dart' show TerminalFollow;

import '../services/hex_dump.dart';

/// 시리얼 탭 Hex 보기의 상태: 자동 스크롤([follow])과 줄 선택, 복사할 내용. 보기를 바꿔도 남도록 세션이 들고 있고,
/// 터미널 아래 줄의 복사·저장 버튼도 같은 선택을 쓴다.
///
/// 줄 번호는 **받은 순서의 절대 위치 / 16**이다 — 오래된 바이트가 버려져도 선택한 줄은 같은 데이터를 가리킨다.
class HexViewController extends ChangeNotifier {
  HexViewController({required this.bytes, required this.base});

  static const bytesPerLine = 16;

  /// 지금 남아 있는 바이트.
  final List<int> Function() bytes;

  /// [bytes]의 첫 바이트의 절대 위치 (지금까지 버린 바이트 수).
  final int Function() base;

  final TerminalFollow follow = TerminalFollow();

  int? _anchor;
  int? _extent;

  /// 남아 있는 첫 줄 번호.
  int get firstRow => base() ~/ bytesPerLine;

  /// 남아 있는 줄 수.
  int get rowCount {
    final length = bytes().length;
    if (length == 0) return 0;
    return (base() + length - 1) ~/ bytesPerLine - firstRow + 1;
  }

  String rowText(int row) => hexDumpRow(bytes(), base(), row);

  /// 선택한 줄 범위(양 끝 포함, 남아 있는 줄로 좁힌 것). 선택이 없거나 모두 버려졌으면 null.
  ({int first, int last})? get selection {
    final a = _anchor, b = _extent;
    final count = rowCount;
    if (a == null || b == null || count == 0) return null;
    final low = firstRow, high = low + count - 1;
    final first = max(min(a, b), low), last = min(max(a, b), high);
    return first > last ? null : (first: first, last: last);
  }

  /// [row]를 고른다. [extend]면 처음 고른 줄부터 여기까지.
  void select(int row, {bool extend = false}) {
    final count = rowCount;
    if (count == 0) return;
    final clamped = row.clamp(firstRow, firstRow + count - 1);
    final anchor = extend ? (_anchor ?? clamped) : clamped;
    if (anchor == _anchor && clamped == _extent) return;
    _anchor = anchor;
    _extent = clamped;
    notifyListeners();
  }

  void selectAll() {
    final count = rowCount;
    if (count == 0) return;
    _anchor = firstRow;
    _extent = firstRow + count - 1;
    notifyListeners();
  }

  void clearSelection() {
    if (_anchor == null && _extent == null) return;
    _anchor = _extent = null;
    notifyListeners();
  }

  /// 복사·저장 대상: 선택한 줄, 없으면 전부. [bytes] 안의 `[start, end)`.
  ({int start, int end}) get _range {
    final length = bytes().length;
    final sel = selection;
    if (sel == null) return (start: 0, end: length);
    return (
      start: max(sel.first * bytesPerLine - base(), 0),
      end: min((sel.last + 1) * bytesPerLine - base(), length),
    );
  }

  /// 복사·저장 대상의 줄 수.
  int get targetRows {
    final sel = selection;
    return sel == null ? rowCount : sel.last - sel.first + 1;
  }

  /// 화면 그대로의 덤프(주소·Hex·ASCII), [valuesOnly]면 Hex 값만. 대상이 없으면 빈 문자열.
  String text({bool valuesOnly = false}) {
    if (valuesOnly) {
      final r = _range;
      return hexValues(bytes(), r.start, r.end);
    }
    if (rowCount == 0) return '';
    final sel = selection ?? (first: firstRow, last: firstRow + rowCount - 1);
    final out = StringBuffer();
    for (var row = sel.first; row <= sel.last; row++) {
      out.writeln(rowText(row));
    }
    return out.toString();
  }

  /// 대상의 원본 바이트 (복사본).
  Uint8List rawTarget() {
    final r = _range;
    return Uint8List.fromList(bytes().sublist(r.start, r.end));
  }

  @override
  void dispose() {
    follow.dispose();
    super.dispose();
  }
}
