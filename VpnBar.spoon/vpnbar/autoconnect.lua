--- Bringing a connection up on its own, and falling back when it will not come.
---
--- One function, no timers, no state of its own: the adapter calls `plan` on
--- every refresh with what it knows and a memory table it owns, and gets back
--- at most one thing to do. Two settings steer it, both in the config file and
--- both toggled from the menu: `exclusive` (never more than one tunnel up) and
--- `fallback` (whether a fallback may be tried at all). That makes the whole policy — when to retry, when
--- to give up, when to try the other one — readable in one place and testable
--- without waiting for anything.

local store = require("vpnbar.store")
local backends = require("vpnbar.backends")

local autoconnect = {}

--- Seconds before the same connection is tried again the first time. A VPN that
--- failed because there is no network yet will fail again in one second, and a
--- menu that retries at the refresh interval is a menu that hammers a portal.
autoconnect.COOLDOWN = 60

--- The longest that gap is ever allowed to grow to.
---
--- A connection that will not come up is usually one whose session has ended
--- rather than one whose tunnel dropped, and no amount of asking connects that:
--- it wants a person and a browser. Fifteen minutes is slow enough that failing
--- all night costs four attempts an hour, and quick enough that a connection
--- which becomes possible again is picked up without anybody doing anything.
autoconnect.COOLDOWN_CEILING = 900

--- Seconds without a keystroke or a click before an attempt that needs a person
--- may put a login window on the screen.
---
--- A connection in the `login` state is down because its session has ended,
--- and its next connect opens a SAML window rather than a tunnel. Made on a
--- schedule, that is the focus taken from whatever somebody is typing into,
--- every few minutes, for as long as the connection stays down; made into a
--- locked screen, it is a window nobody can answer
--- ([ADR 0029](../../docs/adr/0029-an-attempt-that-needs-a-person-waits-for-one.md)).
--- A minute of quiet is a pause, not a gap between two words.
autoconnect.IDLE_BEFORE_INTERRUPTING = 60

--- How many times to ask for the connection somebody actually chose before
--- accepting that it is not coming and trying its fallback.
---
--- One. A second identical attempt a minute later tells you nothing the first
--- did not, and the point of having a fallback is to be on *something* while the
--- preferred one is unavailable. After this the two are tried alternately, each
--- on its own backoff, for as long as both keep failing
--- ([ADR 0026](../../docs/adr/0026-one-at-a-time-outranks-protection.md)).
autoconnect.ATTEMPTS_BEFORE_FALLBACK = 1

--- Seconds a press that reached its client is given to bring the tunnel up
--- before the fallback gets a turn.
---
--- A probe reads a connect on its way as down, so the next pass, ten seconds
--- later, took it for a failure and pressed the stand-in on top. Measured on
--- 2026-12-19, GlobalProtect took 8, 9 and 18 seconds. Shorter than `COOLDOWN`
--- on purpose: at a minute the preferred connection is due again, and the
--- stand-in would wait for two
--- ([ADR 0059](../../docs/adr/0059-a-connect-gets-time-to-arrive.md)).
autoconnect.ARRIVAL = 30

--- How long to wait before the next attempt, given how many have already
--- failed. Doubles from `COOLDOWN`, then stops at `COOLDOWN_CEILING` and stays
--- there: 1, 2, 4, 8 minutes, then every 15 for as long as it takes.
---
--- It never returns nil, because there is no attempt count at which the right
--- answer is to stop. An always-on VPN that has given up is the case this whole
--- project exists to remove
--- ([ADR 0024](../../docs/adr/0024-autoconnect-backs-off-it-does-not-give-up.md)).
--- @param attempts number|nil how many have failed so far
--- @return number seconds
function autoconnect.cooldown(attempts)
  if type(attempts) ~= "number" or attempts < 1 then
    return autoconnect.COOLDOWN
  end
  local wait = autoconnect.COOLDOWN * (2 ^ (attempts - 1))
  if wait > autoconnect.COOLDOWN_CEILING then
    return autoconnect.COOLDOWN_CEILING
  end
  return wait
end

local function attemptsFor(memory, id)
  return (memory[id] and memory[id].attempts) or 0
end

local function lastTryFor(memory, id)
  return (memory[id] and memory[id].lastTry) or nil
end

--- Record that a connection was asked to come up.
--- @param memory table owned by the caller, keyed by profile id
--- @param id string
--- @param now number seconds
function autoconnect.remember(memory, id, now)
  local entry = memory[id] or {}
  -- The quick retry stands in for the press that met nothing, so the two count
  -- as one attempt and the wait after them is the wait after one.
  local due = entry.retry == "due"
  memory[id] = {
    attempts = attemptsFor(memory, id) + (due and 0 or 1),
    lastTry = now,
    started = true,
    retry = entry.retry and "spent" or nil,
  }
end

--- Record that the press just remembered met nothing to press.
---
--- It never reached the client, so waiting out the backoff before asking again
--- answers nothing: the connection is due on the next pass. Once, until it has
--- been up or its history is forgotten. A panel that keeps offering no button
--- would otherwise be opened every ten seconds.
---
--- The attempt still counts. A retry that is held, for a login window while
--- somebody types, then leaves the turn to the fallback as before
--- ([ADR 0058](../../docs/adr/0058-a-press-that-met-nothing-is-retried-at-once.md)).
--- @param memory table
--- @param id string
--- @return boolean due whether a quick retry was given
function autoconnect.missed(memory, id)
  local entry = memory[id]
  if entry == nil or entry.retry then
    return false
  end
  entry.lastTry = nil
  entry.retry = "due"
  return true
end

--- Record that the press just remembered reached its client, so a tunnel may be
--- on its way and the fallback waits for it (`ARRIVAL`). A press that failed is
--- never marked, and its fallback is due at once.
---
--- The time is its own, not `lastTry`: that one is from before the press, and
--- a press on a busy machine has taken eight seconds.
--- @param memory table
--- @param id string
--- @param now number seconds, after the press
function autoconnect.reached(memory, id, now)
  if memory[id] then
    memory[id].reachedAt = now
  end
end

local function arriving(memory, id, now)
  local entry = memory[id]
  return entry ~= nil and entry.reachedAt ~= nil and now - entry.reachedAt < autoconnect.ARRIVAL
end

--- Record a Connect somebody clicked.
---
--- It holds the planner back for one cooldown, so it does not press Connect a
--- second time on the state from before the click.
---
--- The failures before it are cleared, the way `resume` clears them: a click
--- is a fresh try. Kept, they made the stand-in due on the next pass, ten
--- seconds after somebody asked for this one, and a long backoff they had
--- earned held the planner back for up to fifteen minutes after the click.
---
--- And it is not autoconnect's tunnel: `started` goes false, so the cleanup
--- that takes down a stand-in autoconnect started leaves this one alone
--- ([ADR 0015](../../docs/adr/0015-one-at-a-time-is-a-setting-not-a-rule.md)).
--- @param memory table
--- @param id string
--- @param now number
function autoconnect.clicked(memory, id, now)
  memory[id] = { attempts = 0, lastTry = now, started = false }
end

--- Forget a connection's history. Called when it comes up, and when something
--- happened that makes the old failures meaningless: a wake, a new network.
--- @param memory table
--- Forget what has failed, without forgetting who started it.
---
--- A connection that is up has no failures worth remembering: whatever stopped
--- it connecting is over. `started` survives, because that is not a failure
--- record, it is the answer to "may this menu close this tunnel again", and
--- [ADR 0015](../../docs/adr/0015-one-at-a-time-is-a-setting-not-a-rule.md)
--- turns on it.
--- @param memory table
--- @param id string
function autoconnect.succeeded(memory, id)
  local entry = memory[id]
  if entry == nil then
    return
  end
  memory[id] = { attempts = 0, lastTry = nil, started = entry.started }
end

--- @param id string|nil nil forgets everything
function autoconnect.forget(memory, id)
  if id == nil then
    for key in pairs(memory) do
      memory[key] = nil
    end
    return
  end
  memory[id] = nil
end

--- Record that a takedown, a `supersede` or a `disconnect`, failed.
---
--- The planner asks for it again on every pass for as long as the tunnel reads
--- as up, and a client that offers no Disconnect offers none ten seconds later
--- either. On 2026-12-21 the AWS client was asked eleven times in 100 seconds,
--- its window brought up for every one. A takedown now backs off on `cooldown`,
--- the way a connect does
--- ([ADR 0061](../../docs/adr/0061-a-takedown-that-failed-backs-off.md)).
--- @param memory table owned by the caller, keyed by profile id; not `attempts`
--- @param id string
--- @param now number seconds
function autoconnect.takedownFailed(memory, id, now)
  local entry = memory[id]
  memory[id] = { failures = (entry and entry.failures or 0) + 1, lastTry = now }
end

--- Is the takedown of this connection still waiting out its backoff?
---
--- A clock that went back answers no, so a correction across a wake cannot hold
--- a takedown for longer than the backoff it earned.
--- @param memory table|nil
--- @param id string
--- @param now number seconds
--- @return boolean
function autoconnect.takedownHeld(memory, id, now)
  local entry = memory and memory[id]
  if entry == nil then
    return false
  end
  local since = now - entry.lastTry
  return since >= 0 and since < autoconnect.cooldown(entry.failures)
end

--- Forget the failed takedowns of every connection that is no longer up.
---
--- Whatever refused to close it is over once it is closed, by this menu or any
--- other way, and the next time it is up for taking down it starts from nothing.
--- @param memory table
--- @param states table id -> state, as read this pass
function autoconnect.settleTakedowns(memory, states)
  for id in pairs(memory) do
    local state = states[id]
    -- Only a state that says down. `unknown` is a read that failed, and a
    -- tunnel behind it may well be up still: forgetting there would restart
    -- the backoff on the next read that says connected.
    if state == nil or state == "disconnected" or state == "login" then
      memory[id] = nil
    end
  end
end

--- Would an automatic connect of a connection in this state need a person who
--- is not there to be asked?
---
--- Only `login` is ever held: every other down state reconnects silently when it
--- reconnects at all, and holding those would be holding the one case autoconnect
--- exists for. `context` is what the adapter knows about the person:
--- `locked` (the screen is locked: nobody is there, whatever the idle time says),
--- `fresh` (inside the window after a wake or an unlock, when somebody has just
--- sat down and a login window is what they came for), and `idle` (seconds since
--- the last input, or nil where nobody measured it, which means go ahead).
--- @param state string
--- @param context table|nil { locked = boolean, fresh = boolean, idle = number|nil }
--- @return boolean
function autoconnect.wouldInterrupt(state, context)
  if state ~= "login" then
    return false
  end
  context = context or {}
  if context.locked then
    return true
  end
  if context.fresh or type(context.idle) ~= "number" then
    return false
  end
  return context.idle < autoconnect.IDLE_BEFORE_INTERRUPTING
end

--- How long a connection may sit in `connecting` before it is read as down.
---
--- `connecting` is left alone on purpose: it is already on its way, and asking
--- again would press Connect on top of a handshake. That holds right up until
--- the handshake never finishes, and then it holds forever: the agent says
--- connecting, nothing arrives, and with one-at-a-time on it also blocks the
--- stand-in, because a connection that is coming up outranks one that is down.
--- Measured on this machine, a GlobalProtect connect that works is done in
--- seconds, so two minutes is a handshake nobody is waiting for any more
--- ([ADR 0036](../../docs/adr/0036-a-connect-that-never-arrives.md)).
autoconnect.STUCK_CONNECTING = 120

--- The states to plan from, with a connect that never arrived read as down.
---
--- A view rather than an edit: the caller's table is what the menu draws from,
--- and a row that said "disconnected" while the agent still says connecting
--- would be this function lying to the person instead of to itself.
--- @param states table
--- @param connectingSince table|nil { [id] = seconds }
--- @param now number
--- @return table
function autoconnect.settled(states, connectingSince, now)
  states = states or {}
  if type(connectingSince) ~= "table" or type(now) ~= "number" then
    return states
  end
  local view = {}
  for id, state in pairs(states) do
    local since = connectingSince[id]
    local stuck = state == "connecting" and type(since) == "number" and now - since >= autoconnect.STUCK_CONNECTING
    view[id] = stuck and "disconnected" or state
  end
  return view
end

--- Seconds without a keystroke or a click after which nobody is treated as
--- being at the machine.
---
--- Five minutes. Long enough that reading a page is not "away", short enough
--- that a tunnel is not taken down under somebody who stepped out for coffee
--- ([ADR 0042](../../docs/adr/0042-nothing-happens-while-nobody-is-there.md)).
autoconnect.IDLE_BEFORE_AWAY = 300

--- Is nobody at the machine?
---
--- The screen being locked is the certain answer and the one the lock policy
--- in `~/.hammerspoon` already writes down; idle time is the softer one. A
--- context that measured neither says nothing, and the planner goes on as
--- before: a rule that treats "not measured" as "away" would stop a machine
--- that nobody is watching from ever connecting again.
--- @param context table|nil { locked = boolean, idle = number|nil }
--- @return boolean
function autoconnect.away(context)
  context = context or {}
  if context.locked then
    return true
  end
  return type(context.idle) == "number" and context.idle >= autoconnect.IDLE_BEFORE_AWAY
end

--- Down, whether silently or for want of a login.
local function isDown(state)
  return state == "disconnected" or state == "login"
end

--- Down enough to be worth asking, which for one connection is more than down.
---
--- `unknown` is not down. Nobody could read it, and pressing an unreadable
--- connection on a timer is how a probe nobody configured turns into a login
--- prompt every ten seconds, which is what
--- [ADR 0013](../../docs/adr/0013-autoconnect-is-a-plan-not-a-timer.md) is about.
---
--- The connection a switch is being pressed for is the exception, and the only
--- one. Somebody is standing there having said "this one, now": the asking is
--- already bounded to `SWITCH_PATIENCE` and paced at `SWITCH_RETRY`, and it
--- stops the moment anything is readable. Being wrong therefore costs at worst
--- a press every thirty seconds for ten minutes, each one logged, on a
--- connection somebody had just asked for by hand. The other answer cost more,
--- measured on 2026-10-30: the client changed what it writes to its log, every
--- reading came back `unknown`, and *Switch to* pressed once and then sat
--- silent for its whole ten minutes
--- ([ADR 0046](../../docs/adr/0046-a-switch-presses-what-it-cannot-read.md)).
--- Which connection is being pressed for is the caller's business: the loop
--- below already considers nothing else while a switch stands, so comparing the
--- id a second time here would be a branch no test could ever reach.
--- @param state string|nil
--- @param pressing boolean whether a switch is pressing for *this* connection
--- @return boolean
local function worthPressing(state, pressing)
  return isDown(state) or (state == "unknown" and pressing)
end

--- May autoconnect ask this connection to come up at all?
---
--- Two ways the answer is no, and both are about the application rather than
--- about the tunnel.
---
--- `appRunning` is what the adapter measured. Every way into these clients goes
--- through their own user interface — a menu-bar panel, a window with a row in
--- it — so an application that is not running is one there is nothing to click
--- in, and an attempt made anyway spends a backoff on a failure that was
--- certain before it was made.
---
--- `quitByHand` is an application somebody closed from this menu. That is a
--- decision, and autoconnect does not overrule it: the client coming back does
--- not undo it either, which matters because GlobalProtect's own launch agent
--- reopens it within seconds
--- ([ADR 0031](../../docs/adr/0031-autoconnect-does-not-undo-a-quit.md)).
---
--- Both are keyed by application name rather than by profile, because a client
--- is shared: one AWS profile per endpoint and one application behind all of
--- them, which is the same reason `protected` is asked about per application in
--- [ADR 0028](../../docs/adr/0028-quit-and-restart-are-per-application.md). A
--- connection that names no application cannot be held by either, and a context
--- that measured nothing holds nothing — only an explicit `false` in
--- `appRunning` counts, so every caller that knows nothing about applications
--- goes on getting the old answer.
--- @param profile table
--- @param context table|nil { appRunning = { [app] = boolean }, quitByHand = { [app] = boolean } }
--- @return boolean
function autoconnect.mayStart(profile, context)
  local app = type(profile) == "table" and profile.app or nil
  if app == nil then
    return true
  end
  context = context or {}
  if context.quitByHand and context.quitByHand[app] then
    return false
  end
  return not (context.appRunning and context.appRunning[app] == false)
end

--- May autoconnect ask this connection to come up, given who is at the machine?
---
--- `mayStart` is about the client; this adds the person. A panel and a client
--- window are drawn for somebody, and are not there without one, so a press
--- into a locked screen is an attempt that was certain to fail before it was
--- made ([ADR 0042](../../docs/adr/0042-nothing-happens-while-nobody-is-there.md)).
--- A connection a command can reach is asked for as usual, which is the case
--- autoconnect exists for. The seconds after a wake or an unlock hold a press
--- in a client's interface as well (`settling`).
--- @param profile table
--- @param context table|nil
--- @param now number|nil seconds; without it nothing counts as settling
--- @return boolean
function autoconnect.mayStartNow(profile, context, now)
  if not autoconnect.mayStart(profile, context) then
    return false
  end
  if not backends.pressesInterface(profile) then
    return true
  end
  return not (autoconnect.away(context) or autoconnect.settling(context, now))
end

--- Seconds after a wake or an unlock in which nothing is pressed in a client's
--- interface.
---
--- GlobalProtect spends the first seconds after either in what its own log
--- calls a wake transition: 3.3 s after the wake and 3.1 s after the unlock on
--- 2026-12-25. Three unlocks in a row, on 22, 23 and 25 December, had their
--- first press inside it, and all three found a panel with nothing to read in
--- it. Each cost the quick retry of ADR 0058, about ten seconds. Five seconds
--- on a clock that counts whole seconds is at least four
--- ([ADR 0064](../../docs/adr/0064-no-press-while-the-client-wakes.md)).
autoconnect.SETTLE_AFTER_ARRIVAL = 5

--- Is the Mac still inside the seconds after a wake or an unlock?
--- @param context table|nil { arrivedAt = seconds|nil }
--- @param now number|nil seconds
--- @return boolean
function autoconnect.settling(context, now)
  local arrivedAt = type(context) == "table" and context.arrivedAt or nil
  if type(arrivedAt) ~= "number" or type(now) ~= "number" then
    return false
  end
  local since = now - arrivedAt
  return since >= 0 and since < autoconnect.SETTLE_AFTER_ARRIVAL
end

--- Where the planner keeps what it tried for an agent, in the memory the
--- connections share. A prefix no profile id can carry, so a load that keeps
--- failing backs off on its own and does not slow the connect down.
--- @param app string
--- @return string
function autoconnect.agentKey(app)
  return "agent:" .. tostring(app)
end

--- Has launchd lost the agent behind this connection, with nobody having
--- asked for that?
---
--- `agentLoaded` is what the adapter measured with `launchctl print`, keyed by
--- application. Only an explicit `false` counts, for the reason `appRunning`
--- has: a context that measured nothing loads nothing.
---
--- A quit from this menu is a decision and stands
--- ([ADR 0031](../../docs/adr/0031-autoconnect-does-not-undo-a-quit.md)). For
--- this client the quit *is* the unload, so without that line the planner
--- would load back what somebody had just closed, ten seconds later.
---
--- That hold lives as long as Hammerspoon does. So a missing agent is only
--- loaded back where it was seen loaded since Hammerspoon started
--- (`agentSeen`), or where a copy of the client runs beside launchd. An agent
--- quit before a reload was not seen since, and stays down; the agent lost on
--- 2026-11-13 had been loaded all afternoon.
--- @param profile table
--- @param context table|nil { agentLoaded = { [app] = boolean }, agentSeen = { [app] = boolean },
---   appRunning = { [app] = boolean }, quitByHand = { [app] = boolean } }
--- @return boolean
function autoconnect.agentMissing(profile, context)
  local app = type(profile) == "table" and profile.app or nil
  if app == nil or backends.agentOf(profile) == nil then
    return false
  end
  context = context or {}
  if context.quitByHand and context.quitByHand[app] then
    return false
  end
  if not (type(context.agentLoaded) == "table" and context.agentLoaded[app] == false) then
    return false
  end
  local seen = type(context.agentSeen) == "table" and context.agentSeen[app] == true
  local beside = type(context.appRunning) == "table" and context.appRunning[app] == true
  return seen or beside
end

--- Has this connection just arrived, rather than having been up all along?
---
--- The question a quit turns on: a tunnel that comes up while autoconnect is
--- leaving it alone was wanted by somebody, whoever that was, so the hold goes
--- ([ADR 0031](../../docs/adr/0031-autoconnect-does-not-undo-a-quit.md)).
---
--- Both halves are strict, and each for its own reason. `connected` on its own
--- says nothing, because GlobalProtect's tunnel survives the quit that closed
--- its panel ([ADR 0001](../../docs/adr/0001-globalprotect-is-not-a-scutil-vpn.md)),
--- so a rule reading the state would drop the hold one refresh after it was
--- taken. A previous `unknown` is no evidence either: a probe that could not
--- answer while the tunnel stayed up would read as an arrival the moment it
--- could answer again, which is the same tunnel and a different reading.
--- @param previous string|nil what the refresh before this one read
--- @param current string|nil what this refresh read
--- @return boolean
function autoconnect.arrived(previous, current)
  return current == "connected" and (isDown(previous) or previous == "connecting")
end

-- Whether this connection's own session just ended under somebody using it,
-- as the caller found it (`autoconnect.sessionEnded`, ADR 0056).
local function endedUnder(context, id)
  return context ~= nil and type(context.sessionEnded) == "table" and context.sessionEnded[id] ~= nil
end

--- How recently a connection must have been up for a `login` to count as its
--- session ending under it.
autoconnect.SESSION_END_WINDOW = 300

--- Did this connection's session just end under somebody who was using it?
---
--- GlobalProtect's gateway ends a session after twelve hours ("User was logged
--- out of Gateway"), and the connection then reads `login`. `login` is held
--- while somebody types, so that a login window does not open under their
--- hands, and so nothing pressed Connect: on 15.12.2026 the tunnel went at
--- 10:26:45 and was still down eight minutes later with him at the keyboard.
--- The press was all it needed the day before, with GlobalProtect's cookie
--- still good. A connection that was up a moment ago is not one nobody is
--- waiting for, so its drop opens the same one-press window as an arrival
--- ([ADR 0056](../../docs/adr/0056-a-session-that-ends-gets-a-press.md)).
--- @param upAt number|nil when it was last read as connected
--- @param current string the state read now
--- @param now number
--- @return boolean
function autoconnect.sessionEnded(upAt, current, now)
  if current ~= "login" or type(upAt) ~= "number" or type(now) ~= "number" then
    return false
  end
  local since = now - upAt
  return since >= 0 and since < autoconnect.SESSION_END_WINDOW
end

--- Is this connection still owed the press a wake or an unlock allows?
---
--- That press had twenty seconds, and GlobalProtect can need longer to admit
--- that its session is over. Measured on 2026-12-20: the Mac was unlocked at
--- 10:13:35, the agent retried the old session by itself and offered no Connect,
--- and only at 10:14:32 it gave up and logged out. The connection then read
--- `login` under somebody typing, and nothing pressed Connect.
---
--- So the press stays owed for as long as a session end's does, until one has
--- reached the client or the connection has been up. Only for a client behind a
--- menu-bar panel: its cookie usually logs it back in without a window, and the
--- AWS client's login opens the browser
--- ([ADR 0060](../../docs/adr/0060-the-arrival-press-stays-owed.md)).
--- @param profile table
--- @param state string the state read now
--- @param arrivedAt number|nil when somebody last woke or unlocked the Mac
--- @param served boolean|nil whether the connection has had its press, or been up, since
--- @param now number
--- @return boolean
function autoconnect.arrivalOwed(profile, state, arrivedAt, served, now)
  if served or not backends.needsMenuBarItem(profile) then
    return false
  end
  return autoconnect.sessionEnded(arrivedAt, state, now)
end

--- How long a switch keeps asking, and how often.
---
--- A switch is a person saying "this one, now". For ten minutes after the
--- click the connection they chose is asked for every thirty seconds while it
--- is down or wants a login, whatever they are typing: the login window a
--- `login` state opens is the one they asked for, and the doubling backoff was
--- written for a connection nobody is waiting on. `connecting` is still left
--- alone, and `unknown` is still never pressed, for the reasons those states
--- always had. Nothing else is started meanwhile. After ten minutes it is an
--- ordinary preference again, with the ordinary rules
--- ([ADR 0030](../../docs/adr/0030-a-switch-is-a-preference-not-an-order.md)).
autoconnect.SWITCH_PATIENCE = 600
autoconnect.SWITCH_RETRY = 30

--- Seconds from the first renew of an incident before the next incident may
--- have one.
---
--- A renew costs a login: GlobalProtect logs the session out on a disconnect,
--- and the connect after it starts a fresh one. One that did not help says the
--- cause is something a reconnect does not reach, and asking again every few
--- minutes would be a login window on a loop. The record is dropped as soon as
--- the connection carries again, so a later incident gets its own renew at once
--- ([ADR 0047](../../docs/adr/0047-a-tunnel-that-carries-nothing.md)).
autoconnect.RENEW_COOLDOWN = 3600

--- Is this connection the one a switch is still pressing for?
--- @param id string
--- @param context table|nil { switching = { id = string, since = number } }
--- @param now number
--- @return boolean
function autoconnect.switching(id, context, now)
  local switching = context and context.switching
  if type(switching) ~= "table" or switching.id ~= id or type(switching.since) ~= "number" then
    return false
  end
  return now - switching.since < autoconnect.SWITCH_PATIENCE
end

--- What the adapter keeps about a connection's renew, one record per incident:
--- `since` is the first try, `at` the latest, and `failed` whether the latest
--- press came back refused.

--- May this connection be renewed now?
---
--- Once an incident, the way a switch presses: a press that was refused (the
--- panel was not there, or offered no Disconnect) is tried again on the
--- switch's cadence for as long as a switch keeps asking, because a renew that
--- never happened has cost nobody a login yet. After that, and after any press
--- that went through, the next one waits for `RENEW_COOLDOWN` from the first.
--- @param entry table|nil { since = number, at = number, failed = boolean }
--- @param now number
--- @return boolean
function autoconnect.renewDue(entry, now)
  if type(entry) ~= "table" or type(entry.since) ~= "number" then
    return true
  end
  if entry.failed and now - entry.since < autoconnect.SWITCH_PATIENCE then
    local at = type(entry.at) == "number" and entry.at or entry.since
    return now - at >= autoconnect.SWITCH_RETRY
  end
  return now - entry.since >= autoconnect.RENEW_COOLDOWN
end

--- Has this connection been taken down to renew it, recently enough that it is
--- still owed its way back?
---
--- A renew takes away a tunnel nobody asked to lose, so the connect after it is
--- pressed for the way a switch is: on the switch's cadence, not held for a
--- quiet moment while somebody types, and with nothing else started meanwhile.
--- Measured on 10.11.2026, the login after GlobalProtect's disconnect finished
--- by itself from the cached identity, with the portal answering half a second
--- after it was asked. Holding that for a pause in the typing would leave the
--- machine on nothing for as long as the typing lasts, and letting the stand-in
--- come up meanwhile would put back the very routes the renew was for. For as
--- long as a switch would press, and no longer
--- ([ADR 0047](../../docs/adr/0047-a-tunnel-that-carries-nothing.md)).
--- @param id string
--- @param context table|nil { renews = { [id] = { since, at, failed } } }
--- @param now number
--- @return boolean
function autoconnect.renewing(id, context, now)
  local renews = context and context.renews
  local entry = type(renews) == "table" and renews[id] or nil
  if type(entry) ~= "table" or entry.failed or type(entry.at) ~= "number" then
    return false
  end
  return now - entry.at < autoconnect.SWITCH_PATIENCE
end

--- The ranking autoconnect works from: the order in the menu, with one
--- exception. A connection somebody switched to goes first, whatever its
--- `order`, for as long as the preference stands. The order itself is not
--- touched: a switch is a preference for this session, not a change to the
--- config ([ADR 0030](../../docs/adr/0030-a-switch-is-a-preference-not-an-order.md)).
--- A preference for an id that is not in the config is ignored.
--- @param cfg table
--- @param preferred string|nil profile id
--- @return table list of profiles, hidden ones included
function autoconnect.ranked(cfg, preferred)
  local order = store.list(cfg, true)
  if preferred == nil then
    return order
  end
  local ranked = {}
  for _, profile in ipairs(order) do
    if profile.id == preferred then
      table.insert(ranked, 1, profile)
    else
      ranked[#ranked + 1] = profile
    end
  end
  return ranked
end

--- What, if anything, to connect now.
---
--- Returns at most one action, because two VPNs coming up at the same moment
--- is a routing table nobody asked for. The next refresh takes the next one.
---
--- A protected connection may be *connected* here: protection points at
--- bringing one down, and a tunnel that must stay up is exactly the one worth
--- bringing up on its own.
---
--- @param cfg table
--- @param states table map of profile id to state
--- @param memory table the caller's memory of what has been tried
--- @param now number seconds
--- @param context table|nil what the adapter knows about the person, see
---   `wouldInterrupt`, plus `preferred`: the id somebody switched to, see
---   `ranked`, plus `appRunning` and `quitByHand`, see `mayStart`, plus
---   `agentLoaded`, see `agentMissing`, plus `unrouted`, the tunnels that have
---   been up and carrying nothing for long enough to count, and `renews`, see
---   `renewDue`, and `takedowns`, see `takedownHeld`
--- @return table|nil { id, verb = "connect"|"disconnect"|"supersede"|"renew"|"load", reason },
---   and for a `load` the `key` to remember the attempt under
function autoconnect.plan(cfg, states, memory, now, context)
  states, memory = states or {}, memory or {}
  -- Before anything else looks at them, so the one-at-a-time rule reads a
  -- handshake that never finished as the down connection it is.
  -- Everything was disconnected on purpose. Nothing is started and nothing is
  -- taken down until somebody turns the VPNs back on: an autoconnect that
  -- brought a protected tunnel straight back would make the request pointless
  -- ([ADR 0041](../../docs/adr/0041-everything-means-everything.md)).
  if context and context.paused then
    return nil
  end
  states = autoconnect.settled(states, context and context.connectingSince, now)

  -- Nobody is at the machine. Nothing is taken down, because a tunnel that goes
  -- away while somebody is at lunch is a tunnel they come back to find missing,
  -- and nothing that needs a window is pressed, because no window is drawn
  -- ([ADR 0042](../../docs/adr/0042-nothing-happens-while-nobody-is-there.md)).
  -- A connection a command can reach is still connected, which is the case this
  -- whole project exists for.
  local away = autoconnect.away(context)
  local settings = store.settings(cfg)
  local preferred = context and context.preferred or nil
  local order = autoconnect.ranked(cfg, preferred)

  local function startedByUs(id)
    return memory[id] ~= nil and memory[id].started == true
  end

  local function isUp(state)
    return state == "connected" or state == "connecting"
  end

  -- A takedown that failed waits out its backoff (`takedownHeld`). Held, it is
  -- passed over rather than planned again, so a client that offers no
  -- Disconnect is not opened on every pass.
  local takedowns = context and context.takedowns or nil
  local function takedownWaits(id)
    return autoconnect.takedownHeld(takedowns, id, now)
  end

  -- With one at a time on, a tunnel that is up holds down every connection
  -- ranked below it: starting one would only hand the supersede its next
  -- target. The connect loop applies this to the connection it asks for; the
  -- stand-in it reaches for needs it as well (ADR 0061).
  local function outranked(id)
    if not settings.exclusive then
      return false
    end
    for _, other in ipairs(order) do
      if other.id == id then
        return false
      end
      if isUp(states[other.id]) then
        return true
      end
    end
    return false
  end

  -- Tidying up comes first, and before anything is started: two tunnels to the
  -- same place is not twice the connectivity, it is one routing table with an
  -- argument in it.
  --
  -- Only ever what autoconnect itself started, and never something protected.
  -- A tunnel somebody opened by hand is not this function's to close, which is
  -- the same line the rest of the menu draws.
  -- With `exclusive` on, the rule is the plain one: the connection ranked
  -- highest wins and every other tunnel goes down. Rank is the order in the
  -- menu, which is what Move up and Move down change, so the question "which one
  -- survives" has an answer somebody can see and move. A connection somebody
  -- switched to ranks first for as long as that preference stands.
  --
  -- This is the one place that may close a `protected` connection, and it asks
  -- for it under its own verb
  -- ([ADR 0026](../../docs/adr/0026-one-at-a-time-outranks-protection.md)). It
  -- does not care who opened the extra tunnel either: "one at a time" that makes
  -- an exception for a tunnel opened by hand is not one at a time.
  -- A switch means "instead of", whatever the one-at-a-time setting says: once
  -- the connection somebody switched to is up, everything else that is up goes
  -- down. Only while the switch is still being pressed for, so a machine with
  -- one-at-a-time off is not kept in a loop of taking down a connection that
  -- autoconnect then brings back.
  if not away and preferred and states[preferred] == "connected" and autoconnect.switching(preferred, context, now) then
    for _, profile in ipairs(order) do
      if profile.id ~= preferred and isUp(states[profile.id]) and not takedownWaits(profile.id) then
        return { id = profile.id, verb = "supersede", reason = "switched to " .. preferred }
      end
    end
  end

  if settings.exclusive then
    local best
    for _, profile in ipairs(order) do
      if isUp(states[profile.id]) then
        best = best or profile
        -- Only once the winner has arrived. While it is still connecting, a
        -- lower-ranked tunnel that is up is the only one carrying traffic, and
        -- taking it down for a connection that may yet fail is a gap nobody
        -- asked for. The pass after the winner connects takes it down.
        -- Not while nobody is there: a tunnel that goes away during a lunch
        -- break is one somebody comes back to find missing, with nothing in
        -- the menu saying why. One at a time is about what a person is using,
        -- and nobody is using either of them. The pass after the unlock sorts
        -- it out, under somebody who can see it happen (ADR 0042). The rule
        -- that keeps a lower-ranked connection from *starting* is untouched.
        if not away and profile.id ~= best.id and states[best.id] == "connected" and not takedownWaits(profile.id) then
          return { id = profile.id, verb = "supersede", reason = "outranked by " .. best.id }
        end
      end
    end
  else
    -- Off, the old and narrower rule stands: only the stand-in started for this
    -- very connection, only if autoconnect started it, never a protected one
    -- ([ADR 0015](../../docs/adr/0015-one-at-a-time-is-a-setting-not-a-rule.md)).
    for _, profile in ipairs(order) do
      if not away and profile.autoconnect and states[profile.id] == "connected" then
        for _, other in ipairs(order) do
          local extra = other.id ~= profile.id and states[other.id] == "connected" and not other.protected
          if extra and other.id == profile.fallback and startedByUs(other.id) and not takedownWaits(other.id) then
            return { id = other.id, verb = "disconnect", reason = "superseded" }
          end
        end
      end
    end
  end

  -- A tunnel that is up and carries nothing is taken down so that it comes back
  -- with routes of its own. Measured on 10.11.2026: GlobalProtect installs its
  -- routes once, as the tunnel comes up, and skips every one another tunnel
  -- already holds (`Route 10 shadows access route 10.0.0.0/8`). The supersede
  -- above then takes that other tunnel down, its routes go with it, and nothing
  -- installs them again. Every switch from AWS and every return from the
  -- fallback ends there
  -- ([ADR 0047](../../docs/adr/0047-a-tunnel-that-carries-nothing.md)).
  --
  -- After the supersede, never instead of it: only with every other tunnel down,
  -- so the reconnect installs routes nobody holds. Only when nothing but the
  -- default route covers the address: a narrower route on somebody's network
  -- either shadows the new one the way the old tunnel did or, being longer,
  -- wins over it anyway. Only a connection this planner brings back up, which
  -- is one marked to autoconnect or the one somebody switched to: anything
  -- else would be taken down and left there. Not while a switch is pressing
  -- for another connection, not while nobody is there, and once per incident
  -- (`renewDue`): a renew is a login, and one that did not help will not help
  -- on the next pass either.
  if not away then
    local unrouted = context and context.unrouted or {}
    local renews = context and context.renews or {}
    local switchingTo = context and type(context.switching) == "table" and context.switching.id or nil
    for _, profile in ipairs(order) do
      local finding = unrouted[profile.id]
      local mine = switchingTo == nil
        or switchingTo == profile.id
        or not autoconnect.switching(switchingTo, context, now)
      if
        states[profile.id] == "connected"
        and (profile.autoconnect or profile.id == preferred)
        and finding ~= nil
        and finding.unclaimed
        and autoconnect.renewDue(renews[profile.id], now)
        and mine
        and autoconnect.mayStartNow(profile, context, now)
      then
        local alone = true
        for _, other in ipairs(order) do
          if other.id ~= profile.id and isUp(states[other.id]) then
            alone = false
          end
        end
        if alone then
          return { id = profile.id, verb = "renew", reason = "carries nothing" }
        end
      end
    end
  end

  -- Anything that is up has arrived, so its failures are history. Deliberately
  -- not gated on `autoconnect`: a fallback is connected *by* autoconnect without
  -- being marked for it itself, and a record that was never cleared would only
  -- ever grow, until the stand-in nobody configured was the slowest thing on the
  -- machine to come back.
  for _, profile in ipairs(order) do
    if states[profile.id] == "connected" then
      autoconnect.succeeded(memory, profile.id)
    end
  end

  -- While a switch is being pressed for, nothing else is started: not another
  -- connection marked to autoconnect, not the target's own stand-in. With
  -- one-at-a-time off, a connection taken down by the switch would otherwise
  -- be brought straight back by this loop and taken down again on the next
  -- pass, and a stand-in coming up for a switch that is failing is the
  -- opposite of what was asked for.
  local pressedFor = preferred and autoconnect.switching(preferred, context, now) and preferred or nil
  -- A renew holds the same line for the connection it took down, until it
  -- carries again: a stand-in that came up meanwhile would hold the routes
  -- again, and the connection would come back as empty as it went. "Connected"
  -- is not the end of it. A tunnel reports connected before its routes arrive,
  -- and the adapter clears the record only once the tunnel carries, so the
  -- record is what says the renew is over.
  --
  -- The hold is only for a connection this loop would still start. One whose
  -- autoconnect was switched off, or whose client was closed by hand or is not
  -- running, is skipped below, and holding the line for it would stop every
  -- other connection for the rest of the patience with nothing to show for it.
  if pressedFor == nil then
    for _, profile in ipairs(order) do
      local wanted = (profile.autoconnect or profile.id == preferred) and autoconnect.mayStart(profile, context)
      if pressedFor == nil and wanted and autoconnect.renewing(profile.id, context, now) then
        pressedFor = profile.id
      end
    end
  end

  -- An agent launchd no longer has is loaded before anything is pressed: there
  -- is nothing to press until it is back. Measured on 2026-11-13: a restart
  -- left `launchctl print` answering `Could not find service`, and nothing in
  -- vpnbar looked, so the client stayed out of launchd until somebody did
  -- ([ADR 0048](../../docs/adr/0048-an-agent-that-stays-loaded.md)).
  --
  -- Only for a connection the planner would bring up, the same line the
  -- connect loop below draws, and on a backoff of its own.
  --
  -- Not held while nobody is there. A load is a command and not a press, it
  -- runs the same on a locked screen, and it takes nothing down: a copy of the
  -- client that runs beside launchd is only replaced once every connection
  -- through it reads down, because stopping it is a disconnect
  -- ([ADR 0033](../../docs/adr/0033-stopping-an-agent-that-launchd-restarts.md)).
  local agents = context and context.agentLoaded or {}
  local appRunning = context and context.appRunning or {}
  for _, profile in ipairs(order) do
    local key = profile.app and autoconnect.agentKey(profile.app)
    if key and agents[profile.app] == true then
      -- Back under launchd, so the next time it goes missing starts from
      -- nothing.
      autoconnect.succeeded(memory, key)
    end
    local wanted = (profile.autoconnect or profile.id == preferred) and (pressedFor == nil or profile.id == pressedFor)
    if wanted and autoconnect.agentMissing(profile, context) then
      -- Only an explicit `false` says no copy is running. Anything else may be
      -- one, and then a connection that does not read down may be its tunnel.
      local carrying = false
      for _, other in ipairs(order) do
        if appRunning[profile.app] ~= false and other.app == profile.app and not isDown(states[other.id]) then
          carrying = true
        end
      end
      local last = lastTryFor(memory, key)
      local ready = last == nil or (now - last) >= autoconnect.cooldown(attemptsFor(memory, key))
      if ready and not carrying then
        local reason = appRunning[profile.app] == true and "running beside launchd" or "agent not loaded"
        return { id = profile.id, verb = "load", reason = reason, key = key }
      end
    end
  end

  for _, profile in ipairs(order) do
    -- The connection somebody switched to is wanted whether or not it was ever
    -- marked to autoconnect: the switch is that mark, for this session.
    if (profile.autoconnect or profile.id == preferred) and (pressedFor == nil or profile.id == pressedFor) then
      local state = states[profile.id] or "unknown"

      if worthPressing(state, pressedFor == profile.id) then
        local blocked = false
        if settings.exclusive then
          -- Only something ranked *above* this one may hold it down.
          --
          -- Blocking on any other tunnel made the fallback a dead end: once the
          -- stand-in was up, the connection somebody actually chose could never
          -- be tried again, and the machine stayed on the second choice for as
          -- long as it kept working. A lower-ranked tunnel that is up is exactly
          -- what the supersede rule above takes down once this one arrives.
          local rank = 0
          for position, other in ipairs(order) do
            if other.id == profile.id then
              rank = position
            end
          end
          for position, other in ipairs(order) do
            if other.id ~= profile.id and position < rank and isUp(states[other.id]) then
              blocked = true
            end
          end
        end

        local attempts = attemptsFor(memory, profile.id)
        local last = lastTryFor(memory, profile.id)
        local ready = last == nil or (now - last) >= autoconnect.cooldown(attempts)
        -- A switch still being pressed for retries on its own short cadence and
        -- is not held for a login window: the person asked for exactly that. So
        -- does a connection that was just taken down to renew it.
        local switched = autoconnect.switching(profile.id, context, now)
        local renewing = autoconnect.renewing(profile.id, context, now)
        local pressing = switched or renewing
        if pressing then
          ready = last == nil or (now - last) >= autoconnect.SWITCH_RETRY
        end
        -- Its client has to be there, not one somebody closed on purpose, and
        -- not a window nobody is at the machine to see (ADR 0042).
        local mayStart = autoconnect.mayStartNow(profile, context, now)
        -- Held only for the seconds after a wake or an unlock. Waiting those
        -- out is not failing, so a connection that is due waits for them, and
        -- nothing ranked below it is asked in its place (ADR 0064). A client
        -- that is closed has nothing to wait for.
        local settles = autoconnect.mayStart(profile, context)
          and backends.pressesInterface(profile)
          and autoconnect.settling(context, now)
        if not blocked and ready and settles then
          return nil
        end

        if not blocked then
          -- The one somebody chose is asked for whenever its own backoff allows
          -- it, however many times it has failed and whatever the stand-in is
          -- doing. Reaching the fallback threshold used to end the matter: past
          -- it, only the fallback was ever considered, so once the stand-in was
          -- up the preferred connection was never tried again and the machine
          -- stayed on second best. A fallback is there to carry traffic while
          -- the preferred one is unavailable, not to replace the preference.
          -- A connection whose own session just ended under somebody using it
          -- has its press (ADR 0056). Its own: the next connection in the
          -- menu that also wants a login is held as before.
          local sessionEnded = endedUnder(context, profile.id)
          if mayStart and ready and (pressing or sessionEnded or not autoconnect.wouldInterrupt(state, context)) then
            return {
              id = profile.id,
              verb = "connect",
              reason = switched and "switch" or renewing and "renew" or "wanted",
            }
          end

          -- Not ready means this one is inside its cooldown, and that gap is
          -- where the stand-in gets its turn. The two therefore alternate, each
          -- on its own backoff, which is what "keep testing back and forth"
          -- amounts to once neither is answering.
          --
          -- Held back for interrupting lands here as well, on purpose: a
          -- stand-in that opens nothing may carry the traffic while the
          -- preferred connection waits for a quiet moment, and the supersede
          -- rule takes the stand-in down again once the preferred one arrives.
          local wantsFallback = settings.fallback and profile.fallback ~= nil and pressedFor == nil
          -- A client that is closed is not going to answer this pass however
          -- many times it has been asked, so its stand-in gets its turn now
          -- rather than after a failure that will never be recorded. Everywhere
          -- else the threshold stands: one real attempt first.
          -- An attempt that reached the client is given time to arrive first,
          -- also when the screen locks meanwhile: that stops the next press,
          -- not the tunnel on its way. A closed client brings up nothing.
          local closed = not autoconnect.mayStart(profile, context)
          local exhausted = not mayStart or attempts >= autoconnect.ATTEMPTS_BEFORE_FALLBACK
          if not closed and arriving(memory, profile.id, now) then
            exhausted = false
          end
          if wantsFallback and exhausted then
            local fallback = store.get(cfg, profile.fallback)
            local fallbackState = states[profile.fallback] or "unknown"
            -- Down, not merely "not up". `unknown` means nobody could read it,
            -- and asking an unreadable connection to connect is the thing
            -- [ADR 0013] says not to do — the rule was stated for the wanted
            -- connection and quietly not applied to its stand-in.
            --
            -- And startable, for the same reasons the preferred one has to be:
            -- a stand-in whose client somebody closed is not a stand-in.
            if
              fallback
              and isDown(fallbackState)
              and not outranked(fallback.id)
              and autoconnect.mayStartNow(fallback, context, now)
            then
              local fallbackAttempts = attemptsFor(memory, profile.fallback)
              local fallbackLast = lastTryFor(memory, profile.fallback)
              local fallbackReady = fallbackLast == nil
                or (now - fallbackLast) >= autoconnect.cooldown(fallbackAttempts)
              -- A stand-in whose own session just ended has its press as well,
              -- autoconnect or not: it was carrying traffic a moment ago.
              local held = not endedUnder(context, profile.fallback)
                and autoconnect.wouldInterrupt(fallbackState, context)
              if fallbackReady and not held then
                return { id = profile.fallback, verb = "connect", reason = "fallback" }
              end
            end
          end
        end
      end
      -- "connecting" and "unknown" are left alone on purpose. Connecting is
      -- already on its way, and asking an unknown connection to connect is how
      -- a probe nobody configured turns into a login prompt every ten seconds.
    end
  end

  return nil
end

return autoconnect
