# 0063 — An unlock without a sleep keeps the mark

**Status:** accepted, 2026-12-23.

## What happened

On 2026-12-23 the screen was locked at 23:43:35 and unlocked at 23:44:57. The
Mac was on power, and the lock policy keeps it awake while it is locked, so it
did not sleep. GlobalProtect had been connected since 12:10:32 and stayed
connected: its log has no logout and a HIP report every hour, and the timer read
the tunnel every ten seconds while the screen was locked.

After the unlock the menu-bar mark showed an empty padlock with a breathing dot
for about a quarter of a minute. That is the busy mark of
[ADR 0017](0017-the-mark-says-when-it-is-working.md), held by the three looks
that follow every arrival (`work.WAKE_READS`, at 2, 6 and 15 seconds). Read at
a glance, it says the VPN is down, and he reported it as down.

The looks are there for a wake. After a sleep the last read is from before it,
a tunnel does not survive one, and the mark must not claim a connection nobody
has seen since. After an unlock on a Mac that stayed awake, the last read is ten
seconds old at most.

## Decision

The looks after an arrival hold the busy mark only when what the mark shows may
be old (`work.arrivalHoldsMark`):

- the Mac went to sleep since the last arrival (`systemWillSleep`), or
- the last read is more than three of the timer's intervals old, whatever the
  events said, because a timer that did not run read nothing.

Otherwise the looks still run, with autoconnect as before, but leave the mark
alone. The console says so once per unlock: `unlocked without a sleep: the last
read is N s old, so the mark keeps showing it`.

A sleep always makes a new arrival, even inside the debounce of
`work.freshStart`. A wake a few seconds after an unlock without a sleep then
runs its own looks under the mark, and does not leave the sleep on record for
the next unlock.

## Also measured: a locked screen offers nothing to press

The same day GlobalProtect's twelve-hour session ended at 11:41:12 on a locked
screen, and the tunnel came back 24 seconds after the unlock at 12:10:08. The
question was whether vpnbar could press Connect while the screen is locked,
since GlobalProtect reconnects with its cookie and needs nobody.

A read-only probe opened the panel 8 seconds after a lock, at 16:52:16. The menu-bar
item was there and answered the click, but the only window the agent reported was
the application element itself, with the system menu bar in it: no panel,
no Connect, no Disconnect. That confirms
[ADR 0042](0042-nothing-happens-while-nobody-is-there.md). GlobalProtect has no
command line or scripting interface
([ADR 0001](0001-globalprotect-is-not-a-scutil-vpn.md)). So a session that ends
on a locked screen still waits for the unlock.

## Consequences

- An unlock on a Mac that stayed awake shows the state as it was read, at once.
- A wake still shows the busy mark until the looks are done.
- A tunnel that dropped while the screen was locked shows as down at the unlock,
  which it is, and the press after the arrival goes on as before.
