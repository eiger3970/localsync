#!/bin/bash
# desktop/localsync_sync.sh — LocalSync desktop-side sync
#
# 2026-08-27: real gap, confirmed in docs/desktop-setup.md's own words -
# "Today the desktop side of the sync ... is manual, run by hand.
# Nothing automated exists for it yet." This is that automation.
#
# Adapted from the user's own real, battle-tested synco.sh
# (~/Documents/Scripts/synco.sh - years of real-world refinement per
# this project's own memory) rather than written from scratch: same
# lock file, same log style, same four-way fetch/compare/sync logic,
# same repair_conflicts.py for markdown/Kanban conflicts (LocalSync's
# own Dart-side conflict_repair.dart already ports that script's exact
# output format near-verbatim, confirmed by reading it directly - reuse
# it as-is here rather than risk drifting the two apart).
#
# Two real differences from synco.sh, both because this is a general
# LocalSync desktop script for any user's own vault path, not one
# person's fixed Obsidian_vault:
#   1. VAULT/BARE_REPO/REPAIR_PY are configured, not hardcoded - see
#      the config section just below.
#   2. Conflicts on any non-.md file (Tier 0's whole reason to exist -
#      plain files, no PKM) get the SAME safety net LocalSync's phone
#      app now has (sync_service.dart's repairBinaryConflictsOnDisk,
#      2026-08-27) - back up both sides, keep "ours", never leave a
#      binary conflict for git's raw merge output to guess at. Same
#      backup folder/naming convention as the phone side
#      (LocalSync/Conflict Backups/<name> - yours|<label> - <ts>.<ext>)
#      so either side's backups are discoverable from either device.
set -euo pipefail

# ── Config - override via environment, or edit these defaults ────────────────
# Matches docs/desktop-setup.md's documented bare-repo convention.
# 2026-09-25: more than one vault/folder per desktop (the user's free-version
# test next to his real vault). The default desktop folder and the lock are
# now per bare repo: ~/Documents/LocalSync/<repo name> (so the setup
# default, vault.git, still lands in ~/Documents/LocalSync/vault), and one
# lock per repo, so two schedules never skip each other's runs.
BARE_REPO="${LOCALSYNC_BARE_REPO:-$HOME/Documents/Git/LocalSync/vault.git}"
# 2026-11-13 real case: the phone named the repo through a symlinked folder, the schedule through the real one. Two
# spellings meant two different locks, so two runs worked on the same vault at once and git stopped on its lock
# ("A git lock file was stuck"). One real path = one lock.
_bare_real=$(cd "$BARE_REPO" 2>/dev/null && pwd -P) && BARE_REPO="$_bare_real"
# 2026-09-25: LOCALSYNC_NAME (the phone folder's name, sent by the app)
# names the default folder, so it matches the phone - the repo id was used
# before ("LocalSync_free_test_1790344809012").
VAULT="${LOCALSYNC_VAULT:-$HOME/Documents/LocalSync/${LOCALSYNC_NAME:-$(basename "$BARE_REPO" .git)}}"
# 2026-11-13 owner: "the auto install default is not picking up the correct path". With no vault path set on the
# phone, the folder was always ~/Documents/LocalSync/<name>, even when the person's real Obsidian vault already syncs
# with this same bare repo somewhere else (here: ~/Documents/PKM/Vault) - so a push updated a copy nobody opens.
# Now, when no path is given, the vault Obsidian itself knows (open one first), or one a schedule names, whose git
# origin IS this bare repo wins. Nothing found: the old default, unchanged.
# Also when a saved path went stale (the person moved or renamed the vault folder, or the path points at a folder
# linked to another repo): the same search runs, and a match replaces the stale path for this run.
_real() { (cd "$1" 2>/dev/null && pwd -P); }
_want=$(_real "$BARE_REPO")
_stale=0
if [[ -n "${LOCALSYNC_VAULT:-}" && -n "$_want" ]]; then
  _vo=$(git -C "$VAULT" remote get-url origin 2>/dev/null || true)
  if [[ ! -d "$VAULT/.git" ]] || { [[ "$_vo" == /* ]] && [[ "$(_real "$_vo")" != "$_want" ]]; }; then _stale=1; fi
fi
if [[ -z "${LOCALSYNC_VAULT:-}" || "$_stale" == 1 ]]; then
  if [[ -n "$_want" ]]; then
    _cands=$(
      for _cfg in "$HOME/.config/obsidian/obsidian.json" "$HOME/Library/Application Support/obsidian/obsidian.json" \
                  "$HOME/.var/app/md.obsidian.Obsidian/config/obsidian/obsidian.json"; do
        [[ -f "$_cfg" ]] && command -v python3 >/dev/null && python3 -c '
import json,sys
v=json.load(open(sys.argv[1])).get("vaults",{}).values()
for x in sorted(v,key=lambda x:not x.get("open")): print(x.get("path",""))' "$_cfg" 2>/dev/null
      done
      crontab -l 2>/dev/null | grep -o "LOCALSYNC_VAULT='[^']*'" | sed "s/^LOCALSYNC_VAULT='//; s/'\$//"
    )
    while IFS= read -r _c; do
      [[ -n "$_c" && -d "$_c/.git" ]] || continue
      _o=$(git -C "$_c" remote get-url origin 2>/dev/null) || continue
      [[ "$_o" == /* ]] || continue
      if [[ "$(_real "$_o")" == "$_want" ]]; then VAULT="$_c"; break; fi
    done <<< "$_cands"
  fi
fi
BRANCH="${LOCALSYNC_BRANCH:-main}"
LOG="${LOCALSYNC_LOG:-$HOME/.localsync_sync.log}"
LOCK="/tmp/localsync_sync_$(printf '%s' "$BARE_REPO" | cksum | cut -d' ' -f1).lock"
# Reuses the user's own proven repair script directly rather than a
# forked copy - override if this repo is checked out somewhere else.
# 2026-09-27: real launch blocker - the app only ever copies THIS script
# to the desktop, but it needed ~/Documents/Scripts/repair_conflicts.py,
# which existed only on the developer's own Pi. Every other desktop
# would stop at "repair_conflicts.py missing". The repair script now
# lives inside this one (below) and is written out fresh on each run.
REPAIR_PY="${LOCALSYNC_REPAIR_PY:-$HOME/.local/share/localsync/repair_conflicts.py}"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG"; }
die() { FAIL_REASON="$*"; log "FATAL: $*"; exit 1; }

# 2026-10-13: real incident - a stale .git/index.lock blocked every cron run
# for 29 hours and nothing said why: cron sends output to /dev/null and
# git's own error goes to stderr, never the log. Now every error line also
# lands in the log (and still reaches the phone, which reads stderr), and
# the failing command is named.
LAST_ERR="$HOME/.local/share/localsync/last_error_$(printf '%s' "$BARE_REPO" | cksum | cut -d' ' -f1)"
mkdir -p "$(dirname "$LAST_ERR")" && : > "$LAST_ERR"
exec 2> >(tee -a "$LOG" "$LAST_ERR" >&2)
FAIL_REASON=""
SKIPPED=""
trap 'rc=$?; FAIL_REASON="${FAIL_REASON:-$BASH_COMMAND (exit $rc)}"; log "FATAL: exit $rc at line $LINENO: $BASH_COMMAND"' ERR

# 2026-10-13: owner - the phone should say when the desktop's own timed
# sync stopped, not only after a tap on Desktop sync. Every run leaves
# one line next to the bare repo the phone already knows the path of:
#   OK<tab>2026-10-13 14:05            or
#   FAIL<tab>2026-10-13 14:05<tab>the error git itself gave
# The phone reads it after each sync (sync_service.dart readDesktopStatus).
write_status() {
  local rc=$1 repo="$BARE_REPO" when reason=""
  [[ -n "$SKIPPED" ]] && return 0
  [[ "$repo" == /* ]] || repo="$HOME/$repo"
  [[ -d "$repo" ]] || return 0
  when=$(date '+%Y-%m-%d %H:%M')
  if [[ "$rc" == 0 ]]; then
    printf 'OK\t%s\n' "$when" > "$repo/localsync_desktop_status" 2>/dev/null || true
    return 0
  fi
  sleep 0.3  # let tee finish writing git's own message
  reason=$(grep -E '^(fatal|error): ' "$LAST_ERR" 2>/dev/null | tail -1 | sed -E 's/^(fatal|error): //' || true)
  [[ -n "$reason" ]] || reason="$FAIL_REASON"
  printf 'FAIL\t%s\t%s\n' "$when" "${reason//$'\t'/ }" > "$repo/localsync_desktop_status" 2>/dev/null || true
}
trap 'write_status $?' EXIT

# ── Repo identity check ───────────────────────────────────────────────────────
# 2026-09-06: real incident - this vault's git remote got silently
# repointed to a different, unrelated bare repo at some point (during
# the LocalSync migration off the old Working Copy setup). Both this
# script and the phone app kept reporting success for days afterward,
# since neither ever cross-checked they were actually talking to the
# SAME repository - "nothing to sync" was true, just for the wrong
# repo. See MEMORY project_synclocal_app.md's 2026-09-06 section for
# the full story.
#
# THIS FILE HAS REVERTED TO ITS PRE-FIX STATE TWICE NOW (17:32 and
# 18:01) with NO cause found despite checking every systemd timer, all
# cron levels, running processes, file locks, and ansible (installed
# but not scheduled anywhere on this Pi). If this reverts a third time,
# stop re-patching blindly and investigate what's actually doing it -
# check for another terminal/session/device with write access to this
# Pi before assuming this fix alone is enough.
IDENTITY_FILE="$VAULT/.git/localsync-repo-id"
verify_repo_identity() {
  local current_url
  current_url=$(git remote get-url origin 2>/dev/null) || return 0
  if [[ ! -f "$IDENTITY_FILE" ]]; then
    echo "$current_url" > "$IDENTITY_FILE"
    log "Recorded repo identity (remote URL): $current_url"
    return 0
  fi
  local expected
  expected=$(cat "$IDENTITY_FILE")
  if [[ "$current_url" != "$expected" ]]; then
    # 2026-10-25: the address changed, but is it the SAME repository? A moved or renamed folder keeps its
    # history, so the first commit is the same on both sides. A DIFFERENT repository (the 2026-09-06
    # data-loss bug) shares no first commit with this vault, and still stops sync.
    local branch local_roots remote_roots r
    branch=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo main)
    if git fetch origin --quiet 2>/dev/null; then
      local_roots=$(git rev-list --max-parents=0 HEAD 2>/dev/null)
      remote_roots=$(git rev-list --max-parents=0 "origin/$branch" 2>/dev/null)
      for r in $local_roots; do
        if [[ -n "$r" ]] && grep -qx "$r" <<<"$remote_roots"; then
          echo "$current_url" > "$IDENTITY_FILE"
          log "Repo address changed ($expected -> $current_url) but the history is the same repository - accepted"
          return 0
        fi
      done
    fi
    die "SYNC PAUSED - the notes repository address changed to '$current_url' (was '$expected') and its history does not match this vault, so nothing was changed. If you moved or replaced it on purpose, delete $IDENTITY_FILE and sync again."
  fi
}

# ── Human-readable repo name ──────────────────────────────────────────────────
# 2026-09-06: the identity check above catches a real mismatch, but
# only by comparing two long, easy-to-mistype absolute paths - not
# something a person can eyeball-compare at a glance across two
# devices. This is a real, tracked file inside the vault itself
# (fetched/cloned to every device the same as any other content, unlike
# a git-config value, which would stay local to this one clone) holding
# one short human name for "which repo is this" - shown prominently in
# this script's own log every run, and readable from the phone app too
# (see git_service.dart's matching read of this same file). A real
# mismatch between two devices now reads as "Personal Vault" vs "Test
# Vault," not two 80-character paths that have to be compared character
# by character.
# ── LocalSync folder location ─────────────────────────────────────────────────
# 2026-09-24: real feedback - "Desktop Obsidian shows a LocalSync folder
# again, but should be in Projects/". The folder is now a per-vault
# setting: one line in the hidden $VAULT/.localsync_folder (e.g.
# "Projects/LocalSync"), set from the phone app's Settings and synced
# like any other file. Mirrors lib/services/localsync_folder.dart
# exactly - same file, same cleaning rules, same default - so phone
# and desktop always write to the same place. No file or an unsafe
# value means the default, LocalSync.
localsync_folder() {
  local raw="" seg out=""
  if [[ -f "$VAULT/.localsync_folder" ]]; then
    raw=$(grep -m1 -v '^[[:space:]]*$' "$VAULT/.localsync_folder" 2>/dev/null || true)
  fi
  raw="${raw//\\//}"
  raw="$(echo "$raw" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
  if [[ -z "$raw" || "$raw" == /* ]]; then echo "LocalSync"; return; fi
  local IFS='/'
  local -a parts
  read -ra parts <<< "$raw"
  for seg in "${parts[@]}"; do
    seg="$(echo "$seg" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    [[ -z "$seg" ]] && continue
    if [[ "$seg" == .* ]]; then echo "LocalSync"; return; fi
    out="${out:+$out/}$seg"
  done
  echo "${out:-LocalSync}"
}

# Hidden, never-synced backup folder - see hide_backups below.
HIDDEN_BACKUPS=".localsync_backups"

# repo-name.txt lives in the LocalSync folder; a vault linked before the
# folder setting existed still has it in the default LocalSync/, which
# is read as a fallback (never moved or recreated - one name per vault).
ensure_repo_name() {
  local folder name_file
  folder="$(localsync_folder)"
  name_file="$folder/repo-name.txt"
  if [[ ! -f "$name_file" && -f "LocalSync/repo-name.txt" ]]; then
    name_file="LocalSync/repo-name.txt"
  fi
  if [[ -f "$name_file" ]]; then
    log "Repo: $(cat "$name_file")"
    return 0
  fi
  local base default_name
  base=$(basename "$BARE_REPO")
  base="${base%.git}"
  default_name=$(echo "$base" | tr '_-' ' ' | sed -e 's/\b\(.\)/\u\1/g')
  mkdir -p "$folder"
  echo "$default_name" > "$name_file"
  log "Repo: $default_name (name file created - rename it in Obsidian any time)"
}

# ── Lock: one run at a time ───────────────────────────────────────────────────
exec 9>"$LOCK"
# 2026-11-17 owner, real test: the phone's Desktop sync arrived while the push hook's own run held the lock, was
# skipped ("Already running"), and the phone pulled before that run had saved the conflict - so the conflict only
# reached the phone on a 2nd Desktop sync. A run the phone asked for (LOCALSYNC_WAIT=1) now waits up to 60 seconds
# for the lock, then does its own full round; cron and the hook still skip.
if [ "${LOCALSYNC_WAIT:-0}" = 1 ]; then
  flock -w 60 9 || { SKIPPED=1; log "Still busy after 60 seconds — skipping"; exit 0; }
else
  flock -n 9 || { SKIPPED=1; log "Already running — skipping"; exit 0; }
fi

# ── Backup before the first sync ──────────────────────────────────────────────
# 2026-09-25: user - "Desktop backup, absolutely, but inform user it actions
# and the location." The phone copies its vault before its first sync
# (lib/services/vault_backup.dart); the desktop now does the same, once per
# vault, before this script ever merges into it. The copy goes OUTSIDE the
# vault, in ~/Documents/LocalSync Backups/ - inside, it would be committed
# and synced to the phone, doubling the vault on a phone's small storage.
# A marker in $HOME (not in the vault, so it never syncs) keeps it to once.
BACKUP_ROOT="${LOCALSYNC_BACKUP_ROOT:-$HOME/Documents/LocalSync Backups}"
first_backup_marker="$HOME/.localsync_first_backup_$(printf '%s' "$VAULT" | cksum | cut -d' ' -f1)"
if [[ ! -f "$first_backup_marker" ]]; then
  if [[ -d "$VAULT" && -n "$(ls -A "$VAULT" 2>/dev/null)" ]]; then
    backup_dest="$BACKUP_ROOT/$(basename "$VAULT") $(date '+%Y%m%d%H%M')"
    mkdir -p "$backup_dest" || die "Cannot create backup folder: $backup_dest"
    cp -a "$VAULT/." "$backup_dest/" || die "Backup before first sync failed - nothing synced: $VAULT -> $backup_dest"
    log "Backed up $VAULT before its first sync -> $backup_dest"
  fi
  echo "$VAULT" > "$first_backup_marker"
fi

# ── Bootstrap: clone the working copy on first run ────────────────────────────
# docs/desktop-setup.md only ever documented creating the bare repo -
# nothing clones a working copy from it. First run does that instead of
# requiring a separate manual step.
if [[ ! -d "$VAULT" ]]; then
  [[ -d "$BARE_REPO" ]] || die "Bare repo not found: $BARE_REPO (see docs/desktop-setup.md)"
  mkdir -p "$(dirname "$VAULT")"
  git clone "$BARE_REPO" "$VAULT" || die "Clone failed: $BARE_REPO -> $VAULT"
  log "First run - cloned working copy from $BARE_REPO"
fi

[[ -d "$VAULT/.git" ]] || die "Not a git repo: $VAULT"

# 2026-10-26: real report - a phone note pushed 45 s after a cron run sat
# unseen on the desktop for up to 5 min. A post-receive hook in the bare
# repo runs this same script 2 s after any push, so the phone's push shows
# on the desktop within seconds; cron stays as the fallback (the flock above
# skips a run that overlaps another). Our own push triggers the hook too,
# which only logs "Already in sync" and ends - no loop. Installed here, not
# by setup.sh, so every existing install gets it on its next run. A hook the
# person wrote themselves (no LocalSync marker) is never touched.
install_push_hook() {
  # 2026-11-13: real case - two desktop folders synced with ONE bare repo, and each run rewrote the hook with only its
  # own folder, so a phone push often updated the other folder and the real vault waited for cron. The hook now holds
  # one line per folder and runs them one after another (they share one lock, so in parallel one would skip).
  local hook="$BARE_REPO/hooks/post-receive" self line tmp
  [[ -d "$BARE_REPO/hooks" ]] || return 0
  self=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null) || return 0
  line="env HOME=$(printf '%q' "$HOME") PATH=/usr/local/bin:/usr/bin:/bin LOCALSYNC_BARE_REPO=$(printf '%q' "$BARE_REPO") LOCALSYNC_VAULT=$(printf '%q' "$VAULT") LOCALSYNC_BRANCH=$(printf '%q' "$BRANCH") LOCALSYNC_LOG=$(printf '%q' "$LOG") LOCALSYNC_BACKUP_ROOT=$(printf '%q' "${LOCALSYNC_BACKUP_ROOT:-$HOME/Documents/LocalSync Backups}")${LOCALSYNC_NAME:+ LOCALSYNC_NAME=$(printf '%q' "$LOCALSYNC_NAME")} $(printf '%q' "$self")   # vault: $VAULT"
  if [[ -e "$hook" ]]; then
    grep -q "^# LocalSync post-receive hook" "$hook" 2>/dev/null || { log "  Push hook skipped: $hook is not LocalSync's own"; return 0; }
    grep -qxF -- "$line" "$hook" && return 0
  fi
  tmp="$hook.tmp.$$"
  {
    printf '%s\n' '#!/bin/bash' \
      '# LocalSync post-receive hook (written by localsync_sync.sh - one line per desktop folder that syncs with this repo)' \
      'unset GIT_DIR GIT_WORK_TREE GIT_QUARANTINE_PATH GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES' \
      'if [[ "$1" != --run ]]; then setsid nohup "$0" --run >/dev/null 2>&1 </dev/null & exit 0; fi' \
      'sleep 2'
    # keep the other folders' lines (a stale line for this same folder is replaced)
    [[ -e "$hook" ]] && grep -E '^env .*   # vault: ' "$hook" | grep -vF -- "   # vault: $VAULT" || true
    printf '%s\n' "$line" 'exit 0'
  } > "$tmp" && chmod +x "$tmp" && mv "$tmp" "$hook" && log "  Push hook installed: phone pushes now sync within seconds"
}
install_push_hook || true
# 2026-09-27: a vault folder linked to a DIFFERENT bare repo than this
# run's LOCALSYNC_BARE_REPO would sync that other repo instead, silently
# (everything below uses the vault's own origin). Seen live: a first
# setup sent the wrong vault path. Refuse instead - nothing is touched.
abs_repo() { local p="$1"; [[ "$p" == /* ]] || p="$HOME/$p"; (cd "$p" 2>/dev/null && pwd -P) || echo "$p"; }
VAULT_ORIGIN=$(git -C "$VAULT" remote get-url origin 2>/dev/null || true)
if [[ -n "$VAULT_ORIGIN" && "$VAULT_ORIGIN" != *://* && "$VAULT_ORIGIN" != *@*:* ]] &&
   [[ "$(abs_repo "$VAULT_ORIGIN")" != "$(abs_repo "$BARE_REPO")" ]]; then
  die "WRONG FOLDER - $VAULT syncs with $VAULT_ORIGIN, not $BARE_REPO. Refusing to sync, nothing changed. Fix the desktop vault path in LocalSync's Settings."
fi
command -v python3 >/dev/null || die "python3 not found"
if [[ -z "${LOCALSYNC_REPAIR_PY:-}" ]]; then
  mkdir -p "$(dirname "$REPAIR_PY")"
  cat > "$REPAIR_PY.tmp.$$" <<'LOCALSYNC_PY'
import sys, os, re

path = sys.argv[1]
other_label = os.environ.get('SYNCO_OTHER_LABEL', 'other device').strip() or 'other device'
other_time  = os.environ.get('SYNCO_OTHER_TIME', '').strip()

try:
    with open(path, 'r', encoding='utf-8', errors='replace') as f:
        content = f.read()
except OSError as e:
    print(f"ERROR: cannot read {path}: {e}", file=sys.stderr)
    sys.exit(1)

# 2026-11-10 owner: "not just my diary - all users' text". git calls any two edits on the same or neighbouring
# lines a conflict. Mid-merge the real common ancestor is in the index (stage 1), so everything the two sides changed
# in different places - or added at the same gap - is combined here with no box at all. Only a line BOTH sides
# rewrote is left for the box flow below. Mirrors conflict_repair.dart's mergeThreeWayLines (unit-tested there).
import subprocess

class DiffTooLarge(Exception):
    pass

MAX_EDIT_DISTANCE = 2000

def _diff_lines(a, b):
    # Myers' O(ND) diff (what git uses): cost follows the number of CHANGED lines, not the note size.
    # Shared start and end are skipped first; inside a changed run deletions come before insertions.
    pre = 0
    while pre < len(a) and pre < len(b) and a[pre] == b[pre]:
        pre += 1
    suf = 0
    while suf < len(a) - pre and suf < len(b) - pre and a[len(a) - 1 - suf] == b[len(b) - 1 - suf]:
        suf += 1
    mid = _myers(a[pre:len(a) - suf], b[pre:len(b) - suf])
    out = [('eq', x) for x in a[:pre]]
    dels, ins = [], []
    for op in mid + [('eq', None)]:
        if op[0] == 'base':
            dels.append(op)
        elif op[0] == 'other':
            ins.append(op)
        else:
            out.extend(dels); out.extend(ins); dels, ins = [], []
            if op[1] is not None:
                out.append(op)
    out.extend(('eq', x) for x in a[len(a) - suf:])
    return out

def _myers(a, b):
    n, m = len(a), len(b)
    if n == 0:
        return [('other', l) for l in b]
    if m == 0:
        return [('base', l) for l in a]
    limit = min(n + m, MAX_EDIT_DISTANCE)
    v = {1: 0}
    trace = []
    found = None
    for d in range(limit + 1):
        trace.append(dict(v))
        for k in range(-d, d + 1, 2):
            if k == -d or (k != d and v.get(k - 1, -1) < v.get(k + 1, -1)):
                x = v.get(k + 1, 0)
            else:
                x = v.get(k - 1, 0) + 1
            y = x - k
            while x < n and y < m and a[x] == b[y]:
                x += 1; y += 1
            v[k] = x
            if x >= n and y >= m:
                found = d
                break
        if found is not None:
            break
    if found is None:
        raise DiffTooLarge()
    rev = []
    x, y = n, m
    for d in range(found, 0, -1):
        snap = trace[d]
        k = x - y
        if k == -d or (k != d and snap.get(k - 1, -1) < snap.get(k + 1, -1)):
            prev_k = k + 1
        else:
            prev_k = k - 1
        prev_x = snap.get(prev_k, 0)
        prev_y = prev_x - prev_k
        while x > prev_x and y > prev_y:
            rev.append(('eq', a[x - 1])); x -= 1; y -= 1
        if x == prev_x:
            rev.append(('other', b[y - 1])); y -= 1
        else:
            rev.append(('base', a[x - 1])); x -= 1
    while x > 0 and y > 0:
        rev.append(('eq', a[x - 1])); x -= 1; y -= 1
    rev.reverse()
    return rev

def _fill(diff, kept, gaps):
    k = 0
    for op, text in diff:
        if op == 'eq':
            k += 1
        elif op == 'base':
            kept[k] = False; k += 1
        else:
            gaps[k].append(text)

_STUB = re.compile(r'^(#{1,6}) (\d{1,11})$')

def _entry_heading(lines, stub):
    for l in lines:
        m = re.match(r'^(#{1,6}) (\d+)\s*$', l)
        if m and m.group(1) == stub.group(1) and len(m.group(2)) > len(stub.group(2)) and m.group(2).startswith(stub.group(2)):
            return m.group(2)
    return None

_JTIME_RE = re.compile(r'^[~\u2248]?\s?((?:[01]\d|2[0-3])[0-5]\d)(?:ish\b|[ap]\.?m\b\.?|hrs?\b|h\b|[?~]|\b)', re.I)

def _jtime_of(text):
    hhmm = int(_JTIME_RE.match(text).group(1))
    ap = re.match(r'^[~\u2248]?\s?\d{4}\s?([ap])\.?m\b', text, re.I)
    if ap:
        h = hhmm // 100
        pm = ap.group(1).lower() == 'p'
        if h == 12:
            h = 12 if pm else 0
        elif pm and h < 12:
            h += 12
        hhmm = h * 100 + hhmm % 100
    return hhmm

def _time_ordered_gap(ours, theirs, theirs_first=False):
    # 2026-11-13: both sides added in the same gap and every paragraph starts with a journal time -> sort by time.
    # Mirrors _timeOrderedGap in conflict_repair.dart. Anything else returns None (ours then theirs).
    if not ours or not theirs:
        return None
    # 2026-11-15: an untimed paragraph belongs to the timed entry above it (same side) and moves with it;
    # a side whose first paragraph has no time still returns None. Mirrors _entriesWithFollowers.
    def entries(lines):
        out = []
        for q in [q.strip() for q in re.split(r'\n\s*\n', '\n'.join(lines)) if q.strip()]:
            if _JTIME_RE.match(q):
                out.append(q)
            elif not out:
                return None
            else:
                out[-1] += '\n\n' + q
        return out
    op, tp = entries(ours), entries(theirs)
    if op is None or tp is None:
        return None
    paras = op + tp
    if not paras:
        return None
    # 2026-11-14 owner: same time on both sides -> the side that saved its change earlier goes first
    # (theirs_first, from the commits' author times); within one side the typed order stays.
    paras = [q for _, _, _, q in sorted((_jtime_of(q), 0 if (i < len(op)) != theirs_first else 1, i, q)
                                        for i, q in enumerate(paras))]
    lines = []
    if not ours[0].strip() or not theirs[0].strip():
        lines.append('')
    for i, q in enumerate(paras):
        if i:
            lines.append('')
        lines.extend(q.split('\n'))
    if not ours[-1].strip() or not theirs[-1].strip():
        lines.append('')
    return lines

def times_out_of_order_by_merge(inputs, merged):
    # 2026-11-14: a wrong-order pair the merge created (not already in an input) is a conflict for the person.
    # Mirrors timesOutOfOrderByMerge in conflict_repair.dart.
    def timed(t):
        return [(_jtime_of(l), l) for l in t.split('\n') if _JTIME_RE.match(l)]
    def inversions(x):
        out = set()
        if len(x) > 400:
            return out
        for i in range(len(x)):
            for j in range(i + 1, len(x)):
                if x[j][0] < x[i][0]:
                    out.add((x[i][1], x[j][1]))
        return out
    m = timed(merged)
    if len(m) > 400:
        return False
    known = set()
    for i in inputs:
        known |= inversions(timed(i))
    return any(p not in known for p in inversions(m))

def merge_three_way_lines(base, ours, theirs, theirs_first=False):
    # 2026-11-15: an empty common version has NO lines (split would give one blank line that both sides "changed",
    # boxing two notes that only added). Mirrors _mergeThreeWayLines.
    bl = base.split('\n') if base.strip() else []
    ok = [True] * len(bl); tk = [True] * len(bl)
    og = [[] for _ in range(len(bl) + 1)]; tg = [[] for _ in range(len(bl) + 1)]
    _fill(_diff_lines(bl, ours.split('\n')), ok, og)
    _fill(_diff_lines(bl, theirs.split('\n')), tk, tg)
    newest_first = set()
    shared = [[] for _ in range(len(bl) + 1)]
    for k in range(len(bl)):
        if not ok[k] and not tk[k]:
            # 2026-11-14: the same edit on both sides is agreement (mirrors conflict_repair.dart)
            o, t = og[k + 1], tg[k + 1]
            n = 0
            while n < len(o) and n < len(t) and o[n] == t[n]:
                n += 1
            if not _STUB.match(bl[k]) and n > 0:
                shared[k + 1].extend(o[:n]); del o[:n]; del t[:n]
                continue
            stub = _STUB.match(bl[k])
            oh = _entry_heading(og[k + 1], stub) if stub else None
            th = _entry_heading(tg[k + 1], stub) if stub else None
            if oh is None or th is None or oh == th:
                return None
            if int(th) > int(oh):
                newest_first.add(k + 1)
    out = []
    def gap(g):
        out.extend(shared[g])
        if g in newest_first:
            out.extend(tg[g]); out.extend(og[g])
        else:
            out.extend(_time_ordered_gap(og[g], tg[g], theirs_first) or (og[g] + tg[g]))
    gap(0)
    for k in range(len(bl)):
        if ok[k] and tk[k]:
            out.append(bl[k])
        gap(k + 1)
    _text = '\n'.join(out)
    return None if times_out_of_order_by_merge([ours, theirs], _text) else _text

def _theirs_saved_earlier():
    # The other device's commit was saved earlier than ours (author time = newest file save time, see the commit step).
    def _at(ref):
        r = subprocess.run(['git', 'log', '-1', '--format=%at', ref], capture_output=True, text=True)
        return int(r.stdout.strip()) if r.returncode == 0 and r.stdout.strip().isdigit() else None
    o, t = _at('HEAD'), _at('MERGE_HEAD')
    return o is not None and t is not None and t < o

def _git_stage(n):
    rel = path if path.startswith('./') else './' + path
    r = subprocess.run(['git', 'show', f':{n}:{rel}'], capture_output=True)
    return r.stdout.decode('utf-8', errors='replace') if r.returncode == 0 else None

try:
    _base, _ours, _theirs = _git_stage(1), _git_stage(2), _git_stage(3)
    # 2026-11-15 real test: both devices created the same day's note (Nov 15th) on their own, so git has no common
    # version (stage 1 missing) and the note was boxed. Same as the phone's mergeTwoWayLines: the lines both copies
    # share stand in for the common version, everything else is an addition from one side and is kept.
    if _base is None and _ours is not None and _theirs is not None:
        _base = '\n'.join(x for op, x in _diff_lines(_ours.split('\n'), _theirs.split('\n')) if op == 'eq')
    if _base is not None and _ours is not None and _theirs is not None and '<<<<<<< ' in content:
        _too_large = False
        try:
            _merged = merge_three_way_lines(_base, _ours, _theirs, _theirs_saved_earlier())
        except DiffTooLarge:
            _merged, _too_large = None, True
        if _too_large:
            # Changed a lot on both devices: no box around thousands of lines. This device's version stays whole,
            # the other device's complete copy is saved next to the backups, and the log says so plainly.
            _bk = os.environ.get('SYNCO_BACKUP_DIR', '').strip()
            if _bk:
                os.makedirs(_bk, exist_ok=True)
                _stem = os.path.basename(path)[:-3] if path.endswith('.md') else os.path.basename(path)
                _ts = __import__('datetime').datetime.now().strftime('%Y%m%d%H%M')
                for _lab, _txt in (('desktop version', _ours), ('phone version', _theirs)):
                    _f = os.path.join(_bk, f'{_stem} - {_lab} - {_ts}.md')
                    if not os.path.exists(_f):
                        with open(_f, 'w', encoding='utf-8') as _h:
                            _h.write(_txt)
            with open(path, 'w', encoding='utf-8') as f:
                f.write(_ours)
            print(f"Changed a lot on both devices: kept this desktop's version, saved the phone's complete copy to the backups folder (nothing lost): {path}")
            sys.exit(2)
        if _merged is not None:
            _bk = os.environ.get('SYNCO_BACKUP_DIR', '').strip()
            if _bk:
                os.makedirs(_bk, exist_ok=True)
                _stem = os.path.basename(path)[:-3] if path.endswith('.md') else os.path.basename(path)
                _ts = __import__('datetime').datetime.now().strftime('%Y%m%d%H%M')
                for _lab, _txt in (('before auto-merge, desktop version', _ours), ('before auto-merge, phone version', _theirs)):
                    _f = os.path.join(_bk, f'{_stem} - {_lab} - {_ts}.md')
                    if not os.path.exists(_f):
                        with open(_f, 'w', encoding='utf-8') as _h:
                            _h.write(_txt)
            with open(path, 'w', encoding='utf-8') as f:
                f.write(_merged)
            print(f"Combined automatically (changes in different places, no box needed): {path}")
            sys.exit(2)
except SystemExit:
    raise
except Exception as e:
    print(f"3-way merge skipped ({e}): {path}", file=sys.stderr)

is_kanban = bool(re.search(r'^kanban-plugin:', content, re.MULTILINE))

# 2026-11-26: each marker anchored to its own line, so an EMPTY side stays inside its own conflict (Kanban board loss)
full_pattern = re.compile(
    r'^<<<<<<< [^\n]*\n(.*?)^=======\n(.*?)^>>>>>>> [^\n]*\n?',
    re.MULTILINE | re.DOTALL,
)
partial_pattern = re.compile(r'^<<<<<<< [^\n]*\n', re.MULTILINE)
# orphan markers: `>>>>>>> <ref>` with no opener, plus the `=======` directly above it (2026-10-22 Kanban data loss)
orphan_pattern = re.compile(r'^(?:=======\n)?>>>>>>> [\w./-]+[ \t]*(?:\n|$)', re.MULTILINE)

count = [0]
deduped = [0]
auto_appended = [0]

def normalize(text):
    return re.sub(r'\s+', ' ', text).strip()

# 2026-10-21: same rule as conflict_repair.dart's _journalTimePattern - a real clock time, optionally approximate
# (0650ish, 0650?, ~0650, 0650h, 0650am); "0650ish ..." used to count as untimed and ended up at the end of the page.
JOURNAL_TIME_RE = re.compile(r'^[~\u2248]?\s?((?:[01]\d|2[0-3])[0-5]\d)(?:ish\b|[ap]\.?m\b\.?|hrs?\b|h\b|[?~]|\b)', re.I)
_AMPM_RE = re.compile(r'^[~\u2248]?\s?\d{4}\s?([ap])\.?m\b', re.I)

def journal_time_of(text):
    # HHMM for sorting; 12-hour style is converted ("0650 pm" -> 1850, "1205 am" -> 0005), like conflict_repair.dart
    hhmm = int(JOURNAL_TIME_RE.match(text).group(1))
    ap = _AMPM_RE.match(text)
    if ap:
        h = hhmm // 100
        pm = ap.group(1).lower() == 'p'
        if h == 12:
            h = 12 if pm else 0
        elif pm and h < 12:
            h += 12
        hhmm = h * 100 + hhmm % 100
    return hhmm
# Mirrors conflict_repair.dart's calloutHeaderPattern (either dash).
CALLOUT_HEADER_RE = re.compile(
    r'^\[!(?:info|warning)\][+-] SYNC CONFLICT [-—] (.+?) \(review and delete one[^)]*\)[^\n]*$',
    re.M)

def _split_paragraphs(text):
    return [p.strip() for p in re.split(r'\n\s*\n', text) if p.strip()]

def chronologically_ordered_if_journal(ours, theirs_remaining):
    # 2026-09-07: real feedback, live - two unrelated journal entries
    # (each a paragraph starting with a bare HHMM time, this user's real
    # journal convention - "2105 salad...", "0715 I left...") landing on
    # opposite sides of an auto-merge used to just concatenate ours-then-
    # theirs regardless of what time of day either actually happened, so
    # an earlier entry could land stacked below a later one. When every
    # paragraph on both sides matches that exact HHMM shape, re-sort the
    # combined paragraphs chronologically instead of using arrival order.
    # Anything that doesn't match - Kanban cards, to-dos, ordinary prose
    # without a leading time - returns None and leaves the caller's
    # original ours-then-theirs order untouched. Only ever reorders whole
    # paragraphs; never drops, splits, or duplicates one. Mirrors
    # conflict_repair.dart's chronologicallyOrderedIfJournal() exactly -
    # keep both in sync if either changes.
    paras = _split_paragraphs(ours) + _split_paragraphs(theirs_remaining)
    if not paras or not all(JOURNAL_TIME_RE.match(p) for p in paras):
        return None
    paras.sort(key=journal_time_of)
    return "\n\n".join(paras)

def dedupe_and_check_append(ours, theirs):
    ours_lines = ours.splitlines()
    theirs_lines = theirs.splitlines()
    overlap = 0
    max_check = min(len(ours_lines), len(theirs_lines))
    for i in range(1, max_check + 1):
        if ours_lines[-i:] == theirs_lines[:i]:
            overlap = i
    remaining = theirs_lines[overlap:]
    if not remaining:
        return ours, True

    # 2026-09-07: real gap found - the Dart port (conflict_repair.dart's
    # dedupeAndCheckAppend) added this exact guard on 2026-08-17 after a
    # real device bug: two sibling edits to the same line (both sides
    # rewrote line 1 to different text) have overlap == 0 by definition,
    # yet "theirs isn't a duplicate substring of ours" trivially passes
    # for any two different strings - so every genuine same-line
    # conflict silently auto-merged with no warning instead of ever
    # reaching manual review. This script never got that fix, meaning
    # the unattended desktop cron (which runs this file, no one
    # watching) could still silently combine a real same-line collision
    # right now. Requiring overlap > 0 means theirs must genuinely be
    # "ours plus more" (a continuation) - not just "text that happens to
    # differ". Keep this in sync with the Dart port if either changes.
    if overlap == 0:
        return None, False

    ours_set = set(l.strip() for l in ours_lines if l.strip())
    remaining_nonblank = [l for l in remaining if l.strip()]
    if remaining_nonblank and all(l.strip() not in ours_set for l in remaining_nonblank):
        theirs_remaining = "\n".join(remaining).strip()
        ordered = chronologically_ordered_if_journal(ours, theirs_remaining)
        merged = ordered if ordered is not None else ours + "\n\n" + theirs_remaining
        if ordered is None and times_out_of_order_by_merge([ours, theirs_remaining], merged):
            return None, False   # 2026-11-13: would put a timed entry in the wrong place -> a conflict for the person
        return merged, True
    return None, False

def merge_both(m):
    count[0] += 1
    ours   = m.group(1).strip()
    theirs = m.group(2).strip()

    if normalize(ours) == normalize(theirs):
        deduped[0] += 1
        return f'{ours}\n'

    # 2026-09-27: real incident - a retried first link stacked the same
    # version 3x in one note. If theirs' text is already in ours (as
    # plain text or inside an earlier SYNC CONFLICT callout), nothing is
    # lost by keeping ours - never add another copy. Mirrors
    # conflict_repair.dart's dedupeVersions.
    ours_unquoted = normalize(re.sub(r'(?m)^(> ?)+', '', ours))
    if normalize(theirs) and normalize(theirs) in ours_unquoted:
        deduped[0] += 1
        return f'{ours}\n'

    merged, ok = dedupe_and_check_append(ours, theirs)
    if ok:
        auto_appended[0] += 1
        return f'{merged}\n'

    # 2026-11-10 real case (owner's diary): both devices wrote their OWN new dated entry
    # (`## 202611100815` / `## 202611101328`) at the same spot. Two different dated headings are two
    # entries, not one in dispute - both stay as normal entries, newest first, no callout. Mirrors
    # conflict_repair.dart's _datedEntryHeading rule. Kanban boards keep the old handling.
    if not is_kanban:
        dated = re.compile(r'^#{1,6} (\d{8,14})[ \t]*$')
        oh = dated.match(ours.split('\n')[0])
        th = dated.match(theirs.split('\n')[0])
        if oh and th and oh.group(1) != th.group(1) and normalize(theirs) not in normalize(ours) and normalize(ours) not in normalize(theirs):
            auto_appended[0] += 1
            if int(th.group(1)) > int(oh.group(1)):
                return f'{theirs}\n\n{ours}\n'
            return f'{ours}\n\n{theirs}\n'

    if is_kanban:
        other_lines = '\n'.join(
            f'%% CONFLICT-OTHER ({other_label}): {line} %%' for line in theirs.splitlines()
        )
        return f'{ours}\n{other_lines}\n'
    else:
        label = other_label
        if other_time:
            label = f'{other_label} — {other_time}'
        # 2026-09-28: real Sep 28th journal - theirs already held the
        # phone's own unresolved SYNC CONFLICT boxes, and this wrapped
        # them whole inside a new box ("> > [!info]-"), which the phone
        # then merged a second time. Flatten instead, same as the app's
        # extractStackedVersions: every stacked version becomes its own
        # top-level box, and any version already in ours is skipped.
        theirs_unq = re.sub(r'(?m)^(> ?)+', '', theirs)
        heads = list(CALLOUT_HEADER_RE.finditer(theirs_unq))
        pieces = []
        if heads:
            pre = theirs_unq[:heads[0].start()].strip()
            if pre:
                pieces.append((label, pre))
            for i, h in enumerate(heads):
                end = heads[i + 1].start() if i + 1 < len(heads) else len(theirs_unq)
                body = theirs_unq[h.end():end].strip()
                if body:
                    # "yours" was the phone's own side - name it here.
                    lab = h.group(1)
                    pieces.append((label if lab == 'yours' else lab, body))
        else:
            pieces.append((label, theirs))
        seen = set()
        kept = []
        for lab, body in pieces:
            key = normalize(body)
            if key and key not in ours_unquoted and key not in seen:
                seen.add(key)
                kept.append((lab, body))
        if not kept:
            deduped[0] += 1
            return f'{ours}\n'
        # 2026-11-11 owner: "if the app can't, don't dump verbose text on the desktop". Nobody is at the screen
        # when this unattended run finds a clash, and it cannot know which wording is wanted. So the note gets NO
        # box and NO extra text: this desktop's wording stays as plain text, and BOTH wordings of the clash are saved
        # whole in the backups folder as "pending" copies for the phone's left/right screen. Nothing is lost.
        _bk = os.environ.get('SYNCO_BACKUP_DIR', '').strip()
        if _bk:
            os.makedirs(_bk, exist_ok=True)
            _stem = os.path.basename(path)[:-3] if path.endswith('.md') else os.path.basename(path)
            _ts = __import__('datetime').datetime.now().strftime('%Y%m%d%H%M')
            _phone = '\n\n'.join(body for _lab, body in kept)
            for _lab, _txt in (('pending, desktop wording', ours), ('pending, phone wording', _phone)):
                _f = os.path.join(_bk, f'{_stem} - {_lab} - {_ts}.md')
                if not os.path.exists(_f):
                    with open(_f, 'w', encoding='utf-8') as _h:
                        _h.write(_txt + '\n')
        # The phone reads the clash from a hidden, synced folder (the backups folder stays on this desktop only).
        # File name = url-quoted note path + stamp + side; the phone shows them left/right and moves them to
        # resolved/ once the user picks.
        _pd = os.environ.get('SYNCO_PENDING_DIR', '').strip()
        if _pd:
            from urllib.parse import quote as _q
            _vault = os.environ.get('SYNCO_VAULT', '').strip() or os.getcwd()
            _rel = os.path.relpath(os.path.abspath(path), _vault)
            os.makedirs(_pd, exist_ok=True)
            _key = _q(_rel, safe='') + '.' + __import__('datetime').datetime.now().strftime('%Y%m%d%H%M%S')
            for _side, _txt in (('desktop', ours), ('phone', '\n\n'.join(body for _lab, body in kept))):
                with open(os.path.join(_pd, f'{_key}.{_side}.md'), 'w', encoding='utf-8') as _h:
                    _h.write(_txt + '\n')
        return f'{ours}\n'

fixed = full_pattern.sub(merge_both, content)

partial_count = len(partial_pattern.findall(fixed))
if partial_count:
    fixed = partial_pattern.sub('', fixed)
    count[0] += partial_count
    print(f"Stripped {partial_count} partial conflict marker(s): {path}")

orphan_count = len(orphan_pattern.findall(fixed))
if orphan_count:
    fixed = orphan_pattern.sub('', fixed)
    count[0] += orphan_count
    print(f"Stripped {orphan_count} orphan conflict marker(s): {path}")

if count[0] == 0:
    print(f"No conflict markers: {path}")
    sys.exit(0)

try:
    with open(path, 'w', encoding='utf-8') as f:
        f.write(fixed)
except OSError as e:
    print(f"ERROR: cannot write {path}: {e}", file=sys.stderr)
    sys.exit(1)

reviewed = count[0] - deduped[0] - auto_appended[0]
print(f"Repaired {count[0]} conflict(s) — {deduped[0]} identical (auto), {auto_appended[0]} appended (auto), {reviewed} flagged for review: {path}")
sys.exit(2)
LOCALSYNC_PY
  mv -f "$REPAIR_PY.tmp.$$" "$REPAIR_PY"
fi
[[ -f "$REPAIR_PY" ]] || die "repair_conflicts.py missing: $REPAIR_PY"

cd "$VAULT" || die "Cannot cd to $VAULT"
SYNC_STARTED=$SECONDS
log "=== localsync_sync start ==="

# ── Stale git locks ───────────────────────────────────────────────────────────
# 2026-10-13: an index.lock left behind by a killed git (empty, 29 h old)
# stopped every sync. A lock older than 10 minutes with no git running is
# leftover, not in use. Moved aside (never deleted) so git can carry on.
STALE_LOCKS="${LOCALSYNC_STALE_LOCKS:-$HOME/.local/share/localsync/stale_locks}"
if ! pgrep -x git >/dev/null 2>&1; then
  while IFS= read -r -d '' lock; do
    mkdir -p "$STALE_LOCKS"
    dest="$STALE_LOCKS/$(basename "$lock")_$(date -r "$lock" '+%Y%m%d_%H%M')_$(date '+%Y%m%d%H%M%S')"
    mv -f "$lock" "$dest"
    log "  Stale git lock moved aside (left by a stopped git): .git/${lock#.git/} -> $dest"
  done < <(find .git -maxdepth 4 -name '*.lock' -type f -mmin +10 -print0 2>/dev/null)
fi
verify_repo_identity
ensure_repo_name
# Never stage the hidden backup folder (local to this desktop, not synced).
grep -qxF "/$HIDDEN_BACKUPS/" .git/info/exclude 2>/dev/null || { mkdir -p .git/info && echo "/$HIDDEN_BACKUPS/" >> .git/info/exclude; }

# ── Repair markdown/Kanban conflict markers ───────────────────────────────────
# 2026-10-21: real incident - Projects/LocalSync/LocalSync.md stayed
# unmerged (git status "UU") with no complete markers left on disk, so the
# repair above found nothing to do and every 5-minute run died on "real
# conflicts remain" for hours. The working copy is already the resolved
# text, git just needs it staged. Copy it to Conflict Backups first, then
# stage it. Only mid-merge, only for a file git lists as unmerged.
stage_unmerged_without_markers() {
  local file="${1#./}"
  [[ -f ".git/MERGE_HEAD" ]] || return 0
  git diff --name-only --diff-filter=U | grep -qxF -- "$file" || return 0
  local backup_dir="$VAULT/$HIDDEN_BACKUPS/Conflict Backups" base
  base="$(basename "$file")"
  mkdir -p "$backup_dir"
  cp -p -- "$file" "$backup_dir/${base%.md} - unmerged $(date '+%Y%m%d%H%M').md"
  git add -- "$file"
  log "  ✓ No markers left, staged as is (copy in $HIDDEN_BACKUPS/Conflict Backups): $file"
}

repair_md_conflicts() {
  local repaired=0
  while IFS= read -r -d '' file; do
    log "  ⚠ Conflict markers: $file"
    rc=0; SYNCO_VAULT="$VAULT" SYNCO_PENDING_DIR="$VAULT/.localsync_pending" SYNCO_BACKUP_DIR="$VAULT/$HIDDEN_BACKUPS/Conflict Backups" python3 "$REPAIR_PY" "$file" || rc=$?
    if [[ "$rc" = "2" ]]; then
      log "  ✓ Repaired: $file"
      repaired=1
    elif [[ "$rc" = "0" ]]; then
      log "  ⚠ grep matched $file but python found no complete markers"
      stage_unmerged_without_markers "$file"
    else
      log "  ERROR: repair failed for $file (exit $rc) — markers left for manual fix"
    fi
  done < <(grep -rlZ --include="*.md" --exclude-dir=.git --exclude-dir="$HIDDEN_BACKUPS" -E "^(<<<<<<< |>>>>>>> [A-Za-z0-9./_-]+[[:space:]]*$)" . 2>/dev/null || true)

  if [[ "$repaired" = "1" ]]; then
    git add -- '*.md'
    # Mid-merge, staging and leaving the actual commit to
    # finish_merge_if_ready (called once, after every repair pass has
    # run) - committing here directly would risk git's own hard refusal
    # ("you have unmerged files") if a whole-file conflict is still
    # pending in the same merge. Outside a merge (the plain repair pass
    # at script start, stray markers with no active merge at all),
    # there's no finish_merge_if_ready to rely on, so commit directly.
    if [[ ! -f ".git/MERGE_HEAD" ]] && ! git diff --cached --quiet; then
      git commit -m "Merge conflicts (both sides kept) $(date '+%Y-%m-%d %H:%M:%S')"
      log "  ✓ Markdown repair committed"
    fi
  fi
}

# ── Back up and resolve conflicts on any non-.md file ─────────────────────────
# Mirrors sync_service.dart's repairBinaryConflictsOnDisk exactly - same
# backup folder, same filename shape, same "keep ours" default. A real
# conflict on a binary/generic file can't be text-merged or wrapped in a
# callout, so this is the whole-file equivalent of the markdown repair
# above, not an afterthought.
repair_binary_conflicts() {
  local backup_dir="$VAULT/$HIDDEN_BACKUPS/Conflict Backups"
  local resolved=0
  while IFS= read -r -d '' path; do
    [[ "$path" == *.md ]] && continue
    mkdir -p "$backup_dir"
    local base ts stem ext
    base="$(basename "$path")"
    ts="$(date '+%Y%m%d%H%M')"
    if [[ "$base" == *.* && "$base" != .* ]]; then
      stem="${base%.*}"
      ext=".${base##*.}"
    else
      stem="$base"
      ext=""
    fi

    local has_ours=0 has_theirs=0
    if git show ":2:$path" > "$backup_dir/$stem - yours - $ts$ext" 2>/dev/null; then
      has_ours=1
    else
      rm -f "$backup_dir/$stem - yours - $ts$ext"
    fi
    if git show ":3:$path" > "$backup_dir/$stem - $SYNCO_OTHER_LABEL - $ts$ext" 2>/dev/null; then
      has_theirs=1
    else
      rm -f "$backup_dir/$stem - $SYNCO_OTHER_LABEL - $ts$ext"
    fi

    if [[ "$has_ours" = "1" ]]; then
      cp "$backup_dir/$stem - yours - $ts$ext" "$path"
    elif [[ "$has_theirs" = "1" ]]; then
      cp "$backup_dir/$stem - $SYNCO_OTHER_LABEL - $ts$ext" "$path"
    else
      continue # both sides deleted it - nothing to keep, leave as-is
    fi
    git add -- "$path"
    log "  ✓ Whole-file conflict resolved (kept yours, backed up both): $path"
    resolved=1
  done < <(git diff --name-only --diff-filter=U -z 2>/dev/null || true)
  # 2026-08-27: real bug, found by actually running this against a real
  # conflict, not just reading it - a bare `[[ cond ]] && cmd` as a
  # function's LAST statement makes the function's own return status be
  # the test's status whenever cond is false (1, "failure"), which
  # set -e treats as a real error and kills the whole script with no
  # visible error message at all. `if/fi` (used here and everywhere
  # else in this file) doesn't have this problem - only this one bare
  # shorthand did.
  if [[ "$resolved" = "1" ]]; then
    log "  (whole-file conflicts staged - finish_merge_if_ready commits them)"
  fi
}

# 2026-08-27: real bug found and fixed while actually testing this
# against a genuine binary conflict (not just reading the code) -
# resolving to "ours" and staging it produces ZERO diff against HEAD
# whenever HEAD already IS "ours" mid-merge, which is always true here.
# The old per-repair-function "commit if git diff --cached isn't empty"
# check (still fine for repair_md_conflicts, which always rewrites
# content) silently no-op'd for a resolved-but-identical-to-HEAD binary
# conflict, leaving MERGE_HEAD stuck even though the conflict itself was
# genuinely, correctly resolved on disk. A second, related risk this
# also avoids: if BOTH a markdown AND a whole-file conflict exist in the
# same merge, letting repair_md_conflicts commit on its own the moment
# it finishes would hit git's own hard refusal ("you have unmerged
# files") while the binary conflict is still pending - committing only
# happens here, once, after every repair pass has had its turn.
finish_merge_if_ready() {
  [[ -f ".git/MERGE_HEAD" ]] || return 0
  [[ -z "$(git diff --name-only --diff-filter=U)" ]] || return 0
  git commit --no-edit
  log "  ✓ Merge commit finalized"
}

repair_conflicts() {
  repair_md_conflicts
  while IFS= read -r -d '' f; do
    [[ "$f" == *.md ]] && ! grep -q "^<<<<<<< " -- "$f" && stage_unmerged_without_markers "$f"
  done < <(git diff --name-only -z --diff-filter=U)
  repair_binary_conflicts
  finish_merge_if_ready
}

# 2026-10-21: owner - "I need the app to diagnose and fix it." When a merge
# stays stuck after every automatic repair, say exactly which files and why
# (the sentence reaches the phone through write_status), and leave nothing
# half-done: unresolved files are copied to Conflict Backups first, so
# whatever the user does next cannot lose them.
diagnose_stuck_merge() {
  local backup_dir="$VAULT/$HIDDEN_BACKUPS/Conflict Backups" code f n=0 list=""
  mkdir -p "$backup_dir"
  while IFS= read -r line; do
    code="${line:0:2}"; f="${line:3}"; f="${f//\"/}"
    case "$code" in UU|AA|DD|AU|UA|DU|UD) ;; *) continue ;; esac
    [[ -f "$f" ]] && cp -p -- "$f" "$backup_dir/$(basename "${f%.*}") - stuck $(date '+%Y%m%d%H%M').${f##*.}"
    case "$code" in
      UU|AA) list+="$f (edited on both devices), " ;;
      DU|UD) list+="$f (deleted on one device, edited on the other), " ;;
      *)     list+="$f (added or deleted on both), " ;;
    esac
    n=$((n+1))
  done < <(git status --porcelain)
  if (( n > 0 )); then
    FAIL_REASON="Merge stuck on $n file(s): ${list%, }. Copies are in $HIDDEN_BACKUPS/Conflict Backups. Open each in Obsidian, keep the text you want, then LocalSync -> : -> Desktop sync"
  else
    FAIL_REASON="Merge stuck with no conflicting file listed - a half-finished merge from an earlier run. Run: git status"
  fi
  log "  ⚠ Diagnosis: $FAIL_REASON"
}

# ── Recover from a previous crashed mid-merge ─────────────────────────────────
if [[ -f ".git/MERGE_HEAD" ]]; then
  log "⚠ Stuck MERGE_HEAD from previous run — resuming..."
  repair_conflicts
  if [[ -f ".git/MERGE_HEAD" ]]; then
    diagnose_stuck_merge
    die "$FAIL_REASON"
  fi
fi

repair_conflicts

# ── Keep backups out of the sync ──────────────────────────────────────────────
# 2026-09-30: copies of notes in a visible, synced LocalSync folder were
# indexed by Obsidian and its plugins as real notes - duplicate reminder
# popups, Rescue putting back 271 copies, the vault indexed three times.
# Backups now live in the vault's hidden .localsync_backups (Obsidian never
# indexes dot folders) and never sync; each device keeps its own. Mirrors
# lib/services/vault_backup.dart's moveBackupsToHiddenFolder. Moves only,
# nothing deleted.
hide_backups() {
  local lsf="$VAULT/$(localsync_folder)" dest="$VAULT/$HIDDEN_BACKUPS" d f name target n
  for lsf in "$lsf" "$VAULT/LocalSync"; do
    [[ -d "$lsf" ]] || continue
    for d in "$lsf"/*/; do
      [[ -d "$d" ]] || continue
      d="${d%/}"; name="$(basename "$d")"
      if [[ "$name" == "Conflict Backups" ]]; then
        mkdir -p "$dest/Conflict Backups"
        for f in "$d"/* "$d"/.[!.]*; do
          [[ -e "$f" ]] || continue
          name="$(basename "$f")"; target="$dest/Conflict Backups/$name"; n=2
          while [[ -e "$target" ]]; do
            if [[ "$name" == *.* && "$name" != .* ]]; then
              target="$dest/Conflict Backups/${name%.*} ($n).${name##*.}"
            else
              target="$dest/Conflict Backups/$name ($n)"
            fi
            n=$((n+1))
          done
          mv -n "$f" "$target"
        done
        rmdir "$d" 2>/dev/null || true
      elif [[ "$name" =~ ^(Vault\ )?Backup\ [0-9]{12}$ || "$name" == "Conflict Backups before "* ]]; then
        mkdir -p "$dest"
        target="$dest/$name"; n=2
        while [[ -e "$target" ]]; do target="$dest/$name ($n)"; n=$((n+1)); done
        mv -n "$d" "$target"
      fi
    done
  done
}
hide_backups

# ── Commit local desktop changes ──────────────────────────────────────────────
# 2026-10-22: card-loss guard. A Kanban board that lost 3 or more cards since the last sync is kept as it was in
# Conflict Backups first, so nothing is ever only in git history (real loss 21 Oct: 5 appointment cards vanished).
while IFS= read -r -d '' board; do
  if git cat-file -e "HEAD:$board" 2>/dev/null && grep -q '^kanban-plugin:' "$board" 2>/dev/null; then
    before=$(git show "HEAD:$board" 2>/dev/null | grep -c '^- \[' || true)
    after=$(grep -c '^- \[' "$board" || true)
    if (( before - after >= 3 )); then
      mkdir -p "$VAULT/$HIDDEN_BACKUPS/Conflict Backups"
      bk="$VAULT/$HIDDEN_BACKUPS/Conflict Backups/$(basename "${board%.md}") - before card loss - $(date '+%Y%m%d%H%M').md"
      git show "HEAD:$board" > "$bk" 2>/dev/null || true
      log "  WARNING: $board lost $((before - after)) cards ($before -> $after). Earlier copy kept: $bk"
    fi
  fi
done < <(find "Board Kanban" -name "*.md" -print0 2>/dev/null || true)
git add .
git rm -r -q --cached --ignore-unmatch -- "$HIDDEN_BACKUPS" >/dev/null
if git diff --cached --quiet; then
  log "No desktop changes to commit"
else
  # 2026-11-14: author time = newest save time of the changed files (a merge puts the earlier-saved side first)
  # (LocalSync/ files are written by this script, not saved by the user, so they don't count)
  newest_save=$(git diff --cached --name-only --diff-filter=AMR -z -- . ':(exclude)LocalSync/' | xargs -0 -r stat -c %Y -- 2>/dev/null | sort -n | tail -1)
  if [[ -n "$newest_save" ]]; then
    GIT_AUTHOR_DATE="@$newest_save" git commit -m "Desktop sync $(date '+%Y-%m-%d %H:%M:%S')"
  else
    git commit -m "Desktop sync $(date '+%Y-%m-%d %H:%M:%S')"
  fi
  log "Committed desktop changes"
fi

# ── Fetch bare repo ────────────────────────────────────────────────────────────
if ! git fetch origin 2>&1 | tee -a "$LOG"; then
  die "fetch failed — bare repo unreachable or SSH down"
fi
log "Fetched from bare repo"

# 2026-08-30: real bug, confirmed live - "fatal: ambiguous argument
# 'HEAD': unknown revision or path not in the working tree", every 5
# minutes for over an hour on a real first-time setup. The bare repo was
# still genuinely empty ("warning: You appear to have cloned an empty
# repository") when the bootstrap clone above ran - nothing pushed from
# the phone yet - so this local clone has zero commits, and the plain
# `git rev-parse HEAD` two lines below has always assumed at least one
# exists. Two real states to tell apart before touching HEAD at all:
if ! git rev-parse HEAD >/dev/null 2>&1; then
  if ! git rev-parse "origin/$BRANCH" >/dev/null 2>&1; then
    # Neither side has ever committed anything - genuinely nothing to
    # sync yet (the common case right after a fresh setup, before the
    # phone's own first push). Not an error.
    log "Nothing to sync yet - waiting for the phone to push its first commit"
    exit 0
  fi
  # Remote now has content but this local clone never got any (it was
  # cloned back when the bare repo was still empty) - adopt the remote's
  # history directly instead of trying to "merge" against a HEAD that
  # was never real.
  git reset --hard "origin/$BRANCH"
  log "Local clone had no commits yet - adopted origin/$BRANCH directly"
  exit 0
fi

export SYNCO_OTHER_LABEL=$(git log -1 --format=%s "origin/$BRANCH" 2>/dev/null || echo "other device")
export SYNCO_OTHER_TIME=$(git log -1 --format=%cd --date=format:"%Y-%m-%d %H:%M" "origin/$BRANCH" 2>/dev/null || echo "")

# ── Compare and sync ───────────────────────────────────────────────────────────
LOCAL=$(git rev-parse HEAD)
REMOTE=$(git rev-parse "origin/$BRANCH")
# 2026-09-25: real stall, live (the user's free-version test) - the desktop
# folder and the phone started separate histories (desktop cloned an empty
# repo while the phone's first push was failing). merge-base then fails,
# and with set -e the script used to exit silently right after "Fetched"
# on every run - the phone's file never arrived. No common base now means
# "merge both sides", nothing dropped.
BASE=$(git merge-base HEAD "origin/$BRANCH" 2>/dev/null || true)

# ── Safety copy before risky incoming changes ─────────────────────────────────
# 2026-09-28: user - "1 device should never override the other's data ...
# ensure safety is built in so this NEVER happens." Whatever the phone
# sends, the desktop keeps a full copy of the vault first when:
#   - a phone is LINKING (new phone, reinstalled apps, empty phone), or
#   - the incoming changes would delete 20+ files in one go.
# Copies go OUTSIDE the vault (same folder as the first-sync backup), so
# they never sync to the phone. Sync then carries on - nothing is blocked,
# nothing can be lost.
safety_reason=""
if git log --format=%s "HEAD..origin/$BRANCH" 2>/dev/null | grep -q -E "Vault contents before linking|linking existing vault"; then
  safety_reason="a phone is linking"
elif [[ -n "$BASE" ]]; then
  deleted=$(git diff --name-only --diff-filter=D "$BASE" "origin/$BRANCH" 2>/dev/null | wc -l)
  (( deleted >= 20 )) && safety_reason="the phone deletes $deleted files"
fi
if [[ -n "$safety_reason" ]]; then
  safety_dest="$BACKUP_ROOT/$(basename "$VAULT") before sync $(date '+%Y%m%d%H%M')"
  mkdir -p "$safety_dest" || die "Cannot create safety copy folder: $safety_dest - nothing synced"
  cp -a "$VAULT/." "$safety_dest/" || die "Safety copy failed - nothing synced: $VAULT -> $safety_dest"
  log "Safety copy ($safety_reason) -> $safety_dest"
fi
MERGE_EXTRA=()
if [[ -z "$BASE" ]]; then
  log "⚡ Desktop and phone started separately - joining both histories"
  MERGE_EXTRA=(--allow-unrelated-histories)
fi

push_with_retry() {
  if git push origin "$BRANCH"; then
    return 0
  fi
  log "  ⚠ Push rejected — re-fetching and retrying once..."
  git fetch origin
  REMOTE_NOW=$(git rev-parse "origin/$BRANCH")
  if git merge --ff-only "$REMOTE_NOW" 2>/dev/null; then
    git push origin "$BRANCH" || die "Push failed after retry"
  else
    die "Could not fast-forward after retry — manual intervention needed"
  fi
}

if [[ "$LOCAL" = "$REMOTE" ]]; then
  log "✓ Already in sync"

elif [[ "$LOCAL" = "$BASE" ]]; then
  git merge --ff-only "origin/$BRANCH"
  log "↓ Updated desktop from bare repo"
  repair_conflicts

elif [[ "$REMOTE" = "$BASE" ]]; then
  push_with_retry
  log "↑ Pushed desktop changes to bare repo"

else
  log "⚡ Diverged — merging..."
  if git merge --no-ff "${MERGE_EXTRA[@]}" -m "Merge desktop and phone $(date '+%Y-%m-%d %H:%M:%S')" "origin/$BRANCH"; then
    repair_conflicts
  else
    log "  Merge conflict — repairing (both sides kept)..."
    repair_conflicts
    if [[ -f ".git/MERGE_HEAD" ]]; then
      diagnose_stuck_merge
      die "$FAIL_REASON"
    fi
  fi
  push_with_retry
  log "✓ Merged and pushed"
fi

# 2026-10-21: owner - slow syncs should diagnose themselves. A healthy run
# takes about a second; over SLOW_AFTER seconds the log says where the time
# probably went (file count, biggest top-level folders) so the cause is in
# the log without anyone running du by hand.
SLOW_AFTER=60
if (( SECONDS - SYNC_STARTED > SLOW_AFTER )); then
  log "  ⚠ Slow sync: $((SECONDS - SYNC_STARTED))s, $(git ls-files | wc -l) tracked files"
  log "  ⚠ Biggest folders: $(du -s --exclude=.git ./*/ 2>/dev/null | sort -rn | head -3 | awk '{printf "%s (%d MB) ", $2, $1/1024}')"
fi
log "=== localsync_sync complete ==="
