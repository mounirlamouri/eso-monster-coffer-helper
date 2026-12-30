-- Runs GamepadSettings.lua on the real list of options, with stand-ins for the
-- game's gamepad dialog and its checkbox and dropdown controls.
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

local dialogInfo, shown, released = nil, 0, 0
local menuEntry, explanation
local gamepad = true
local color = { UnpackRGB = function() return 1, 1, 1 end }
local function Nothing() end

local FAKE = {
    GAMEPAD_DIALOGS = { PARAMETRIC = "parametric" },
    ZO_GAMEPAD_COMPONENT_COLORS = { UNSELECTED_INACTIVE = color, SELECTED_ACTIVE = color },
    SCREEN_NARRATION_MANAGER = { QueueDialog = Nothing, RegisterDialogDropdown = Nothing },
    SETTING_PANEL_ACCOUNT = 1,
    ZO_GAMEPAD_OPTIONS_CATEGORY_SORT_ORDER = { 100 },
    ZO_GamepadEntryData = { New = function(_, text)
        return { text = text, SetIconTintOnSelection = Nothing }
    end },
    GAMEPAD_OPTIONS = { RegisterCustomCategory = function(_, entry) menuEntry = entry end },
    GAMEPAD_TOOLTIPS = { LayoutTextBlockTooltip = function(_, _, text) explanation = text end },
    ZO_GenericGamepadDialog_ShowTooltip = Nothing,
    ZO_GenericGamepadDialog_HideTooltip = function() explanation = nil end,
    GetString = function(id) return tostring(id) end,
    IsInGamepadPreferredMode = function() return gamepad end,
    ZO_Dialogs_RegisterCustomDialog = function(_, info) dialogInfo = info end,
    ZO_Dialogs_ShowGamepadDialog = function() shown = shown + 1 end,
    ZO_Dialogs_ReleaseDialogOnButtonPress = function() released = released + 1 end,
    ZO_GenericGamepadDialog_RefreshText = Nothing,
    -- What the game's checkbox does: reads `checked`, and calls `setChecked`
    -- with the new state when it is pressed.
    ZO_GamepadCheckBoxTemplate_Setup = function(control, data)
        control.checkBox.checked = data.checked(data)
        control.checkBox.toggleFunction = data.setChecked
    end,
    ZO_GamepadCheckBoxTemplate_OnClicked = function(control)
        local box = control.checkBox
        box.checked = not box.checked
        box:toggleFunction(box.checked)
    end,
}
-- String ids are plain globals in the game; here each stands for its name.
FAKE.SI_MCH_TITLE = "Monster Coffer Helper"
for _, id in ipairs({ "PANEL", "CHAT", "TOOLTIPS", "CONFIRM", "LOCK", "RESET_POS", "MAXSETS", "DISPLAY" }) do
    FAKE["SI_MCH_SET_" .. id] = id
    FAKE["SI_MCH_SET_" .. id .. "_TT"] = id .. " explained"
end

local function Dropdown()
    local dropdown = { items = {}, deactivated = 0 }
    for _, name in ipairs({ "SetNormalColor", "SetHighlightedColor", "SetSelectedItemTextColor",
                            "SetSortsItems", "UpdateItems" }) do
        dropdown[name] = Nothing
    end
    function dropdown:ClearItems() self.items = {} end
    function dropdown:CreateItemEntry(name, callback) return { name = name, callback = callback } end
    function dropdown:AddItem(entry) self.items[#self.items + 1] = entry end
    function dropdown:SelectItemByIndex(index, ignoreCallback)
        self.selected = self.items[index].name
        if not ignoreCallback then self.items[index].callback(self, self.selected, self.items[index]) end
    end
    function dropdown:Activate() self.active = true end
    function dropdown:Deactivate() self.deactivated = self.deactivated + 1 end
    return dropdown
end

local saved = {}
for name, value in pairs(FAKE) do
    saved[name] = rawget(_G, name)
    _G[name] = value
end
local savedDb, savedUI = MCH.db, MCH.UI

local ok, err = pcall(function()
    local redraws = 0
    MCH.db = { showPanel = true, chatMessage = true, tooltips = true, confirmPurchases = true,
               lockPanel = false, maxSetsListed = 6 }
    MCH.UI = { Refresh = function() redraws = redraws + 1 end }

    MCH.GamepadSettings.Initialize()

    print("\nthe gamepad settings")
    check("are in the Options menu", menuEntry.text, "Monster Coffer Helper")
    check("after Add-Ons", menuEntry.sortOrder > 101, true)
    menuEntry.callback()
    check("and open from there", shown, 1)
    local entries, names = dialogInfo.parametricList, {}
    for i, entry in ipairs(entries) do names[i] = entry.text or entry.header end
    check("list what applies to the gamepad store", table.concat(names, ","),
        "PANEL,CHAT,TOOLTIPS,CONFIRM,MAXSETS")

    -- Opens the dialog and presses the select button on entry `i`.
    local target
    local dialog = { setupFunc = Nothing, entryList = {
        GetTargetControl = function() return target.control end,
        GetTargetData = function() return target.data end,
    } }
    dialogInfo.setup(dialog)
    local function Select(i)
        local data = { dialog = dialog }
        for key, value in pairs(entries[i].templateData) do data[key] = value end
        target = { data = data, control = { checkBox = {}, dropdown = Dropdown() } }
        data.setup(target.control, data, true)
        return target.control
    end
    local function Press() dialogInfo.buttons[1].callback(dialog) end

    local control = Select(1)
    check("a checkbox starts at the saved value", control.checkBox.checked, true)
    Press()
    check("pressing it saves the change", MCH.db.showPanel, false)
    Press()
    check("pressing again turns it back on", MCH.db.showPanel, true)

    Select(4)
    Press()
    check("each checkbox has its own setting", MCH.db.confirmPurchases, false)
    check("and leaves the others alone", MCH.db.chatMessage and MCH.db.tooltips, true)

    dialogInfo.parametricListOnSelectionChangedCallback(dialog, nil, target.data)
    check("the selected one is explained", explanation, "CONFIRM explained")

    print("\nthe number of sets")
    redraws = 0
    local dropdown = Select(5).dropdown
    check("offers 1 to 15", #dropdown.items, 15)
    check("starts at the saved value", dropdown.selected, "6")
    check("and drawing it changes nothing", redraws, 0)
    Press()
    check("pressing it opens the list", dropdown.active, true)
    dropdown:SelectItemByIndex(10)
    check("picking a value saves it", MCH.db.maxSetsListed, 10)
    check("and redraws the panel", redraws, 1)

    print("\nclosing and opening")
    dialogInfo.buttons[2].callback(dialog)
    check("Back closes it", released, 1)
    dialogInfo.onHidingCallback(dialog)
    check("with its list closed too", dropdown.deactivated, 1)
    MCH.Settings.Open()
    check("/coffer settings opens it in gamepad mode", shown, 2)
    gamepad = false
    MCH.Settings.Open()
    check("but not in keyboard mode", shown, 2)
end)

for name in pairs(FAKE) do _G[name] = saved[name] end
MCH.db, MCH.UI = savedDb, savedUI
if not ok then error(err, 0) end

print(string.format("\n%d check(s), %d failure(s)\n", checks, failures))
if failures > 0 then error("gamepad settings tests failed", 0) end
