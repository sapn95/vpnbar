# 0065 — The panel is the window that holds it

**Status:** accepted, 2026-12-27.

## What happened

GlobalProtect's session ran out at 04:38 on 2026-12-27, twelve hours after the
connect of the day before. Thirty minutes earlier, at 04:08:56, the gateway had
sent its warning (`allow-extend-session` is `no`), and the client showed it in a
window of its own: "Your GlobalProtect session will expire in 30 minutes. Please
save your work before your session expires." Nobody was at the Mac, and the
window stayed up.

| Time | What |
| --- | --- |
| 10:12:39.2 | Unlock. GlobalProtect: `handleWake: entering wake transition period` |
| 10:12:42.5 | GlobalProtect: `wake transition period ended` |
| 10:12:49.9 | vpnbar presses, the panel opens (`connect button status 32`) |
| 10:12:52 | vpnbar: `the GlobalProtect panel stayed empty (read AXWindow with 5; now AXWindow with 5, AXWindow with 10)` |
| 10:12:59.9 | Second press, same panel, same message |
| 10:13:09 | The AWS fallback is pressed and fails |
| 10:16:10 | Connect pressed by hand. Connected at 10:16:19 |

ADR 0064 did its part: the first press came after the wake transition. The press
still failed, because vpnbar read the first entry of `AXWindows`, and that was
the notice. A read-only probe the same morning measured both windows:

- The notice is an `AXWindow` with subrole `AXStandardWindow` and title
  `GlobalProtect`. It holds the warning text and the three title-bar buttons.
- The panel is an `AXWindow` with subrole `AXSystemDialog` and no title. It holds
  the options menu, the state, and Connect or Disconnect.

The notice was five children, the panel ten. vpnbar looked at the five for two
seconds, found neither a button nor a menu, and reported an empty panel beside
one that offered Connect.

The same mistake sat in the closing click. It was sent while the client had any
window at all. With the notice up, that count never reached zero, so a click
meant to close the panel could open it again after something else had closed it.

The warning comes before every session end. So any reconnect after a session end
could fail this way while the notice was still on screen.

## Decision

- A window is the panel because of what it holds: the options menu, or a control
  naming one of the verbs. Not its place in `AXWindows`, and not its subrole. The
  panel that `open` shows without a menu-bar item (ADR 0057) has never been
  measured. That rule lives in `vpnbar/gpui.lua`, a pure module like
  `vpnbar/awsui.lua`. Its specs use the windows as measured: the notice, the
  connected panel, the empty panel of ADR 0062, and the application entry of a
  locked screen. The panel offering Connect was put together from a screenshot
  and the failure line, and the spec says so.
- `withPanel` remembers the client's windows before the press and waits for one
  that was not there. Two reads of `AXWindows` give elements that compare equal,
  which was measured. The closing click goes out only while a window the press
  opened is still up. Without a menu-bar item, `open` brings back a panel that
  is already up instead of a new window, so that panel is taken as it is.
- `flatten` now also records each element's subrole, description and whether it
  answers a press. This is what `gpui` reads.
- When no panel turns up, the console names every window by its subrole, its
  title, and how much it holds: `AXStandardWindow "GlobalProtect" with 8`. Values
  stay out, because a portal's name is one.

## Consequences

- A notice, a login window, or anything else the client has open no longer stands
  between a press and the panel.
- The press after a session end that happened while nobody was there works without
  anyone closing the notice first.
- vpnbar leaves the notice where it is. It belongs to whoever reads it.

## Not done

- The notice is not closed. It is harmless now, and closing GlobalProtect's
  windows is not vpnbar's business.
- The session is not renewed ahead of time. The warning would be the moment to do
  it, but a renewal is the same ten-second drop as the reconnect after the end,
  and while somebody is there that reconnect already happens.
