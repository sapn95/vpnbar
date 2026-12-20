# 0060 — The arrival press stays owed

**Status:** accepted, 2026-12-20. Extends
[ADR 0055](0055-an-arrival-press-that-found-nothing-is-not-spent.md) and
[ADR 0056](0056-a-session-that-ends-gets-a-press.md).

## What happened

The Mac had slept from the afternoon of 2026-12-19. This is the next morning:

| Time | Event |
| --- | --- |
| 10:13:28 | The lid opens. GlobalProtect retries its old session by itself. |
| 10:13:35 | The screen is unlocked. The arrival window of 20 seconds starts. |
| 10:13:39 | vpnbar presses. GlobalProtect offers no Connect while it retries. |
| 10:13:50 | The quick retry of ADR 0058 meets the same. |
| 10:14:32 | GlobalProtect gives up and logs out of the gateway. |

From then on the connection read `login`, and Connect was there to press.
Nothing pressed it, because he was typing and no exception applied:

- The arrival window had closed at 10:13:55.
- The press of ADR 0056 needs a connection that was up in the last five
  minutes. This one was last up the afternoon before.

At 10:17:02 the VPN was still down.

## Decision

The one press that a wake or an unlock allows stays owed for five minutes
(`autoconnect.arrivalOwed`, with the window of ADR 0056). It is over when a
press has reached the client, or when the connection has been up since the
arrival.

- It is kept the way a session end's press is: for that connection alone,
  behind the backoff, and not on a locked screen.
- A Connect clicked by hand that reached the client counts as the press.
- It is for GlobalProtect only. Its cookie usually logs it back in without a
  window. The AWS client's login opens the browser, and that stays held
  while somebody types.

## Consequences

- With the times above, the press is due at 10:14:50, after the 60 seconds of
  backoff that the press at 10:13:50 earned.
- When the cookie is gone too, GlobalProtect's login window can open up to five
  minutes after the unlock, while somebody types. It comes once per arrival.
- A start of Hammerspoon is not an arrival and owes no press, as before.
