// models/repository.dart

// 2026-08-27: Tier 0 (free, generic file sync, no PKM awareness) - see
// docs/product-tiers.md. A repo linked through the plain-folder path
// (LinkingController.startLinkingGenericFolder) has no Obsidian vault
// concept at all - genericFolder distinguishes it from every existing
// repo, which stays obsidianVault (the default, so old saved records
// with no sync_mode key at all - see fromMap below - keep behaving
// exactly as they always did). What this actually changes: whole-file
// "keep mine or theirs" conflict handling instead of markdown-aware
// merge, and UI copy that doesn't say "vault"/"Obsidian" - neither is
// built yet, this is the field those will read.
enum SyncMode { obsidianVault, genericFolder }

enum SyncStatus { idle, syncing, ok, error }

enum SyncPhase {
  idle,
  detecting,
  committing,
  fetching,
  pulling,
  pushing,
  merging,
  done,
}

extension SyncPhaseLabel on SyncPhase {
  String get label => switch (this) {
    SyncPhase.idle       => '',
    SyncPhase.detecting  => 'checking for changes',
    SyncPhase.committing => 'saving changes',
    SyncPhase.fetching   => 'reading desktop',
    SyncPhase.pulling    => 'downloading notes',
    SyncPhase.pushing    => 'uploading notes',
    SyncPhase.merging    => 'merging edits',
    SyncPhase.done       => 'up to date',
  };
}

class Repository {
  final int?       id;
  final String     name;
  final String     remoteHost;        // desktop's current hotspot-subnet IP
  final int        remotePort;        // 22
  final String     remoteUser;        // rapi5
  final String     remotePath;        // set from LinkingController.bareRepoPath at link time (see main.dart)
  // Last known resolved on-disk path - informational/display only.
  // Cannot be trusted directly for git operations: this is now the
  // user's OWN Obsidian vault folder (a different app's sandbox),
  // access to which requires resolving vaultBookmark fresh via
  // VaultFolderService before every use, not just reading this string.
  final String     localPath;
  // Security-scoped bookmark (base64) granting access to the Obsidian
  // vault folder the user picked via the native folder picker. Added
  // 2026-08-09 - real user documentation of years of working Working
  // Copy usage revealed the correct architecture: Obsidian creates and
  // owns its vault folder itself; Localsync requests access to it
  // afterward, the same way Working Copy's "Link Repository to" does.
  // localPath alone was never going to work for this - iOS requires a
  // bookmark to retain cross-app folder access across launches, a
  // plain path string silently loses access. Empty for repos created
  // before this existed (see localPath's own prior empty-string
  // migration note in STRUCTURE.md for the analogous earlier case).
  final String     vaultBookmark;
  final String     obsidianVaultPath; // On My iPhone/Obsidian/<vault name> (display only)
  final bool       autoSync;
  final SyncStatus status;
  final SyncPhase  syncPhase;
  // 2026-09-09: real feedback, live - "can progress be shown from
  // 0-100%... a circle outline that fills." Only ever non-null during
  // SyncPhase.pulling - git2dart's transferProgress callback (see
  // sync_service.dart's _withRepo) only fires for fetch(), not push(),
  // a real limitation of the library version this app is pinned to,
  // not a gap in this app's own wiring. Every other phase (detecting/
  // committing/pushing/merging) has no real byte-level progress to
  // report at all - same "don't fake progress you can't measure"
  // reasoning already established for the setup flow's own progress
  // bar (see sync_service.dart's file-level comment). Transient like
  // syncPhase - not persisted, not in toMap/fromMap.
  final double?    syncProgress;
  final DateTime?  lastSync;
  // 2026-08-20: "show error in human language, how to fix it, then the
  // error code verbose details - you've done this format with some
  // errors but not others" - lastError used to be the diagnosis,
  // resolution, and raw exception text all pre-joined into one string
  // (with '\n\nRaw error...\n' as a literal separator), which is why
  // home_screen.dart's sync-error dialog could only ever show one
  // undifferentiated block instead of the labeled WHAT
  // HAPPENED/HOW TO FIX IT/RAW ERROR cards the setup flow already used
  // (linking_state.dart's LinkingError, shown via widgets/diag_card.dart).
  // Split into three fields so both places can render the same way.
  // lastError itself keeps its name but is now just the diagnosis.
  final String?    lastError;
  final String?    lastErrorResolution;
  final String?    lastErrorDebug;
  final int        fileCount;
  final int        folderCount;
  final SyncMode   syncMode;

  const Repository({
    this.id,
    required this.name,
    required this.remoteHost,
    required this.remoteUser,
    required this.remotePath,
    required this.localPath,
    this.vaultBookmark = '',
    required this.obsidianVaultPath,
    this.remotePort   = 22,
    this.autoSync     = true,
    this.status       = SyncStatus.idle,
    this.syncPhase    = SyncPhase.idle,
    this.syncProgress,
    this.lastSync,
    this.lastError,
    this.lastErrorResolution,
    this.lastErrorDebug,
    this.fileCount    = 0,
    this.folderCount  = 0,
    this.syncMode     = SyncMode.obsidianVault,
  });

  Repository copyWith({
    int?         id,
    String?      name,
    String?      remoteHost,
    int?         remotePort,
    String?      remoteUser,
    String?      remotePath,
    String?      localPath,
    String?      vaultBookmark,
    String?      obsidianVaultPath,
    bool?        autoSync,
    SyncStatus?  status,
    SyncPhase?   syncPhase,
    double?      syncProgress,
    // 2026-09-09: syncProgress needs to go back to "unknown" (null) at
    // the start of every new phase (a stale 80% ring left over from
    // the previous pull must not show under a fresh "checking for
    // changes" label) - the ??-falls-back-to-old-value pattern every
    // other field here uses can't express "clear this," so this is the
    // one field with its own explicit reset flag instead.
    bool         clearSyncProgress = false,
    // 2026-11-28 owner: an old error stayed on show after later syncs worked ("Cannot push" from a background
    // push that the next pull fixed). A successful sync clears all three error fields.
    bool         clearLastError = false,
    DateTime?    lastSync,
    String?      lastError,
    String?      lastErrorResolution,
    String?      lastErrorDebug,
    int?         fileCount,
    int?         folderCount,
    SyncMode?    syncMode,
  }) => Repository(
    id:                id               ?? this.id,
    name:              name             ?? this.name,
    remoteHost:        remoteHost       ?? this.remoteHost,
    remotePort:        remotePort       ?? this.remotePort,
    remoteUser:        remoteUser       ?? this.remoteUser,
    remotePath:        remotePath       ?? this.remotePath,
    localPath:         localPath        ?? this.localPath,
    vaultBookmark:     vaultBookmark    ?? this.vaultBookmark,
    obsidianVaultPath: obsidianVaultPath ?? this.obsidianVaultPath,
    autoSync:          autoSync         ?? this.autoSync,
    status:            status           ?? this.status,
    syncPhase:         syncPhase        ?? this.syncPhase,
    syncProgress:      clearSyncProgress ? null : (syncProgress ?? this.syncProgress),
    lastSync:          lastSync         ?? this.lastSync,
    lastError:         clearLastError ? null : (lastError        ?? this.lastError),
    lastErrorResolution: clearLastError ? null : (lastErrorResolution ?? this.lastErrorResolution),
    lastErrorDebug:    clearLastError ? null : (lastErrorDebug   ?? this.lastErrorDebug),
    fileCount:         fileCount        ?? this.fileCount,
    folderCount:       folderCount      ?? this.folderCount,
    syncMode:          syncMode         ?? this.syncMode,
  );

  Map<String, dynamic> toMap() => {
    if (id != null) 'id': id,
    'name':           name,
    'remote_host':    remoteHost,
    'remote_port':    remotePort,
    'remote_user':    remoteUser,
    'remote_path':    remotePath,
    'local_path':     localPath,
    'vault_bookmark': vaultBookmark,
    'obsidian_vault': obsidianVaultPath,
    'auto_sync':      autoSync ? 1 : 0,
    'last_sync':      lastSync?.toIso8601String(),
    'last_error':     lastError,
    'last_error_resolution': lastErrorResolution,
    'last_error_debug': lastErrorDebug,
    'file_count':     fileCount,
    'folder_count':   folderCount,
    'sync_mode':      syncMode.name,
  };

  factory Repository.fromMap(Map<String, dynamic> m) => Repository(
    id:                m['id'] as int?,
    name:              m['name'] as String,
    remoteHost:        m['remote_host'] as String,
    remotePort:        (m['remote_port'] as int?) ?? 22,
    remoteUser:        m['remote_user'] as String,
    remotePath:        m['remote_path'] as String,
    // Old records saved before 2026-08-09 have no local_path at all -
    // falls back to empty string rather than crashing on parse. A repo
    // loaded this way will still fail to sync (same as before this fix)
    // until it's removed and re-added via SET UP VAULT.
    localPath:         (m['local_path'] as String?) ?? '',
    vaultBookmark:     (m['vault_bookmark'] as String?) ?? '',
    obsidianVaultPath: m['obsidian_vault'] as String,
    autoSync:          (m['auto_sync'] as int? ?? 1) == 1,
    status:            SyncStatus.idle,
    lastSync:          m['last_sync'] != null
                         ? DateTime.tryParse(m['last_sync'] as String)
                         : null,
    lastError:         m['last_error'] as String?,
    lastErrorResolution: m['last_error_resolution'] as String?,
    lastErrorDebug:    m['last_error_debug'] as String?,
    fileCount:         (m['file_count'] as int?) ?? 0,
    folderCount:       (m['folder_count'] as int?) ?? 0,
    // No sync_mode key at all = every repo saved before this field
    // existed - all real repos so far are Obsidian vaults, so that's
    // the correct default, not a guess.
    syncMode:          SyncMode.values.firstWhere(
                          (v) => v.name == m['sync_mode'],
                          orElse: () => SyncMode.obsidianVault,
                        ),
  );
}
