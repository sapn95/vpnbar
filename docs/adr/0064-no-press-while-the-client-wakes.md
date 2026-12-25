# 0064 — No press while the client wakes

**Status:** accepted, 2026-12-25.

## What happened

On 2026-12-25 the Mac had no network from 21:47:19, and GlobalProtect went to
`Disconnected` at 21:47:29 while the screen was locked. The Mac woke at 21:49:32 and was
unlocked at 21:49:41. GlobalProtect's own log and the Hammerspoon console give
the order:

| Time | What |
| --- | --- |
| 21:49:32.2 | GlobalProtect: `handleWake: entering wake transition period` |
| 21:49:35.5 | GlobalProtect: `wake transition period ended` |
| 21:49:40.9 | GlobalProtect: screen unlocked, a second wake transition starts |
| 21:49:42.3 | vpnbar opens the panel |
| 21:49:44.0 | GlobalProtect: `wake transition period ended` |
| 21:49:46 | vpnbar: `the GlobalProtect panel stayed empty` |
| 21:49:49.6 | the quick retry of [ADR 0058](0058-a-press-that-met-nothing-is-retried-at-once.md) opens the panel |
| 21:49:50.5 | GlobalProtect: `Global click detected, closing popover` |
| 21:49:52 | vpnbar: `the GlobalProtect panel stayed empty` |
| 21:50:29 | vpnbar: the internet answers again |
| 21:50:58.9 | vpnbar opens the panel |
| 21:51:01.0 | GlobalProtect: `Global click detected, closing popover`; vpnbar: `stayed empty` |
| 21:51:08.8 | Connect is pressed; the console has no press of vpnbar's for it |
| 21:51:21.4 | GlobalProtect is connected |

The wake transition lasted 3.3 seconds after the wake and 3.1 seconds after the
unlock. The first press came 1.4 seconds after the unlock, inside it, and found
neither the button nor the menu for two seconds, with no click to close the
panel.

The two unlocks before this one went the same way. On 22 December the first
press came 2 seconds after the unlock, on 23 December in the same second. Both
failed with `stayed empty`, and the next pass connected. GlobalProtect's log
from those days has rotated away since; it had closed the panel 1.3 and 1.5
seconds after it opened.

That first press is whatever pass comes first once the screen is unlocked: the
timer's, every ten seconds, or the read two seconds after the unlock. Nothing
kept it out of the client's first seconds.

## Decision

Nothing is pressed in a client's interface for five seconds after a wake or an
unlock (`autoconnect.SETTLE_AFTER_ARRIVAL`, `autoconnect.settling`). Five on a
clock that counts whole seconds is at least four, which covers the 3.3 measured.

- A connection that is due waits those seconds out, and nothing ranked below it
  is asked in its place. A connection a command reaches is never held, and a
  client that is closed has nothing to wait for.
- The read after an unlock comes at six seconds instead of two, just past the
  hold.
- After an unlock on a Mac that stayed awake, the look at six seconds may press
  as well (`work.arrivalReads`). There the network never went anywhere, so the
  reason for the early looks to only report does not hold. After a wake they
  stay as they were.
- `the GlobalProtect panel stayed empty` now says what was read and what the
  client shows at that moment, for example `(read AXWindow with 3; now no
  window)`. No window means the panel was closed again, a window with nothing
  in it means it was not drawn yet.

## Consequences

- The first press after an unlock comes six seconds after it, instead of
  anywhere from zero to ten. On the three unlocks above, the press that failed
  cost the retry of ADR 0058, about ten seconds, and the tunnel was up 24 to
  25 seconds after the unlock on 22 and 23 December.
- Takedowns are not held. None has been seen to fail after an unlock.
- Not yet seen on a real unlock.

## Not done

- **Why the later presses read nothing.** On 25 December the panel was open for
  0.9 and 2.1 seconds before a click closed it, after the wake transition, and
  vpnbar found nothing in it either time. On a Mac in use the whole panel was
  readable 44 ms after it opened. The new message is there to show the next one.
- **The click itself.** A click outside the panel closes it, and right after an
  unlock somebody is usually clicking. The retry of ADR 0058 is the answer to
  that, as before.
