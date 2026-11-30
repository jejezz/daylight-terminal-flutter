import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../state/hex_view_controller.dart';

/// Hex 내용을 클립보드에 복사하고 알린다 (선택한 줄, 없으면 전체). [valuesOnly]면 Hex 값만.
Future<void> copyHex(BuildContext context, HexViewController hex, {required bool valuesOnly}) async {
  final l10n = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  final rows = hex.targetRows;
  final text = hex.text(valuesOnly: valuesOnly);
  final String message;
  if (text.isEmpty) {
    message = l10n.serialHexEmpty;
  } else {
    await Clipboard.setData(ClipboardData(text: text));
    message = l10n.hexCopied(rows);
  }
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 3)));
}
