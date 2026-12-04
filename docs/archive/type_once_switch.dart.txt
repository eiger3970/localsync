// 2026-12-04 owner: "a toggle switch for expert typers confident in typing once and copying". Off (default): type the
// password twice, MatchEasy marks typos. On: the MatchEasy copy button shows in field 1 - copy never opens the eye;
// the eye shows the password when wanted. Remembered on this phone.
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../theme.dart';

const _kTypeOnce = 'matcheasy_type_once';

Future<bool> loadTypeOnce() async => (await SharedPreferences.getInstance()).getBool(_kTypeOnce) ?? false;

class TypeOnceSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  const TypeOnceSwitch({super.key, required this.value, required this.onChanged});
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: value,
            activeThumbColor: kGreen,
            onChanged: (v) async {
              onChanged(v);
              await (await SharedPreferences.getInstance()).setBool(_kTypeOnce, v);
            },
          ),
          const SizedBox(width: 4),
          Flexible(child: Text('Type once, then copy', style: TextStyle(color: kStar, fontSize: 14))),
        ],
      );
}
