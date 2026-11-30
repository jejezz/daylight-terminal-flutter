import 'dart:math';

/// 바이트 목록을 `hexdump -C` 느낌의 텍스트로 바꾼다. UI/스트림과 무관한
/// 순수 함수라 유닛 테스트로 검증하기 쉽다.
String hexDump(List<int> bytes, {int bytesPerLine = 16}) {
  if (bytes.isEmpty) return '';

  final buffer = StringBuffer();
  for (var row = 0; row * bytesPerLine < bytes.length; row++) {
    buffer.writeln(hexDumpRow(bytes, 0, row, bytesPerLine: bytesPerLine));
  }
  return buffer.toString();
}

/// 덤프의 한 줄. [bytes]의 첫 바이트는 절대 위치 [base]에 있고, [row]번째 줄은 절대 위치 `row * bytesPerLine`부터다.
/// 앞쪽이 이미 버려져 비어 있는 자리는 빈칸으로 남겨, 남은 바이트의 자리(와 주소)가 바뀌지 않게 한다.
String hexDumpRow(List<int> bytes, int base, int row, {int bytesPerLine = 16}) {
  final offset = row * bytesPerLine;
  final hex = StringBuffer();
  final ascii = StringBuffer();
  for (var i = 0; i < bytesPerLine; i++) {
    final index = offset + i - base;
    if (index >= 0 && index < bytes.length) {
      final b = bytes[index];
      hex.write(b.toRadixString(16).padLeft(2, '0'));
      ascii.write(b >= 0x20 && b < 0x7f ? String.fromCharCode(b) : '.');
    } else {
      hex.write('  ');
      if (index < 0) ascii.write(' ');
    }
    hex.write(i == bytesPerLine ~/ 2 - 1 ? '  ' : ' ');
  }
  return '${offset.toRadixString(16).padLeft(8, '0')}  $hex|$ascii|';
}

/// [bytes]의 `[start, end)`를 빈칸으로 구분한 Hex 값만으로 (`41 54 0d 0a`). [bytesPerLine]개마다 줄을 바꾼다.
String hexValues(List<int> bytes, int start, int end, {int bytesPerLine = 16}) {
  final from = max(start, 0);
  final to = min(end, bytes.length);
  final out = StringBuffer();
  for (var i = from; i < to; i++) {
    if (i > from) out.write((i - from) % bytesPerLine == 0 ? '\n' : ' ');
    out.write(bytes[i].toRadixString(16).padLeft(2, '0'));
  }
  return out.toString();
}
