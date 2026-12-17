# 0057 — Connect without the menu-bar item

**Status:** accepted, 2026-12-17. Adds a second way into the panel to
[ADR 0048](0048-an-agent-that-stays-loaded.md), whose restart of the menu-bar
manager stays.

## What happened

On 2026-12-17 GlobalProtect lost its tunnel at 09:14:30, and its own retries
gave up at 09:14:46. It had no menu-bar item. From 09:23:30 to 09:36:40 every
press, from the planner and from the menu, answered `GlobalProtect has no
menu-bar item`.

Three things did not bring the item back within the time they were watched:

- restarting Bartender, at 09:23:30 and again by hand
- restarting the GlobalProtect agent, at 09:34:24
- quitting Bartender and leaving it off, for 15 seconds

`open -a GlobalProtect` on the running agent brought up the same panel, with
its Connect button. Pressing it at 09:42:02 had the tunnel up at 09:42:09.

## Decision

A press that finds no menu-bar item opens the running client instead and
presses the button in the panel that comes up.

Escape, addressed to the client, closes the panel, with the client in front and
from behind another application. It goes to whichever window of the client has
the keyboard, and right after a Connect that can be its login. So:

- After a press that worked, the panel stays up until the connection is where
  the press wanted it (`work.panelSettled`), for at most two minutes.
- After a press that found no button, it is closed at once.
- Nothing is sent when the client already had a window open, or has more than
  one.

`open` runs only when a process of that name exists (`backends.showCommand`).
Otherwise it would start a copy beside launchd, which ADR 0048 rules out. An
agent that exits between the check and the `open` can still come up as a copy.
The planner replaces that one once its connection is down.

Reading the state from the panel still needs the item. A read is not worth a
window coming forward.

## Consequences

- A missing item no longer stops a connect or a disconnect.
- The press takes the focus for a moment and gives it back, as the press
  through the item does.
- GlobalProtect's panel stays visible while it connects.
- The message about a missing item now says that vpnbar opens the window.

## Not done

- **Restarting the GlobalProtect agent when the item is missing.** It did not
  bring the item back on 2026-11-13 or on 2026-12-17, and it ends the session.
- **Dropping the menu-bar manager restart.** The item came back within ten
  seconds of one on 2026-12-14 and on 2026-12-16.
