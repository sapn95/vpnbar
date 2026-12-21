# 0062 — The panel is read once it has something in it

**Status:** accepted, 2026-12-21.

## What happened

GlobalProtect logged out at 21:15:24 on 2026-12-21, while the screen was
locked. The screen was unlocked at 21:27:18.

| Time | Event |
| --- | --- |
| 21:27:21 | vpnbar presses and fails: `GlobalProtect offers no "connect" right now`. |
| 21:27:31 | The quick retry of ADR 0058 fails the same way. |
| 21:28:31 | After the backoff, the third press works. |
| 21:28:38 | The tunnel is up, 80 seconds after the unlock. |

GlobalProtect's own log has Connect on the panel from 21:15:24 on, so the first
two presses should have worked. Both failed within the same second. A panel
that has its menu but no Connect takes two seconds to fail, because vpnbar
opens the menu and looks for Connect in there. So vpnbar had found neither the
button nor the menu: the window was there, and nothing in it yet.

On the same evening, with the Mac in use, the whole panel was readable 44 ms
after it was opened.

vpnbar waited up to three seconds for the window and then read it once.

## Decision

A press looks at the panel until the button or the menu is there, for up to two
seconds. The menu alone counts on the second look, in case it is drawn before
the button.

A panel in which neither appears fails with its own message, `the GlobalProtect
panel stayed empty`, so that the console tells the two cases apart.

The click that closes the panel is only made while the client has a window. A
click elsewhere can close the panel during the wait, and the same click would
then open it again and leave it there.

## Consequences

- A panel that is slow to fill costs up to two seconds instead of a failed press
  and a minute of backoff.
- Hammerspoon does nothing else during those two seconds. The search in the menu
  has always taken as long.
- Not yet seen on a real unlock.
