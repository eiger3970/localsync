// screens/linking_screen.dart
//
// UI for the vault setup sequence (see linking_controller.dart).
// One park point — opening Obsidian's vault picker — shows plain
// instructions, no tech language. Error screen shows plain diagnosis +
// exact fix steps.

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'backups_screen.dart';
import '../theme.dart';
import '../constants.dart';
import '../features/linking/linking_state.dart';
import '../features/linking/linking_controller.dart';
import '../models/repository.dart';
import '../services/database_service.dart';
import '../services/discovery_service.dart';
import '../services/repository_provider.dart';
import '../features/pairing/pairing_controller.dart';
import '../widgets/content_above_drag_canvas.dart';
import '../widgets/exploding_letter.dart';
import '../widgets/flowing_ellipsis.dart';
import '../widgets/swipe_up_hand.dart';
import '../widgets/pulsing_glow.dart';
import '../widgets/controllable_gif.dart';
import '../widgets/diag_card.dart';
import '../widgets/git_install_consent.dart';
import '../widgets/key_pairing_trigger.dart';
import '../widgets/shredding_password_field.dart';
import '../widgets/matcheasy/copy_button.dart';
import '../widgets/matcheasy/matcheasy_mark.dart';
import '../widgets/matcheasy/type_once_switch.dart';
import '../widgets/password_mismatch_marks.dart' show textMismatch;
import '../widgets/sparkle_background.dart';
import '../widgets/swap_gif_swipe_confirm.dart';
import '../widgets/pkm_sync_upsell.dart';
import '../services/purchase_service.dart';
import 'home_screen.dart';
import '../widgets/auto_sync_on_resume.dart';
import 'pairing_screen.dart';
import 'settings_screen.dart';
import '../widgets/app_badge.dart';
import '../widgets/folder_route_view.dart';
import '../services/files_app_path.dart';
import '../widgets/top_message.dart';

// 2026-08-17: real device crash - "I tap X and app stays stuck in a
// black screen" / "I swiped right [LOCALSYNC HOME] and blackscreen".
// Root cause: home_screen.dart's empty-repos auto-redirect uses
// pushReplacement, so when LinkingScreen is reached that way it has
// nothing beneath it in the navigation stack. A bare Navigator.pop()
// (the X button, LOCALSYNC HOME's confirm, and the failed screen's
// CANCEL all did this) then pops into a void - a real dead end, not a
// recoverable state (matches "force closed the app, reopened" being
// the only way out). canPop() first, falling back to a fresh
// HomeScreen if there's nothing to pop to - which will show the real
// home screen once setup succeeded (repos is no longer empty) instead
// of bouncing back into this screen.
// 2026-08-30: real device feedback - "the @ sign is the only thing
// that's showing, user@address wasn't showing." Every one of these 5
// call sites (here and pairing_screen.dart) built the label as a bare
// '$user@$ip' interpolation - with both empty (before Settings has been
// configured, or before the async load finishes on first render), that
// renders as a lone '@' with nothing around it. Shared here (public, so
// pairing_screen.dart's own copy of this same label uses the identical
// fallback) rather than fixed once and left inconsistent elsewhere.
String desktopUserAtIp(String user, String ip) {
  if (user.trim().isEmpty && ip.trim().isEmpty) return '(not set up yet)';
  return '$user@$ip';
}

// 2026-09-05: real device bug, root-caused live - a fully successful
// FIRST-TIME pairing silently dropped back to the Welcome screen with
// zero error, indistinguishable from setup never having run. Root
// cause: WelcomeHeroScreen._choose() reaches this whole linking flow
// via Navigator.push (not pushReplacement), so WelcomeHeroScreen stays
// on the stack underneath every screen in this flow. canPop(context)
// was therefore true, and pop() correctly popped back to... the
// Welcome screen still sitting there - not to HomeScreen at all. The
// save itself (see _CompleteView._saveRepository) always succeeded;
// this was a pure navigation-target bug, not a data or timing bug.
// Always clearing the whole stack down to a fresh HomeScreen is
// correct regardless of which screen this flow was originally reached
// from (a first-time Welcome pairing, or "Add another vault" from an
// existing HomeScreen) - either way, HomeScreen is exactly where a
// user who just finished linking should land.
void _leaveSetup(BuildContext context) {
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(
        builder: (_) =>
            const AutoSyncOnResume(child: HomeScreen())),
    (route) => false,
  );
}

// 2026-09-01: real feedback - "SSH enabling needs basic simple steps
// for users to setup." Was only in docs/desktop-setup.md - real steps,
// moved in-app so someone hitting connectionRefused actually sees them.
// Two platforms, two different one-time steps, no command in common -
// simple copyable command boxes per platform rather than forcing this
// into the single-command _showHelp pattern settings_screen.dart uses.
void _showSshHelp(BuildContext context) {
  void copy(BuildContext ctx, String command) {
    Clipboard.setData(ClipboardData(text: command));
    // 2026-09-04: real feedback, live - "the tick and Copied text is
    // too small" (same fix on the website's own copy buttons).
    ScaffoldMessenger.of(ctx).showTopBar(
      SnackBar(
        backgroundColor: kSurface,
        content: Text('✓ Command copied',
            style: TextStyle(
                color: kGreen, fontSize: 16, fontWeight: FontWeight.w800)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget commandBox(BuildContext ctx, String command) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(left: 10, top: 4, bottom: 4),
      decoration: BoxDecoration(color: kVoid, border: Border.all(color: kBorder)),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SelectableText(command,
                  maxLines: 1,
                  style: TextStyle(color: kGreen, fontFamily: 'monospace', fontSize: 13)),
            ),
          ),
          IconButton(
            icon: Icon(Icons.copy, color: kTextMid, size: 18),
            tooltip: 'Copy command',
            onPressed: () => copy(ctx, command),
          ),
        ],
      ),
    );
  }

  showDialog(
    context: context,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: kSurface,
      title: Text('Turning on SSH', style: TextStyle(color: kStar, fontSize: 16)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'This is a one-time step on the desktop, before it can be '
              'reached at all - it can\'t be done remotely from the phone.',
              style: TextStyle(color: kTextMid, fontSize: 13),
            ),
            const SizedBox(height: 12),
            // 2026-09-03: real gap found - "where does the user know to
            // download and run the desktop file in the install?" This
            // dialog (reached after a failed pairing attempt) was the
            // only in-app place a user hitting SSH-off would land, and
            // it only ever offered the manual per-platform SSH commands
            // below - never mentioned the desktop setup file
            // (kworld.space/localsync) that does SSH AND git AND the
            // bare repo AND auto-discovery in one run. A first-time
            // user with a genuinely fresh desktop would hit this dialog
            // and still not know the easier path exists.
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: kVoid,
                  border: Border.all(color: kGreen.withValues(alpha: 0.4))),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(
                      text: 'Easier: the ',
                      style: TextStyle(color: kTextMid, fontSize: 13)),
                  TextSpan(
                      text: 'LocalSync desktop setup file',
                      style: TextStyle(
                          color: kGreen, fontWeight: FontWeight.w600, fontSize: 13)),
                  TextSpan(
                      text: ' (kworld.space/localsync) turns on SSH, '
                          'installs git, and creates the sync folder all '
                          'in one run. The steps below are the manual '
                          'fallback, only SSH.',
                      style: TextStyle(color: kTextMid, fontSize: 13)),
                ]),
              ),
            ),
            const SizedBox(height: 16),
            Text('LINUX', style: TextStyle(color: kGreen, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
            const SizedBox(height: 6),
            commandBox(dialogCtx, 'sudo apt install -y openssh-server && sudo systemctl enable --now ssh'),
            const SizedBox(height: 16),
            Text('MAC', style: TextStyle(color: kGreen, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.5)),
            const SizedBox(height: 6),
            Text(
              'System Settings -> General -> Sharing -> turn on Remote Login.',
              style: TextStyle(color: kTextMid, fontSize: 13),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx),
          child: Text('Got it', style: TextStyle(color: kGreen)),
        ),
      ],
    ),
  );
}

class LinkingScreen extends StatelessWidget {
  const LinkingScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        // 2026-08-27: mode-aware - a Tier 0 choice from SyncChoiceScreen
        // shouldn't still land on "PKM VAULT SETUP", the exact framing
        // that choice exists to avoid seeing at all.
        title: Consumer<LinkingController>(
          builder: (_, ctrl, __) => Text(
            ctrl.preferredMode == SyncMode.genericFolder
                ? 'FILE SYNC SETUP'
                : '${kGenericAppLabel.toUpperCase()} ${kContainerName.toUpperCase()} SETUP',
          ),
        ),
        leading: Consumer<LinkingController>(
          builder: (_, ctrl, __) {
            // Prevent back-nav while machine is running between park points
            final canLeave = !ctrl.isRunning ||
                ctrl.currentInstruction != null ||
                ctrl.step == LinkingStep.complete ||
                ctrl.step == LinkingStep.failed;
            return IconButton(
              icon: const Icon(Icons.close),
              onPressed: canLeave ? () => _leaveSetup(context) : null,
            );
          },
        ),
        // 2026-08-30: real device incident - "somehow tapped section 2
        // for password... couldn't access settings without reinstalling
        // the app." This screen's ONLY path to Settings used to be the
        // one-shot SnackBar shown once when Stage 1's drag settles - miss
        // it (mis-tap, or it times out) and there was no way back short
        // of leaving setup entirely, which for a first-time user with no
        // repos yet bounces straight back into this same screen
        // (home_screen.dart's empty-repos auto-redirect, see _leaveSetup's
        // own comment above). A permanent action here means Settings is
        // always reachable regardless of what happened with the SnackBar.
        // 2026-10-13: user - "remove the Settings icon from the top right of the
        // install page. Then all must swipe the key to the laptop, following the
        // intended path to setup, simple." The drag itself opens Settings
        // (neededForPairing, below), so it is still reached - just one way in.
      ),
      body: Consumer<LinkingController>(
        builder: (_, ctrl, __) {
          return Column(
            children: [
              _ProgressBar(
                progress: ctrl.progress,
                // 2026-08-14: real device confirmed the freeze wasn't
                // in cloning at all - it was the ~30s between tapping
                // Open in the native picker and pickVaultFolder()'s
                // await actually returning, still on pickingVaultFolder
                // (fixed 55%) the whole time. ctrl.pickingFolder covers
                // exactly that gap.
                indeterminate: ctrl.step == LinkingStep.cloning ||
                    ctrl.step == LinkingStep.verifySync ||
                    ctrl.pickingFolder,
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 350),
                  child: switch (ctrl.step) {
                    LinkingStep.idle => _IdleView(ctrl: ctrl),
                    LinkingStep.complete => _CompleteView(ctrl: ctrl),
                    LinkingStep.failed => _FailedView(ctrl: ctrl),
                    LinkingStep.confirmingLink => _ConfirmLinkView(ctrl: ctrl),
                    _ when ctrl.currentInstruction != null =>
                      _ParkedView(ctrl: ctrl),
                    _ => _RunningView(ctrl: ctrl),
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ── Progress bar ───────────────────────────────────────────────────────────────

class _ProgressBar extends StatelessWidget {
  final double progress;
  // 2026-08-14: real device feedback - the bar jumps to a fixed value
  // the instant cloning starts, then sits dead still for the ~30s a
  // real git pull takes (no incremental progress data from git2dart
  // wired up), reading as "the app is frozen" rather than "working".
  // An indeterminate (continuously animated) bar during the two
  // unbounded-duration steps is the standard, honest signal for
  // "actively working, duration unknown" instead of faking a fixed
  // percentage the app can't actually measure.
  final bool indeterminate;
  const _ProgressBar({required this.progress, this.indeterminate = false});

  @override
  Widget build(BuildContext context) {
    if (indeterminate) {
      return LinearProgressIndicator(
        minHeight: 2,
        backgroundColor: kBorder,
        valueColor: AlwaysStoppedAnimation<Color>(kGreen),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: progress),
      duration: const Duration(milliseconds: 600),
      curve: Curves.easeInOut,
      builder: (_, v, __) => LinearProgressIndicator(
        value: v,
        minHeight: 2,
        backgroundColor: kBorder,
        valueColor: AlwaysStoppedAnimation<Color>(kGreen),
      ),
    );
  }
}

// ── Idle ───────────────────────────────────────────────────────────────────────

class _IdleView extends StatefulWidget {
  final LinkingController ctrl;
  const _IdleView({required this.ctrl});

  @override
  State<_IdleView> createState() => _IdleViewState();
}

class _IdleViewState extends State<_IdleView>
    with SingleTickerProviderStateMixin {
  // 2026-08-10: drag-to-connect, added alongside the COPY VAULT TO THIS
  // PHONE button. 2026-08-11: button removed per explicit user
  // direction ("just keep the drag drop theme") - drag is now the only
  // trigger, so a continuous pulse + hint text were added on the
  // draggable icon so the gesture is still discoverable without it.
  bool _dragHover = false;
  late final AnimationController _pulseCtrl;

  // 2026-08-23: real feedback, live - "why not have on the same
  // swipe/drag setup vault... enter password there too... then swipe
  // laptop to files?" First-time pairing (checkingPairing, guaranteed
  // to fail on any fresh install per the storyboard reviewed earlier)
  // is now collected and completed on this same screen, not a separate
  // PAIR WITH DESKTOP screen. Real PairingController instance is local
  // to this screen (real re-pairing via the kebab menu still uses the
  // standalone PairingScreen, untouched - this is additive, not a
  // replacement of that).
  final _passwordCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  final _shredKey1 = GlobalKey<ShreddingPasswordFieldState>();
  final _shredKey2 = GlobalKey<ShreddingPasswordFieldState>();
  // 2026-09-09, round 18: real feedback, live - "Password do not match
  // was showing about the top half of the text, but need to show all
  // of the text." The "Passwords match/should match" row sits BELOW
  // field 2 (AnimatedSwitcher, matchEmpty/matchRow) and was never
  // accounted for in _scrollBothFieldsVisible's target at all - only
  // field 2's own bottom was measured. Keyed on the AnimatedSwitcher
  // itself so its CURRENT child's real rendered bottom (zero-height
  // while empty, real height once typing starts in field 2) can be
  // measured directly, same RenderBox approach already proven accurate
  // elsewhere in this flow.
  final _matchRowKey = GlobalKey();
  bool _matchRowRevealed = false;
  // 2026-09-09: real feedback, live - "step 3 to drag the left object
  // to the right is hidden behind the Apple keyboard and needs to drag
  // the screen up. The user may not be aware of work to do." Keyed so
  // _revealStage3IfUnlocked (called from build()) can scroll it into
  // view the moment it unlocks - Scrollable.ensureVisible scrolls the
  // EXISTING SingleChildScrollView Stage 2/3 already lives in (see
  // that container's own 2026-08-25 "never an ancestor of the drag
  // canvas" history), it doesn't add a new one, so this can't
  // reintroduce that gesture-arena bug.
  //
  // 2026-09-09, round 2: real feedback, live - "same after password
  // field2" (no change). Round 1 keyed the section HEADING text, not
  // the actual draggable row - ensureVisible only scrolls the minimum
  // distance to reveal whatever it's keyed to, so it was satisfied the
  // instant that small label peeked on-screen, with zero guarantee the
  // drag glyphs underneath it (what the user actually needs to touch)
  // cleared the keyboard. Now keyed directly on the drag row itself,
  // down in the Padding/Row that holds the Draggable+DragTarget.
  final _stage3Key = GlobalKey();
  bool _stage3Revealed = false;
  // 2026-08-28: real feedback, live - cursor should be ready to type the
  // moment Stage 2 unlocks, not require an extra manual tap. See
  // ShreddingPasswordField's own comment for why this has to be a
  // caller-controlled FocusNode rather than autofocus.
  final _passwordFocusNode = FocusNode();
  // 2026-08-28: real feedback, live - "field1 stars should disappear
  // [only] when password field1 is complete... and user activates
  // password field2." A text-only condition (isEmpty/isNotEmpty) turns
  // field 1's sparkle off the instant the FIRST character lands, well
  // before the user is actually done with it - both fields ended up
  // sparkling at once mid-typing, read as "field 1 never stopped."
  // Real signal for "done with field 1" is field 2 gaining focus, not
  // field 1 merely being non-empty - tracked here, sticky once true
  // (moving focus back to field 1 later shouldn't re-earn the sparkle).
  final _confirmFocusNode = FocusNode();
  bool _field1Done = false;
  // 2026-08-29: real feedback, live - "perhaps a security sign users can
  // tap on to see the password warning info... this is first time users
  // so flow must be frictionless." Replaces the always-visible caption
  // above field 1 (which showed unconditionally, then had to disappear
  // again once typing started) - now nothing shows at all until tapped,
  // zero reading required to just get through Stage 2.
  bool _showPasswordInfo = false;
  // 2026-09-18: real bug, live - "DESKTOP PASSWORD shield doesn't show
  // security features." Tracks the empty->non-empty transition for the
  // listener below, so the panel's own auto-collapse-once-typing-starts
  // behavior fires exactly once per transition, not on every keystroke
  // thereafter - see the listener's own comment for the full story.
  bool _wasPasswordEmpty = true;
  late final PairingController _pairingCtrl;
  bool _pairing = false;
  StepFailure? _pairingFailure;
  // 2026-08-25: _pairAttempts tried, reverted ("just use this same
  // solution"), then re-added with real different wording per attempt:
  // 1st wrong password - "Re-enter your desktop password - used once,
  // never stored." 2nd+ - "Re-enter your desktop password with care and
  // use the eye to read it" (a genuinely different, more specific
  // suggestion - check what you typed via the field's own reveal
  // toggle, not just retry blind). Scoped to connectionRefused only
  // (see the DiagCard call site below) - other error types keep
  // showing their own resolution text unconditionally, unaffected.
  int _pairAttempts = 0;

  bool _typeOnce = false; // 2026-12-04 owner: MatchEasy type once, then copy (type_once_switch.dart)
  bool get _passwordsMatch =>
      _passwordCtrl.text.isNotEmpty && _passwordCtrl.text == _confirmCtrl.text;

  // 2026-08-23: real feedback, live - "the user dragging the phonekey
  // to laptop lock is unnecessary, but it's a trust and value add for
  // the user to do it, thinking it's real perhaps. This explains the
  // pairing." Purely ceremonial - no backend call happens here, it
  // just unlocks stage 2. The real pairing work (installing the key)
  // still happens later, in _pairThenLink(), using the password.
  //
  // 2026-08-24: real feedback, live (round 4) - "Dragging the phonekey
  // into the laptoplock is impossible to position exactly... Stop
  // reinventing the wheel, just use the existing code for the pairing
  // page." Round 3's hand-rolled distance-to-target drag (own success
  // radius, own clamp bounds) was a second, subtly-different
  // reimplementation of exactly what KeyPairingTrigger already does,
  // and landed with a tighter/harder-to-hit radius in practice -
  // "unable to proceed to test password" confirms it was genuinely too
  // strict, not just a perception issue. All of round 3's custom
  // drag/snap state and methods are gone; the build() below now uses
  // KeyPairingTrigger directly, the same widget PairingScreen and this
  // file's own diagnostics-retry flow already use successfully.
  bool _paired = false;
  // 2026-08-29: real feedback, live - "is the git install consent in the
  // best position in the workflow?" It used to be resolved here (Stage
  // 1 -> 2 boundary), asked unconditionally on every attempt before the
  // app had any idea whether the desktop even needed git. Moved into
  // pairWithPassword itself (pairing_controller.dart) instead, which now
  // checks `command -v git` live over the real SSH session and only
  // calls back out to showGitInstallConsent (see _pairThenLink below)
  // when git is actually missing - no more upfront field, no more
  // dialog on desktops that already have git.
  // 2026-08-28: real feedback, live - a "check Settings first" banner
  // lived on SyncChoiceScreen for one day, reverted same day ("this is
  // the welcome page, it needs warm fuzzy feelings, not technical mumbo
  // jumbo"). The underlying need was real - moved here instead, Stage
  // 1's own technical-setup context, where a Settings reminder actually
  // belongs.
  bool _needsSettings = false;

  @override
  void initState() {
    super.initState();
    loadTypeOnce().then((v) { if (mounted) setState(() => _typeOnce = v); });
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
    _pairingCtrl = PairingController(
      desktopUser: widget.ctrl.desktopUser,
      desktopIp: widget.ctrl.desktopIp,
    )..onDesktopIpChanged = _saveFoundDesktopIp;
    // 2026-09-18: real bug, live - "DESKTOP PASSWORD shield doesn't show
    // security features." The panel's own display condition used to be
    // `_showPasswordInfo && _passwordCtrl.text.isEmpty` directly - meant
    // as a one-time "auto-collapse once typing starts," it actually kept
    // the shield permanently non-functional for the rest of Stage 2 the
    // moment any text existed, since isEmpty stays false forever after.
    // The auto-collapse now lives here instead, firing only on the
    // specific empty->non-empty transition (guarded by _wasPasswordEmpty)
    // - the panel's own display condition (below, in build()) just reads
    // _showPasswordInfo directly, so tapping the shield again after
    // typing has started actually works.
    _passwordCtrl.addListener(() {
      if (_showPasswordInfo &&
          _wasPasswordEmpty &&
          _passwordCtrl.text.isNotEmpty) {
        _showPasswordInfo = false;
      }
      _wasPasswordEmpty = _passwordCtrl.text.isEmpty;
      setState(() {});
    });
    _confirmCtrl.addListener(() => setState(() {}));
    // 2026-09-09, rounds 2-9: several explicit-scroll attempts triggered
    // off _confirmFocusNode (field 2's own FocusNode) gaining focus -
    // each either did nothing or actively made positioning worse (round
    // 7/8's on-screen diagnostics: field 2 already inside Flutter's own
    // calculated visible range, so extra explicit scrolling only ever
    // pushed it around unnecessarily; separately, Flutter's "visible"
    // accounting doesn't include iOS's Password AutoFill/QuickType
    // suggestion bar for secure fields, which is the real reason
    // "visible by Flutter's math" didn't mean "actually uncovered").
    //
    // 2026-09-09, round 10: real feedback, live - "there is no next on
    // the keyboard." _confirmFocusNode only gains focus via field 1's
    // onSubmitted calling requestFocus() (needs a Next button) or the
    // user tapping field 2 directly once it's already visible - neither
    // is a reliable trigger for "make field 2 visible in the first
    // place." Real fix moved to _passwordFocusNode (field 1's own node,
    // see its listener below): proactively scroll field 2 into view the
    // moment field 1 gets focus and the keyboard first opens, before any
    // field-2-specific event is needed at all.
    //
    // 2026-09-09, round 11: real feedback, live - round 10 worked for
    // the direct _onKeyPairingSettled path, but "X'ed out, went back,
    // 2nd setup had password1 showing but had to scroll up to see
    // password2" - _skipStage1IfAlreadyPaired (the already-paired-on-
    // relaunch path) sets _paired=true and unlocks Stage 2 WITHOUT ever
    // calling _passwordFocusNode.requestFocus() itself, so a user who
    // reaches field 1 via that path only gets there by tapping it
    // themselves - a path this listener never covered. Also: "when I
    // tapped on password2, scrolling moved, which is unnecessary" - the
    // field-2-focus scroll below was firing AGAIN even when field 2 was
    // already correctly positioned by the proactive scroll. Both fixed
    // the same way: moved the trigger onto _passwordFocusNode's own
    // FocusNode listener (fires on ANY path to field 1 gaining focus -
    // programmatic OR a manual tap, covering every call site
    // uniformly), and removed the field-2-focus-triggered scroll
    // entirely now that the proactive one covers it without the
    // redundant re-scroll on tap.
    // 2026-09-09, round 13: real feedback, live - "screen jumped to
    // password1 top 25% hidden under top banner PKM VAULT SETUP."
    // Targeting only field 2's key pulled field 2 to 40px from the top,
    // but field 1 sits ABOVE field 2 - that pushed field 1's own top
    // edge up past the scrollable viewport's top, under the app bar.
    // Targeting only field 1 instead fixed that but then, round 14,
    // "password1 only appeared above the keyboard, so I had to scroll
    // to password2" - anchoring either field alone can't reliably keep
    // BOTH in view. _scrollBothFieldsVisible measures both fields'
    // real positions and solves for one offset satisfying both at
    // once - see its own comment for the exact math.
    // 2026-09-09, round 16: real feedback, live - the round 15
    // diagnostic showed a provably correct computation (delta=376,
    // new=519, well inside max=569 - hand-traced and matches the
    // formula exactly) that still didn't produce the right result on
    // screen. If the math is right but the outcome is wrong, something
    // else must be moving the scroll position AFTER this runs -
    // Flutter's own built-in "scroll the newly-focused field into
    // view" behavior is the likely candidate, since field 1 gaining
    // focus is also what triggers the keyboard's own opening animation,
    // and that native behavior may fire on ITS OWN schedule, later than
    // this listener's fixed 400ms delay, overriding this position with
    // its own (field-1-only, doesn't know field 2 exists) target.
    // Re-applies the same computation a second time, later, so this
    // fix - not Flutter's own single-field behavior - has the last
    // word. Idempotent if nothing moved (recomputes ~0 delta).
    _passwordFocusNode.addListener(() {
      if (!_passwordFocusNode.hasFocus) return;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await Future.delayed(const Duration(milliseconds: 400));
        if (!mounted) return;
        await _scrollBothFieldsVisible();
        if (!mounted) return;
        await Future.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        await _scrollBothFieldsVisible();
      });
    });
    _confirmFocusNode.addListener(() {
      if (_confirmFocusNode.hasFocus && !_field1Done) {
        setState(() => _field1Done = true);
      }
    });
    _skipStage1IfAlreadyPaired();
    _checkSettings();
  }

  // 2026-09-09, round 9/10: anchoring a single field near the top of
  // the visible viewport (not centered/bottom-aligned, and not via
  // Scrollable.ensureVisible's alignment parameter - round 7 measured
  // alignment:1.0 producing a LOWER offset than alignment:0.5,
  // backwards from what it should ever do, so that API's semantics
  // aren't trusted here).
  //
  // 2026-09-09, round 13: real feedback, live - anchoring field 2
  // (round 10) sometimes pushed field 1's own top under the app bar;
  // switching to anchor field 1 instead (round 13) fixed that but then
  // "password1 only appeared above the Apple keyboard, so I had to
  // scroll to password2" - a single fixed margin on ONE field can't
  // reliably keep BOTH fields in view at once.
  //
  // 2026-09-09, round 17: real feedback, live, confirmed via the round
  // 15/16 diagnostics that this DOES reach the computed target
  // correctly - "scrolls password1 and password2 to the top" - but
  // that target itself over-corrected: "I just need password2 to be
  // above the Apple keyboard," not both fields dragged all the way up.
  // Flipped the priority: compute the MINIMAL scroll that brings field
  // 2's bottom to just inside the visible bottom (the actual ask),
  // only pulling further if that alone would still clip field 1's top
  // above the visible top (round 13's regression) - which two short
  // adjacent fields inside a real ~445px viewport essentially never
  // triggers, so in practice this is a much smaller, gentler nudge
  // than round 13-16's "pin field 1 near the top" approach.
  // 2026-09-09, round 18: real feedback, live - "Password do not match
  // was showing about the top half of the text, but need to show all
  // of the text." The match-status row doesn't exist (zero height)
  // until field 2 has any text at all, so the proactive scroll (fired
  // once, when field 1 first gets focus, well before field 2 has been
  // typed into) can never account for it. Called from build() every
  // frame (cheap - _matchRowRevealed latches true) so it catches the
  // exact moment _confirmCtrl.text first becomes non-empty. Waits past
  // the match row's own 220ms fade-in (see the AnimatedSwitcher above)
  // before re-measuring, so it reads the row's real settled height, not
  // a mid-fade one.
  void _rescrollWhenMatchRowAppears() {
    if (_matchRowRevealed || _confirmCtrl.text.isEmpty) return;
    _matchRowRevealed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await Future.delayed(const Duration(milliseconds: 260));
      if (!mounted) return;
      await _scrollBothFieldsVisible();
    });
  }

  Future<void> _scrollBothFieldsVisible() async {
    if (!mounted) return;
    final ctx1 = _shredKey1.currentContext;
    final ctx2 = _shredKey2.currentContext;
    final scrollable = ctx1 == null ? null : Scrollable.maybeOf(ctx1);
    if (ctx1 == null || ctx2 == null || scrollable == null) return;
    final box1 = ctx1.findRenderObject() as RenderBox?;
    final box2 = ctx2.findRenderObject() as RenderBox?;
    final scrollBox = scrollable.context.findRenderObject() as RenderBox?;
    if (box1 == null ||
        !box1.attached ||
        box2 == null ||
        !box2.attached ||
        scrollBox == null ||
        !scrollBox.attached) {
      return;
    }
    final t1Top = box1.localToGlobal(Offset.zero).dy;
    final t2Top = box2.localToGlobal(Offset.zero).dy;
    var bottomOfContent = t2Top + box2.size.height;
    // 2026-09-09, round 18: real feedback, live - "Password do not
    // match was showing about the top half of the text, but need to
    // show all of the text." The match-status row (only present once
    // field 2 has text) sits below field 2 - if it's currently
    // rendering, its own bottom (not field 2's) is the real bottom of
    // the content that needs to clear the keyboard.
    final matchCtx = _matchRowKey.currentContext;
    final matchBox = matchCtx?.findRenderObject() as RenderBox?;
    if (matchBox != null && matchBox.attached && matchBox.size.height > 0) {
      final matchBottom = matchBox.localToGlobal(Offset.zero).dy + matchBox.size.height;
      if (matchBottom > bottomOfContent) bottomOfContent = matchBottom;
    }
    final visibleTop = scrollBox.localToGlobal(Offset.zero).dy;
    final visibleBottom = visibleTop + scrollable.position.viewportDimension;

    const margin = 16.0;
    // Minimal scroll to bring the real bottom of content just inside
    // the visible bottom - the real ask. Never negative (don't scroll
    // backward if it already fits).
    var delta = bottomOfContent - (visibleBottom - margin);
    if (delta < 0) delta = 0;
    // Only extend further if that alone would clip field 1's top above
    // the visible top - the one thing round 13's fix must not regress.
    final resultingT1Top = t1Top - delta;
    if (resultingT1Top < visibleTop + margin) {
      delta -= (visibleTop + margin) - resultingT1Top;
      if (delta < 0) delta = 0;
    }
    if (delta == 0) return;
    final newOffset = (scrollable.position.pixels + delta)
        .clamp(0.0, scrollable.position.maxScrollExtent);
    await scrollable.position.animateTo(newOffset,
        duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  // 2026-09-09: real feedback, live - step 3's drag canvas unlocking
  // behind an open keyboard, with nothing telling the user to scroll
  // for it. Called from build() every frame (cheap - just an if check
  // once _stage3Revealed flips true) rather than from a dedicated
  // listener, since the real unlock condition depends on BOTH _paired
  // (set via setState in two different places above) AND
  // _passwordsMatch (recomputed from _passwordCtrl/_confirmCtrl's own
  // listeners) - whichever happens last is what actually unlocks it,
  // and build() is the one place both are already known to be current.
  // The scroll itself waits a frame (addPostFrameCallback) since
  // _stage3Key's context isn't attached to a render object until this
  // build finishes.
  // 2026-09-09, round 11: real feedback, live - "when I completed
  // password2, the screen scrolled too high to step3." Tried gating
  // this on field 2 losing focus instead of text matching alone -
  // explicit real-feedback pushback, same day: "passwords matching is
  // a good trigger for password2, keep that." Reverted the gating back
  // to _passwordsMatch alone; the "too high" complaint was about the
  // scroll DISTANCE/position, not about which signal triggers it -
  // don't conflate the two again.
  // 2026-11-13 owner: typing field 2 passes through an exact match on the way to a typo (the password, then one extra
  // "e"), and the screen had already scrolled down to the next step. The scroll now waits for the match to hold
  // for 1.2 s; any change in between cancels it, so a typo with a match error never scrolls.
  // 2026-11-14 owner: 1.2 s "too slow, can this be reduced to 1000ms?" and flowing dots while it waits.
  Timer? _stage3Hold;
  void _revealStage3IfUnlocked() {
    if (_stage3Revealed) return;
    if (!(_paired && _passwordsMatch)) {
      _stage3Hold?.cancel();
      _stage3Hold = null;
      return;
    }
    if (_stage3Hold != null) return;
    final held = _confirmCtrl.text;
    _stage3Hold = Timer(const Duration(milliseconds: 1000), () {
      _stage3Hold = null;
      if (!mounted || _stage3Revealed) return;
      if (_confirmCtrl.text == held && _paired && _passwordsMatch) {
        _doRevealStage3();
      }
    });
  }

  void _doRevealStage3() {
    // setState: the "Passwords match" dots stop once the next step shows
    setState(() => _stage3Revealed = true);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // 2026-09-09, round 11: this used to poll
      // MediaQuery.viewInsets.bottom waiting for it to hit 0 (keyboard
      // fully closed) before measuring - round 6 found viewInsets.bottom
      // reads 0 CONSTANTLY inside this Scaffold's body regardless of
      // real keyboard state (Scaffold's own resizeToAvoidBottomInset
      // zeroes it for body descendants), so that loop's condition was
      // false on its very first check every time - this never actually
      // waited at all, contrary to its own original comment. Replaced
      // with a fixed delay to cover the keyboard-close animation
      // instead of polling a signal that doesn't work here.
      await Future.delayed(const Duration(milliseconds: 350));
      if (!mounted) return;
      final ctx = _stage3Key.currentContext;
      if (ctx == null) return;
      // 2026-09-09, round 2: alignment 0.5 (center), not the default
      // 0.0 - default only scrolls the minimum distance to the nearest
      // edge, which can leave the bottom of this row (the actual
      // DragTarget) flush against the viewport's bottom edge with no
      // margin. Centering leaves real room on both sides.
      Scrollable.ensureVisible(ctx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut);
    });
  }

  Future<void> _checkSettings() async {
    final db = DatabaseService();
    final user = await db.getDesktopUser();
    final ip = await db.getDesktopIp();
    final path = await db.getBareRepoPath();
    if (!mounted) return;
    setState(() {
      // 2026-08-30: real bug found reviewing 08-29's own reminder fix -
      // this was `&&`, so the reminder only fired if user, ip, AND path
      // were ALL empty. Fill in just one (a normal partial-setup state)
      // and the whole reactive nudge silently never showed, even though
      // pairing would still fail. Any one missing means settings are
      // incomplete - `||` is correct.
      _needsSettings = (user == null || user.trim().isEmpty) ||
          (ip == null || ip.trim().isEmpty) ||
          (path == null || path.trim().isEmpty);
    });
  }

  // 2026-08-28: real feedback, live - a returning user (Tier 0 buying
  // the Obsidian unlock, or "add another vault" from the kebab menu)
  // already has a working keypair from an earlier pairing - re-dragging
  // the key into the lock and retyping the desktop password was pure
  // repetition, not a real precondition. Same local keypair-file check
  // _checkPairing/_checkPairingGeneric already gate on, just run early
  // enough to skip Stage 1's gesture entirely instead of requiring it
  // and then re-verifying the same thing a moment later. Mirrors
  // _pairThenLink's own tail exactly (same mode branch, same start
  // calls) - just reached without the drag+password round trip.
  Future<void> _skipStage1IfAlreadyPaired() async {
    final already = await widget.ctrl.hasExistingKeypair();
    if (!mounted || !already) return;
    // 2026-08-28: real feedback, live - "I need informed users." This
    // skip is safe (no SSH/sudo runs on this path - startLinking() /
    // startLinkingGenericFolder() go straight through the existing
    // keypair, never touching PairingController), but it looked like
    // random skipping with zero explanation, including the consent
    // screen never showing up - confusing, even though nothing risky
    // happened. A brief note instead of silence.
    ScaffoldMessenger.of(context).showTopBar(
      SnackBar(
        content: Text('Already paired with this desktop - skipping ahead',
            style: TextStyle(color: kVoid, fontWeight: FontWeight.w600)),
        backgroundColor: kGreen,
        duration: const Duration(seconds: 3),
      ),
    );
    setState(() => _paired = true);
    if (widget.ctrl.preferredMode == SyncMode.genericFolder) {
      widget.ctrl.startLinkingGenericFolder();
    } else {
      widget.ctrl.startLinking();
    }
  }

  // 2026-08-29: real feedback, live - the git-install consent no longer
  // gates this unlock at all (see pairWithPassword/_pairThenLink below) -
  // Stage 1's drag is purely ceremonial (pairing_controller.dart's own
  // comment on that still applies) and now just unlocks Stage 2
  // directly, no dialog in between.
  //
  // 2026-08-29, follow-up: real feedback, live - "most people will be a
  // 1st time [user] and this is a major friction." The permanent amber
  // _SettingsReminder banner that used to sit above "1. PAIR YOUR
  // DEVICE" (visible before the user has done anything at all) is gone -
  // moved here instead, so it only appears right when Stage 1 actually
  // completes and Settings turn out to still be empty, not as upfront
  // clutter. Deliberately non-blocking (Stage 2 still unlocks either
  // way) rather than a hard stop - pairing_controller.dart's own
  // desktopNotConfigured error is still the real backstop if this gets
  // ignored and the user pairs anyway.
  Future<void> _onKeyPairingSettled() async {
    if (!mounted) return;
    await _checkSettings();
    if (!mounted) return;
    setState(() => _paired = true);
    // 2026-08-28: real feedback, live - "Step 2 activates but then I
    // have to tap the field, why doesn't the cursor activate ready to
    // type?" Scheduled for after this frame, not called inline here -
    // the password field is still behind IgnorePointer(ignoring: true)
    // until the setState above actually rebuilds, and requesting focus
    // before that rebuild lands would be racing it.
    // 2026-09-09, round 11: the proactive field-2 scroll used to be
    // called explicitly right here - moved onto _passwordFocusNode's
    // own listener instead (see initState) so EVERY path to field 1
    // gaining focus triggers it uniformly, not just this one call site
    // (_skipStage1IfAlreadyPaired's already-paired path never called
    // this, which was a real gap - see that listener's own comment).
    // requestFocus() below still fires that listener the same as
    // before.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _passwordFocusNode.requestFocus());
    if (_needsSettings) {
      // 2026-08-30: real device incident - a SnackBar the user had to
      // spot and tap got mis-tapped instead (landed on Stage 2's
      // password field), pairing then failed with settings still empty.
      // "Why have the user tap SETTINGS, rather than taking the user to
      // settings?" - direct question, direct answer: there's no real
      // reason to. Settings already auto-returns here once all 3 fields
      // are saved (settings_screen.dart's own save handler, built
      // 2026-08-28) - going straight there removes the missable-tap step
      // entirely instead of just making the tap target harder to miss.
      Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => const SettingsScreen(neededForPairing: true)));
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _passwordCtrl.dispose();
    _stage3Hold?.cancel();
    _confirmCtrl.dispose();
    _passwordFocusNode.dispose();
    _confirmFocusNode.dispose();
    _pairingCtrl.dispose();
    super.dispose();
  }

  // Pairs first (installs this device's key using the typed password),
  // then continues straight into vault linking on success - one drag,
  // two real actions, no intermediate screen. On failure, shows the
  // error inline on this same screen instead of navigating away.
  // 2026-09-29: pairing found the desktop on another address - keep it
  // for linking and every later sync, no Settings visit needed.
  void _saveFoundDesktopIp(String ip) {
    widget.ctrl.updateDesktopIp(ip);
    unawaited(DatabaseService().setDesktopIp(ip));
  }

  Future<void> _pairThenLink() async {
    setState(() {
      _pairing = true;
      _pairingFailure = null;
    });
    final password = _passwordCtrl.text;
    unawaited(_shredKey1.currentState?.shred());
    unawaited(_shredKey2.currentState?.shred());
    // 2026-08-28: real device bug, live - _pairingCtrl was built once in
    // initState() with whatever desktopUser/desktopIp LinkingController
    // had at that moment, usually both empty on a fresh install (Settings
    // hasn't been visited yet). Re-synced here, immediately before every
    // real attempt, so a Settings visit in between (the normal flow -
    // Stage 1's own reminder sends the user there) is actually picked up
    // instead of pairing against a stale, already-empty snapshot.
    _pairingCtrl.desktopUser = widget.ctrl.desktopUser;
    _pairingCtrl.desktopIp = widget.ctrl.desktopIp;
    // 2026-08-29: real feedback, live - "is the git install consent in
    // the best position?" No longer resolved upfront - pairWithPassword
    // checks live over the real SSH session and only calls this back
    // when the desktop actually turns out to be missing git, so the
    // dialog no longer appears at all on a desktop that already has it.
    await _pairingCtrl.pairWithPassword(password, onGitMissing: () async {
      if (!mounted) return null;
      return showGitInstallConsent(context);
    });
    if (!mounted) return;
    final result = _pairingCtrl.result;
    if (result == null) {
      // Cancelled the git-install decision mid-attempt - real choice,
      // not a nag. Stop the spinner and leave the user right back where
      // they were, same as declining used to leave Stage 2 locked.
      setState(() => _pairing = false);
      return;
    }
    if (result is StepFailure) {
      setState(() {
        _pairing = false;
        _pairingFailure = result;
        _pairAttempts++;
      });
      return;
    }
    setState(() => _pairing = false);
    // 2026-08-27: honors a choice made on the chooser screen before
    // this one, if there was one - the drag gesture itself is identical
    // either way (SSH pairing doesn't care about sync mode), only which
    // flow it lands on afterward changes. Null (no chooser seen, e.g.
    // "Vault - add another" from the kebab menu) keeps the original
    // default.
    if (widget.ctrl.preferredMode == SyncMode.genericFolder) {
      widget.ctrl.startLinkingGenericFolder();
    } else {
      widget.ctrl.startLinking();
    }
  }

  @override
  Widget build(BuildContext context) {
    _revealStage3IfUnlocked();
    _rescrollWhenMatchRowAppears();
    final ctrl = widget.ctrl;
    // 2026-08-11: "page 2 images are smaller than page 1, why?" - real
    // gap, not perception: page 1's icon size *is* the real content
    // width, but this formula computed glyphWidth (the container) and
    // then took 60% of it for the icon - an arbitrary shrink page 1
    // never applied. Rewritten to match page 1's approach exactly: size
    // the icon itself directly from the real screen width, then size
    // the glyph's box to just fit that icon (icon + its own 16px
    // padding/border) - label/caption wrap or ellipsis within it rather
    // than the icon being shrunk to fit a wider box.
    final screenWidth = MediaQuery.of(context).size.width;
    const rowPadding = 6.0;
    const arrowWidth = 26.0; // arrow's own icon, no horizontal padding
    const iconBoxOverhead = 16.0; // 6*2 padding + 2*2 border, per icon
    final glyphIcon =
        ((screenWidth - rowPadding * 2 - arrowWidth - iconBoxOverhead * 2) / 2)
            .clamp(70.0, 180.0);
    final glyphWidth = glyphIcon + iconBoxOverhead;
    // 2026-08-24, round 4: the exact key-bit-to-keyway sizing math that
    // used to live here (keyIconSize/keyTopOffset) was specific to the
    // hand-rolled Stage 1 drag rounds 1-3 built - no longer needed now
    // that Stage 1 uses KeyPairingTrigger directly (see below), which
    // owns its own icon sizing. Stage 3's vault-linking glyphs further
    // down don't use this math either (they're plain _DeviceGlyph calls
    // at glyphIcon size) - removed rather than left dead.
    // Arrow's own icon (26px) centred against the glyph's icon box
    // (iconSize + 6px padding + 2px border on each side), not the
    // glyph's full height (icon+label+caption) - a fixed 14px guess
    // here previously drifted out of alignment once sizes changed.
    final arrowTopOffset = ((glyphIcon + 16) - 26) / 2;

    // 2026-08-19: "magic stars only need to hint where a user is able
    // to action something... the user must action the desktop to swipe
    // right, therefore only have magic stars near the desktop" - the
    // 2026-08-18 whole-screen sparkle wrap hinted at the vault glyph,
    // arrow, and every line of body text too, none of which are
    // themselves draggable. Sparkles now scope to just the desktop
    // glyph (see the Draggable below), the one thing on this screen a
    // user actually acts on.
    // 2026-08-23: SingleChildScrollView added alongside the new password
    // fields below - two more text fields plus the keyboard genuinely
    // don't fit every screen size, same class of "keyboard covers the
    // content" bug this app has hit before on the standalone pairing
    // screen. This one shrink-wraps its own content height correctly
    // (no ContentAboveDragCanvas measuring involved here), so it
    // doesn't repeat that specific historical bug.
    // 2026-08-24, round 11: real feedback, live - "fix it," after round
    // 10's revert still didn't land ("no change" persisted through
    // rounds 6-9 despite each being a real, verified fix for the
    // specific symptom reported). Re-reading key_pairing_trigger.dart's
    // own 2026-08-16 history in round 10 surfaced the actual structural
    // cause rounds 6-9 were each patching around individually: its other
    // two working call sites (PairingScreen, this file's own
    // diagnostics-retry _FailedView further down) both give it a
    // genuinely bounded, non-scrolling, full-remaining-screen box via
    // ContentAboveDragCanvas - never a small fixed SizedBox inside a
    // SingleChildScrollView, which is what Stage 1 has always been
    // embedded in, every round, including round 10's revert.
    //
    // Fixed properly this round: while pairing hasn't happened yet
    // (!_paired), this view now returns ContentAboveDragCanvas directly
    // (same widget, same pattern _FailedView already uses successfully)
    // instead of the scrolling multi-stage Column - the welcome text
    // becomes the measured `content` above, KeyPairingTrigger becomes
    // the `canvas` below it, filling all real remaining screen space
    // exactly like it does at both its other call sites. This is a
    // structural fix, not another parameter tweak - no scroll ancestor
    // exists here at all anymore for the drag gesture to lose an arena
    // fight against.
    //
    // Once _paired flips true (via onSettled below), this method
    // returns the ORIGINAL scrolling Stage 2/3 content instead (further
    // down) - the welcome text and Stage 1's own header/canvas are
    // dropped from that branch since they're only relevant before
    // pairing, already shown once, in the ceremony view above.
    // 2026-08-25: real feedback, live - "2 and 3 are missing their
    // sections, they just show the headers... make another solution, it
    // worked before on previous code versions." Pre-round-11 showed
    // Steps 2/3's real content (fields, description text) dimmed
    // underneath Stage 1, all in one SingleChildScrollView - the exact
    // scroll-ancestor-around-the-drag-canvas combination round 11's
    // whole fix was about removing. The real risk isn't "more content
    // below the canvas" (that's just layout, checked locally below) -
    // it's specifically a Scrollable becoming an ANCESTOR of the drag
    // gesture. So: Stage 1 (content + bounded canvas) stays a sibling in
    // this outer, non-scrolling Column exactly as before; Stage 2/3's
    // real widgets (unchanged from the paired-only branch - same
    // IgnorePointer/AnimatedOpacity dimming they already had) move into
    // their OWN Expanded+SingleChildScrollView, a sibling of Stage 1,
    // never an ancestor of it. The canvas never gains a scroll ancestor;
    // Stage 2/3 keeps the scroll room its real TextFields need for the
    // keyboard. Verified via test/stage1_preview_test.dart (layout, no
    // overflow) and a simulated drag (tester.drag + onSettled firing)
    // before pushing - not just asserted safe by reasoning.
    //
    // 2026-08-25, follow-up - "it changes page to 2 and 3. I want the
    // user to simply flow down the same screen." Dropping stage1Widgets
    // entirely once _paired (round 11's original behavior, kept above)
    // is exactly what read as a page swap - Stage 1's content vanishing
    // the instant Steps 2/3 take over the full Expanded region. No
    // longer conditional: Stage 1 stays on screen permanently. The key
    // stays visually snapped in the lock once paired (resetAfterSettle:
    // false already does this), which reads as "step 1, done" rather
    // than empty space - Steps 2/3 just grow the page below it instead
    // of replacing it. The gesture layer becoming a no-op once _snapped
    // (key_pairing_trigger.dart's own _onStart guard) means leaving the
    // canvas mounted post-pairing doesn't let it be re-dragged.
    final stage1Widgets = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
                widget.ctrl.preferredMode == SyncMode.genericFolder
                    ? 'Bring your desktop files to this phone'
                    : 'Bring your desktop $kGenericAppLabel $kContainerName to this phone',
                style: TextStyle(
                    color: kStar, fontSize: 16, fontWeight: FontWeight.w600),
                textAlign: TextAlign.center),
            const SizedBox(height: 20),
            const SizedBox(
              width: 220,
              child: Column(
                children: [
                  _ScopeRow(label: 'Notes'),
                  _ScopeRow(label: 'Folders'),
                  _ScopeRow(label: 'Attachments'),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // 2026-08-25: real feedback, live - "about 5 shades of grey,
            // too much. Kiss so the user experiences only a few shades
            // and colours." This row was kTextDim/12px/21px icon while
            // the row below was kTextMid/13px/15px icon - three
            // different greys and two different sizes across six lines
            // of intro text. Both rows now match each other exactly
            // (kTextMid, 13px, 16px icon); kTextDim dropped from this
            // block entirely. Only kStar (the one heading) and kTextMid
            // (everything else) remain.
            // 2026-11-12 owner: the shield line links to kworld.space/security.
            InkWell(
              onTap: () => launchUrl(Uri.parse('https://kworld.space/security'),
                  mode: LaunchMode.externalApplication),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.shield_outlined, color: kGreen, size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                        'No other files on this phone are read or changed.',
                        style: TextStyle(
                            color: kTextMid,
                            fontSize: 13,
                            decoration: TextDecoration.underline)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.schedule_outlined, color: kTextMid, size: 16),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'This runs once. Larger vaults may take a few minutes.',
                    style:
                        TextStyle(color: kTextMid, fontSize: 13, height: 1.6),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            Text('1. PAIR YOUR DEVICE',
                style: TextStyle(
                    color: kGreen,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5)),
          ],
        ),
      ),
      SizedBox(
        height: 222,
        width: double.infinity,
        child: KeyPairingTrigger(
          runningLabel: 'CONNECTING…',
          // 2026-08-24, round 12: real feedback, live - "same errors,
          // keep fixing." Re-adds round 6/9's captions, resetAfterSettle,
          // and zero minRun (widgets/key_pairing_trigger.dart) - dropped
          // in round 10's revert alongside the scroll-arena workarounds
          // they were never actually the cause of. Now built on round
          // 11's fixed foundation (a real full-screen canvas, no
          // competing ScrollView) instead of layered on top of the
          // broken one.
          resetAfterSettle: false,
          minRun: Duration.zero,
          // 2026-08-24, round 13: real feedback, live - "doesn't drag up
          // or over the whole screen. The previous version did until
          // you reverted back to its previous version." Round 9's
          // dragMargin, dropped in round 10's revert and not re-added in
          // round 12 - re-added now on top of round 11's real full-
          // screen-canvas fix instead of the broken small-box-in-
          // ScrollView it was layered on before. Still 200 here - the
          // 2026-08-25 fix above is about which widget the height cap
          // is applied to, not this value.
          dragMargin: 200,
          keyCaption: Text('Your phone\n(has a key)',
              style: TextStyle(
                  color: kTextMid, fontSize: 13, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center),
          lockCaption: Text(
              'Your computer\n${desktopUserAtIp(ctrl.desktopUser, ctrl.desktopIp)}',
              style: TextStyle(color: kTextMid, fontSize: 13),
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis),
          onConfirm: () async {},
          onSettled: _onKeyPairingSettled,
        ),
      ),
    ];

    // 2026-08-24, round 14: real feedback, live - "2. DESKTOP PASSWORD
    // is way too far below." mainAxisAlignment.center was tuned for
    // this Column back when it also held the welcome text and Stage 1's
    // own header/canvas (removed in round 11) - with only Stage 2/3
    // left, centering the now-much-shorter content vertically within
    // this SingleChildScrollView's viewport pushed "2. DESKTOP
    // PASSWORD" well down from the top instead of starting there.
    // MainAxisAlignment.start, and top padding trimmed from 32 to 16 to
    // match - this is the first thing on screen now, it doesn't need as
    // much breathing room above it as it did when other content came
    // first.
    //
    // 2026-08-25: real feedback, live - still an unnecessary gap above
    // "2. DESKTOP PASSWORD" at 16. Trimmed to 0 - the AppBar and
    // progress bar above already give this enough separation from the
    // top of the screen.
    //
    // 2026-08-25: this SingleChildScrollView is now a sibling of Stage
    // 1's canvas (stage1Widgets, above) in the outer Column below,
    // wrapped in Expanded for its own bounded scroll region - never an
    // ancestor of the drag gesture, which is the property round 11
    // actually needed. Stage 2/3 content itself is untouched.
    //
    // 2026-08-25: real feedback, live - "add 1 more line space above the
    // header." Top trimmed to 0 earlier today when Stage 2/3 was the
    // first thing on screen; now that Stage 1 always precedes it, 0
    // reads as too tight again. One line's worth (24) back.
    final stage23Content = Padding(
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.start,
        children: [
          // 2026-08-25: real feedback, live - "2. DESKTOP PASSWORD and
          // 3. SET UP VAULT not to be dimmed, to always show normal
          // text. The other features of sections 2 and 3 will activate
          // as the previous section is completed successfully." Heading
          // pulled out of the IgnorePointer/AnimatedOpacity wrapper -
          // always full color/opacity now, a fixed step marker rather
          // than something that itself looks locked. Everything below
          // it (description, fields) keeps the existing dim-until-
          // unlocked treatment unchanged.
          // 2026-08-24, round 6: "Desktop password too many stars, just
          // have on left of Desktop password... text, inside and
          // outside of text field 1." Moved the sparkle from inside
          // field 1 to the heading instead.
          // 2026-08-25, real feedback, live: reversed - "Magic stars
          // here, remove them. 2. DESKTOP PASSWORD... Magic stars needed
          // here: Desktop password..." Sparkle belongs on the field
          // itself, not the heading - back to a plain heading, sparkle
          // moved onto field 1 below.
          // 2026-08-29: real feedback, live - "users can tap anywhere on
          // 2. DESKTOP PASSWORD or the green shield, to open the
          // warning" - the whole row is one tap target, not just the
          // small icon, since a first-time user has no reason to expect
          // a heading is tappable otherwise.
          InkWell(
            onTap: () => setState(() => _showPasswordInfo = !_showPasswordInfo),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('2. DESKTOP PASSWORD',
                      style: TextStyle(
                          color: kGreen,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5)),
                  const SizedBox(width: 8),
                  // 2026-11-16 owner: "shield is grey, shouldn't it be green? Why only green on tap?" - always green
                  // (it is a tap target, like every green control); open = filled shield
                  Icon(_showPasswordInfo ? Icons.shield : Icons.shield_outlined,
                      size: 16, color: kGreen),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          // Stage 2 body - locked until stage 1 is done.
          // 2026-08-29: real feedback, live - the git-install consent no
          // longer gates this unlock at all (it's resolved lazily inside
          // pairWithPassword, only if the desktop turns out to need it) -
          // back to gating on _paired alone.
          IgnorePointer(
            ignoring: !_paired,
            child: AnimatedOpacity(
              opacity: _paired ? 1 : 0.3,
              duration: const Duration(milliseconds: 200),
              child: Column(
                children: [
                  // 2026-08-29: real feedback, live - all three original
                  // consent-dialog warning lines now show together here
                  // on tap ("Only for apps you already trust" was left
                  // behind in git_install_consent.dart earlier today,
                  // which was the wrong call - it's genuinely about
                  // trusting an app with your password, same subject as
                  // the other two). Auto-collapses once typing starts in
                  // field 1 - once the user's committed to proceeding,
                  // this shouldn't sit in the way.
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    // 2026-09-18: was `_showPasswordInfo &&
                    // _passwordCtrl.text.isEmpty` - see _passwordCtrl's
                    // listener (initState) for why that permanently
                    // broke the shield once any text existed. The
                    // auto-collapse-once-typing-starts behavior lives
                    // there now; this only needs the toggle itself.
                    // 2026-11-14 owner: "Tapping anywhere in the password info should fold up the tips."
                    child: _showPasswordInfo
                        ? GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(() => _showPasswordInfo = false),
                            child: Padding(
                            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: kSurface,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: kBorder),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  PasswordInfoRow(
                                    // 2026-09-17: rubbish bin, then
                                    // auto_awesome (sparkle, "magic
                                    // stars"), then grain (dust) -
                                    // final ask, live: a real looping
                                    // letter-explosion animation, same
                                    // as pairing_screen.dart (kept in
                                    // sync). See exploding_letter.dart.
                                    icon: Icons.grain,
                                    iconWidget: ExplodingLetter(
                                        letter: 'P', color: kTextMid, size: 15),
                                    iconColor: kTextMid,
                                    // 2026-08-30: real device feedback,
                                    // two rounds - "never leaves this
                                    // device" contradicted the encryption
                                    // line below (it IS transmitted,
                                    // once, to authenticate), then
                                    // "stored/logged same difference
                                    // right?" - fair, swapping one
                                    // synonym for another wasn't the real
                                    // fix. One real claim now: used once,
                                    // then gone - nothing left to clash
                                    // with the encryption line at all.
                                    // 2026-09-17: reworded nouns-first.
                                    text: 'Password: used once to '
                                        'connect, then discarded',
                                  ),
                                  const SizedBox(height: 8),
                                  PasswordInfoRow(
                                    icon: Icons.enhanced_encryption_outlined,
                                    iconColor: kTextMid,
                                    text: 'Encrypted: sent over SSH '
                                        '(AES-256), never plain text',
                                  ),
                                  const SizedBox(height: 8),
                                  const PasswordInfoRow(
                                    icon: Icons.warning_amber_rounded,
                                    iconColor: Colors.amber,
                                    text: 'Trust: only use apps you are '
                                        'sure are safe',
                                  ),
                                  const SizedBox(height: 8),
                                  PasswordInfoRow(
                                    icon: Icons.vpn_key_outlined,
                                    iconColor: kTextMid,
                                    text: 'Key: pairing key is stored on '
                                        'both devices',
                                  ),
                                  const SizedBox(height: 8),
                                  // 2026-09-17: real ask, live - "add SSH
                                  // disclosure," then reworded same day
                                  // - "sounds like it's needed for
                                  // automation, but even if no
                                  // automation, it's still needed."
                                  // Both fixes mirrored from
                                  // pairing_screen.dart (kept in sync).
                                  PasswordInfoRow(
                                    icon: Icons.terminal,
                                    iconColor: kTextMid,
                                    text: 'Desktop: a small script is '
                                        'installed to enable desktop '
                                        'syncing (automatic or on '
                                        'demand) - inspect or remove it '
                                        'anytime at '
                                        '~/Documents/Scripts/'
                                        'localsync_sync.sh',
                                  ),
                                  const SizedBox(height: 10),
                                  // 2026-08-29: real feedback, live -
                                  // "line 4 makes no sense... simpler for
                                  // a noob... link to the security info."
                                  // A technical "disable SSH password
                                  // login" tip assumed knowledge a first-
                                  // time user won't have - a plain link
                                  // to the existing, already-accessible
                                  // (education, not this decision) fuller
                                  // explanation fits better than
                                  // inventing new jargon here.
                                  InkWell(
                                    // 2026-11-14 owner: the full password security info lives on the website
                                    // (kworld style), the tips here stay short so setup is not interrupted.
                                    onTap: () => launchUrl(
                                        Uri.parse('https://kworld.space/website-security#transfers/localsync-password'),
                                        mode: LaunchMode.externalApplication),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                            'Learn more about how this is protected',
                                            style: TextStyle(
                                                color: kGreen,
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w600)),
                                        const SizedBox(width: 4),
                                        Icon(Icons.arrow_forward,
                                            color: kGreen, size: 14),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ))
                        : const SizedBox(width: double.infinity),
                  ),
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    // 2026-08-25: real feedback, live, several rounds -
                    // "Magic stars needed here" -> "not put here" (a real
                    // bug: painted behind the field's own opaque fill,
                    // see shredding_password_field.dart's 2026-08-25
                    // history) -> "should only be on the left of the
                    // text... left of the D." SparkleBackground (built
                    // for scattering across open backgrounds) was fought
                    // into a Stack+Positioned hack three different ways
                    // before landing on the actually-correct mechanism:
                    // ShreddingPasswordField's own prefixIcon, the real
                    // Flutter way to put an icon to the left of a field's
                    // text - no manual positioning needed.
                    //
                    // 2026-08-25, follow-up: "more stars ... inside and
                    // outside the password field" - the inside cluster
                    // lives in ShreddingPasswordField's own prefixIcon
                    // now (see its 2026-08-25 history); this outer Stack
                    // adds a second small star spilling past the field's
                    // own left border, field 1 only, same clipBehavior:
                    // Clip.none precedent as _SkinSwatch's badge overflow
                    // in settings_screen.dart.
                    // 2026-11-16 owner: field 2's eye sat left of field 1's and its hint text further left. Field 1 now sits
                    // in the same clear 1.5 px frame as field 2, so both have the same inner width.
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.transparent, width: 1.5),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        ShreddingPasswordField(
                          key: _shredKey1,
                          controller: _passwordCtrl,
                          markAgainst: _confirmCtrl.text,
                          markIsFirst: true,
                          // 2026-12-04 owner: type once, then copy - the MatchEasy symbol is the copy button (no clipboard)
                          matchEasy: _typeOnce
                              ? MatchEasyCopyButton(from: _passwordCtrl, to: _confirmCtrl, toFocus: _confirmFocusNode,
                                  clipboard: false, tooltip: 'Copy to field 2 (MatchEasy)')
                              : null,
                          partnerFocus: _confirmFocusNode,
                          enabled: !_pairing,
                          // 2026-08-28: real feedback, live - "field1
                          // stars should disappear once password field1
                          // is complete... and user activates password
                          // field2." First attempt used a text-only
                          // condition (isEmpty) - turned off on the
                          // very first character, well before the user
                          // was actually done, so both fields sparkled
                          // at once mid-typing. Real signal is _field1Done
                          // (field 2 gaining focus), not mere non-empty
                          // text - see its own declaration for why.
                          showSparkle: !_field1Done,
                          focusNode: _passwordFocusNode,
                          // 2026-09-09: real feedback, live - "after I
                          // enter password field1, I need to scroll
                          // down to the hidden password field2." The
                          // keyboard's own "Next" button moves focus
                          // here instead of requiring the user to
                          // already know field 2 exists somewhere
                          // below the keyboard - Flutter's built-in
                          // scroll-to-focused-field behavior (already
                          // relied on for field 1's own initial
                          // requestFocus() below) brings it on screen
                          // the same way, just triggered by this
                          // instead of a tap.
                          textInputAction: TextInputAction.next,
                          onSubmitted: (_) =>
                              _confirmFocusNode.requestFocus(),
                        ),
                        // 2026-08-28: real feedback, live - "stars do
                        // stop inside the field, but there's remaining
                        // stars on the left of the password field." This
                        // second star spilling past the field's own
                        // border was never wired to _field1Done at all -
                        // fixing the prefixIcon cluster left this one
                        // showing forever.
                        //
                        // 2026-08-28, follow-up: real feedback, live -
                        // "the fade away blue stars on the password
                        // fields can be removed, it's out of time." The
                        // fade-to-blue + twinkle treatment tried here had
                        // real bugs across several rounds (wrong
                        // timing, then not twinkling, then amplitude too
                        // subtle) - reverted to a plain show/hide, same
                        // stop-condition, no animation.
                        if (!_field1Done)
                          Positioned(
                            left: -10,
                            top: 14,
                            child: IgnorePointer(
                              child: Icon(Icons.auto_awesome,
                                  color: kGreen, size: 12),
                            ),
                          ),
                      ],
                    ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // 2026-08-25: copy-to-confirm button added then
                  // removed same day - defeats the actual purpose of a
                  // confirm field (catching typos via independent
                  // retyping). Each field's own reveal/eye icon already
                  // covers "let me double-check what I typed" without
                  // undermining that.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    // 2026-08-24: sparkles are field 1 only, not the
                    // confirm field - reverted here per explicit
                    // clarification after briefly adding it to both.
                    // 2026-08-25, refined: "Can Desktop password... field
                    // 2 have stars once field1 has typing started."
                    // Conditional this time, not blanket - reactive to
                    // _passwordCtrl (already has a listener triggering
                    // rebuilds, see initState).
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: _confirmCtrl.text.isEmpty
                              ? Colors.transparent
                              : (_passwordsMatch ? kGreen : const Color(0xFFF59E0B)),
                          width: 1.5,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      // 2026-09-18: real feedback, live - "Password
                      // field2 on the install, eye is too far left and
                      // not aligned with the password 1 field eye."
                      // Field 1 draws its own border flush with the
                      // outer 24px Padding, no extra inset. This field's
                      // border comes from the AnimatedContainer instead
                      // (showOwnBorder: false below), and a symmetric 4px
                      // padding inside it pushed the field's suffixIcon
                      // eye 4px further left than field 1's. Left-only
                      // keeps the border's left-edge breathing room,
                      // drops the right-side inset that was misaligning
                      // the two eyes.
                      child: ShreddingPasswordField(
                        key: _shredKey2,
                        controller: _confirmCtrl,
                        markAgainst: _passwordCtrl.text,
                        partnerFocus: _passwordFocusNode,
                        // 2026-12-04 owner: type twice - MatchEasy's faint badge, green when it marks a typo or the fields match
                        matchEasy: _typeOnce
                            ? null
                            : MatchEasyBadge(lit: _passwordsMatch || textMismatch(_confirmCtrl.text, _passwordCtrl.text) != null),
                        enabled: !_pairing,
                        // 2026-08-30: real device bug, screenshots
                        // confirmed - this field's own default focused
                        // border (theme.dart, kGreen) was drawing on top
                        // of the AnimatedContainer's red/green match-
                        // state border above, a visible double ring
                        // whenever they disagreed (red outside, green
                        // inside while typing). That outer border is the
                        // real validation signal - this one only needs
                        // to stop competing with it.
                        showOwnBorder: false,
                        // 2026-08-29: real feedback, live - "field2
                        // didn't remove stars once step 3 was
                        // activated." Was tied only to field 1 having
                        // text, with no off-condition at all once
                        // shown - field 3 unlocking (paired &&
                        // passwordsMatch) is the real "done with this
                        // step" signal, matching field 1's own
                        // _field1Done pattern above.
                        showSparkle: _passwordCtrl.text.isNotEmpty &&
                            !(_paired && _passwordsMatch),
                        focusNode: _confirmFocusNode,
                        // 2026-09-09: real feedback, live - "the next
                        // step 3 to drag the left object to the right
                        // is hidden behind the Apple keyboard." Nothing
                        // to move focus to from here (step 3 is a drag
                        // gesture, not a field) - dismissing the
                        // keyboard on submit is the real fix for THIS
                        // field's own part of the problem, since it
                        // frees the screen height the canvas needs.
                        // The other half - actually scrolling step 3
                        // into view once it unlocks - is
                        // _revealStage3IfUnlocked below, triggered from
                        // build() once _paired && _passwordsMatch,
                        // whichever keyboard state got them there.
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _confirmFocusNode.unfocus(),
                      ),
                    ),
                  ),
                  // 2026-08-24: real feedback, live (round 6) -
                  // "Passwords match/should match text is too jump
                  // scare, have the text smooth transition into
                  // appearance." This block used to only exist in the
                  // tree at all once the confirm field was non-empty (a
                  // hard insert, not a fade) - AnimatedSwitcher cross-
                  // fades between nothing and the real row instead of
                  // popping it in instantly.
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: TypeOnceSwitch(value: _typeOnce, onChanged: (v) => setState(() => _typeOnce = v)),
                  ),
                  AnimatedSwitcher(
                    key: _matchRowKey,
                    duration: const Duration(milliseconds: 220),
                    child: _confirmCtrl.text.isEmpty
                        ? const SizedBox.shrink(key: ValueKey('matchEmpty'))
                        : Padding(
                            key: const ValueKey('matchRow'),
                            padding: const EdgeInsets.only(top: 6),
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                    _passwordsMatch
                                        ? Icons.check_circle
                                        : Icons.cancel,
                                    color:
                                        _passwordsMatch ? kGreen : Colors.amber,
                                    size: 16),
                                const SizedBox(width: 6),
                                (_passwordsMatch && !_stage3Revealed ? FlowingEllipsis.new : Text.new)(
                                    _passwordsMatch
                                        ? 'Passwords match'
                                        : 'Passwords should match',
                                    style: TextStyle(
                                        color: _passwordsMatch
                                            ? kGreen
                                            : Colors.amber,
                                        fontSize: 12)),
                              ],
                            ),
                            // 2026-11-14 owner: dots alone flow once in 1 s, "another effect that might indicate to
                            // fast users that the app is working?" A thin green line fills over the same 1 s hold,
                            // then the next step opens.
                            if (_paired && _passwordsMatch && !_stage3Revealed)
                              TweenAnimationBuilder<double>(
                                key: ValueKey(_confirmCtrl.text),
                                tween: Tween(begin: 0, end: 1),
                                duration: const Duration(milliseconds: 1000),
                                builder: (_, v, __) => Padding(
                                  padding: const EdgeInsets.only(top: 4, left: 22),
                                  child: SizedBox(
                                    width: 120,
                                    child: LinearProgressIndicator(
                                        value: v,
                                        minHeight: 2,
                                        color: kGreen,
                                        backgroundColor: kBorder),
                                  ),
                                ),
                              ),
]),
                          ),
                  ),
                  if (_pairingFailure != null) ...[
                    const SizedBox(height: 16),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: DiagCard(
                        label: 'WHAT HAPPENED',
                        text: _pairingFailure!.diagnosis,
                        accent: Colors.redAccent,
                      ),
                    ),
                    // 2026-08-25: real bug, live - "I see no list, what
                    // list are you referring to?" This inline failure
                    // display (Stage 2's password entry, _pairThenLink())
                    // is a separate code path from _FailedView/
                    // PairingScreen's own failure screens - it only ever
                    // rendered WHAT HAPPENED, never HOW TO FIX IT, so the
                    // numbered resolution steps (leading with "re-enter
                    // your desktop password") genuinely never reached
                    // this screen. Added here to match the same pattern
                    // both other failure displays already use.
                    const SizedBox(height: 12),
                    // 2026-08-25, real feedback, live, full 10-attempt
                    // list provided directly (was 2 messages before this
                    // pass): each attempt gets its own distinct line, not
                    // a repeated/progressive reveal of the same text.
                    // Scoped to connectionRefused and pairingPasswordRejected
                    // (see isPasswordRetryError) - these are the ambiguous
                    // "could be a mistyped password, could be network/auth"
                    // errors this whole exchange has been about (see
                    // linking_state.dart's diagnosis text and history). Any
                    // other error type keeps showing its own resolution text
                    // unconditionally, unaffected - those already have their
                    // own specific, correct guidance and were never part of
                    // this complaint. Attempt 11+ repeats message 10 (list
                    // clamped) - there's nowhere further to escalate to.
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Builder(builder: (context) {
                        if (!isPasswordRetryError(_pairingFailure!.error)) {
                          return DiagCard(
                            label: 'HOW TO FIX IT',
                            text: _pairingFailure!.resolution,
                            accent: kGreen,
                            icon: Icons.lightbulb_outline,
                            bulleted: true,
                          );
                        }
                        return DiagCard(
                          label: 'HOW TO FIX IT',
                          text: passwordRetryMessage(_pairAttempts),
                          accent: kGreen,
                          icon: Icons.lightbulb_outline,
                        );
                      }),
                    ),
                    // 2026-08-25: real feedback, live - "this is not
                    // showing what the real error is and needs to
                    // include the real error." Same RAW ERROR card
                    // _FailedView already shows when debugDetail is
                    // present - missing here for the same reason HOW TO
                    // FIX IT was: this inline display never got it.
                    // Matters concretely here: _diagnose() in
                    // pairing_controller.dart already has specific
                    // detection for SSHAuthFailError/SSHAuthAbortError/
                    // "authentication"/"password" that should map a
                    // wrong password to a distinct message, not this
                    // generic one - seeing the real exception text is
                    // what actually confirms whether that detection
                    // missed this specific error, or whether this really
                    // was a network failure coinciding with the
                    // mistyped password.
                    if (_pairingFailure!.debugDetail != null &&
                        _pairingFailure!.debugDetail!.trim().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: DiagCard(
                          label: 'RAW ERROR (TEMPORARY DIAGNOSTIC)',
                          text: _pairingFailure!.debugDetail!,
                          accent: Colors.redAccent,
                          maxLength: 300,
                        ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 32),

          // Heading always full color/opacity - same fix as Stage 2's
          // heading above.
          // 2026-08-28: real feedback, live - a Tier 0 user is linking a
          // plain folder, not a vault, and the glyph directly below this
          // heading already knew that (preferredMode ternary a few lines
          // down) - this heading was the one piece of Stage 3 still
          // hardcoded to vault language regardless of mode. Wording is
          // exact, given directly - "3. SET UP FOLDER SYNC", not a
          // paraphrase.
          Text(
              widget.ctrl.preferredMode == SyncMode.genericFolder
                  ? '3. SET UP FOLDER SYNC'
                  : '3. SET UP VAULT',
              style: TextStyle(
                  color: kGreen,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5)),
          const SizedBox(height: 14),
          // Stage 3 body - locked until passwords match.
          IgnorePointer(
            ignoring: !(_paired && _passwordsMatch),
            child: AnimatedOpacity(
              opacity: (_paired && _passwordsMatch) ? 1 : 0.3,
              duration: const Duration(milliseconds: 200),
              child: Column(
                children: [
                  Padding(
                    // 2026-09-09, round 2: real feedback, live - "same
                    // after password field2" applied to step 3 too: the
                    // first attempt keyed the small heading label above
                    // ("3. SET UP VAULT") instead of this row.
                    // Scrollable.ensureVisible only scrolls the minimum
                    // distance to bring the KEYED widget on-screen - once
                    // that tiny heading peeked into view, it stopped,
                    // with no guarantee the actual drag glyphs below it
                    // (what the user needs to touch) cleared the
                    // keyboard. Keyed here instead, on the row that's
                    // actually draggable.
                    key: _stage3Key,
                    padding: const EdgeInsets.symmetric(horizontal: rowPadding),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: glyphWidth,
                          child: Stack(
                            children: [
                              // 2026-08-28: real feedback, live -
                              // "Section 3 could also have the nice
                              // blue stars fade away" once pairing
                              // starts, matching the shred animation's
                              // blue instead of just continuing to
                              // sparkle green with no acknowledgement
                              // that this drag has already happened.
                              Positioned.fill(
                                  child: SparkleBackground(active: !_pairing)),
                              Draggable<bool>(
                                data: true,
                                feedback: Material(
                                  color: Colors.transparent,
                                  child: Opacity(
                                    opacity: 0.85,
                                    child: _DeviceGlyph(
                                      svgAsset:
                                          'assets/pairing/pairing_laptop_plain.svg',
                                      label: 'Your desktop',
                                      caption: desktopUserAtIp(
                                          ctrl.desktopUser, ctrl.desktopIp),
                                      accent: true,
                                      width: glyphWidth,
                                      iconSize: glyphIcon,
                                    ),
                                  ),
                                ),
                                childWhenDragging: Opacity(
                                  opacity: 0.3,
                                  child: _DeviceGlyph(
                                    svgAsset:
                                        'assets/pairing/pairing_laptop_plain.svg',
                                    label: 'Your desktop',
                                    caption: desktopUserAtIp(
                                        ctrl.desktopUser, ctrl.desktopIp),
                                    accent: true,
                                    width: glyphWidth,
                                    iconSize: glyphIcon,
                                  ),
                                ),
                                child: _DeviceGlyph(
                                  svgAsset:
                                      'assets/pairing/pairing_laptop_plain.svg',
                                  label: 'Your desktop',
                                  caption: desktopUserAtIp(
                                      ctrl.desktopUser, ctrl.desktopIp),
                                  accent: true,
                                  width: glyphWidth,
                                  iconSize: glyphIcon,
                                  pulse: _pulseCtrl,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.only(top: arrowTopOffset),
                          child: Icon(Icons.arrow_forward_rounded,
                              color: kGreen, size: 26),
                        ),
                        DragTarget<bool>(
                          onWillAcceptWithDetails: (_) {
                            if (!(_paired && _passwordsMatch)) {
                              return false;
                            }
                            setState(() => _dragHover = true);
                            return true;
                          },
                          onLeave: (_) => setState(() => _dragHover = false),
                          onAcceptWithDetails: (_) {
                            setState(() => _dragHover = false);
                            _pairThenLink();
                          },
                          builder: (context, candidate, rejected) =>
                              _DeviceGlyph(
                            icon: widget.ctrl.preferredMode ==
                                    SyncMode.genericFolder
                                ? Icons.folder_outlined
                                : Icons.auto_stories_rounded,
                            // 2026-08-28: real feedback, live - exact
                            // wording given directly, "Folder sync", not
                            // "files" - matches the new "3. SET UP FOLDER
                            // SYNC" heading above rather than drifting
                            // from it.
                            label: widget.ctrl.preferredMode ==
                                    SyncMode.genericFolder
                                ? 'Folder sync'
                                : '$kGenericAppLabel $kContainerName',
                            caption: 'this phone',
                            width: glyphWidth,
                            iconSize: glyphIcon,
                            hovering: _dragHover,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_pairing) ...[
            // 2026-09-15: real feedback, live - "Pairing... is too
            // small, needs to be a major clear activity showing, so
            // user doesn't have to wonder or search for what's
            // happening." A 13px dim caption with no motion was easy
            // to miss entirely - a real card with a spinner (motion is
            // the actual "something is happening" signal) and large
            // bright text is unmissable instead of something you have
            // to go looking for.
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
              decoration: BoxDecoration(
                color: kSurface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: kGreen, width: 1.5),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.5, color: kGreen),
                  ),
                  const SizedBox(width: 14),
                  Flexible(
                    child: Text('Pairing with your desktop…',
                        style: TextStyle(
                            color: kStar,
                            fontSize: 16,
                            fontWeight: FontWeight.w600),
                        textAlign: TextAlign.center),
                  ),
                ],
              ),
            ),
          ],
          // 2026-09-01: real feedback - "are these options redundant?"
          // Yes, one of them: both links used to show unconditionally on
          // both the vault and file-sync screens, so a user who already
          // chose "Just my files" (SyncMode.genericFolder) to reach this
          // screen was also offered a link that does exactly that same
          // thing again. Now each only shows the OTHER path - a real
          // escape hatch (wrong choice, or already have a vault), not a
          // restatement of the choice already made. Also shortens this
          // section, which helps the "hidden behind the keyboard" issue.
          const SizedBox(height: 24),
          // 2026-09-01: real feedback - "this is an upsell as the
          // onboarding welcome already asked for free or Obsidian...
          // positioned at the bottom of the page, so no-one will see
          // this." Also caught a real gap while looking into it:
          // startLinkingExistingVault() had NO entitlement check at
          // all - a plain underlined text link let any Tier 0 user
          // switch into Obsidian sync for free, completely bypassing
          // PkmSyncUpsell's paid path (home_screen.dart) for the exact
          // same upgrade. Confirmed with the user this should be a
          // real paid upsell here too, not just a bigger free link -
          // same PkmSyncUpsell widget/paywall/entitlement PkmSyncUpsell
          // already uses on the home screen, so there's one purchase
          // path for this upgrade, not two.
          if (widget.ctrl.preferredMode != SyncMode.obsidianVault)
            PkmSyncUpsell(
              purchases: context.watch<PurchaseService>(),
              onUnlocked: ctrl.startLinkingExistingVault,
            ),
          // 2026-08-27: Tier 0 (docs/product-tiers.md) - free, generic
          // file sync, no PKM awareness at all. Names the app-agnostic
          // $kContainerName here, not $kNoteAppName - "no vault needed"
          // is real, generic-app-swap-safe copy (same reasoning as
          // constants.dart's own kContainerName/kGenericAppLabel split);
          // naming Obsidian specifically on this exact link would be
          // wrong the moment a second PKM is supported. Real UI polish
          // for this whole path is a real next step, not done here (see
          // the SyncMode.genericFolder header comment in
          // repository.dart), this is a working, reachable entry point.
          // 2026-09-09: real feedback, live - "it's very easily missed
          // in the quick setup page... if it's to sell a paying user to
          // a free app, there needs to be at least an image and not
          // just verbose text." Confirmed this stays (a real "wrong
          // choice" recovery path, not removed) but needed real visual
          // weight - Icons.folder_outlined is the same glyph the
          // welcome screen's own free-tier "Sync my files" card uses
          // (welcome_hero_screen.dart's _PathCard), so this reads as
          // the same option rather than a new, unrelated one.
          if (widget.ctrl.preferredMode != SyncMode.genericFolder)
            GestureDetector(
              onTap: ctrl.startLinkingGenericFolder,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(Icons.folder_outlined, color: kGreen, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      "Just want to sync plain files, no $kContainerName needed? Sync a folder directly",
                      style: TextStyle(
                        color: kTextMid,
                        fontSize: 13,
                        decoration: TextDecoration.underline,
                        decorationColor: kTextMid,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    return SingleChildScrollView(
      physics: _paired
          ? const AlwaysScrollableScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      child: Column(
        children: [
          ...stage1Widgets,
          stage23Content,
        ],
      ),
    );
  }
}

// ── Running: autonomous step ───────────────────────────────────────────────────

class _RunningView extends StatelessWidget {
  final LinkingController ctrl;
  const _RunningView({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const _PulsingDots(),
          const SizedBox(height: 32),
          // 2026-11-17 owner: "First sync... ellipse can it flow?" - same flowing dots as everywhere else.
          FlowingEllipsis(
            ctrl.stepLabel,
            key: ValueKey(ctrl.step),
            style: TextStyle(
                color: kStar, fontSize: 16, fontWeight: FontWeight.w500),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          // 2026-08-20: real feedback, live - "too dark and too small",
          // same complaint hit repeatedly elsewhere today - kTextDim/
          // 11px was the dimmest+smallest text anywhere in this app.
          // kTextMid/13px matches the fix already applied to every
          // other instance of this same complaint.
          // 2026-10-06: Kevin - "First sync? Can this verbosity have some
          // brevity? Svg images and points are welcoming and easy". The
          // first copy gets 3 icon points; other steps keep their one line.
          if (ctrl.step == LinkingStep.cloning)
            Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (icon, text) in const [
                (Icons.sync_alt, 'Phone ⇄ computer, first copy'),
                (Icons.schedule, 'Big folders: a few minutes'),
                (Icons.check_circle_outline, 'Nothing is wrong - keep LocalSync open'),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, color: kGreen, size: 22),
                    const SizedBox(width: 12),
                    Text(text, style: TextStyle(color: kStar, fontSize: 16)),
                  ]),
                ),
            ])
          else
            Text(
              ctrl.stepSubtitle,
              style: TextStyle(
                  color: kTextMid, fontSize: 13, letterSpacing: 0.3, height: 1.6),
              textAlign: TextAlign.center,
            ),
        ],
      ),
    );
  }
}

// ── Parked: user action required ───────────────────────────────────────────────

class _ParkedView extends StatefulWidget {
  final LinkingController ctrl;
  const _ParkedView({required this.ctrl});

  @override
  State<_ParkedView> createState() => _ParkedViewState();
}

class _ParkedViewState extends State<_ParkedView> {
  // 2026-08-16: "important steps that a user might try to skip and
  // have errors later on" - real device testing confirmed the folder
  // isn't created until force-close (step 1.10) actually happens, so
  // I'VE CREATED IT is now blocked until it's ticked. Tracked here
  // (lifted out of StepChecklist's own private state) so the swipe
  // confirm below can check it.
  List<bool>? _vaultCreationChecked;

  // 2026-10-05: user - "3 fat buttons taking up whole screen". The vault
  // choice is its own screen now; the 1.x steps show only once picked.
  bool _vaultChosen = false;

  // 2026-09-29: back to the 1.x vault steps, ticks cleared.
  void _showVaultSteps() {
    setState(() {
      _vaultCreationChecked = null;
      // From "Existing vault" back means back to the choice; from the
      // folder step of First/Another vault, back to its steps.
      _vaultChosen = !widget.ctrl.linkExisting;
    });
    widget.ctrl.showVaultCreationSteps();
  }

  // 2026-08-20: re-verified against the current vaultCreationSteps list
  // (linking_controller.dart) after 1.12/1.13 were removed - "force
  // close Obsidian" is now index 10 (1-indexed 1.11), the sole critical
  // step and the last one in the list. This index had drifted out of
  // sync with the actual list once before (found stale mid-session,
  // 2026-08-20) - if vaultCreationSteps changes length again, re-check
  // this against it directly rather than trusting the comment alone.
  // 2026-09-29: two lists now (new Obsidian / already has vaults) - the
  // critical steps are every force close, found by text, not a fixed index.
  List<int> get _criticalIndices => [
        for (final (i, s) in widget.ctrl.vaultCreationSteps.indexed)
          if (s.contains('force close')) i
      ];

  String? _validateVaultCreationDone() {
    final checked = _vaultCreationChecked;
    if (checked == null) return null;
    final missing = _criticalIndices
        .where((i) => !(i < checked.length && checked[i]))
        .toList();
    if (missing.isEmpty) return null;
    return 'Complete and tick ${missing.map((i) => '1.${i + 1}').join(' and ')}';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    // Derive a plain heading from the current park point
    final heading = switch (ctrl.step) {
      LinkingStep.awaitingVaultCreation => 'Which $kContainerName do you want to sync?',
      // 2026-08-28: generic-folder mode never reaches
      // awaitingVaultCreation (skips straight here, see
      // startLinkingGenericFolder), so only this branch needed the
      // syncMode check - matches the convention already used for
      // obsidianVaultPath in _saveRepository below.
      LinkingStep.pickingVaultFolder => ctrl.syncMode == SyncMode.genericFolder
          ? 'Select your folder'
          : 'Select your $kContainerName',
      _ => 'Your turn',
    };

    // 2026-08-14: content used to sit pinned to the top of the
    // SingleChildScrollView regardless of screen height - fine on the
    // long vault-creation screen (12 steps usually exceeds the
    // viewport anyway) but left the shorter folder-picker screen
    // looking top-heavy with empty space below. ConstrainedBox with a
    // minHeight matching the viewport lets the Column center when
    // content is short, while still scrolling normally once content
    // (like the 12-step checklist) grows past the viewport.
    //
    // Real device feedback: centering within just the Expanded body
    // (below the AppBar + progress bar) still reads as "pushed down"
    // relative to the whole phone screen, since the header eats real
    // space at the top that this calculation never accounted for.
    // Appending an invisible trailing spacer equal to the header's own
    // height, rather than trying to precompute an offset, shifts the
    // *visible* content up by exactly half the header height - matches
    // where it would sit if centered against the full screen - without
    // any risk of clipping content on the long vault-creation screen
    // (there, content already exceeds the viewport, so the spacer just
    // adds harmless extra scroll space at the bottom).
    final headerHeight =
        (Scaffold.of(context).appBarMaxHeight ?? kToolbarHeight) + 2;

    return LayoutBuilder(
      builder: (context, constraints) {
        // 2026-09-24: extra bottom margin clear of iOS's home-indicator
        // swipe zone - a swipe control sitting right at the bottom edge
        // (the dog on "Create your vault") opened the app switcher
        // instead of the control.
        final bottomPad = 24 + MediaQuery.viewPaddingOf(context).bottom + 32;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(24, 24, 24, bottomPad),
          child: ConstrainedBox(
            constraints: BoxConstraints(
                minHeight: constraints.maxHeight - 24 - bottomPad),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(height: 4),

                // Heading
                Text(
                  heading,
                  style: TextStyle(
                      color: kStar, fontSize: 18, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),

                // Instruction — numbered checklist on both user-action
                // screens (each background-switches into Obsidian or
                // iOS's native folder picker and back), plain text
                // fallback for anything else.
                //
                // 2026-08-14: real device confirmed page 4's checklist
                // opened with all 6 boxes already ticked. Both
                // checklists sit at the same position in this Column
                // and share the same widget type with no Key, so
                // Flutter's element diffing treated page 4's as an
                // update to page 3's existing State rather than a new
                // one - _checked (sized for 12 steps) carried over
                // positionally into the 6-step list instead of
                // resetting. A groupNumber-keyed instance per step
                // forces a fresh State (and fresh _checked) each time.
                // 2026-09-29: which Obsidian - the steps differ.
                if (ctrl.step == LinkingStep.awaitingVaultCreation &&
                    !_vaultChosen)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      // 2026-10-02: user - heading now reads "Create your vault
                      // to sync:" and the choice row sits centred under it.
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // 2026-10-02: third choice - link a vault that already
                        // exists (skips 1.x, one-swipe 2.x). Icons dropped so
                        // three labels fit a phone width. user: First vault (fresh
                        // Obsidian, default) / Another vault (Obsidian has vaults) /
                        // Use my vault (sync one you already have).
                        // 2026-10-04: user - "Can the user be clear with no
                        // doubt whatsoever... 1st time, users need hand
                        // holding." Three cards, each saying when to pick it,
                        // plus a check anyone can do in Obsidian.
                        // 2026-10-04: user - "need svg images, too verbose
                        // with text". One picture and one short line each.
                        for (final (i, title, pickIf) in const [
                          (0, 'First vault', 'New to Obsidian on this phone'),
                          (1, 'Another vault',
                              'Obsidian has vaults - add an empty one'),
                          (2, 'Existing vault', 'Sync a vault with your notes'),
                        ])
                          _VaultChoiceCard(
                            // 2026-10-06: Kevin - "Beginners need a crystal clear
                            // sign to use the top First vault, perhaps glowing or
                            // pulsing" - experts still tap past it.
                            glow: i == 0,
                            svg: _kVaultChoiceSvgs[i],
                            title: title,
                            when: pickIf,
                            height: ((constraints.maxHeight - 230) / 3)
                                .clamp(130.0, 230.0),
                            onTap: () {
                              setState(() {
                                _vaultCreationChecked = null;
                                _vaultChosen = i < 2;
                              });
                              if (i == 2) {
                                ctrl.chooseExistingVault();
                              } else {
                                ctrl.setObsidianIsNew(i == 0);
                              }
                            },
                          ),
                        const SizedBox(height: 4),
                        Text.rich(
                          TextSpan(children: [
                            const TextSpan(
                                text: 'Not sure? Open Obsidian. Shows '),
                            TextSpan(
                                text: 'Create a vault',
                                style: TextStyle(
                                    color: kGreen,
                                    fontWeight: FontWeight.w700)),
                            const TextSpan(text: '? Pick First vault.'),
                          ]),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: kTextMid, fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                if (ctrl.step == LinkingStep.awaitingVaultCreation &&
                    _vaultChosen) ...[
                  StepChecklist(
                    key: ValueKey('1-${ctrl.obsidianIsNew}'),
                    groupNumber: 1,
                    steps: ctrl.vaultCreationSteps,
                    // 2026-08-19: was also wired to fire on 1.11
                    // (reopen Obsidian) - that step is gone now, only
                    // 1.1 (create the vault) still needs the real
                    // swipe-to-open action.
                    swipeActions: {0: ctrl.openObsidianNow},
                    onChanged: (checked) =>
                        setState(() => _vaultCreationChecked = checked),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() {
                      _vaultCreationChecked = null;
                      _vaultChosen = false;
                    }),
                    icon: Icon(Icons.undo, color: kGreen, size: 18),
                    label: Text('Back to the vault choice',
                        style: TextStyle(color: kGreen, fontSize: 15)),
                  ),
                ] else if (ctrl.step == LinkingStep.awaitingVaultCreation)
                  const SizedBox.shrink()
                else if (ctrl.step == LinkingStep.pickingVaultFolder) ...[
                  // 2026-09-24: where the vault is, as a picture, above
                  // the steps - see folder_route_view.dart.
                  // 2026-10-02: user - "Use my vault: next page is messy and
                  // unclear". An existing vault's owner knows where it is:
                  // no route picture, one swipe, a way back to the choice.
                  if (ctrl.syncMode != SyncMode.genericFolder && !ctrl.linkExisting)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 12),
                      child: FolderRouteView([
                        Crumb('On My iPhone', CrumbKind.device),
                        Crumb(kNoteAppName, CrumbKind.folder),
                        Crumb('your vault', CrumbKind.vault),
                      ]),
                    ),
                  StepChecklist(
                    key: const ValueKey(2),
                    groupNumber: 2,
                    steps: ctrl.vaultFolderSteps,
                    // 2026-08-18: "2.1 to be swipe up" - was a tap.
                    // resilient: the native picker can be cancelled
                    // silently with no advance, unlike OPEN OBSIDIAN
                    // above - see _SwipeChecklistRow.resilient.
                    // 2026-09-24: confirm - wrong-folder check and the
                    // "your files are backed up first" prompt, see
                    // confirmVaultFolder.
                    swipeActions: {
                      0: () => ctrl.pickVaultFolder(
                          confirm: (c) => confirmVaultFolder(context, c,
                              onOpenObsidian: ctrl.openObsidianNow,
                              onShowSteps: _showVaultSteps)),
                    },
                    resilientSwipeIndices: const {0},
                  ),
                  // 2026-09-29: user - skipped the 1.x Obsidian steps and
                  // there was no way back to them from here.
                  if (ctrl.syncMode != SyncMode.genericFolder)
                    TextButton.icon(
                      onPressed: _showVaultSteps,
                      icon: Icon(Icons.undo, color: kGreen, size: 18),
                      label: Text(
                          ctrl.linkExisting
                              ? 'Back to the vault choice'
                              : 'Show the $kNoteAppName steps again',
                          style: TextStyle(color: kGreen, fontSize: 15)),
                    ),
                ]
                else
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: kSurface,
                      border: Border.all(color: kBorder),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      ctrl.currentInstruction!,
                      style: TextStyle(color: kStar, fontSize: 16, height: 2.0),
                    ),
                  ),

                const SizedBox(height: 16),

                if (ctrl.step == LinkingStep.awaitingVaultCreation &&
                    _vaultChosen) ...[
                  // 2026-08-15: OPEN OBSIDIAN moved into checklist item
                  // 1.1 itself (see StepChecklist's firstItemSwipeAction
                  // above) - the standalone swipe-up button that used to
                  // sit here is gone, per explicit direction.
                  // 2026-08-16: bottom-left instead of centered (no
                  // Center wrapper - the Column's own crossAxisAlignment
                  // is already .start), per explicit direction. Blocked
                  // by _validateVaultCreationDone() until 1.10 is
                  // ticked.
                  // 2026-08-19: final asset split - fixed person, a
                  // real draggable dog, a code-drawn leash that
                  // stretches with the drag, snapping to
                  // progress_running.gif once dragged past threshold
                  // (see widgets/leash_swipe_confirm.dart). Label
                  // dropped ("saves vertical space... user should be
                  // able to figure out to slide... once the gif is
                  // correctly showing the person holding the dog on
                  // the leash").
                  SwapGifSwipeConfirm(
                    animatedAssetPath: 'assets/gifs/progress_running.gif',
                    onConfirm: ctrl.confirmVaultCreated,
                    validate: _validateVaultCreationDone,
                  ),
                ] else if (ctrl.step == LinkingStep.pickingVaultFolder) ...[
                  // 2026-08-15: VAULT FOLDER moved into checklist item
                  // 2.1 itself (firstItemTapAction above) - the standalone
                  // button that used to sit here is gone. Only the busy
                  // indicator remains, shown once the tap in the
                  // checklist has fired.
                  if (ctrl.pickingFolder)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _PulsingDots(),
                        const SizedBox(width: 16),
                        // 2026-08-15: "picker" is developer jargon - the
                        // thing that opens is iOS's Files browser (the
                        // exact steps 2.2/2.3 already call "Browse" and
                        // "On My iPhone"), so name it that way. Lower-
                        // case + larger per explicit direction.
                        Text('Opening files…',
                            style: TextStyle(color: kTextMid, fontSize: 18)),
                      ],
                    ),
                ],

                SizedBox(height: headerHeight),
              ],
            ),
          ),
        );
      },
    );
  }
}

// 2026-08-14: numbered, tickable checklist shared by both user-action
// screens (vault creation: group 1, folder picking: group 2). Checkbox
// state is local widget state, not controller state - it's just a
// progress marker for bouncing out to Obsidian or the native picker and
// back, not something that needs to survive navigating away from this
// screen.
@visibleForTesting
class StepChecklist extends StatefulWidget {
  final int groupNumber;
  final List<String> steps;
  // 2026-08-15: page 3/4 both start numbering at .1 (default); page 5's
  // checklist explicitly starts at .0, since its first item is the
  // swipe that opens Obsidian rather than the first action inside it.
  final int startIndex;
  // 2026-08-15: rows at these indices become a real swipe-up gesture
  // instead of a plain checkbox - folds the actual action into its
  // own checklist line instead of a separate control elsewhere on
  // screen, per explicit direction ("have the swipe up button here").
  // 2026-08-17: generalized from a single firstItemSwipeAction to a
  // map - "1.11 reopen Obsidian won't open, swiping 1.1 [now struck
  // through] doesn't work... add the swipe up function in 1.11 too" -
  // OPEN OBSIDIAN genuinely needs to fire twice in this flow (create
  // the vault, then reopen it), and once 1.1's row is done it can't
  // be swiped again to do the second one.
  final Map<int, Future<void> Function()> swipeActions;
  // 2026-08-18: "2.1 to be swipe up" - VAULT FOLDER moved from a tap
  // action to a swipe action for consistency ("the current image had
  // a few magic stars... to show the enduser clearly it's an action
  // to swipe" - every real action in this app is now a swipe). Which
  // indices in swipeActions need the resilient (cancel-safe) variant -
  // see _SwipeChecklistRow's resilient param for why this can't be a
  // blanket default. _TapChecklistRow removed entirely now that
  // nothing uses tap actions.
  final Set<int> resilientSwipeIndices;
  // 2026-08-16: reports the checkbox list back up on every toggle, so
  // a sibling control (I'VE CREATED IT) can validate specific steps
  // were actually ticked before allowing its own confirm to proceed.
  final void Function(List<bool>)? onChanged;
  const StepChecklist({
    super.key,
    required this.groupNumber,
    required this.steps,
    this.startIndex = 1,
    this.swipeActions = const {},
    this.resilientSwipeIndices = const {},
    this.onChanged,
  });

  @override
  State<StepChecklist> createState() => StepChecklistState();
}

class StepChecklistState extends State<StepChecklist> {
  // 2026-10-05: user - "2.1 swipe up to open Files... is this just noise?"
  // A list with one step shows no number; longer lists keep "2.1, 2.2"
  // so a step can still be pointed at.
  String _stepNo(int i) => widget.steps.length == 1 && widget.startIndex == 1
      ? ''
      : '${widget.groupNumber}.${i + widget.startIndex}  ';
  late final List<bool> _checked = List.filled(widget.steps.length, false);

  @override
  void initState() {
    super.initState();
    // Deferred to after this frame - calling widget.onChanged
    // synchronously here would trigger the parent's setState() while
    // this widget is still mid-build.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => widget.onChanged?.call(_checked));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: kSurface,
        border: Border.all(color: kBorder),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 2026-09-24: "needs context for humans" - every setup group
          // happens on the phone; each step's app is its badge
          // (widgets/app_badge.dart).
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 6, 4, 2),
            child: Row(children: [
              Icon(Icons.phone_iphone, size: 14, color: kGreen),
              const SizedBox(width: 4),
              Text('ON YOUR PHONE',
                  style: TextStyle(
                      color: kTextMid,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2)),
            ]),
          ),
          for (var i = 0; i < widget.steps.length; i++) ...[
            // 2026-09-24: the app label sits ABOVE the step where the app
            // changes, not in a column beside every step - that column
            // took 84px of width, wrapped most steps onto two lines and
            // pushed the swipe dog into iOS's bottom-edge app-switcher
            // gesture ("I can't swipe the dog, the whole app swipes").
            if (badgeFor(widget.steps, i) != null)
              Padding(
                padding: EdgeInsets.fromLTRB(4, i == 0 ? 2 : 8, 4, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AppBadge(badgeFor(widget.steps, i)!),
                ),
              ),
            if (widget.swipeActions.containsKey(i))
              _SwipeChecklistRow(
                label:
                    '${_stepNo(i)}${splitStepApp(widget.steps[i]).$2}',
                onConfirm: widget.swipeActions[i]!,
                resilient: widget.resilientSwipeIndices.contains(i),
                onDone: () {
                  setState(() => _checked[i] = true);
                  widget.onChanged?.call(_checked);
                },
              )
            else
              // 2026-10-21: the enclosing DecoratedBox paints a background, which hid
              // this tile's tap splash (Flutter's own ListTile assertion). Own Material.
              Material(
                type: MaterialType.transparency,
                child: CheckboxListTile(
                value: _checked[i],
                onChanged: (checked) {
                  // 2026-09-01: real feedback - these manual steps are
                  // the hardest part of the whole flow (leave the app,
                  // do something elsewhere, come back) and got zero
                  // acknowledgement beyond a checkbox filling in. A
                  // haptic bump on each real tick (not on un-ticking)
                  // gives a small, immediate "that counted" signal
                  // without needing to look at the screen at all.
                  if (checked ?? false) HapticFeedback.mediumImpact();
                  setState(() => _checked[i] = checked ?? false);
                  widget.onChanged?.call(_checked);
                },
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                dense: true,
                activeColor: kGreen,
                checkColor: kVoid,
                title: Text(
                  '${_stepNo(i)}${splitStepApp(widget.steps[i]).$2}',
                  style: TextStyle(
                    color: _checked[i] ? kTextMid : kStar,
                    fontSize: 16,
                    height: 1.6,
                    decoration: _checked[i] ? TextDecoration.lineThrough : null,
                    decorationColor: kTextMid,
                  ),
                ),
              ),
              ),
          ],
        ],
      ),
    );
  }
}

// 2026-08-15: a checklist row that IS the swipe-up gesture, instead of
// a checkbox describing a separate button elsewhere. Same drag-
// threshold shape as _SwipeToConfirm, just row-height instead of a big
// pill, and self-ticks (strikethrough, dimmed) once actually swiped -
// no separate manual checkbox once the row itself performed the action.
class _SwipeChecklistRow extends StatefulWidget {
  final String label;
  final Future<void> Function() onConfirm;
  // 2026-08-17: reports completion back to the parent checklist's
  // _checked list, same as a ticked checkbox - needed now that a
  // swipe row (1.11) can be one of the indices a sibling control
  // validates before letting its own confirm proceed.
  final VoidCallback? onDone;
  // 2026-08-18: "2.1 to be swipe up" - VAULT FOLDER's native picker
  // can be cancelled silently (no exception, ctrl.step doesn't
  // advance), unlike OPEN OBSIDIAN (1.1/1.11) where success *also*
  // never advances ctrl.step - so "reset if still mounted after" can't
  // tell the two apart universally. When true, awaits onConfirm and
  // re-enables itself if still mounted afterward (meaning nothing tore
  // this screen down, i.e. it didn't succeed) - same fix
  // _TapChecklistRow needed for the identical class of bug. When false
  // (the default, OPEN OBSIDIAN's case), stays permanently marked done
  // once swiped - there's no cancel-in-place scenario for it.
  final bool resilient;
  const _SwipeChecklistRow({
    required this.label,
    required this.onConfirm,
    this.onDone,
    this.resilient = false,
  });

  @override
  State<_SwipeChecklistRow> createState() => _SwipeChecklistRowState();
}

class _SwipeChecklistRowState extends State<_SwipeChecklistRow> {
  static const _threshold = 36.0;
  double _drag = 0;
  bool _done = false;

  void _onUpdate(double delta) {
    if (_done) return;
    // 2026-08-19: "swipe up text only physically moves up about 2
    // lines, make the text swipe up as far as the user swipes" - the
    // visible travel was capped at -_threshold*2 (72px) regardless of
    // how far the finger kept moving past that point. _threshold below
    // still gates how far it needs to travel to register as a
    // completed swipe (in _onEnd) - only the render-time cap is gone,
    // so the row now tracks the finger 1:1 with no ceiling.
    setState(() => _drag = (_drag + delta).clamp(double.negativeInfinity, 0.0));
  }

  void _onEnd() {
    if (_done) return;
    final reached = -_drag >= _threshold;
    setState(() => _drag = 0);
    if (!reached) return;

    // 2026-09-01: real feedback - same reward gap as the checkbox rows
    // (see StepChecklist's own onChanged), but this row had no visual
    // completion marker at all beyond a strikethrough - the arrow icon
    // just sat there greyed out (see build() below). Haptic bump here,
    // green check swapped in below, so a successful swipe reads as
    // unmistakably "done" the same way a ticked checkbox does.
    HapticFeedback.mediumImpact();
    setState(() => _done = true);
    if (widget.resilient) {
      _fireResilient();
    } else {
      widget.onDone?.call();
      widget.onConfirm();
    }
  }

  Future<void> _fireResilient() async {
    await widget.onConfirm();
    if (mounted) {
      setState(() => _done = false);
    } else {
      widget.onDone?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = (-_drag / _threshold).clamp(0.0, 1.0);
    final color = _done ? kTextMid : Color.lerp(kStar, kGreen, progress)!;
    return GestureDetector(
      onVerticalDragUpdate: (d) => _onUpdate(d.delta.dy),
      onVerticalDragEnd: (_) => _onEnd(),
      child: Stack(
        children: [
          if (!_done) const Positioned.fill(child: SparkleBackground()),
          // 2026-08-19: "swipe up and Obsidian does open, but the line
          // of text doesn't move up, but the line of text must move up
          // as per normal swipe up actions" - _drag was already tracked
          // for the threshold/color logic above but never rendered, so
          // the row sat visually still through the whole drag. Now
          // follows the finger the same way _GifSwipeTrigger's pull/push
          // rows already do (home_screen.dart).
          Transform.translate(
            offset: Offset(0, _drag),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  // 2026-09-01: real feedback - swap the swipe-up arrow
                  // for a green check once done, matching the checkbox
                  // rows' own green tick instead of just greying out.
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _done
                        ? Icon(Icons.check_circle,
                            key: const ValueKey('done'),
                            color: kGreen,
                            size: 20)
                        : Icon(Icons.keyboard_double_arrow_up_rounded,
                            key: const ValueKey('pending'),
                            color: color,
                            size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        color: color,
                        fontSize: 16,
                        height: 1.6,
                        fontWeight: FontWeight.w700,
                        decoration: _done ? TextDecoration.lineThrough : null,
                        decorationColor: kTextMid,
                      ),
                    ),
                  ),
                  // 2026-10-06: Kevin - "I liked your swipe up svg image before.
                  // Perhaps this can fit in somewhere with my stars hint". A
                  // finger swiping up, gently bouncing, next to the stars.
                  // 2026-11-14 owner: "can that be swiping up like the PUSH hand swipe up after a Conflict, too?"
                  if (!_done) const SwipeUpHand(size: 30),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 2026-08-16: SwapGifSwipeConfirm (formerly private _SwapGifSwipeConfirm
// here) moved to widgets/swap_gif_swipe_confirm.dart so PairingScreen
// could reuse it for CONTINUE - SET UP VAULT.

// ── Complete ───────────────────────────────────────────────────────────────────
//
// Fixed 2026-08-09: reaching LinkingStep.complete never actually created a
// Repository record - RepositoryProvider.addRepository() already existed
// but nothing called it, so a fully successful link still left the home
// screen showing "No repositories". Inserted here, on arrival at this
// screen (not deferred to the DONE tap, so it happens even if the user
// backgrounds the app before tapping DONE), guarded against duplicates
// for re-runs of setup against the same desktop repo.
/// Preview tests only: the final "Your notes have arrived!" screen.
@visibleForTesting
Widget completeViewForPreview(LinkingController ctrl) =>
    _CompleteView(ctrl: ctrl);

class _CompleteView extends StatefulWidget {
  final LinkingController ctrl;
  const _CompleteView({required this.ctrl});

  @override
  State<_CompleteView> createState() => _CompleteViewState();
}

class _CompleteViewState extends State<_CompleteView>
    with SingleTickerProviderStateMixin {
  // Top of this view on the screen, measured after the first frame.
  final _areaKey = GlobalKey();
  double? _areaTop;
  void _measureArea() {
    final box = _areaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    if (_areaTop == null || (top - _areaTop!).abs() > 1) setState(() => _areaTop = top);
  }

  late final AnimationController _burstCtrl;
  late final List<_Particle> _particles;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _saveRepository());

    // 2026-08-09: first-run completion was a quiet 64px outline icon and
    // a 20px heading - user's own words, "not a very clear win... a
    // successful setup is THE major milestone." This is the one moment
    // in the whole app that deserves to feel unmistakably like an
    // achievement, not just another status screen. No new package added
    // for this (particle burst is a plain CustomPainter) - every native
    // dependency this session has cost real build-pipeline days, not
    // worth the risk for a one-off animation.
    HapticFeedback.heavyImpact();
    final rand = math.Random();
    _particles = List.generate(16, (_) {
      final angle = rand.nextDouble() * 2 * math.pi;
      final distance = 60 + rand.nextDouble() * 50;
      return _Particle(
        angle: angle,
        distance: distance,
        color: [kGreen, kStar, Colors.amber][rand.nextInt(3)],
        size: 4 + rand.nextDouble() * 5,
      );
    });
    _burstCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
  }

  @override
  void dispose() {
    _burstCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveRepository() async {
    final provider = context.read<RepositoryProvider>();
    final ctrl = widget.ctrl;
    final alreadySaved = provider.repos.any(
      (r) =>
          r.remoteHost == ctrl.desktopIp && r.remotePath == ctrl.bareRepoPath,
    );
    if (alreadySaved) {
      // 2026-08-20: real gap, found while adding multi-repo support -
      // this used to silently no-op with zero feedback when the exact
      // same desktop+bare-repo combo was already linked (the download
      // above still ran in full either way, just the new DB record got
      // dropped) - confusing, looked like a successful new link that
      // quietly did nothing. Now says so explicitly. Real fix for the
      // underlying case (wanting a second vault to sync to a different
      // repo) is Settings -> Git bare repo path, set before linking.
      if (mounted) {
        ScaffoldMessenger.of(context).showTopBar(
          SnackBar(
            backgroundColor: kSurface,
            content: Text(
              'A vault is already linked to this exact desktop + bare '
              'repo - nothing new was added. To link a genuinely '
              'different vault, set a different Git bare repo path in '
              'Settings first.',
              style: TextStyle(color: kStar, fontSize: 14),
            ),
            duration: const Duration(seconds: 6),
          ),
        );
      }
      return;
    }

    final vaultPath = ctrl.pickedVaultPath;
    final vaultBookmark = ctrl.pickedVaultBookmark;
    // 2026-09-04: real bug, live - "app setup complete... the app
    // returned to the main welcome page" with zero warning. This check
    // was written for one expected case (kIsWeb, no native picker ever
    // ran) but returned silently for ANY null, on every platform - so a
    // real device somehow reaching this screen without a saved vault
    // pick (root cause still unconfirmed - not reproduced live, no
    // reset() path found that explains it) discarded the entire
    // pairing with nothing to show for it. HomeScreen's own
    // repos.isEmpty check then silently bounces back to Welcome,
    // reading as if setup never happened at all. Web keeps its real,
    // expected no-op; every other platform now says so instead of
    // vanishing.
    if (kIsWeb) return;
    if (vaultPath == null || vaultBookmark == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showTopBar(
          SnackBar(
            backgroundColor: kSurface,
            content: Text(
              "Setup finished, but your vault folder wasn't saved - "
              'please try pairing again.',
              style: TextStyle(color: kStar, fontSize: 14),
            ),
            duration: const Duration(seconds: 8),
          ),
        );
      }
      return;
    }

    // 2026-09-04 follow-up: the null-check above only covers ONE way
    // this can fail - real device testing (sideloaded the exact commit
    // with that fix, still silently dropped to Welcome with zero
    // message) proved something else, not that check, is the actual
    // culprit here. addRepository() below does a real database write
    // with nothing catching a failure - an uncaught exception in this
    // addPostFrameCallback just vanishes (Flutter logs it to a console
    // no sideloaded user has attached), leaving repos.isEmpty true and
    // HomeScreen bouncing straight back to Welcome, indistinguishable
    // from setup never having run at all. Wrapping the whole save so
    // ANY failure here - not just the one case already known about -
    // becomes a visible message instead of another silent vanish.
    try {
      await provider.addRepository(Repository(
        // 2026-08-14: was hardcoded to the literal generic string
        // "PKM_vault" regardless of which vault was linked - the
        // app-bar status widget (_AppBarRepoStatus) displays this as
        // the vault's name, so every repo looked identical and there
        // was no way to tell which vault was actually connected. Now
        // uses the real vault folder name, same pattern already used
        // correctly for obsidianVaultPath below.
        name: vaultPath.split('/').last,
        remoteHost: ctrl.desktopIp,
        remoteUser: ctrl.desktopUser,
        remotePath: ctrl.bareRepoPath,
        remotePort: ctrl.sshPort,
        localPath: vaultPath,
        vaultBookmark: vaultBookmark,
        // 2026-08-15: was hardcoded to literal "Localsync" - same stale
        // assumption fixed in the display text and deep link earlier,
        // just missed here. Display-only field (see repository.dart),
        // but still wrong for anyone who typed a different vault name.
        // 2026-08-27: a Tier 0 genericFolder repo has no $kNoteAppName
        // container at all - "On My iPhone/$kNoteAppName/..." would be an
        // actively wrong claim about where the folder lives, not just an
        // unused display string, so this branches on ctrl.syncMode.
        obsidianVaultPath: ctrl.syncMode == SyncMode.genericFolder
            ? vaultPath.split('/').last
            : 'On My iPhone/$kNoteAppName/${vaultPath.split('/').last}',
        autoSync: true,
        status: SyncStatus.ok,
        lastSync: DateTime.now(),
        syncMode: ctrl.syncMode,
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showTopBar(
          SnackBar(
            backgroundColor: kSurface,
            content: Text(
              'Setup finished, but saving failed: $e\n'
              'Please try pairing again.',
              style: TextStyle(color: kStar, fontSize: 13),
            ),
            duration: const Duration(seconds: 10),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 2026-08-15: this screen just grew a real checklist + swipe row on
    // top of the burst animation and text that were already here -
    // wrapped in scroll now (matches _ParkedView's pattern) so shorter
    // phones don't hit a layout overflow instead of just scrolling.
    // 2026-08-17: real device feedback - the final swipe control was
    // sitting below the fold, and the swipe gesture didn't register
    // until scrolled into view (a real usability bug, not just
    // cosmetic - the primary action was effectively unreachable at a
    // glance). Shrunk the checkmark/burst area and outer vertical
    // padding so the whole screen fits without scrolling on a normal
    // phone - this was the one area with real slack to give back.
    // 2026-10-06: Kevin - "Your notes have arrived! This is not centered, rather
    // is too low down ... I want the tick above the centered text". The heading
    // sits at the screen's vertical middle, the tick right above it, everything
    // else below (that part scrolls on small phones).
    final Widget tick = SizedBox(
            width: 100,
            height: 100,
            child: AnimatedBuilder(
              animation: _burstCtrl,
              builder: (_, __) => CustomPaint(
                painter: _BurstPainter(
                  particles: _particles,
                  progress: _burstCtrl.value,
                ),
                child: Center(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 700),
                    curve: Curves.elasticOut,
                    builder: (_, scale, child) =>
                        Transform.scale(scale: scale, child: child),
                    child: Icon(Icons.check_circle, color: kGreen, size: 50),
                  ),
                ),
              ),
            ),
          );
    final Widget heading =
          // 2026-08-16: emoji replaced with the same success gif used
          // for the final swipe control below - decorative, always
          // playing (not gated behind a trigger like the swipe gifs,
          // there's no gesture here to wait for).
          // 2026-10-06: never wider than the screen - shrinks to fit narrow phones.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 2026-08-28: real feedback, live - this heading was
              // hardcoded regardless of mode, even though the body text
              // right below it already correctly said "files" for Tier
              // 0 (see the syncMode ternary a few lines down) - same
              // class of bug already fixed there, just missed here.
              Text(
                  widget.ctrl.syncMode == SyncMode.genericFolder
                      ? 'Your files have arrived!'
                      : 'Your notes have arrived!',
                  style: TextStyle(
                      color: kStar, fontSize: 28, fontWeight: FontWeight.w800)),
              const SizedBox(width: 10),
              // 2026-08-20: "the timing leaves the standing dog jumping
              // in the air, the loop would be better if the standing
              // dog was pausing on the ground" - the file's own baked
              // timing (110ms per frame, except a 450ms hold on frame
              // 5) gives its longest pause to frame 5, a jump/lean pose
              // right before the loop wraps back to frame 0's stand.
              // Frames alternate stand (0,2,4) / jump (1,3,5) - moving
              // the long hold onto frame 4 (the last stand pose) and
              // shrinking frame 5 to a brief flash makes the loop read
              // as resting on the ground, not airborne, without
              // touching the actual artwork.
              const ControllableGif(
                assetPath: 'assets/gifs/dog_success_stand.gif',
                playing: true,
                height: 40,
                frameDurationOverrides: {
                  4: Duration(milliseconds: 700),
                  5: Duration(milliseconds: 50),
                },
              ),
            ],
          ),
          );
    final List<Widget> rest = [
          // 2026-09-24: the "where" reminder - see BackupReminderCard.
          if (widget.ctrl.lastVaultBackupRelPath != null) ...[
            const SizedBox(height: 14),
            BackupReminderCard(
                backupRelPath: widget.ctrl.lastVaultBackupRelPath!),
          ],
          // 2026-09-30: "Your notes have been downloaded into <vault>" gone
          // - the heading above already says it (user: "verbose").
          const SizedBox(height: 16),
          // 2026-08-28: the whole "Finish up in Obsidian" section below
          // (trust-plugins prompt, indexing wait, community-plugins
          // skip) only makes sense for an actual Obsidian vault - a
          // Tier 0 generic-folder user has nothing to finish inside
          // Obsidian, and may not have it installed at all, so this
          // entire block is skipped for that mode rather than just
          // reworded. Falls straight to the leave-setup swipe below.
          // 2026-10-02: user - "3.x is not needed for existing vaults" - an
          // existing vault was already opened (and trusted) in Obsidian.
          if (widget.ctrl.syncMode != SyncMode.genericFolder &&
              !widget.ctrl.linkExisting) ...[
            // 2026-08-15: real device feedback - reaching this screen and
            // tapping OPEN OBSIDIAN used to hand the user off with zero
            // guidance for what happens next inside Obsidian. Confirmed
            // live: because the clone just brought in the desktop vault's
            // real .obsidian/plugins/ folder, Obsidian shows a one-time
            // "trust this vault's plugins" prompt before it'll index -
            // this never appeared on page 3's empty, plugin-free vault,
            // only here, after real content exists. Wording below is the
            // exact on-screen text from the live run (also matches the
            // user's own older sync research - "Trust author and enable
            // plugins" - which flagged this same step in other contexts,
            // just never mapped onto this specific screen before now).
            Text('Finish up in Obsidian:',
                style: TextStyle(
                    color: kStar, fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            // 2026-08-15: expanded to include the two swipe actions
            // themselves (3.0, 3.5) and the background-switch back to
            // Localsync (3.4) per explicit direction, so the checklist is
            // a complete, self-contained record of every physical action
            // in the sequence - not just the three that happen inside
            // Obsidian. 3.0 (OPEN OBSIDIAN) is now embedded directly in
            // the checklist as a real swipe-up gesture, same as page 3's
            // 1.1, instead of a separate button below.
            // 2026-08-18: "3.5 swipe, delete" - dropped the trailing
            // checklist line entirely, matching page 2's I'VE CREATED IT
            // (no checklist line at all for the confirm action, just the
            // standalone gif control below).
            StepChecklist(
              key: const ValueKey(3),
              groupNumber: 3,
              startIndex: 0,
              swipeActions: {0: widget.ctrl.openObsidianNow},
              steps: const [
                '@localsync swipe up to open $kNoteAppName',
                '@obsidian tap Trust author and enable plugins',
                // 2026-09-29: the user's wording, verbatim.
                '@obsidian Community plugins, tap X to set up later',
                '@phone switch back to the LocalSync app',
              ],
            ),
            // 2026-09-30: the "Indexing vault may show again" note is gone -
            // a normal start is a few minutes, and the repeats were
            // LocalSync's own backup copies (fixed, kFullBackupsFolder).
            const SizedBox(height: 16),
          ],
          Center(
            // 2026-08-18: "bottom needs the same progress_person/dog
            // and when swiped the progress_running.gif takes over" -
            // same asset pair as page 2's I'VE CREATED IT, for
            // consistency between the two confirm actions. _leaveSetup,
            // not a bare pop - see this file's header comment for the
            // black-screen crash this fixes.
            child: SwapGifSwipeConfirm(
              animatedAssetPath: 'assets/gifs/progress_running.gif',
              onConfirm: () => _leaveSetup(context),
            ),
          ),
    ];
    // 2026-10-06: Kevin - "Only when fits, minimal user interaction is a higher
    // priority, so users should not have to move the screen to swipe". Centred
    // only when there's no "Finish up in Obsidian" checklist (existing vault,
    // plain files); a first vault keeps everything from the top so the final
    // swipe stays on screen without scrolling.
    final centred = widget.ctrl.syncMode == SyncMode.genericFolder || widget.ctrl.linkExisting;
    if (!centred) {
      return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [tick, const SizedBox(height: 8), heading, ...rest],
        ),
      );
    }
    // 2026-10-06: Kevin - "I see no change" (Existing vault). The middle of
    // this area sits below the screen's middle (header + progress bar above
    // it), so the heading still looked low. Centred on the whole screen now:
    // the area's top is measured once, then the space above the tick is sized
    // so the heading's middle lands on the screen's middle.
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _measureArea(); });
    final screenH = MediaQuery.sizeOf(context).height;
    const headingHalf = 22.0, tickH = 100.0, pad = 16.0;
    final above = _areaTop == null ? null : (screenH / 2 - _areaTop! - pad - headingHalf - tickH - 8).clamp(0.0, screenH);
    return Padding(
      key: _areaKey,
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: pad),
      child: Column(
        children: [
          if (above == null) const Spacer() else SizedBox(height: above),
          Padding(padding: const EdgeInsets.only(bottom: 8), child: tick),
          heading,
          Expanded(child: SingleChildScrollView(child: SizedBox(width: double.infinity, child: Column(children: rest)))),
        ],
      ),
    );
  }
}

class _Particle {
  final double angle;
  final double distance;
  final Color color;
  final double size;
  const _Particle({
    required this.angle,
    required this.distance,
    required this.color,
    required this.size,
  });
}

class _BurstPainter extends CustomPainter {
  final List<_Particle> particles;
  final double progress; // 0..1
  const _BurstPainter({required this.particles, required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    // Ease-out so particles decelerate outward, and fade in the back half.
    final travel = Curves.easeOut.transform(progress);
    final opacity = (1 - progress).clamp(0.0, 1.0);
    for (final p in particles) {
      final offset = Offset(
        center.dx + math.cos(p.angle) * p.distance * travel,
        center.dy + math.sin(p.angle) * p.distance * travel,
      );
      final paint = Paint()..color = p.color.withValues(alpha: opacity);
      canvas.drawCircle(offset, p.size * (1 - progress * 0.4), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BurstPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

// ── Failed ─────────────────────────────────────────────────────────────────────

// 2026-09-28: user - notes on only one device: say what will happen in
// plain words, promise nothing is deleted (both sides are fully copied
// first). user: linking IS the fix for "only one copy" - so the screen
// encourages it, and suggests a third copy of their own. Continue links;
// Cancel stops with nothing changed.
class _ConfirmLinkView extends StatelessWidget {
  final LinkingController ctrl;
  const _ConfirmLinkView({required this.ctrl});

  @override
  Widget build(BuildContext context) {
    final c = ctrl.linkCounts;
    if (c == null) return const SizedBox.shrink();
    final onPhone = c.phone > 0;
    final n = onPhone ? c.phone : c.desktop;
    final from = onPhone ? 'this phone' : 'your desktop';
    final to = onPhone ? 'your desktop' : 'this phone';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your notes are only on ${onPhone ? 'this phone' : 'your desktop'}',
              style: TextStyle(color: kStar, fontSize: 20, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          Text('${from[0].toUpperCase()}${from.substring(1)} has $n notes. '
              '${to[0].toUpperCase()}${to.substring(1)} has none.\n\n'
              'Linking copies them to $to, so they\'ll be on both - '
              'a second copy. Nothing is deleted: both sides are fully '
              'copied first.',
              style: TextStyle(color: kStar, fontSize: 15, height: 1.5)),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.shield_outlined, color: kGreen, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    'Good move - one copy is easy to lose. For extra safety, '
                    'keep a third copy on a USB stick or another drive.',
                    style: TextStyle(color: kTextDim, fontSize: 13, height: 1.5)),
              ),
            ],
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: kGreen,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 14)),
              onPressed: () => ctrl.answerLink(true),
              child: const Text('CONTINUE',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => ctrl.answerLink(false),
              child: Text('CANCEL', style: TextStyle(color: kStar)),
            ),
          ),
        ],
      ),
    );
  }
}

class _FailedView extends StatefulWidget {
  final LinkingController ctrl;
  const _FailedView({required this.ctrl});

  @override
  State<_FailedView> createState() => _FailedViewState();
}

class _FailedViewState extends State<_FailedView> {
  final _discovery = DiscoveryService();
  bool _discovering = false;

  // 2026-08-23: real feedback, live - "why should I go setting up IP
  // addresses... this is way too complicated for new users." Real gap:
  // auto-discovery (mDNS) already existed, but only in Settings, never
  // surfaced at the actual point of failure during setup - a user
  // hitting connectionRefused had no way to know it existed at all.
  // This runs the same DiscoveryService Settings already uses, and on
  // success updates the IP AND retries setup automatically - no
  // terminal command, no manually reading an IP address, ever, for the
  // common case where the desktop is genuinely reachable and just
  // advertising via mDNS.
  Future<void> _findAndRetry() async {
    setState(() => _discovering = true);
    // 2026-09-01: real bug - this is a SECOND call site for discovery,
    // separate from settings_screen.dart's _findDesktop() (which
    // already got the same-day failsafe fix). Missed applying it here
    // too - this is the button actually shown right on a failed
    // pairing attempt, more likely where "still forever" was really
    // coming from than the Settings screen version.
    final ip = await Future.any([
      _discovery.findDesktopIp(),
      Future.delayed(const Duration(seconds: 5), () => null),
    ]);
    if (!mounted) return;
    setState(() => _discovering = false);
    if (ip == null) {
      // 2026-08-23: real feedback, live - "the desktop won't be found
      // if the hotspot isn't turned on or the USB cable isn't plugged
      // in - what's the plan for that?" No software fix exists for a
      // connection that doesn't exist yet - that's a real prerequisite,
      // not a gap. What was fixable: "check it's on the same network"
      // was vague. Names the two actual things to check instead.
      ScaffoldMessenger.of(context).showTopBar(
        SnackBar(
          backgroundColor: kSurface,
          content: Text(
            'No desktop found - check your phone\'s hotspot is on, or a '
            'USB cable is plugged in between phone and desktop, then '
            'try again',
            style: TextStyle(color: kStar, fontSize: 14),
          ),
          duration: const Duration(seconds: 5),
        ),
      );
      return;
    }
    widget.ctrl.updateDesktopIp(ip);
    widget.ctrl.startLinking();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.ctrl;
    final failure = ctrl.lastFailure!;
    final isPairingFailure = failure.error == LinkingError.pairingNotComplete ||
        failure.error == LinkingError.sshAuthFailed;
    // 2026-09-01: real feedback - tapping the mode-switch link on a
    // never-paired phone (true after every delete+reinstall test cycle)
    // correctly lands here with pairingNotComplete, but "Something
    // stopped" + a red WHAT HAPPENED card reads like an error - this
    // isn't one, it's just the normal first pairing step. sshAuthFailed
    // stays on the alarming framing - that one IS a real problem (a
    // previously-installed key got rejected).
    final isFirstTimePairing = failure.error == LinkingError.pairingNotComplete;

    // 2026-08-16: "drag only in bottom left corner, not possible on
    // entire screen?" - reported three times running a Row/Column/
    // Expanded-based layout, including after wrapping the trigger in
    // SizedBox.expand. Rather than keep guessing at which loose
    // constraint in that chain wasn't resolving to the real available
    // space, the pairing-failure branch is rebuilt around a Stack: the
    // drag canvas is a Positioned.fill BACKGROUND layer (guaranteed to
    // receive the Stack's true resolved size), diagnostic text is
    // pinned to the top, CANCEL pinned to the bottom - both float over
    // the canvas rather than competing with it for space in a Column.
    final diagnostics = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        Text(isFirstTimePairing ? 'Let\'s pair your phone' : 'Something stopped',
            style: TextStyle(
                color: kStar, fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 20),

        // What happened
        if (!isFirstTimePairing) ...[
          DiagCard(
            label: 'WHAT HAPPENED',
            text: failure.diagnosis,
            accent: Colors.redAccent,
          ),
          const SizedBox(height: 12),
        ],

        // 2026-08-16: "I just told you text is verbose and to use
        // infographics for workflow processes" - for the pairing
        // failures, the fix is the drag graphic directly below, so a
        // text card spelling out "drag the key into the lock" on top of
        // it was pure redundancy. Dropped the card, replaced with a
        // plain arrow pointing straight at the thing to do - zero
        // reading required. Other failure types keep the text card
        // since there's no graphic answering them.
        if (!isPairingFailure) ...[
          // 2026-08-21: same fix as home_screen.dart's sync-error
          // dialog - "check all text which is verbose, change to point
          // form" - these resolution strings are already one point per
          // line, DiagCard just wasn't presenting them as a list.
          DiagCard(
            label: 'HOW TO FIX IT',
            text: failure.resolution,
            accent: kGreen,
            icon: Icons.lightbulb_outline,
            bulleted: true,
          ),
          // 2026-08-23: real feedback, live - manual IP steps are the
          // fallback now, not the only option. Auto-discovery does the
          // whole thing (find + retry) in one tap for the common case
          // where the desktop is genuinely reachable and advertising.
          if (failure.error == LinkingError.connectionRefused) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _discovering ? null : _findAndRetry,
                icon: _discovering
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: kGreen),
                      )
                    : Icon(Icons.wifi_find, color: kGreen, size: 18),
                label: Text(
                    _discovering
                        ? 'LOOKING FOR DESKTOP…'
                        : 'FIND DESKTOP AUTOMATICALLY',
                    style: TextStyle(
                        color: kGreen,
                        fontSize: 13,
                        fontWeight: FontWeight.w700)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: kGreen),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            // 2026-09-01: real feedback - "SSH enabling needs basic
            // simple steps for users to setup." These steps only ever
            // lived in docs/desktop-setup.md, which nobody installing
            // from the App Store reads. connectionRefused is exactly
            // the failure someone with SSH off would hit, so the steps
            // belong right here, not just in a repo doc.
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: TextButton.icon(
                onPressed: () => _showSshHelp(context),
                icon: Icon(Icons.help_outline, color: kTextMid, size: 16),
                label: Text('How do I turn on SSH on my desktop?',
                    style: TextStyle(color: kTextMid, fontSize: 13)),
              ),
            ),
          ],
        ] else ...[
          const SizedBox(height: 4),
          Center(
            child: Icon(Icons.keyboard_arrow_down_rounded,
                color: kGreen, size: 32),
          ),
        ],

        if (failure.debugDetail != null &&
            failure.debugDetail!.trim().isNotEmpty) ...[
          const SizedBox(height: 12),
          DiagCard(
            label: 'RAW ERROR (TEMPORARY DIAGNOSTIC)',
            text: failure.debugDetail!,
            accent: Colors.redAccent,
            maxLength: 300,
          ),
        ],
      ],
    );

    final cancelButton = Center(
      child: TextButton(
        onPressed: () => _leaveSetup(context),
        child: Text('CANCEL',
            style: TextStyle(color: kTextDim, fontSize: 11, letterSpacing: 1)),
      ),
    );

    if (!isPairingFailure) {
      // No drag graphic involved for this failure type - plain scrolling
      // content is enough, same shape as before this rework.
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(child: SingleChildScrollView(child: diagnostics)),
            const SizedBox(height: 32),
            // 2026-08-16: TRY AGAIN (re-runs the whole 8-step setup
            // sequence) only makes sense for failures unrelated to
            // pairing - direct feedback that showing it alongside PAIR
            // NOW was confusing, and correctly so: retrying setup
            // without pairing first here would just fail the same way
            // again.
            //
            // 2026-08-30: real device bug - "cancel doesn't let me try a
            // different folder, takes me to FILE SYNC SETUP 1.1-1.11 for
            // opening Obsidian." This always called startLinking() (the
            // Obsidian-vault-from-scratch entry point) regardless of
            // which mode actually failed - a Tier 0 "FILE SYNC SETUP"
            // (genericFolder) failure got silently switched into the
            // Obsidian checklist on retry, since startLinking()'s own
            // _reset() sets _syncMode back to obsidianVault and nothing
            // sets it back. Reading ctrl.syncMode HERE, before either
            // start method's _reset() call wipes it, and re-entering
            // through the matching entry point instead.
            _PrimaryButton(
              label: 'TRY AGAIN',
              onPressed: ctrl.syncMode == SyncMode.genericFolder
                  ? ctrl.startLinkingGenericFolder
                  : ctrl.startLinking,
            ),
            const SizedBox(height: 12),
            cancelButton,
          ],
        ),
      );
    }

    // 2026-08-15: "I want to use the images to drag for the pair now" -
    // PAIR NOW replaced with the same drag-the-key gesture used inside
    // PairingScreen itself. No real async work here (just a
    // navigation), so onConfirm is a no-op and the actual push happens
    // in onSettled, once the drag/glow animation has genuinely finished
    // playing - same onSettled contract as GifSwipeTrigger/CommitScreen,
    // so the transition never cuts the animation off mid-flight.
    //
    // 2026-08-16: "messed up with images now over the top area with
    // text" - a Positioned.fill canvas vertically centered in the whole
    // screen inevitably overlapped the diagnostic text pinned above it,
    // since nothing reserved that space. ContentAboveDragCanvas measures
    // the real content (and CANCEL) height and positions the canvas
    // exactly between them instead of guessing a fixed offset.
    //
    // 2026-08-16, follow-up: the SingleChildScrollView here was the real
    // bug behind "images are way down the bottom of the page... keyboard
    // appears and now I can't see the phonekey image... unable to
    // progress" on PairingScreen's identical setup - SingleChildScrollView
    // fills whatever height it's given rather than shrink-wrapping to its
    // child, so the measured "content height" was tracking the available
    // screen height (which shrinks with the keyboard) instead of the
    // actual short diagnostic text. Plain Padding, no ScrollView.
    //
    // 2026-08-23: briefly replaced with a plain tap button, reverted
    // same day - "stop changing my nice design... return the phonelock
    // dragging to the laptoplock." Restored verbatim from git history.
    // autoResumeSetup: true kept in onSettled below - a real, separate
    // fix (no repeated setup after pairing succeeds) added after this
    // code was first written, unrelated to drag-vs-button.
    return ContentAboveDragCanvas(
      canvas: KeyPairingTrigger(
        runningLabel: 'OPENING PAIRING…',
        onConfirm: () async {},
        // 2026-08-20: real bug, found live - this used to hardcode
        // '172.20.10.11' independently of ctrl.desktopIp, so a user
        // who'd corrected their address via the new Desktop IP setting
        // (home_screen.dart) would still hit this stale value here on
        // retry. ctrl is already the live LinkingController - use its
        // real, current values instead of a second, disconnected copy.
        onSettled: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PairingScreen(
              desktopUser: ctrl.desktopUser,
              desktopIp: ctrl.desktopIp,
              autoResumeSetup: true,
            ),
          ),
        ),
      ),
      content: Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        child: diagnostics,
      ),
      bottomPinned: Padding(
        padding: const EdgeInsets.all(20),
        child: cancelButton,
      ),
    );
  }
}

// 2026-08-20: _DiagCard moved to widgets/diag_card.dart (as DiagCard, no
// underscore) so home_screen.dart's sync-error dialog can share the
// exact same labeled-card layout instead of dumping one undifferentiated
// block of text.

// ── Pulsing dots ───────────────────────────────────────────────────────────────

class _PulsingDots extends StatefulWidget {
  const _PulsingDots();

  @override
  State<_PulsingDots> createState() => _PulsingDotsState();
}

class _PulsingDotsState extends State<_PulsingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) => Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final phase = (_ctrl.value - i * 0.2).clamp(0.0, 1.0);
          final scale = 0.4 + 0.6 * math.sin(phase * math.pi);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            child: Transform.scale(
              scale: scale,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: kGreen,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          );
        }),
      ),
    );
  }
}

// ── Primary button ─────────────────────────────────────────────────────────────

// ── Device glyph (pictogram for source/destination) ──────────────────────────────

// ── Scope checklist row ──────────────────────────────────────────────────────

class _ScopeRow extends StatelessWidget {
  final String label;
  const _ScopeRow({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // 2026-08-25: 15 -> 13, matching the shield/clock rows below -
          // same "only a few shades and colours, for consistency" pass.
          Text(label, style: TextStyle(color: kTextMid, fontSize: 13)),
          Icon(Icons.check_circle_rounded, color: kGreen, size: 20),
        ],
      ),
    );
  }
}

// 2026-08-29: real feedback, live - one row of the tap-to-reveal password
// info shown under "2. DESKTOP PASSWORD"'s shield icon (see build() above).
class PasswordInfoRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String text;
  // 2026-09-17: real ask, live - the discarded-password row wanted a
  // looping animated effect (ExplodingLetter), not a static icon.
  // Takes precedence over `icon` when given, same "widget beats
  // IconData" precedence _DeviceGlyph's svgAsset already uses below -
  // `icon` stays required so every other row (still plain icons) needs
  // no changes.
  final Widget? iconWidget;
  const PasswordInfoRow({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.text,
    this.iconWidget,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        iconWidget ?? Icon(icon, color: iconColor, size: 15),
        const SizedBox(width: 8),
        Expanded(
          child: Text(text,
              style: TextStyle(color: kTextMid, fontSize: 12.5, height: 1.3)),
        ),
      ],
    );
  }
}

class _DeviceGlyph extends StatelessWidget {
  final IconData? icon;
  // 2026-08-20: desktop glyph now uses pairing_laptop_plain.svg (same
  // body as the pairing screen's keyway lock, just without the cut -
  // this view isn't about key-pairing specifically) instead of the
  // generic Icons.computer_rounded, for visual consistency with the
  // rest of the pairing flow. svgAsset takes precedence over icon when
  // both are given - icon stays supported for callers that don't have
  // a custom asset (the vault side, still Icons.folder_rounded or
  // similar).
  final String? svgAsset;
  final String label;
  final String caption;
  final bool accent;
  final double width;
  final double iconSize;
  final Animation<double>? pulse;
  final bool hovering;
  // 2026-08-24: "text needs to stay level between glyphs" - iconSize
  // used to drive both the actual rendered SVG size AND the reserved
  // slot height above the label, so shrinking one glyph's icon (the
  // phone-key, to fit its lock) also pulled its label up out of line
  // with the other glyph's label. svgSize/iconTopPad let the *rendered*
  // icon be smaller and offset within a slot that's still iconSize
  // tall, so label position stays identical across differently-sized
  // icons.
  final double? svgSize;
  final double iconTopPad;
  const _DeviceGlyph({
    this.icon,
    this.svgAsset,
    required this.label,
    required this.caption,
    this.accent = false,
    this.width = 140,
    this.iconSize = 56,
    this.pulse,
    this.hovering = false,
    this.svgSize,
    this.iconTopPad = 0,
  }) : assert(icon != null || svgAsset != null,
            'must provide either icon or svgAsset');

  @override
  Widget build(BuildContext context) {
    // 2026-08-11: "images and text too small, plenty of space to
    // enlarge" - real device review. width/iconSize now computed
    // responsively by the caller ("enlarge to max size so still fitting
    // in left right phone edges") instead of a fixed guess.
    // 2026-08-11 (second pass): label color was inconsistent - the
    // accent (vault) glyph's label rendered kStar (near-white) while
    // the desktop glyph's rendered kTextMid (grey). Label now always
    // kTextMid; accent still differentiates the icon color only.
    // 2026-08-11 (third pass): "text colours aren't the same" persisted
    // even after that fix - root cause was the pulse animation wrapping
    // the *whole* glyph (icon+label+caption) in a fading Opacity, so
    // the desktop side visibly washed out relative to the solid vault
    // side despite using the identical color value. Pulse now wraps
    // only the icon. Icon also always sits in a matching padding box so
    // both glyphs have identical layout heights regardless of
    // drop-target hover state - fixes the "notebook image isn't the
    // same height as desktop" report.
    // 2026-08-17: hover cue switched from a green border to the same
    // pulsing glow (PulsingGlow) the pairing screen's lock uses once
    // the key seats, so the two "something just connected" moments in
    // the app read as the same effect.
    final color = accent ? kGreen : kTextDim;
    final renderSize = svgSize ?? iconSize;
    Widget iconWidget = svgAsset != null
        ? SvgPicture.asset(svgAsset!, width: renderSize, height: renderSize)
        : Icon(icon, size: renderSize, color: color);
    if (pulse != null) {
      iconWidget = AnimatedBuilder(
        animation: pulse!,
        builder: (_, child) => Opacity(
          opacity: 0.6 + (pulse!.value * 0.4),
          child: child,
        ),
        child: iconWidget,
      );
    }
    return SizedBox(
      width: width,
      child: Column(
        children: [
          SizedBox(
            height: iconSize + 16,
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: EdgeInsets.only(top: iconTopPad),
                child: PulsingGlow(
                  active: hovering,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: iconWidget,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(label,
              style: TextStyle(
                  color: kTextMid, fontSize: 15, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(caption,
              style: TextStyle(color: kTextMid, fontSize: 14),
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}

// ── Primary button ─────────────────────────────────────────────────────────────

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;
  const _PrimaryButton({required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: kGreen,
          foregroundColor: kVoid,
          padding: const EdgeInsets.symmetric(vertical: 18),
          shape: const RoundedRectangleBorder(),
          textStyle: const TextStyle(
              fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 2),
        ),
        child: Text(label),
      ),
    );
  }
}

// 2026-09-24: real ask, live - "users will pick wrong paths and sync
// might wipe their data... customers need a prompt informing them their
// data is backed up before, then a reminder after where." From
// LinkingController's read-only look inside the picked folder:
//  - Obsidian's own folder with no vault yet (new install) -> create one
//  - the folder HOLDING vaults (picked "Obsidian", not a vault) -> pick
//    one; no "use it anyway", this is exactly the mistake to stop
//  - a folder with files -> they're copied to LocalSync/Vault Backup
//    first, nothing deleted; Continue or Cancel
// The "where" reminder after success is BackupReminderCard.
@visibleForTesting
Future<bool> confirmVaultFolder(BuildContext context, VaultFolderCheck check,
    {Future<void> Function()? onOpenObsidian,
    VoidCallback? onShowSteps}) async {
  // 2026-10-06: Kevin - "Backed up first ... small and the background shows,
  // creating noise and eye bleed". Every prompt here now hides the screen
  // behind it (solid background), is nearly full width, with bigger text.
  // 2026-09-24: "eyes are bleeding from overwhelming text... add svg
  // imagery and be less verbose." Each case is a picture of the folders
  // (FolderRouteView) plus one short line, not a paragraph.
  final route = filesAppRoute(check.absolutePath);
  final here = crumbsFromRoute(route);

  Widget body(String line, List<Crumb> crumbs) => SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Transform.scale(
                scale: 1.25,
                alignment: Alignment.topLeft,
                child: FolderRouteView(crumbs)),
            SizedBox(height: 14 + crumbs.length * 22 * 0.25),
            Text(line,
                style: TextStyle(color: kTextMid, fontSize: 16, height: 1.4)),
          ],
        ),
      );

  Future<void> info(String title, Widget content, List<Widget> actions) =>
      showDialog<void>(
        context: context,
        barrierColor: kVoid,
        builder: (_) => AlertDialog(
          backgroundColor: kSurface,
          insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
          title: Text(title, style: TextStyle(color: kStar, fontSize: 20)),
          content: content,
          actions: actions,
        ),
      );

  if (check.isObsidianTopFolderWithNoVault) {
    await info(
      'No vault yet',
      body('Create a vault in Obsidian, then pick it here.', [
        ...here.take(here.length - 1),
        Crumb(here.last.label, CrumbKind.wrong),
        const Crumb('your new vault', CrumbKind.vault),
      ]),
      [
        Builder(
            builder: (c) => TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: Text('PICK AGAIN', style: TextStyle(color: kTextDim)),
                )),
        if (onShowSteps != null)
          Builder(
              builder: (c) => TextButton(
                    onPressed: () {
                      Navigator.pop(c);
                      onShowSteps();
                    },
                    child: Text('SHOW STEPS',
                        style: TextStyle(color: kGreen)),
                  )),
        if (onOpenObsidian != null)
          Builder(
              builder: (c) => TextButton(
                    onPressed: () {
                      Navigator.pop(c);
                      onOpenObsidian();
                    },
                    child: Text('OPEN OBSIDIAN',
                        style: TextStyle(
                            color: kGreen, fontWeight: FontWeight.w700)),
                  )),
      ],
    );
    return false;
  }

  // 2026-10-06: user - users can't be sure whether to pick "Obsidian" or
  // "Obsidian/<vault>"; Files screens change with iOS versions, so the
  // folder picked is checked instead of explaining the screens. Approved
  // mockup: amber warning title, picked folder crossed out, the vault in
  // green with "pick this one".
  if (check.looksLikeParentOfVaults) {
    final one = check.childVaults.length == 1;
    await showDialog<void>(
      context: context,
      barrierColor: kVoid,
      builder: (_) => AlertDialog(
        backgroundColor: kSurface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: Colors.amber)),
        title: Row(children: [
          const Icon(Icons.warning_amber_rounded,
              color: Colors.amber, size: 26),
          const SizedBox(width: 10),
          Expanded(
            child: Text("That's the ${check.folderName} folder",
                style: TextStyle(color: kStar, fontSize: 20)),
          ),
        ]),
        content: body(
            one
                ? 'Swipe up again, open "${check.folderName}", tap "${check.childVaults.first}", then Open.'
                : 'Swipe up again, open "${check.folderName}", tap your vault, then Open.',
            [
              ...here.take(here.length - 1),
              Crumb(here.last.label, CrumbKind.wrong, note: 'you picked'),
              for (final v in check.childVaults)
                Crumb(v, CrumbKind.vault,
                    depth: here.length, note: one ? 'pick this one' : null),
            ]),
        actions: [
        Builder(
            builder: (c) => TextButton(
                  onPressed: () => Navigator.pop(c),
                  child: Text('PICK AGAIN',
                      style: TextStyle(
                          color: kGreen, fontWeight: FontWeight.w700)),
                )),
        ],
      ),
    );
    return false;
  }

  final go = await showDialog<bool>(
    context: context,
    barrierColor: kVoid,
    builder: (dialogCtx) => AlertDialog(
      backgroundColor: kSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      title: Text('Backed up first',
          style: TextStyle(color: kStar, fontSize: 20)),
      content: body('Nothing is deleted.', fullBackupCrumbs('Backup <date>')),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx, false),
          child: Text('CANCEL', style: TextStyle(color: kTextDim)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogCtx, true),
          child: Text('CONTINUE',
              style: TextStyle(color: kGreen, fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );
  return go ?? false;
}

/// 2026-09-24: the "where" reminder after a successful first setup -
/// "a reminder after where, once things are working." Shown on the
/// "Your notes have arrived!" screen whenever the first clone backed up
/// earlier files.
@visibleForTesting
class BackupReminderCard extends StatelessWidget {
  // 2026-09-30: user - "The final install screen is verbose." Was a card
  // with a 5-line folder route, a desktop-copy paragraph and OPEN IN
  // OBSIDIAN (the swipe below already opens it). One line now - where to
  // find the copy, always in the hidden .localsync_backups.
  final String backupRelPath;
  const BackupReminderCard({super.key, required this.backupRelPath});

  @override
  // 2026-10-06: centred under the centred heading (Kevin: "doesn't look centered").
  // 2026-11-12 owner: the line opens Backups.
  Widget build(BuildContext context) => InkWell(
        onTap: () {
          final repo = context.read<RepositoryProvider>().selectedRepo;
          if (repo == null) return;
          Navigator.push(context,
              MaterialPageRoute(builder: (_) => BackupsScreen(repo: repo)));
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.shield_outlined, color: kGreen, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text('Earlier files kept: LocalSync -> Menu -> Backups',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: kTextMid,
                      fontSize: 14,
                      decoration: TextDecoration.underline)),
            ),
          ],
        ),
      );
}


// 2026-10-04: setup vault choice - one card per choice, saying when to
// pick it (replaces the cramped three-label row).
// Obsidian purple vaults, LocalSync green actions (colour rule 2026-10-04).
const _kVaultChoiceSvgs = [
  r'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 64"><rect x="22" y="6" width="52" height="52" rx="10" fill="none" stroke="#a78bfa" stroke-width="2.5" stroke-dasharray="5 4"/><g transform="translate(48,30)"><path d="M0 -9 L7 -3 L5 8 L-5 8 L-7 -3 Z" fill="#a78bfa"/></g><circle cx="70" cy="50" r="10" fill="#00ff41"/><path d="M70 44 V56 M64 50 H76" stroke="#03020a" stroke-width="3" stroke-linecap="round"/></svg>''',
  r'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 64"><g fill="none" stroke="#a78bfa" stroke-width="2.5"><rect x="6" y="14" width="26" height="36" rx="6"/><rect x="36" y="14" width="26" height="36" rx="6"/></g><g transform="translate(19,32) scale(.7)"><path d="M0 -9 L7 -3 L5 8 L-5 8 L-7 -3 Z" fill="#a78bfa"/></g><g transform="translate(49,32) scale(.7)"><path d="M0 -9 L7 -3 L5 8 L-5 8 L-7 -3 Z" fill="#a78bfa"/></g><rect x="66" y="14" width="26" height="36" rx="6" fill="none" stroke="#00ff41" stroke-width="2.5" stroke-dasharray="4 3"/><path d="M79 25 V39 M72 32 H86" stroke="#00ff41" stroke-width="3" stroke-linecap="round"/></svg>''',
  r'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 96 64"><rect x="8" y="8" width="44" height="48" rx="8" fill="none" stroke="#a78bfa" stroke-width="2.5"/><g transform="translate(20,20) scale(.6)"><path d="M0 -9 L7 -3 L5 8 L-5 8 L-7 -3 Z" fill="#a78bfa"/></g><g stroke="#9a98b0" stroke-width="2.5" stroke-linecap="round"><path d="M16 34 H44"/><path d="M16 41 H40"/><path d="M16 48 H36"/></g><g transform="translate(94.6,12) scale(-1.65,1.65)"><path fill="#00ff41" d="M12 4V1L8 5l4 4V6c3.31 0 6 2.69 6 6 0 1.01-.25 1.97-.7 2.8l1.46 1.46C19.54 15.03 20 13.57 20 12c0-4.42-3.58-8-8-8zm0 14c-3.31 0-6-2.69-6-6 0-1.01.25-1.97.7-2.8L5.24 7.74C4.46 8.97 4 10.43 4 12c0 4.42 3.58 8 8 8v3l4-4-4-4v3z"/></g></svg>''',
];

class _VaultChoiceCard extends StatelessWidget {
  final String svg;
  final String title;
  final String when;
  final double height;
  final VoidCallback onTap;
  final bool glow;
  const _VaultChoiceCard(
      {required this.svg,
      required this.title,
      required this.when,
      required this.height,
      required this.onTap,
      this.glow = false});

  // 2026-10-05: user - "3 fat buttons taking up whole screen". Picture on
  // top, big title, one line; the three share the screen height.
  @override
  Widget build(BuildContext context) {
    final card = Material(
          color: kSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: kGreen, width: 1.5),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(child: SvgPicture.string(svg)),
                  const SizedBox(height: 8),
                  Text(title,
                      style: TextStyle(
                          color: kStar,
                          fontSize: 20,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(when,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: kTextMid, fontSize: 14)),
                ],
              ),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: glow ? _GlowPulse(child: card) : card,
      ),
    );
  }
}

// A soft green glow breathing around a card - "start here" for beginners.
// Still for visitors who turned off animations (iOS Reduce Motion).
class _GlowPulse extends StatefulWidget {
  final Widget child;
  const _GlowPulse({required this.child});
  @override
  State<_GlowPulse> createState() => _GlowPulseState();
}

class _GlowPulseState extends State<_GlowPulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.of(context).disableAnimations;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) {
        final t = still ? 0.6 : _c.value;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            boxShadow: [BoxShadow(color: kGreen.withValues(alpha: 0.25 + 0.45 * t), blurRadius: 8 + 18 * t, spreadRadius: 1 + 3 * t)],
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
