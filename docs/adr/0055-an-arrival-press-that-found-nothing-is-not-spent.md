# 0055 — An arrival press that found nothing is not spent

**Status:** accepted, 2026-12-14.

## What happened

GlobalProtect's gateway ends a session after twelve hours. On the 14th it
logged him out at 07:12 while he was away, so vpnbar read the
connection as `login`. A connection in `login` is held while somebody is
typing, so that a login window does not open under their hands. The one
exception is the window after a wake or an unlock
([ADR 0029](0029-an-attempt-that-needs-a-person-waits-for-one.md),
[ADR 0023](0023-an-unlock-is-a-fresh-start.md)): it allows one press.

He unlocked at 08:57:16. The press came at 08:57:20 and failed with
`GlobalProtect offers no "connect" right now`. The menu-bar manager had kept
GlobalProtect's item off screen after the wake, so there was nothing to press.
vpnbar restarted the manager at 08:59:10, and the item was back at 08:59:20.
By then the window had been spent on the press that failed. He was typing, so
nothing pressed Connect again, and the tunnel stayed down.

The press was all it needed. GlobalProtect still had its cookie, and once
Connect was pressed it logged in by itself and was connected seven seconds
later.

## Decision

A press made under the arrival exemption that fails gives the exemption back.
It found nothing to press, so it put no login window on screen, and the press
the arrival allows has not happened yet. Its failure stays on record, so the
backoff decides when it is tried again. Cleared, a press that kept failing
would open the client's panel on every pass of the ten-minute window after a
resume.

The failure is remembered, with the client it failed on. When that client's
menu-bar item comes back within ten minutes (`work.reopensArrival`), the
arrival window opens again, the backoff is cleared, and a read is queued to
use it. "Comes back" is the item going from missing to present between two
passes, watched on every pass. Waiting for the manager restart was not enough:
that comes only after a minute without the item, and an item that came back
sooner by itself never triggered it. A press that does reach the client, or a new wake or
unlock, clears the mark.

## Consequences

- After a wake, a client whose item is missing is pressed again once the item
  is back, instead of waiting for a minute of idle that does not come while
  somebody works.
- The press that follows the item's return does not wait for the backoff.
- A press that did reach the client still spends the window, so a client that
  really needs a person shows its login window once, as before.
- An item that comes back more than ten minutes after the failed press is not
  treated as the arrival. That case stays with the idle rule.
