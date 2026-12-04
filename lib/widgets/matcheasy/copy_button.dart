// Copied as-is from the MatchEasy package (kworld products/matcheasy/flutter/lib) - change it there first.
// © 2026-2027 kworld.space - licence: LICENSE.txt
// MatchEasy with copy (US$79 tier): the copy button for field 1. Put it in field 1's decoration as the suffixIcon.
// Tab reaches it; Enter or a tap copies field 1, fills field 2 and moves focus there, so the user confirms by eye.
//
//   MatchEasyField(controller: a, markAgainst: b.text, markIsFirst: true,
//       decoration: InputDecoration(suffixIcon: MatchEasyCopyButton(from: a, to: b, toFocus: bFocus)))
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'matcheasy_mark.dart';

class MatchEasyCopyButton extends StatelessWidget {
  final TextEditingController from;
  final TextEditingController to;
  final FocusNode? toFocus;
  final String tooltip;
  final Color color;
  /// 2026-12-04: false for passwords - field 2 is filled, nothing goes to the clipboard (other apps can read it).
  final bool clipboard;
  const MatchEasyCopyButton({
    super.key,
    required this.from,
    required this.to,
    this.toFocus,
    this.tooltip = 'Copy to field 2',
    this.color = const Color(0xFFB084E8),
    this.clipboard = true,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<TextEditingValue>(
        valueListenable: from,
        builder: (context, v, _) {
          final text = v.text.trim();
          return IconButton(
            tooltip: tooltip,
            // 2026-12-04 owner: "move the matcheasy further to the right nearer the eye" - a narrow tap target, flush right
            padding: const EdgeInsets.only(left: 8),
            constraints: const BoxConstraints(minWidth: 36, minHeight: 48),
            visualDensity: VisualDensity.compact,
            alignment: Alignment.centerRight,
            // 2026-12-04 owner: the MatchEasy symbol is the copy button, so people recognise forms that have it
            icon: MatchEasyMark(size: 22, opacity: text.isEmpty ? 0.4 : 1),
            color: color,
            onPressed: text.isEmpty
                ? null
                : () {
                    if (clipboard) Clipboard.setData(ClipboardData(text: text));
                    to.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
                    toFocus?.requestFocus();
                  },
          );
        },
      );
}
