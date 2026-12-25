--- What is running right now, so the menu bar can say so.
---
--- A count, because two jobs overlap all the time here — a click that opens an
--- app's window while the timer reads the state — and the first to finish must
--- not clear the mark while the second is still going.
---
--- A deadline as well, because a finish lost to an error somewhere else would
--- otherwise leave the mark up for the rest of the session. Past its deadline a
--- job is assumed gone and the icon goes back to reporting what it knows: a
--- mark that heals itself beats one that has to be believed.
---
--- No timers and no Hammerspoon. `now` is passed in, the same way
--- `autoconnect.plan` gets it.

local work = {}

--- How long one job may hold the mark before it is assumed lost. Long enough
--- for the slowest thing here — opening an app's window and clicking a row in
--- it — and short enough that a lost job is a blip rather than a permanent
--- spinner.
work.LIFETIME = 20

--- When to look again once the Mac wakes, and which of those looks may start
--- something.
---
--- Waking is not a network. Wi-Fi associates seconds after the screen comes
--- back, so a single read at the moment of the wake event reads a machine with
--- no route, reports every tunnel as down, and spends an autoconnect attempt on
--- a connection that could not possibly have come up. The early looks therefore
--- only report; the one allowed to bring a tunnel up happens once there is
--- something to bring it up over.
work.WAKE_READS = {
  { after = 2 },
  { after = 6 },
  { after = 15, autoconnect = true },
}

--- The looks after an arrival, and which of them may start something.
---
--- After a wake, `WAKE_READS` as they are. An unlock that is an arrival of its
--- own came to a Mac that stayed awake, so the network never went anywhere and
--- the reason for the early looks to only report does not hold. There the looks
--- past `settle` may start something as well. Left to the timer, the first press
--- came whenever its next tick fell, up to an interval later, and three times
--- out of three it fell inside the seconds the client was still waking
--- ([ADR 0064](../../docs/adr/0064-no-press-while-the-client-wakes.md)).
--- @param unlocked boolean whether the arrival is an unlock
--- @param settle number seconds after the arrival in which nothing is pressed
--- @return table list of { after = seconds, autoconnect = boolean }
function work.arrivalReads(unlocked, settle)
  local reads = {}
  for _, read in ipairs(work.WAKE_READS) do
    local late = unlocked == true and type(settle) == "number" and read.after > settle
    reads[#reads + 1] = { after = read.after, autoconnect = read.autoconnect == true or late }
  end
  return reads
end

--- How long after one fresh start the next one is treated as the same event.
---
--- Long enough to cover `WAKE_READS`, so a wake and the unlock that follows it
--- cannot both run the schedule and both clear the failure record. A second
--- clearing would drop the cooldown that had just been spent, and hand the same
--- connection a second attempt inside the minute it is supposed to wait.
work.FRESH_START_DEBOUNCE = 20

--- Is `now` still inside the window the last fresh start opened?
---
--- The other side of `freshStart`: that one asks whether an event counts as a
--- new arrival, this one whether the arrival is still going on. The reads that
--- follow a wake or an unlock are allowed to put a login window on screen, and
--- one read is too narrow a door for that: if the single read that could act
--- cannot — still connecting, outranked, a probe not settled — the person who
--- just sat down would then wait for a minute of idle they are typing through.
--- A resume after **Disconnect everything** asks the same question over a
--- longer window, which `length` gives (ADR 0041).
--- @param lastAt number|nil when the last fresh start was handled
--- @param now number seconds
--- @param length number|nil seconds the window lasts, FRESH_START_DEBOUNCE if nil
--- @return boolean
function work.withinFreshStart(lastAt, now, length)
  if type(lastAt) ~= "number" or type(now) ~= "number" then
    return false
  end
  local since = now - lastAt
  return since >= 0 and since < (length or work.FRESH_START_DEBOUNCE)
end

--- How long after an arrival press that found nothing to press a menu-bar item
--- coming back may reopen the arrival window.
work.ARRIVAL_RETRY = 600

--- Does a client's menu-bar item coming back reopen the arrival window?
---
--- After a wake a menu-bar manager can hold the item off screen, and the one
--- press the arrival allows then finds nothing to press. Measured on
--- 14.12.2026: GlobalProtect's item was gone from the unlock at 08:57:16 until
--- the manager was restarted at 08:59:10, the press at 08:57:20 failed, and the
--- tunnel stayed down while somebody typed, because the window was spent. The
--- item coming back is the moment that press can work, so it gets another one.
--- Only for a while: an item that comes back hours later is not the arrival.
--- @param failedAt number|nil when the arrival press found nothing to press
--- @param now number seconds
--- @return boolean
function work.reopensArrival(failedAt, now)
  if type(failedAt) ~= "number" or type(now) ~= "number" then
    return false
  end
  local since = now - failedAt
  return since >= 0 and since < work.ARRIVAL_RETRY
end

--- Is this wake or unlock far enough from the last one to count as its own
--- fresh start?
---
--- Waking a locked Mac produces both events, seconds apart, in whichever order
--- the person types their password. They are one arrival and are worth one
--- schedule.
---
--- A sleep since the last one always makes a new arrival. An unlock without a
--- sleep runs its looks without the busy mark, and a sleep a few seconds later
--- would otherwise be swallowed by the debounce: the wake would schedule no
--- looks of its own, and the mark could show the tunnel from before the sleep
--- (ADR 0063).
--- @param lastAt number|nil when the last fresh start was handled
--- @param now number seconds
--- @param slept boolean|nil whether the Mac slept since then
--- @return boolean
function work.freshStart(lastAt, now, slept)
  if slept then
    return true
  end
  if type(lastAt) ~= "number" or type(now) ~= "number" then
    return true
  end
  local since = now - lastAt
  -- A clock that has gone backwards is not twenty seconds of quiet. `os.time`
  -- is wall clock, and a correction across a wake is exactly the moment this is
  -- asked, so a negative reading answers yes rather than suppressing a wake for
  -- however far back the clock jumped.
  if since < 0 then
    return true
  end
  return since >= work.FRESH_START_DEBOUNCE
end

--- How many of the timer's reads may be missing before the states shown count
--- as old. Three: a read can take a few seconds, and two late ones are not yet
--- a sleep.
work.READS_MISSED = 3

--- Do the looks after an arrival hold the busy mark?
---
--- They do after a sleep: the last read is from before it, a tunnel does not
--- survive one, and the mark should not claim a connection nobody has seen
--- since. They do not after an unlock the Mac stayed awake through. The timer
--- kept reading while the screen was locked, so what the mark shows is ten
--- seconds old at most. Covering it with the busy mark for the next quarter
--- minute showed an empty padlock over a tunnel that had been up the whole
--- time (ADR 0063). A last read older than a few intervals
--- counts as a sleep, whatever the events said, because a timer that did not
--- run read nothing.
--- @param slept boolean whether the Mac went to sleep since the last arrival
--- @param lastReadAt number|nil when the states were last read
--- @param now number seconds
--- @param interval number|nil seconds between the timer's reads
--- @return boolean
function work.arrivalHoldsMark(slept, lastReadAt, now, interval)
  if slept then
    return true
  end
  if type(lastReadAt) ~= "number" or type(now) ~= "number" then
    return true
  end
  local since = now - lastReadAt
  return since < 0 or since > work.READS_MISSED * (interval or 10)
end

--- @return table owned by the caller, passed back to every function here
function work.new()
  return { count = 0 }
end

--- Claim the mark for one job.
--- @param state table|nil
--- @param now number seconds
--- @param lifetime number|nil seconds, defaults to work.LIFETIME
--- @return table|nil state
function work.begin(state, now, lifetime)
  if not state then
    return nil
  end
  state.count = (state.count or 0) + 1
  state.deadline = math.max(state.deadline or 0, now + (lifetime or work.LIFETIME))
  return state
end

--- Release it again. Never below zero: a finish without a begin is a bug in the
--- caller, and a negative count would swallow the next real job.
--- @param state table|nil
--- @return table|nil state
function work.finish(state)
  if not state then
    return nil
  end
  state.count = math.max((state.count or 0) - 1, 0)
  if state.count == 0 then
    state.deadline = nil
  end
  return state
end

--- Whether anything is running. Asking is what expires a job that never
--- finished, so this is the one place the state can go back to idle on its own.
--- @param state table|nil
--- @param now number seconds
--- @return boolean
function work.busy(state, now)
  if not state or (state.count or 0) <= 0 then
    return false
  end
  if state.deadline and now >= state.deadline then
    state.count = 0
    state.deadline = nil
    return false
  end
  return true
end

--- How long a panel left open by a press is still vpnbar's to close. Past it,
--- an open panel is more likely one somebody opened.
work.PANEL_LEFT_OPEN = 120

--- What to do about a panel a press left open, because closing it at once
--- could have closed the login the press asked for
--- ([ADR 0057](../../docs/adr/0057-connect-without-the-menu-bar-item.md)).
--- @param left table { wanted = "connect"|"disconnect", at = seconds }
--- @param state string|nil the connection now
--- @param now number seconds
--- @return string|nil "close", "forget" when it is too late to say whose it is,
---   nothing while the press is still under way
function work.panelSettled(left, state, now)
  local age = now - left.at
  if age < 0 or age >= work.PANEL_LEFT_OPEN then
    return "forget"
  end
  if left.wanted == "connect" then
    return state == "connected" and "close" or nil
  end
  return (state == "disconnected" or state == "login") and "close" or nil
end

--- A function that runs `body` and hands an error to `report` instead of
--- raising it.
---
--- Hammerspoon stops a repeating timer for good the first time its callback
--- raises, and says so nowhere but the console, which forgets. Measured on
--- 13.12.2026: the ten-second check had stopped at some point before the
--- console's oldest line, and GlobalProtect dropped three times in two days
--- with nobody asking it back. Every reconnect came from a wake or an unlock,
--- which go through timers of their own
--- ([ADR 0053](../../docs/adr/0053-a-check-that-fails-once-keeps-checking.md)).
---
--- The traceback comes along, because "attempt to index a nil value" without a
--- line number is the reason the error that stopped that timer is still
--- unknown. A `report` that raises in turn is swallowed: the caller is a timer,
--- and the whole point is that it keeps running.
--- @param body function
--- @param report function called with the error and its traceback
--- @return function returning true when `body` finished and false when it raised
function work.guarded(body, report)
  return function(...)
    -- `tostring` before the traceback: given a table, `debug.traceback` hands
    -- it back unchanged, and the line it was raised on is lost.
    local ok, err = xpcall(body, function(raised)
      return debug.traceback(tostring(raised), 2)
    end, ...)
    if not ok then
      pcall(report, err)
    end
    return ok
  end
end

return work
