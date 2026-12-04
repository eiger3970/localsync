// features/linking/linking_state.dart
//
// The phone-side vault setup sequence. Desktop bare repo already exists.
//
// Rewritten 2026-08-09 with the flow direction corrected - real user
// documentation of years of working Working Copy usage revealed that
// Obsidian must create and own its vault folder first, and the sync
// tool requests access to it afterward via iOS's real cross-app folder
// picker (a security-scoped bookmark - see VaultFolderService and
// AppDelegate.swift's VaultFolderChannel). The previous 2026-08-08
// version had this backwards: cloning into Localsync's own private
// folder and expecting Obsidian to later "open" it - no such import
// path exists in Obsidian's iOS UI ("Open folder as vault" was never
// real). See lib/STRUCTURE.md for the full finding.

import '../../constants.dart';

enum LinkingStep {
  idle,

  /// Precondition check: does the phone already have its own SSH keypair
  /// (from pairing - lib/features/pairing/)? If not, fails clearly rather
  /// than attempting a clone that can't authenticate.
  checkingPairing,

  /// PARKED — user creates a brand new, empty vault directly in Obsidian
  /// ("Create a vault" -> "Continue without sync" -> name it -> "Create
  /// a vault"), on-device, not iCloud. This has to happen first: Obsidian
  /// is the only thing that can create a vault folder Obsidian will
  /// actually recognize.
  awaitingVaultCreation,

  /// User taps "Select vault folder" - presents iOS's native folder
  /// picker so Localsync can request access to the vault folder just
  /// created, obtaining a security-scoped bookmark.
  pickingVaultFolder,

  /// 2026-09-28: user - "if data is only on 1 device and not the other,
  /// auto check, then check with the user." Parked: the notes were found
  /// on only one side (phone or desktop), so the user confirms before
  /// anything is linked - see LinkingController.answerLink.
  confirmingLink,

  /// Real git2dart clone (technically init+fetch+reset, not a plain
  /// clone - the target folder is never empty, Obsidian already put a
  /// .obsidian/ dir there) of the bare repo into the picked vault
  /// folder. In-process, no parking.
  cloning,

  /// Confirm the vault folder has the expected content.
  verifySync,

  /// Terminal success.
  complete,

  /// Terminal failure — diagnosis and resolution attached.
  failed,
}

// ─────────────────────────────────────────────
// Step results
// ─────────────────────────────────────────────

sealed class StepResult {
  const StepResult();
}

class StepSuccess extends StepResult {
  final String? message;
  const StepSuccess({this.message});
}

class StepFailure extends StepResult {
  final LinkingError error;
  // Raw exception text, when available (2026-08-09: added after a real
  // pairing failure turned out to be misdiagnosed - sshd logs showed a
  // clean TCP connect immediately closed before any SSH protocol data,
  // pointing at a client-side dartssh2 failure, but the app's own
  // generic LinkingError message couldn't distinguish that from a
  // genuine unreachable-host case. Optional and purely diagnostic -
  // not shown unless present.
  final String? debugDetail;
  const StepFailure(this.error, {this.debugDetail});

  String get diagnosis => error.diagnosis;
  String get resolution => error.resolution;
}

// ─────────────────────────────────────────────
// Real errors — sourced directly from SSOT
// ─────────────────────────────────────────────

enum LinkingError {
  /// Working Copy can't reach desktop Pi via SSH.
  connectionRefused,

  /// 2026-09-29: no network path to the desktop at all (No route to host,
  /// timed out, network unreachable) - and LocalSync's own search of the
  /// local network found it nowhere either. Split from connectionRefused,
  /// whose password advice can never fix this.
  desktopUnreachable,

  /// 2026-12-04 owner, real case: a PULL before leaving in a rush brought the desktop's 5-minute-old notes and said
  /// it had synced. The PULL asks the desktop to send what is on its screen first; when the desktop does not answer
  /// (or its sync fails), the PULL still brings what the desktop last sent, but the person must not leave believing
  /// it is up to the second.
  desktopNotUpToDate,

  /// SSH key not in desktop ~/.ssh/authorized_keys.
  sshAuthFailed,

  /// Bare repo path wrong or doesn't exist.
  bareRepoNotFound,

  /// Obsidian not installed.
  obsidianNotInstalled,

  /// Vault directory already exists with data.
  vaultPathConflict,

  /// "Failed to resolve path /private/var/mobile/Containers/Shared/..."
  /// Occurs on 2nd+ link attempt — old path reference is stale.
  failedToResolvePath,

  /// "The index is locked — concurrent or crashed process."
  indexLocked,

  /// "Unable to push — could not be fast-forwarded."
  cannotFastForward,

  /// Diverged history on first clone - real merge-conflict resolution
  /// deferred at initial-link time (git_service.dart's legacy
  /// pullFromBareRepo(), still used for the very first clone). Ordinary
  /// day-to-day pull/push conflicts never reach this - they're handled
  /// automatically by sync_service.dart's own conflict-repair pipeline
  /// (see the Conflicts screen) and never surface as a LinkingError at
  /// all. Narrow, but still real.
  mergeConflict,

  /// Vault name field left empty in Settings.
  vaultNameEmpty,

  /// Launching an external app's URL scheme threw an unexpected error.
  unexpectedLinkError,

  /// No SSH keypair found on-device yet - pairing (lib/features/pairing/,
  /// still unbuilt) hasn't run, so there's nothing to authenticate a clone
  /// with.
  pairingNotComplete,

  /// The one-time desktop password entered during pairing was rejected.
  /// Distinct from sshAuthFailed, which is about the phone's already-
  /// paired key being rejected later (different cause, different fix).
  pairingPasswordRejected,

  /// The cloned folder is missing or empty when reaching verifySync -
  /// added 2026-08-09 after _verifySync() was found to be a no-op that
  /// unconditionally reported success. This is the one thing Localsync
  /// can actually check from its own sandbox (whether the download
  /// produced real files) - it genuinely cannot see into Obsidian to
  /// confirm the folder was opened as a vault there, iOS doesn't allow
  /// one app to inspect another's state.
  cloneVerificationFailed,

  /// Could not resolve/re-access the security-scoped bookmark for the
  /// user's picked vault folder - added 2026-08-09 alongside the
  /// vault-folder-picker rework. Can happen if the folder was moved,
  /// renamed, or deleted after being picked, or if iOS revoked the
  /// bookmark for some other reason. Distinct from cloneVerificationFailed
  /// (that's about the download itself; this is about losing the
  /// permission to reach the folder at all).
  vaultFolderAccessLost,

  /// The native folder picker itself failed to open - added 2026-08-09
  /// after real-device testing found tapping SELECT VAULT FOLDER did
  /// nothing at all, silently. Distinct from vaultFolderAccessLost
  /// (that's a bookmark that stopped resolving after being picked
  /// successfully; this is the picker never launching in the first
  /// place).
  vaultPickerFailed,

  /// 2026-08-19: real device bug - both git_service.dart's and
  /// pairing_controller.dart's own _diagnose() only ever classified a
  /// handful of specific exception strings (credentials/auth,
  /// not-found) and silently defaulted everything else to
  /// connectionRefused - so a completely unrelated exception (a real
  /// case found on device: a filesystem PathAccessException from the
  /// vault-backup step) showed as "Cannot reach your desktop. SSH
  /// connection refused." and sent the user chasing network/pairing
  /// steps that had nothing to do with the real failure. This is the
  /// honest fallback for anything that doesn't match a known pattern -
  /// see the RAW ERROR section (StepFailure.debugDetail) for what
  /// actually happened.
  unclassifiedError,

  /// 2026-08-28: real device bug, live - main.dart's build-time
  /// desktopUser/desktopIp defaults were blanked (used to be this
  /// developer's own personal desktop info, shown to every fresh
  /// install - see main.dart's own comment), so a user who attempts
  /// PAIR NOW before ever visiting Settings now hits a raw
  /// `SocketException: Failed host lookup: ""` - an empty hostname,
  /// not a real network failure. Caught before the connection attempt
  /// even starts (pairing_controller.dart's pairWithPassword) instead
  /// of letting it fall through to unclassifiedError's generic message.
  desktopNotConfigured,

  /// 2026-09-06: real incident - a vault folder's own EXISTING git
  /// remote (from a prior link) was being used as-is on re-link, with
  /// no check against what the current Settings say the bare repo
  /// should be. If those ever disagreed, the app would silently keep
  /// syncing the OLD repo forever - the exact bug that caused a real
  /// multi-day data-loss incident (desktop's own equivalent script had
  /// the same gap, fixed the same day - see
  /// MEMORY project_synclocal_app.md's 2026-09-06 section).
  repoIdentityMismatch,
}

extension LinkingErrorDetails on LinkingError {
  String get diagnosis => switch (this) {
        // 2026-08-23: real bug, live - "is this right, was SSH refused
        // because I didn't enter the correct password?" No - and the
        // wording itself was inaccurate, not just confusing. This one
        // label covers four different raw network conditions
        // (connection refused, no route to host, timed out, network
        // unreachable - see _diagnose() in git_service.dart), but only
        // literally means "refused" for one of them. "No route to
        // host" is the desktop being unreachable at all (wrong IP,
        // wrong network), not a rejected connection - a real, different
        // thing. Reworded to cover all four honestly instead of naming
        // the one specific condition that doesn't always apply.
        // 2026-08-24: real feedback, live - explicit direction to
        // reverse the 2026-08-23 removal below: on this user's real
        // desktop, a wrong password attempt surfaces here, not as
        // pairingPasswordRejected - the SSH server's behavior on a
        // failed auth attempt isn't uniform (some close the connection
        // in a way dartssh2 reports identically to a real network
        // failure, some don't).
        // 2026-08-24, follow-up: first wording named both possible
        // causes in one hedged sentence ("X, or Y") - "inconsistent with
        // the app's error handling," correctly, since every other
        // diagnosis in this switch states one specific observed fact,
        // never an either/or guess. Back to a single factual statement
        // of what was actually observed (the connection didn't
        // complete) - the *cause* being ambiguous is what the numbered
        // resolution list below is for (already leads with re-entering
        // the password), same as every other multi-step resolution in
        // this switch already covers more than one possible fix without
        // the diagnosis line itself hedging.
        // 2026-08-25: real feedback, live - reworded per direct
        // request, same underlying meaning.
        LinkingError.connectionRefused =>
          'Connection to desktop cannot complete.',
        // Fallback only: the PULL builds the real line with what happened (SyncFailed.diagnosis).
        LinkingError.desktopNotUpToDate =>
          'Pulled the desktop\'s last scheduled sync, not its latest notes.',
        LinkingError.desktopUnreachable =>
          'Your phone cannot reach your desktop. LocalSync searched your '
              'network for it automatically and did not find it.',
        LinkingError.sshAuthFailed =>
          'SSH key rejected. Your phone key is not authorised on the desktop.',
        LinkingError.bareRepoNotFound =>
          'Git bare repo not found at the configured path on your desktop.',
        LinkingError.obsidianNotInstalled =>
          '$kNoteAppName is not installed on this phone.',
        LinkingError.vaultPathConflict =>
          'A vault already exists at that path with data in it.',
        // 2026-08-21: real feedback, live - "have you included all these
        // cases... some errors won't be applicable due to better
        // coding than Working Copy?" Cross-checking the user's own
        // research notes against this switch found this line still
        // said "Working Copy cannot find the vault path" - stale from
        // before the 2026-08-08/09 architecture pivot away from
        // Working Copy entirely. LocalSync itself resolves this path
        // now, not a third-party app.
        LinkingError.failedToResolvePath =>
          'LocalSync could not resolve the vault path. The old path reference is stale.',
        LinkingError.indexLocked =>
          'Vault index is locked - a previous process crashed or is still running.',
        LinkingError.cannotFastForward =>
          'Cannot push - the remote has commits your phone does not have yet.',
        LinkingError.mergeConflict =>
          'The vault folder you picked already has git history that conflicts with the desktop.',
        LinkingError.vaultNameEmpty => 'Vault name is empty.',
        LinkingError.unexpectedLinkError =>
          'Launching an external app failed unexpectedly.',
        LinkingError.pairingNotComplete =>
          'This phone has not been paired with your desktop yet.',
        LinkingError.pairingPasswordRejected =>
          'The desktop password entered was not accepted.',
        LinkingError.cloneVerificationFailed =>
          'Your notes were not found in the expected folder on this phone.',
        LinkingError.vaultFolderAccessLost =>
          'Localsync lost access to your vault folder.',
        LinkingError.vaultPickerFailed => 'Could not open Files.',
        LinkingError.unclassifiedError =>
          'Something went wrong that LocalSync did not expect.',
        LinkingError.desktopNotConfigured =>
          'Desktop username and IP address have not been set yet.',
        LinkingError.repoIdentityMismatch =>
          'This vault folder is already linked to a different bare repo '
              'than the one in Settings.',
      };

  String get resolution => switch (this) {
        // 2026-08-21: real formatting bug, caught in a self-review
        // pass, not device feedback - the old 5-line version had a
        // trailing indented continuation line (no leading number) that
        // DiagCard's bulleted mode would render as its own top-level
        // "•" point, same visual weight as items 1-4, when it was
        // actually meant as a sub-note under item 4. Merged into item
        // 4 itself so the numbered list stays a clean 4 items.
        // 2026-08-23: real feedback, live - "Connect phone to hotspot"
        // assumed one specific connection type; user was on USB tether
        // at the time, where this line didn't apply. Reworded to cover
        // both, since the actual point is "phone and desktop reachable
        // on the same network," not which connection type that is.
        // Commands wrapped in backticks - DiagCard now renders those
        // in monospace so they read as commands, not prose (see its
        // own 2026-08-23 note).
        // 2026-08-23: "re-enter password" step added then removed same
        // day - a real device test that day showed a deliberately wrong
        // password surfacing as pairingPasswordRejected instead, so it
        // seemed to genuinely not apply here.
        // 2026-08-24: reversed on explicit, direct instruction - real
        // testing this time showed the exact opposite: a wrong password
        // landing on THIS error, not pairingPasswordRejected. SSH
        // servers don't all behave identically on a failed auth attempt
        // (see the diagnosis text above) - re-entering the password is
        // back as step 1, ahead of the pure network checks, since that's
        // what actually resolved it in practice.
        // 2026-08-25: real feedback, live - "remove: a mistyped password
        // can surface as this error on some networks." Now that the raw
        // error is shown alongside this (see linking_screen.dart's Stage
        // 2 failure card), the hedge clause explaining *why* a password
        // issue might land here is redundant - the raw error answers
        // that directly instead of asserting it in prose.
        // 2026-08-25: step 1 reworded per direct request - the network
        // steps below (2-5) stay as-is, confirmed still wanted ("do you
        // still have the other HOW TO FIX IT solutions for other
        // network errors?").
        // 2026-09-01: real feedback - step 4 told the user to CHECK
        // sshd's status but not what to do if it comes back "not
        // found"/inactive. LocalSync can't fix this itself (pairing
        // needs a working SSH connection to run any remote command,
        // including installing SSH) - a fresh Debian-based desktop
        // doesn't ship openssh-server by default (see
        // docs/desktop-setup.md), so this is a real, expected first-run
        // state, not an edge case.
        LinkingError.connectionRefused =>
          '1. Re-enter your desktop password - used once, never stored\n'
              '2. Check your desktop is awake\n'
              '3. Connect phone to desktop - hotspot or USB tether\n'
              '4. On desktop: `sudo systemctl status ssh` - if that '
              'says "not found" or "inactive": '
              '`sudo apt install -y openssh-server && '
              'sudo systemctl enable --now ssh`\n'
              '5. On desktop: `ip addr show` - verify IP matches what is set in this app',
        // 2026-12-04 owner: "Do NOT tell the user what to do, simply provide the information so an informed user can
        // action whatever." How the step works, no instructions.
        LinkingError.desktopNotUpToDate =>
          'A PULL first asks the desktop to send the notes it has right now '
              '(waits up to 30 s), then downloads them.',
        LinkingError.desktopUnreachable =>
          '1. Connect phone and desktop - USB cable, or Phone -> Settings -> '
              'Personal Hotspot -> Allow Others to Join ON and join it on the desktop\n'
              '2. Wake the desktop - it must be on, not asleep\n'
              '3. Tap TRY AGAIN - LocalSync finds the desktop\'s address itself',
        LinkingError.sshAuthFailed =>
          'Tap PAIR NOW below and enter your desktop login password once - '
              'this installs your phone\'s key in ~/.ssh/authorized_keys on the desktop.\n'
              'If you already paired, the key may not have reached the desktop '
              '(interrupted connection) - pairing again is safe to repeat.',
        LinkingError.bareRepoNotFound =>
          'Check Settings -> Git bare repo path. LocalSync creates this '
              'folder automatically the first time you pair, so this '
              'usually means the path was changed after that, or the '
              'desktop account cannot write there.\n\n'
              'On desktop, confirm the folder exists at that exact path.',
        LinkingError.obsidianNotInstalled =>
          'Install $kNoteAppName from the App Store.\n'
              'Then restart setup.',
        LinkingError.vaultPathConflict =>
          '1. Delete $kNoteAppName app (removes On My iPhone/$kNoteAppName)\n'
              '2. Reboot phone - required to clear iOS file state\n'
              '3. Reinstall $kNoteAppName\n'
              '4. Restart setup',
        LinkingError.failedToResolvePath => '1. Force close $kNoteAppName\n'
            '2. Reopen $kNoteAppName - it will index files\n'
            '3. Tap "Trust author and enable plugins"\n'
            '4. Force close $kNoteAppName again\n'
            '5. Return here and tap Continue',
        // 2026-08-21: real feedback, live - three resolution strings
        // below still told the user to do something inside Working
        // Copy, an app LocalSync hasn't depended on since the
        // 2026-08-08/09 git2dart rewrite - dead advice for the app as
        // it actually exists today. Reworded to what genuinely
        // resolves each one in LocalSync's own UI.
        LinkingError.indexLocked =>
          'Tap TRY AGAIN - a fresh attempt usually clears a stale lock.\n'
              'If this keeps happening, force-quit and reopen LocalSync.',
        LinkingError.cannotFastForward =>
          'Tap PULL first - this downloads the newer commits and merges them in.\n'
              'Then push again.',
        LinkingError.mergeConflict =>
          'This can only happen when linking a vault folder that already has '
              'separate git history.\n'
              'Unlink this vault and pick a different, empty folder, or reset '
              'the desktop bare repo to one clean history first.',
        LinkingError.vaultNameEmpty =>
          'Set a vault name in Settings before running setup.',
        LinkingError.unexpectedLinkError =>
          'Check the target app is installed and try again.',
        LinkingError.pairingNotComplete =>
          'Drag the key into the lock below to pair, then try setup again.',
        LinkingError.pairingPasswordRejected =>
          // 2026-08-16: "it's impossible to check the password as it no
          // longer shows" - the field shreds itself on submit (never
          // stored, by design), so "check the password" told the user to
          // do something the app itself made impossible. The only real
          // available action is retyping it.
          'Retype your desktop password and try again.\n'
              'This is your desktop login password - used once, never stored.',
        LinkingError.cloneVerificationFailed =>
          'The download may not have finished, or the folder was moved or deleted after setup.\n'
              'Tap TRY AGAIN to re-download your notes.\n'
              'Nothing on your desktop is affected either way.',
        // 2026-08-19: "This should read as text that wraps with only
        // new lines for new sentences" - the manual \n breaks below
        // used to land at a fixed column width (formatted for a code
        // editor, not this app's actual proportional-font, variable-
        // width Text widget), so real device rendering split mid-
        // sentence instead of wrapping naturally. One \n per sentence
        // now; word-wrap within each sentence is left to the widget.
        // Same fix applied to every other prose (non-numbered-list)
        // resolution string in this switch, once this one exposed the
        // pattern - the numbered-step entries above are genuine lists
        // (each \n is a real distinct step) and are unaffected.
        LinkingError.vaultFolderAccessLost =>
          'This can happen if the folder was moved, renamed, or deleted after you picked it.\n'
              'Tap TRY AGAIN and tap the vault folder again.\n'
              'Nothing on your desktop or in the folder itself is affected.',
        LinkingError.vaultPickerFailed => 'Tap TRY AGAIN.\n'
            'If this keeps happening, force-closing and reopening Localsync may help.',
        LinkingError.unclassifiedError =>
          'Check the RAW ERROR section below for what actually happened.\n'
              'Tap TRY AGAIN - most causes here are one-off, not a real network or pairing problem.',
        LinkingError.desktopNotConfigured =>
          'Go to Settings and fill in Desktop username and '
              'Desktop IP address, then try pairing again.',
        LinkingError.repoIdentityMismatch =>
          'If you meant to switch repos, that\'s fine - but check Settings\' '
              'Git bare repo path is really what you want first.\n'
              'If you didn\'t mean to change it, fix the path in Settings '
              'back to what this folder was already using, then try again.',
      };
}

// 2026-08-25: full 10-attempt list, real feedback, live - each attempt gets
// its own distinct line, not a repeated/progressive reveal of the same
// text. See LinkingErrorDetails.resolution above for the network-checklist
// text every other error type still uses. Attempt 11+ repeats message 10
// (list clamped) - nowhere further to escalate to.
//
// 2026-08-26: extracted here (was inlined only in linking_screen.dart) after
// finding pairing_screen.dart's own failure view never got this list at all
// and still showed the generic resolution text for the same error - "Password
// errors don't follow my list." One shared source so the two screens'
// attempt counters can't drift out of sync with two different copies again.
//
// 2026-08-26, follow-up: was scoped to connectionRefused only - real
// feedback, live, on a genuine SSHAuthFailError("All authentication method
// failed") during actual pairing (pairing_controller.dart's own _diagnose()
// classifies that as pairingPasswordRejected, not connectionRefused) still
// showed the old static 2-line resolution instead of this list. Per this
// app's own established finding (linking_state.dart's connectionRefused
// diagnosis comment, 2026-08-24: "a wrong password attempt surfaces here,
// not as pairingPasswordRejected... the SSH server's behavior on a failed
// auth attempt isn't uniform") these two error types are the same real
// condition wearing two different faces depending on the server - both now
// use this list. Renamed from connectionRefusedRetryMessage(s) to match.
// 2026-08-26: reordered per direct request - "Uninstall and reinstall the
// app" moved from #3 to #10 (last resort, not an early suggestion).
const passwordRetryMessages = [
  'Re-enter your desktop password - used once, never stored.',
  'Re-enter your desktop password with care and use the eye to read it.',
  'Seriously? Re-enter your password.',
  'Are you even trying?',
  'Nope, What the?????',
  'Yo mama!!!!!',
  "I'm not even kidding, take yo time, you are loved :-)",
  'Contact us or your psychiatrist and send your Bitcoin to '
      'steamyice42@walletofsatoshi.com.',
  "We'll send you Bitcoin, provide your Wallet of Satoshi address.",
  'Uninstall and reinstall the app.',
];

/// True for the two LinkingErrors that are the same real "wrong password"
/// condition wearing two different faces, depending on how the desktop's
/// SSH server behaves on a failed attempt - see passwordRetryMessages above.
bool isPasswordRetryError(LinkingError error) =>
    error == LinkingError.connectionRefused ||
    error == LinkingError.pairingPasswordRejected;

String passwordRetryMessage(int attempts) {
  final index = (attempts - 1).clamp(0, passwordRetryMessages.length - 1);
  return passwordRetryMessages[index];
}
