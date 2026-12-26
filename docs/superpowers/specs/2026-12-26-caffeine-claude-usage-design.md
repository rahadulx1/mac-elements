# Caffeine and Claude usage

**Why:** leave long jobs running without the Mac sleeping, and see at a glance when a Claude limit is near.

**Caffeine** replaces Utilities' Keep awake with its own panel section, so it is one click even when Utilities is folded.
- One switch, the existing durations, and "Keep screen on" (off by default: the Mac stays awake, the screen may turn off).
- A cup shows in the menu bar while it is on. Off after a restart. Closing the lid still sleeps (needs admin rights; non-goal).

**Claude usage** is a new optional panel section, off by default.
- 5-hour and weekly bars, percent, time to reset, age of the reading, refresh button.
- Checked every 10 minutes in the background, paused while the displays sleep; catches up on wake when older than 10 minutes.
- The last reading is saved and shown instantly; the panel never waits. On failure it stays, with its age and a plain reason.
- Optional `30% · 44%` in the menu bar, with its own switch. Section and menu bar both off: no timer, no work.

**Approaches**
1. *Picked:* run `claude -p /usage` (safe mode, no session saved). Zero tokens, about 1.3 s, never touches the login.
   Trade-off: needs Claude Code installed; the wording may change, so an unreadable answer must fail clearly.
2. Read the login from the Keychain and call Anthropic: password prompts, undocumented endpoint, 429s.
3. Claude Code status line data: only updates while a session is active, and edits the user's Claude settings.

**Constraints:** CLAUDE.md performance rules; parsing goes in SystemStatsKit with tests.
