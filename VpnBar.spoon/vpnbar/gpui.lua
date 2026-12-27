--- Telling GlobalProtect's panel apart from its other windows, without
--- touching any of them.
---
--- The panel is not the only window the client opens. Thirty minutes before
--- the gateway ends a session it puts up a notice, and that notice stays on
--- screen until somebody closes it, long after the session it warned about is
--- over. Measured on 27.12.2026, the two side by side:
---
---     AXWindow/AXStandardWindow "GlobalProtect"   AXWindow/AXSystemDialog
---       AXStaticText "Your GlobalProtect           AXPopUpButton "Global Protect
---         session will expire in 30 minutes…"        Options Menu"
---       AXButton/AXCloseButton                     AXStaticText "Connected"
---       AXButton/AXZoomButton                      AXButton "Disconnect"
---       AXButton/AXMinimizeButton
---
--- Which of the two comes first in `AXWindows` is up to the client, and it was
--- the notice. A press that took the first window read the notice, found no
--- Connect in it and gave up twice on a panel that offered Connect right
--- beside it ([ADR 0065](../../docs/adr/0065-the-panel-is-the-window-that-holds-it.md)).
---
--- So a window is the panel because of what is in it: the options menu, or a
--- control that names one of the verbs. Not because of where it is in the
--- list, and not because of its subrole, since the panel that `open` brings up
--- without a menu-bar item (ADR 0057) was never measured.
---
--- Every window is `{ role, subrole, title, nodes }`, with `nodes` the flat
--- run the adapter's `flatten` yields: `{ role, subrole, title, description,
--- value, pressable }` per element. The adapter presses; this file decides
--- which window.

local parse = require("vpnbar.parse")

local gpui = {}

--- The verbs a panel offers in one state or the other. A read of the state
--- passes no verbs of its own and is judged by these.
gpui.VERBS = { "connect", "disconnect" }

--- The buttons every standard window carries in its title bar. They are
--- pressable and belong to no panel, so they never make a window one.
gpui.WINDOW_BUTTONS = {
  AXCloseButton = true,
  AXZoomButton = true,
  AXMinimizeButton = true,
  AXFullScreenButton = true,
}

local function words(node)
  local parts = {}
  for _, key in ipairs({ "title", "description", "value" }) do
    if type(node[key]) == "string" then
      parts[#parts + 1] = node[key]
    end
  end
  return table.concat(parts, " "):lower()
end

local function namesAny(node, verbs)
  local text = words(node)
  for _, verb in ipairs(verbs) do
    if parse.namesVerb(text, verb) then
      return true
    end
  end
  return false
end

--- What one window holds for a press: "button" when a control in it names one
--- of `verbs`, "menu" when it has only the options menu, nil when it is not
--- the panel at all.
--- @param window table
--- @param verbs table|nil
--- @return string|nil
function gpui.kindOf(window, verbs)
  if type(window) ~= "table" or window.role ~= "AXWindow" then
    return nil
  end
  verbs = verbs or gpui.VERBS
  local menu = false
  for _, node in ipairs(window.nodes or {}) do
    if type(node) == "table" then
      if node.role == "AXPopUpButton" then
        menu = true
      elseif node.pressable and not gpui.WINDOW_BUTTONS[node.subrole] and namesAny(node, verbs) then
        return "button"
      end
    end
  end
  return menu and "menu" or nil
end

--- Which window is the panel, and what it holds.
---
--- A window with the control itself wins over one with only the menu, so a
--- second window that happens to carry a menu cannot hide the button.
--- @param windows table list of windows
--- @param verbs table|nil
--- @return number|nil index, string|nil kind
function gpui.panelAt(windows, verbs)
  local menuAt
  for index, window in ipairs(windows or {}) do
    local kind = gpui.kindOf(window, verbs)
    if kind == "button" then
      return index, kind
    end
    if kind == "menu" and not menuAt then
      menuAt = index
    end
  end
  if menuAt then
    return menuAt, "menu"
  end
  return nil, nil
end

--- How many of a window's nodes are not the window itself, which `flatten`
--- yields first.
local function contents(window)
  local count = 0
  for index, node in ipairs(window.nodes or {}) do
    if index > 1 and type(node) == "table" then
      count = count + 1
    end
  end
  return count
end

--- The windows as the console names them when no panel turned up: subrole,
--- title and size, so a notice reads as a notice and an empty panel as one.
--- Titles only. Values can hold a portal's name and stay out of the console.
--- @param windows table list of windows
--- @return string
function gpui.describe(windows)
  local parts = {}
  for _, window in ipairs(windows or {}) do
    if type(window) == "table" then
      local name = tostring(window.subrole or window.role)
      if type(window.title) == "string" and window.title ~= "" then
        name = ("%s %q"):format(name, window.title:sub(1, 40))
      end
      parts[#parts + 1] = ("%s with %d"):format(name, contents(window))
    end
  end
  return #parts > 0 and table.concat(parts, ", ") or "no window"
end

return gpui
