local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L

-- The filters pane down the tab's right side. First its requirements (the required level), then
-- every stat the current results have, so each category offers its own, grouped as the
-- character sheet groups them: attributes, offense, defense, regeneration, resistances, sockets,
-- then anything else. Every filter is a range, "[min] - [max]", either end left empty for no
-- limit; each stat also has a box to show it as a results column.
local Stats = {}
ns.Stats = Stats

-- The stat groups, in the order the pane lists them, and every heading's text.
local GROUPS = { "CONTAINER", "ATTRIBUTES", "OFFENSE", "DEFENSE", "REGENERATION", "RESISTANCES",
  "SOCKETS", "OTHER" }
local GROUP_LABELS = {
  REQUIREMENTS = L["Requirements"],
  CONTAINER = L["Container"],
  ATTRIBUTES = L["Attributes"],
  OFFENSE = L["Offense"],
  DEFENSE = L["Defense"],
  REGENERATION = L["Regeneration"],
  RESISTANCES = L["Resistances"],
  SOCKETS = L["Sockets"],
  OTHER = L["Other"],
}
-- Stats the game reports by these keys (C_Item.GetItemStats): their group, and their place in
-- it (the character sheet's order). Resistances, school damage and sockets are recognised by
-- their keys' form; any other stat goes under OTHER, in name order.
local KNOWN_STATS = {
  BAG_SLOTS = { "CONTAINER", 1 },
  ITEM_MOD_STRENGTH_SHORT = { "ATTRIBUTES", 1 },
  ITEM_MOD_AGILITY_SHORT = { "ATTRIBUTES", 2 },
  ITEM_MOD_STAMINA_SHORT = { "ATTRIBUTES", 3 },
  ITEM_MOD_INTELLECT_SHORT = { "ATTRIBUTES", 4 },
  ITEM_MOD_SPIRIT_SHORT = { "ATTRIBUTES", 5 },
  ITEM_MOD_DAMAGE_PER_SECOND_SHORT = { "OFFENSE", 1 },
  ITEM_MOD_ATTACK_POWER_SHORT = { "OFFENSE", 2 },
  ITEM_MOD_RANGED_ATTACK_POWER_SHORT = { "OFFENSE", 3 },
  ITEM_MOD_SPELL_POWER_SHORT = { "OFFENSE", 4 },
  ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = { "OFFENSE", 5 },
  ITEM_MOD_SPELL_HEALING_DONE_SHORT = { "OFFENSE", 6 },
  ITEM_MOD_HIT_RATING_SHORT = { "OFFENSE", 7 },
  ITEM_MOD_CRIT_RATING_SHORT = { "OFFENSE", 8 },
  ITEM_MOD_HASTE_RATING_SHORT = { "OFFENSE", 9 },
  ITEM_MOD_EXPERTISE_RATING_SHORT = { "OFFENSE", 10 },
  ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT = { "OFFENSE", 11 },
  ITEM_MOD_SPELL_PENETRATION_SHORT = { "OFFENSE", 12 },
  ITEM_MOD_MASTERY_RATING_SHORT = { "OFFENSE", 13 },
  ITEM_MOD_VERSATILITY = { "OFFENSE", 14 },
  RESISTANCE0_NAME = { "DEFENSE", 1 },
  ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = { "DEFENSE", 2 },
  ITEM_MOD_DODGE_RATING_SHORT = { "DEFENSE", 3 },
  ITEM_MOD_PARRY_RATING_SHORT = { "DEFENSE", 4 },
  ITEM_MOD_BLOCK_RATING_SHORT = { "DEFENSE", 5 },
  ITEM_MOD_BLOCK_VALUE_SHORT = { "DEFENSE", 6 },
  ITEM_MOD_RESILIENCE_RATING_SHORT = { "DEFENSE", 7 },
  ITEM_MOD_HEALTH_REGEN_SHORT = { "REGENERATION", 1 },
  ITEM_MOD_HEALTH_REGENERATION_SHORT = { "REGENERATION", 2 },
  ITEM_MOD_MANA_REGENERATION_SHORT = { "REGENERATION", 3 },
}
-- Resistances (RESISTANCE1_NAME, holy, to RESISTANCE6_NAME, arcane) keep the game's order.
-- The game also reports them by school (ITEM_MOD_FIRE_RESISTANCE_SHORT), which sort the same way.
local RESISTANCE_PATTERN = "^RESISTANCE(%d+)_NAME$"
local SCHOOL_RESISTANCE_PATTERN = "_RESISTANCE"
local SOCKET_PATTERN = "SOCKET"
-- Other damage stats (a school's spell damage, such as holy) are offense, after the stats above,
-- in the game's school order; one naming no school comes after those that do.
local DAMAGE_PATTERN = "DAMAGE"
local SCHOOLS = { "HOLY", "FIRE", "NATURE", "FROST", "SHADOW", "ARCANE" }
local SCHOOL_PLACE_START = 100
-- The required level's key among the ranges and the results columns (no stat has it).
local LEVEL_KEY = "LEVEL"
Stats.LEVEL_KEY = LEVEL_KEY
local REQUIREMENT_LABELS = { [LEVEL_KEY] = L["Level"] }
-- A bag's slot count (AuctionSearch.lua adds it to a container's stats); the game has no stat
-- name for it, so it has its own.
local BAG_SLOTS_KEY = "BAG_SLOTS"
Stats.BAG_SLOTS_KEY = BAG_SLOTS_KEY
local OWN_LABELS = { [LEVEL_KEY] = L["Level"], [BAG_SLOTS_KEY] = L["Bag slots"] }

local scrollBox, clearButton, pane
local onFiltersChanged, onColumnToggled, onWidthChanged
-- Hidden font strings measuring stat names and headings, and the pane's width now.
local nameMeasurer, headingMeasurer
local paneWidth
-- The stats listed (stat key -> its list element, made once per stat) and how many, and whether
-- the list was built yet; the headings' and requirements' list elements; the ranges typed in,
-- by stat key (or LEVEL_KEY), kept from search to search; and the columns on show.
local listedKeys, elements, headings = {}, {}, {}
local listedCount, isListed = 0, false
local requirementElements = { { requirement = LEVEL_KEY } }
local minimums, maximums = {}, {}
local shownColumns

-- Returns a stat's name: the game's own short name for its key (ITEM_MOD_STAMINA_SHORT is
-- "Stamina"), or the key itself where the game has none. The level and bag slots have their
-- own ("Level", "Bag slots").
function Stats.GetName(statKey)
  if OWN_LABELS[statKey] then
    return OWN_LABELS[statKey]
  end
  local name = _G[statKey]
  return type(name) == "string" and name or statKey
end

-- True when a stat has a name (the game's, or one of the suite's own). Stats without one would
-- show as their raw keys (ITEM_MOD_...), so the pane and the results leave them out.
function Stats.IsNamed(statKey)
  return OWN_LABELS[statKey] ~= nil or type(_G[statKey]) == "string"
end

-- Returns a stat's school (1 holy to 6 arcane, as the game numbers them), or nil for none.
local function GetSchool(statKey)
  for i, school in ipairs(SCHOOLS) do
    if statKey:find(school, 1, true) then
      return i
    end
  end
end

-- Returns a damage stat's place among the offense stats: after the known ones, by school.
local function GetDamagePlace(statKey)
  return SCHOOL_PLACE_START + (GetSchool(statKey) or #SCHOOLS + 1)
end

-- Returns a stat's group, its place in the group's GROUPS order, and its place in the group.
local function Classify(statKey)
  local known = KNOWN_STATS[statKey]
  local group, place
  if known then
    group, place = known[1], known[2]
  else
    local resistance = tonumber(statKey:match(RESISTANCE_PATTERN))
    if resistance then
      group, place = "RESISTANCES", resistance
    elseif statKey:find(SCHOOL_RESISTANCE_PATTERN, 1, true) then
      group, place = "RESISTANCES", GetSchool(statKey)
    elseif statKey:find(SOCKET_PATTERN, 1, true) then
      group = "SOCKETS"
    elseif statKey:find(DAMAGE_PATTERN, 1, true) then
      group, place = "OFFENSE", GetDamagePlace(statKey)
    else
      group = "OTHER"
    end
  end
  for i, name in ipairs(GROUPS) do
    if name == group then
      return group, i, place
    end
  end
end

-- Orders stat keys as the pane lists them: by group, by place in it, then by name. The results
-- list orders its stat columns the same way, with the level column before them all.
function Stats.Compare(a, b)
  if a == LEVEL_KEY or b == LEVEL_KEY then
    return a == LEVEL_KEY and b ~= LEVEL_KEY
  end
  local _, groupA, placeA = Classify(a)
  local _, groupB, placeB = Classify(b)
  if groupA ~= groupB then
    return groupA < groupB
  end
  if placeA ~= placeB then
    -- Stats without a place come after those with one.
    return (placeA or math.huge) < (placeB or math.huge)
  end
  return Stats.GetName(a) < Stats.GetName(b)
end

-- Ticks a row's column box when its stat's (or the level's) column is on show.
local function UpdateTick(row)
  if row.statKey then
    row.column:SetChecked(shownColumns ~= nil and shownColumns[row.statKey] == true)
  end
end

-- Keeps one end of a row's range (bounds: minimums or maximums) as the player types it, and
-- again when the box loses focus; empty or 0 is no limit that way.
local function SetBound(row, bounds, value)
  local bound = value > 0 and value or nil
  if bounds[row.statKey] ~= bound then
    bounds[row.statKey] = bound
    onFiltersChanged()
  end
end

-- Makes one of a row's range boxes, keeping what is typed in bounds.
local function CreateRangeBox(row, bounds)
  local Style = Jukahama.Style
  -- Blizzard's number box reports through its own callbacks, also when it loses focus.
  local box = Style:CreateNumberBox(row, Style.Auction.NUMBER_BOX_WIDTH)
  box:SetOnValueChangedCallback(function(value, isUserInput)
    if isUserInput then
      SetBound(row, bounds, value)
    end
  end)
  box:SetOnValueFinalizedCallback(function(value)
    SetBound(row, bounds, value)
  end)
  box:SetScript("OnEnterPressed", EditBox_ClearFocus)
  return box
end

-- Shows or hides the stat's results column.
local function OnColumnClick(checkbox)
  onColumnToggled(checkbox:GetParent().statKey, checkbox:GetChecked())
end

-- Builds a pooled row's parts: a heading, or a column box, name and "[min] - [max]" boxes.
local function BuildRow(row)
  local Style = Jukahama.Style
  local spacing = Style.Layout.SPACING
  row.heading = Style:CreateText(row, "HEADER")
  row.heading:SetPoint("LEFT", Style.ColumnHeader.TEXT_INSET, 0)
  row.column = Style:CreateCheckbox(row, "")
  row.column:SetPoint("LEFT")
  row.column:SetScript("OnClick", OnColumnClick)
  row.maximum = CreateRangeBox(row, maximums)
  row.maximum:SetPoint("RIGHT", -spacing, 0)
  row.dash = Style:CreateText(row, "BODY")
  row.dash:SetPoint("RIGHT", row.maximum, "LEFT", -spacing, 0)
  row.dash:SetText(L["-"])
  row.minimum = CreateRangeBox(row, minimums)
  row.minimum:SetPoint("RIGHT", row.dash, "LEFT", -spacing, 0)
  row.label = Style:CreateText(row, "BODY")
  row.label:SetWordWrap(false)
end

-- Fills a pooled row for a heading, a requirement or a stat; both of the latter have a column
-- box.
local function InitRow(row, element)
  local Style = Jukahama.Style
  if not row.column then
    BuildRow(row)
  end
  local isHeading = element.heading ~= nil
  row.heading:SetShown(isHeading)
  row.minimum:SetShown(not isHeading)
  row.dash:SetShown(not isHeading)
  row.maximum:SetShown(not isHeading)
  row.label:SetShown(not isHeading)
  if isHeading then
    row.statKey, row.isRequirement = nil, false
    row.column:Hide()
    row.heading:SetText(element.heading)
    return
  end
  local key = element.requirement or element.statKey
  row.statKey, row.isRequirement = key, element.requirement ~= nil
  row.column:Show()
  row.label:ClearAllPoints()
  row.label:SetPoint("LEFT", row.column, "RIGHT", 0, 0)
  row.label:SetPoint("RIGHT", row.minimum, "LEFT", -Style.Layout.SPACING, 0)
  row.label:SetText(Stats.GetName(key))
  UpdateTick(row)
  local minimum, maximum = minimums[key], maximums[key]
  row.minimum:SetText(minimum and tostring(minimum) or "")
  row.maximum:SetText(maximum and tostring(maximum) or "")
end

-- Returns the pane width that fits its Clear filters button, its headings, its requirements and
-- its widest stat row (column box, name, range boxes), within Style.Auction's limits.
local function MeasureWidth(orderedKeys)
  local Style = Jukahama.Style
  local metrics = Style.Auction
  local spacing = Style.Layout.SPACING
  local inset = Style.ColumnHeader.TEXT_INSET
  local widest = clearButton:GetTextWidth() + Style.Button.TEXT_PADDING + spacing
  for _, label in pairs(GROUP_LABELS) do
    widest = math.max(widest, headingMeasurer:GetUnboundedStringWidthForText(label) + inset)
  end
  local rangeWidth = metrics.NUMBER_BOX_WIDTH * 2
    + nameMeasurer:GetUnboundedStringWidthForText(L["-"]) + spacing * 4
  for _, label in pairs(REQUIREMENT_LABELS) do
    widest = math.max(widest, Style.Checkbox.SIZE
      + nameMeasurer:GetUnboundedStringWidthForText(label) + rangeWidth)
  end
  for _, statKey in ipairs(orderedKeys) do
    widest = math.max(widest, Style.Checkbox.SIZE
      + nameMeasurer:GetUnboundedStringWidthForText(Stats.GetName(statKey)) + rangeWidth)
  end
  local width = math.ceil(widest) + Style.Layout.SCROLLBAR_GAP
  return math.min(math.max(width, metrics.STATS_MIN_WIDTH), metrics.STATS_MAX_WIDTH)
end

-- Builds the pane in parent. onFiltersChangedCallback runs when a range changes;
-- onColumnToggledCallback(statKey, isShown) when a column box is clicked;
-- onWidthChangedCallback(width) when the stats listed need the pane wider or narrower;
-- onClearCallback when the Clear filters button is clicked (after the ranges are cleared).
function Stats:Create(parent, onFiltersChangedCallback, onColumnToggledCallback,
    onWidthChangedCallback, onClearCallback)
  local Style = Jukahama.Style
  onFiltersChanged, onColumnToggled = onFiltersChangedCallback, onColumnToggledCallback
  onWidthChanged = onWidthChangedCallback
  nameMeasurer = Style:CreateText(parent, "BODY")
  nameMeasurer:Hide()
  headingMeasurer = Style:CreateText(parent, "HEADER")
  headingMeasurer:Hide()
  local metrics = Style.Auction
  local spacing = Style.Layout.SPACING
  pane = parent
  -- The pane lines up with the results list: a control on the column headers' row (the rarity
  -- menu, SetHeaderControl), the list of filters starting level with the results' first row,
  -- and the Clear filters button at its foot ending level with the results' last row.
  local firstRowTop = -(metrics.RESULTS_HEADER_TOP + Style.ColumnHeader.HEIGHT
    + metrics.RESULTS_LIST_GAP)
  -- Clears every filter: the ranges here, and through onClearCallback the view's own. Across
  -- the pane, short of its right edge by a gap.
  clearButton = Style:CreateButton(parent, L["Clear filters"])
  clearButton:SetPoint("BOTTOMLEFT", 0, metrics.RESULTS_LIST_BOTTOM)
  clearButton:SetPoint("BOTTOMRIGHT", -spacing, metrics.RESULTS_LIST_BOTTOM)
  clearButton:SetScript("OnClick", function()
    Stats:ClearRanges()
    onClearCallback()
  end)
  local view
  scrollBox, view = Style:CreateScrollList(parent)
  scrollBox:SetPoint("TOPLEFT", 0, firstRowTop)
  scrollBox:SetPoint("BOTTOMRIGHT", -Style.Layout.SCROLLBAR_GAP,
    metrics.RESULTS_LIST_BOTTOM + Style.Button.HEIGHT + spacing)
  view:SetElementInitializer("Frame", InitRow)
end

-- Places a control (the rarity menu) on the results' column headers' row, centred on it, and
-- spanning the pane short of its right edge by a gap as the buttons do.
function Stats:SetHeaderControl(control)
  local Style = Jukahama.Style
  local metrics = Style.Auction
  local rowMiddle = -(metrics.RESULTS_HEADER_TOP + Style.ColumnHeader.HEIGHT / 2)
  control:ClearAllPoints()
  control:SetPoint("LEFT", pane, "TOPLEFT", 0, rowMiddle)
  control:SetPoint("RIGHT", pane, "TOPRIGHT", -Style.Layout.SPACING, rowMiddle)
end

-- Adds a heading's list element to list, made once per group.
local function AddHeading(list, group)
  local heading = headings[group]
  if not heading then
    heading = { heading = GROUP_LABELS[group] }
    headings[group] = heading
  end
  list[#list + 1] = heading
end

-- Lists the requirements, then the named stats in statKeySet (stat key -> true) under their
-- groups' headings, with the columns in columnSet ticked. The list is only rebuilt when the
-- stats themselves changed, so a range box keeps focus while the results reload.
function Stats:SetStats(statKeySet, columnSet)
  shownColumns = columnSet
  local count, isSame = 0, isListed
  for statKey in pairs(statKeySet) do
    if Stats.IsNamed(statKey) then
      count = count + 1
      isSame = isSame and listedKeys[statKey] ~= nil
    end
  end
  if isSame and count == listedCount then
    scrollBox:ForEachFrame(UpdateTick)
    return
  end
  isListed = true
  wipe(listedKeys)
  listedCount = count
  local ordered = {}
  for statKey in pairs(statKeySet) do
    if Stats.IsNamed(statKey) then
      ordered[#ordered + 1] = statKey
    end
  end
  table.sort(ordered, Stats.Compare)
  local width = MeasureWidth(ordered)
  if width ~= paneWidth then
    paneWidth = width
    onWidthChanged(width)
  end
  -- The requirements come first, then the stats, each group's heading before its first stat.
  local list = {}
  AddHeading(list, "REQUIREMENTS")
  for _, element in ipairs(requirementElements) do
    list[#list + 1] = element
  end
  local lastGroup
  for _, statKey in ipairs(ordered) do
    local group = Classify(statKey)
    if group ~= lastGroup then
      lastGroup = group
      AddHeading(list, group)
    end
    local element = elements[statKey]
    if not element then
      element = { statKey = statKey }
      elements[statKey] = element
    end
    listedKeys[statKey] = element
    list[#list + 1] = element
  end
  Jukahama.Style:SetListEntries(scrollBox, list)
end

-- Returns the stat ranges typed, kept from search to search until cleared: two tables of stat
-- key -> value, the minimums and the maximums. The level range is among them under its own key,
-- which no stat has.
function Stats:GetRanges()
  return minimums, maximums
end

-- Returns the required level range typed: its minimum and maximum, each nil for no limit.
function Stats:GetLevelRange()
  return minimums[LEVEL_KEY], maximums[LEVEL_KEY]
end

-- Empties a row's range boxes, for ClearRanges.
local function ClearRowRange(row)
  if row.statKey then
    row.minimum:SetText("")
    row.maximum:SetText("")
  end
end

-- Forgets every range (stats and level), and empties the boxes on show.
function Stats:ClearRanges()
  wipe(minimums)
  wipe(maximums)
  scrollBox:ForEachFrame(ClearRowRange)
end
