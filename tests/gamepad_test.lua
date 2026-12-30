-- Runs Gamepad.lua against a stand-in for the gamepad store, which clears and
-- redraws its two tooltips in the same order as the game does.
--
-- Run with: py -3 tests/run.py

local failures, checks = 0, 0

local function check(label, actual, expected)
    checks = checks + 1
    if actual == expected then
        print(string.format("  ok    %s", label))
    else
        failures = failures + 1
        print(string.format("  FAIL  %s  -> got %s, want %s", label, tostring(actual), tostring(expected)))
    end
end

local MCH = MonsterCofferHelper
local Gamepad = MCH.Gamepad

print("\nthe panel's paragraphs")
do
    local paragraphs = Gamepad.Paragraphs("a\nb\n\nc\n\n\nd")
    check("blank lines separate them", #paragraphs, 3)
    check("lines stay together", table.concat(paragraphs[1], ","), "a,b")
    check("two blank lines count once", table.concat(paragraphs[3], ","), "d")
    check("one line is one paragraph", #Gamepad.Paragraphs("a"), 1)
end

--------------------------------------------------------------------------------
-- The stand-in game
--------------------------------------------------------------------------------

-- Sections write straight into their tooltip's list of lines.
local function Tooltip()
    local tooltip = { lines = {} }
    function tooltip:GetStyle(name) return { name = name } end
    function tooltip:HasControls() return #self.lines > 0 end
    function tooltip:AddLine(text) self.lines[#self.lines + 1] = text end
    function tooltip:AcquireSection()
        return { lines = {}, AddLine = function(section, text) section.lines[#section.lines + 1] = text end }
    end
    function tooltip:AddSection(section)
        for _, text in ipairs(section.lines) do self:AddLine(text) end
    end
    return tooltip
end

local left, right = Tooltip(), Tooltip()
local tips = { LEFT = left, RIGHT = right }
local previewing, comparable, gamepad = false, false, true

local FAKE = {
    ZO_MODE_STORE_BUY = 1,
    GAMEPAD_LEFT_TOOLTIP = "LEFT",
    GAMEPAD_RIGHT_TOOLTIP = "RIGHT",
    ZO_Tooltip = {},
    ZO_ColorDef = { New = function() return {} end },
    IsInGamepadPreferredMode = function() return gamepad end,
    ITEM_PREVIEW_GAMEPAD = { IsInteractionCameraPreviewEnabled = function() return previewing end },
    GetString = function(id) return tostring(id) end,
    zo_strformat = function(id) return tostring(id) end,
    ZO_PostHook = function(object, name, hook)
        local original = object[name]
        object[name] = function(...)
            original(...)
            hook(...)
        end
    end,
}
-- Any name it doesn't know is a layout function, looked up on ZO_Tooltip.
FAKE.GAMEPAD_TOOLTIPS = setmetatable({
    GetTooltip = function(_, side) return tips[side] end,
}, {
    __index = function(_, name)
        return function(_, side, ...)
            tips[side].lines = {}
            FAKE.ZO_Tooltip[name](tips[side], ...)
        end
    end,
})

local list = { active = true, selected = { slotIndex = 1 } }
function list:IsActive() return self.active end
function list:GetTargetData() return self.selected end

local BuyTab = {}
BuyTab.__index = BuyTab
function BuyTab:OnSelectedItemChanged(itemData)
    if itemData then left.lines = { "game text" } end
    self:UpdatePreview(itemData)
end
function BuyTab:UpdatePreview(itemData)
    right.lines = (itemData and comparable) and { "worn item" } or {}
end
local buyTab = setmetatable({ list = list, keybindStripDescriptor = {} }, BuyTab)
FAKE.STORE_WINDOW_GAMEPAD = { components = { buyTab } }

local saved = {}
for name, value in pairs(FAKE) do
    saved[name] = rawget(_G, name)
    _G[name] = value
end
local savedDb, savedCurrent = MCH.db, MCH.Store.current
local savedForVendor, savedCounts = MCH.Advisor.ForVendor, MCH.Advisor.CofferCounts
local savedBody, savedName = MCH.Format.PanelBody, MCH.Model.GetVendorName

local function Select(slotIndex)
    list.selected = { slotIndex = slotIndex }
    buyTab:OnSelectedItemChanged(list.selected)
end

local ok, err = pcall(function()
    MCH.db = { showPanel = true, tooltips = true }
    MCH.Store.current = nil
    MCH.Advisor.ForVendor = function()
        return { verdict = MCH.VERDICT_MYSTERY, chanceNew = 0.5, mysteryPerNew = 2, curatedPerNew = 8 }
    end
    MCH.Advisor.CofferCounts = function() return 2, 6 end
    MCH.Format.PanelBody = function() return "line one\n\nline two" end
    MCH.Model.GetVendorName = function() return "Urgarlag" end

    Gamepad.Initialize()

    print("\nthe settings button")
    local button = buyTab.keybindStripDescriptor[1]
    check("is on the Buy tab", button and button.keybind, "UI_SHORTCUT_TERTIARY")
    check("is hidden at any other merchant", button.visible(), false)
    MCH.Store.current = {}
    check("shows at a quartermaster", button.visible(), true)
    MCH.Store.current = nil

    print("\nopening a store")
    -- The game draws its store first; our scan comes after.
    Select(1)
    check("any other merchant is left alone", #left.lines + #right.lines, 1)
    MCH.Store.current = { vendorId = 3, mysteryIndex = 1, curatedIndexToSetIds = { [2] = { 101, 102 } } }
    Gamepad.OnOpenStore()
    check("the first coffer gets its lines", table.concat(left.lines, ","),
        "game text,SI_MCH_TT_CHANCE,SI_MCH_TT_COST,SI_MCH_TT_BEST")
    check("the panel shows on the right", table.concat(right.lines, ","), "Urgarlag,line one,line two")

    print("\nmoving through the list")
    Select(2)
    check("a curated coffer gets its own lines", table.concat(left.lines, ","),
        "game text,SI_MCH_TT_SET_MISSING,SI_MCH_TT_COST,SI_MCH_TT_WORSE")
    check("the panel is drawn once", #right.lines, 3)
    Select(9)
    check("an item that isn't a coffer gets none", #left.lines, 1)
    check("the panel stays", #right.lines, 3)
    comparable = true
    Select(9)
    check("the game's comparison wins over the panel", table.concat(right.lines, ","), "worn item")
    comparable = false
    previewing = true
    Select(9)
    check("the panel makes way for an item preview", #right.lines, 0)
    previewing = false
    buyTab:OnSelectedItemChanged(nil)
    check("nothing is drawn as the tab closes", #right.lines, 0)

    print("\nsettings and the toggle")
    Select(1)
    check("the toggle works in the store", Gamepad.Toggle(), true)
    check("and hides the panel", #right.lines, 0)
    Gamepad.Toggle()
    check("and brings it back", #right.lines, 3)
    MCH.db.showPanel = false
    MCH.db.tooltips = false
    Gamepad.OnOpenStore()
    check("no panel when it is turned off", #right.lines, 0)
    check("no lines when tooltips are turned off", #left.lines, 1)
    list.active = false
    right.lines = { "sell tab" }
    Gamepad.Refresh()
    check("another tab's tooltip is not touched", right.lines[1], "sell tab")
    gamepad = false
    check("the toggle is left to the window in keyboard mode", Gamepad.Toggle(), false)
    gamepad = true
    MCH.Store.current = nil
    check("and away from a quartermaster", Gamepad.Toggle(), false)
end)

for name in pairs(FAKE) do _G[name] = saved[name] end
MCH.db, MCH.Store.current = savedDb, savedCurrent
MCH.Advisor.ForVendor, MCH.Advisor.CofferCounts = savedForVendor, savedCounts
MCH.Format.PanelBody, MCH.Model.GetVendorName = savedBody, savedName
if not ok then error(err, 0) end

print(string.format("\n%d check(s), %d failure(s)\n", checks, failures))
if failures > 0 then error("gamepad tests failed", 0) end
