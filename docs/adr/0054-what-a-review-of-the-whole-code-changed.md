# 0054 — What a review of the whole code changed

**Status:** accepted, 2026-12-13.

## What happened

After [ADR 0053](0053-a-check-that-fails-once-keeps-checking.md) the whole
repository was reviewed through sixteen lenses, and a second pass tried to
refute every finding against the code. The findings that held and have a clear
fix are fixed together here. Each one is small, and none needed a decision of
its own, except where this record says otherwise.

## Decision

**The cleanup dialog removes what it asked about, and nothing else.** It runs
`vpnbar clean --stranded --yes` as root. A plain `clean` also takes the private
aggregates off tunnels that are up and drops resolvers, and the dialog had
asked about neither. `--stranded` stops after the routes of tunnels that are
down.

**The command line reads a tunnel as down the way the Spoon does.** A `utun`
is live only when it is UP and RUNNING. One that `ifconfig` no longer lists is
down. Before, the menu could offer to clean up after a destroyed tunnel, the
command found nothing, and the menu logged the routes as removed. An
`ifconfig` that answers nothing is not taken to mean every tunnel is down. Each
route is checked again just before it is deleted, so a tunnel that came up
after the list, or during the confirmation, keeps its routes.

**Every edit leaves a file the next read accepts.** Removing a connection
clears the fallbacks that named it, renaming one follows it, and adding or
editing a fallback to a connection that is not there is refused. The edit form
replaces a profile in place. It used to remove and add it, which would now
have cleared every fallback that named it. Before, such
an edit was saved, and the next read refused the whole file.

**A file that was not read is not written.** When the config cannot be read,
is not JSON, or is refused, the menu now also refuses to save. The first Add or
Move used to write an empty or older config over the connections in it. A
`profiles` written as an object, which decoded to no connections, is refused
too, and so is a probe block that `parse.inCidr` cannot read.

**A protected row offers Connect when its state is unknown.** Protection points
at bringing a tunnel down. A state nobody could read is not up, and the row
used to be disabled.

**A row on its way up offers Disconnect.** That is what the README promised
("working, click to disconnect anyway"). A second Connect on a handshake that
hangs stopped nothing.

Smaller ones, each with a comment where it lives:

- The administrator prompt quotes the application name, so a `"` in the config
  cannot end the prompt and continue as AppleScript running as root.
- A failed `close` of the new config no longer goes on to the rename.
- A Connect from the menu is recorded as a click. The planner waits one
  cooldown before pressing Connect itself, on the state from before the click.
  A click is a fresh try and clears the failures before it, the way handing a
  client back does, so neither the fallback on the next pass nor a fifteen
  minute backoff follows it. It does not make the tunnel autoconnect's to take
  down again.
- A `vpnbar` command that is not found is looked up again after five minutes,
  not on every refresh: the lookup runs a login shell on the run loop.
- A helper or uplink task that is stopped for taking too long gets a new run
  number, so its late callback cannot act as the current run.
- The GlobalProtect panel is closed again even when what runs inside it raises.
- `vpnbar stop` says Hammerspoon did not answer instead of exiting silently.
- `vpnbar local remove` gives its lock back when the helper cannot be read.
- `aws-vpn-client.sh disconnect <row>` fails when it could not press the row
  and the row does not offer Connect either. `force` fails when the app would
  not close.

## Not changed

These held up under review and are left for a decision of their own:

- After one press of the preferred connection, the fallback is pressed on the
  next pass. A probe never reads `connecting`, so a connect that takes longer
  than one refresh looks like a failure. Changed since, in
  [ADR 0059](0059-a-connect-gets-time-to-arrive.md).
- A preferred connection held in `login` while somebody types also holds its
  fallback, because no attempt has been made yet.
- Commands run with `hs.execute` on Hammerspoon's run loop, and a slow one
  freezes the menu for as long as it takes.
- `vpnbar clean` without `--stranded` still drops a resolver after one
  unanswered query.
- `vpnbar local add` keeps one line per prefix, whatever the router.
- The cleanup dialog does not look at the lock screen and can be asked a
  second time after an hour.
