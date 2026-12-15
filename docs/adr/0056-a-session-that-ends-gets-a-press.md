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
(`autoconnect.sessionEnded`) gets one press while somebody types, like the
press a wake or an unlock allows
([ADR 0023](0023-an-unlock-is-a-fresh-start.md)). The press is that
connection's own. With two connections that want a login, the one that just
dropped is pressed, and the other is held as before.

A fallback whose own session ended gets its press too, with or without
autoconnect: it was carrying traffic a moment ago.

The drop is noticed only on a pass that may act, so a menu read cannot use it
up. The press is kept until that connection is pressed, until it no longer
reads `login`, or until five minutes have passed. A press that finds nothing
to press keeps it, behind the backoff. When the client's menu-bar item comes
back within ten minutes, that connection gets its press again, and no other
connection does (`reopenSessionEnd`, the counterpart of
[ADR 0055](0055-an-arrival-press-that-found-nothing-is-not-spent.md)'s
arrival).

The record of when it was last up goes with the press it gives, so one drop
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
