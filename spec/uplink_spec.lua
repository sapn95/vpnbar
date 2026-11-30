local store = require("vpnbar.store")
local uplink = require("vpnbar.uplink")

local function config(profiles)
  return assert(store.normalise({ profiles = profiles }))
end

local GP = { id = "gp", name = "GP", backend = "scutil", service = "gp", autoconnect = true }
local AWS = { id = "aws", name = "AWS", backend = "scutil", service = "aws" }

describe("uplink.parse", function()
  it("takes the one word the command prints", function()
    assert.equals("offline", uplink.parse("offline\n"))
    assert.equals("reachable", uplink.parse("  reachable  "))
    assert.equals("nogateway", uplink.parse("nogateway"))
  end)

  it("takes nothing it does not know what to say about", function()
    -- `unknown` is curl missing: a question nobody could ask.
    assert.is_nil(uplink.parse("unknown\n"))
    assert.is_nil(uplink.parse("usage: vpnbar start|stop\n"))
    assert.is_nil(uplink.parse(""))
    assert.is_nil(uplink.parse(nil))
  end)
end)

describe("uplink.needed", function()
  it("asks while a tunnel is wanted and none is up", function()
    assert.is_true(uplink.needed(config({ GP, AWS }), { gp = "connecting", aws = "disconnected" }))
    assert.is_true(uplink.needed(config({ GP }), {}))
  end)

  it("does not ask while any tunnel is up", function()
    -- Up means an internet that answers, whichever tunnel it is.
    assert.is_false(uplink.needed(config({ GP, AWS }), { gp = "disconnected", aws = "connected" }))
  end)

  it("does not ask when nobody wants a tunnel", function()
    assert.is_false(uplink.needed(config({ AWS }), { aws = "disconnected" }))
  end)

  it("counts the connection somebody switched to as wanted", function()
    assert.is_true(uplink.needed(config({ AWS }), { aws = "disconnected" }, "aws"))
  end)

  it("does not ask while everything was disconnected on purpose", function()
    assert.is_false(uplink.needed(config({ GP }), { gp = "disconnected" }, nil, true))
  end)
end)

describe("uplink.due", function()
  it("asks at once the first time", function()
    assert.is_true(uplink.due({}, 1000))
    assert.is_true(uplink.due(nil, 1000))
  end)

  it("waits EVERY seconds between questions", function()
    assert.is_false(uplink.due({ at = 1000 }, 1000 + uplink.EVERY - 1))
    assert.is_true(uplink.due({ at = 1000 }, 1000 + uplink.EVERY))
  end)

  it("asks again after a clock that went backwards", function()
    assert.is_true(uplink.due({ at = 1000 }, 900))
  end)
end)

describe("uplink.record", function()
  it("says an outage once, from the second answer in a row", function()
    local memory = {}
    assert.is_nil(uplink.record(memory, "offline", 1000))
    assert.equals("lost", uplink.record(memory, "offline", 1030))
    assert.is_nil(uplink.record(memory, "offline", 1060))
    assert.equals(1000, memory.since)
  end)

  it("says it when it ends", function()
    local memory = {}
    uplink.record(memory, "offline", 1000)
    assert.equals("back", uplink.record(memory, "reachable", 1030))
    assert.is_nil(memory.state)
    assert.is_nil(uplink.record(memory, "reachable", 1060))
  end)

  it("counts a change of kind as the same outage", function()
    -- A portal that lets go and leaves a network with nothing behind it is
    -- one stretch without an internet, said once.
    local memory = {}
    uplink.record(memory, "portal", 1000)
    assert.equals("lost", uplink.record(memory, "offline", 1030))
    assert.equals("offline", memory.state)
    assert.equals(1000, memory.since)
  end)

  it("keeps the time and nothing else for a question that could not be asked", function()
    local memory = {}
    uplink.record(memory, "offline", 1000)
    assert.is_nil(uplink.record(memory, nil, 1030))
    assert.equals(1030, memory.at)
    assert.equals("offline", memory.state)
    assert.equals(1, memory.seen)
  end)

  it("says the next outage too", function()
    local memory = {}
    uplink.record(memory, "offline", 1000)
    uplink.record(memory, "offline", 1030)
    uplink.record(memory, "reachable", 1060)
    uplink.record(memory, "offline", 1090)
    assert.equals("lost", uplink.record(memory, "offline", 1120))
  end)
end)

describe("uplink.forget", function()
  it("starts from nothing, so the next need asks at once", function()
    local memory = { at = 1000, state = "offline", seen = 3, said = true, since = 900 }
    uplink.forget(memory)
    assert.same({}, memory)
    assert.is_true(uplink.due(memory, 1001))
  end)
end)

describe("uplink.notice", function()
  it("has a row for every answer that is not the internet", function()
    for answer in pairs(uplink.ANSWERS) do
      local notice = uplink.notice({ state = answer ~= "reachable" and answer or nil })
      if answer == "reachable" then
        assert.is_nil(notice)
      else
        assert.is_string(notice.title)
        assert.is_string(notice.detail)
        assert.is_string(notice.short)
      end
    end
  end)

  it("tells the network apart from the VPN", function()
    local notice = uplink.notice({ state = "offline" })
    assert.matches("No internet", notice.title)
    assert.matches("no client needs a restart", notice.detail)
  end)

  it("says nothing before the first answer", function()
    assert.is_nil(uplink.notice({}))
    assert.is_nil(uplink.notice(nil))
  end)
end)
