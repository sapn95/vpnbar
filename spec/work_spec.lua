local work = require("vpnbar.work")

describe("work", function()
  it("starts idle", function()
    assert.is_false(work.busy(work.new(), 0))
  end)

  it("is busy from the first claim to the last release", function()
    local state = work.new()
    work.begin(state, 100)
    assert.is_true(work.busy(state, 100))
    work.finish(state)
    assert.is_false(work.busy(state, 100))
  end)

  it("stays busy while a second job is still running", function()
    -- The case this exists for: a click opens an app's window while the timer
    -- reads the state. The read finishing first must not clear the mark for the
    -- click, which is the longer of the two.
    local state = work.new()
    work.begin(state, 100)
    work.begin(state, 100)
    work.finish(state)
    assert.is_true(work.busy(state, 100))
    work.finish(state)
    assert.is_false(work.busy(state, 100))
  end)

  it("gives up on a job that never finished", function()
    local state = work.new()
    work.begin(state, 100, 20)
    assert.is_true(work.busy(state, 119))
    assert.is_false(work.busy(state, 120))
  end)

  it("forgets the expired job rather than expiring it again for ever", function()
    local state = work.new()
    work.begin(state, 100, 20)
    assert.is_false(work.busy(state, 200))
    -- Whatever went missing is gone, so the next real job is timed from now and
    -- not against a deadline it never asked for.
    work.begin(state, 300, 20)
    assert.is_true(work.busy(state, 310))
  end)

  it("takes the longest deadline of the jobs in flight", function()
    local state = work.new()
    work.begin(state, 100, 5)
    work.begin(state, 100, 60)
    assert.is_true(work.busy(state, 150))
  end)

  it("never counts below zero, so a stray release cannot hide the next job", function()
    local state = work.new()
    work.finish(state)
    work.finish(state)
    work.begin(state, 100)
    assert.is_true(work.busy(state, 100))
  end)

  it("treats no state at all as idle", function()
    assert.is_false(work.busy(nil, 0))
    assert.is_nil(work.begin(nil, 0))
    assert.is_nil(work.finish(nil))
  end)

  describe("WAKE_READS", function()
    it("looks several times, in order, over the first quarter minute", function()
      local previous = 0
      for _, read in ipairs(work.WAKE_READS) do
        assert.is_true(read.after > previous)
        previous = read.after
      end
      assert.is_true(#work.WAKE_READS > 1)
      assert.is_true(previous <= 30)
    end)

    it("only lets the last look start something", function()
      -- Waking is not a network. An early look reports; the one that may bring
      -- a tunnel up waits until there is something to bring it up over.
      for index, read in ipairs(work.WAKE_READS) do
        if index < #work.WAKE_READS then
          assert.is_not_true(read.autoconnect)
        else
          assert.is_true(read.autoconnect)
        end
      end
    end)

    it("comes back well inside a job's lifetime", function()
      -- Every read is claimed at the moment of the wake, so the last one has to
      -- land before the deadline expires it or the mark would go out early.
      assert.is_true(work.WAKE_READS[#work.WAKE_READS].after < work.LIFETIME)
    end)
  end)
end)
describe("work.freshStart", function()
  it("is a fresh start when nothing has happened yet", function()
    assert.is_true(work.freshStart(nil, 1000))
  end)

  it("swallows the unlock that follows a wake, because they are one arrival", function()
    assert.is_false(work.freshStart(1000, 1003), "three seconds later is the same person waking up")
    assert.is_false(work.freshStart(1000, 1000 + work.FRESH_START_DEBOUNCE - 1))
  end)

  it("counts a wake after a sleep as its own arrival, however soon it comes", function()
    assert.is_true(work.freshStart(1000, 1003, true))
    assert.is_false(work.freshStart(1000, 1003, false))
    assert.is_true(work.freshStart(nil, 1000, true))
  end)

  it("lets the next real one through once the schedule has had its time", function()
    assert.is_true(work.freshStart(1000, 1000 + work.FRESH_START_DEBOUNCE))
    assert.is_true(work.freshStart(1000, 5000))
  end)

  it("covers the whole wake schedule, so both events cannot run it twice", function()
    local last = work.WAKE_READS[#work.WAKE_READS].after
    assert.is_true(work.FRESH_START_DEBOUNCE >= last, "debounce outlasts the last wake read")
  end)

  it("says yes rather than swallowing one when the clock makes no sense", function()
    assert.is_true(work.freshStart("nonsense", 1000))
    assert.is_true(work.freshStart(1000, nil))
  end)

  -- os.time is wall clock, and a correction lands across a wake, which is the
  -- moment this gets asked. Reading a jump backwards as quiet would suppress
  -- every wake and unlock for as far back as the clock went.
  it("treats a clock that went backwards as a fresh start, not as quiet", function()
    assert.is_true(work.freshStart(1000, 990))
    assert.is_true(work.freshStart(1000, 1000 - 86400))
  end)
end)

describe("work.reopensArrival", function()
  it("reopens it for an arrival press that found nothing, a little while ago", function()
    assert.is_true(work.reopensArrival(1000, 1000))
    assert.is_true(work.reopensArrival(1000, 1000 + work.ARRIVAL_RETRY - 1))
  end)

  it("does not reopen it later than that, or with no failure on record", function()
    assert.is_false(work.reopensArrival(1000, 1000 + work.ARRIVAL_RETRY))
    assert.is_false(work.reopensArrival(nil, 1000))
    assert.is_false(work.reopensArrival(1000, nil))
  end)

  it("does not reopen it on a clock that went backwards", function()
    assert.is_false(work.reopensArrival(1000, 999))
  end)
end)

describe("work.arrivalReads", function()
  local function shape(reads)
    local out = {}
    for _, read in ipairs(reads) do
      out[#out + 1] = { read.after, read.autoconnect }
    end
    return out
  end

  it("keeps the early looks to reporting after a wake", function()
    -- Wi-Fi is still associating; see WAKE_READS.
    assert.same({ { 2, false }, { 6, false }, { 15, true } }, shape(work.arrivalReads(false, 5)))
  end)

  it("lets the looks past the settle press after an unlock on a Mac that stayed awake", function()
    -- The network never left, and the timer's next tick fell inside the
    -- client's wake transition three times out of three (ADR 0064).
    assert.same({ { 2, false }, { 6, true }, { 15, true } }, shape(work.arrivalReads(true, 5)))
  end)

  it("lets nothing press inside the settle", function()
    for _, read in ipairs(work.arrivalReads(true, 5)) do
      if read.after <= 5 then
        assert.is_false(read.autoconnect)
      end
    end
  end)

  it("reads a missing settle as a wake", function()
    assert.same(shape(work.arrivalReads(false, 5)), shape(work.arrivalReads(true, nil)))
  end)

  it("hands out copies, so a caller cannot change WAKE_READS", function()
    work.arrivalReads(true, 5)[2].autoconnect = "changed"
    assert.is_nil(work.WAKE_READS[2].autoconnect)
  end)
end)

describe("work.arrivalHoldsMark", function()
  it("holds it after a sleep, however fresh the last read looks", function()
    assert.is_true(work.arrivalHoldsMark(true, 1000, 1000, 10))
  end)

  it("leaves the mark alone after an unlock the timer kept reading through", function()
    assert.is_false(work.arrivalHoldsMark(false, 1000, 1000, 10))
    assert.is_false(work.arrivalHoldsMark(false, 1000, 1000 + work.READS_MISSED * 10, 10))
  end)

  it("holds it once the timer has missed reads, because then it read nothing", function()
    assert.is_true(work.arrivalHoldsMark(false, 1000, 1000 + work.READS_MISSED * 10 + 1, 10))
  end)

  it("measures the gap in the timer's own interval", function()
    assert.is_false(work.arrivalHoldsMark(false, 1000, 1000 + work.READS_MISSED * 60, 60))
    assert.is_true(work.arrivalHoldsMark(false, 1000, 1000 + work.READS_MISSED * 60 + 1, 60))
    assert.is_true(work.arrivalHoldsMark(false, 1000, 1000 + work.READS_MISSED * 10 + 1))
  end)

  it("holds it when nothing has been read yet, or the clock went backwards", function()
    assert.is_true(work.arrivalHoldsMark(false, nil, 1000, 10))
    assert.is_true(work.arrivalHoldsMark(false, 1000, 990, 10))
    assert.is_true(work.arrivalHoldsMark(false, "nonsense", 1000, 10))
    assert.is_true(work.arrivalHoldsMark(nil, nil, 1000, 10))
  end)
end)

describe("work.withinFreshStart", function()
  it("is the window the last fresh start opened", function()
    assert.is_true(work.withinFreshStart(1000, 1000))
    assert.is_true(work.withinFreshStart(1000, 1000 + work.FRESH_START_DEBOUNCE - 1))
    assert.is_false(work.withinFreshStart(1000, 1000 + work.FRESH_START_DEBOUNCE))
  end)

  it("covers every wake read, which is the point of it", function()
    local last = work.WAKE_READS[#work.WAKE_READS].after
    assert.is_true(work.withinFreshStart(1000, 1000 + last))
  end)

  it("is false before any fresh start, and across a clock that went backwards", function()
    assert.is_false(work.withinFreshStart(nil, 1000))
    assert.is_false(work.withinFreshStart(1000, 990))
    assert.is_false(work.withinFreshStart("nonsense", 1000))
  end)

  it("lasts as long as it is told to, and still not across a clock that went backwards", function()
    assert.is_true(work.withinFreshStart(1000, 1000 + work.FRESH_START_DEBOUNCE, 600))
    assert.is_true(work.withinFreshStart(1000, 1599, 600))
    assert.is_false(work.withinFreshStart(1000, 1600, 600))
    assert.is_false(work.withinFreshStart(1000, 990, 600))
    assert.is_false(work.withinFreshStart(nil, 1000, 600))
  end)

  it("is the other side of freshStart", function()
    for _, since in ipairs({ 0, 5, 19, 20, 21, 500 }) do
      assert.not_equals(
        work.freshStart(1000, 1000 + since),
        work.withinFreshStart(1000, 1000 + since),
        "since=" .. since
      )
    end
  end)

  describe("guarded", function()
    it("runs the body with its arguments and says it finished", function()
      local seen
      local run = work.guarded(function(a, b)
        seen = a + b
      end, function()
        error("not reached")
      end)
      assert.is_true(run(2, 3))
      assert.are.equal(5, seen)
    end)

    it("reports an error instead of raising it", function()
      -- The case this exists for: Hammerspoon stops a repeating timer for good
      -- the first time its callback raises (ADR 0053).
      local reported
      local run = work.guarded(function()
        error("boom")
      end, function(err)
        reported = err
      end)
      assert.is_false(run())
      assert.truthy(reported:find("boom", 1, true))
    end)

    it("hands over a traceback that names where it went wrong", function()
      local reported
      work.guarded(function()
        local missing = nil
        return missing.field
      end, function(err)
        reported = err
      end)()
      assert.truthy(reported:find("stack traceback", 1, true))
      assert.truthy(reported:find("work_spec.lua", 1, true))
    end)

    it("swallows a report that raises in turn", function()
      local run = work.guarded(function()
        error("first")
      end, function()
        error("second")
      end)
      assert.has_no.errors(function()
        assert.is_false(run())
      end)
    end)

    it("reports an error that is not a string with where it was raised", function()
      local reported
      work.guarded(function()
        error({ code = 7 })
      end, function(err)
        reported = err
      end)()
      assert.are.equal("string", type(reported))
      assert.truthy(reported:find("stack traceback", 1, true))
      assert.truthy(reported:find("work_spec.lua", 1, true))
    end)
  end)
end)

-- A press without a menu-bar item leaves the panel open: Escape right after a
-- Connect could close the login it asked for (ADR 0057).
describe("work.panelSettled", function()
  local connect = { wanted = "connect", at = 1000 }
  local disconnect = { wanted = "disconnect", at = 1000 }

  it("leaves the panel alone while a connect is under way", function()
    for _, state in ipairs({ "login", "connecting", "disconnected", "unknown" }) do
      assert.is_nil(work.panelSettled(connect, state, 1010), state)
    end
    assert.is_nil(work.panelSettled(connect, nil, 1010))
  end)

  it("closes it once the connection is up", function()
    assert.equals("close", work.panelSettled(connect, "connected", 1010))
  end)

  it("closes it once a disconnect has gone through", function()
    assert.is_nil(work.panelSettled(disconnect, "connected", 1010))
    assert.is_nil(work.panelSettled(disconnect, "unknown", 1010))
    assert.equals("close", work.panelSettled(disconnect, "disconnected", 1010))
    assert.equals("close", work.panelSettled(disconnect, "login", 1010))
  end)

  it("stops claiming it after two minutes, or when the clock went back", function()
    assert.equals("close", work.panelSettled(connect, "connected", 1000 + work.PANEL_LEFT_OPEN - 1))
    assert.equals("forget", work.panelSettled(connect, "connected", 1000 + work.PANEL_LEFT_OPEN))
    assert.equals("forget", work.panelSettled(connect, "login", 999))
  end)
end)
