local autoconnect = require("vpnbar.autoconnect")
local store = require("vpnbar.store")

--- Two connections: `aws` wants to come up on its own and falls back to `alt`.
local function config(overrides)
  local primary = {
    id = "aws",
    name = "AWS",
    backend = "scutil",
    service = "AWS",
    autoconnect = true,
    fallback = "alt",
    order = 10,
  }
  for key, value in pairs(overrides or {}) do
    primary[key] = value
  end
  return assert(store.normalise({
    profiles = { primary, { id = "alt", name = "Alt", backend = "scutil", service = "Alt", order = 20 } },
  }))
end

describe("autoconnect.plan", function()
  it("asks for the connection somebody chose when it is down", function()
    local plan = autoconnect.plan(config(), { aws = "disconnected" }, {}, 1000)
    assert.same({ id = "aws", verb = "connect", reason = "wanted" }, plan)
  end)

  it("does nothing when it is already up", function()
    assert.is_nil(autoconnect.plan(config(), { aws = "connected" }, {}, 1000))
  end)

  it("does not interrupt a connection that is on its way", function()
    assert.is_nil(autoconnect.plan(config(), { aws = "connecting" }, {}, 1000))
  end)

  it("leaves an unreadable state alone rather than asking it to connect", function()
    -- Otherwise a probe nobody configured becomes a login prompt every tick.
    assert.is_nil(autoconnect.plan(config(), { aws = "unknown" }, {}, 1000))
  end)

  --- The connection a switch is pressing for, at a moment inside its patience.
  local function pressingFor(id, since)
    return { preferred = id, switching = { id = id, since = since or 1000 } }
  end

  it("presses a state nobody could read when somebody asked for it by hand", function()
    -- Measured 2026-10-30: the AWS client changed what it writes to its log,
    -- every reading came back `unknown`, and *Switch to* pressed once and then
    -- sat silent for its whole ten minutes. A person standing there having
    -- said "this one, now" is the one case worth pressing an unreadable
    -- connection for.
    local plan = autoconnect.plan(config(), { aws = "unknown" }, {}, 1000, pressingFor("aws"))
    -- `switch` rather than `wanted`, so the log says which rule pressed.
    assert.same({ id = "aws", verb = "connect", reason = "switch" }, plan)
  end)

  it("goes on pressing it at the switch's own cadence", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    assert.is_nil(autoconnect.plan(config(), { aws = "unknown" }, memory, 1000 + 5, pressingFor("aws")))
    local ready = 1000 + autoconnect.SWITCH_RETRY
    assert.same(
      { id = "aws", verb = "connect", reason = "switch" },
      autoconnect.plan(config(), { aws = "unknown" }, memory, ready, pressingFor("aws"))
    )
  end)

  it("stops pressing it once the switch has run out of patience", function()
    local late = 1000 + autoconnect.SWITCH_PATIENCE
    assert.is_nil(autoconnect.plan(config(), { aws = "unknown" }, {}, late, pressingFor("aws")))
  end)

  it("does not unlock an unreadable connection a switch is not for", function()
    -- The switch is for `alt`, so `aws` is still the unreadable one nobody
    -- asked about.
    local context = { preferred = "alt", switching = { id = "alt", since = 1000 } }
    assert.is_nil(autoconnect.plan(config(), { aws = "unknown", alt = "connected" }, {}, 1000, context))
  end)

  it("leaves it alone when a preference stands without a switch behind it", function()
    -- `preferred` outlives the ten minutes; the pressing does not.
    assert.is_nil(autoconnect.plan(config(), { aws = "unknown" }, {}, 1000, { preferred = "aws" }))
  end)

  it("ignores a connection that was not asked to autoconnect", function()
    assert.is_nil(autoconnect.plan(config({ autoconnect = false }), { aws = "disconnected" }, {}, 1000))
  end)

  it("brings a protected connection UP, which is the direction protection allows", function()
    -- A tunnel that must stay up is exactly the one worth bringing up on its
    -- own. Protection points at taking one down, not at starting it.
    local cfg = config()
    cfg.profiles[1].protected = true
    local plan = autoconnect.plan(cfg, { aws = "disconnected" }, {}, 1000)
    assert.same({ id = "aws", verb = "connect", reason = "wanted" }, plan)
  end)
end)

describe("autoconnect, the cooldown", function()
  it("waits before asking the same connection again", function()
    local memory = {}
    local states = { aws = "disconnected" }
    assert.is_truthy(autoconnect.plan(config(), states, memory, 1000))
    autoconnect.remember(memory, "aws", 1000)
    assert.is_nil(autoconnect.plan(config(), states, memory, 1030))
    assert.is_truthy(autoconnect.plan(config(), states, memory, 1000 + autoconnect.COOLDOWN))
  end)

  it("starts again from nothing once the connection comes up", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.plan(config(), { aws = "connected" }, memory, 2000)
    assert.equals(0, memory.aws.attempts)
    assert.is_nil(memory.aws.lastTry)
  end)

  -- `started` is not a failure record. It is the answer to whether this menu is
  -- allowed to close the tunnel again, and clearing it would leave a stand-in
  -- running with nothing willing to take it down.
  it("remembers that it started it, even after it has arrived", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.plan(config(), { aws = "connected" }, memory, 2000)
    assert.is_true(memory.aws.started)
  end)

  -- The fallback is connected *by* autoconnect without being marked for it, so
  -- a rule that only cleared profiles carrying the flag never cleared the one
  -- connection whose record was guaranteed to keep growing.
  it("clears the record of a fallback that came up, though it autoconnects nothing", function()
    local cfg = assert(store.normalise({
      profiles = {
        { id = "aws", name = "AWS", backend = "scutil", service = "a", autoconnect = true, fallback = "alt" },
        { id = "alt", name = "Alt", backend = "scutil", service = "b" },
      },
    }))
    local memory = {}
    for _ = 1, 5 do
      autoconnect.remember(memory, "alt", 1000)
    end
    autoconnect.plan(cfg, { aws = "disconnected", alt = "connected" }, memory, 2000)
    assert.equals(0, memory.alt.attempts, "a fallback that arrived starts its next backoff from the bottom")
  end)

  it("can be told to forget everything, for a wake or a new network", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.remember(memory, "alt", 1000)
    autoconnect.forget(memory)
    assert.same({}, memory)
  end)
end)

describe("autoconnect, the fallback", function()
  local function afterAttempts(n, at)
    local memory = {}
    for _ = 1, n do
      autoconnect.remember(memory, "aws", at)
    end
    return memory
  end

  it("asks for the wanted one first, before it has failed at all", function()
    assert.same(
      { id = "aws", verb = "connect", reason = "wanted" },
      autoconnect.plan(config(), { aws = "disconnected" }, {}, 1000)
    )
  end)

  -- One failure is enough to try the other one, and the stand-in gets its turn
  -- inside the gap the failure bought. `at = 1000` with `now = 1000` is the
  -- wanted connection mid-cooldown, which is the only moment a fallback is the
  -- right answer: while the preferred one is ready, the preferred one is asked.
  it("waits after a clicked Connect, and does not reach for the fallback", function()
    -- A click is not a failure. Counted as one, the stand-in was pressed on the
    -- next pass, ten seconds after somebody asked for the wanted one.
    local memory = {}
    autoconnect.clicked(memory, "aws", 1000)
    assert.is_nil(autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, memory, 1010))
    assert.same(
      { id = "aws", verb = "connect", reason = "wanted" },
      autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, memory, 1000 + autoconnect.COOLDOWN)
    )
  end)

  it("gives a clicked Connect its minute even after an earlier failure", function()
    local memory = afterAttempts(1, 0)
    autoconnect.clicked(memory, "aws", 1000)
    assert.is_nil(autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, memory, 1010))
    assert.is_not_nil(
      autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, memory, 1000 + autoconnect.COOLDOWN)
    )
  end)

  it("tries again a minute after a click, not after the backoff it had earned", function()
    -- Eight failures are a fifteen-minute wait. A click is a fresh try.
    local memory = afterAttempts(8, 0)
    autoconnect.clicked(memory, "aws", 1000)
    assert.same(
      { id = "aws", verb = "connect", reason = "wanted" },
      autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, memory, 1000 + autoconnect.COOLDOWN)
    )
  end)

  it("reaches for the fallback after a single failure", function()
    local plan =
      autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, afterAttempts(1, 1000), 1000)
    assert.same({ id = "alt", verb = "connect", reason = "fallback" }, plan)
  end)

  -- "Keep testing back and forth until one of them works again."
  --
  -- The earlier version of this only checked that each id turned up somewhere,
  -- which it did: the wanted one on the first pass and the stand-in ever after.
  -- That is not alternating, and the weak assertion is what let the real
  -- behaviour through — the preferred connection was abandoned for good the
  -- moment it hit the fallback threshold.
  it("alternates between the two for as long as both keep failing", function()
    local memory, asked, now = {}, {}, 1000
    for _ = 1, 12 do
      local plan = autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, memory, now)
      if plan then
        asked[#asked + 1] = plan.id
        autoconnect.remember(memory, plan.id, now)
      end
      now = now + 30
    end
    assert.is_true(#asked >= 6, "it never stops asking")

    local wanted, stand_in = 0, 0
    for _, id in ipairs(asked) do
      if id == "aws" then
        wanted = wanted + 1
      else
        stand_in = stand_in + 1
      end
    end
    assert.is_true(wanted >= 2, "the chosen one is asked again, not abandoned: " .. table.concat(asked, " "))
    assert.is_true(stand_in >= 2, "and so is the stand-in: " .. table.concat(asked, " "))
  end)

  it("goes on asking for the wanted one even while the stand-in is up", function()
    local plan = autoconnect.plan(config(), { aws = "disconnected", alt = "connected" }, {}, 1e6)
    assert.same({ id = "aws", verb = "connect", reason = "wanted" }, plan)
  end)

  it("asks the wanted one rather than the stand-in whenever it is ready", function()
    local plan = autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, afterAttempts(5, 0), 1e6)
    assert.equals("aws", plan.id, "ready beats any number of past failures")
  end)

  it("does not fall back to something that is already up", function()
    local memory = afterAttempts(1, 1000)
    local states = { aws = "disconnected", alt = "connected" }
    assert.is_nil(autoconnect.plan(config(), states, memory, 1000))
  end)

  it("does not fall back to something that is already on its way", function()
    local memory = afterAttempts(1, 1000)
    local states = { aws = "disconnected", alt = "connecting" }
    assert.is_nil(autoconnect.plan(config(), states, memory, 1000))
  end)

  -- The rule ADR 0013 states for the wanted connection, which was quietly not
  -- applied to its stand-in: nobody could read it, so nobody should poke it.
  it("does not fall back to something nobody could read", function()
    local memory = afterAttempts(1, 1000)
    assert.is_nil(autoconnect.plan(config(), { aws = "disconnected", alt = "unknown" }, memory, 1000))
    assert.is_nil(autoconnect.plan(config(), { aws = "disconnected" }, memory, 1000))
  end)

  it("may fall back to a protected connection, since that only starts it", function()
    local cfg = config()
    cfg.profiles[2].protected = true
    local memory = afterAttempts(1, 1000)
    local plan = autoconnect.plan(cfg, { aws = "disconnected", alt = "disconnected" }, memory, 1000)
    assert.same({ id = "alt", verb = "connect", reason = "fallback" }, plan)
  end)

  it("keeps asking for the wanted one when there is no fallback at all", function()
    -- Built by hand: a nil in the overrides table is the same as not passing
    -- one, so `config({ fallback = nil })` would still have a fallback.
    local cfg = assert(store.normalise({
      profiles = { { id = "aws", name = "AWS", backend = "scutil", service = "AWS", autoconnect = true } },
    }))
    local memory = afterAttempts(1, 0)
    assert.same(
      { id = "aws", verb = "connect", reason = "wanted" },
      autoconnect.plan(cfg, { aws = "disconnected" }, memory, 1e6)
    )
  end)

  it("respects the fallback's own cooldown", function()
    local memory = afterAttempts(1, 1000)
    autoconnect.remember(memory, "alt", 1000)
    assert.is_nil(autoconnect.plan(config(), { aws = "disconnected", alt = "disconnected" }, memory, 1010))
  end)
end)

describe("autoconnect.cooldown", function()
  it("waits the plain cooldown before the first retry", function()
    assert.equals(autoconnect.COOLDOWN, autoconnect.cooldown(0))
    assert.equals(autoconnect.COOLDOWN, autoconnect.cooldown(nil))
    assert.equals(autoconnect.COOLDOWN, autoconnect.cooldown(1))
  end)

  it("doubles the gap for each failure after that", function()
    assert.equals(autoconnect.COOLDOWN * 2, autoconnect.cooldown(2))
    assert.equals(autoconnect.COOLDOWN * 4, autoconnect.cooldown(3))
    assert.equals(autoconnect.COOLDOWN * 8, autoconnect.cooldown(4))
  end)

  it("stops growing at the ceiling and stays there", function()
    assert.equals(autoconnect.COOLDOWN_CEILING, autoconnect.cooldown(50))
    assert.equals(autoconnect.COOLDOWN_CEILING, autoconnect.cooldown(5000))
  end)

  it("never answers 'stop', because there is no such answer", function()
    for _, attempts in ipairs({ 0, 1, 7, 100, 10000 }) do
      local wait = autoconnect.cooldown(attempts)
      assert.is_number(wait)
      assert.is_true(wait <= autoconnect.COOLDOWN_CEILING)
    end
  end)
end)

describe("autoconnect, backing off", function()
  -- The rule this replaced stopped after six failures and stayed stopped until
  -- a wake, a click or the connection coming up. A locked screen is none of
  -- those, so an always-on VPN stayed down with nothing trying to fix it.
  it("keeps asking however many times it has failed, given long enough", function()
    local memory = {}
    for _ = 1, 40 do
      autoconnect.remember(memory, "aws", 0)
      autoconnect.remember(memory, "alt", 0)
    end
    assert.is_truthy(autoconnect.plan(config(), { aws = "disconnected" }, memory, 100000))
  end)

  it("holds off inside the backed-off gap rather than hammering", function()
    local memory = {}
    for _ = 1, 40 do
      autoconnect.remember(memory, "aws", 1000)
      autoconnect.remember(memory, "alt", 1000)
    end
    assert.is_nil(autoconnect.plan(config(), { aws = "disconnected" }, memory, 1000 + autoconnect.COOLDOWN))
    local ready = 1000 + autoconnect.COOLDOWN_CEILING
    assert.is_truthy(autoconnect.plan(config(), { aws = "disconnected" }, memory, ready))
  end)

  it("starts again at once after being told to forget", function()
    local memory = {}
    for _ = 1, 40 do
      autoconnect.remember(memory, "aws", 0)
    end
    autoconnect.forget(memory)
    assert.is_truthy(autoconnect.plan(config(), { aws = "disconnected" }, memory, 100000))
  end)
end)

describe("autoconnect.reached", function()
  local down = { aws = "disconnected", alt = "disconnected" }

  -- Measured on 2026-12-19: GlobalProtect was pressed at 11:56:43 and up at
  -- 11:57:01. Its fallback was pressed in between, at 11:56:53.
  it("holds the fallback while the connect may still arrive", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.reached(memory, "aws", 1000)
    assert.is_nil(autoconnect.plan(config(), down, memory, 1010))
    assert.is_nil(autoconnect.plan(config(), down, memory, 1000 + autoconnect.ARRIVAL - 1))
    assert.same(
      { id = "alt", verb = "connect", reason = "fallback" },
      autoconnect.plan(config(), down, memory, 1000 + autoconnect.ARRIVAL)
    )
  end)

  it("gives the fallback its turn before the wanted one is due again", function()
    assert.is_true(autoconnect.ARRIVAL < autoconnect.COOLDOWN)
  end)

  it("does not outlive the press it was said for", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.reached(memory, "aws", 1000)
    autoconnect.remember(memory, "aws", 2000)
    assert.equal("alt", autoconnect.plan(config(), down, memory, 2010).id)
  end)

  it("does not hold the fallback for a client that has been closed since", function()
    local cfg = assert(store.normalise({
      profiles = {
        { id = "gp", name = "GP", backend = "globalprotect", app = "GP", autoconnect = true, fallback = "alt" },
        { id = "alt", name = "Alt", backend = "scutil", service = "Alt" },
      },
    }))
    local memory = {}
    autoconnect.remember(memory, "gp", 1000)
    autoconnect.reached(memory, "gp", 1000)
    local states = { gp = "disconnected", alt = "disconnected" }
    assert.is_nil(autoconnect.plan(cfg, states, memory, 1010, { appRunning = { GP = true } }))
    assert.equal("alt", autoconnect.plan(cfg, states, memory, 1010, { appRunning = { GP = false } }).id)
  end)

  it("keeps holding it when the screen locks while the connect is on its way", function()
    local cfg = assert(store.normalise({
      profiles = {
        { id = "gp", name = "GP", backend = "globalprotect", app = "GP", autoconnect = true, fallback = "alt" },
        { id = "alt", name = "Alt", backend = "scutil", service = "Alt" },
      },
    }))
    local memory = {}
    autoconnect.remember(memory, "gp", 1000)
    autoconnect.reached(memory, "gp", 1000)
    local states = { gp = "disconnected", alt = "disconnected" }
    local locked = { locked = true, appRunning = { GP = true } }
    assert.is_nil(autoconnect.plan(cfg, states, memory, 1010, locked))
    assert.equal("alt", autoconnect.plan(cfg, states, memory, 1000 + autoconnect.ARRIVAL, locked).id)
  end)

  it("counts from the press, not from before it", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.reached(memory, "aws", 1008)
    assert.is_nil(autoconnect.plan(config(), down, memory, 1000 + autoconnect.ARRIVAL))
    assert.equal("alt", autoconnect.plan(config(), down, memory, 1008 + autoconnect.ARRIVAL).id)
  end)

  it("marks nothing for a connection nobody asked for", function()
    local memory = {}
    autoconnect.reached(memory, "aws", 1000)
    assert.same({}, memory)
  end)
end)

describe("autoconnect.missed", function()
  local down = { aws = "disconnected", alt = "disconnected" }

  -- Measured on 2026-12-19: a click closed the panel before its Connect was
  -- found, and the next press came 62 seconds later. That one worked.
  it("asks again on the next pass, before the fallback gets a turn", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    assert.is_true(autoconnect.missed(memory, "aws"))
    assert.same({ id = "aws", verb = "connect", reason = "wanted" }, autoconnect.plan(config(), down, memory, 1010))
  end)

  it("gives one quick retry, and then the backoff and the fallback as usual", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.missed(memory, "aws")
    autoconnect.remember(memory, "aws", 1010)
    assert.is_false(autoconnect.missed(memory, "aws"))
    assert.equal("alt", autoconnect.plan(config(), down, memory, 1020).id)
    autoconnect.remember(memory, "alt", 1020)
    assert.is_nil(autoconnect.plan(config(), down, memory, 1010 + autoconnect.COOLDOWN - 1))
    assert.equal("aws", autoconnect.plan(config(), down, memory, 1010 + autoconnect.COOLDOWN).id)
  end)

  it("gives no second one however many attempts follow", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.missed(memory, "aws")
    for at = 1010, 5010, 1000 do
      autoconnect.remember(memory, "aws", at)
      assert.is_false(autoconnect.missed(memory, "aws"))
    end
  end)

  it("gives another one once the connection has been up", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.missed(memory, "aws")
    autoconnect.remember(memory, "aws", 1010)
    autoconnect.succeeded(memory, "aws")
    autoconnect.remember(memory, "aws", 9000)
    assert.is_true(autoconnect.missed(memory, "aws"))
  end)

  it("leaves the turn to the fallback while the retry is held for a login", function()
    local memory = {}
    autoconnect.remember(memory, "aws", 1000)
    autoconnect.missed(memory, "aws")
    local states = { aws = "login", alt = "disconnected" }
    assert.equal("alt", autoconnect.plan(config(), states, memory, 1010, { idle = 2 }).id)
  end)

  it("has nothing to retry for a connection nobody asked for", function()
    local memory = {}
    assert.is_false(autoconnect.missed(memory, "aws"))
    assert.same({}, memory)
  end)
end)

describe("autoconnect, more than one candidate", function()
  it("returns one action at a time, in menu order", function()
    local cfg = assert(store.normalise({
      profiles = {
        { id = "b", name = "B", backend = "scutil", service = "b", autoconnect = true, order = 20 },
        { id = "a", name = "A", backend = "scutil", service = "a", autoconnect = true, order = 10 },
      },
    }))
    local plan = autoconnect.plan(cfg, { a = "disconnected", b = "disconnected" }, {}, 1000)
    assert.equals("a", plan.id)
  end)
end)

describe("autoconnect, two tunnels to the same place", function()
  --- The wanted connection is up, and the stand-in that was started while it
  --- was down is still up beside it.
  local function bothUp()
    local memory = {}
    autoconnect.remember(memory, "alt", 500)
    return memory
  end

  it("takes the stand-in down once the wanted one is up", function()
    local plan = autoconnect.plan(config(), { aws = "connected", alt = "connected" }, bothUp(), 1000)
    assert.same({ id = "alt", verb = "disconnect", reason = "superseded" }, plan)
  end)

  it("leaves a tunnel it did not start alone", function()
    -- Opened by hand: not this function's to close.
    assert.is_nil(autoconnect.plan(config(), { aws = "connected", alt = "connected" }, {}, 1000))
  end)

  it("leaves a stand-in somebody clicked Connect on alone", function()
    -- The click is recorded so the planner does not press a second Connect, and
    -- that record used to say autoconnect had started it.
    local memory = bothUp()
    autoconnect.clicked(memory, "alt", 900)
    assert.is_nil(autoconnect.plan(config(), { aws = "connected", alt = "connected" }, memory, 1000))
  end)

  it("never takes down a protected stand-in", function()
    local cfg = config()
    cfg.profiles[2].protected = true
    assert.is_nil(autoconnect.plan(cfg, { aws = "connected", alt = "connected" }, bothUp(), 1000))
  end)

  it("does nothing while the wanted one is only on its way up", function()
    assert.is_nil(autoconnect.plan(config(), { aws = "connecting", alt = "connected" }, bothUp(), 1000))
  end)

  it("tidies up before it connects anything else", function()
    -- Both rules could fire on the same refresh; taking one down wins, because
    -- the alternative is briefly having three.
    local cfg = assert(store.normalise({
      profiles = {
        {
          id = "aws",
          name = "AWS",
          backend = "scutil",
          service = "AWS",
          autoconnect = true,
          fallback = "alt",
          order = 10,
        },
        { id = "alt", name = "Alt", backend = "scutil", service = "Alt", order = 20 },
        { id = "third", name = "Third", backend = "scutil", service = "T", autoconnect = true, order = 30 },
      },
    }))
    local states = { aws = "connected", alt = "connected", third = "disconnected" }
    assert.equals("disconnect", autoconnect.plan(cfg, states, bothUp(), 1000).verb)
  end)
end)

describe("autoconnect, only one connection at a time", function()
  local function exclusive(cfg)
    return assert(store.setSettings(cfg, { exclusive = true }))
  end

  it("does not start a second tunnel when one is already up", function()
    local cfg = exclusive(assert(store.normalise({
      profiles = {
        { id = "a", name = "A", backend = "scutil", service = "a", order = 10 },
        { id = "b", name = "B", backend = "scutil", service = "b", autoconnect = true, order = 20 },
      },
    })))
    assert.is_nil(autoconnect.plan(cfg, { a = "connected", b = "disconnected" }, {}, 1000))
  end)

  it("does not start one while another is still on its way up", function()
    local cfg = exclusive(assert(store.normalise({
      profiles = {
        { id = "a", name = "A", backend = "scutil", service = "a", order = 10 },
        { id = "b", name = "B", backend = "scutil", service = "b", autoconnect = true, order = 20 },
      },
    })))
    assert.is_nil(autoconnect.plan(cfg, { a = "connecting", b = "disconnected" }, {}, 1000))
  end)

  it("starts it once the other one has gone", function()
    local cfg = exclusive(assert(store.normalise({
      profiles = {
        { id = "a", name = "A", backend = "scutil", service = "a", order = 10 },
        { id = "b", name = "B", backend = "scutil", service = "b", autoconnect = true, order = 20 },
      },
    })))
    local plan = autoconnect.plan(cfg, { a = "disconnected", b = "disconnected" }, {}, 1000)
    assert.equals("b", plan.id)
  end)

  it("takes down any extra, not only a fallback", function()
    local cfg = exclusive(config())
    local memory = {}
    autoconnect.remember(memory, "alt", 500)
    local plan = autoconnect.plan(cfg, { aws = "connected", alt = "connected" }, memory, 1000)
    assert.equals("alt", plan.id)
    assert.equals("supersede", plan.verb)
  end)

  -- Reversed deliberately. One at a time that makes an exception for a tunnel
  -- somebody opened by hand is not one at a time.
  it("takes down an extra nobody's autoconnect started", function()
    local cfg = exclusive(config())
    local plan = autoconnect.plan(cfg, { aws = "connected", alt = "connected" }, {}, 1000)
    assert.equals("alt", plan.id)
    assert.equals("supersede", plan.verb)
  end)

  it("keeps the one ranked highest, and rank is the order in the menu", function()
    local cfg = exclusive(config())
    local plan = autoconnect.plan(cfg, { aws = "connected", alt = "connected" }, {}, 1000)
    assert.equals("alt", plan.id, "aws is ordered first, so alt is the one that goes")

    -- Move the stand-in above it and the answer swaps: this is what Move up does.
    local moved = assert(store.move(cfg, "alt", -1))
    local after = autoconnect.plan(moved, { aws = "connected", alt = "connected" }, {}, 1000)
    assert.equals("aws", after.id, "now aws is the extra one")
  end)

  it("takes down a protected extra, under its own verb", function()
    local cfg = exclusive(assert(store.normalise({
      settings = { exclusive = true },
      profiles = {
        { id = "a", name = "A", backend = "scutil", service = "a", order = 10, autoconnect = true },
        { id = "b", name = "B", backend = "scutil", service = "b", order = 20, protected = true },
      },
    })))
    local plan = autoconnect.plan(cfg, { a = "connected", b = "connected" }, {}, 1000)
    assert.equals("b", plan.id)
    assert.equals("supersede", plan.verb, "never plain disconnect, which protection refuses")
  end)

  it("leaves a protected one alone when it is the one ranked highest", function()
    local cfg = exclusive(assert(store.normalise({
      settings = { exclusive = true },
      profiles = {
        { id = "a", name = "A", backend = "scutil", service = "a", order = 10, protected = true },
      },
    })))
    assert.is_nil(autoconnect.plan(cfg, { a = "connected" }, {}, 1000))
  end)

  it("with exclusive off, a hand-opened tunnel is still nobody's to close", function()
    local plan = autoconnect.plan(config(), { aws = "connected", alt = "connected" }, {}, 1000)
    assert.is_nil(plan)
  end)

  it("is off by default, so an unconfigured menu behaves as before", function()
    local cfg = assert(store.normalise({
      profiles = {
        { id = "a", name = "A", backend = "scutil", service = "a", order = 10 },
        { id = "b", name = "B", backend = "scutil", service = "b", autoconnect = true, order = 20 },
      },
    }))
    assert.is_truthy(autoconnect.plan(cfg, { a = "connected", b = "disconnected" }, {}, 1000))
  end)
end)

describe("autoconnect, a takedown that failed", function()
  local function exclusive(cfg)
    return assert(store.setSettings(cfg, { exclusive = true }))
  end
  local both = { aws = "connected", alt = "connected" }

  it("is asked again after the backoff and not on the next pass", function()
    -- 21.12.2026: the AWS client offered no Disconnect, and was asked eleven
    -- times in 100 seconds, its window brought up for every one.
    local cfg, takedowns = exclusive(config()), {}
    local plan = autoconnect.plan(cfg, both, {}, 1000, { takedowns = takedowns })
    assert.same({ id = "alt", verb = "supersede", reason = "outranked by aws" }, plan)

    autoconnect.takedownFailed(takedowns, "alt", 1000)
    assert.is_nil(autoconnect.plan(cfg, both, {}, 1010, { takedowns = takedowns }))
    assert.is_nil(autoconnect.plan(cfg, both, {}, 1000 + autoconnect.COOLDOWN - 1, { takedowns = takedowns }))
    assert.same(plan, autoconnect.plan(cfg, both, {}, 1000 + autoconnect.COOLDOWN, { takedowns = takedowns }))
  end)

  it("backs off further with every failure, the way a connect does", function()
    local takedowns = {}
    autoconnect.takedownFailed(takedowns, "alt", 1000)
    autoconnect.takedownFailed(takedowns, "alt", 1060)
    assert.equals(2, takedowns.alt.failures)
    assert.is_true(autoconnect.takedownHeld(takedowns, "alt", 1060 + autoconnect.cooldown(2) - 1))
    assert.is_false(autoconnect.takedownHeld(takedowns, "alt", 1060 + autoconnect.cooldown(2)))
  end)

  it("holds only the connection it failed on", function()
    local cfg = exclusive(assert(store.normalise({
      profiles = {
        { id = "a", name = "A", backend = "scutil", service = "a", order = 10 },
        { id = "b", name = "B", backend = "scutil", service = "b", order = 20 },
        { id = "c", name = "C", backend = "scutil", service = "c", order = 30 },
      },
    })))
    local takedowns = {}
    autoconnect.takedownFailed(takedowns, "b", 1000)
    local plan = autoconnect.plan(cfg, { a = "connected", b = "connected", c = "connected" }, {}, 1010, {
      takedowns = takedowns,
    })
    assert.same({ id = "c", verb = "supersede", reason = "outranked by a" }, plan)
  end)

  it("holds a switch's supersede and the stand-in's disconnect as well", function()
    local takedowns = {}
    autoconnect.takedownFailed(takedowns, "aws", 1000)
    local switching = { preferred = "alt", switching = { id = "alt", since = 990 }, takedowns = takedowns }
    assert.is_nil(autoconnect.plan(exclusive(config()), both, {}, 1010, switching))

    local memory = {}
    autoconnect.remember(memory, "alt", 500)
    assert.same(
      { id = "alt", verb = "disconnect", reason = "superseded" },
      autoconnect.plan(config(), both, memory, 1010, {})
    )
    autoconnect.takedownFailed(takedowns, "alt", 1000)
    assert.is_nil(autoconnect.plan(config(), both, memory, 1010, { takedowns = takedowns }))
  end)

  it("is forgotten once the tunnel is down, whoever closed it", function()
    local takedowns = {}
    autoconnect.takedownFailed(takedowns, "alt", 1000)
    autoconnect.takedownFailed(takedowns, "aws", 1000)
    autoconnect.settleTakedowns(takedowns, { alt = "disconnected", aws = "connecting" })
    assert.is_nil(takedowns.alt)
    assert.is_not_nil(takedowns.aws)
  end)

  it("is kept across a read that failed", function()
    -- `unknown` says nothing about the tunnel, so the backoff stands.
    local takedowns = {}
    autoconnect.takedownFailed(takedowns, "alt", 1000)
    autoconnect.settleTakedowns(takedowns, { alt = "unknown" })
    autoconnect.settleTakedowns(takedowns, { alt = "connected" })
    assert.is_true(autoconnect.takedownHeld(takedowns, "alt", 1020))
    assert.equals(1, takedowns.alt.failures)
  end)

  it("does not let the pass it skips start a stand-in that a tunnel outranks", function()
    -- P is down and cooling off, its stand-in F is ranked last, A and B are up
    -- and B's takedown is held. Starting F would add a third tunnel that A
    -- outranks, for the supersede to take down again.
    local cfg = exclusive(assert(store.normalise({
      profiles = {
        { id = "p", name = "P", backend = "scutil", service = "p", order = 10, autoconnect = true, fallback = "f" },
        { id = "a", name = "A", backend = "scutil", service = "a", order = 20 },
        { id = "b", name = "B", backend = "scutil", service = "b", order = 30 },
        { id = "f", name = "F", backend = "scutil", service = "f", order = 40 },
      },
    })))
    local memory, takedowns = {}, {}
    autoconnect.remember(memory, "p", 980)
    autoconnect.takedownFailed(takedowns, "b", 1000)
    local states = { p = "disconnected", a = "connected", b = "connected", f = "disconnected" }
    assert.is_nil(autoconnect.plan(cfg, states, memory, 1010, { takedowns = takedowns }))

    -- The same without B: A alone outranks F, and nothing was held to get here.
    states.b = "disconnected"
    assert.is_nil(autoconnect.plan(cfg, states, memory, 1010, { takedowns = takedowns }))
  end)

  it("still starts a stand-in that outranks the tunnel that is up", function()
    local cfg = exclusive(assert(store.normalise({
      profiles = {
        { id = "p", name = "P", backend = "scutil", service = "p", order = 10, autoconnect = true, fallback = "f" },
        { id = "f", name = "F", backend = "scutil", service = "f", order = 20 },
        { id = "x", name = "X", backend = "scutil", service = "x", order = 30 },
      },
    })))
    local memory = {}
    autoconnect.remember(memory, "p", 980)
    assert.same(
      { id = "f", verb = "connect", reason = "fallback" },
      autoconnect.plan(cfg, { p = "disconnected", f = "disconnected", x = "connected" }, memory, 1010, {})
    )
  end)

  it("does not hold for longer than it earned when the clock went back", function()
    local takedowns = {}
    autoconnect.takedownFailed(takedowns, "alt", 1000)
    assert.is_false(autoconnect.takedownHeld(takedowns, "alt", 900))
    assert.is_false(autoconnect.takedownHeld(nil, "alt", 1000))
  end)
end)

describe("autoconnect, fallbacks switched off", function()
  local function noFallbacks(cfg)
    return assert(store.setSettings(cfg, { fallback = false }))
  end

  it("keeps asking for the connection that was chosen", function()
    local memory = {}
    for _ = 1, autoconnect.ATTEMPTS_BEFORE_FALLBACK do
      autoconnect.remember(memory, "aws", 0)
    end
    local plan = autoconnect.plan(noFallbacks(config()), { aws = "disconnected" }, memory, 1000)
    assert.same({ id = "aws", verb = "connect", reason = "wanted" }, plan)
  end)

  it("never reaches for the fallback, however many times it has failed", function()
    local memory = {}
    for _ = 1, 20 do
      autoconnect.remember(memory, "aws", 0)
    end
    local plan = autoconnect.plan(noFallbacks(config()), { aws = "disconnected" }, memory, 1000)
    assert.equals("aws", plan.id)
  end)
end)

describe("autoconnect, exclusive must not strand the preferred connection", function()
  local function pair()
    return assert(store.normalise({
      settings = { exclusive = true, fallback = true },
      profiles = {
        {
          id = "first",
          name = "First",
          backend = "scutil",
          service = "a",
          order = 10,
          autoconnect = true,
          fallback = "second",
        },
        { id = "second", name = "Second", backend = "scutil", service = "b", order = 20, autoconnect = true },
      },
    }))
  end

  -- Blocking on any other tunnel made the fallback a one-way door: once the
  -- stand-in was up, the connection somebody chose was never tried again.
  it("still asks for the preferred one while the stand-in is up", function()
    local plan = autoconnect.plan(pair(), { first = "disconnected", second = "connected" }, {}, 1e6)
    assert.equals("first", plan.id)
    assert.equals("connect", plan.verb)
  end)

  it("takes the stand-in down once the preferred one has arrived", function()
    local plan = autoconnect.plan(pair(), { first = "connected", second = "connected" }, {}, 1e6)
    assert.equals("second", plan.id)
    assert.equals("supersede", plan.verb)
  end)

  it("is finished once only the preferred one is up", function()
    assert.is_nil(autoconnect.plan(pair(), { first = "connected", second = "disconnected" }, {}, 1e6))
  end)

  it("does not start a lower-ranked one while a higher-ranked one is up", function()
    local plan = autoconnect.plan(pair(), { first = "connected", second = "disconnected" }, {}, 1e6)
    assert.is_nil(plan, "the stand-in has no business starting under a working first choice")
  end)

  it("leaves the preferred one alone while it is on its way up", function()
    assert.is_nil(autoconnect.plan(pair(), { first = "connecting", second = "disconnected" }, {}, 1e6))
  end)

  -- The whole cycle, in the order a machine would actually walk it.
  it("walks from the stand-in back to the preferred one and stops", function()
    local cfg, seen = pair(), {}
    local states = { first = "disconnected", second = "connected" }
    for _ = 1, 4 do
      local plan = autoconnect.plan(cfg, states, {}, 1e6)
      if not plan then
        seen[#seen + 1] = "done"
        break
      end
      seen[#seen + 1] = plan.verb .. " " .. plan.id
      states[plan.id] = plan.verb == "connect" and "connected" or "disconnected"
    end
    assert.same({ "connect first", "supersede second", "done" }, seen)
  end)
end)

describe("autoconnect, an attempt that needs a person waits for one", function()
  local function pair()
    return assert(store.normalise({
      settings = { fallback = true },
      profiles = {
        {
          id = "gp",
          name = "GP",
          backend = "globalprotect",
          app = "GP",
          order = 10,
          autoconnect = true,
          fallback = "aws",
        },
        { id = "aws", name = "AWS", backend = "awsvpn", app = "AWS", row = "w", order = 20 },
      },
    }))
  end
  local down = { gp = "disconnected", aws = "disconnected" }
  local wants = { gp = "login", aws = "login" }
  local active = { idle = 3, fresh = false, locked = false }
  local quiet = { idle = 60, fresh = false, locked = false }
  local arrived = { idle = 0, fresh = true, locked = false }
  local locked = { idle = 9999, fresh = false, locked = true }

  -- The case autoconnect exists for. A session that is still good reconnects
  -- without a window, and holding that would be holding the one thing that
  -- keeps an always-on VPN always on.
  it("never holds a silent reconnect, however active the person", function()
    assert.equals("gp", autoconnect.plan(pair(), down, {}, 1e6, active).id)
  end)

  it("holds a press into a locked screen, where no window is drawn", function()
    -- Measured on 2026-10-15: twenty presses between 18:21 and 22:33, every one
    -- answered `GlobalProtect offers no "connect" right now`, and the lock log
    -- says `locked` across the whole window ([ADR 0042]).
    assert.is_nil(autoconnect.plan(pair(), down, {}, 1e6, locked))
  end)

  it("still reconnects a connection a command can reach while locked", function()
    -- The case autoconnect exists for. `scutil --nc start` runs whether or not
    -- anybody is at the machine.
    local service = assert(store.normalise({
      profiles = { { id = "s", name = "S", backend = "scutil", service = "S", autoconnect = true } },
    }))
    assert.equals("s", autoconnect.plan(service, { s = "disconnected" }, {}, 1e6, locked).id)
  end)

  it("holds a connect that needs a login while somebody is typing", function()
    assert.is_nil(autoconnect.plan(pair(), wants, {}, 1e6, active))
  end)

  it("makes it after a minute of quiet", function()
    assert.equals("gp", autoconnect.plan(pair(), wants, {}, 1e6, quiet).id)
  end)

  -- GlobalProtect's gateway ends a session after twelve hours, under somebody
  -- working, and the cookie usually still logs it back in (ADR 0056).
  it("makes it at once for a connection whose own session just ended", function()
    local dropped = { idle = 3, fresh = false, locked = false, sessionEnded = { gp = 1e6 } }
    assert.equals("gp", autoconnect.plan(pair(), wants, {}, 1e6, dropped).id)
  end)

  it("gives that press to the connection that dropped, not to the first in the menu", function()
    local cfg = pair()
    cfg.profiles[2].autoconnect = true
    local dropped = { idle = 3, fresh = false, locked = false, sessionEnded = { aws = 1e6 } }
    assert.equals("aws", autoconnect.plan(cfg, wants, {}, 1e6, dropped).id)
  end)

  it("gives it to a stand-in whose own session ended, autoconnect or not", function()
    -- gp mid-cooldown after a failure, aws its fallback with autoconnect off.
    local memory = { gp = { attempts = 1, lastTry = 1e6, started = true } }
    local dropped = { idle = 3, fresh = false, locked = false, sessionEnded = { aws = 1e6 } }
    assert.is_nil(autoconnect.plan(pair(), wants, memory, 1e6, active))
    assert.equals("aws", autoconnect.plan(pair(), wants, memory, 1e6, dropped).id)
  end)

  it("does not give it on a locked screen", function()
    local dropped = { idle = 9999, fresh = false, locked = true, sessionEnded = { gp = 1e6 } }
    assert.is_nil(autoconnect.plan(pair(), wants, {}, 1e6, dropped))
  end)

  -- The person has just arrived. A login window then is what they came for.
  it("makes it at once on the read that follows a wake or an unlock", function()
    assert.equals("gp", autoconnect.plan(pair(), wants, {}, 1e6, arrived).id)
  end)

  -- Idle only grows on a locked screen, and every one of those windows would
  -- open in front of an empty chair.
  it("holds it on a locked screen, whatever the idle time says", function()
    assert.is_nil(autoconnect.plan(pair(), wants, {}, 1e6, locked))
  end)

  it("holds it on a locked screen even inside the arrival window", function()
    assert.is_nil(autoconnect.plan(pair(), wants, {}, 1e6, { idle = 0, fresh = true, locked = true }))
  end)

  it("holds the fallback by the same rule", function()
    local memory = { gp = { attempts = 1, lastTry = 1e6, started = true } }
    assert.is_nil(autoconnect.plan(pair(), wants, memory, 1e6, active), "gp mid-cooldown, aws needs a login")
    assert.equals("aws", autoconnect.plan(pair(), wants, memory, 1e6, quiet).id)
  end)

  -- A stand-in that opens nothing may carry the traffic while the preferred
  -- connection waits for a person.
  it("lets a silent stand-in through while the wanted one needs a login", function()
    local cfg = assert(store.normalise({
      settings = { fallback = true },
      profiles = {
        {
          id = "gp",
          name = "GP",
          backend = "globalprotect",
          app = "GP",
          order = 10,
          autoconnect = true,
          fallback = "s",
        },
        { id = "s", name = "S", backend = "scutil", service = "s", order = 20 },
      },
    }))
    local memory = { gp = { attempts = 1, lastTry = 0, started = true } }
    local plan = autoconnect.plan(cfg, { gp = "login", s = "disconnected" }, memory, 1e6, active)
    assert.same({ id = "s", verb = "connect", reason = "fallback" }, plan)
  end)

  it("goes ahead where nobody measured the idle time, and with no context at all", function()
    assert.equals("gp", autoconnect.plan(pair(), wants, {}, 1e6, { idle = nil, fresh = false, locked = false }).id)
    assert.equals("gp", autoconnect.plan(pair(), wants, {}, 1e6).id)
  end)

  -- A deferral is not a plan. `plan` never writes the memory itself — that is
  -- the adapter's `remember`, and it only runs on a returned connect — so the
  -- thing to assert here is that nothing is returned to remember.
  it("returns nothing for a connect it held back, so there is nothing to remember", function()
    assert.is_nil(autoconnect.plan(pair(), wants, {}, 1e6, active))
  end)

  it("still takes an extra tunnel down while somebody is active", function()
    local cfg = assert(store.setSettings(pair(), { exclusive = true }))
    local plan = autoconnect.plan(cfg, { gp = "connected", aws = "connected" }, {}, 1e6, active)
    assert.equals("supersede", plan.verb, "closing is not the thing that opens a login window")
  end)
end)

describe("autoconnect.wouldInterrupt", function()
  local active = { idle = 3, fresh = false, locked = false }

  it("is only ever about the login state", function()
    for _, state in ipairs({ "disconnected", "connected", "connecting", "unknown" }) do
      assert.is_false(autoconnect.wouldInterrupt(state, active), state)
    end
  end)

  it("is the four conditions, in the order they are asked", function()
    assert.is_true(autoconnect.wouldInterrupt("login", { idle = 0, fresh = true, locked = true }), "locked beats fresh")
    assert.is_false(autoconnect.wouldInterrupt("login", { idle = 0, fresh = true, locked = false }), "fresh")
    assert.is_false(autoconnect.wouldInterrupt("login", { idle = 60, fresh = false, locked = false }), "quiet")
    assert.is_false(autoconnect.wouldInterrupt("login", { idle = nil, fresh = false, locked = false }), "unmeasured")
    assert.is_true(autoconnect.wouldInterrupt("login", { idle = 59, fresh = false, locked = false }), "typing")
  end)

  it("copes with no context at all", function()
    assert.is_false(autoconnect.wouldInterrupt("login", nil))
  end)
end)

describe("autoconnect.plan, a preferred connection", function()
  -- Somebody switched to the other one because the first is crawling. The
  -- order in the menu is untouched; the preference travels in the context.
  local function exclusive(cfg)
    return assert(store.setSettings(cfg, { exclusive = true }))
  end

  it("ranks the preferred connection first, so the one that outranked it is superseded", function()
    local plan = autoconnect.plan(
      exclusive(config()),
      { aws = "connected", alt = "connected" },
      {},
      1000,
      { preferred = "alt" }
    )
    assert.same({ id = "aws", verb = "supersede", reason = "outranked by alt" }, plan)
  end)

  it("connects the preferred connection although it was never marked to autoconnect", function()
    -- `alt` carries no autoconnect flag; the switch is that flag, for this session.
    local plan = autoconnect.plan(
      exclusive(config()),
      { aws = "connected", alt = "disconnected" },
      {},
      1000,
      { preferred = "alt" }
    )
    assert.same({ id = "alt", verb = "connect", reason = "wanted" }, plan)
  end)

  it("gives the connection it displaced its turn while the preferred one is in cooldown", function()
    local memory = {}
    autoconnect.remember(memory, "alt", 1000)
    local plan = autoconnect.plan(
      exclusive(config()),
      { aws = "disconnected", alt = "disconnected" },
      memory,
      1010,
      { preferred = "alt" }
    )
    assert.same({ id = "aws", verb = "connect", reason = "wanted" }, plan)
  end)

  it("keeps the working tunnel up while the preferred one is still connecting", function()
    -- The switch is about a slow tunnel, not about being without one.
    local plan = autoconnect.plan(
      exclusive(config()),
      { aws = "connected", alt = "connecting" },
      {},
      1000,
      { preferred = "alt" }
    )
    assert.is_nil(plan)
  end)

  it("waits for the higher-ranked connection to arrive before taking the other down", function()
    local cfg = exclusive(config())
    assert.is_nil(autoconnect.plan(cfg, { aws = "connecting", alt = "connected" }, {}, 1000))
    assert.same(
      { id = "alt", verb = "supersede", reason = "outranked by aws" },
      autoconnect.plan(cfg, { aws = "connected", alt = "connected" }, {}, 1000)
    )
  end)

  it("changes nothing without a preference", function()
    local plan = autoconnect.plan(exclusive(config()), { aws = "connected", alt = "connected" }, {}, 1000, {})
    assert.same({ id = "alt", verb = "supersede", reason = "outranked by aws" }, plan)
  end)

  it("ignores a preference for a connection that is not in the config", function()
    local plan = autoconnect.plan(
      exclusive(config()),
      { aws = "connected", alt = "connected" },
      {},
      1000,
      { preferred = "gone" }
    )
    assert.same({ id = "alt", verb = "supersede", reason = "outranked by aws" }, plan)
  end)
end)

describe("autoconnect.mayStart", function()
  local gp = { id = "gp", app = "GlobalProtect" }

  it("holds a connection whose client is not running", function()
    assert.is_false(autoconnect.mayStart(gp, { appRunning = { GlobalProtect = false } }))
    assert.is_true(autoconnect.mayStart(gp, { appRunning = { GlobalProtect = true } }))
  end)

  it("holds a client somebody quit, running or not", function()
    assert.is_false(autoconnect.mayStart(gp, { quitByHand = { GlobalProtect = true } }))
    -- The launch agent reopens GlobalProtect within seconds of a quit. The
    -- decision is what is being held, not the process.
    assert.is_false(autoconnect.mayStart(gp, {
      quitByHand = { GlobalProtect = true },
      appRunning = { GlobalProtect = true },
    }))
  end)

  it("holds nothing when nobody measured anything", function()
    assert.is_true(autoconnect.mayStart(gp, nil))
    assert.is_true(autoconnect.mayStart(gp, {}))
    assert.is_true(autoconnect.mayStart(gp, { appRunning = {}, quitByHand = {} }))
  end)

  it("has nothing to hold a connection with no application by", function()
    local scutil = { id = "a" }
    assert.is_true(autoconnect.mayStart(scutil, { appRunning = { GlobalProtect = false } }))
    assert.is_true(autoconnect.mayStart(scutil, { quitByHand = { GlobalProtect = true } }))
  end)
end)

describe("autoconnect.sessionEnded", function()
  it("is a login on a connection that was up a moment ago", function()
    assert.is_true(autoconnect.sessionEnded(1000, "login", 1010))
    assert.is_true(autoconnect.sessionEnded(1000, "login", 1000 + autoconnect.SESSION_END_WINDOW - 1))
  end)

  it("is not a login on one that has been down for a while", function()
    assert.is_false(autoconnect.sessionEnded(1000, "login", 1000 + autoconnect.SESSION_END_WINDOW))
  end)

  it("is not anything but login, and not without a time it was up", function()
    for _, state in ipairs({ "connected", "connecting", "disconnected", "unknown" }) do
      assert.is_false(autoconnect.sessionEnded(1000, state, 1010), state)
    end
    assert.is_false(autoconnect.sessionEnded(nil, "login", 1010))
    assert.is_false(autoconnect.sessionEnded(1000, "login", nil))
    assert.is_false(autoconnect.sessionEnded(1000, "login", 999))
  end)
end)

-- Unlocked at 10:13:35 on 2026-12-20; GlobalProtect gave up its old session at
-- 10:14:32, long after the twenty seconds of the arrival (ADR 0060).
describe("autoconnect.arrivalOwed", function()
  local gp = { id = "gp", name = "GP", backend = "globalprotect", app = "GP", autoconnect = true }
  local aws = { id = "aws", name = "AWS", backend = "awsvpn", app = "AWS VPN Client", autoconnect = true }

  it("keeps the press for a login that shows up a minute after the unlock", function()
    assert.is_true(autoconnect.arrivalOwed(gp, "login", 1000, nil, 1057))
  end)

  it("keeps it as long as a session end's, and no longer", function()
    assert.is_true(autoconnect.arrivalOwed(gp, "login", 1000, nil, 1000 + autoconnect.SESSION_END_WINDOW - 1))
    assert.is_false(autoconnect.arrivalOwed(gp, "login", 1000, nil, 1000 + autoconnect.SESSION_END_WINDOW))
  end)

  it("is over once a press reached the client or the connection was up", function()
    assert.is_false(autoconnect.arrivalOwed(gp, "login", 1000, true, 1057))
  end)

  it("is for a connection that needs a login, after an arrival", function()
    assert.is_false(autoconnect.arrivalOwed(gp, "disconnected", 1000, nil, 1057))
    assert.is_false(autoconnect.arrivalOwed(gp, "login", nil, nil, 1057))
  end)

  it("is not for the AWS client, whose login opens the browser", function()
    assert.is_false(autoconnect.arrivalOwed(aws, "login", 1000, nil, 1057))
  end)

  it("presses once the backoff of the two that met nothing is over", function()
    local cfg = assert(store.normalise({ profiles = { gp } }))
    local memory = {}
    autoconnect.remember(memory, "gp", 1004)
    autoconnect.missed(memory, "gp")
    autoconnect.remember(memory, "gp", 1015)
    autoconnect.missed(memory, "gp")
    local typing = { idle = 1, fresh = false, locked = false }
    local owed = { idle = 1, fresh = false, locked = false, sessionEnded = { gp = 1064 } }
    local login = { gp = "login" }
    assert.is_nil(autoconnect.plan(cfg, login, memory, 1075, typing))
    assert.is_nil(autoconnect.plan(cfg, login, memory, 1074, owed))
    assert.equals("gp", autoconnect.plan(cfg, login, memory, 1075, owed).id)
  end)
end)

describe("autoconnect.arrived", function()
  it("is a connection that was down and is now up", function()
    assert.is_true(autoconnect.arrived("disconnected", "connected"))
    assert.is_true(autoconnect.arrived("login", "connected"))
    assert.is_true(autoconnect.arrived("connecting", "connected"))
  end)

  it("is not a connection that was already up", function()
    -- Quitting GlobalProtect leaves its tunnel up, so this reading is the one
    -- that must not count: it is the steady state of a client somebody closed.
    assert.is_false(autoconnect.arrived("connected", "connected"))
  end)

  it("is not a reading that follows one nobody could take", function()
    -- A panel that cannot be read while the tunnel stays up reads `unknown`,
    -- and then `connected` again once the client is back. Same tunnel, two
    -- readings, nothing arrived.
    assert.is_false(autoconnect.arrived("unknown", "connected"))
    assert.is_false(autoconnect.arrived(nil, "connected"))
  end)

  it("is nothing at all while the connection is still down", function()
    assert.is_false(autoconnect.arrived("disconnected", "connecting"))
    assert.is_false(autoconnect.arrived("connecting", "disconnected"))
    assert.is_false(autoconnect.arrived("disconnected", "unknown"))
  end)
end)

describe("autoconnect.plan, a client that is closed", function()
  --- The two real clients: GlobalProtect first, the AWS one as its stand-in.
  local function clients(overrides)
    local gp = {
      id = "gp",
      name = "GP",
      backend = "globalprotect",
      app = "GlobalProtect",
      autoconnect = true,
      fallback = "aws",
      order = 10,
    }
    for key, value in pairs(overrides or {}) do
      gp[key] = value
    end
    return assert(store.normalise({
      profiles = {
        gp,
        { id = "aws", name = "AWS", backend = "awsvpn", app = "AWS VPN Client", row = "w", order = 20 },
      },
    }))
  end

  --- The same two, with nothing to fall back to. A nil in `overrides` is not an
  --- override at all — `pairs` never reaches it — so clearing the field takes
  --- `store.REMOVE`.
  local function noStandIn()
    return assert(store.update(clients(), "gp", { fallback = store.REMOVE }))
  end

  local down = { gp = "disconnected", aws = "disconnected" }

  it("asks for it as usual while its client is running", function()
    local context = { appRunning = { GlobalProtect = true, ["AWS VPN Client"] = true } }
    assert.same(
      { id = "gp", verb = "connect", reason = "wanted" },
      autoconnect.plan(clients(), down, {}, 1000, context)
    )
  end)

  it("does not ask an application that is not running", function()
    local context = { appRunning = { GlobalProtect = false, ["AWS VPN Client"] = false } }
    assert.is_nil(autoconnect.plan(clients(), down, {}, 1000, context))
  end)

  it("does not ask a client somebody quit", function()
    local context = { quitByHand = { GlobalProtect = true }, appRunning = { GlobalProtect = true } }
    -- Its stand-in is out of the way for this one: `fallback` is what the next
    -- test is about.
    assert.is_nil(autoconnect.plan(noStandIn(), down, {}, 1000, context))
  end)

  it("spends no attempt on the connect it held, so nothing has to wait for it", function()
    local memory = {}
    local context = { quitByHand = { GlobalProtect = true }, appRunning = { ["AWS VPN Client"] = true } }
    autoconnect.plan(noStandIn(), down, memory, 1000, context)
    assert.same({}, memory, "a plan writes nothing; a held connect must not even be returned")
  end)

  it("gives the stand-in its turn at once, without waiting for a failure that cannot happen", function()
    -- The threshold is one real attempt, and a closed client never records one.
    local context = { quitByHand = { GlobalProtect = true }, appRunning = { ["AWS VPN Client"] = true } }
    assert.same(
      { id = "aws", verb = "connect", reason = "fallback" },
      autoconnect.plan(clients(), down, {}, 1000, context)
    )
  end)

  it("will not reach for a stand-in whose own client is closed", function()
    local context = { quitByHand = { GlobalProtect = true, ["AWS VPN Client"] = true } }
    assert.is_nil(autoconnect.plan(clients(), down, {}, 1000, context))
  end)

  it("takes it up again the moment the client is back, with no cooldown to serve", function()
    -- No stand-in, so the held connect is the only thing under test: with one
    -- configured the first pass would rightly hand the turn to it.
    local cfg, memory = noStandIn(), {}
    assert.is_nil(autoconnect.plan(cfg, down, memory, 1000, { appRunning = { GlobalProtect = false } }))
    assert.same(
      { id = "gp", verb = "connect", reason = "wanted" },
      autoconnect.plan(cfg, down, memory, 1001, { appRunning = { GlobalProtect = true } })
    )
  end)

  it("still takes a tunnel down that outranks nothing, client or no client", function()
    -- Closing an app is not a reason to leave two tunnels up: one at a time is
    -- about what is running, and this one is running.
    local cfg = assert(store.setSettings(clients(), { exclusive = true }))
    local plan = autoconnect.plan(cfg, { gp = "connected", aws = "connected" }, {}, 1000, {
      quitByHand = { GlobalProtect = true, ["AWS VPN Client"] = true },
    })
    assert.same({ id = "aws", verb = "supersede", reason = "outranked by gp" }, plan)
  end)
end)

describe("autoconnect.settled", function()
  it("reads a handshake that never finished as a connection that is down", function()
    local states = { gp = "connecting" }
    assert.same({ gp = "connecting" }, autoconnect.settled(states, { gp = 1000 }, 1000))
    assert.same(
      { gp = "connecting" },
      autoconnect.settled(states, { gp = 1000 }, 1000 + autoconnect.STUCK_CONNECTING - 1)
    )
    assert.same(
      { gp = "disconnected" },
      autoconnect.settled(states, { gp = 1000 }, 1000 + autoconnect.STUCK_CONNECTING)
    )
  end)

  it("leaves every other state where it is", function()
    local states = { a = "connected", b = "disconnected", c = "login", d = "unknown" }
    local since = { a = 1, b = 1, c = 1, d = 1 }
    assert.same(states, autoconnect.settled(states, since, 99999))
  end)

  it("does not touch the table it was given", function()
    -- The menu draws from it, and a row saying "disconnected" while the agent
    -- still says connecting would be a lie told to the person rather than to
    -- the planner.
    local states = { gp = "connecting" }
    autoconnect.settled(states, { gp = 1 }, 99999)
    assert.same({ gp = "connecting" }, states)
  end)

  it("has nothing to go on without a clock or a record", function()
    local states = { gp = "connecting" }
    assert.same(states, autoconnect.settled(states, nil, 99999))
    assert.same(states, autoconnect.settled(states, { gp = 1 }, nil))
    assert.same(states, autoconnect.settled(states, {}, 99999))
  end)
end)

describe("autoconnect.plan, a handshake that never finishes", function()
  local function two()
    return assert(store.normalise({
      settings = { exclusive = true, fallback = true },
      profiles = {
        { id = "gp", name = "GP", backend = "globalprotect", app = "GlobalProtect", autoconnect = true, order = 10 },
        {
          id = "aws",
          name = "AWS",
          backend = "awsvpn",
          app = "AWS VPN Client",
          row = "w",
          autoconnect = true,
          order = 20,
        },
      },
    }))
  end

  it("leaves a connect alone while it is still plausibly on its way", function()
    local states = { gp = "connecting", aws = "disconnected" }
    local context = { connectingSince = { gp = 1000 } }
    assert.is_nil(autoconnect.plan(two(), states, {}, 1000 + 30, context))
  end)

  it("asks again once it has gone on too long", function()
    local states = { gp = "connecting", aws = "disconnected" }
    local context = { connectingSince = { gp = 1000 } }
    assert.same(
      { id = "gp", verb = "connect", reason = "wanted" },
      autoconnect.plan(two(), states, {}, 1000 + autoconnect.STUCK_CONNECTING, context)
    )
  end)

  it("stops it blocking the stand-in, which is what it cost", function()
    -- One at a time treats a connection that is coming up as one that is up, so
    -- a handshake that never finishes held the lower-ranked connection down for
    -- as long as the agent kept saying it.
    local states = { gp = "connecting", aws = "disconnected" }
    local memory = { gp = { attempts = 1, lastTry = 1000 + autoconnect.STUCK_CONNECTING } }
    local context = { connectingSince = { gp = 1000 } }
    assert.same(
      { id = "aws", verb = "connect", reason = "wanted" },
      autoconnect.plan(two(), states, memory, 1000 + autoconnect.STUCK_CONNECTING, context)
    )
  end)
end)

describe("autoconnect.plan, a switch being pressed for", function()
  local function pair(settings)
    return assert(store.normalise({
      settings = settings or { exclusive = true, fallback = true },
      profiles = {
        { id = "gp", name = "GP", backend = "globalprotect", app = "GlobalProtect", autoconnect = true, order = 10 },
        {
          id = "aws",
          name = "AWS",
          backend = "awsvpn",
          app = "AWS VPN Client",
          row = "w",
          autoconnect = true,
          order = 20,
        },
      },
    }))
  end
  local function switching(since)
    return { preferred = "aws", switching = { id = "aws", since = since }, idle = 5 }
  end

  it("asks for the connection somebody switched to even when it wants a login and they are typing", function()
    -- The login window a `login` state opens is the one they asked for.
    local states = { gp = "login", aws = "login" }
    assert.same(
      { id = "aws", verb = "connect", reason = "switch" },
      autoconnect.plan(pair(), states, {}, 1000, switching(1000))
    )
    -- Without the switch the same state is held, which is the point of ADR 0029.
    assert.is_nil(autoconnect.plan(pair(), states, {}, 1000, { preferred = "aws", idle = 5 }))
  end)

  it("retries every thirty seconds instead of on the doubling backoff", function()
    local states = { gp = "login", aws = "login" }
    local memory = { aws = { attempts = 3, lastTry = 1000 } }
    assert.is_nil(autoconnect.plan(pair(), states, memory, 1000 + autoconnect.SWITCH_RETRY - 1, switching(1000)))
    assert.same(
      { id = "aws", verb = "connect", reason = "switch" },
      autoconnect.plan(pair(), states, memory, 1000 + autoconnect.SWITCH_RETRY, switching(1000))
    )
  end)

  it("goes back to the ordinary rules once its patience is spent", function()
    local states = { gp = "login", aws = "login" }
    local later = 1000 + autoconnect.SWITCH_PATIENCE
    assert.is_nil(autoconnect.plan(pair(), states, {}, later, switching(1000)))
    assert.is_false(autoconnect.switching("aws", switching(1000), later))
    assert.is_true(autoconnect.switching("aws", switching(1000), later - 1))
  end)

  it("takes the other connection down once the switched-to one is up, one-at-a-time or not", function()
    local states = { gp = "connected", aws = "connected" }
    local off = pair({ exclusive = false, fallback = true })
    assert.same(
      { id = "gp", verb = "supersede", reason = "switched to aws" },
      autoconnect.plan(off, states, {}, 1000, switching(1000))
    )
    -- The same machine with no switch in progress leaves both where they are.
    assert.is_nil(autoconnect.plan(off, states, {}, 1000, { preferred = "aws" }))
  end)

  it("starts nothing else while it is pressing, not even the target's stand-in", function()
    -- With one-at-a-time off, a connection taken down by the switch would
    -- otherwise be brought straight back by the ordinary loop, and a stand-in
    -- coming up for a switch that is failing is the opposite of what was asked.
    local off = pair({ exclusive = false, fallback = true })
    local held = { gp = "disconnected", aws = "login" }
    local memory = { aws = { attempts = 1, lastTry = 1000 } }
    assert.is_nil(autoconnect.plan(off, held, memory, 1000 + 10, switching(1000)))
    -- Once the switch is over, the same machine goes back to its ordinary rules.
    assert.same(
      { id = "gp", verb = "connect", reason = "wanted" },
      autoconnect.plan(off, held, memory, 1000 + autoconnect.SWITCH_PATIENCE, switching(1000))
    )
  end)

  it("does not take anything down before the switched-to one has arrived", function()
    local states = { gp = "connected", aws = "connecting" }
    assert.is_nil(autoconnect.plan(pair({ exclusive = false, fallback = true }), states, {}, 1000, switching(1000)))
  end)
end)

describe("autoconnect.plan, everything off by request", function()
  local function pair()
    return assert(store.normalise({
      settings = { exclusive = true, fallback = true },
      profiles = {
        {
          id = "gp",
          name = "GP",
          backend = "globalprotect",
          app = "GlobalProtect",
          autoconnect = true,
          protected = true,
          order = 10,
        },
        {
          id = "aws",
          name = "AWS",
          backend = "awsvpn",
          app = "AWS VPN Client",
          row = "w",
          autoconnect = true,
          order = 20,
        },
      },
    }))
  end

  it("starts nothing while paused, however wanted and however protected", function()
    -- An autoconnect that brought a protected tunnel straight back would make
    -- Disconnect everything pointless (ADR 0041).
    local down = { gp = "disconnected", aws = "disconnected" }
    assert.is_nil(autoconnect.plan(pair(), down, {}, 1000, { paused = true }))
    assert.same({ id = "gp", verb = "connect", reason = "wanted" }, autoconnect.plan(pair(), down, {}, 1000, {}))
  end)

  it("takes nothing down while paused either", function()
    local both = { gp = "connected", aws = "connected" }
    assert.is_nil(autoconnect.plan(pair(), both, {}, 1000, { paused = true }))
  end)
end)

describe("autoconnect.settling", function()
  it("lasts from the arrival until SETTLE_AFTER_ARRIVAL has passed", function()
    local context = { arrivedAt = 1000 }
    assert.is_true(autoconnect.settling(context, 1000))
    assert.is_true(autoconnect.settling(context, 1000 + autoconnect.SETTLE_AFTER_ARRIVAL - 1))
    assert.is_false(autoconnect.settling(context, 1000 + autoconnect.SETTLE_AFTER_ARRIVAL))
  end)

  it("covers the four seconds GlobalProtect was measured to need", function()
    -- 3.3 s after a wake, on a clock that counts whole seconds (ADR 0064).
    assert.is_true(autoconnect.SETTLE_AFTER_ARRIVAL - 1 >= 4)
  end)

  it("says nothing without an arrival, a clock, or with a clock that went back", function()
    assert.is_false(autoconnect.settling({}, 1000))
    assert.is_false(autoconnect.settling(nil, 1000))
    assert.is_false(autoconnect.settling({ arrivedAt = 1000 }, nil))
    assert.is_false(autoconnect.settling({ arrivedAt = 1000 }, 999))
  end)
end)

describe("autoconnect.plan, the seconds after an arrival", function()
  -- A client behind a panel ranked first, a connection a command reaches second.
  local function two(gpFallback)
    return assert(store.normalise({
      settings = { exclusive = true, fallback = true },
      profiles = {
        {
          id = "gp",
          name = "GP",
          backend = "globalprotect",
          app = "GP",
          autoconnect = true,
          fallback = gpFallback,
          order = 10,
        },
        { id = "s", name = "S", backend = "scutil", service = "S", autoconnect = true, order = 20 },
      },
    }))
  end
  local down = { gp = "disconnected", s = "disconnected" }
  local function arrived(extra)
    local context = { locked = false, idle = 0, arrivedAt = 1000, appRunning = { GP = true } }
    for key, value in pairs(extra or {}) do
      context[key] = value
    end
    return context
  end

  it("presses nothing in a client while it wakes, and asks nothing else in its place", function()
    -- Three unlocks out of three had their first press inside GlobalProtect's
    -- wake transition, and found an empty panel (ADR 0064).
    assert.is_nil(autoconnect.plan(two(), down, {}, 1000, arrived()))
    assert.is_nil(autoconnect.plan(two(), down, {}, 1000 + autoconnect.SETTLE_AFTER_ARRIVAL - 1, arrived()))
    assert.same(
      { id = "gp", verb = "connect", reason = "wanted" },
      autoconnect.plan(two(), down, {}, 1000 + autoconnect.SETTLE_AFTER_ARRIVAL, arrived())
    )
  end)

  it("lets a connection behind a command come up meanwhile when it is first", function()
    local cfg = assert(store.normalise({
      settings = { exclusive = false, fallback = true },
      profiles = {
        { id = "s", name = "S", backend = "scutil", service = "S", autoconnect = true, order = 10 },
        { id = "gp", name = "GP", backend = "globalprotect", app = "GP", autoconnect = true, order = 20 },
      },
    }))
    assert.same({ id = "s", verb = "connect", reason = "wanted" }, autoconnect.plan(cfg, down, {}, 1001, arrived()))
  end)

  it("does not wait for a client that is closed", function()
    assert.same(
      { id = "s", verb = "connect", reason = "wanted" },
      autoconnect.plan(two(), down, {}, 1001, arrived({ appRunning = { GP = false } }))
    )
  end)

  it("leaves a client inside its cooldown to its stand-in, as at any other time", function()
    -- Only a press that is due waits. One that is not due has had its real
    -- attempt, and that gap is the stand-in's turn.
    local memory = {}
    autoconnect.remember(memory, "gp", 999)
    assert.same(
      { id = "s", verb = "connect", reason = "fallback" },
      autoconnect.plan(two("s"), down, memory, 1001, arrived())
    )
  end)

  it("still holds a press for a locked screen once the seconds are over", function()
    local later = 1000 + autoconnect.SETTLE_AFTER_ARRIVAL
    assert.same(
      { id = "s", verb = "connect", reason = "wanted" },
      autoconnect.plan(two(), down, {}, later, arrived({ locked = true }))
    )
  end)
end)

describe("autoconnect.mayStartNow", function()
  local gp = { id = "gp", backend = "globalprotect", app = "GP" }
  local s = { id = "s", backend = "scutil", service = "S" }

  it("holds a press in a client's interface while the Mac settles", function()
    local context = { arrivedAt = 1000, appRunning = { GP = true } }
    assert.is_false(autoconnect.mayStartNow(gp, context, 1001))
    assert.is_true(autoconnect.mayStartNow(gp, context, 1000 + autoconnect.SETTLE_AFTER_ARRIVAL))
  end)

  it("never holds a connection a command reaches", function()
    assert.is_true(autoconnect.mayStartNow(s, { arrivedAt = 1000 }, 1001))
    assert.is_true(autoconnect.mayStartNow(s, { locked = true }, 1001))
  end)

  it("reads no clock as no settling", function()
    assert.is_true(autoconnect.mayStartNow(gp, { arrivedAt = 1000, appRunning = { GP = true } }))
  end)
end)

describe("autoconnect.away", function()
  it("is certain when the screen is locked, whatever the idle time says", function()
    assert.is_true(autoconnect.away({ locked = true, idle = 0 }))
  end)

  it("is the idle time otherwise", function()
    assert.is_false(autoconnect.away({ locked = false, idle = autoconnect.IDLE_BEFORE_AWAY - 1 }))
    assert.is_true(autoconnect.away({ locked = false, idle = autoconnect.IDLE_BEFORE_AWAY }))
  end)

  it("says nobody is away when nothing was measured", function()
    -- A rule that read "not measured" as "away" would stop a machine nobody is
    -- watching from ever connecting again.
    assert.is_false(autoconnect.away({}))
    assert.is_false(autoconnect.away(nil))
    assert.is_false(autoconnect.away({ locked = false }))
  end)
end)

describe("autoconnect.plan, nobody at the machine", function()
  local function two(settings)
    return assert(store.normalise({
      settings = settings or { exclusive = true, fallback = true },
      profiles = {
        { id = "gp", name = "GP", backend = "globalprotect", app = "GP", autoconnect = true, order = 10 },
        { id = "s", name = "S", backend = "scutil", service = "S", autoconnect = true, order = 20 },
      },
    }))
  end
  local away = { locked = true }
  local there = { locked = false, idle = 0 }

  it("takes nothing down, however many tunnels are up", function()
    -- A tunnel that goes away while somebody is at lunch is one they come back
    -- to find missing ([ADR 0042]).
    local both = { gp = "connected", s = "connected" }
    assert.is_nil(autoconnect.plan(two(), both, {}, 1000, away))
    assert.same(
      { id = "s", verb = "supersede", reason = "outranked by gp" },
      autoconnect.plan(two(), both, {}, 1000, there)
    )
  end)

  it("takes nothing down with one at a time off either", function()
    -- The narrower rule: a stand-in autoconnect started for a connection that
    -- is now up again. It needs the fallback link and the `started` mark, or
    -- it never fires and a test of it proves nothing.
    local off = assert(store.normalise({
      settings = { exclusive = false, fallback = true },
      profiles = {
        {
          id = "gp",
          name = "GP",
          backend = "globalprotect",
          app = "GP",
          autoconnect = true,
          fallback = "s",
          order = 10,
        },
        { id = "s", name = "S", backend = "scutil", service = "S", order = 20 },
      },
    }))
    local both = { gp = "connected", s = "connected" }
    local memory = { s = { attempts = 0, started = true } }
    assert.same(
      { id = "s", verb = "disconnect", reason = "superseded" },
      autoconnect.plan(off, both, memory, 1000, { locked = false, idle = 0 })
    )
    assert.is_nil(autoconnect.plan(off, both, memory, 1000, away))
  end)

  it("presses no window, and still runs a command", function()
    local down = { gp = "disconnected", s = "disconnected" }
    assert.same({ id = "s", verb = "connect", reason = "wanted" }, autoconnect.plan(two(), down, {}, 1000, away))
    -- With somebody there, the connection ranked first is the one asked for.
    assert.same({ id = "gp", verb = "connect", reason = "wanted" }, autoconnect.plan(two(), down, {}, 1000, there))
  end)

  it("keeps the backoff and the login hold while away", function()
    local down = { gp = "disconnected", s = "disconnected" }
    local memory = { s = { attempts = 1, lastTry = 1000 } }
    assert.is_nil(autoconnect.plan(two(), down, memory, 1000 + autoconnect.COOLDOWN - 1, away))
    assert.same(
      { id = "s", verb = "connect", reason = "wanted" },
      autoconnect.plan(two(), down, memory, 1000 + autoconnect.COOLDOWN, away)
    )
    -- `login` on a locked screen is the one ADR 0029 already held.
    assert.is_nil(autoconnect.plan(two(), { gp = "disconnected", s = "login" }, {}, 1000, away))
  end)

  it("holds a client somebody quit, away or not", function()
    local down = { gp = "disconnected", s = "disconnected" }
    local service = assert(store.normalise({
      profiles = { { id = "s", name = "S", backend = "scutil", service = "S", app = "Some App", autoconnect = true } },
    }))
    assert.is_nil(autoconnect.plan(service, down, {}, 1000, { locked = true, quitByHand = { ["Some App"] = true } }))
  end)
end)

describe("autoconnect.plan, nobody at the machine, the rules that still hold", function()
  local function two()
    return assert(store.normalise({
      settings = { exclusive = true, fallback = true },
      profiles = {
        { id = "gp", name = "GP", backend = "globalprotect", app = "GP", autoconnect = true, order = 10 },
        { id = "s", name = "S", backend = "scutil", service = "S", autoconnect = true, order = 20 },
      },
    }))
  end
  local away = { locked = true }

  it("still refuses to start a connection something above it is holding down", function()
    -- Away stops things being taken down. It is not a licence to bring a second
    -- tunnel up beside the one that outranks it ([ADR 0042]).
    assert.is_nil(autoconnect.plan(two(), { gp = "connected", s = "disconnected" }, {}, 1000, away))
  end)

  it("still forgets the failures of a connection that came up while away", function()
    -- The success bookkeeping is what keeps a connection that dropped again
    -- from serving a cooldown it had already worked off.
    local memory = { s = { attempts = 4, lastTry = 900 } }
    autoconnect.plan(two(), { gp = "disconnected", s = "connected" }, memory, 1000, away)
    assert.equals(0, memory.s.attempts)
  end)

  it("still gives a command-reachable stand-in its turn while away", function()
    local cfg = assert(store.normalise({
      settings = { exclusive = true, fallback = true },
      profiles = {
        {
          id = "gp",
          name = "GP",
          backend = "globalprotect",
          app = "GP",
          autoconnect = true,
          fallback = "s",
          order = 10,
        },
        { id = "s", name = "S", backend = "scutil", service = "S", order = 20 },
      },
    }))
    assert.same(
      { id = "s", verb = "connect", reason = "fallback" },
      autoconnect.plan(cfg, { gp = "disconnected", s = "disconnected" }, {}, 1000, away)
    )
  end)

  it("takes nothing down for a switch that was still being pressed for", function()
    local cfg = assert(store.normalise({
      settings = { exclusive = false, fallback = true },
      profiles = {
        { id = "gp", name = "GP", backend = "globalprotect", app = "GP", autoconnect = true, order = 10 },
        { id = "s", name = "S", backend = "scutil", service = "S", autoconnect = true, order = 20 },
      },
    }))
    local both = { gp = "connected", s = "connected" }
    local switching = { id = "s", since = 1000 }
    assert.same(
      { id = "gp", verb = "supersede", reason = "switched to s" },
      autoconnect.plan(cfg, both, {}, 1000, { preferred = "s", switching = switching, locked = false, idle = 0 })
    )
    assert.is_nil(autoconnect.plan(cfg, both, {}, 1000, { preferred = "s", switching = switching, locked = true }))
  end)
end)

describe("autoconnect.plan, a tunnel that carries nothing", function()
  -- Measured 10.11.2026: GlobalProtect came up while the AWS tunnel held the
  -- private aggregates, skipped every route it found taken, and carried nothing
  -- once the AWS tunnel had gone (ADR 0047).
  local function pair(settings)
    return assert(store.normalise({
      settings = settings or { exclusive = true, fallback = true },
      profiles = {
        {
          id = "gp",
          name = "GP",
          backend = "globalprotect",
          app = "GlobalProtect",
          autoconnect = true,
          protected = true,
          fallback = "aws",
          order = 10,
        },
        {
          id = "aws",
          name = "AWS",
          backend = "awsvpn",
          app = "AWS VPN Client",
          row = "w",
          autoconnect = true,
          order = 20,
        },
      },
    }))
  end
  local defaultOnly = { gp = { address = "10.0.0.10", via = "en0", unclaimed = true } }
  local function context(overrides)
    local base = { idle = 0, unrouted = defaultOnly, renews = {} }
    for key, value in pairs(overrides or {}) do
      base[key] = value
    end
    return base
  end
  local alone = { gp = "connected", aws = "login" }

  it("takes it down so that it comes back with routes of its own", function()
    assert.same(
      { id = "gp", verb = "renew", reason = "carries nothing" },
      autoconnect.plan(pair(), alone, {}, 1000, context())
    )
  end)

  it("supersedes the tunnel that holds the routes first, and renews only after", function()
    local both = { gp = "connected", aws = "connected" }
    local beside = { gp = { address = "10.0.0.10", via = "utun5", unclaimed = false } }
    assert.same(
      { id = "aws", verb = "supersede", reason = "outranked by gp" },
      autoconnect.plan(pair(), both, {}, 1000, context({ unrouted = beside }))
    )
    -- With one at a time off nothing is superseded, and the route is claimed by
    -- the other tunnel, so a reconnect would be shadowed again.
    local off = pair({ exclusive = false, fallback = true })
    assert.is_nil(autoconnect.plan(off, both, {}, 1000, context({ unrouted = beside })))
  end)

  it("does nothing while any other tunnel is up or on its way", function()
    local off = pair({ exclusive = false, fallback = true })
    assert.is_nil(autoconnect.plan(off, { gp = "connected", aws = "connected" }, {}, 1000, context()))
    assert.is_nil(autoconnect.plan(off, { gp = "connected", aws = "connecting" }, {}, 1000, context()))
    assert.same(
      { id = "gp", verb = "renew", reason = "carries nothing" },
      autoconnect.plan(off, { gp = "connected", aws = "disconnected" }, {}, 1000, context())
    )
  end)

  it("leaves it where a narrower route than the default covers the address", function()
    -- That route would shadow the reconnected tunnel's exactly as the old one did.
    local lan = { gp = { address = "10.0.0.10", via = "en0", unclaimed = false } }
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, context({ unrouted = lan })))
    local nothing = { gp = { address = "10.0.0.10", unclaimed = false } }
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, context({ unrouted = nothing })))
  end)

  it("needs a finding, and a tunnel that is up", function()
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, context({ unrouted = {} })))
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, { idle = 0 }))
    -- Down already: the ordinary loop brings it up, which is not a renew.
    local plan = autoconnect.plan(pair(), { gp = "login", aws = "login" }, {}, 1000, context())
    assert.not_equals("renew", plan and plan.verb)
  end)

  it("renews once an incident, not on every pass", function()
    local now = 5000
    local since = now - autoconnect.RENEW_COOLDOWN + 1
    local just = context({ renews = { gp = { since = since, at = since } } })
    assert.is_nil(autoconnect.plan(pair(), alone, {}, now, just))
    since = now - autoconnect.RENEW_COOLDOWN
    local spent = context({ renews = { gp = { since = since, at = since } } })
    assert.same(
      { id = "gp", verb = "renew", reason = "carries nothing" },
      autoconnect.plan(pair(), alone, {}, now, spent)
    )
    -- Another connection's renew is not this one's.
    local other = context({ renews = { aws = { since = now, at = now } } })
    assert.equals("renew", autoconnect.plan(pair(), alone, {}, now, other).verb)
  end)

  it("only renews a connection it would bring back up", function()
    -- Marked to autoconnect, or the one somebody switched to. Anything else
    -- would be taken down and left there.
    local unmarked = assert(store.update(pair(), "gp", { autoconnect = false }))
    assert.is_nil(autoconnect.plan(unmarked, alone, {}, 1000, context()))
    assert.same(
      { id = "gp", verb = "renew", reason = "carries nothing" },
      autoconnect.plan(unmarked, alone, {}, 1000, context({ preferred = "gp" }))
    )
  end)

  it("takes nothing down while nobody is there, even a connection a command reaches", function()
    -- A command needs no window, so only the rule of ADR 0042 holds this one.
    local cfg = assert(store.normalise({
      profiles = {
        { id = "s", name = "S", backend = "scutil", service = "S", autoconnect = true, protected = true, order = 10 },
      },
    }))
    local finding = { s = { address = "10.0.0.10", via = "en0", unclaimed = true } }
    assert.is_nil(autoconnect.plan(cfg, { s = "connected" }, {}, 1000, context({ unrouted = finding, locked = true })))
    assert.same(
      { id = "s", verb = "renew", reason = "carries nothing" },
      autoconnect.plan(cfg, { s = "connected" }, {}, 1000, context({ unrouted = finding }))
    )
  end)

  it("does nothing while nobody is there, or while the client cannot be pressed", function()
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, context({ locked = true })))
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, context({ appRunning = { GlobalProtect = false } })))
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, context({ quitByHand = { GlobalProtect = true } })))
    assert.is_nil(autoconnect.plan(pair(), alone, {}, 1000, context({ paused = true })))
  end)

  it("leaves it alone while a switch is pressing for another connection", function()
    local switch = { preferred = "aws", switching = { id = "aws", since = 1000 } }
    local plan = autoconnect.plan(pair(), alone, {}, 1000, context(switch))
    assert.same({ id = "aws", verb = "connect", reason = "switch" }, plan)
    -- Once that switch has run out of patience, it is this connection's turn.
    local later = 1000 + autoconnect.SWITCH_PATIENCE
    local spent = autoconnect.plan(pair(), alone, { aws = { attempts = 1, lastTry = later } }, later, context(switch))
    assert.same({ id = "gp", verb = "renew", reason = "carries nothing" }, spent)
  end)

  it("renews the connection a switch is pressing for, once the other one is gone", function()
    local switching = { id = "gp", since = 1000 }
    local both = { gp = "connected", aws = "connected" }
    local beside = { gp = { address = "10.0.0.10", via = "utun5", unclaimed = false } }
    assert.same(
      { id = "aws", verb = "supersede", reason = "switched to gp" },
      autoconnect.plan(pair(), both, {}, 1010, context({ unrouted = beside, preferred = "gp", switching = switching }))
    )
    assert.same(
      { id = "gp", verb = "renew", reason = "carries nothing" },
      autoconnect.plan(pair(), alone, {}, 1040, context({ preferred = "gp", switching = switching }))
    )
  end)

  it("brings it back promptly once it is down, whoever is typing", function()
    -- The cached login finished by itself on 10.11.2026; holding it for a pause
    -- in the typing would leave the machine on nothing meanwhile.
    local down = { gp = "login", aws = "login" }
    local busy = { idle = 5, renews = { gp = { since = 1000, at = 1000 } } }
    assert.same({ id = "gp", verb = "connect", reason = "renew" }, autoconnect.plan(pair(), down, {}, 1010, busy))
    -- The same machine with no renew behind it waits for a quiet moment (ADR 0029).
    assert.is_nil(autoconnect.plan(pair(), down, {}, 1010, { idle = 5 }))
  end)

  it("presses on the switch's cadence, and for as long as a switch would", function()
    local down = { gp = "login", aws = "login" }
    local busy = { idle = 5, renews = { gp = { since = 1000, at = 1000 } } }
    local memory = { gp = { attempts = 1, lastTry = 1010 } }
    assert.is_nil(autoconnect.plan(pair(), down, memory, 1010 + autoconnect.SWITCH_RETRY - 1, busy))
    assert.same(
      { id = "gp", verb = "connect", reason = "renew" },
      autoconnect.plan(pair(), down, memory, 1010 + autoconnect.SWITCH_RETRY, busy)
    )
    assert.is_true(autoconnect.renewing("gp", busy, 1000 + autoconnect.SWITCH_PATIENCE - 1))
    assert.is_false(autoconnect.renewing("gp", busy, 1000 + autoconnect.SWITCH_PATIENCE))
    assert.is_false(autoconnect.renewing("aws", busy, 1000))
    assert.is_false(autoconnect.renewing("gp", nil, 1000))
    assert.is_false(autoconnect.renewing("gp", { renews = { gp = { since = 1000, at = "soon" } } }, 1000))
    assert.is_false(autoconnect.renewing("gp", { renews = { gp = "soon" } }, 1000))
    -- A press that was refused took nothing down, so there is nothing owed back.
    local refused = { renews = { gp = { since = 1000, at = 1000, failed = true } } }
    assert.is_false(autoconnect.renewing("gp", refused, 1010))
    -- Counted from the latest press, not the first.
    local retried = { renews = { gp = { since = 1000, at = 1090 } } }
    assert.is_true(autoconnect.renewing("gp", retried, 1000 + autoconnect.SWITCH_PATIENCE + 10))
  end)

  it("calls a press a switch when it is one, even right after a renew", function()
    local down = { gp = "login", aws = "login" }
    local both = {
      idle = 5,
      renews = { gp = { since = 1000, at = 1000 } },
      preferred = "gp",
      switching = { id = "gp", since = 1000 },
    }
    assert.same({ id = "gp", verb = "connect", reason = "switch" }, autoconnect.plan(pair(), down, {}, 1010, both))
  end)

  it("starts nothing else while the renewed connection is on its way back", function()
    -- One unanswered press used to be enough for the stand-in to come up
    -- (`ATTEMPTS_BEFORE_FALLBACK`), and a stand-in up meanwhile holds the very
    -- routes the renew was for. The stand-in reconnects without a window, so
    -- nothing else would have held it back.
    local down = { gp = "login", aws = "disconnected" }
    local busy = { idle = 0, renews = { gp = { since = 1000, at = 1000 } } }
    local memory = { gp = { attempts = 3, lastTry = 1005 } }
    assert.is_nil(autoconnect.plan(pair(), down, memory, 1010, busy))
    -- Once a switch would have stopped asking, the ordinary rules are back.
    local later = 1000 + autoconnect.SWITCH_PATIENCE
    memory.gp.lastTry = later - 5
    assert.same(
      { id = "aws", verb = "connect", reason = "fallback" },
      autoconnect.plan(pair(), down, memory, later, busy)
    )
    -- Up is not the end of it: a tunnel says connected before its routes
    -- arrive, and the record stands until the adapter has seen it carry. With
    -- one at a time off, the other connection still waits.
    local off = pair({ exclusive = false, fallback = true })
    local up = { gp = "connected", aws = "disconnected" }
    assert.is_nil(autoconnect.plan(off, up, {}, 1010, context({ unrouted = {}, renews = busy.renews })))
    -- Once it carries, the adapter drops the record, and the other connection
    -- marked to autoconnect comes up as it always would.
    assert.same(
      { id = "aws", verb = "connect", reason = "wanted" },
      autoconnect.plan(off, up, {}, 1010, context({ unrouted = {}, renews = {} }))
    )
  end)

  it("holds nothing for a renewed connection this loop would not start", function()
    local off = pair({ exclusive = false, fallback = true })
    local down = { gp = "disconnected", aws = "disconnected" }
    local renews = { gp = { since = 1000, at = 1000 } }
    -- Still wanted: the line is held for it.
    assert.same(
      { id = "gp", verb = "connect", reason = "renew" },
      autoconnect.plan(off, down, {}, 1010, context({ unrouted = {}, renews = renews }))
    )
    -- Autoconnect switched off on it meanwhile.
    local unmarked = pair({ exclusive = false, fallback = true })
    unmarked.profiles[1].autoconnect = false
    assert.same(
      { id = "aws", verb = "connect", reason = "wanted" },
      autoconnect.plan(unmarked, down, {}, 1010, context({ unrouted = {}, renews = renews }))
    )
    -- Its client closed by hand (ADR 0031), or not running at all.
    local quit = context({ unrouted = {}, renews = renews, quitByHand = { GlobalProtect = true } })
    assert.same({ id = "aws", verb = "connect", reason = "fallback" }, autoconnect.plan(off, down, {}, 1010, quit))
    local gone = context({ unrouted = {}, renews = renews, appRunning = { GlobalProtect = false } })
    assert.same({ id = "aws", verb = "connect", reason = "fallback" }, autoconnect.plan(off, down, {}, 1010, gone))
  end)
end)

describe("autoconnect.renewDue", function()
  local RETRY, PATIENCE, COOLDOWN = autoconnect.SWITCH_RETRY, autoconnect.SWITCH_PATIENCE, autoconnect.RENEW_COOLDOWN

  it("is due when nothing has been tried", function()
    assert.is_true(autoconnect.renewDue(nil, 1000))
    assert.is_true(autoconnect.renewDue({}, 1000))
    assert.is_true(autoconnect.renewDue("yesterday", 1000))
  end)

  it("waits out the hour after a press that went through", function()
    local entry = { since = 1000, at = 1000 }
    assert.is_false(autoconnect.renewDue(entry, 1000 + COOLDOWN - 1))
    assert.is_true(autoconnect.renewDue(entry, 1000 + COOLDOWN))
  end)

  it("tries a refused press again on the switch's cadence while a switch would", function()
    local entry = { since = 1000, at = 1060, failed = true }
    assert.is_false(autoconnect.renewDue(entry, 1060 + RETRY - 1))
    assert.is_true(autoconnect.renewDue(entry, 1060 + RETRY))
    -- Without a latest press on record the first one counts.
    assert.is_true(autoconnect.renewDue({ since = 1000, failed = true }, 1000 + RETRY))
    assert.is_false(autoconnect.renewDue({ since = 1000, failed = true }, 1000 + RETRY - 1))
  end)

  it("stops trying once a switch would have, and waits for the hour from the first", function()
    -- The latest try is old enough for another one, and the patience is spent.
    local entry = { since = 1000, at = 1000 + PATIENCE - RETRY - 1, failed = true }
    assert.is_true(autoconnect.renewDue(entry, 1000 + PATIENCE - 1))
    assert.is_false(autoconnect.renewDue(entry, 1000 + PATIENCE))
    assert.is_false(autoconnect.renewDue(entry, 1000 + COOLDOWN - 1))
    assert.is_true(autoconnect.renewDue(entry, 1000 + COOLDOWN))
  end)
end)

describe("autoconnect.plan, an agent launchd no longer has", function()
  --- GlobalProtect first, wanted, with a second connection through the same
  --- client and the AWS one beside them.
  local function clients(overrides)
    local gp = {
      id = "gp",
      name = "GP",
      backend = "globalprotect",
      app = "GlobalProtect",
      autoconnect = true,
      order = 10,
    }
    for key, value in pairs(overrides or {}) do
      gp[key] = value
    end
    return assert(store.normalise({
      settings = { exclusive = false, fallback = true },
      profiles = {
        gp,
        { id = "gp2", name = "GP 2", backend = "globalprotect", app = "GlobalProtect", order = 15 },
        { id = "aws", name = "AWS", backend = "awsvpn", app = "AWS VPN Client", row = "w", order = 20 },
      },
    }))
  end

  local KEY = "agent:GlobalProtect"
  local down = { gp = "disconnected", gp2 = "disconnected", aws = "disconnected" }

  --- What the adapter measured on 2026-11-13 after the restart: launchd has no
  --- such service and no process of that name runs.
  local function gone(extra)
    local context = {
      agentLoaded = { GlobalProtect = false },
      agentSeen = { GlobalProtect = true },
      appRunning = { GlobalProtect = false },
    }
    for key, value in pairs(extra or {}) do
      context[key] = value
    end
    return context
  end

  local function first(cfg)
    return store.get(cfg, "gp")
  end

  it("loads it, under a verb and a memory key of its own", function()
    assert.same(
      { id = "gp", verb = "load", reason = "agent not loaded", key = KEY },
      autoconnect.plan(clients(), down, {}, 1000, gone())
    )
    assert.equals(KEY, autoconnect.agentKey("GlobalProtect"))
  end)

  it("loads before it presses, because there is nothing to press", function()
    -- With the client measured as running the connect would be allowed, and
    -- the load still comes first.
    local context = gone({ appRunning = { GlobalProtect = true } })
    local plan = autoconnect.plan(clients(), down, {}, 1000, context)
    assert.equals("load", plan.verb)
  end)

  it("leaves an agent alone that launchd has", function()
    local context = { agentLoaded = { GlobalProtect = true }, appRunning = { GlobalProtect = true } }
    assert.same(
      { id = "gp", verb = "connect", reason = "wanted" },
      autoconnect.plan(clients(), down, {}, 1000, context)
    )
  end)

  it("does not load back an agent it never saw loaded, so a quit outlives a reload", function()
    -- Quit from the menu, then Hammerspoon reloads: the hold is gone with it,
    -- and the agent has not been seen loaded since (ADR 0031).
    local unseen = gone({ agentSeen = {} })
    assert.is_false(autoconnect.agentMissing(first(clients()), unseen))
    local plan = autoconnect.plan(clients(), down, {}, 1000, unseen)
    assert.is_true(plan == nil or plan.verb ~= "load")
    -- A copy running beside launchd is a different case: somebody started the
    -- client, and launchd does not have it.
    local beside = gone({ agentSeen = {}, appRunning = { GlobalProtect = true } })
    assert.is_true(autoconnect.agentMissing(first(clients()), beside))
    assert.equals("load", autoconnect.plan(clients(), down, {}, 1000, beside).verb)
  end)

  it("loads nothing when nobody measured launchd", function()
    assert.same(
      { id = "gp", verb = "connect", reason = "wanted" },
      autoconnect.plan(clients(), down, {}, 1000, { appRunning = { GlobalProtect = true } })
    )
    assert.is_false(autoconnect.agentMissing(first(clients()), nil))
    assert.is_false(autoconnect.agentMissing(first(clients()), { agentLoaded = {} }))
  end)

  it("does not undo a quit somebody made from the menu", function()
    -- For this client the quit is the unload (ADR 0031, ADR 0033).
    local context = gone({ quitByHand = { GlobalProtect = true } })
    assert.is_nil(autoconnect.plan(clients(), down, {}, 1000, context))
    assert.is_false(autoconnect.agentMissing(first(clients()), context))
    assert.is_true(autoconnect.agentMissing(first(clients()), gone()))
  end)

  it("does nothing while everything is switched off", function()
    assert.is_nil(autoconnect.plan(clients(), down, {}, 1000, gone({ paused = true })))
  end)

  it("only loads the agent of a connection it would bring up", function()
    assert.is_nil(autoconnect.plan(clients({ autoconnect = false }), down, {}, 1000, gone()))
    -- A switch is that mark, for this session.
    local plan = autoconnect.plan(clients({ autoconnect = false }), down, {}, 1000, gone({ preferred = "gp" }))
    assert.equals("load", plan.verb)
  end)

  it("loads nothing for another connection while a switch is being pressed for", function()
    local context = gone({ preferred = "aws", switching = { id = "aws", since = 1000 } })
    local plan = autoconnect.plan(clients(), down, {}, 1000, context)
    assert.is_truthy(plan)
    assert.equals("aws", plan.id)
    assert.equals("connect", plan.verb)
  end)

  it("asks nothing of a backend that names no agent", function()
    local aws = store.get(clients(), "aws")
    assert.is_false(autoconnect.agentMissing(aws, { agentLoaded = { ["AWS VPN Client"] = false } }))
    assert.is_false(autoconnect.agentMissing({ id = "x", backend = "globalprotect" }, { agentLoaded = {} }))
    assert.is_false(autoconnect.agentMissing(nil, gone()))
  end)

  it("still loads while nobody is there, because a load presses nothing", function()
    -- ADR 0042 holds presses and anything that takes a tunnel down. This is
    -- neither: a command, and nothing of that name is running.
    for _, away in ipairs({ { locked = true }, { idle = autoconnect.IDLE_BEFORE_AWAY } }) do
      local plan = autoconnect.plan(clients(), down, {}, 1000, gone(away))
      assert.equals("load", plan and plan.verb)
    end
  end)

  describe("with a copy running beside launchd", function()
    local beside = { agentLoaded = { GlobalProtect = false }, appRunning = { GlobalProtect = true } }

    it("replaces it once every connection through it reads down", function()
      assert.same(
        { id = "gp", verb = "load", reason = "running beside launchd", key = KEY },
        autoconnect.plan(clients(), down, {}, 1000, beside)
      )
    end)

    it("leaves it alone while a connection through it is up, or cannot be read", function()
      -- Stopping the copy is a disconnect and costs a login (ADR 0033).
      for _, state in ipairs({ "connected", "connecting", "unknown" }) do
        local states = { gp = state, gp2 = "disconnected", aws = "disconnected" }
        local plan = autoconnect.plan(clients(), states, {}, 1000, beside)
        assert.is_true(plan == nil or plan.verb ~= "load", state)
      end
    end)

    it("counts the other connection through the same client", function()
      local states = { gp = "disconnected", gp2 = "connected", aws = "disconnected" }
      local plan = autoconnect.plan(clients(), states, {}, 1000, beside)
      assert.is_true(plan == nil or plan.verb ~= "load")
    end)

    it("does not count a tunnel through another client", function()
      local states = { gp = "disconnected", gp2 = "disconnected", aws = "connected" }
      assert.equals("load", autoconnect.plan(clients(), states, {}, 1000, beside).verb)
    end)

    it("loads over a reading that says up when no such process runs", function()
      -- A probe can lag. With no process of that name there is no tunnel to lose.
      local states = { gp = "connected", gp2 = "disconnected", aws = "disconnected" }
      local plan = autoconnect.plan(clients(), states, {}, 1000, gone())
      assert.equals("load", plan and plan.verb)
    end)
  end)

  describe("backing off", function()
    it("waits out the cooldown before it loads again, and doubles it", function()
      local memory = {}
      autoconnect.remember(memory, KEY, 1000)
      assert.is_nil(autoconnect.plan(clients(), down, memory, 1000 + autoconnect.COOLDOWN - 1, gone()))
      assert.equals("load", autoconnect.plan(clients(), down, memory, 1000 + autoconnect.COOLDOWN, gone()).verb)
      autoconnect.remember(memory, KEY, 2000)
      assert.is_nil(autoconnect.plan(clients(), down, memory, 2000 + autoconnect.COOLDOWN, gone()))
      assert.equals("load", autoconnect.plan(clients(), down, memory, 2000 + 2 * autoconnect.COOLDOWN, gone()).verb)
    end)

    it("never loads twice in a row on the timer", function()
      -- The adapter remembers the attempt it was handed. Ten seconds later the
      -- plan is the same question and must not be the same answer.
      local memory = {}
      local plan = autoconnect.plan(clients(), down, memory, 1000, gone())
      autoconnect.remember(memory, plan.key, 1000)
      assert.is_nil(autoconnect.plan(clients(), down, memory, 1010, gone()))
    end)

    it("keeps its own count, so a failed load does not slow the connect", function()
      local memory = {}
      autoconnect.remember(memory, KEY, 1000)
      local context = { agentLoaded = { GlobalProtect = true }, appRunning = { GlobalProtect = true } }
      assert.same(
        { id = "gp", verb = "connect", reason = "wanted" },
        autoconnect.plan(clients(), down, memory, 1001, context)
      )
    end)

    it("starts from nothing the next time, once launchd has it back", function()
      local memory = {}
      autoconnect.remember(memory, KEY, 1000)
      autoconnect.remember(memory, KEY, 1100)
      local back = { agentLoaded = { GlobalProtect = true }, appRunning = { GlobalProtect = true } }
      local up = { gp = "connected", gp2 = "disconnected", aws = "disconnected" }
      autoconnect.plan(clients(), up, memory, 1200, back)
      assert.equals(0, memory[KEY].attempts)
      assert.equals("load", autoconnect.plan(clients(), down, memory, 1201, gone()).verb)
    end)
  end)
end)
