// services/conflict_repair.dart
//
// 2026-08-19: pulled out of sync_service.dart's private conflict-repair
// section so this logic - pure string transforms, no dart:io, no
// git2dart, no Flutter - can be unit-tested directly. Everything below
// was previously underscore-private inside sync_service.dart, which
// meant it could only ever be exercised through a full pull()/push()
// round trip against a real bare repo - never actually run in a test,
// only ever verified by real device sideloads. See test/
// conflict_repair_test.dart, added the same day as this file, which
// specifically exercises the nested/compounding-conflict-marker bug
// this same session fixed.
//
// Ports /home/rapi5/Documents/Scripts/repair_conflicts.py's real
// strategy (not an earlier trimmed-down version this file used to
// have) - triggered after git2dart's Merge.commit instead of `git
// merge`. Operates on working-directory files as plain text, not
// git's index/tree objects.

import 'dart:typed_data';

// 2026-11-26 real Kanban board loss: the old pattern needed a newline BEFORE `=======` and `>>>>>>>`, so a conflict
// with one EMPTY side (phone moved cards out, desktop had nothing there) ran on to the next conflict's markers and
// commented out every list in between. Each marker is now anchored to its own line start, so an empty side is "".
final fullConflictPattern = RegExp(
  r'^<<<<<<< [^\n]*\n(.*?)^=======\n(.*?)^>>>>>>> [^\n]*\n?',
  multiLine: true,
  dotAll: true,
);
final partialConflictPattern = RegExp(r'^<<<<<<< [^\n]*\n', multiLine: true);
// 2026-10-22 real data loss (Kanban board, 21 Oct): the opening `<<<<<<<` line was stripped by the partial-marker
// rule above, but the `=======` and `>>>>>>> <sha>` lines were left behind. Nothing ever looked for them again
// (the scan only looked for `<<<<<<< `), Obsidian's Kanban plugin read them as card text, and the five cards after
// them vanished when the board was next saved. A `>>>>>>> <ref>` line is never real content, and the `=======`
// directly above it belongs to it. A lone `=======` is NOT removed: it is a valid markdown heading underline.
final orphanMarkerPattern = RegExp(r'^(?:=======\n)?>>>>>>> [\w./-]+[ \t]*(?:\n|$)', multiLine: true);

/// True when the text still holds git conflict marker lines, including orphans with no opening `<<<<<<<`.
bool hasConflictMarkers(String content) =>
    content.contains('<<<<<<< ') || orphanMarkerPattern.hasMatch(content);

final kanbanFrontmatterPattern = RegExp(r'^kanban-plugin:', multiLine: true);

String normalizeWhitespace(String text) =>
    text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Mirrors repair_conflicts.py's dedupe_and_check_append(): if theirs'
/// lines, once the overlap with the end of ours is removed, don't
/// duplicate anything already in ours, they're a clean additive change
/// (both devices appended different new lines) - append with no
/// conflict callout. Returns null if this auto-merge doesn't apply and
/// the real conflict-callout fallback is needed.
String? dedupeAndCheckAppend(String ours, String theirs) {
  final oursLines = ours.split('\n');
  final theirsLines = theirs.split('\n');
  var overlap = 0;
  final maxCheck = oursLines.length < theirsLines.length
      ? oursLines.length
      : theirsLines.length;
  for (var i = 1; i <= maxCheck; i++) {
    final oursTail = oursLines.sublist(oursLines.length - i);
    final theirsHead = theirsLines.sublist(0, i);
    var equal = true;
    for (var j = 0; j < i; j++) {
      if (oursTail[j] != theirsHead[j]) {
        equal = false;
        break;
      }
    }
    if (equal) overlap = i;
  }
  final remaining = theirsLines.sublist(overlap);
  if (remaining.every((l) => l.trim().isEmpty)) return ours;

  // 2026-08-17: real device bug - two sibling edits to the same line (e.g.
  // both sides rewrote line 1 to different text) have overlap == 0 (no
  // shared prefix at all between ours/theirs), yet "theirs isn't a
  // duplicate substring of ours" trivially passes for any two different
  // strings - meaning every genuine same-line conflict silently fell
  // through to a plain append with no warning callout, instead of ever
  // reaching the real conflict UI below. Requiring overlap > 0 means
  // theirs must genuinely be "ours plus more" (one side's edit is a
  // continuation/superset of the other's) - the actual case this was
  // meant for - not just "text that happens to differ".
  if (overlap == 0) return null;

  final oursSet =
      oursLines.map((l) => l.trim()).where((l) => l.isNotEmpty).toSet();
  final remainingNonBlank =
      remaining.where((l) => l.trim().isNotEmpty).toList();
  if (remainingNonBlank.isNotEmpty &&
      remainingNonBlank.every((l) => !oursSet.contains(l.trim()))) {
    final theirsRemaining = remaining.join('\n').trim();
    final ordered = chronologicallyOrderedIfJournal(ours, theirsRemaining);
    if (ordered != null) return ordered;
    final joined = '$ours\n\n$theirsRemaining';
    return timesOutOfOrderByMerge([ours, theirsRemaining], joined) ? null : joined;
  }
  return null;
}

// 2026-10-21: real bug, live - an entry written "0650ish staff bonjour wake up call." was not recognised as a timed
// entry (the old rule was a bare four digits followed by a word boundary, and "0650ish" has none), so cleanup treated it
// as untimed and left it at the END of the page instead of between 0330 and 0710. One rule for every place that reads a
// leading time: a real clock time (00-23 hours, 00-59 minutes, so a year like 1980 is not one), optionally written
// approximately or with am / pm - 0650ish, 0650?, ~0650, 0650h, 0650am, 0650 a.m., 0650 P.M. Group 1 is always the four digits.
final _journalTimePattern = RegExp(
    r'^[~≈]?\s?((?:[01]\d|2[0-3])[0-5]\d)(?:ish\b|[ap]\.?m\b\.?|hrs?\b|h\b|[?~]|\b)',
    caseSensitive: false);

/// The time of day of an entry that starts with a journal time, as HHMM for sorting. Written in 12-hour style it is
/// converted: "0650 pm" is 1850, "1205 am" is 0005, "1205 pm" stays 1205. Everything else is read as 24-hour, the
/// owner's usual convention ("0650", "0650ish").
int _journalTimeOf(String text) {
  final m = _journalTimePattern.firstMatch(text)!;
  var hhmm = int.parse(m.group(1)!);
  final ap = RegExp(r'^[~≈]?\s?\d{4}\s?([ap])\.?m\b', caseSensitive: false).firstMatch(text);
  if (ap != null) {
    var h = hhmm ~/ 100;
    final pm = ap.group(1)!.toLowerCase() == 'p';
    if (h == 12) {
      h = pm ? 12 : 0;
    } else if (pm && h < 12) {
      h += 12;
    }
    hhmm = h * 100 + hhmm % 100;
  }
  return hhmm;
}

/// True when [text] starts with a journal clock time (see [_journalTimePattern]).
bool startsWithJournalTime(String text) => _journalTimePattern.hasMatch(text);

List<String> _splitParagraphs(String text) => text
    .split(RegExp(r'\n\s*\n'))
    .map((p) => p.trim())
    .where((p) => p.isNotEmpty)
    .toList();

/// 2026-09-07: shared rule for "is it safe to reorder these by time" -
/// every entry point that combines conflict content (the auto-merge
/// below, the review-callout ordering in repairConflictMarkers, and
/// conflict_scanner.dart's "keep both" picker action) goes through this
/// one function, so what counts as a journal-timestamped entry can never
/// drift between call sites. Sorts [bodies] chronologically when every
/// one starts with a bare HHMM time (this user's real journal
/// convention); otherwise returns them in their original order
/// unchanged - never guesses when it can't be sure.
List<String> journalOrderedBodies(List<String> bodies) {
  if (bodies.isEmpty || !bodies.every((b) => _journalTimePattern.hasMatch(b))) {
    return bodies;
  }
  final sorted = [...bodies];
  sorted.sort((a, b) => _journalTimeOf(a)
      .compareTo(_journalTimeOf(b)));
  return sorted;
}

/// 2026-09-16: real bug, live - "text with clock is out of order on
/// both desktop and phone" after Keep Both, on a real conflict where
/// each side had accumulated MULTIPLE timestamped entries in one sync
/// (not just one entry per side, the case journalOrderedBodies above
/// already covers). journalOrderedBodies only ever sorts at the
/// WHOLE-BODY level - a body starting 0650 correctly sorts before one
/// starting 1305, but if that 1305 body's own later entries (1310,
/// 1940, 2200...) should actually interleave with entries inside the
/// OTHER body, whole-body sorting can never achieve that - only
/// individual-paragraph sorting can. Tier 3 IAP feature ("Keep Both &
/// Clean Up" - docs/product-tiers.md, kKeepBothCleanupEntitlementId) -
/// the free KEEP BOTH stays exactly as-is (journalOrderedBodies, a
/// plain concatenate that never loses data but doesn't fully reorder).
/// Same "never guess" rule as journalOrderedBodies: only reorders when
/// EVERY paragraph across EVERY body has its own leading time - a
/// single untimed paragraph anywhere falls back to journalOrderedBodies'
/// coarser, already-safe behavior instead of guessing where it belongs.
List<String> journalOrderedEntries(List<String> bodies) {
  final perBody = bodies.map(_splitParagraphs).toList();
  final allParagraphs = perBody.expand((p) => p).toList();
  if (allParagraphs.isEmpty ||
      !allParagraphs.every((p) => _journalTimePattern.hasMatch(p))) {
    return journalOrderedBodies(bodies);
  }
  final sorted = [...allParagraphs];
  sorted.sort((a, b) => _journalTimeOf(a)
      .compareTo(_journalTimeOf(b)));
  return sorted;
}

/// 2026-09-14: real feedback, live - "this time 0950 clearly if in
/// between 0800 and 0953" - the conflict picker was showing a disputed
/// paragraph's context in file order (whatever came before it), not
/// where it actually belongs on the clock. journalOrderedBodies above
/// only ever sorts when EVERY paragraph has a leading time - a real
/// journal mixes timed entries ("0800 entry at...") with untimed ones
/// ("Metro pearl clutchers.") throughout the same day, so that
/// all-or-nothing check bails on exactly the case this needs to handle.
/// This only needs ONE side of that: where does [candidate] (the
/// disputed paragraph) sit among [contextParagraphs] (the note's
/// already-shared paragraphs, kept in their original order, never
/// reordered relative to each other)? Untimed context paragraphs are
/// never used as anchors - only timed ones - so a mix is safe: finds
/// the first context paragraph whose own leading time is later than
/// candidate's, and says insert right before it. Returns
/// contextParagraphs.length (append at the end - the existing
/// behavior before this fix) when candidate has no leading time of its
/// own, or no later-timed anchor exists to place it before.
int insertionIndexByTime(List<String> contextParagraphs, String candidate) {
  final m = _journalTimePattern.firstMatch(candidate);
  if (m == null) return contextParagraphs.length;
  final candidateTime = _journalTimeOf(candidate);
  for (var i = 0; i < contextParagraphs.length; i++) {
    final cm = _journalTimePattern.firstMatch(contextParagraphs[i]);
    if (cm != null && _journalTimeOf(contextParagraphs[i]) > candidateTime) {
      return i;
    }
  }
  return contextParagraphs.length;
}

/// Public alias of the same paragraph split every function on this page
/// already shares privately - conflict_picker_screen.dart needs it too,
/// to actually build the [contextParagraphs] list insertionIndexByTime
/// above expects, without duplicating the blank-line-split rule
/// somewhere it could drift out of sync with this file's own copy.
List<String> splitIntoParagraphs(String text) => _splitParagraphs(text);

/// 2026-09-14: real feedback, live, two real cases (Sep 14th, then Sep
/// 12th) - "the times are wrong again... your future conflict
/// resolutions correctly clean up the clock text data right?" They
/// didn't - insertionIndexByTime/splitIntoParagraphs above were only
/// ever used for the conflict picker's DISPLAY (later reverted, since
/// display-only positioning without matching write behavior was worse
/// than no positioning at all - see conflict_picker_screen.dart's own
/// 2026-09-14 revert comment). The actual write path
/// (conflict_scanner.dart's applyResolution/applyKeepBoth) always
/// replaced the conflict span in place - wherever the marker happened
/// to be (typically appended near the end), never where the resolved
/// text's own leading time says it belongs. This is that real fix,
/// reusing the same tested insertionIndexByTime/splitIntoParagraphs
/// rather than inventing new logic: finds where [replacement] (already
/// the exact final string a caller would otherwise pass straight to
/// content.replaceRange) belongs among the paragraphs BEFORE
/// [matchStart], and splices it in there instead, leaving [matchStart]
/// (untimed, or content.substring(matchEnd) - genuinely nothing to
/// place it by) untouched - identical byte-for-byte to the old plain
/// replaceRange in that case, so nothing regresses for non-journal
/// content (Kanban cards, plain prose, to-dos).
///
/// [timeCheckText] defaults to [replacement] itself, but a caller whose
/// actual [replacement] is wrapped in something else first (Keep Both's
/// %% LOCALSYNC-KEPTBOTH ... %% marker - the wrapper itself never starts
/// with a bare time, so checking the wrapped string directly would
/// never find one to place it by) can pass the real inner content
/// separately - the leading-time check and insertionIndexByTime lookup
/// use [timeCheckText], but the full [replacement] (wrapper included)
/// is what actually gets spliced in, atomically, never split apart.
String repositionedReplace(
    String content, int matchStart, int matchEnd, String replacement,
    {String? timeCheckText}) {
  final checkText = timeCheckText ?? replacement;
  if (!allHaveLeadingTime([checkText])) {
    return content.replaceRange(matchStart, matchEnd, replacement);
  }
  final before = content.substring(0, matchStart);
  final after = content.substring(matchEnd);
  final beforeParas = _splitParagraphs(before);
  if (beforeParas.isEmpty) {
    return content.replaceRange(matchStart, matchEnd, replacement);
  }
  final idx = insertionIndexByTime(beforeParas, checkText);
  if (idx >= beforeParas.length) {
    // Belongs after everything already in `before` - same place the
    // conflict marker already was. No real repositioning to do.
    return content.replaceRange(matchStart, matchEnd, replacement);
  }
  final earlierParas = beforeParas.sublist(0, idx).join('\n\n');
  final laterParas = beforeParas.sublist(idx).join('\n\n');
  final rebuiltBefore = earlierParas.isEmpty
      ? '$replacement\n\n$laterParas\n\n'
      : '$earlierParas\n\n$replacement\n\n$laterParas\n\n';
  return '$rebuiltBefore$after';
}

/// 2026-09-08: real feedback, live - "that's a useful hint... more of
/// this." One version fully containing the other's text as a
/// substring means nothing is actually lost by keeping the longer
/// side - a real, common shape for "someone kept typing/pasting more
/// onto the same note" rather than two genuinely different edits.
/// Deliberately conservative: exact substring only (never a fuzzy/
/// approximate match, which risks a false "nothing lost" reassurance
/// on content that only looks similar), and empty strings never
/// qualify - two nothing-in-common empty sides shouldn't claim one
/// contains the other.
bool oneContainsTheOther(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  // 2026-10-06: real police-contact conflict - the desktop had two sentences on
  // one line, the phone had them on two lines; a line break is not a real
  // difference, so whitespace is normalized before comparing.
  final na = normalizeWhitespace(a), nb = normalizeWhitespace(b);
  if (na.isEmpty || nb.isEmpty) return false;
  return na.contains(nb) || nb.contains(na);
}

/// 2026-09-08: real feedback, live - "go with both" (the other one
/// being hasDuplicateParagraph below). Flags when one side is tiny
/// next to a substantial other side - a real shape for an accidental
/// near-empty edit (a stray keystroke, a save before typing) rather
/// than a genuine short entry. Deliberately two-part, not just an
/// absolute length check: both a small absolute cap (so two genuinely
/// short one-liner entries never trip this) and a large relative gap
/// (so two similarly-sized real entries never trip it either) must
/// hold at once.
bool oneSideSuspiciouslyShort(String a, String b) {
  final shortLen =
      a.trim().length < b.trim().length ? a.trim().length : b.trim().length;
  final longLen =
      a.trim().length < b.trim().length ? b.trim().length : a.trim().length;
  if (longLen == 0) return false;
  return shortLen <= 15 && longLen >= 50 && shortLen / longLen < 0.15;
}

/// 2026-09-08: real feedback, live - "go with both." The exact real
/// shape from this session's own Sep 7th conflict: the same paragraph
/// pasted twice into one side, which a plain "keep both" wouldn't fix
/// (it keeps whatever's already there, duplication included) - worth
/// surfacing so a user notices before it goes any further, even
/// though this app deliberately never auto-edits a user's own kept
/// content. Reuses the same paragraph-splitting _splitParagraphs
/// already uses for auto-merge, so "paragraph" means the same thing
/// everywhere in this file. Ignores very short paragraphs (a lone
/// blank-ish line duplicating trivially isn't a real signal).
bool hasDuplicateParagraph(String body) {
  final paras = _splitParagraphs(body).where((p) => p.length >= 20).toList();
  return paras.length != paras.toSet().length;
}

/// 2026-09-15: real feedback, live - "colour the relevant text orange...
/// easy for the user's eye to see where the duplicate text to delete
/// is." First version of this only ever returned a single repeated
/// PARAGRAPH - real feedback on the real Sep 7th case: a whole
/// multi-paragraph block ("# Tonight" through a "no explanation of
/// why" line, several list items and headings in between) was pasted
/// in twice, and only the first paragraph of it got highlighted, not
/// the whole repeated block. Rebuilt as a line-level longest-common-
/// contiguous-run search instead of a per-paragraph one - a heading
/// like "# Tonight" is short enough to fall under the old 20-char
/// paragraph floor on its own, but is still part of the real repeated
/// block once whole lines (not paragraphs) are the unit being
/// compared, so it's correctly included as the block's start.
String? findDuplicateParagraph(String body) {
  final lines = body.split('\n');
  String? best;
  var bestLen = 0;
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length; j++) {
      var k = 0;
      while (i + k < j &&
          j + k < lines.length &&
          lines[i + k] == lines[j + k]) {
        k++;
      }
      if (k == 0) continue;
      final block = lines.sublist(j, j + k).join('\n').trim();
      // Same 20-char floor as before - long enough to be a genuine
      // repeat, not a coincidental blank-line/short-line alignment.
      if (block.length >= 20 && block.length > bestLen) {
        bestLen = block.length;
        best = block;
      }
    }
  }
  return best;
}

/// 2026-09-08: real feedback, live - "fix the app as if a user doesn't
/// have access to Claude AI." Every real conflict this session got
/// resolved the same way: read both sides, notice they're two
/// separate journal entries (not an actual edit conflict) because
/// each starts with a different bare HHMM time, tap Keep Both. That's
/// a deterministic, on-device check - conflict_picker_screen.dart
/// surfaces it as a plain-language hint so a user can make that call
/// themselves, without needing someone to read the content for them.
/// Same underlying pattern journalOrderedBodies already uses, exposed
/// as its own yes/no question rather than only as a sort.
bool allHaveLeadingTime(List<String> bodies) =>
    bodies.isNotEmpty && bodies.every((b) => _journalTimePattern.hasMatch(b));

/// 2026-09-07: real feedback, live - two unrelated journal entries
/// (each a paragraph starting with a bare HHMM time, this user's real
/// journal convention - "2105 salad...", "0715 I left...") landing on
/// opposite sides of an auto-merge used to just concatenate ours-then-
/// theirs regardless of what time of day either actually happened,
/// so an earlier entry could land stacked below a later one. When
/// every paragraph on both sides matches that exact HHMM shape, this
/// re-sorts the combined paragraphs chronologically instead of using
/// arrival order. Anything that doesn't match that shape - Kanban
/// cards, to-dos, ordinary prose without a leading time - returns
/// null and leaves dedupeAndCheckAppend's original ours-then-theirs
/// order untouched. Only ever reorders whole paragraphs; never drops,
/// splits, or duplicates one.
String? chronologicallyOrderedIfJournal(String ours, String theirsRemaining) {
  final paras = [
    ..._splitParagraphs(ours),
    ..._splitParagraphs(theirsRemaining)
  ];
  final ordered = journalOrderedBodies(paras);
  return identical(ordered, paras) ? null : ordered.join('\n\n');
}

enum _LineOp { equal, baseOnly, otherOnly }

/// Same plain LCS diff word_diff.dart/line_diff.dart already use at
/// their own granularity, here over whole lines. [a] is always [base]
/// in mergeThreeWayLines below, [b] the other side - baseOnly means "in
/// base, gone from the other side" (a deletion/replacement), otherOnly
/// means "new in the other side, not in base" (an insertion).
/// Thrown when two versions differ in too many places to compare safely - callers defer to the "keep one, save the
/// other" handling instead of guessing.
class DiffTooLarge implements Exception {
  const DiffTooLarge();
}

/// Most changed lines (inserted + deleted) compared before giving up.
const int _kMaxEditDistance = 2000;

/// 2026-11-10: Myers' O(ND) diff (the method git itself uses). Cost grows with the number of CHANGED lines, not with the
/// size of the note, so a 10,000-line list with a few edits is instant. The old table-filling method needed n x m cells
/// (90 million for a 9,500-line note). The shared start and end are skipped first; within a changed run the deleted
/// lines always come before the inserted ones, the order the merge below relies on.
List<(_LineOp, String)> _diffLines(List<String> a, List<String> b) {
  var pre = 0;
  while (pre < a.length && pre < b.length && a[pre] == b[pre]) {
    pre++;
  }
  var suf = 0;
  while (suf < a.length - pre && suf < b.length - pre && a[a.length - 1 - suf] == b[b.length - 1 - suf]) {
    suf++;
  }
  final mid = _myers(a.sublist(pre, a.length - suf), b.sublist(pre, b.length - suf));
  return [
    for (var i = 0; i < pre; i++) (_LineOp.equal, a[i]),
    ..._deletesBeforeInserts(mid),
    for (var i = a.length - suf; i < a.length; i++) (_LineOp.equal, a[i]),
  ];
}

/// Test hook: the diff as strings ('=line', '-line' deleted from [a], '+line' inserted from [b]).
List<String> debugDiffOps(List<String> a, List<String> b) => [
      for (final (op, t) in _diffLines(a, b)) '${op == _LineOp.equal ? '=' : op == _LineOp.baseOnly ? '-' : '+'}$t'
    ];

List<(_LineOp, String)> _deletesBeforeInserts(List<(_LineOp, String)> ops) {
  final out = <(_LineOp, String)>[];
  var del = <(_LineOp, String)>[], ins = <(_LineOp, String)>[];
  void flush() {
    out
      ..addAll(del)
      ..addAll(ins);
    del = [];
    ins = [];
  }

  for (final op in ops) {
    if (op.$1 == _LineOp.equal) {
      flush();
      out.add(op);
    } else if (op.$1 == _LineOp.baseOnly) {
      del.add(op);
    } else {
      ins.add(op);
    }
  }
  flush();
  return out;
}

List<(_LineOp, String)> _myers(List<String> a, List<String> b) {
  final n = a.length, m = b.length;
  if (n == 0) return [for (final l in b) (_LineOp.otherOnly, l)];
  if (m == 0) return [for (final l in a) (_LineOp.baseOnly, l)];
  final limit = (n + m) < _kMaxEditDistance ? (n + m) : _kMaxEditDistance;
  final off = limit + 1;
  final v = Int32List(2 * off + 3);
  final trace = <Int32List>[]; // snapshot of v[-d-1 .. d+1] taken before round d
  int? found;
  for (var d = 0; d <= limit && found == null; d++) {
    trace.add(Int32List.sublistView(v, off - d - 1, off + d + 2).sublist(0));
    for (var k = -d; k <= d; k += 2) {
      int x;
      if (k == -d || (k != d && v[off + k - 1] < v[off + k + 1])) {
        x = v[off + k + 1]; // step down: insert a line of b
      } else {
        x = v[off + k - 1] + 1; // step right: delete a line of a
      }
      var y = x - k;
      while (x < n && y < m && a[x] == b[y]) {
        x++;
        y++;
      }
      v[off + k] = x;
      if (x >= n && y >= m) {
        found = d;
        break;
      }
    }
  }
  if (found == null) throw const DiffTooLarge();
  final rev = <(_LineOp, String)>[];
  var x = n, y = m;
  for (var d = found; d > 0; d--) {
    final snap = trace[d]; // index of k is k + d + 1
    final k = x - y;
    int prevK;
    if (k == -d || (k != d && snap[k - 1 + d + 1] < snap[k + 1 + d + 1])) {
      prevK = k + 1;
    } else {
      prevK = k - 1;
    }
    final prevX = snap[prevK + d + 1];
    final prevY = prevX - prevK;
    while (x > prevX && y > prevY) {
      rev.add((_LineOp.equal, a[x - 1]));
      x--;
      y--;
    }
    if (x == prevX) {
      rev.add((_LineOp.otherOnly, b[y - 1]));
      y--;
    } else {
      rev.add((_LineOp.baseOnly, a[x - 1]));
      x--;
    }
  }
  while (x > 0 && y > 0) {
    rev.add((_LineOp.equal, a[x - 1]));
    x--;
    y--;
  }
  return rev.reversed.toList();
}

/// 2026-09-06: real gap found live - a phone stuck behind on fetch
/// finally caught up and surfaced a genuine "ancestor but content
/// diverged" case (see sync_service.dart's remoteOid==baseOid branch)
/// on a real Kanban board, where both sides had only added different
/// list items in different sections - a plain, safe, non-overlapping
/// change on each side. That branch had no automatic-merge attempt at
/// all, only detect-then-back-up-and-ask, because a real git-level
/// three-way merge (Merge.trees()) can't be verified locally (git2dart's
/// bundled binaries are x86_64-only, this dev machine is arm64 - see
/// that branch's own long comment). This function sidesteps that
/// specific blocker: it's pure Dart string/list logic, no git2dart
/// calls, so - unlike the real git merge path - it's fully unit-testable
/// on this arm64 machine before ever touching a real device.
///
/// Diffs [ours] and [theirs] each against the real common ancestor
/// [base] (same LCS diff as dedupeAndCheckAppend's neighbors), then
/// merges the two edit scripts by walking [base]'s own line positions.
/// Where only one side touched a given base line, that side's edit wins
/// outright - not a conflict, since the other side made no competing
/// claim on that exact line. The one thing this refuses to guess at,
/// matching every other merge path in this app: if BOTH sides
/// independently touched the very same base line, that's a genuine
/// same-line collision (the exact failure class dedupeAndCheckAppend's
/// own history flagged as dangerous to silently paper over) - returns
/// null immediately, deferring to this app's existing backup-and-ask
/// flow rather than guessing which edit should win.
///
/// Pure insertions (new lines with no base counterpart) landing at the
/// same gap from both sides are NOT a collision - neither side is
/// overwriting content the other touched, so both are kept, ours first.
/// 2026-11-11 real case (owner's Nov 11th diary, after re-linking the phone): both devices only ADDED lines to the same
/// note, yet there was no common ancestor to merge against, so the whole note was boxed. With no ancestor, the lines both
/// versions already share stand in for it: everything else is an insertion from one side, and insertions are all kept
/// (ours first). Nothing is dropped or reworded; a line both sides reworded stays as two separate lines (the same-time
/// check in conflict_scanner.dart lists those). Null when too different to compare safely.
String? mergeTwoWayLines(String ours, String theirs, {bool theirsFirst = false}) {
  try {
    final ol = ours.split('\n'), tl = theirs.split('\n');
    final common = <String>[
      for (final (op, line) in _diffLines(ol, tl))
        if (op == _LineOp.equal) line
    ];
    return _mergeThreeWayLines(common.join('\n'), ours, theirs, theirsFirst: theirsFirst);
  } on DiffTooLarge {
    return null;
  }
}

String? mergeThreeWayLines(String base, String ours, String theirs, {bool theirsFirst = false}) =>
    mergeThreeWayLinesOrReason(base, ours, theirs, theirsFirst: theirsFirst).merged;

/// Same merge, but says WHY nothing was merged: [tooLarge] is true when the two versions differ in too many places to
/// compare safely (the caller then keeps one version whole and saves the other, with a clear message - never a box
/// around thousands of lines).
({String? merged, bool tooLarge}) mergeThreeWayLinesOrReason(String base, String ours, String theirs,
    {bool theirsFirst = false}) {
  try {
    return (merged: _mergeThreeWayLines(base, ours, theirs, theirsFirst: theirsFirst), tooLarge: false);
  } on DiffTooLarge {
    return (merged: null, tooLarge: true);
  }
}

/// [theirsFirst]: the other device saved its change earlier, so where both sides added entries with the SAME journal
/// time, its entries go first (2026-11-14 owner: "put the side whose changes happened earlier").
String? _mergeThreeWayLines(String base, String ours, String theirs, {bool theirsFirst = false}) {
  // 2026-11-15 real test (Nov 15th note created on both devices, no line in common): an empty common version has NO
  // lines - split would give one blank line that both sides "changed", and the note was boxed.
  final baseLines = base.trim().isEmpty ? <String>[] : base.split('\n');
  final oursDiff = _diffLines(baseLines, ours.split('\n'));
  final theirsDiff = _diffLines(baseLines, theirs.split('\n'));

  final oursKept = List<bool>.filled(baseLines.length, true);
  final oursGapInserts = List.generate(baseLines.length + 1, (_) => <String>[]);
  _fillFromDiff(oursDiff, oursKept, oursGapInserts);

  final theirsKept = List<bool>.filled(baseLines.length, true);
  final theirsGapInserts =
      List.generate(baseLines.length + 1, (_) => <String>[]);
  _fillFromDiff(theirsDiff, theirsKept, theirsGapInserts);

  // 2026-11-10 real case (owner's diary, Website kworld.space note): the desktop and the phone each turned the same
  // unfinished heading `## 202611` into their own NEW dated entry (`## 202611100815` / `## 202611101328`, each with its
  // own text). That is not a fight over one line - the stub held nothing, and both sides finished it with a different
  // entry - so both entries are kept as normal entries, newest first, with no conflict callouts. Anything else that
  // touches the same base line (including a stub finished the same way by both sides) is still deferred to the
  // backup-and-ask flow, exactly as before.
  final newestFirst = <int>{}; // gaps where theirs' entry is newer than ours' and is written first
  // 2026-11-14 real case (owner's Nov 13th diary): both devices had made the SAME edit to one line (a trailing space
  // became a full stop) and then each added its own entries. That identical edit counted as a fight, so the whole note
  // was boxed. Both sides removing a line and putting back the same text is agreement: the shared replacement is
  // written once, and whatever each side added after it is merged as usual.
  final shared = List.generate(baseLines.length + 1, (_) => <String>[]);
  for (var k = 0; k < baseLines.length; k++) {
    if (!oursKept[k] && !theirsKept[k]) {
      final o = oursGapInserts[k + 1], t = theirsGapInserts[k + 1];
      var n = 0;
      while (n < o.length && n < t.length && o[n] == t[n]) {
        n++;
      }
      if (_stubHeading.firstMatch(baseLines[k]) == null && n > 0) {
        shared[k + 1].addAll(o.sublist(0, n));
        o.removeRange(0, n);
        t.removeRange(0, n);
        continue;
      }
      final stub = _stubHeading.firstMatch(baseLines[k]);
      final ours = stub == null ? null : _entryHeading(oursGapInserts[k + 1], stub);
      final theirs = stub == null ? null : _entryHeading(theirsGapInserts[k + 1], stub);
      if (ours == null || theirs == null || ours == theirs) return null;
      if (theirs.compareTo(ours) > 0) newestFirst.add(k + 1);
    }
  }

  final out = StringBuffer();
  void writeLines(List<String> lines) {
    for (final l in lines) {
      out.write(l);
      out.write('\n');
    }
  }

  void writeGap(int g) {
    writeLines(shared[g]);
    if (newestFirst.contains(g)) {
      writeLines(theirsGapInserts[g]);
      writeLines(oursGapInserts[g]);
    } else {
      writeLines(_timeOrderedGap(oursGapInserts[g], theirsGapInserts[g], theirsFirst: theirsFirst) ??
          [...oursGapInserts[g], ...theirsGapInserts[g]]);
    }
  }

  writeGap(0);
  for (var k = 0; k < baseLines.length; k++) {
    if (oursKept[k] && theirsKept[k]) {
      out.write(baseLines[k]);
      out.write('\n');
    }
    writeGap(k + 1);
  }
  final result = out.toString();
  final text = result.endsWith('\n')
      ? result.substring(0, result.length - 1)
      : result;
  return timesOutOfOrderByMerge([ours, theirs], text) ? null : text;
}

/// 2026-11-13 owner: "the code should see the merge placing times in wrong places, and if it can't merge with correct
/// data, it's a conflict for human intervention." The clock times that start lines (see [_journalTimePattern]), top to
/// bottom. When every input version has its times in order but the merged text does not, the merge itself put an entry
/// in the wrong place: true, and the caller returns null so the note goes to the person (backup-and-ask flow).
/// Mirrors times_out_of_order_by_merge in desktop/localsync_sync.sh.
bool timesOutOfOrderByMerge(List<String> inputs, String merged) {
  // 2026-11-14 real Test C: the desktop copy was already out of order (2145 then 1900), so "every input in order"
  // never held and the merge silently put "2000 test phone" above "1900 test desktop". Now every wrong-order pair in
  // the merged text must already be a wrong-order pair (same two lines, same order) in one of the inputs; a pair
  // the merge itself created is a conflict for the person.
  List<(int, String)> timed(String t) => [
        for (final l in t.split('\n'))
          if (_journalTimePattern.hasMatch(l)) (_journalTimeOf(l), l)
      ];
  Set<String> inversions(List<(int, String)> x) {
    final out = <String>{};
    if (x.length > 400) return out;
    for (var i = 0; i < x.length; i++) {
      for (var j = i + 1; j < x.length; j++) {
        if (x[j].$1 < x[i].$1) out.add('${x[i].$2}\u0000${x[j].$2}');
      }
    }
    return out;
  }
  final m = timed(merged);
  if (m.length > 400) return false;
  final known = <String>{for (final i in inputs) ...inversions(timed(i))};
  return inversions(m).any((p) => !known.contains(p));
}

/// 2026-11-13 real case (owner's diary): the phone added 1500-2145 entries and the desktop added 1235 and 1247 in the
/// same gap, and the merge wrote ours then theirs, so 1235 landed under 2145. When both sides add in the same gap and
/// every paragraph of both additions starts with a journal time, the paragraphs are sorted by time. Anything else (an
/// untimed paragraph, only one side adding) returns null and keeps ours-then-theirs. Mirrors _time_ordered_gap in
/// desktop/localsync_sync.sh.
List<String>? _timeOrderedGap(List<String> ours, List<String> theirs, {bool theirsFirst = false}) {
  if (ours.isEmpty || theirs.isEmpty) return null;
  // 2026-11-15 real loss (owner's Nov 14th diary): the phone's entries held an untimed paragraph ("Old thug queue
  // jumper was in queue tonight." under its 2005 entry), so the sort gave up, the merge put the desktop's 1130 under
  // 2230, the note went to Conflicts and the desktop line was lost by the pick. An untimed paragraph now belongs to the
  // timed entry above it on the same side and moves with it; only a side whose FIRST paragraph has no time still
  // returns null.
  final op = _entriesWithFollowers(_splitParagraphs(ours.join('\n')));
  final tp = _entriesWithFollowers(_splitParagraphs(theirs.join('\n')));
  if (op == null || tp == null) return null;
  final paras = [...op, ...tp];
  if (paras.isEmpty) return null;
  // Same time on both sides: the side that saved its change earlier goes first; within one side, typed order stays.
  final keyed = [
    for (var i = 0; i < paras.length; i++)
      (t: _journalTimeOf(paras[i]), side: (i < op.length) == !theirsFirst ? 0 : 1, i: i, p: paras[i])
  ]..sort((a, b) => a.t != b.t ? a.t.compareTo(b.t) : a.side != b.side ? a.side.compareTo(b.side) : a.i.compareTo(b.i));
  final sorted = [for (final k in keyed) k.p];
  final lines = <String>[];
  if (ours.first.trim().isEmpty || theirs.first.trim().isEmpty) lines.add('');
  for (var i = 0; i < sorted.length; i++) {
    if (i > 0) lines.add('');
    lines.addAll(sorted[i].split('\n'));
  }
  if (ours.last.trim().isEmpty || theirs.last.trim().isEmpty) lines.add('');
  return lines;
}

/// Paragraphs grouped into entries: each timed paragraph plus the untimed paragraphs under it (joined by a blank
/// line). Null when the first paragraph has no journal time.
List<String>? _entriesWithFollowers(List<String> paras) {
  final out = <String>[];
  for (final q in paras) {
    if (_journalTimePattern.hasMatch(q)) {
      out.add(q);
    } else if (out.isEmpty) {
      return null;
    } else {
      out[out.length - 1] = '${out.last}\n\n$q';
    }
  }
  return out;
}

// An unfinished dated heading, e.g. `## 202611` (hashes, then only digits).
final _stubHeading = RegExp(r'^(#{1,6}) (\d{1,11})$');

/// The digits of the first dated heading in [lines] that finishes [stub] (same heading level, a longer number that
/// starts with the stub's digits), or null when the replacement is not such an entry.
String? _entryHeading(List<String> lines, RegExpMatch stub) {
  for (final l in lines) {
    final m = RegExp(r'^(#{1,6}) (\d+)\s*$').firstMatch(l);
    if (m != null && m.group(1) == stub.group(1) && m.group(2)!.length > stub.group(2)!.length && m.group(2)!.startsWith(stub.group(2)!)) {
      return m.group(2);
    }
  }
  return null;
}

void _fillFromDiff(List<(_LineOp, String)> diff, List<bool> kept,
    List<List<String>> gapInserts) {
  var baseIdx = 0;
  for (final (op, text) in diff) {
    switch (op) {
      case _LineOp.equal:
        baseIdx++;
      case _LineOp.baseOnly:
        kept[baseIdx] = false;
        baseIdx++;
      case _LineOp.otherOnly:
        gapInserts[baseIdx].add(text);
    }
  }
}

// 2026-08-19: matches one already-wrapped callout header, at any quote
// depth (`>`, `> >`, `> > >`, ...) - extractStackedVersions strips
// depth first, so this only ever needs to match depth-0 headers.
//
// [-—] (accepts a regular dash OR an em dash) - real device finding,
// same night as the flatten fix: this file used to write an em dash,
// content already on a vault from before that got fixed to a regular
// dash is invisible to a parser that only recognizes the new
// character, silently skipping exactly the already-broken content this
// whole mechanism exists to repair. The write side (below) only ever
// produces a regular dash now - this stays permissive on read so
// older, already-written content is still recoverable.
// 2026-09-07: real feedback, live - "too verbose... just succinctly
// say Conflict... tapping it links to LocalSync Conflicts." The write
// side (below) now collapses this callout by default ([+-] here
// accepts both - old content wrote +, always-expanded; new content
// writes -, collapsed) and appends a short instruction after the
// closing paren - [^)]*\)[^$]* tolerates that trailing text (or its
// total absence, on older already-written content) without requiring
// an exact match, same permissive-on-read philosophy as the em-dash
// fix above.
final calloutHeaderPattern = RegExp(
  r'^\[!(?:info|warning)\][+-] SYNC CONFLICT [-—] (.+?) \(review and delete one[^)]*\)[^\n]*$',
  multiLine: true,
);

/// One version of a note's content as tracked through possibly several
/// rounds of unresolved conflicts on the same line.
typedef StackedVersion = ({String label, String body});

/// 2026-08-19: root cause of the "nested/compounding conflict markers"
/// bug found on real device - if a new conflict fires on content that
/// *already* contains an unresolved SYNC CONFLICT callout (the user
/// never actually resolved the last one), the old code wrapped the
/// whole thing - including its own nested callouts - in another layer
/// of `> ` quoting. Each unresolved round nested one level deeper, and
/// Obsidian only visually expands the outermost/last callout by
/// default, so older rounds became invisible even though their content
/// was still there, unresolved, in the raw file.
///
/// This strips all quote-prefix depth first (so a header buried under
/// `> > >` reads identically to one at depth 0), then splits on
/// callout headers to recover every previously-stacked version as a
/// flat list. A block with no header at all (the common case - ours
/// was never itself a conflict) comes back as a single synthetic
/// "yours" version, so callers don't need a separate first-time path.
List<StackedVersion> extractStackedVersions(String text) {
  final unquoted = text
      .split('\n')
      .map((l) => l.replaceFirst(RegExp(r'^(> ?)+'), ''))
      .join('\n');
  final headers = calloutHeaderPattern.allMatches(unquoted).toList();
  if (headers.isEmpty) {
    return [(label: 'yours', body: text.trim())];
  }
  final versions = <StackedVersion>[];
  for (var i = 0; i < headers.length; i++) {
    final bodyStart = headers[i].end + 1;
    final bodyEnd =
        i + 1 < headers.length ? headers[i + 1].start : unquoted.length;
    final body = bodyEnd > bodyStart
        ? unquoted.substring(bodyStart, bodyEnd).trim()
        : '';
    if (body.isEmpty) continue;
    versions.add((label: headers[i].group(1)!, body: body));
  }
  return versions.isEmpty ? [(label: 'yours', body: text.trim())] : versions;
}

/// 2026-09-27: real incident, live - a first setup that retried linking
/// three times stacked the SAME desktop version three times in one note
/// (3 identical 62-line callouts). Identical versions carry no decision,
/// so they're dropped here - first one wins, compared ignoring
/// whitespace. Used everywhere a conflict block is (re)built, so a
/// duplicate can neither be written nor survive a re-read.
List<StackedVersion> dedupeVersions(List<StackedVersion> versions) {
  final seen = <String>{};
  return [
    for (final v in versions)
      if (seen.add(normalizeWhitespace(v.body))) v,
  ];
}

// The digits of a block's first line when that line is a dated entry heading (`## 202611100815`: hashes, then 8-14
// digits - a real date or date + time, so an unfinished stub such as `## 202611` is not one), else null.
String? _datedEntryHeading(String block) =>
    RegExp(r'^#{1,6} (\d{8,14})[ \t]*$').firstMatch(block.split('\n').first)?.group(1);

String repairConflictMarkers(String content,
    {required String otherLabel, String? otherTime}) {
  final isKanban = kanbanFrontmatterPattern.hasMatch(content);

  String mergeBoth(Match m) {
    final ours = m.group(1)!.trim();
    final theirs = m.group(2)!.trim();

    if (normalizeWhitespace(ours) == normalizeWhitespace(theirs)) {
      return '$ours\n';
    }

    final appended = dedupeAndCheckAppend(ours, theirs);
    if (appended != null) return '$appended\n';

    // 2026-11-10 real case (owner's diary): the desktop and the phone each wrote their OWN new dated entry
    // (`## 202611100815` and `## 202611101328`) at the same spot. Two different dated headings are two different
    // entries, not one entry in dispute - nothing to "review and delete", so both stay as normal entries, newest
    // first, no callout. (Kanban boards and an entry that merely contains the other keep the old handling.)
    if (!isKanban) {
      final oursHead = _datedEntryHeading(ours), theirsHead = _datedEntryHeading(theirs);
      if (oursHead != null && theirsHead != null && oursHead != theirsHead && !oneContainsTheOther(ours, theirs)) {
        return theirsHead.compareTo(oursHead) > 0 ? '$theirs\n\n$ours\n' : '$ours\n\n$theirs\n';
      }
    }

    if (isKanban) {
      final otherLines = theirs
          .split('\n')
          .map((l) => '%% CONFLICT-OTHER ($otherLabel): $l %%')
          .join('\n');
      return '$ours\n$otherLines\n';
    }
    // 2026-08-18: "yours" used to sit as bare unwrapped text right
    // before the callout - readable, but with no marker of its own,
    // there was no reliable way to tell where it started (could be a
    // whole paragraph or one word mid-sentence) when re-reading the
    // file later for the tap-to-pick conflict picker. Wrapping it in a
    // matching callout gives both sides the same clean, parseable
    // boundary conflict_scanner.dart needs - still just as readable by
    // eye in Obsidian, now two stacked callouts instead of prose+one.
    //
    // 2026-08-19: always flatten through extractStackedVersions first,
    // instead of wrapping `ours` directly - this is what stops nesting.
    // Whatever versions were already stacked inside `ours` (one, if it
    // was never itself a conflict; more, if it was) come back out as
    // siblings at the same quote depth as the new `theirs` version,
    // never nested one layer deeper. Every round after this one keeps
    // adding siblings, not depth.
    final theirsLabel =
        otherTime != null ? '$otherLabel - $otherTime' : otherLabel;
    final versions = dedupeVersions([
      ...extractStackedVersions(ours),
      (label: theirsLabel, body: theirs),
    ]);
    // Only one distinct version left - nothing to decide, plain text.
    if (versions.length == 1) return '${versions.single.body}\n';
    // 2026-09-07: real feedback, live - two versions that are actually
    // unrelated journal entries (this user's real convention: a bare
    // leading HHMM time, e.g. "0715 I left...") used to always show
    // "yours" first regardless of what time of day either happened,
    // since this list is built in arrival order, not time order. When
    // every version's body starts with that exact HHMM shape, sort the
    // versions chronologically before rendering - still two separate
    // callouts for the user to review and pick from, never silently
    // combined, just shown in the order the day actually happened. A
    // version with no leading time (ordinary prose, a Kanban card body)
    // leaves the whole list in its original arrival order untouched -
    // this never guesses.
    if (versions.every((v) => _journalTimePattern.hasMatch(v.body))) {
      versions.sort((a, b) => _journalTimeOf(a.body)
          .compareTo(
              _journalTimeOf(b.body)));
    }
    final blocks = <String>[];
    for (var i = 0; i < versions.length; i++) {
      final kind = i == 0 ? '!info' : '!warning';
      final callout =
          versions[i].body.split('\n').map((l) => '> $l\n').join('');
      // 2026-09-07: real feedback, live - "too verbose... just
      // succinctly say Conflict... tapping it links to LocalSync
      // Conflicts." [kind]- (was +) collapses this by default -
      // Obsidian hides the quoted body until tapped, instead of always
      // showing every conflicting line. The label stays in the header
      // (still needed to tell versions apart and for the picker's own
      // display) but the header itself now ends by naming exactly
      // where to go to actually resolve it, since collapsed content
      // has no other visible call to action.
      blocks.add('> [$kind]- SYNC CONFLICT - ${versions[i].label} '
          '(review and delete one) - fix on your phone: LocalSync -> ⋮ -> Conflicts\n$callout');
    }
    return '${blocks.join('\n')}\n';
  }

  var fixed = content.replaceAllMapped(fullConflictPattern, mergeBoth);
  // Stray/incomplete markers left over from a previous failed repair.
  fixed = fixed.replaceAll(partialConflictPattern, '');
  fixed = fixed.replaceAll(orphanMarkerPattern, '');
  return consolidateStackedRuns(fixed);
}

// 2026-08-19: real device finding, confirmed the same night as the
// flatten fix above - mergeBoth() only ever sees the text INSIDE one
// git conflict marker hunk. Git's hunk boundary is only as wide as the
// lines that actually differ between the two sides - if a user edits
// just the one body line inside an existing callout (not its header),
// git's hunk is exactly that one line, and the untouched header line
// above it - along with any other already-stacked callout further
// down the file - never passes through mergeBoth() at all. Confirmed
// on real device: this produced a duplicate "yours" header (the old
// untouched one, followed immediately by a fresh one mergeBoth() wrote
// for just the conflicting line) and stranded an older callout further
// down the file as if it were a separate, unrelated conflict - the
// picker showed 2 versions instead of the real 3, and the orphaned old
// header text leaked into a panel's body since the scanner's own
// parsing didn't expect a header with no body of its own.
//
// This is a second, whole-file pass run after the per-hunk replace
// above: it finds any run of 2+ directly-adjacent SYNC CONFLICT
// callouts - regardless of whether mergeBoth() ever saw them as one
// unit - and re-flattens that whole run through extractStackedVersions
// again. That function already discards any header with an empty body
// (exactly what an orphaned duplicate header looks like once
// extracted), so this cleanly collapses the duplicate away and
// recovers every real version, instead of leaving mergeBoth()'s
// narrower, hunk-scoped view as the final answer. Safe to run
// unconditionally: a file with no adjacency problem simply has nothing
// for this pattern to match, and re-flattening an already-canonical
// block is idempotent.
// [-—] - see calloutHeaderPattern's comment above: must recognize
// already-written em-dash content too, not just the current write
// format, or this whole consolidation pass silently skips it.
//
// 2026-08-19, later the same night: tried widening the trailing `\n?`
// to tolerate 2+ blank lines (a gap that appears between genuinely-
// stacked siblings of ONE accumulating conflict, as an artifact of
// older repair rounds) - but there is NO reliable way to tell "two
// blank lines because these are siblings of the same conflict" apart
// from "two blank lines because these are two completely different,
// unrelated conflicts that just happen to sit near each other in the
// document" - both shapes were observed in the same real test file,
// with identical formatting. Widening the tolerance fixed the first
// case but silently merged the second into one wrong combined list -
// a user picking a version could then discard content from a totally
// unrelated conflict without meaning to, which is worse than the
// original bug (an orphaned, still-readable, still-editable-by-hand
// leftover). Reverted to `\n?` (exactly one optional blank line) -
// this is what this app's own write template always produces between
// true siblings, so it's the correct signal to key on. **Known
// residual limitation**, not fixed: a conflict block separated from
// its true sibling by 2+ blank lines (only seen so far on legacy
// content from before this session's fixes) stays unconsolidated -
// cosmetically stale (may still show an old-format dash) but not
// unsafe: it's never silently merged with anything, and remains
// readable/hand-editable in the raw file either way.
// [+-] accepts both the older always-expanded (+) and current
// collapsed-by-default (-) fold state - see calloutHeaderPattern's own
// comment above for why. [^\n]* after the closing paren tolerates the
// "open LocalSync..." suffix new content carries (or its absence, on
// older content) without needing an exact match.
final _stackedRunPattern = RegExp(
  r'(?:> \[!(?:info|warning)\][+-] SYNC CONFLICT [-—] .+? \(review and delete one[^)]*\)[^\n]*\n'
  r'(?:> .*\n?)*\n?){2,}',
);

/// All [versions] are different dated entries (`## 202611100815`) - their text, newest first, as plain entries; else
/// null (a real dispute, e.g. the same heading with different text, keeps its boxes).
String? _unwrapDatedEntries(List<StackedVersion> versions) {
  final heads = <String>[];
  for (final v in versions) {
    final h = _datedEntryHeading(v.body);
    if (h == null) return null;
    heads.add(h);
  }
  if (heads.toSet().length != heads.length) return null;
  final order = List<int>.generate(versions.length, (i) => i)..sort((a, b) => heads[b].compareTo(heads[a]));
  return '${order.map((i) => versions[i].body.trimRight()).join('\n\n')}\n';
}

String consolidateStackedRuns(String content) {
  return content.replaceAllMapped(_stackedRunPattern, (m) {
    final found = extractStackedVersions(m.group(0)!);
    if (found.length < 2) return m.group(0)!;
    final versions = dedupeVersions(found);
    // 2026-09-27: every stacked copy was identical - resolved, plain text.
    if (versions.length == 1) return '${versions.single.body}\n';
    // 2026-11-10 owner: "not just my diary" - boxes already sitting in a note (written before the merge learned that
    // two different dated entries are not a dispute): when every stacked version starts with its own, different dated
    // heading, nothing is in conflict - unwrap them into normal entries, newest first, every word kept.
    final unwrapped = _unwrapDatedEntries(versions);
    if (unwrapped != null) return unwrapped;
    final blocks = <String>[];
    for (var i = 0; i < versions.length; i++) {
      final kind = i == 0 ? '!info' : '!warning';
      final callout =
          versions[i].body.split('\n').map((l) => '> $l\n').join('');
      // 2026-09-07: real feedback, live - "too verbose... just
      // succinctly say Conflict... tapping it links to LocalSync
      // Conflicts." [kind]- (was +) collapses this by default -
      // Obsidian hides the quoted body until tapped, instead of always
      // showing every conflicting line. The label stays in the header
      // (still needed to tell versions apart and for the picker's own
      // display) but the header itself now ends by naming exactly
      // where to go to actually resolve it, since collapsed content
      // has no other visible call to action.
      blocks.add('> [$kind]- SYNC CONFLICT - ${versions[i].label} '
          '(review and delete one) - fix on your phone: LocalSync -> ⋮ -> Conflicts\n$callout');
    }
    return '${blocks.join('\n')}\n';
  });
}

/// 2026-09-28: real incident, live - Sep 28th journal. KEEP BOTH on a
/// note that already carried the same entries OUTSIDE the conflict box
/// (1030 at the top of the note AND inside the desktop box; 1128 twice
/// after an auto-merge) wrote a note with both repeats and 1030 above
/// 0958. KEEP BOTH & CLEAN UP only ever looked inside the conflict box,
/// so it couldn't fix either. This cleans the WHOLE note instead:
///
/// - an entry = a paragraph starting with a bare HHMM time, plus the
///   untimed paragraphs under it (a note, a pasted list) up to the next
///   timed one; text before the first timed entry stays at the top
/// - an exact repeat of an earlier paragraph (ignoring whitespace) is
///   dropped - the first copy stays, so no text is ever lost
/// - entries are sorted by time; same time keeps its original order
///
/// Never reorders a note with headings, code fences or a leftover
/// SYNC CONFLICT box - there it only drops repeats. Frontmatter stays
/// on top untouched.
String cleanUpJournalNote(String content) {
  var front = '';
  var body = content;
  final fm = RegExp(r'^---\n.*?\n---\n', dotAll: true).firstMatch(content);
  if (fm != null) {
    front = fm.group(0)!;
    body = content.substring(fm.end);
  }
  final seen = <String>{};
  final paras = <String>[];
  // Not _splitParagraphs: its trim() would strip a list item's leading
  // tab when it starts a paragraph.
  for (final p in body
      .split(RegExp(r'\n[ \t]*\n'))
      .map((p) => p.replaceFirst(RegExp(r'^\n+'), '').trimRight())
      .where((p) => p.trim().isNotEmpty)) {
    final key = normalizeWhitespace(p.replaceAll(RegExp(r'^(> ?)+', multiLine: true), ''));
    // Short lines ("---", "OK") legitimately repeat - only real text counts.
    if (key.length >= 12 && !seen.add(key)) continue;
    paras.add(p);
  }
  final canSort = !paras.any((p) =>
      p.startsWith('#') ||
      p.contains('```') ||
      calloutHeaderPattern.hasMatch(
          p.replaceAll(RegExp(r'^(> ?)+', multiLine: true), '')));
  final top = <String>[];
  final entries = <List<String>>[];
  for (final p in paras) {
    if (_journalTimePattern.hasMatch(p)) {
      entries.add([p]);
    } else if (entries.isEmpty) {
      top.add(p);
    } else {
      entries.last.add(p);
    }
  }
  if (canSort && entries.length >= 2) {
    int timeOf(List<String> e) =>
        _journalTimeOf(e.first);
    final indexed = entries.indexed.toList()
      ..sort((a, b) {
        final c = timeOf(a.$2).compareTo(timeOf(b.$2));
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    entries
      ..clear()
      ..addAll(indexed.map((e) => e.$2));
  }
  final out = [...top, ...entries.expand((e) => e)].join('\n\n');
  return out.isEmpty ? front : '$front$out\n';
}

/// 2026-09-28: true when KEEP BOTH alone would leave this note with a
/// repeated paragraph or entries out of time order - the conflict
/// screen then recommends KEEP BOTH & CLEAN UP instead.
bool cleanUpWouldChange(String content) =>
    normalizeWhitespace(cleanUpJournalNote(content)) !=
    normalizeWhitespace(content);

/// 2026-11-15: the lines that leave a note when [chosen] is kept and the other [versions] are removed - every
/// non-blank line of another version that [chosen] does not contain (trimmed, each listed once, in order).
List<String> linesLostByKeeping(String chosen, List<String> versions) {
  final kept = {for (final l in chosen.split('\n')) l.trim()};
  final out = <String>[];
  for (final v in versions) {
    if (v == chosen) continue;
    for (final l in v.split('\n')) {
      final t = l.trim();
      if (t.isEmpty || kept.contains(t) || out.contains(t)) continue;
      out.add(t);
    }
  }
  return out;
}
