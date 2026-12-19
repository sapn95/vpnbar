# 0058 — A press that met nothing is retried at once

**Status:** accepted, 2026-12-19. Amends the backoff of
[ADR 0024](0024-autoconnect-backs-off-it-does-not-give-up.md) and of
[ADR 0055](0055-an-arrival-press-that-found-nothing-is-not-spent.md) for one
press.

## What happened

After a restart on 2026-12-19 the machine was busy, with a load average above
700. GlobalProtect's own log and the Hammerspoon console give the order:

| Time | What |
| --- | --- |
| 11:55:26 | GlobalProtect shows its Connect button |
| 11:55:41 | vpnbar opens the panel |
| 11:55:44 | GlobalProtect logs `Global click detected, closing popover` |
| 11:55:49 | vpnbar logs `GlobalProtect offers no "connect" right now` |
| 11:55:52 | vpnbar tries the fallback, which offers no Connect either |
| 11:56:43 | the second press, after the 60-second backoff |
| 11:57:01 | the tunnel is up |

A click outside the panel closes it. The second press reached Connect 0.4
seconds after the panel opened. The first had not found it after three seconds,
when the click came.

## Decision

A GlobalProtect press that fails is due again on the next pass, about ten
seconds later (`autoconnect.missed`). Such a failure means that no button was
pressed, so the backoff has nothing to wait for.

- One quick retry, until the connection has been up or its history is
  forgotten. After that the backoff applies, so a panel that never offers the
  button is not opened every ten seconds.
- The two presses count as one attempt, so the wait after them is one minute.
- The fallback waits for the retry. If the retry is held because it would open a
  login window while somebody types, the fallback gets its turn as before.

## Consequences

- A panel closed by a click costs about ten seconds instead of a minute.
- A client that really offers no Connect has its panel opened once more per
  outage.

## Not done

- **The same for the AWS client.** Its failures include a connect that the
  client refused, and asking again at once would get the same refusal.
- **Opening the panel again inside the same press.** It would block
  Hammerspoon for longer on a machine that is already slow.
