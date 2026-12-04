// screens/pairing_screen.dart
//
// One-time pairing: enter the desktop's login password to install this
// phone's SSH key. Password is never stored - only held in this screen's
// local state for the duration of the request.

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import '../theme.dart';
import '../features/linking/linking_state.dart';
import '../features/linking/linking_controller.dart';
import '../features/pairing/pairing_controller.dart';
import '../widgets/content_above_drag_canvas.dart';
import '../widgets/controllable_gif.dart';
import '../widgets/diag_card.dart';
import '../widgets/exploding_letter.dart';
import '../widgets/git_install_consent.dart';
import '../widgets/key_pairing_trigger.dart';
import '../widgets/shredding_password_field.dart';
import '../widgets/matcheasy/copy_button.dart';
import '../widgets/matcheasy/matcheasy_mark.dart';
import '../widgets/matcheasy/type_once_switch.dart';
import '../widgets/password_mismatch_marks.dart' show textMismatch;
import '../widgets/swap_gif_swipe_confirm.dart';
import '../services/database_service.dart';
import '../services/discovery_service.dart';
import '../services/repository_provider.dart';
import 'linking_screen.dart';
import '../widgets/top_message.dart';

class PairingScreen extends StatefulWidget {
  final String desktopUser;
  final String desktopIp;
  // 2026-08-23: real feedback, live - "why not just take the user to
  // the pair page, then back to the setup?" User had already done the
  // drag-to-set-up gesture once (that's what triggered the "not paired
  // yet" failure in the first place) - landing back on the idle view
  // after pairing meant repeating an action already taken, not seeing
  // it for the first time. True only when reached via LinkingScreen's
  // "PAIR NOW" button (a setup attempt that failed specifically because
  // pairing wasn't done yet); false for the kebab menu's standalone
  // "Pair with desktop" entry, where there's no interrupted setup to
  // resume and the 2026-08-17 idle-view reasoning below still applies.
  final bool autoResumeSetup;
  const PairingScreen({
    super.key,
    required this.desktopUser,
    required this.desktopIp,
    this.autoResumeSetup = false,
  });

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  // 2026-08-23: not `final` anymore - _findAndRetry() below needs to
  // rebuild this against a freshly-discovered IP.
  late PairingController _ctrl;
  final _passwordCtrl = TextEditingController();
  final _shredKey1 = GlobalKey<ShreddingPasswordFieldState>();
  final _discovery = DiscoveryService();
  bool _discovering = false;
  // 2026-08-26: real feedback, live - "Password errors don't follow my
  // list." This screen's own failure view always showed the generic
  // resolution text for connectionRefused, never the 10-attempt escalating
  // list linking_screen.dart already had. Same counter/scoping as there -
  // see passwordRetryMessage in linking_state.dart.
  int _pairAttempts = 0;
  // 2026-08-30: tap-to-reveal shield beside the password field - see the
  // Row/AnimatedSize block below for why (matches linking_screen.dart's
  // Stage 2 password field instead of a permanent info box).
  bool _showPasswordInfo = false;

  // 2026-09-17: real ask, live - "PAIR WITH DESKTOP password confirmation
  // needed... use existing password prompt build from install steps."
  // Reuses linking_screen.dart's own proven confirm-password mechanism
  // (same match-validation border/row logic) rather than inventing a
  // second implementation - see that file's own multi-round history on
  // this exact UI before touching any of it again. No _field1Done
  // equivalent here - unlike linking_screen.dart, field 1 in this
  // screen never had a sparkle-until-done animation to gate in the
  // first place, so there's nothing for that signal to control.
  final _confirmCtrl = TextEditingController();
  final _shredKey2 = GlobalKey<ShreddingPasswordFieldState>();
  final _passwordFocusNode = FocusNode();
  final _confirmFocusNode = FocusNode();
  bool _typeOnce = false; // 2026-12-04 owner: MatchEasy type once, then copy (type_once_switch.dart)
  bool get _passwordsMatch =>
      _passwordCtrl.text.isNotEmpty && _passwordCtrl.text == _confirmCtrl.text;

  // 2026-09-29: pairing found the desktop on another address - save it.
  void _saveFoundDesktopIp(String ip) =>
      unawaited(DatabaseService().setDesktopIp(ip));

  @override
  void initState() {
    super.initState();
    loadTypeOnce().then((v) { if (mounted) setState(() => _typeOnce = v); });
    _ctrl = PairingController(
      desktopUser: widget.desktopUser,
      desktopIp: widget.desktopIp,
    )..onDesktopIpChanged = _saveFoundDesktopIp;
    _ctrl.addListener(_onChange);
    _passwordCtrl.addListener(_onChange);
    _confirmCtrl.addListener(_onChange);
  }

  void _onChange() => setState(() {});

  @override
  void dispose() {
    _ctrl.removeListener(_onChange);
    _ctrl.dispose();
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    _passwordFocusNode.dispose();
    _confirmFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final result = _ctrl.result;

    if (result is StepSuccess) {
      // 2026-08-16: "what if a vault is already setup?" - this screen is
      // also reached from the home screen's own "Pair with desktop" menu
      // ("New phone, or lost connection" - i.e. re-pairing an existing
      // setup), not just first-time setup. Unconditionally shoving the
      // user into a fresh vault-setup run after a successful re-pair
      // made no sense once a repo already exists.
      final hasExistingVault =
          context.read<RepositoryProvider>().repos.isNotEmpty;
      return Scaffold(
        appBar: AppBar(title: const Text('PAIR WITH DESKTOP')),
        body: _PairedSuccessView(
          hasExistingVault: hasExistingVault,
          onContinue: () => _continueToVaultSetup(context, hasExistingVault),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('PAIR WITH DESKTOP')),
      // 2026-08-16: "drag only in bottom left corner" (x3), then "messed
      // up with images now over the top area with text", then "images
      // are way down the bottom of the page... keyboard appears and now
      // I can't see the phonekey image... unable to progress" - the real
      // bug in this last round: `content` was wrapped in a
      // SingleChildScrollView, which does NOT shrink-wrap to its child's
      // natural height - it fills whatever height it's given. That made
      // ContentAboveDragCanvas measure almost the *entire available
      // screen* as "content height" rather than the real (short) text
      // height, and that available height itself shrinks when the
      // keyboard opens - which is exactly why the canvas tracked
      // keyboard state instead of actual content size. Plain Column,
      // no ScrollView - the measurement is real now.
      // 2026-08-16: "the WHAT HAPPENED and HOW TO FIX IT text is below,
      // then the keyboard is below, so there's no hope of me progressing
      // as I can't drag the phonekey" - once a failure box lengthens the
      // content AND the keyboard is open at the same time, the canvas can
      // shrink to a genuinely tiny sliver. KeyPairingTrigger already
      // dismisses the keyboard once a drag *starts*, but a drag needs
      // real finger movement to register at all - a plain tap on a
      // barely-visible sliver does nothing. A tap-anywhere-to-dismiss
      // GestureDetector (a plain tap, not a pan, so it doesn't compete
      // with the drag gesture) gives an always-available way to reclaim
      // the screen before the canvas is even reachable.
      //
      // 2026-09-17: honest limitation, not silently glossed over - the
      // confirm-password field below was added inside `content`, which
      // per the 2026-08-16 history above must stay a plain unscrolled
      // Column (ContentAboveDragCanvas's Stack needs real, bounded
      // content height, and Stack itself needs bounded parent
      // constraints - it can't live inside a Scrollable's unbounded
      // child slot the way linking_screen.dart's Stage 2/3 does,
      // because THAT screen only puts its Scrollable around Stage 2/3
      // once the drag canvas is no longer live/interactive, which this
      // screen's canvas always is). This tap-to-dismiss GestureDetector
      // is the only keyboard-avoidance mechanism this screen has for
      // the new field - real scroll-to-reveal (linking_screen.dart's
      // Scrollable.ensureVisible approach) was NOT ported, since it
      // needs a Scrollable ancestor this screen structurally can't
      // have without either breaking ContentAboveDragCanvas or a
      // bigger redesign than "add a field." Needs a real device check
      // to see whether the confirm field actually gets covered in
      // practice (this screen has less content than linking_screen's
      // Stage 2/3 ever did) before treating this as solved.
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => FocusScope.of(context).unfocus(),
        child: SafeArea(
          child: ContentAboveDragCanvas(
            // 2026-08-16: "missing the number 2 on the left" (restored -
            // dropping it two rounds ago was a real regression, not
            // requested) then "moving phonekey to the right will allow
            // badge 2 to be on the left of the 2 images" - the badge now
            // lives inside KeyPairingTrigger itself via leadingBadge, so it
            // can be pixel-aligned to the key/lock's actual rest row
            // instead of positioned externally by guesswork.
            canvas: KeyPairingTrigger(
              // 2026-09-17: was text.isNotEmpty - now gated on the real
              // confirm-match signal, same as linking_screen.dart's
              // Stage 3 drag gate (_paired && _passwordsMatch there).
              enabled: !_ctrl.isRunning && _passwordsMatch,
              onConfirm: _pair,
              // Renumbered 2 -> 3 now that the confirm field is its own
              // step 2 between password entry and the drag itself.
              leadingBadge: const _StepBadge(3),
            ),
            content: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    // 2026-08-23: reads the live controller's IP, not
                    // widget.desktopIp - the latter stays frozen at
                    // whatever was passed in originally, so it would
                    // keep showing the stale address even after
                    // _findAndRetry() corrects it.
                    'Connect to ${desktopUserAtIp(widget.desktopUser, _ctrl.desktopIp)}',
                    style: TextStyle(
                        color: kStar,
                        fontSize: 16,
                        fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 16),
                  // 2026-08-16: "this is verbose and needs to be
                  // simplified. Can you design an infographic for
                  // this workflow process?" - replaced the
                  // type-once/never-stored paragraph with a 3-step
                  // icon strip. No new asset pipeline needed (reuses
                  // Material icons in the app's existing palette) -
                  // glanceable in one look instead of a sentence to
                  // parse.
                  const _PasswordWorkflowStrip(),
                  const SizedBox(height: 16),
                  // 2026-08-30, corrected - "don't show permanent text,
                  // it's an interruption to what the viewer needs to
                  // see, the password entry field. Have the password
                  // warning in a security shield icon." A permanent box
                  // was the wrong call - linking_screen.dart's Stage 2
                  // password field already solved exactly this with a
                  // tap-to-reveal shield (2026-08-29, "users can tap...
                  // the green shield, to open the warning"), collapsed
                  // by default. Same mechanism here instead of inventing
                  // a new one: shield icon beside the field (roughly
                  // where the field's own eye icon sits, per direction),
                  // AnimatedSize toggle, identical PasswordInfoRow
                  // content.
                  // 2026-08-16: "1 is not on same line as text" - badge
                  // was top-aligned against a field whose label sits
                  // vertically centered when empty, not flush with the
                  // top. Center alignment instead.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const _StepBadge(1),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ShreddingPasswordField(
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
                          enabled: !_ctrl.isRunning,
                          focusNode: _passwordFocusNode,
                          textInputAction: TextInputAction.next,
                          onSubmitted: (_) =>
                              _confirmFocusNode.requestFocus(),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        icon: Icon(Icons.shield_outlined,
                            size: 20,
                            color: _showPasswordInfo ? kGreen : kTextMid),
                        tooltip: 'Password security info',
                        onPressed: () => setState(
                            () => _showPasswordInfo = !_showPasswordInfo),
                      ),
                    ],
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOut,
                    alignment: Alignment.topCenter,
                    child: !_showPasswordInfo
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: 12),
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
                                    // 2026-09-17: real feedback, live -
                                    // a rubbish bin (first pass, same
                                    // day) reads as "nerve wracking...
                                    // like the password is sitting in a
                                    // bin for a hacker to steal" - a bin
                                    // implies retrievable storage, the
                                    // opposite of the actual claim.
                                    // Wanted "evaporating into nothing,
                                    // ethereal... like Thanos clicking
                                    // his fingers" instead - auto_awesome
                                    // (sparkle) read as "magic stars,"
                                    // grain (dust) was closer but still
                                    // static. Real ask, live: "letter
                                    // explosion... play continuously
                                    // when the page opens" - a genuine
                                    // animated effect now, not a static
                                    // icon. See exploding_letter.dart's
                                    // own header for why this is pure
                                    // code (no asset), confirmed with
                                    // the user as the lighter option too.
                                    icon: Icons.grain,
                                    iconWidget: ExplodingLetter(
                                        letter: 'P', color: kTextMid, size: 15),
                                    iconColor: kTextMid,
                                    // 2026-09-17: reworded nouns-first,
                                    // matching the label:value format
                                    // the user gave for all four rows.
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
                                  // disclosure." The desktop sync script
                                  // (localsync_sync.sh) and its crontab
                                  // entry were installed automatically
                                  // over this same SSH access with no
                                  // in-app disclosure anywhere - checked,
                                  // the only place this was ever
                                  // documented was docs/desktop-setup.md,
                                  // a repo file no real end user opens.
                                  // Same Label: value format as the rows
                                  // above.
                                  // 2026-09-17, reworded same day - real
                                  // feedback, live: "sounds like it's
                                  // needed for automation, but even if
                                  // no automation, it's still needed."
                                  // The script itself is what does the
                                  // desktop-side work at all (automatic
                                  // OR on-demand via Desktop sync) - the
                                  // original wording made it sound
                                  // optional/automation-only. Label
                                  // changed Sync -> Desktop too, so it
                                  // doesn't imply this row is only about
                                  // the scheduling.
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
                                  InkWell(
                                    // 2026-11-14 owner: the full password security info lives on the website
                                    // (kworld style), the tips here stay short so setup is not interrupted.
                                    onTap: () => launchUrl(
                                        Uri.parse('https://kworld.space/website-security#transfers/localsync-password'),
                                        mode: LaunchMode.externalApplication),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text('More security details',
                                            style: TextStyle(
                                                color: kGreen,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600)),
                                        const SizedBox(width: 4),
                                        Icon(Icons.chevron_right,
                                            color: kGreen, size: 16),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                  ),
                  // 2026-09-17: confirm-password field, same match-
                  // validation pattern as linking_screen.dart's Stage 2
                  // (badge 2, between password entry at badge 1 and the
                  // drag-to-pair canvas now at badge 3). showOwnBorder:
                  // false + the AnimatedContainer's own red/green border
                  // is the same double-ring fix that file's 2026-08-30
                  // history already found - copied verbatim, not
                  // rediscovered.
                  const SizedBox(height: 16),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const _StepBadge(2),
                      const SizedBox(width: 12),
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: _confirmCtrl.text.isEmpty
                                  ? Colors.transparent
                                  : (_passwordsMatch
                                      ? kGreen
                                      : const Color(0xFFF59E0B)),
                              width: 1.5,
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: ShreddingPasswordField(
                            key: _shredKey2,
                            controller: _confirmCtrl,
                            markAgainst: _passwordCtrl.text,
                            partnerFocus: _passwordFocusNode,
                        // 2026-12-04 owner: type twice - MatchEasy's faint badge, green when it marks a typo or the fields match
                        matchEasy: _typeOnce
                            ? null
                            : MatchEasyBadge(lit: _passwordsMatch || textMismatch(_confirmCtrl.text, _passwordCtrl.text) != null),
                            enabled: !_ctrl.isRunning,
                            showOwnBorder: false,
                            showSparkle: _passwordCtrl.text.isNotEmpty &&
                                !_passwordsMatch,
                            focusNode: _confirmFocusNode,
                            textInputAction: TextInputAction.done,
                            onSubmitted: (_) => _confirmFocusNode.unfocus(),
                          ),
                        ),
                      ),
                      // 2026-09-17: real feedback, live - "eye icons on
                      // same column." Field 1's row reserves trailing
                      // space for the shield IconButton after it (4px +
                      // IconButton's own 48px minimum tap target) -
                      // field 2 has no such trailing icon, so without
                      // this matching invisible spacer its field
                      // stretches wider and its right-aligned eye icon
                      // lands in a different column than field 1's.
                      //
                      // 2026-09-17, corrected same day - real feedback
                      // live, "2nd eye is slightly left of above eye."
                      // First pass (4+48=52) missed that field 2's own
                      // AnimatedContainer wraps it in 4px of padding on
                      // BOTH sides (see its `padding:` above) - that
                      // right-side 4px insets field 2's actual text
                      // field independently of this spacer, so the
                      // total needs to be 4px narrower (48, not 52) to
                      // land both eyes at the same absolute column.
                      const SizedBox(width: 48),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: TypeOnceSwitch(value: _typeOnce, onChanged: (v) => setState(() => _typeOnce = v)),
                  ),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 220),
                    child: _confirmCtrl.text.isEmpty
                        ? const SizedBox.shrink(key: ValueKey('matchEmpty'))
                        : Padding(
                            key: const ValueKey('matchRow'),
                            padding:
                                const EdgeInsets.only(top: 6, left: 36),
                            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                    _passwordsMatch
                                        ? Icons.check_circle
                                        : Icons.cancel,
                                    color: _passwordsMatch
                                        ? kGreen
                                        : Colors.amber,
                                    size: 16),
                                const SizedBox(width: 6),
                                Text(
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
]),
                          ),
                  ),
                  // 2026-08-16: wrapped as one single Keyed block
                  // (rather than loose conditional children) after
                  // finding a real bug elsewhere this session where
                  // an unkeyed conditional sibling shifting list
                  // position confused Flutter's element
                  // reconciliation mid-gesture - defensive fix for
                  // the reported "vertical red line" artifact left
                  // behind after this box disappears on retry.
                  if (result is StepFailure)
                    Column(
                      key: const ValueKey('failureBox'),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 20),
                        // 2026-08-16: was a bespoke Container using
                        // kTextDim at 14px for the resolution text -
                        // direct feedback that it was "too small and
                        // dark to read." Switched to the same DiagCard
                        // used everywhere else in the app (kStar, 15px,
                        // 1.7 line height) instead of inventing a
                        // dimmer, harder-to-read variant just for this
                        // screen.
                        DiagCard(
                          label: 'WHAT HAPPENED',
                          text: result.diagnosis,
                          accent: Colors.redAccent,
                        ),
                        const SizedBox(height: 12),
                        // 2026-08-21: same fix as every other HOW TO FIX
                        // IT card in the app - "check all text which is
                        // verbose, change to point form."
                        // 2026-08-26: connectionRefused now shows the same
                        // 10-attempt escalating message linking_screen.dart
                        // uses instead of the generic bulleted checklist -
                        // see _pairAttempts above.
                        // 2026-08-26, follow-up: real feedback, live - a
                        // genuine SSHAuthFailError during pairing classifies
                        // as pairingPasswordRejected (see pairing_controller
                        // .dart's own _diagnose()), not connectionRefused,
                        // and still showed the old static 2-line text.
                        // isPasswordRetryError covers both - same underlying
                        // "wrong password" condition, different face
                        // depending on the desktop's SSH server behavior.
                        isPasswordRetryError(result.error)
                            ? DiagCard(
                                label: 'HOW TO FIX IT',
                                text: passwordRetryMessage(_pairAttempts),
                                accent: kGreen,
                                icon: Icons.lightbulb_outline,
                              )
                            : DiagCard(
                                label: 'HOW TO FIX IT',
                                text: result.resolution,
                                accent: kGreen,
                                icon: Icons.lightbulb_outline,
                                bulleted: true,
                              ),
                        // 2026-08-23: real feedback, live - same auto-
                        // discovery gap as LinkingScreen's failure view,
                        // but this is the screen where connectionRefused
                        // actually happens first for most users (the
                        // very first line of pairWithPassword is a raw
                        // socket connect, before password is ever used).
                        if (result.error == LinkingError.connectionRefused) ...[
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
                                  : Icon(Icons.wifi_find,
                                      color: kGreen, size: 18),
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
                                padding:
                                    const EdgeInsets.symmetric(vertical: 12),
                              ),
                            ),
                          ),
                        ],
                        // 2026-08-16: guards against both null AND an
                        // empty/whitespace-only debugDetail - real device
                        // feedback showed the "Raw error" label with
                        // nothing underneath it, which a bare null-check
                        // wouldn't have caught if the underlying
                        // exception's toString() ever comes back blank.
                        if (result.debugDetail != null &&
                            result.debugDetail!.trim().isNotEmpty) ...[
                          const SizedBox(height: 12),
                          DiagCard(
                            label: 'RAW ERROR (TEMPORARY DIAGNOSTIC)',
                            text: result.debugDetail!,
                            accent: Colors.redAccent,
                            maxLength: 300,
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pair() async {
    final password = _passwordCtrl.text;
    if (password.isEmpty || !_passwordsMatch) return;

    final shredding1 = _shredKey1.currentState?.shred();
    if (shredding1 != null) unawaited(shredding1);
    final shredding2 = _shredKey2.currentState?.shred();
    if (shredding2 != null) unawaited(shredding2);
    // 2026-08-29: real feedback, live - "is the git install consent in
    // the best position?" No longer resolved upfront (see initState,
    // which used to gate both fields on this) - pairWithPassword checks
    // live over the real SSH session and only calls this back when the
    // desktop actually turns out to be missing git.
    await _ctrl.pairWithPassword(password, onGitMissing: () async {
      if (!mounted) return null;
      return showGitInstallConsent(context);
    });
    if (mounted && _ctrl.result is StepFailure) {
      setState(() => _pairAttempts++);
    }
  }

  // 2026-08-23: real feedback, live - same gap as LinkingScreen's
  // failure view, but this is the screen where connectionRefused
  // actually surfaces first (the very first line of pairWithPassword
  // is a raw socket connect, before any password is used - see
  // pairing_controller.dart). Discovers + persists the real IP, then
  // rebuilds _ctrl against it - does NOT auto-retry pairing itself,
  // since the password field is shredded (cleared) after every attempt
  // by design (never cached) - the user still re-enters it themselves,
  // now against the corrected address.
  Future<void> _findAndRetry() async {
    setState(() => _discovering = true);
    final ip = await _discovery.findDesktopIp();
    if (!mounted) return;
    setState(() => _discovering = false);
    if (ip == null) {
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
    await DatabaseService().setDesktopIp(ip);
    if (!mounted) return;
    _ctrl.removeListener(_onChange);
    _ctrl.dispose();
    setState(() {
      _ctrl = PairingController(desktopUser: widget.desktopUser, desktopIp: ip)
        ..onDesktopIpChanged = _saveFoundDesktopIp;
      _ctrl.addListener(_onChange);
    });
    ScaffoldMessenger.of(context).showTopBar(
      SnackBar(
        backgroundColor: kSurface,
        content: Text('Found desktop at $ip - re-enter your password to retry',
            style: TextStyle(color: kStar, fontSize: 14)),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  void _continueToVaultSetup(BuildContext context, bool hasExistingVault) {
    if (hasExistingVault) {
      // Re-pairing an already-set-up phone - just return to the vault,
      // nothing left to set up.
      Navigator.popUntil(context, (route) => route.isFirst);
      return;
    }
    // 2026-08-17: no longer auto-calls startLinking() here by default.
    // That was meant to save a second tap, but it skipped straight past
    // LinkingScreen's idle view - the drag-and-drop-the-desktop-onto-
    // the-vault gesture that's the actual, expected first step of
    // setup, for a user who has never attempted it. If checkingPairing
    // then failed fast (a network blip, or an iOS permission prompt
    // getting dismissed), the user landed straight on the failure
    // screen having never seen that step at all.
    //
    // 2026-08-17 (second pass): real device bug - LinkingController is a
    // singleton provided at app root (main.dart), not re-created per
    // screen. If an earlier drag attempt (before this pairing) already
    // failed with "not paired yet", that failure state was still sitting
    // in the controller - landing back on a fresh LinkingScreen showed
    // that STALE failure immediately, before the user ever saw the idle
    // view. reset() clears it so idle view is what actually shows.
    final ctrl = context.read<LinkingController>();
    ctrl.reset();
    // 2026-08-23: real feedback, live - "why not just take the user to
    // the pair page, then back to the setup?" autoResumeSetup is true
    // specifically when the user already did the idle-view drag once
    // (that's what surfaced the pairing failure) - resuming the same
    // attempt here means they never have to repeat that gesture. The
    // 2026-08-17 concern above (skipping the idle view for someone who
    // has never seen it) doesn't apply in this path, since they have.
    if (widget.autoResumeSetup) {
      unawaited(ctrl.startLinking());
    }
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const LinkingScreen()),
    );
  }
}

// ── Password workflow, as a glance not a paragraph ──────────────────────────
//
// 2026-08-16: replaces "Enter your desktop login password once, just to
// install this phone's key. The desktop login password is never stored -
// only used for this one connection." Three icons read left to right:
// type it -> it installs a key -> it's never kept.
//
// 2026-08-16, revised: "NEVER STORED implies the INSTALLS KEY is never
// stored, but you need to refer to the password" - correct read: the KEY
// is the thing that persists (stays installed on the desktop), the
// PASSWORD is the thing that doesn't. Bookending both end labels with
// "PASSWORD" makes the subject of "never stored" unambiguous regardless
// of which icon it's sitting next to.
class _PasswordWorkflowStrip extends StatelessWidget {
  const _PasswordWorkflowStrip();

  @override
  Widget build(BuildContext context) {
    // 2026-08-23: real feedback, live - "TYPE PASSWORD" was an
    // imperative command while the other two labels describe the
    // process ("INSTALLS KEY" read as bad English either way - a
    // command missing its final S, or a description missing its
    // article). Only the first step is a real user action; all three
    // now consistently describe what happens, past-tense, not commands.
    return Row(
      children: [
        _step(Icon(Icons.password_rounded, color: kGreen, size: 26),
            'PASSWORD TYPED'),
        _arrow(),
        // 2026-08-16: "change image to pairing_phone_key.svg" - the
        // actual key asset used in the drag gesture, not a generic
        // Material key glyph.
        _step(
          SvgPicture.asset('assets/pairing/pairing_phone_key.svg',
              width: 30,
              colorFilter: ColorFilter.mode(kGreen, BlendMode.srcIn)),
          'KEY INSTALLED',
        ),
        _arrow(),
        _step(Icon(Icons.block_rounded, color: kGreen, size: 26),
            'PASSWORD NEVER STORED'),
      ],
    );
  }

  Widget _step(Widget icon, String label) {
    return Expanded(
      child: Column(
        children: [
          SizedBox(height: 26, child: Center(child: icon)),
          const SizedBox(height: 8),
          // 2026-08-16: "text is too small and dark" - 9px kTextDim was
          // genuinely hard to read; bumped to 11px kTextMid, same
          // readability bar as the DiagCard fix earlier this session.
          Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: kTextMid,
                  fontSize: 11,
                  letterSpacing: 0.6,
                  height: 1.3)),
        ],
      ),
    );
  }

  Widget _arrow() => Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: Icon(Icons.arrow_forward_rounded, color: kTextDim, size: 16),
      );
}

// ── Step number, no sentence needed ─────────────────────────────────────────
//
// 2026-08-16: replaces a full instruction sentence per direct feedback
// ("text is too verbose, users prefer images... perhaps 1 of 2 left of
// password and 2 of 2 left of the images"). Just a plain numbered marker -
// the password field and the key/lock graphic explain themselves.
class _StepBadge extends StatelessWidget {
  final int number;
  const _StepBadge(this.number);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: kGreen, width: 1.4),
      ),
      child: Text('$number',
          style: TextStyle(
              color: kGreen, fontSize: 12, fontWeight: FontWeight.w700)),
    );
  }
}

// ── Big, unmissable pairing success ─────────────────────────────────────────
//
// 2026-08-09: the previous success state was a single small teal line
// ("Paired", 14px) easy to miss entirely when scanning a stressed,
// error-fatigued screen - the user reported overlooking it outright and
// being left not knowing what to do next. Full-screen, high-contrast,
// with one obvious next action.
class _PairedSuccessView extends StatelessWidget {
  final VoidCallback onContinue;
  // 2026-08-16: "what if a vault is already setup?" - this screen is
  // also reached by re-pairing an existing setup (home screen's "Pair
  // with desktop" menu, "New phone, or lost connection"), not just
  // first-time setup - copy and the next action both need to reflect
  // that instead of always assuming a fresh vault is about to be built.
  final bool hasExistingVault;
  const _PairedSuccessView(
      {required this.onContinue, required this.hasExistingVault});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          // 2026-08-16: replaced the generic checkmark with the same
          // success-dog gif already used for the "Your notes have
          // arrived!" moment in linking_screen.dart - one consistent
          // mascot for "this step is done," not a plain Material icon.
          const ControllableGif(
            assetPath: 'assets/gifs/dog_success_stand.gif',
            playing: true,
            height: 88,
            frameDurationOverrides: {
              4: Duration(milliseconds: 700),
              5: Duration(milliseconds: 50),
            },
          ),
          const SizedBox(height: 24),
          Text(hasExistingVault ? 'Reconnected!' : 'Paired!',
              style: TextStyle(
                  color: kStar, fontSize: 28, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Text(
            hasExistingVault
                ? 'Your phone is trusted by your desktop again. Your vault is already set up - nothing else to do.'
                : 'Your phone is now trusted by your desktop.',
            style: TextStyle(color: kTextMid, fontSize: 15, height: 1.6),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 40),
          // 2026-08-16: plain tap ElevatedButton replaced with the same
          // dog-on-a-leash swipe-to-confirm control used for the other
          // "confirm and move on" moments in the app (vault creation,
          // leaving setup) - one consistent confirm gesture instead of
          // this screen being the only one still using a tap button.
          // Kept a label (unlike those two) since this is a standalone
          // screen with no preceding checklist step already implying
          // "now swipe."
          SwapGifSwipeConfirm(
            animatedAssetPath: 'assets/gifs/progress_running.gif',
            label: hasExistingVault
                ? 'SWIPE TO CONTINUE'
                : 'SWIPE TO SET UP VAULT',
            onConfirm: onContinue,
          ),
        ],
      ),
    );
  }
}
