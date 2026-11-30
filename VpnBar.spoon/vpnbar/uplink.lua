--- Whether there is an internet behind the network this Mac is on, asked from
--- the menu only while it matters.
---
--- On 30.11.2026 the Wi-Fi this Mac was on lost its uplink for seven minutes.
--- GlobalProtect's tunnel timed out, its reconnects could not reach the
--- gateway, and the menu said what it says about any tunnel that is down. The
--- time went on the VPN, looking for a way to reset it, which is the evening
--- ADR 0044 describes a second time: `vpnbar doctor` had the answer, and nobody
--- runs a doctor while the fault looks like the VPN.
---
--- So the menu asks the doctor's question, through the doctor's code
--- (`vpnbar uplink`), but only while a tunnel is wanted and none is up, and at
--- most once every `EVERY` seconds
--- ([ADR 0052](../../docs/adr/0052-the-menu-says-when-there-is-no-internet.md)).
---
--- Everything here is pure. Running the command is the adapter's.

local store = require("vpnbar.store")

local uplink = {}

--- Seconds between two questions while one is wanted.
---
--- The answer changes on the scale of a train leaving a tunnel, not of a
--- refresh, and each question costs up to a few seconds of `dig` and `curl`.
uplink.EVERY = 30

--- Seconds after which a question that never reported back is given up on.
---
--- The command gives each of its questions three seconds, and asks at most a
--- handful, so half a minute is far past any run that is working.
uplink.STALE = 30

--- The answers `vpnbar uplink` gives that this module knows what to say about.
--- `unknown`, which is curl missing, is deliberately not one: a question that
--- could not be asked says nothing about the network.
uplink.ANSWERS = {
  reachable = true,
  portal = true,
  offline = true,
  unresolved = true,
  nogateway = true,
}

local NOTICES = {
  offline = {
    title = "No internet on this network",
    detail = "The network is joined and nothing behind it answers."
      .. " The tunnels come back on their own once it does: no client needs a restart or a reset.",
    short = "The tunnels come back on their own once it returns.",
  },
  portal = {
    title = "A captive portal holds this network",
    detail = "Something answers for the internet, and it is not the internet."
      .. " Open a browser and sign in; the tunnels come up after that.",
    short = "Open a browser and sign in.",
  },
  unresolved = {
    title = "No name resolves on this Mac",
    detail = "The network's own resolver answers, or could not be asked, and the ones this Mac uses do not."
      .. " A tunnel that went down may have left its resolvers behind: vpnbar doctor says which.",
    short = "vpnbar doctor says why.",
  },
  nogateway = {
    title = "No network",
    detail = "Nothing is routed off this Mac. Join a Wi-Fi or plug in a cable.",
    short = "Join a Wi-Fi or plug in a cable.",
  },
}

--- The one word `vpnbar uplink` printed, or nil for anything else.
--- @param output string|nil
--- @return string|nil
function uplink.parse(output)
  if type(output) ~= "string" then
    return nil
  end
  local word = output:match("^%s*(%a+)%s*$")
  if word and uplink.ANSWERS[word] then
    return word
  end
  return nil
end

--- Is the question worth asking now?
---
--- Only while a tunnel is wanted and none is up. A tunnel that is up is an
--- internet that answers, and one nobody wants is nobody's question. A pause
--- from **Disconnect everything** is a decision that no tunnel is wanted.
--- @param cfg table
--- @param states table map of id to state
--- @param preferred string|nil the id somebody switched to
--- @param paused boolean|nil
--- @return boolean
function uplink.needed(cfg, states, preferred, paused)
  if paused then
    return false
  end
  states = states or {}
  local wanted = false
  for _, profile in ipairs(store.list(cfg, true)) do
    if states[profile.id] == "connected" then
      return false
    end
    if profile.autoconnect or (preferred ~= nil and profile.id == preferred) then
      wanted = true
    end
  end
  return wanted
end

--- Has the last question been long enough ago?
--- @param memory table|nil
--- @param now number
--- @return boolean
function uplink.due(memory, now)
  if type(memory) ~= "table" or type(memory.at) ~= "number" then
    return true
  end
  local since = now - memory.at
  return since < 0 or since >= uplink.EVERY
end

--- Keep an answer, and say whether it is news.
---
--- `lost` comes once per outage, from the second answer in a row that is not
--- `reachable`: one failed question can be a blip, two thirty seconds apart
--- are not. `back` comes when an outage that was recorded ends.
--- @param memory table updated in place
--- @param answer string|nil from `uplink.parse`; nil changes nothing but the time
--- @param now number
--- @return string|nil "lost", "back" or nil
function uplink.record(memory, answer, now)
  memory.at = now
  if answer == nil then
    return nil
  end
  if answer == "reachable" then
    local was = memory.state
    memory.state, memory.since, memory.seen, memory.said = nil, nil, 0, nil
    return was and "back" or nil
  end
  memory.since = memory.since or now
  memory.state = answer
  memory.seen = (memory.seen or 0) + 1
  if memory.seen >= 2 and not memory.said then
    memory.said = true
    return "lost"
  end
  return nil
end

--- Forget everything, for when the question stops being needed: a tunnel came
--- up, or nobody wants one. The next time it is needed it is asked at once.
--- @param memory table
function uplink.forget(memory)
  for key in pairs(memory) do
    memory[key] = nil
  end
end

--- What the menu says about the last answer, or nil when there is nothing to
--- say. Shown from the first answer on, because the menu is opened by somebody
--- who is already wondering.
--- @param memory table|nil
--- @return table|nil { title, detail, short }
function uplink.notice(memory)
  if type(memory) ~= "table" or memory.state == nil then
    return nil
  end
  return NOTICES[memory.state]
end

return uplink
