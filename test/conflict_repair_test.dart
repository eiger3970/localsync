// 2026-08-19: exercises the "nested/compounding conflict markers" bug
// found on real device 2026-08-18 (see lib/services/conflict_repair.dart
// and MEMORY project_synclocal_app.md's FIFTH real bug) - three rounds
// of an unresolved same-line conflict used to nest one `> ` deeper each
// time, and Obsidian only visually expands the outermost callout, so
// older rounds silently disappeared from view while still sitting
// unresolved in the raw file. This test simulates exactly that
// sequence and asserts the fixed repair logic stays flat and keeps
// every version recoverable instead.

import 'package:flutter_test/flutter_test.dart';
import 'package:localsync/services/conflict_repair.dart';

/// Wraps [ours]/[theirs] in raw git conflict markers, the same shape
/// libgit2 leaves in the working tree on a real merge conflict.
String _markers(String ours, String theirs) =>
    '<<<<<<< HEAD\n$ours\n=======\n$theirs\n>>>>>>> origin/main\n';

void main() {
  group('repairConflictMarkers - one side of a conflict is empty (real 2026-11-26 Kanban board loss)', () {
    // The phone moved two cards out of Appointments (desktop side empty there) and both sides reordered Done.
    // The old pattern needed a newline before `>>>>>>>`, so an empty side ran on to the NEXT conflict's
    // `>>>>>>>` and every list in between (Bills, Birthdays, To do, Doing) became %% CONFLICT-OTHER %% comments.
    const board = '---\n\nkanban-plugin: board\n\n---\n\n## Appointments\n\n- [ ] old card\n'
        '<<<<<<< HEAD\n- [ ] Point d Eau coiffure\n- [ ] Torrent Bahn\n=======\n>>>>>>> 4d79381d16abbd23d108f43a47056e1d74df45c5\n'
        '\n\n## Bills\n\n- [x] Internet due\n\n\n## Doing\n\n- [ ] Pen needed\n\n\n## Done\n\n'
        '<<<<<<< HEAD\n- [x] Medicin\n- [x] Bureau\n=======\n- [x] Bureau\n- [x] Medicin\n>>>>>>> 4d79381d16abbd23d108f43a47056e1d74df45c5\n'
        '- [x] Saint Martin\n';
    test('every list stays a list, the phone cards stay, no marker or comment swallows the board', () {
      final out = repairConflictMarkers(board, otherLabel: 'desktop obsidian');
      expect(hasConflictMarkers(out), isFalse, reason: out);
      for (final h in ['## Appointments', '## Bills', '## Doing', '## Done']) {
        expect(out.contains('\n$h\n'), isTrue, reason: '$h missing:\n$out');
      }
      expect(out.contains('%% CONFLICT-OTHER (desktop obsidian): ## '), isFalse, reason: out);
      expect(out.contains('- [ ] Point d Eau coiffure\n- [ ] Torrent Bahn'), isTrue, reason: out);
      expect(out.contains('- [x] Medicin') && out.contains('- [x] Bureau') && out.contains('- [x] Saint Martin'), isTrue);
    });
    test('an empty ours side also stays inside its own conflict', () {
      const t = '<<<<<<< HEAD\n=======\n- desktop line\n>>>>>>> abc\nmiddle\n<<<<<<< HEAD\na\n=======\nb\n>>>>>>> abc\n';
      final out = repairConflictMarkers(t, otherLabel: 'desktop');
      expect(out.contains('- desktop line') && out.contains('\nmiddle\n'), isTrue, reason: out);
      expect(hasConflictMarkers(out), isFalse, reason: out);
    });
  });

  group('consolidateStackedRuns - boxes already in a note around two different dated entries (real 2026-11-10 case)', () {
    const boxes = '> [!info]- SYNC CONFLICT - yours (review and delete one) - fix on your phone: LocalSync -> ⋮ -> Conflicts\n'
        '> ## 202611101328\n> phone note\n> \n'
        '\n'
        '> [!warning]- SYNC CONFLICT - desktop obsidian - 202611101315 (review and delete one) - fix on your phone: LocalSync -> ⋮ -> Conflicts\n'
        '> ## 202611100815\n> desktop note\n';
    test('unwrapped into plain entries, newest first, no box left, every line kept', () {
      final out = consolidateStackedRuns('# Diary\n$boxes\n## 202611090823\nold');
      expect(out.contains('SYNC CONFLICT'), isFalse);
      expect(out.contains('> '), isFalse);
      expect(out.indexOf('## 202611101328') < out.indexOf('## 202611100815'), isTrue);
      expect(out.contains('phone note') && out.contains('desktop note') && out.contains('## 202611090823\nold'), isTrue);
    });
    test('the same dated heading with different text keeps its boxes', () {
      final same = boxes.replaceFirst('## 202611101328', '## 202611100815');
      expect(consolidateStackedRuns(same).contains('SYNC CONFLICT'), isTrue);
    });
    test('boxes around ordinary text keep their boxes', () {
      final text = boxes.replaceAll('## 202611101328', 'phone heading').replaceAll('## 202611100815', 'desktop heading');
      expect(consolidateStackedRuns(text).contains('SYNC CONFLICT'), isTrue);
    });
  });

  group('Myers diff - same answers as a brute-force diff, and fast on a big note', () {
    int lcs(List<String> a, List<String> b) {
      final dp = List.generate(a.length + 1, (_) => List<int>.filled(b.length + 1, 0));
      for (var i = a.length - 1; i >= 0; i--) {
        for (var j = b.length - 1; j >= 0; j--) {
          dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : (dp[i + 1][j] > dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
        }
      }
      return dp[0][0];
    }

    test('300 random edits: rebuilds both sides exactly and changes the fewest lines possible', () {
      var seed = 7;
      int next(int n) {
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        return seed % n;
      }

      for (var round = 0; round < 300; round++) {
        final a = [for (var i = 0; i < next(14); i++) 'l${next(6)}'];
        final b = [for (var i = 0; i < next(14); i++) 'l${next(6)}'];
        final ops = debugDiffOps(a, b);
        expect([for (final o in ops) if (o[0] != '+') o.substring(1)], a, reason: 'a rebuilt, round $round');
        expect([for (final o in ops) if (o[0] != '-') o.substring(1)], b, reason: 'b rebuilt, round $round');
        final changes = ops.where((o) => o[0] != '=').length;
        expect(changes, a.length + b.length - 2 * lcs(a, b), reason: 'minimal, round $round');
      }
    });

    test('deleted lines come before inserted lines inside a changed run', () {
      expect(debugDiffOps(['a', 'B', 'c'], ['a', 'X', 'c']), ['=a', '-B', '+X', '=c']);
    });

    test('a 10,000-line note with edits at both ends merges in well under a second', () {
      final base = [for (var i = 0; i < 10000; i++) 'line $i'].join('\n');
      final ours = ('top edit\n$base');
      final theirs = '$base\nbottom edit';
      final sw = Stopwatch()..start();
      final out = mergeThreeWayLines(base, ours, theirs);
      expect(out, 'top edit\n$base\nbottom edit');
      expect(sw.elapsedMilliseconds < 1000, isTrue);
    });

    test('two completely rewritten big notes are reported as too large, never guessed', () {
      final base = [for (var i = 0; i < 6000; i++) 'base $i'].join('\n');
      final ours = [for (var i = 0; i < 6000; i++) 'phone $i'].join('\n');
      final theirs = [for (var i = 0; i < 6000; i++) 'desktop $i'].join('\n');
      final r = mergeThreeWayLinesOrReason(base, ours, theirs);
      expect(r.merged, isNull);
      expect(r.tooLarge, isTrue);
    });
  });

  group('mergeThreeWayLines - everyday edits that git calls conflicts', () {
    test('two different lines changed next to each other are both kept', () {
      expect(mergeThreeWayLines('one\ntwo\nthree\nfour', 'one\nTWO desk\nthree\nfour', 'one\ntwo\nTHREE phone\nfour'), 'one\nTWO desk\nTHREE phone\nfour');
    });
    test('two different list items added at the end are both kept', () {
      expect(mergeThreeWayLines('- a\n- b', '- a\n- b\n- desk item', '- a\n- b\n- phone item'), '- a\n- b\n- desk item\n- phone item');
    });
  });

  group('repairConflictMarkers - two different dated diary entries (real 2026-11-10 case)', () {
    test('both kept as normal entries, newest first, no SYNC CONFLICT callout', () {
      final content = '# Diary\n${_markers('## 202611100815\ndesktop note', '## 202611101328\nphone note')}## 202611090823\nold entry';
      final out = repairConflictMarkers(content, otherLabel: 'Desktop', otherTime: '202611101315');
      expect(out.contains('SYNC CONFLICT'), isFalse);
      expect(out.contains('<<<<<<<'), isFalse);
      expect(out.indexOf('## 202611101328') < out.indexOf('## 202611100815'), isTrue);
      expect(out.contains('desktop note'), isTrue);
      expect(out.contains('phone note'), isTrue);
      expect(out.contains('## 202611090823\nold entry'), isTrue);
    });

    test('the same dated heading with different text is still a conflict callout', () {
      final out = repairConflictMarkers(_markers('## 202611100815\nA', '## 202611100815\nB'), otherLabel: 'Desktop', otherTime: '202611101315');
      expect(out.contains('SYNC CONFLICT'), isTrue);
    });
  });

  group('repairConflictMarkers - single round (regression baseline)', () {
    test('wraps ours/theirs in exactly one sibling pair, no nesting', () {
      final content = _markers('line A', 'line B');
      final out = repairConflictMarkers(content,
          otherLabel: 'Desktop', otherTime: '202608181200');

      expect(out, contains('[!info]- SYNC CONFLICT - yours'));
      expect(out, contains('[!warning]- SYNC CONFLICT - Desktop - 202608181200'));
      expect(out, contains('fix on your phone'));
      // Exactly one quote level - never '> >'.
      expect(out.contains('> >'), isFalse);
      expect(out, contains('> line A'));
      expect(out, contains('> line B'));
    });

    test('identical (whitespace-normalized) sides collapse with no callout',
        () {
      final content = _markers('same text', 'same   text');
      final out = repairConflictMarkers(content, otherLabel: 'Desktop');
      expect(out, isNot(contains('SYNC CONFLICT')));
      expect(out.trim(), 'same text');
    });
  });

  group('repairConflictMarkers - repeated rounds on the same line', () {
    test('three unresolved rounds stay flat, never nest, all recoverable',
        () {
      // Round 1: phone and desktop both edit line 1 differently, the
      // user never resolves it before round 2 fires.
      var vault = repairConflictMarkers(
        _markers('phone edit 1', 'desktop edit 1'),
        otherLabel: 'Desktop',
        otherTime: '202608181200',
      );
      expect(vault.contains('> >'), isFalse,
          reason: 'round 1 must never nest - nothing to nest yet');

      // Round 2: the file (still unresolved) gets pulled into ANOTHER
      // conflict - libgit2 marks the whole current content as "ours"
      // against a new "theirs". This is exactly the shape that used to
      // nest one level deeper.
      vault = repairConflictMarkers(
        _markers(vault.trim(), 'phone edit 2'),
        otherLabel: 'Phone',
        otherTime: '202608181300',
      );
      expect(vault.contains('> >'), isFalse,
          reason: 'round 2 must not nest round 1 inside a new wrapper');

      // Round 3: same thing again, a third device weighs in before
      // anything was ever resolved.
      vault = repairConflictMarkers(
        _markers(vault.trim(), 'tablet edit 3'),
        otherLabel: 'Tablet',
        otherTime: '202608181400',
      );
      expect(vault.contains('> >'), isFalse,
          reason: 'round 3 must not nest either - depth must stay bounded '
              'at exactly one quote level no matter how many rounds fire');

      // All four versions (original "yours" plus the three incoming
      // edits) must still be individually present and readable, not
      // buried or dropped - this is the actual data-safety property
      // that matters, nesting depth is just the symptom.
      expect(vault, contains('phone edit 1'));
      expect(vault, contains('desktop edit 1'));
      expect(vault, contains('phone edit 2'));
      expect(vault, contains('tablet edit 3'));

      // And every version must be wrapped as its own sibling callout -
      // Obsidian only auto-expands the outermost/last callout, so a
      // version that isn't its own top-level callout is the exact
      // invisibility trap this fix targets.
      final infoCount = RegExp(r'\[!info\]- SYNC CONFLICT').allMatches(vault).length;
      final warningCount =
          RegExp(r'\[!warning\]- SYNC CONFLICT').allMatches(vault).length;
      expect(infoCount, 1, reason: 'exactly one "yours" head version');
      expect(warningCount, 3, reason: 'one sibling per incoming round');
    });
  });

  group('repairConflictMarkers - narrow git hunk next to an untouched '
      'older conflict (real device bug, 2026-08-19)', () {
    test('a single-line hunk landing next to an already-stacked callout '
        'still recovers all versions, no duplicate/empty header', () {
      // Exact real-device shape: a note already has one unresolved
      // conflict (an [!info]+ "yours" callout followed by an unrelated
      // [!warning]+ callout further down). The user then edits ONLY the
      // body line under the first callout - not its header - on both
      // phone and desktop, differently. Git's resulting conflict hunk
      // is therefore exactly that one line: the header above it, and
      // the whole second callout below, are untouched and never appear
      // between <<<<<<< and >>>>>>> at all.
      final content = '# Conflict test note\n'
          '\n'
          'Edit the line below differently on phone and desktop.\n'
          '\n'
          '> [!info]+ SYNC CONFLICT - yours (review and delete one)\n'
          '${_markers('> PHONE ROUND 2 EDIT 202608190909', '> DESKTOP ROUND 2 EDIT 202608190909')}'
          '\n'
          '> [!warning]+ SYNC CONFLICT - Desktop test - 202608181955 (review and delete one)\n'
          '> Original line: CHANGED ON DESKTOP 20260818d.\n';

      final out = repairConflictMarkers(content,
          otherLabel: 'desktop obsidian', otherTime: '202608190910');

      // No duplicate/empty "yours" header left dangling with no body -
      // that's what leaked raw header text into the picker's body text
      // on the real device.
      final infoCount =
          RegExp(r'\[!info\]- SYNC CONFLICT').allMatches(out).length;
      expect(infoCount, 1,
          reason: 'the old, now-empty duplicate header must be dropped, '
              'not kept as a second info callout');

      // All three real versions must survive: the pre-existing
      // "Desktop test" version, and both sides of the new edit.
      expect(out, contains('PHONE ROUND 2 EDIT 202608190909'));
      expect(out, contains('DESKTOP ROUND 2 EDIT 202608190909'));
      expect(out, contains('CHANGED ON DESKTOP 20260818d.'));

      // The old callout must not be stranded as an orphaned, separately
      // -looking block - there should be exactly 3 total callouts
      // (1 info + 2 warning) with no line consisting of only a header
      // and no body. [+-] on purpose: the pre-existing "Desktop test"
      // callout sits 2 blank lines away from the freshly-merged pair
      // above it, so by design (see consolidateStackedRuns' own
      // 2026-08-19 comment) it's never folded into the same run or
      // rewritten - it correctly stays in whatever fold state it
      // already had, only the newly-written pair gets the current "-"
      // format. Counting both is the real invariant this test checks:
      // all 3 versions survive, not that every callout shares one
      // format.
      final warningCount =
          RegExp(r'\[!warning\][+-] SYNC CONFLICT').allMatches(out).length;
      expect(warningCount, 2);
    });
  });

  group('consolidateStackedRuns must never merge unrelated conflicts '
      '(real device finding, 2026-08-19 - tried a wider blank-line '
      'tolerance and reverted it)', () {
    test('two genuinely separate conflict blocks, 2 blank lines apart, '
        'stay separate - not merged into one combined list', () {
      // Real device shape: a title-heading conflict and a completely
      // unrelated, later conflict elsewhere in the same note, both
      // written by this app, happened to end up exactly 2 blank lines
      // apart - the same gap size that also appears between true
      // siblings of ONE accumulating conflict elsewhere in real files.
      // There is no reliable way to tell these two shapes apart from
      // blank-line count alone, so the safe choice is to never bridge
      // more than one blank line - under-consolidating (a stale block
      // stays its own entry) is safe; over-consolidating (unrelated
      // content silently offered as one N-way choice) is not.
      const content = '> [!info]+ SYNC CONFLICT - yours (review and delete one)\n'
          '> TITLE PHONE EDIT\n'
          '\n'
          '> [!warning]+ SYNC CONFLICT - Desktop (review and delete one)\n'
          '> TITLE DESKTOP EDIT\n'
          '\n'
          '\n'
          '> [!info]+ SYNC CONFLICT - yours (review and delete one)\n'
          '> UNRELATED PHONE EDIT\n'
          '\n'
          '> [!warning]+ SYNC CONFLICT - Desktop (review and delete one)\n'
          '> UNRELATED DESKTOP EDIT\n';

      final out = consolidateStackedRuns(content);

      // If this were 1, the two unrelated conflicts got merged into a
      // single 4-version list - the exact regression this test exists
      // to catch.
      final infoCount =
          RegExp(r'\[!info\]- SYNC CONFLICT').allMatches(out).length;
      expect(infoCount, 2,
          reason: 'each genuinely separate conflict must keep its own '
              '"yours" head version, not be folded into the other');
    });
  });

  group('em dash vs regular dash (real device bug, confirmed same night as '
      'the narrow-hunk fix above)', () {
    test('a stacked block written with the OLD em-dash separator is still '
        'recognized and consolidated, not silently skipped', () {
      // Real device repro: an already-broken block from before the
      // dash fix (nested `> >`, duplicate empty header, em dash
      // throughout) sat completely untouched after a fresh pull -
      // proven by pulling the raw file and finding it byte-identical
      // to before. Root cause: consolidateStackedRuns's own pattern
      // only recognized the NEW regular-dash format it now writes, so
      // it silently failed to even see this text as a conflict block
      // worth consolidating.
      const legacyBlock = '> [!info]+ SYNC CONFLICT — yours (review and delete one)\n'
          '> [!info]+ SYNC CONFLICT — yours (review and delete one)\n'
          '> > PHONE ROUND 2 EDIT 202608190909\n'
          '\n'
          '> [!warning]+ SYNC CONFLICT — desktop obsidian — 202608190910 (review and delete one)\n'
          '> > DESKTOP ROUND 2 EDIT 202608190909\n'
          '\n'
          '\n'
          '> [!warning]+ SYNC CONFLICT — Desktop test — 202608181955 (review and delete one)\n'
          '> Original line: CHANGED ON DESKTOP 20260818d.\n';

      final out = consolidateStackedRuns(legacyBlock);

      final infoCount =
          RegExp(r'\[!info\]- SYNC CONFLICT').allMatches(out).length;
      expect(infoCount, 1,
          reason: 'legacy em-dash content must be recognized and the '
              'orphaned duplicate header dropped, same as new-format content');
      expect(out.contains('> >'), isFalse,
          reason: 'legacy nesting must also be flattened, not left as-is');
      expect(out, contains('PHONE ROUND 2 EDIT 202608190909'));
      expect(out, contains('DESKTOP ROUND 2 EDIT 202608190909'));
      expect(out, contains('CHANGED ON DESKTOP 20260818d.'));
    });
  });

  group('extractStackedVersions', () {
    test('plain unwrapped text (never conflicted) returns one synthetic version', () {
      final versions = extractStackedVersions('just some note content');
      expect(versions, hasLength(1));
      expect(versions.single.label, 'yours');
      expect(versions.single.body, 'just some note content');
    });

    test('a real stacked block extracts every version at the right depth',
        () {
      const block = '> [!info]+ SYNC CONFLICT - yours (review and delete one)\n'
          '> v1\n'
          '\n'
          '> [!warning]+ SYNC CONFLICT - Desktop (review and delete one)\n'
          '> v2\n';
      final versions = extractStackedVersions(block);
      expect(versions, hasLength(2));
      expect(versions[0].label, 'yours');
      expect(versions[0].body, 'v1');
      expect(versions[1].label, 'Desktop');
      expect(versions[1].body, 'v2');
    });
  });

  group('journal entries order chronologically, not by arrival '
      '(real 2026-09-07 case: NAB Bills incident review)', () {
    test('review callouts show the earlier HHMM entry first', () {
      final content = _markers(
          '2105 salad Caucasian Swiss? Gave me a hard time.',
          '0715 Clothes washed last night are 80% damp wet.');
      final out = repairConflictMarkers(content,
          otherLabel: 'desktop obsidian', otherTime: '202609041645');

      // The 0715 entry (theirs) happened earlier in the day than the
      // 2105 entry (ours) - it must render first, even though "ours"
      // is always built first in the underlying versions list.
      final theirsPos = out.indexOf('0715 Clothes washed');
      final oursPos = out.indexOf('2105 salad');
      expect(theirsPos, greaterThanOrEqualTo(0));
      expect(oursPos, greaterThanOrEqualTo(0));
      expect(theirsPos, lessThan(oursPos));
    });

    test('an untimed entry (no leading HHMM) leaves arrival order untouched',
        () {
      // Matches the real Aug 28th 2026 case: one side has no timestamp
      // at all, so there is nothing safe to sort by - must not guess.
      final content = _markers(
          '2105 salad Caucasian Swiss? Gave me a hard time.',
          'Clothes washed last night are 80% damp wet.');
      final out = repairConflictMarkers(content, otherLabel: 'Desktop');

      final oursPos = out.indexOf('2105 salad');
      final theirsPos = out.indexOf('Clothes washed');
      expect(oursPos, lessThan(theirsPos));
    });

    test('dedupeAndCheckAppend auto-merge reorders by time, not arrival, '
        'when both sides are timestamped', () {
      // theirs is "ours plus a continuation" (satisfies the overlap>0
      // safety gate), but the new line's own clock time (0100) is
      // earlier than ours' (1200) - naive concatenation would put it
      // last; the real fix must put it first.
      final merged = dedupeAndCheckAppend(
        '1200 noon thing',
        '1200 noon thing\n0100 early thing',
      );
      expect(merged, isNotNull);
      final earlyPos = merged!.indexOf('0100 early thing');
      final noonPos = merged.indexOf('1200 noon thing');
      expect(earlyPos, lessThan(noonPos));
    });
  });

  group('mergeThreeWayLines - the real 2026-09-06 Kanban case and variants',
      () {
    test('disjoint insertions in different sections merge with no conflict',
        () {
      const base = 'A\nB\nC\n\nX\nY\nZ';
      const ours = 'A\nNEW-PHONE\nB\nC\n\nX\nY\nZ';
      const theirs = 'A\nB\nC\n\nX\nNEW-DESKTOP\nY\nZ';
      final merged = mergeThreeWayLines(base, ours, theirs);
      expect(merged, isNotNull);
      expect(merged, contains('NEW-PHONE'));
      expect(merged, contains('NEW-DESKTOP'));
      expect(merged,
          'A\nNEW-PHONE\nB\nC\n\nX\nNEW-DESKTOP\nY\nZ');
    });

    test('one side edits a line the other side never touched - not a conflict',
        () {
      const base = 'A\nB\nC';
      const ours = 'A\nB CHANGED\nC';
      const theirs = 'A\nB\nC';
      expect(mergeThreeWayLines(base, ours, theirs), 'A\nB CHANGED\nC');
    });

    test('both sides change the exact same line differently - real conflict',
        () {
      const base = 'A\nB\nC';
      const ours = 'A\nB FROM PHONE\nC';
      const theirs = 'A\nB FROM DESKTOP\nC';
      expect(mergeThreeWayLines(base, ours, theirs), isNull);
    });

    test(
        'both sides delete the same line - still deferred to manual, same '
        'conservative bias as every other merge path in this app', () {
      const base = 'A\nB\nC';
      const ours = 'A\nC';
      const theirs = 'A\nC';
      expect(mergeThreeWayLines(base, ours, theirs), isNull);
    });

    test('2026-11-10 diary: both sides finish the same empty dated heading with their own entry - both kept, newest first, no callouts', () {
      const base = '# Diary\n## 202611\n## 202611090823\nold entry';
      const desktop = '# Diary\n## 202611100815\ndesktop note\n## 202611090823\nold entry';
      const phone = '# Diary\n## 202611101328\nphone note\n## 202611090823\nold entry';
      const expected = '# Diary\n## 202611101328\nphone note\n## 202611100815\ndesktop note\n## 202611090823\nold entry';
      expect(mergeThreeWayLines(base, desktop, phone), expected);
      expect(mergeThreeWayLines(base, phone, desktop), expected);
    });

    test('a finished dated heading rewritten differently on both sides is still a real conflict', () {
      const base = '# Diary\n## 202611100815\n## 202611090823';
      expect(mergeThreeWayLines(base, '# Diary\n## 202611100816\n## 202611090823', '# Diary\n## 202611100817\n## 202611090823'), isNull);
    });

    test('both sides finish the stub with the very same heading - deferred, not guessed', () {
      const base = '# Diary\n## 202611\n## 202611090823';
      expect(mergeThreeWayLines(base, '# Diary\n## 202611100815\nA\n## 202611090823', '# Diary\n## 202611100815\nB\n## 202611090823'), isNull);
    });

    test('unrelated additions at the exact same gap are both kept', () {
      const base = 'A\nB';
      const ours = 'A\nPHONE ITEM\nB';
      const theirs = 'A\nDESKTOP ITEM\nB';
      expect(mergeThreeWayLines(base, ours, theirs),
          'A\nPHONE ITEM\nDESKTOP ITEM\nB');
    });

    test('one side purely appends at the end, other side is unchanged', () {
      const base = 'A\nB';
      const ours = 'A\nB';
      const theirs = 'A\nB\nC';
      expect(mergeThreeWayLines(base, ours, theirs), 'A\nB\nC');
    });
  });

  group('insertionIndexByTime - real 2026-09-14 case (conflict picker '
      'context, "0950 clearly if in between 0800 and 0953")', () {
    test('a timed candidate is placed right before the first later-timed '
        'context paragraph, untimed ones in between are never used as '
        'anchors', () {
      final context = [
        '0750 ex-druggies on community work with tongs.',
        'Metro pearl clutchers.', // no leading time - never an anchor
        '0800 entry at Palais de Rumine opened 3rd floor.',
        '0953 met Anerban at Riponne metro.',
      ];
      const candidate = '0951 Lausanne has general intimidation of '
          'vulnerable people.';
      expect(insertionIndexByTime(context, candidate), 3);
    });

    test('a candidate with no leading time appends at the end - today\'s '
        'existing behavior, unchanged', () {
      final context = [
        '0800 entry at Palais de Rumine.',
        '0953 met Anerban at Riponne metro.',
      ];
      const candidate = 'Phone have less functions thank a desktop.';
      expect(insertionIndexByTime(context, candidate), context.length);
    });

    test('no later-timed anchor exists - appends at the end', () {
      final context = [
        '0655 putting on washed clothes.',
        '0750 ex-druggies on community work.',
      ];
      const candidate = '2200 winding down for the night.';
      expect(insertionIndexByTime(context, candidate), context.length);
    });

    test('empty context - always appends (index 0, the only valid slot)',
        () {
      expect(insertionIndexByTime(const [], '0951 Something happened.'), 0);
    });
  });

  group(
      'journalOrderedEntries - real 2026-09-16 case (Keep Both, both sides '
      'had multiple entries each - "text with clock is out of order on '
      'both desktop and phone")', () {
    test('interleaves individual entries across bodies, not just the '
        'whole-body order journalOrderedBodies gives', () {
      final desktopBody = '0650 32B packing and leaving.\n\n'
          '0710 32C praying and chanting.\n\n'
          '0725 staffer handles every individual food piece.';
      final phoneBody = '1305 tall muscly hot food server.\n\n'
          '1310 looking for a seat at an empty table.\n\n'
          '1940 saw the stone thrower from yesterday.';
      // journalOrderedBodies (the free KEEP BOTH path) only compares
      // each body's OWN leading time (0650 vs 1305) - correctly puts
      // desktopBody first, but can never split phoneBody's 1310/1940
      // to interleave with anything inside desktopBody, because it
      // never looks past each body's first line.
      expect(journalOrderedBodies([phoneBody, desktopBody]),
          [desktopBody, phoneBody]);
      // journalOrderedEntries (Tier 3 "Keep Both & Clean Up") splits
      // every body into its own paragraphs first, so this case (all
      // entries already in order within each body) also lands in pure
      // chronological order - the real difference shows once entries
      // from different bodies actually interleave, covered below.
      expect(journalOrderedEntries([phoneBody, desktopBody]), [
        '0650 32B packing and leaving.',
        '0710 32C praying and chanting.',
        '0725 staffer handles every individual food piece.',
        '1305 tall muscly hot food server.',
        '1310 looking for a seat at an empty table.',
        '1940 saw the stone thrower from yesterday.',
      ]);
    });

    test('entries from different bodies actually interleave when their '
        'times cross - journalOrderedBodies cannot do this at all', () {
      final sideA = '0700 first entry.\n\n1500 third entry.';
      final sideB = '1200 second entry.\n\n1800 fourth entry.';
      expect(journalOrderedEntries([sideA, sideB]), [
        '0700 first entry.',
        '1200 second entry.',
        '1500 third entry.',
        '1800 fourth entry.',
      ]);
    });

    test('one untimed paragraph anywhere falls all the way back to '
        'journalOrderedBodies - never guesses where it belongs', () {
      final sideA = '0700 first entry.\n\nToilet seat filthy.';
      final sideB = '1200 second entry.';
      expect(journalOrderedEntries([sideA, sideB]),
          journalOrderedBodies([sideA, sideB]));
      expect(journalOrderedEntries([sideA, sideB]), [sideA, sideB]);
    });
  });

  // 2026-09-27: a retried first link stacked the same desktop version 3x.
  group('duplicate versions', () {
    String box(String kind, String label, String body) =>
        '> [$kind]- SYNC CONFLICT - $label (review and delete one) - fix on your phone: LocalSync -> ⋮ -> Conflicts\n'
        '${body.split('\n').map((l) => '> $l\n').join()}';
    test('identical stacked copies collapse to one', () {
      final d = box('!warning', 'desktop - 202609271720', 'Line A\nLine B');
      final input = 'Top\n\n${box('!info', 'yours', 'Mine')}\n$d\n$d\n$d\nEnd\n';
      final out = consolidateStackedRuns(input);
      expect('SYNC CONFLICT'.allMatches(out).length, 2);
      expect(out, contains('> Mine'));
      expect(out, contains('> Line A'));
      expect(out.startsWith('Top\n'), isTrue);
      expect(out, contains('End'));
      expect(consolidateStackedRuns(out), out);
    });
    test('all copies identical resolves to plain text', () {
      final input = '${box('!info', 'yours', 'Same text')}\n'
          '${box('!warning', 'desktop', 'Same   text')}\n';
      final out = consolidateStackedRuns(input);
      expect(out, isNot(contains('SYNC CONFLICT')));
      expect(out, contains('Same text'));
    });
    test('a new conflict never re-adds a version already stacked', () {
      final ours = box('!info', 'yours', 'Mine') + '\n' +
          box('!warning', 'desktop', 'Theirs');
      final input = '<<<<<<< HEAD\n$ours=======\nTheirs\n>>>>>>> other\n';
      final out = repairConflictMarkers(input, otherLabel: 'desktop');
      expect('SYNC CONFLICT'.allMatches(out).length, 2);
    });
  });

  // 2026-09-28: real Sep 28th journal shape (made-up text) - entries
  // repeated outside the conflict box and 1030 sitting above 0958.
  group('cleanUpJournalNote', () {
    test('drops repeats, sorts entries, keeps untimed text with its entry',
        () {
      const note = '1030 police visit today.\n\n'
          'Note under 1030.\n\n'
          '0958 vape shop entry.\n'
          'Second line of 0958.\n\n'
          '1030 police visit today.\n\n'
          '1128 contacts slow to load.\n\n\n\n'
          '1128 contacts slow to load.\n';
      expect(
          cleanUpJournalNote(note),
          '0958 vape shop entry.\nSecond line of 0958.\n\n'
          '1030 police visit today.\n\nNote under 1030.\n\n'
          '1128 contacts slow to load.\n');
    });

    test('text before the first time stays on top, list tabs kept', () {
      const note = 'Pasted advice.\n\n\t1.\tFirst point\n\n'
          '1100 later.\n\n0900 earlier.\n';
      expect(cleanUpJournalNote(note),
          'Pasted advice.\n\n\t1.\tFirst point\n\n0900 earlier.\n\n1100 later.\n');
    });

    test('never reorders a note with headings - only drops repeats', () {
      const note = '# Tonight\n\n1100 later entry.\n\n0900 earlier entry.\n\n'
          '1100 later entry.\n';
      expect(cleanUpJournalNote(note),
          '# Tonight\n\n1100 later entry.\n\n0900 earlier entry.\n');
    });

    test('short repeated lines are left alone', () {
      const note = '0900 a entry here.\n\n---\n\n1000 b entry here.\n\n---\n';
      expect(cleanUpJournalNote(note), note);
      expect(cleanUpWouldChange(note), isFalse);
    });
  });

  // 2026-10-21: real bug, live - "0650ish staff bonjour wake up call." ended up at the END of the note after Keep Both &
  // Clean Up instead of between 0330 and 0710: "0650ish" was not recognised as a timed entry. Text below is made up; the
  // shape (timed entries, one untimed note after the last one, an approximate time at the end) is the real note's.
  group('approximate journal times (0650ish) - real 2026-10-21 case', () {
    test('startsWithJournalTime accepts approximate times and real clock times only', () {
      for (final t in ['0650 x', '0650ish x', '0650ish. x', '0650? x', '~0650 x', '0650h x', '0650am x', '0650ish', '0650 am x', '0650 AM x', '0650 a.m. x', '0650a.m. x', '0650 A.M. x', '0650 pm x', '0650 p.m. x', '0650ISH x']) {
        expect(startsWithJournalTime(t), isTrue, reason: t);
      }
      for (final t in ['1980 was a year', '2475 x', '0675 x', '650 x', 'about 0650', '0650abc x', '']) {
        expect(startsWithJournalTime(t), isFalse, reason: t);
      }
    });

    test('cleanUpJournalNote puts 0650ish between 0330 and 0710', () {
      const note = '0330 woke up\nsecond line of the same entry\n\n'
          '0710 first\n\n0720 second\n\n0915 third\n\n'
          '1309 last timed entry\n\nAn untimed note after the last entry.\n\n'
          '0650ish staff wake up call.\n';
      final out = cleanUpJournalNote(note);
      final order = RegExp(r'^(?:\d{4}\w*|An untimed)', multiLine: true)
          .allMatches(out)
          .map((m) => m.group(0)!)
          .toList();
      expect(order, ['0330', '0650ish', '0710', '0720', '0915', '1309', 'An untimed']);
      // the untimed note stays attached to the entry it followed
      expect(out.indexOf('An untimed'), greaterThan(out.indexOf('1309 last')));
      // nothing lost
      expect(out, contains('second line of the same entry'));
      expect(out, contains('0650ish staff wake up call.'));
    });

    test('insertionIndexByTime and journalOrderedEntries place 0650ish by the clock', () {
      expect(insertionIndexByTime(['0330 a', '0710 b', '0720 c'], '0650ish z'), 1);
      expect(journalOrderedEntries(['0710 b\n\n0720 c', '0650ish z']), ['0650ish z', '0710 b', '0720 c']);
    });

    test('am and pm (also a.m. / p.m., any case) are read as 12-hour time when sorting', () {
      // "0650 pm" is 18:50, "1205 am" is 00:05, "1205 pm" is 12:05; plain and "am" times are read as written
      expect(journalOrderedEntries(['0710 a', '0650 pm b']), ['0710 a', '0650 pm b']);
      expect(journalOrderedEntries(['0650 P.M. b', '0710 a']), ['0710 a', '0650 P.M. b']);
      expect(journalOrderedEntries(['0030 a', '1205 am b']), ['1205 am b', '0030 a']);
      expect(journalOrderedEntries(['1300 a', '1205 pm b']), ['1205 pm b', '1300 a']);
      expect(journalOrderedEntries(['0710 a', '0650 a.m. b']), ['0650 a.m. b', '0710 a']);
      expect(journalOrderedEntries(['0710 a', '0650AM b']), ['0650AM b', '0710 a']);
      expect(insertionIndexByTime(['0330 a', '0710 b'], '0650 am z'), 1);
    });
  });

  // 2026-10-22 real data loss: a Kanban board kept `=======` and `>>>>>>> <sha>` lines with no opening
  // `<<<<<<<`. Nothing repaired them, and the cards below them vanished when Obsidian next saved the board.
  group('orphan conflict markers (no opening line)', () {
    const board = '---\n\nkanban-plugin: board\n\n---\n\n## Appointments\n\n'
        '- [x] LAVI update\n'
        '=======\n'
        '>>>>>>> 7c34f3db03021bfb399bba003205f6155f273aa6\n'
        '- [x] Berne_34_H\n'
        '- [ ] AK Bern mail\n'
        '- [ ] ORP meeting 2026-11-03 0900\n\n\n## Bills\n\n- [ ] Rent\n';

    test('are detected', () {
      expect(hasConflictMarkers(board), isTrue);
      expect(hasConflictMarkers('# Title\nText\n'), isFalse);
    });

    test('are removed and every card is kept', () {
      final out = repairConflictMarkers(board, otherLabel: 'Desktop', otherTime: '');
      expect(out.contains('======='), isFalse);
      expect(out.contains('>>>>>>>'), isFalse);
      for (final card in ['LAVI update', 'Berne_34_H', 'AK Bern mail', 'ORP meeting 2026-11-03 0900', 'Rent']) {
        expect(out, contains(card));
      }
      expect('- ['.allMatches(out).length, '- ['.allMatches(board).length);
    });

    test('a lone ======= heading underline is NOT touched', () {
      const note = 'Title\n=======\n\nBody text\n';
      expect(hasConflictMarkers(note), isFalse);
      expect(repairConflictMarkers(note, otherLabel: 'Desktop', otherTime: ''), contains('======='));
    });
  });
}
