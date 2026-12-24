# 0061 — A takedown that failed backs off

**Status:** accepted, 2026-12-21. Extends
[ADR 0024](0024-autoconnect-backs-off-it-does-not-give-up.md) to the
takedowns of [ADR 0026](0026-one-at-a-time-outranks-protection.md) and
[ADR 0015](0015-one-at-a-time-is-a-setting-not-a-rule.md).

## What happened

On 2026-12-21 the Mac woke at 09:14:59 and GlobalProtect was up again at
09:15:24. The AWS client still read as up, so *Only one connection at a time*
asked for it to be taken down. The Hammerspoon console logged this eleven times,
every ten seconds from 09:15:25 to 09:17:05:

```text
autoconnect: supersede aws failed: AWS VPN Client offers no Disconnect on a row called work
```

A connect that fails waits out a backoff. A takedown that failed recorded
nothing, so the planner asked for the same one on the next pass, and every ask
brought the AWS client's window up to look for the button.

## Decision

A `supersede` or `disconnect` that fails is recorded per connection
(`autoconnect.takedownFailed`) and waits out `autoconnect.cooldown`: one minute,
then two, four, eight and fifteen. While it waits, the planner passes over it
(`autoconnect.takedownHeld`).

- The record is forgotten as soon as the connection reads down, however it went
  down (`autoconnect.settleTakedowns`), on a wake or an unlock that counts as an
  arrival, and on the menu's way back after **Disconnect everything**. A read
  that failed (`unknown`) keeps it, because the tunnel behind it may still be up.
- A held takedown holds only its own connection. Another extra tunnel is still
  taken down on that pass.
- With *Only one connection at a time* on, a stand-in is not started while a
  tunnel ranked above it is up. The connect loop already held the connection it
  asks for to that rule, and its stand-in now follows it as well. Without it, a
  held takedown let the pass go on to start a third tunnel.
- It is kept apart from the connect attempts, so a failed takedown never delays
  a connect, and a connect never resets a takedown's backoff.
- Not persisted, like the other session-only memory.

## Consequences

- The morning above costs two asks instead of eleven: 09:15:25 and 09:16:25.
- Two tunnels can stay up together for up to fifteen minutes while a client
  refuses to close one. They stayed up together before as well, with the window
  brought up every ten seconds on top.
- A held takedown no longer ends the pass, so the steps after it run. With *Only
  one connection at a time* on, none of them starts a connection or a stand-in
  ranked below one that is up.
- That last rule also changes a case without any held takedown: a stand-in
  ranked below a tunnel that is up used to be started, and was superseded on the
  next pass.

## Not done

- **Finding out why the AWS client offered no Disconnect.** The console does not
  say what its window showed at the time. When it happens again, the window's
  buttons are the thing to read.
