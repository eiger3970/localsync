# Sync architecture
## The 3 places
| Place | What it is | Who writes to it |
|---|---|---|
| Phone folder | the vault on the iPhone (git working copy) | LocalSync app |
| Hub | bare git repo on the desktop computer | phone over SSH, desktop script |
| Desktop folder | the vault Obsidian opens (git working copy) | desktop script `localsync_sync.sh` |
The phone never touches the desktop folder directly. Every note travels phone <-> hub <-> desktop folder.
## The rule
Every action the person starts finishes the WHOLE round, in both hops, before it reports done.
Nothing the person sees may depend on the desktop's timer.
## Actions
| Action | Step 1 | Step 2 | Step 3 | Since |
|---|---|---|---|---|
| PUSH (swipe up) | phone -> hub | desktop script: hub -> desktop folder | - | 2026-11-11 |
| PULL (swipe down) | desktop script: desktop folder -> hub | hub -> phone | - | 2026-11-28 |
| Desktop sync (menu) | phone -> hub | desktop script (both ways) | hub -> phone | 2026-11-14 |
| App opens (automatic) | phone -> hub, then desktop script if notes were sent | desktop script: desktop folder -> hub | hub -> phone | 2026-11-28 |
| Desktop timer (every 5 min, cron) | desktop folder <-> hub | - | - | 2026-08-27 |
The timer is only a safety net for changes nobody asked to sync. It is never the path a person waits on.
## Failure rules
- Desktop does not answer within 30 s, or its script fails: PULL still pulls what the hub has, then says what happened and why (no success message, no sound): "Pulled the desktop's last scheduled sync (every 5min), not the notes on the desktop right now. Asked the desktop to send its latest notes first: no answer from the desktop within 30 s." (2026-12-04)
- PUSH: desktop no answer shows "desktop late" and the timer catches up.
- Messages give information, never instructions (2026-12-04 owner): the informed user decides.
## Limits outside LocalSync (for the knowledge base)
- Obsidian writes a note to disk about 2 s after the last keystroke. A PULL started within those 2 s gets the note as it was before the last few keystrokes.
- Push refused because the hub moved on (cannot fast-forward): pull first, then push again.
- A successful sync clears any old error message.
## Checklist for any new sync feature
1. Which places does it change?
2. Does the person's action complete both hops?
3. Is the mirror direction (PUSH vs PULL) the same?
4. What happens when the desktop is off?
