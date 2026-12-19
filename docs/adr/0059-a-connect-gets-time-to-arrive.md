# 0059 — A connect gets time to arrive

**Status:** accepted, 2026-12-19. Settles the first open point of
[ADR 0054](0054-what-a-review-of-the-whole-code-changed.md).

## What happened

On 2026-12-19 vpnbar pressed Connect in GlobalProtect at 11:56:43. The tunnel
was up at 11:57:01. In between, at 11:56:53, vpnbar pressed Connect in the AWS
client as the fallback. That client offered no Connect at the time. Had it
offered one, its login would have opened in the browser while GlobalProtect was
already connecting.

A probe cannot read `connecting`. It sees a connection that is down until the
tunnel carries its route, so every connect that takes longer than one refresh
looked like a failure.

Three connects on that day took 8, 9 and 18 seconds from the press to the
tunnel.

## Decision

After a press that reached its client (`autoconnect.reached`), the fallback
waits 30 seconds (`autoconnect.ARRIVAL`), counted from the end of the press.

- A press that failed is not marked. Its fallback is due as before.
- A client that was closed after the press is not waited for.
- A screen that locks after the press changes nothing. It stops the next press,
  not the tunnel that is on its way.

Thirty seconds is well above the slowest connect measured. It is below the
60-second backoff on purpose. At 60 seconds the preferred connection is due
again and is pressed first, so a longer wait would keep the fallback back for
two minutes.

## Consequences

- The fallback no longer starts on top of a connect that is about to arrive.
- When the preferred connection really is unavailable, the fallback starts 20
  seconds later than before.
