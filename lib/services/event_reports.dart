// 2026-12-04 owner: "Can data be captured and errors and user tries and solutions? ... the developer and user aren't
// blind ... On by default (the user is informed and can turn off clearly (In settings?))."
//
// Anonymous event counts, sent to kworld.space/api/app-event and added up per day there (no notes, no file or folder
// names, no IP address kept, no device id). One event per action the person starts: which action, how it ended, the
// error's name, and which error the same action hit just before (within 30 min) - so "desktop no answer, then PULL
// again, then solved" shows which try fixes which error. On by default; Settings -> Error reports turns it off.
import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/linking/linking_state.dart' show LinkingError;
import 'sync_service.dart';

class EventReports {
  static const _kEnabled = 'event_reports_enabled';
  static const _kNoticeSeen = 'event_reports_notice_seen';
  static final Uri endpoint = Uri.parse('https://kworld.space/api/app-event');

  static String? _lastFail;
  static DateTime? _lastFailAt;

  static Future<bool> isEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_kEnabled) ?? true;

  static Future<void> setEnabled(bool on) async =>
      (await SharedPreferences.getInstance()).setBool(_kEnabled, on);

  /// True once: the first time, the result message also says reports are on and where to turn them off.
  static Future<bool> takeNotice() async {
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_kNoticeSeen) ?? false) return false;
    await p.setBool(_kNoticeSeen, true);
    return true;
  }

  /// Result kind as sent: ok, nothing, conflicts, confirm, not_up_to_date, failed.
  static String resultKind(SyncResult r) => switch (r) {
        SyncOk() => 'ok',
        SyncNoChanges() => 'nothing',
        SyncOkWithConflicts() => 'conflicts',
        SyncNeedsConfirmation() => 'confirm',
        SyncFailed(:final error) => error == LinkingError.desktopNotUpToDate ? 'not_up_to_date' : 'failed',
      };

  /// One finished action the person started (PULL, PUSH, Desktop sync).
  static Future<void> action(String action, SyncResult result) async {
    final now = DateTime.now();
    final error = result is SyncFailed ? result.error.name : '';
    final kind = resultKind(result);
    final before = (_lastFail != null && _lastFailAt != null && now.difference(_lastFailAt!).inMinutes < 30) ? _lastFail! : '';
    if (result is SyncFailed) {
      _lastFail = error;
      _lastFailAt = now;
    } else if (kind == 'ok' || kind == 'nothing' || kind == 'conflicts') {
      _lastFail = null;
    }
    await send({'k': action, 'r': kind, 'e': error, 'after': before});
  }

  /// A tap on a help button (learn_more, send_details) - shows which help people reach for after which error.
  static Future<void> tap(String what) =>
      send({'k': what, 'r': 'tap', 'e': '', 'after': _lastFail ?? ''});

  static Future<void> send(Map<String, String> event) async {
    try {
      if (!await isEnabled()) return;
      final info = await PackageInfo.fromPlatform();
      final body = jsonEncode({'app': 'localsync', 'v': info.version, ...event});
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
      try {
        final req = await client.postUrl(endpoint).timeout(const Duration(seconds: 5));
        req.headers.contentType = ContentType.json;
        req.write(body);
        await (await req.close().timeout(const Duration(seconds: 5))).drain<void>();
      } finally {
        client.close(force: true);
      }
    } catch (_) {
      // Never in the way: no network, server down - the event is simply not counted.
    }
  }
}
