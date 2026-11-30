# 0052 — The menu says when there is no internet

**Status:** accepted, 2026-11-30. Amends
[ADR 0044](0044-the-doctor-asks-whether-there-is-an-internet.md): the menu asks
the doctor's question too, but only while a tunnel is wanted and none is up.
Also changes what the doctor answers when nothing resolves.

## What happened

On 30.11.2026 the Wi-Fi this Mac was on lost its uplink for seven minutes.
The GlobalProtect logs show the outage:

- 14:07:20, the tunnel went down on a keep-alive timeout, 54 seconds after the
  last packet.
- From 14:09 to 14:12, every reconnect failed to reach the gateway's address.
- Its own captive-portal check could not resolve a name, and could not open a
  connection to a public address either.
- At 14:13:36 the uplink came back, and GlobalProtect reconnected by itself.

The system log for the same minutes has Microsoft's sign-in, OneDrive and every
other public connection timing out. Nothing on this Mac was broken.

The menu showed what it shows for any tunnel that is down. The time went on the
VPN, looking for a way to reset it, which is the evening ADR 0044 describes a
second time. The doctor would have told the two apart, but nobody runs a doctor
while the fault looks like the VPN.

The doctor would also have given the wrong answer. A router with no uplink
usually stops resolving as well, because its resolver forwards to the uplink it
no longer has. So the first question, whether a name resolves, failed. The
doctor reports that as a resolver fault on this machine, which is the opposite
of what happened.

## The decision

`vpnbar uplink` prints one word: `reachable`, `portal`, `offline`,
`unresolved`, `nogateway`, or `unknown`. It runs the same code as the doctor's
section on the network, so the doctor and the menu cannot give different
answers.

When nothing resolves, the network's own resolvers are asked directly. These
are the DNS servers of the primary network service, the Wi-Fi or the cable,
never a tunnel's. If they answer nothing for the probe's name either, the answer
is `offline`. If they answer, the fault is on this machine and the answer stays
`unresolved`. It also stays `unresolved` when they cannot be found or asked.
Both the doctor and the menu use this.

The Spoon asks only while a connection has autoconnect on, or is the one
somebody switched to, and no connection is up. With a tunnel up, the internet
behind it works, and with no connection wanted there is no fault to explain. It
asks at once when that need begins, then at most every thirty seconds, as a
task, because the question waits on `dig` and `curl`.

The answer goes to two places:

- The menu gets a row above the connections from the first answer on, such as
  "No internet on this network". Its tooltip says the tunnels come back on their
  own and no client needs a restart or a reset. Whoever opens the menu is
  already wondering, so one answer is enough there.
- A notification comes once per outage, from the second answer in a row that is
  not `reachable`. One failed question can be a blip; two thirty seconds apart
  are not.

`unknown` means `curl` is missing. A question that could not be asked says
nothing about the network, so it is not shown.

## What was rejected

- **Keeping the doctor's answer and phrasing it more carefully.** "No name could
  be looked up, which makes this a resolver" was the wrong conclusion on the
  network it was written for. Asking one more question costs three seconds, and
  only when nothing resolves.
- **Asking on every refresh, or all the time.** This is what ADR 0044 rejected,
  and it still is: a menu bar item that asks the internet whether it exists
  every ten seconds is a different program. Asking only while a wanted tunnel is
  missing, at most every thirty seconds, keeps the question tied to a fault that
  already happened.
- **Holding autoconnect while the network is down.** GlobalProtect retries on
  its own, and a press that fails costs nothing more than a line on the console.
  It is a separate decision with its own risks.

## Consequences

- An outage on the network shows as one in the menu, and once as a
  notification. It no longer looks like the VPN is broken.
- The doctor calls a network whose own resolver has gone silent offline. A
  router that answers DNS but has no internet behind it was already reported
  that way. A router whose resolver fails while its uplink works is now reported
  as offline too. That case is rare, and the answer still points at the
  network, where the fault is.
