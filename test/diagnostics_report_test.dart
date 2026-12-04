import 'package:flutter_test/flutter_test.dart';
import 'package:localsync/services/diagnostics_report.dart';

void main() {
  test('report has version, step, credit line; URI round-trips', () {
    const d = DiagnosticsInput(
        appVersion: '1.0.9 (112)', platform: 'iOS 18', step: 'Merging',
        error: 'Timed out');
    final r = buildDiagnosticsReport(d);
    expect(r, contains('1.0.9 (112)'));
    expect(r, contains('Step: Merging'));
    expect(r, contains('Credit me as:'));
    final u = diagnosticsContactUri(r);
    expect(u.queryParameters['msg'], r);
    expect(u.queryParameters['topic'], 'localsync');
    final f = diagnosticsContactUri(r, model: 'iPhone15,2', os: 'iOS 18.5', version: '1.0.13 (116)', what: 'Desktop: no answer');
    expect(f.queryParameters['model'], 'iPhone15,2');
    expect(f.queryParameters['os'], 'iOS 18.5');
    expect(f.queryParameters['v'], '1.0.13 (116)');
    expect(f.queryParameters['what'], 'Desktop: no answer');
  });

  test('verdict and ratable merge', () {
    const d = DiagnosticsInput(
        appVersion: 'v', platform: 'p', step: 's', verdict: 'user says NOT right');
    expect(buildDiagnosticsReport(d), contains('Merge result: user says NOT right'));
    expect(isRatableMerge('Merged. 2 notes changed on both - combined'), isTrue);
    expect(isRatableMerge('Merged in changes from desktop.'), isFalse);
    expect(kDiagnosticsPrivacy, contains('Nothing is sent unless'));
  });
}
