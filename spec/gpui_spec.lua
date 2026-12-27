local gpui = require("vpnbar.gpui")

--- The session notice as it was measured on 27.12.2026, on screen since 04:08
--- and still there at 10:12 when the press after the unlock read it.
local function notice()
  return {
    role = "AXWindow",
    subrole = "AXStandardWindow",
    title = "GlobalProtect",
    nodes = {
      { role = "AXWindow", subrole = "AXStandardWindow", title = "GlobalProtect" },
      { role = "AXScrollArea" },
      { role = "AXWebArea" },
      {
        role = "AXStaticText",
        value = "Your GlobalProtect session will expire in 30 minutes. "
          .. "Please save your work before your session expires.",
      },
      { role = "AXButton", subrole = "AXCloseButton", pressable = true },
      { role = "AXButton", subrole = "AXZoomButton", pressable = true },
      { role = "AXGroup" },
      { role = "AXButton", subrole = "AXMinimizeButton", pressable = true },
      { role = "AXStaticText", value = "GlobalProtect" },
    },
  }
end

--- The panel with the tunnel up, measured on 27.12.2026 at 10:17.
local function connectedPanel()
  return {
    role = "AXWindow",
    subrole = "AXSystemDialog",
    nodes = {
      { role = "AXWindow", subrole = "AXSystemDialog", description = "Global Protect" },
      { role = "AXImage", description = "Panel Background Image Light" },
      { role = "AXImage", title = "Palo Alto Networks GlobalProtect" },
      { role = "AXPopUpButton", title = "Global Protect Options Menu", pressable = true },
      { role = "AXImage", description = "Panel Background Image Light" },
      { role = "AXImage", title = "GlobalProtect Connected" },
      { role = "AXStaticText", value = "Connected" },
      { role = "AXStaticText", value = "Best Available Gateway" },
      { role = "AXButton", title = "Disconnect", pressable = true },
    },
  }
end

--- The panel after the session ended. Not dumped: put together from the
--- screenshot of 27.12.2026 10:13 (a portal field and a Connect button under
--- the options menu) and from the failure line of the same minute, which
--- counted ten children on it. The portal is an invented one.
local function connectPanel()
  return {
    role = "AXWindow",
    subrole = "AXSystemDialog",
    nodes = {
      { role = "AXWindow", subrole = "AXSystemDialog", description = "Global Protect" },
      { role = "AXImage", description = "Panel Background Image Light" },
      { role = "AXImage", title = "Palo Alto Networks GlobalProtect" },
      { role = "AXPopUpButton", title = "Global Protect Options Menu", pressable = true },
      { role = "AXStaticText", value = "Not Connected" },
      { role = "AXTextField", value = "vpn.example.com" },
      { role = "AXButton", title = "Connect", pressable = true },
    },
  }
end

--- What a client with no window answers on a locked screen, measured on
--- 23.12.2026: the application itself, its menus underneath.
local function application()
  return {
    role = "AXApplication",
    title = "GlobalProtect",
    nodes = {
      { role = "AXApplication", title = "GlobalProtect" },
      { role = "AXMenuBarItem", title = "GlobalProtect", pressable = true },
    },
  }
end

--- The panel as ADR 0062 met it right after an unlock: a window with nothing
--- drawn in it yet.
local function emptyPanel()
  return {
    role = "AXWindow",
    subrole = "AXSystemDialog",
    nodes = { { role = "AXWindow", subrole = "AXSystemDialog" } },
  }
end

describe("gpui.panelAt, which window is the panel", function()
  it("finds Connect in the panel when the session notice comes first", function()
    local index, kind = gpui.panelAt({ notice(), connectPanel() }, { "connect" })
    assert.equals(2, index)
    assert.equals("button", kind)
  end)

  it("finds Disconnect in the panel beside the notice", function()
    local index, kind = gpui.panelAt({ notice(), connectedPanel() }, { "disconnect" })
    assert.equals(2, index)
    assert.equals("button", kind)
  end)

  it("takes no window while only the notice is open", function()
    assert.is_nil(gpui.panelAt({ notice() }, { "connect" }))
  end)

  it("takes the menu when the panel offers the verb nowhere else", function()
    local index, kind = gpui.panelAt({ notice(), connectedPanel() }, { "connect" })
    assert.equals(2, index)
    assert.equals("menu", kind)
  end)

  it("prefers a window with the control over an earlier one with only the menu", function()
    local index, kind = gpui.panelAt({ connectedPanel(), connectPanel() }, { "connect" })
    assert.equals(2, index)
    assert.equals("button", kind)
  end)

  it("does not take a panel with nothing drawn in it yet", function()
    assert.is_nil(gpui.panelAt({ emptyPanel() }, { "connect" }))
  end)

  it("does not take the application entry of a locked screen", function()
    assert.is_nil(gpui.panelAt({ application() }, { "connect" }))
  end)

  it("judges a read of the state by both verbs", function()
    local index, kind = gpui.panelAt({ notice(), connectPanel() })
    assert.equals(2, index)
    assert.equals("button", kind)
  end)

  it("answers nothing for no windows at all", function()
    assert.is_nil(gpui.panelAt({}, { "connect" }))
    assert.is_nil(gpui.panelAt(nil, { "connect" }))
  end)
end)

describe("gpui.kindOf", function()
  it("never counts a title-bar button as the control, whatever it is called", function()
    local window = notice()
    window.nodes[5].title = "Connect"
    assert.is_nil(gpui.kindOf(window, { "connect" }))
  end)

  it("does not count a control that cannot be pressed", function()
    local window = connectPanel()
    window.nodes[7].pressable = nil
    window.nodes[4] = { role = "AXImage" }
    assert.is_nil(gpui.kindOf(window, { "connect" }))
  end)

  it("matches the verb as a whole word, so Disconnect is not Connect", function()
    local window = connectedPanel()
    window.nodes[4] = { role = "AXImage" }
    assert.is_nil(gpui.kindOf(window, { "connect" }))
    assert.equals("button", gpui.kindOf(window, { "disconnect" }))
  end)

  it("reads the description too, where some controls keep their name", function()
    local window = emptyPanel()
    window.nodes[2] = { role = "AXButton", description = "Connect", pressable = true }
    assert.equals("button", gpui.kindOf(window, { "connect" }))
  end)

  it("skips entries that are not tables", function()
    local window = connectPanel()
    window.nodes[2] = "stray"
    assert.equals("button", gpui.kindOf(window, { "connect" }))
  end)

  it("is nil for something that is not a window", function()
    assert.is_nil(gpui.kindOf(nil, { "connect" }))
    assert.is_nil(gpui.kindOf("window", { "connect" }))
  end)
end)

describe("gpui.describe", function()
  it("names the notice by its title and the panel by its subrole", function()
    assert.equals(
      'AXStandardWindow "GlobalProtect" with 8, AXSystemDialog with 6',
      gpui.describe({ notice(), connectPanel() })
    )
  end)

  it("tells an empty panel from a missing one", function()
    assert.equals("AXSystemDialog with 0", gpui.describe({ emptyPanel() }))
    assert.equals("no window", gpui.describe({}))
    assert.equals("no window", gpui.describe(nil))
  end)

  it("names a window without a subrole by its role", function()
    assert.equals('AXApplication "GlobalProtect" with 1', gpui.describe({ application() }))
  end)

  it("never prints a value, so a portal's name stays out of the console", function()
    assert.is_nil(gpui.describe({ connectPanel() }):find("example", 1, true))
  end)

  it("shortens a long title", function()
    local window = notice()
    window.title = string.rep("x", 60)
    assert.equals(('AXStandardWindow "%s" with 8'):format(string.rep("x", 40)), gpui.describe({ window }))
  end)

  it("skips entries that are not tables", function()
    assert.equals("AXSystemDialog with 0", gpui.describe({ "stray", emptyPanel() }))
  end)
end)
