# 0053 — A check that fails once keeps checking

**Status:** accepted, 2026-12-13.

## What happened

On 13.12.2026 GlobalProtect had dropped three times in two days, and each time
it stayed down until somebody pressed Connect in its own window:

- 12.12. at 00:58 the socket closed, and the tunnel came back at 08:40.
- 12.12. at 20:40 the socket closed again, and it came back at 22:15.
- 13.12. at 10:15 the gateway logged the user out, and the tunnel came back
  at 12:05.

The Hammerspoon console has no `autoconnect:` line for any of these drops. The
planner had nothing to do with it: it was never asked. `spoon.VpnBar.timer:running()`
answered `false`.

Hammerspoon stops a repeating timer for good the first time its callback raises
an error. That was measured on the same machine: a `hs.timer.doEvery` whose
callback calls `error()` reads `running() == false` a second later. The same
timer made with `hs.timer.new(interval, fn, true)` is still running. The third
argument is `continueOnError`, and it defaults to `false`.

The ten-second check was a `doEvery`. Some refresh before the console's oldest
line raised, the timer stopped, and from then on autoconnect ran only on a wake
or an unlock. Those schedule one-off reads of their own, so the menu kept
working and the icon kept updating whenever it was opened. Nothing looked
broken, and a drop while somebody sat at an unlocked Mac was never answered.

The error itself is lost. The console is a ring buffer, and by the time anybody
looked, it had scrolled out.

## Decision

The repeating timers are made with `continueOnError` set: the ten-second check
and the pulse that animates the icon. A refresh that raises stops where it
raised, and the next one runs ten seconds later. What it did before the error
stays done: an autoconnect attempt it had already recorded still holds its
cooldown.

Every timed refresh goes through `work.guarded`. It runs the body under
`xpcall` with a traceback and passes the error to a reporter instead of raising
it. The reporter writes `refresh failed:` with the traceback to the console,
under this Spoon's name. The next error that would have stopped the timer then
says where it happened.

`vpnbar doctor` asks Hammerspoon whether the timer is running, in the same call
that reads the icon's frame. A stopped timer is a failure, with `vpnbar restart`
as the fix. An answer without the word comes from a Spoon too old to report it,
and the doctor then says nothing about the timer.

The command line finds the running Spoon under `spoon.VpnBar` as well as
`_G.vpnbar`. The line it tells people to add to `init.lua` sets no global, so
asking for `_G.vpnbar` alone would have skipped this check, and every other one
that needs the Spoon, on exactly the setups the README describes.

## Consequences

- A refresh that raises no longer turns autoconnect off for the rest of the
  session. It costs that pass, and the cooldown of any attempt it recorded
  before the error.
- A refresh that raises every time is now an error on the console every ten
  seconds rather than a single one. That is noisier and easier to find. Wakes
  and unlocks run the same refresh, so they do not reconnect the tunnel in that
  case either.
- The pulse could stop the same way. A stopped pulse left `self.pulse` set, so
  the icon would never have been animated again in that session.
- The cause of the original error is still unknown. The traceback is there for
  the next one.
