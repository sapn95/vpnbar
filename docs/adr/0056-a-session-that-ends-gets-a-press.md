# 0056 — A session that ends gets a press

**Status:** accepted, 2026-12-15.

## What happened

GlobalProtect's gateway ends a session after twelve hours. On the 15th it ended
at 10:26:45 ("User was logged out of Gateway") while he was at the keyboard.
The connection read `login`, and a connection in `login` is held while somebody
types, so that a login window does not open under their hands
([ADR 0029](0029-an-attempt-that-needs-a-person-waits-for-one.md)). Nothing
pressed Connect. vpnbar pressed at 10:35:23, after he had stopped typing for a
minute, and GlobalProtect was connected nine seconds later with its cookie. No
login window opened, the same as on the 14th.

The hold was written for a connection nobody is waiting for. A tunnel that was
carrying traffic a moment ago is the opposite.

## Decision

A connection read as `login` within five minutes of being read as connected
(`autoconnect.sessionEnded`) opens the same one-press window as a wake or an
unlock ([ADR 0023](0023-an-unlock-is-a-fresh-start.md)). The press comes on
the same pass. It spends the window like any arrival press, and one that finds
nothing to press hands it back ([ADR 0055](0055-an-arrival-press-that-found-nothing-is-not-spent.md)).

The record of when it was last up goes with the window it opens, so one drop
gets one press.

## Consequences

- A session that ends under somebody working reconnects on its own while
  GlobalProtect still has its cookie.
- When the cookie is gone too, GlobalProtect shows its login window once, while
  somebody types. That is the window they need, and it comes once per drop.
- After that one press, the hold of ADR 0029 applies as before.
- The press still needs GlobalProtect's menu-bar item. On the 15th the menu-bar
  manager had kept it off screen since 08:57, and restarting the manager did
  not bring it back. Until the item is there again, the press fails and waits
  for it.
