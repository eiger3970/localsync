// services/diagnostics_report.dart
//
// 2026-11-10: user-initiated "Send details". Plain-text report the user
// reads in full before sending. Never includes note text or file names
// beyond what the error message itself contains. Nothing is sent
// automatically (no-surveillance rule): the report is opened in the
// existing kworld.space contact form, or copied.

class DiagnosticsInput {
  final String appVersion;
  final String platform;
  final String step;
  final String? error;
  final String? debug;
  final String? verdict;
  final String? timings;
  /// Recent sync log lines (events and times only, see sync_log.dart).
  final String? log;
  /// 2026-11-13: folder sizes (storage_report.dart), folder names only.
  final String? storage;
  const DiagnosticsInput({
    required this.appVersion,
    required this.platform,
    required this.step,
    this.error,
    this.debug,
    this.verdict,
    this.timings,
    this.log,
    this.storage,
  });
}

String buildDiagnosticsReport(DiagnosticsInput d, {String? helperName}) {
  final b = StringBuffer()
    ..writeln('LocalSync details (no note text included)')
    ..writeln('App: ${d.appVersion}')
    ..writeln('Device: ${d.platform}')
    ..writeln('Step: ${d.step}');
  if (d.error != null) b.writeln('What happened: ${d.error}');
  if (d.timings != null) b.writeln('Step times: ${d.timings}');
  if (d.verdict != null) b.writeln('Merge result: ${d.verdict}');
  if (d.debug != null) b.writeln('Technical: ${d.debug}');
  if (d.storage != null) b.writeln(d.storage);
  if (d.log != null && d.log!.isNotEmpty) b
    ..writeln('Recent sync log (events and times only):')
    ..writeln(d.log);
  final name = (helperName ?? '').trim();
  b.writeln('Credit me as: ${name.isEmpty ? '(leave blank to stay anonymous)' : name}');
  return b.toString();
}

/// 2026-12-04 owner: "build the phone open the form with data" - the LocalSync form (topic=localsync) opens with the
/// phone model (iPhone15,2 style id, the website shows its name), phone OS, app version and what happened filled in,
/// so the person only checks and taps Send.
Uri diagnosticsContactUri(String report,
        {String? model, String? os, String? version, String? what}) =>
    Uri.https('kworld.space', '/contact', {
      'topic': 'localsync',
      if (model != null && model.isNotEmpty) 'model': model,
      if (os != null && os.isNotEmpty) 'os': os,
      if (version != null && version.isNotEmpty) 'v': version,
      if (what != null && what.isNotEmpty) 'what': what,
      'msg': report,
    });

const kDiagnosticsPrivacy =
    'Only diagnostics are sent: app version, device system, the step that '
    'failed, the error text and folder sizes. No notes, no file contents, no tracking. '
    'Nothing is sent unless you tap Send.';

/// True when a sync result is a merge the user may want to rate.
bool isRatableMerge(String message) =>
    message.startsWith('Merged.') &&
    (message.contains('combined') || message.contains('kept'));
