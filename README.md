# vpnbar

**One button in the menu bar for every VPN on this Mac: what is up, one click
to change it, and add, rename, reorder or remove without leaving the menu.**

macOS already has a menu-bar item per VPN client, and that is the problem. Each
one shows its own state in its own idiom, disconnecting is two clicks into a
vendor panel, and the one that matters most on this machine does not appear in
the system's own VPN list at all — so no amount of `scutil` tells you whether it
is up. vpnbar puts the answer in one glyph and the action one click under it.

It is a [Hammerspoon](https://www.hammerspoon.org) Spoon. Hammerspoon is already
running here for the lock and sleep policy; this adds a menu, not a daemon.

The mark itself is drawn, not typed: a padlock, shut and filled with the keyhole
cut out of it when a tunnel is up, **open** when none is, and faint when it
could not be read. It is a template image, so macOS tints it to the bar it is
sitting on, and the state is carried by the shape and the fill rather than by a
colour that would be wrong in two of the three tints
([ADR 0011](docs/adr/0011-the-menu-bar-mark-is-a-template-image.md),
[ADR 0045](docs/adr/0045-the-mark-is-a-padlock.md)).

The mark also says when it is busy. The first read after login, the minute after a
wake, and a click that has to open an app's window and press a row in it all turn
the body into an outline with a dot that breathes, and it goes back to reporting
the state once the work is done. On a machine with an always-on tunnel that is the
difference between an icon that means something and one that reads `connected`
from login to shutdown
([ADR 0017](docs/adr/0017-the-mark-says-when-it-is-working.md)).
An unlock on a Mac that stayed awake does not count as a wake: the timer read the
tunnels while the screen was locked, so the mark keeps showing what it read
([ADR 0063](docs/adr/0063-an-unlock-without-a-sleep-keeps-the-mark.md)).

```text
●2                        ← two tunnels up: the mark, plus a count
├─ Switch to Gateway VPN  → be on the other one now, and stay there
├─ ────────────
├─ ●  Work VPN            → click to disconnect
├─ ○  Gateway VPN         → click to connect
├─ ◐  GlobalProtect       → working, click to disconnect anyway
├─ ⊘  Office VPN          → up, but carries nothing
├─ ────────────
├─ Disconnect everything  → all of them, the protected ones too
├─ Quit every VPN app     → closes the clients, one row per app
├─ ────────────
├─ Connections ▸
│    Add a connection ▸  scutil · GlobalProtect · AWS VPN · Shell
│    Import from scutil…
│    ────────────
│    Work VPN ▸  Rename… · Edit… · Move up · Move down
│                Hide · Protect from disconnecting · Remove…
│                Force disconnect, Quit <app>, Restart <app> — where they apply
│    ────────────
│    Settings ▸  Only one connection at a time · Use fallbacks
│    ────────────
│    Open the config file
│    Reload from disk
├─ Refresh now
├─ ────────────
└─ Quit vpnbar            → the icon goes, nothing is disconnected
```

## What CRUD means here

**The menu owns its own list of connections, not the system's.** Adding a
connection adds a row to `~/.config/vpnbar/profiles.json`; removing one removes
that row. Nothing is installed, nothing is uninstalled, and no macOS network
service is created or destroyed — see
[ADR 0005](docs/adr/0005-crud-is-over-the-menu-not-the-system.md) for why that
line is where it is. `Import from scutil…` reads what macOS already has and
offers to list it; it never writes back.

## The three ways in

| Backend | For | How it connects | How it reads the state |
| --- | --- | --- | --- |
| `scutil` | Anything in `scutil --nc list` | `scutil --nc start` / `stop` | `scutil --nc status` |
| `globalprotect` | The Palo Alto agent | Clicks its own menu-bar panel through the accessibility API | An interface probe, or the panel's own status line on demand |
| `awsvpn` | The AWS VPN Client | Sets its profile chooser and presses Connect, by keyboard | A command you give |
| `shell` | Everything else | Two commands you give | A third command you give, if you give one |

The AWS client has no `scutil` service and no command line, so it is driven
through its window and read from a cheap command that opens no window
([ADR 0009](docs/adr/0009-the-aws-vpn-client-is-driven-through-openvpns-management-interface.md)).
Version 6 of the client dropped OpenVPN and with it the management interface the
helper used to ask, so the state now comes from the client's own log, which,
unlike the interface it replaces, says *which* profile is up
([ADR 0027](docs/adr/0027-the-aws-client-stopped-having-a-management-interface.md)).

Its window is a web view, and the two directions through it are not the same
shape. A connection that is up has a block of its own with a Disconnect in it.
Starting one goes through a single chooser naming the profile and a single
Connect beside it, so connecting `work` means setting the chooser to `work`
first. All of it is keyboard: `AXPress` does nothing in this client, while the
control answers the key a person would press, and a key can be addressed to an
application that is in the background, so nothing is brought to the front and no
focus is taken ([ADR 0032](docs/adr/0032-the-aws-client-is-driven-by-keyboard.md)).

Two things about that window are measured rather than assumed. The entry the
chooser has focused reads its name with its selection state appended, so `work`
arrives as `work not selected`, which the walk counting steps along the list did
not recognise. A connect the client refuses leaves a notice on the window saying
why, and vpnbar reports that sentence and closes the notice instead of going
quiet
([ADR 0032](docs/adr/0032-the-aws-client-is-driven-by-keyboard.md)).

The `shell` backend is the reason this is not a list of three: a VPN vpnbar has
never heard of needs a config entry, not a patch.

### Why GlobalProtect is special

The GlobalProtect agent does not run its tunnel through the VPN service macOS
knows about. On this machine `scutil --nc status` reports that service as
`Disconnected` while the tunnel is up and carrying traffic, because the agent
uses its own system extension and drives it itself. There is no CLI, no
AppleScript dictionary and no URL scheme for connect or disconnect — the only
door in is the accessibility API, which is what
[ADR 0001](docs/adr/0001-globalprotect-is-not-a-scutil-vpn.md) records and what
this code uses. The consequence for the menu: **give a GlobalProtect connection
a probe**, or reading its state means opening its panel. When the probe says
the tunnel is down, the agent's own event log is read once more to tell *down*
from *down because the session ended*: the second reads as `needs your login`,
and the next connect will open a SAML window rather than a tunnel
([ADR 0029](docs/adr/0029-an-attempt-that-needs-a-person-waits-for-one.md)).

## Tunnels that must stay up

Not every VPN in the menu is one you are allowed to drop. A profile with
`"protected": true` offers no **Disconnect**, and can always be
connected — the protection points one way. Up, the row reports and is greyed
out; down, it offers a single click to bring it back.

That direction matters: a tunnel that must stay up is exactly the one worth
bringing back automatically, and exactly the one that should have a fallback
when it will not come. The refusal is enforced in the menu *and* in the backend
([ADR 0008](docs/adr/0008-an-always-on-vpn-is-protected-from-being-disconnected.md)).
A few things still take such a connection down on purpose, and
[the configuration page](docs/configuration.md#protected) lists them.

## Connecting on its own, and falling back

A connection set to **Connect automatically** is asked to come up whenever it
is down — at most one per refresh, and normally no more than once a minute. After one
try it moves to its **fallback**, if that one is not already up or on its way
up. It never stops. The gap between attempts doubles instead, from one minute up to
fifteen, and stays there for as long as it takes
([ADR 0024](docs/adr/0024-autoconnect-backs-off-it-does-not-give-up.md)). An
always-on VPN that is down while the thing meant to bring it up has decided not
to is the state this is here to remove. One thing does stop it asking, and that
is a client nobody has open: *Quitting and restarting the clients*, below.

A press that reached its client has thirty seconds to bring the tunnel up before
the fallback is tried
([ADR 0059](docs/adr/0059-a-connect-gets-time-to-arrive.md)).

A GlobalProtect press that found no button is tried again on the next pass, once
until the connection has been up. A click anywhere closes the panel, and that
says nothing about the VPN
([ADR 0058](docs/adr/0058-a-press-that-met-nothing-is-retried-at-once.md)).

A connection that has been **connecting** for two minutes is planned from as
though it were down. Until then it is left alone, because asking again presses
Connect on top of a handshake. After that it is a handshake nobody is waiting
for, and with *Only one connection at a time* on it was also holding the
stand-in down, since a connection on its way up outranks one that is down. What
the row says does not change: the agent reports connecting, so the menu says
connecting ([ADR 0036](docs/adr/0036-a-connect-that-never-arrives.md)).

While nobody is at the machine, the planner takes nothing down and presses no
window. The screen being locked counts, and so does five minutes without a
keystroke. A connection a command can reach is still connected, because that is
the case autoconnect exists for; a GlobalProtect panel and the AWS client's
window are not drawn without a person, so a press into one is an attempt that
was certain to fail. Measured over one locked evening: twenty presses, twenty
answers of `GlobalProtect offers no "connect" right now`
([ADR 0042](docs/adr/0042-nothing-happens-while-nobody-is-there.md)).

A connection that **needs your login** is the one exception. Its session has
ended, so a retry opens a login window and nothing else, and a login window
needs a person: it is held while the screen is locked, and otherwise until a
minute has passed without a keystroke, except right after a wake or an unlock,
when one is let through at once. A connection that is merely down reconnects
silently and is held only while nobody is at the machine, and then only if
reaching it means pressing a window
([ADR 0029](docs/adr/0029-an-attempt-that-needs-a-person-waits-for-one.md)).

For GlobalProtect that one press stays open for five minutes after the wake or
the unlock, until it has reached the client. After a long sleep the agent first
retries its old session, offers no Connect while it does, and can take a minute
to say that it needs a login
([ADR 0060](docs/adr/0060-the-arrival-press-stays-owed.md)).

Nothing is pressed in a client's window or panel for the first five seconds
after a wake or an unlock. GlobalProtect spends about three of them in what its
log calls a wake transition, and a panel opened then has nothing in it to press
([ADR 0064](docs/adr/0064-no-press-while-the-client-wakes.md)).

Which of GlobalProtect's windows is its panel is read from what is in it, not
from where it sits in the list. Thirty minutes before a session ends the client
puts up a notice that stays until somebody closes it, and a press that took the
first window read the notice instead of the panel beside it
([ADR 0065](docs/adr/0065-the-panel-is-the-window-that-holds-it.md)).

Anything that makes the old failures meaningless puts it back on the fast path:
the connection comes up, the Mac wakes, somebody unlocks it, or you toggle the
setting. An unlock counts because a machine that has been sitting locked has had
no reason to notice that the network in front of it changed, and because
somebody is now there to finish a login if one is needed
([ADR 0023](docs/adr/0023-an-unlock-is-a-fresh-start.md)).

And when the wanted one does come up, the stand-in is taken back down. Two
tunnels to the same place is not twice the connectivity, it is one routing
table with an argument in it. Only what autoconnect itself started, though —
a tunnel opened by hand is nobody's to close but yours.

The pairing this was built for: the always-on corporate VPN is `protected` and
set to connect automatically, with the AWS client as its `fallback`. AWS then
only ever comes up when the first one would not.

All of that is one pure function returning at most one action, so the policy is
a few dozen fast tests rather than an afternoon of waiting
([ADR 0013](docs/adr/0013-autoconnect-is-a-plan-not-a-timer.md)).

## Only one at a time

**Connections → Settings** has two switches. *Only one connection at a time*
stops autoconnect starting a second tunnel while one is up, and takes down
every tunnel but the one ranked highest. *Use fallbacks* turns the fallback
step off, so the loop keeps asking for the connection you actually chose.

*Only one connection at a time* means it. The connection ranked highest stays
up and every other tunnel is taken down, whoever opened it and whether or not it
is `protected`. Rank is the order in the menu, so **Move up** and **Move down**
decide which one survives, and both rows now say so
([ADR 0026](docs/adr/0026-one-at-a-time-outranks-protection.md)).

Protection is narrowed rather than removed. The closing is asked for under its
own verb that no menu item can produce, so **Disconnect** and **Force
disconnect** go on refusing a protected connection exactly as before.
**Disconnect everything** takes protected connections down as well, which is a
decision of its own
([ADR 0041](docs/adr/0041-everything-means-everything.md)). Switched off, the
older and narrower rule stands: only the stand-in
autoconnect started for this very connection
([ADR 0015](docs/adr/0015-one-at-a-time-is-a-setting-not-a-rule.md)).

A takedown that fails is asked again after one minute, then two, four, eight and
fifteen, and not on every pass. A client that offers no Disconnect offers none
ten seconds later either, and every ask brings its window up. Once the tunnel is
down, however it went, it starts again from nothing
([ADR 0061](docs/adr/0061-a-takedown-that-failed-backs-off.md)).

## Switch to the other one

The first row of the menu is **Switch to** followed by the other connection's
name, or a submenu when there are several. It is for the afternoon the
connection you chose is crawling: it connects the other one now and makes it
the one that stays up, so *Only one connection at a time* takes the slow one
down once the new one is connected, instead of the new one. The order in the menu is not touched; the preference lasts until
vpnbar restarts, and the row then reads **Switch back to …**. A plain Connect
does not do this, because the planner would take the second tunnel straight
down again ([ADR 0030](docs/adr/0030-a-switch-is-a-preference-not-an-order.md)).
For ten minutes after the click the connection you switched to is pressed
for: asked every thirty seconds while it is down or wants a login, login window
or not, because that window is the thing you asked for, and nothing else is
started meanwhile. Once it is up, everything else that is up goes down, whether
or not *Only one connection at a time* is on. After ten minutes it is an
ordinary preference again, and vpnbar says so once. A switch to a connection
whose probe names an address to reach is over only once that address goes
through it ([The probe](#the-probe)). A switch, like a Connect from the menu,
first starts the client the connection goes through when it is not running
([ADR 0051](docs/adr/0051-a-switch-starts-its-client.md)).

## Force disconnect

Offered **only** where there is genuinely something stronger to run — a `shell`
profile whose config gives it a `commands.force`. Never for `scutil` or
GlobalProtect, where it would run the identical command under a stronger name
([ADR 0012](docs/adr/0012-force-is-only-offered-where-one-exists.md)).

The AWS helper's version is the shape to copy: ask through the management
interface, wait, and only then quit the client — the tunnel goes with it.

## Disconnect everything

One row, above **Connections**, once anything is up: it closes every connection
that is up or on its way up, **protected ones included**, taking the harder path
wherever a config gives one. The confirmation names them and says which are
protected. It is for the ordinary moment you need the local network, a printer,
a NAS, the router's own page, none of which answer through a tunnel.

Autoconnect then stands down: nothing is started and nothing is taken down
until you choose **VPNs are off. Turn them back on**, which is the first row of
the menu for as long as that is true. A **Switch to** ends the pause as well,
and so does a restart of vpnbar
([ADR 0041](docs/adr/0041-everything-means-everything.md), which replaces
[ADR 0020](docs/adr/0020-disconnect-everything-leaves-the-protected-ones-alone.md)).
A connection's own **Disconnect** row still refuses a protected connection.

## Quitting and restarting the clients

Any connection whose config names an `app` offers **Quit `<app>`** and **Restart
`<app>`** in its submenu, and one row above **Connections** closes all of them:
**Quit every VPN app**. One entry per application, so two connections through the
same client are one thing to quit
([ADR 0028](docs/adr/0028-quit-and-restart-are-per-application.md)).

Below those sits **Restart the service behind `<app>`**, for the fault neither
of them touches: the agent asks for a connection and its own service never
hears it. Measured twice on this machine, with the agent logging the click and
the service logging nothing at all. `launchctl kickstart -k` is the repair.
GlobalProtect's service is registered in your own `gui` domain, despite running
as root, so it needs nothing; the AWS one is a `LaunchDaemon`, so it asks for an
administrator ([ADR 0039](docs/adr/0039-putting-a-service-back-on-its-feet.md)).

For a client launchd keeps alive, it unloads the service and loads it back:
`launchctl bootout` and `bootstrap` in the person's own GUI domain, no root
needed. A kill is a race against `KeepAlive` that launchd wins within seconds,
which is what a Quit that appears to do nothing really is
([ADR 0033](docs/adr/0033-stopping-an-agent-that-launchd-restarts.md)).
Everything else is quit with a signal and opened again.

`bootout` returns before the agent is gone, so vpnbar asks `launchctl print`
until launchd has removed the service, for at most twenty-five seconds, and loads
the plist only then. A restart has worked when launchd says the service runs.
On 2026-11-13 the load came one second after the unload, hit a service that was
still being taken down and loaded nothing, and a `pgrep` that matched the old
agent on its way out called that a success
([ADR 0048](docs/adr/0048-an-agent-that-stays-loaded.md)).

Three things follow from the same evening:

- vpnbar never runs `open -a` on a client that is a launchd agent. `open`
  starts a copy beside launchd that nothing keeps alive. The agent is loaded
  in its place.
- On every refresh the planner asks launchd whether it still has the agent of
  each connection it would bring up. If not, it loads it, on a backoff of its
  own. A client you quit from the menu stays quit, also across a reload of
  Hammerspoon. A copy running beside launchd is only replaced once its
  connection is down, and only when launchd can load the agent.
- GlobalProtect is pressed through its menu-bar item. When the agent has run
  for a minute without one and Bartender is running, vpnbar quits Bartender
  and opens it again, once per occurrence and at most once in ten minutes.
  Without a menu-bar manager it knows, vpnbar only tells you the item is
  missing. Neither happens while nobody is at the machine. Connecting does not
  wait for the item: while it is missing, vpnbar opens GlobalProtect's window
  and presses Connect there.

Closing either of these clients ends its session. For the AWS client that was
always clear, since it is the tunnel's own parent. For GlobalProtect it took a
measurement: the agent logs out of the gateway on its way out, and the tunnel is
down two seconds later, whatever the root service behind it is still doing.

So on a **protected** connection the quit is gone and the restart stays, for
both clients. The difference is where the action leaves things: a quit ends with
the connection down and nothing planning to bring it back, a restart ends with
the client running. Protection is protection from being left disconnected, and
the confirmation says what the repair costs before anything closes
([ADR 0034](docs/adr/0034-a-protected-connection-keeps-its-repair.md)).

Quitting is a decision, so autoconnect stops asking. Every connection through
that client is left alone from then on, and the client coming back does not
change that: GlobalProtect's launch agent reopens it within seconds, and a rule
that went by what was running would have reconnected the tunnel you had just
closed. The rows say so for as long as it lasts, and **Resume autoconnect for
`<app>`** hands them back. So does connecting one of them, switching to one,
restarting the client, or the connection coming up on its own. Restarting vpnbar
forgets it ([ADR 0031](docs/adr/0031-autoconnect-does-not-undo-a-quit.md)).

A client that is merely closed is held for a smaller reason: there is nothing to
click in, so the attempt fails and spends its backoff, and a client closed for a
quarter of an hour would be a connection that waits a quarter of an hour after it
comes back. Its fallback gets the turn instead, as long as that one's client is
open. This is also the only way a quit made outside this menu is noticed, which
for the AWS client is the only quit there is.

## When a tunnel dies badly

A VPN that is disconnected takes its routes with it. One that dies without
getting that far leaves them pointing at an interface that is down, and every
address it had claimed then goes nowhere: the machine looks connected and
reaches none of it.

vpnbar notices this by itself. When routes point at a tunnel that is down, and
have for a minute, one dialog says how many there are and what removing
them means, and accepting asks macOS for the password once. Nothing is installed
to make that possible: no helper, no `sudoers` entry, no daemon
([ADR 0035](docs/adr/0035-a-dead-tunnels-routes-are-swept-up.md)). Restarting
the client was the first design and was measured not to work, because a client
that has lost track of its tunnel cannot tear it down.

`vpnbar clean` is the same thing from the command line, and it takes the
resolvers with it. A VPN writes its own while it is up, and they answer through
its tunnel and nowhere else; when the tunnel dies without the client tidying up,
every internal name fails and every lookup that reaches them waits for a
timeout, while public names still work. A service whose resolvers answer nothing
has both its `State:` and `Setup:` keys removed. Answering is tested with a real
query rather than an open port, and a service has to be one of the named VPN
services *and* not a UUID to be a candidate at all, because "not a UUID" says
only that something installed itself
([ADR 0040](docs/adr/0040-resolvers-a-dead-tunnel-left-behind.md)). A route qualifies
only if its interface is a `utun` that is not UP, because an address outlives
the tunnel it belonged to and the flag is the part that does not lie. It prints
what it found, asks before deleting, and `--dry-run` prints the `route` commands
without running any.

`vpnbar doctor` reports the same routes, and one more thing that is easy to miss
and impossible to work around: a network extension that is `activated` but not
enabled. A VPN whose extension is waiting for approval cannot be rebuilt from
userland once its connection to its own service drops, so its routes stay
pointed at a dead tunnel until the machine reboots. Approving it is one click in
System Settings, and nobody finds it by guessing
([ADR 0033](docs/adr/0033-stopping-an-agent-that-launchd-restarts.md)).

## When a tunnel that is up takes the local network with it

The other way a route table stops working, and the harder one to see. A client
can ask for the whole of the private address space, and some do:

```text
10                 198.51.100.1  UGSc    utun6
172.16/12          198.51.100.1  UGSc    utun6
192.168.0/16       198.51.100.1  UGSc    utun6
```

Nothing there looks wrong. The default route is still the LAN's, DNS answers,
public names resolve, and the machine's own subnet works because macOS keeps the
interface's `/24` and a `/24` beats a `/8`. What is gone is everything else
private: a printer, a Pi at home, a host one subnet over, for as long as the VPN
is up, with no error anywhere saying so.

`vpnbar clean` takes those three back, and `vpnbar doctor` reports them. A route
counts only when its destination is one of the three aggregates, written out in
both the spelling `netstat` uses and the one a person would, and its interface is
a `utun` that **is** UP. The tunnel keeps every route of its own that is more
specific than an aggregate, so what it was configured to carry it still carries
([ADR 0043](docs/adr/0043-the-private-space-belongs-to-the-network-you-are-on.md)).

A tunnel that carries a connection's `reach` and holds an address in that
probe's range keeps its aggregates. Those are the routes that address leaves by, and GlobalProtect installs its routes only
once, so deleting them would leave it connected and carrying nothing
([ADR 0049](docs/adr/0049-a-tunnel-you-named-keeps-its-routes.md)).

A network at home that such a tunnel covers, say a second VLAN behind the same
router, can be kept out of it:

```bash
vpnbar local add 192.168.0.0/24   # tied to the router you are on now
vpnbar local                      # where each one goes right now
```

While the machine is on that network and a tunnel holds the prefix, vpnbar adds
a narrower route through the router. On any other network it takes the route
away again. The router is recognised by its MAC address, not only by its IP.
Adding a route needs root, so the first `add` installs a root-owned helper and
one sudoers line that lets you run exactly that helper without a password; that
is the one time it asks. `vpnbar local uninstall` removes both
([ADR 0050](docs/adr/0050-a-network-at-home-stays-at-home.md)).

`10.0.0.0/8` is in that list on purpose, and it has a price: an internal prefix
inside it that the tunnel does not also cover with a narrower route goes with the
aggregate. The alternative was a rule that fixed two thirds of the fault and left
the third where the local network usually is.

The resolvers are the exception, because the first real run showed what happens
without one. The aggregate came off and the path to every resolver inside it went
with it, so `dig` timed out on every name while `curl` still returned 200 from a
cached answer. So `clean` asks the kernel where each configured resolver is going
before it deletes anything, and pins the ones reaching their tunnel through a
condemned aggregate to that tunnel's gateway with a host route. A host route is
more specific than the aggregate, so there is no moment in which no name
resolves. A resolver on the LAN keeps out of it by being on a physical
interface, one the tunnel already covers narrowly keeps out by reporting that
prefix, and one behind a second tunnel is pinned to *that* tunnel's gateway. The
mask is part of that comparison, because a tunnel carrying both `10/8` and a
`10.0.0.0/24` answers with the same network address for either. The gateway is
not: a tunnel that installs its aggregate as an interface route has none, and
requiring one skipped those resolvers in silence. Their host route goes in with
`-interface` instead.
A pin that the `route` command refuses stops the whole thing: nothing is
deleted, because that resolver's only route is the aggregate. Afterwards each
pinned resolver is asked a real question of its own, because a host route that
exists and a resolver that answers are two different claims, and one neighbour
answering would hide the one that went silent.

## Is there an internet at all

`vpnbar doctor` asks that before it asks anything about a tunnel, in three
steps, and reports the first that fails: whether there is a default route at
all, whether a name resolves, and whether anything exists behind the first
hop. The third is the one the machine cannot work out for itself, and it is the
one that matters: a hotspot whose phone has switched its own mobile data off
leaves a joined Wi-Fi, an installed default route and a gateway that answers
every packet, with nothing behind it. From inside, that is indistinguishable
from working, and the evening goes on the VPN instead
([ADR 0044](docs/adr/0044-the-doctor-asks-whether-there-is-an-internet.md)).

A captive portal gets a line of its own rather than being reported as offline,
because it answers, and answers a page that is not titled `Success`. The title
rather than the word: a sign-in form can promise to say "Success" once you are
through, and a portal read as reachable is the one answer this must never give.

So does a name that will not resolve, which is a fourth answer and not a kind of
offline. The lookup is asked on its own, before the page is requested: left
inside the fetch it is indistinguishable from the thing it has to be told apart
from, because a dead resolver spends the whole timeout in the lookup and the
fetch then reports a timeout. A machine whose resolvers are gone has the uplink
perfectly fine, and vpnbar finds two ways into that state on its own, so the
report points at those two lines rather than at the phone.

The first hop is pinged afterwards and only where it adds something: when
nothing answers at all, it tells a hotspot with no data of its own from a Wi-Fi
that joined and was handed nothing. It is never a prerequisite, because plenty
of gateways drop ICMP.

The question
goes to the endpoint macOS itself polls whenever a network changes, so it names
nobody the machine was not already talking to, and each step gets three
seconds.

When nothing resolves, the network's own resolvers are asked directly. A router
with no uplink usually stops resolving as well, so when the Wi-Fi's own resolver
answers nothing either, the doctor reports the network as offline.

The menu asks the same question with `vpnbar uplink`, but only while a tunnel is
wanted and none is up, and at most every thirty seconds. Its answer goes in a
row above the connections, such as "No internet on this network". A
notification comes once per outage. The tunnels come back on their own once the
network does, and no client needs a reset
([ADR 0052](docs/adr/0052-the-menu-says-when-there-is-no-internet.md)).

## The probe

A probe says "this VPN, and only this VPN, hands out an address in this range":

```json
"probe": { "cidr": "10.0.0.0/8", "interface": "utun" }
```

With one, the state comes from `ifconfig` — no panel, no shell per connection,
nothing on screen — which is why a probe wins over whatever the backend would
have said. The interface must be up and running, not just present: a VPN agent
that loses its tunnel can leave the address behind on a dead interface, and
matching the address alone turns that into a menu reporting a VPN that is not
there ([ADR 0022](docs/adr/0022-a-probe-reads-the-interface-not-just-the-address.md)). Without one, a `scutil` or `shell` connection still answers cheaply
enough, and a `globalprotect` connection reads `unknown` until you click
**Refresh now**. That asymmetry is deliberate, and
[ADR 0003](docs/adr/0003-a-probe-beats-asking-the-app.md) says why.

A probe on its own says that a tunnel exists. Give it one address behind the
tunnel as well, and vpnbar checks on every refresh that a packet to that address
leaves through the tunnel's own interface:

```json
"probe": { "cidr": "10.0.0.0/8", "interface": "utun", "reach": "10.0.0.10" }
```

Pick an address that only the tunnel's wide routes cover, such as a server you
use there. Not one of its resolvers: those get host routes of their own, and
they stay even when the wide routes are missing. Up without the route, the row
reads `⊘` and *up, but carries nothing*, the mark keeps its filled body and
opens its shackle, and a notification names the interface the address leaves
by instead.

On 10.11.2026 the cause was a tunnel that came up while another one held the
same routes. GlobalProtect installs its routes once, as the tunnel comes up, and
skips every one already routed elsewhere, so when the other tunnel went it was
left with nothing. vpnbar then renews it: it takes the tunnel down once and brings it
straight back, which costs a login, usually one the client finishes by itself.
It does that only for a connection marked to connect on its own or one you
switched to, only with every other tunnel down, only when nothing but the
default route covers the address, only while somebody is at the machine, and at
most once an hour unless the tunnel carries again in between
([ADR 0047](docs/adr/0047-a-tunnel-that-carries-nothing.md)).

## Install

```bash
brew tap sapn95/vpnbar https://github.com/sapn95/vpnbar.git
brew install --HEAD sapn95/vpnbar/vpnbar
vpnbar link
```

To update, ask Homebrew for the newest commit and then load it:

```bash
brew upgrade --fetch-HEAD sapn95/vpnbar/vpnbar
vpnbar restart
```

The formula has no released version, only `HEAD`, and a plain `brew upgrade`
never finds a HEAD formula outdated. Before `brew uninstall`, run
`vpnbar local uninstall` if you ever used `vpnbar local`: its root helper and
sudoers line live outside Homebrew's prefix, and the uninstall leaves them
([ADR 0050](docs/adr/0050-a-network-at-home-stays-at-home.md)).

The tap is the repository itself, so there is one place to change and no second
repository to keep in step. `vpnbar link` is a separate step because a formula
must not write into a home directory
([ADR 0014](docs/adr/0014-homebrew-installs-it-and-vpnbar-link-puts-it-in-place.md)).
From a checkout instead:

```bash
git clone git@github.com:sapn95/vpnbar.git ~/git/vpnbar
~/git/vpnbar/scripts/install.sh
```

Then in `~/.hammerspoon/init.lua`:

```lua
hs.loadSpoon("VpnBar"):start()
```

Then there is something to start:

```bash
vpnbar start      # start it inside a running Hammerspoon
vpnbar stop       # the same as Quit in the menu
vpnbar restart    # after an upgrade: loads the installed code, not the cached one
vpnbar app        # an icon in Launchpad and Spotlight that runs start
vpnbar doctor     # what is wrong, including the route table and the extensions
vpnbar clean      # remove the routes a dead tunnel left behind
vpnbar local      # networks at home that stay out of every tunnel
vpnbar uplink     # one word: is there an internet behind this network
```

**Quit** in the menu stops the Spoon and leaves Hammerspoon running, which is
the point of it. Until these existed the only way back was reloading
Hammerspoon and every other config with it, so the menu had a documented way out
and no way in ([ADR 0025](docs/adr/0025-there-is-a-way-in-not-only-a-way-out.md)).

The installer symlinks rather than copies, so `git pull` is the whole update.
A **copy** where that link belongs is the quiet failure: everything keeps
working and nothing updates, so an upgrade refreshes code that nothing is
loading. `vpnbar doctor` tells the two apart and `vpnbar link` replaces a copy
with a link.
Hammerspoon needs Accessibility permission for the `globalprotect` backend; it
already has it here for other reasons, and without it the other two backends
still work.

**If the icon does not appear, run `vpnbar doctor` before anything else.** It
checks Hammerspoon, the link and the line in `init.lua`, and then asks two
parties where the icon actually is: Hammerspoon, for the item's frame, and
Bartender, when it is running, for what it is doing with the item. Older
managers park a hidden item at a large negative x; Bartender 7 gives it no
window at all, which reads as a frame of height 0, so Bartender's own answer
is the one that counts.

Bartender 7 can keep an item in its hidden section while its settings list it
nowhere, and its scripting does not move it out. A hidden icon is fixed in
Bartender's settings, under Menu Bar Layout, by dragging the Hammerspoon item
into the shown section. The doctor names the item:

```text
plist:status:org.hammerspoon.Hammerspoon::vpnbar
```

A **name** rather than an ordinal, because the status item is created with an
autosave name — which is the whole reason a manager's decision about it
sticks instead of landing on whichever Hammerspoon item happened to be first
([ADR 0016](docs/adr/0016-the-menu-bar-item-has-a-name.md)).

Start with an empty menu and `Import from scutil…`, or write
`~/.config/vpnbar/profiles.json` by hand — the format is in
[docs/configuration.md](docs/configuration.md).

| | |
| --- | --- |
| [docs/configuration.md](docs/configuration.md) | Every field in the config file |
| [docs/architecture.md](docs/architecture.md) | The modules, one refresh, one click, and the accessibility path |
| [docs/adr/](docs/adr/) | Why it is like this, and what was rejected |

## Development

```bash
make check      # what CI runs: format, lint, tests, coverage floor
make format     # rewrites rather than checks; never run in CI
```

Lua 5.4, because that is what Hammerspoon embeds:

```bash
brew install lua@5.4 stylua luarocks
luarocks --lua-version=5.4 install --local busted
luarocks --lua-version=5.4 install --local luacheck
luarocks --lua-version=5.4 install --local luacov
```

The coverage floor is 90% and lives in `scripts/coverage-floor.lua`. It counts
`VpnBar.spoon/vpnbar/` only: everything that decides anything is there and is
tested with no Hammerspoon in the room, while `init.lua` is the adapter and is
kept thin instead of covered —
[ADR 0002](docs/adr/0002-a-pure-core-and-a-thin-shell.md).

## What has been proved, and what has not

Honest state of play, because a menu that lies about a tunnel is worse than no
menu:

- **Proved on this machine.** GlobalProtect's tunnel is not the `scutil`
  service; the agent's menu-bar panel is a native accessibility tree, not a web
  view; its panel exposes an options popup and a status line; `scutil --nc
  list` and `--nc status` parse as the tests assume; an interface probe
  identifies a live tunnel. The Spoon itself loads in Hammerspoon, reads a
  config, polls both backends, renders its glyph in the menu bar and stops
  again without leaving anything behind.
- **Proved for the AWS VPN Client.** No `scutil` entry and no command line. Its
  window is a web view whose controls sit ten levels down, `AXPress` does
  nothing on any of them, and focusing a control and sending it a key works
  with the application in the background: the chooser opens, its highlight
  moves under the arrow keys, and the selection sticks. The state comes from
  the client's own log, and the helper that reads it has a suite of its own.
- **Proved on 10.11.2026.** The click that disconnects GlobalProtect:
  **Disconnect everything** pressed it at 23:15:02, and the agent logged `User
  disconnecting tunnel starts` a second later.
- **Not yet exercised against a live tunnel.** Two write paths: the Disconnect
  inside an AWS connection's block, and the Connect that follows the chooser.
  That last keystroke starts a real session and a SAML login, so it was left
  for the first real use rather than tried on a working machine to see what
  happens. Every read path is proved.
- **Run against a stand-in, not against launchd.** The commands that unload
  and load the GlobalProtect agent, and the one that restarts Bartender, are
  run in the specs with every program in them swapped for a script that plays
  launchd. Their order and their bounds are proved that way. They have not yet
  been run on a live agent, and whether macOS asks before Hammerspoon may quit
  Bartender is not known
  ([ADR 0048](docs/adr/0048-an-agent-that-stays-loaded.md)).
- **Deliberately not done.** Nothing here presses *Disable*: on a GlobalProtect
  panel that is a different action with a different meaning, and this menu
  cannot undo it.

## Employer-neutral on purpose

This tool describes how a machine reaches particular networks, so no real
hostnames, service names, address ranges or account names belong in it. They
live in `~/.config/vpnbar/profiles.json`, which is not in git and never will
be. The fixtures keep the shape of real output and invent every value in it:
write the rule, not the example.

Half of that is enforced. `scripts/leak-lint.sh` runs in CI and in `make lint`,
and fails on any IPv4 address in the tree that is not from a documentation range
or one of the private prefixes the file names one by one. A prefix written the
way a route table abbreviates it, `10.9.9/24`, is read as the network it stands
for and judged by the same list. Private space used to
be allowed as a class, and that is the hole two live addresses came through: an
address a VPN hands out is a 10.x address, so a route table copied off this
machine passed a lint that was looking for public ones. Files nobody has added
yet are searched as well, so a new one is caught before it is committed. A run that could not look fails instead of
reporting a clean tree: if git will not list the files, or grep cannot read one
of them, the lint stops there. An **allowlist**, so it contains nothing worth
hiding and fails closed — the reasoning is
[container-commander's ADR 0011](https://github.com/sapn95/container-commander/blob/main/docs/adr/0011-employer-neutral-public-repo.md).

The other half cannot easily be: a VPN profile named after an employer looks
like any other word. That one is checked by reading, and it has been got wrong
here twice.

Real profile names and two addresses out of a live session's log sat in the
fixtures and the decision records for two days, while the repository was
private, until somebody asked the direct question. They were taken out and the
history was rewritten before this became public.

The route-table fixtures then arrived on 2026-10-02 with the tunnel address and
one host route of a real session still in them, and sat in the public history
for two days. They are out of the tree as of 2026-10-04, the lint now names the
private prefixes it allows instead of allowing the range, and the history keeps
them: rewriting it would change every commit id in a repository other people
have cloned, for two addresses out of private space that name no host and reach
nothing from outside.
