local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Module = ns.module

local debugprofilestop = debugprofilestop

-- The tab's pane in Blizzard's auction house: the search row along the top, categories on the
-- left, results in the middle and the stats pane on the right, laid out where Blizzard's own
-- panes sit (Style.Auction). Built the first time the tab opens, and filled on its first update
-- after each opening (CLAUDE.md section 9).
local View = {}
ns.View = View

local pane, searchBox, statusText, resultsPane, refreshButton
-- The last search sent (its text, category and that category's key), which Refresh sends again.
local lastText, lastCategory, lastKey
-- The item qualities (rarities) the rarity menu offers, Poor to Legendary, with the auction
-- house's filter for each; the ones ticked (all at first); and a reused list of filters to send.
local RARITY_FILTERS = {
  [Enum.ItemQuality.Poor] = Enum.AuctionHouseFilter.PoorQuality,
  [Enum.ItemQuality.Common] = Enum.AuctionHouseFilter.CommonQuality,
  [Enum.ItemQuality.Uncommon] = Enum.AuctionHouseFilter.UncommonQuality,
  [Enum.ItemQuality.Rare] = Enum.AuctionHouseFilter.RareQuality,
  [Enum.ItemQuality.Epic] = Enum.AuctionHouseFilter.EpicQuality,
  [Enum.ItemQuality.Legendary] = Enum.AuctionHouseFilter.LegendaryQuality,
}
local RARITY_NAME_FORMAT = "ITEM_QUALITY%d_DESC"
local shownRarities, rarityFilters = {}, {}
local rarityDropdown
-- The "Usable" and "Uncollected" boxes in the search row: sent with the next search as the
-- auction house's own filters (the game has no way to check either for results on show).
local usableBox, uncollectedBox
local isBuilt, isRefreshQueued = false, false
-- The category chosen in the list (from Blizzard's AuctionCategories), which the next search
-- uses, or nil for none; and the key of the one the results on show were searched in, which
-- their stat columns are remembered under.
local category, chosenKey, searchedKey
-- Reused lists: the entries passing the filters, and the stat columns on show.
local shown, columnKeys = {}, {}

-- True when an entry has loaded, has a ticked rarity, and is inside every range typed in the
-- stats pane: its required level, and each stat these results have (statKeys). Ranges for stats
-- they lack are kept for later searches but not applied, so one set on another category cannot
-- empty the list.
local function PassesFilters(entry, minimums, maximums, statKeys)
  if not entry.name or not entry.stats then
    return false
  end
  local minLevel, maxLevel = ns.Stats:GetLevelRange()
  local level = entry.requiredLevel
  if (minLevel and level < minLevel) or (maxLevel and level > maxLevel) then
    return false
  end
  if RARITY_FILTERS[entry.quality] and not shownRarities[entry.quality] then
    return false
  end
  for statKey, minimum in pairs(minimums) do
    if statKeys[statKey] and (entry.stats[statKey] or 0) < minimum then
      return false
    end
  end
  for statKey, maximum in pairs(maximums) do
    if statKeys[statKey] and (entry.stats[statKey] or 0) > maximum then
      return false
    end
  end
  return true
end

-- Widens the auction house when the results' columns want more than the results pane has
-- (resultsWidth wanted), up to the screen's right edge; narrows it again as columns go, never
-- below Style.Auction.WIDE_WIDTH.
local function FitWindowToColumns(resultsWidth)
  local metrics = Jukahama.Style.Auction
  local auctionHouse = AuctionHouseFrame
  local width = auctionHouse:GetWidth()
  local other = width - resultsPane:GetWidth()
  local available = UIParent:GetRight() - auctionHouse:GetLeft() - metrics.SCREEN_MARGIN
  local wanted = math.min(math.max(metrics.WIDE_WIDTH, other + resultsWidth), available)
  if math.abs(wanted - width) >= 1 then
    Jukahama.Movers:SetPanelWidth(auctionHouse, wanted)
  end
end

-- Rebuilds the columns, the stats pane, the results and the status line from the search.
local function Refresh()
  isRefreshQueued = false
  if not pane:IsShown() then
    return
  end
  local entries, statKeys = ns.Search:GetEntries()
  local columnSet = Module.db.statColumns[ns.Categories:GetColumnsKey(searchedKey)]
  wipe(columnKeys)
  if columnSet then
    for statKey in pairs(columnSet) do
      if statKey == ns.Stats.LEVEL_KEY or (statKeys[statKey] and ns.Stats.IsNamed(statKey)) then
        columnKeys[#columnKeys + 1] = statKey
      end
    end
    table.sort(columnKeys, ns.Stats.Compare)
  end
  ns.Results:SetColumns(columnKeys)
  ns.Stats:SetStats(statKeys, columnSet)
  wipe(shown)
  local minimums, maximums = ns.Stats:GetRanges()
  for i = 1, #entries do
    local entry = entries[i]
    if PassesFilters(entry, minimums, maximums, statKeys) then
      shown[#shown + 1] = entry
    end
  end
  ns.Results:SetEntries(shown, FitWindowToColumns)
  ns.Results:SetMessage(ns.Search:GetListMessage(#shown))
  statusText:SetText(ns.Search:GetStatusText(#shown))
end

-- Refreshes once after delay seconds (the next frame when nil), however many changes arrive
-- meanwhile.
function View:QueueRefresh(delay)
  if not isRefreshQueued and pane and pane:IsShown() then
    isRefreshQueued = true
    C_Timer.After(delay or 0, Refresh)
  end
end

-- Searches searchCategory (with its key) for text, keeping every filter set, and remembers the
-- search for the Refresh button.
local function SendSearch(text, searchCategory, key)
  lastText, lastCategory, lastKey = text, searchCategory, key
  refreshButton:Enable()
  -- The stat and level ranges and the rarities carry over to the new search until removed.
  searchedKey = key
  -- Every rarity ticked needs no filter at all; otherwise only the ticked ones are asked for.
  wipe(rarityFilters)
  local isEveryRarity = true
  for quality, filter in pairs(RARITY_FILTERS) do
    if shownRarities[quality] then
      rarityFilters[#rarityFilters + 1] = filter
    else
      isEveryRarity = false
    end
  end
  if isEveryRarity then
    wipe(rarityFilters)
  end
  if usableBox:GetChecked() then
    rarityFilters[#rarityFilters + 1] = Enum.AuctionHouseFilter.UsableOnly
  end
  if uncollectedBox:GetChecked() then
    rarityFilters[#rarityFilters + 1] = Enum.AuctionHouseFilter.UncollectedOnly
  end
  ns.Results:ClearSelection()
  local minLevel, maxLevel = ns.Stats:GetLevelRange()
  ns.Search:Send(text, searchCategory, minLevel, maxLevel,
    #rarityFilters > 0 and rarityFilters or nil)
  View:QueueRefresh()
end

-- Searches the chosen category for the search box's text. With neither a category nor any text
-- it would list the whole auction house, every page of which the tab loads, so it asks for one
-- instead.
local function RunSearch()
  searchBox:ClearFocus()
  if not category and searchBox:GetText() == "" then
    statusText:SetText(L["Choose a category or type a name, then search."])
    return
  end
  SendSearch(searchBox:GetText(), category, chosenKey)
end

-- The Refresh button: the last search again, as it was sent, with the filters set now.
local function OnRefreshClick()
  if lastText then
    SendSearch(lastText, lastCategory, lastKey)
  end
end

-- A category was chosen (or closed) in the list: the next search uses it. Only Search, or Enter
-- in the search row, starts one.
local function OnCategoryChosen(chosenCategory, key)
  category, chosenKey = chosenCategory, key
end

-- Shows or hides a stat's column for the category searched, remembered between sessions.
local function OnColumnToggled(statKey, isShown)
  local columns = Module.db.statColumns
  local key = ns.Categories:GetColumnsKey(searchedKey)
  local set = columns[key] or {}
  set[statKey] = isShown or nil
  columns[key] = next(set) and set or nil
  View:QueueRefresh()
end

-- Returns a rarity's name in its own colour ("Rare" in blue), for the rarity menu.
local function GetRarityLabel(quality)
  local _, _, _, hex = C_Item.GetItemQualityColor(quality)
  return Jukahama.Style:Colorize(_G[RARITY_NAME_FORMAT:format(quality)], hex)
end

-- True when a rarity is ticked in the rarity menu.
local function IsRarityShown(quality)
  return shownRarities[quality] == true
end

-- Names the rarity menu's choice on its button: every rarity, none, or how many.
local function GetRaritySummary()
  local count, total = 0, 0
  for quality in pairs(RARITY_FILTERS) do
    total = total + 1
    if shownRarities[quality] then
      count = count + 1
    end
  end
  if count == total then
    return L["All rarities"]
  elseif count == 0 then
    return L["No rarities"]
  end
  return L["Rarities: %d of %d"]:format(count, total)
end

-- Ticks or unticks a rarity, filtering the results on show at once; the next search sends it.
local function ToggleRarity(quality)
  shownRarities[quality] = not shownRarities[quality]
  -- The button shows this text when nothing is ticked, so it must follow the choice too.
  rarityDropdown:SetDefaultText(GetRaritySummary())
  View:QueueRefresh()
end

-- Makes the rarity menu in parent: Blizzard's dropdown with a check box per rarity, Poor to
-- Legendary.
local function CreateRarityDropdown(parent)
  local Style = Jukahama.Style
  for quality in pairs(RARITY_FILTERS) do
    shownRarities[quality] = true
  end
  local dropdown = Style:CreateDropdown(parent)
  dropdown:SetSelectionText(GetRaritySummary)
  dropdown:SetDefaultText(GetRaritySummary())
  dropdown:SetupMenu(function(_, root)
    for quality = Enum.ItemQuality.Poor, Enum.ItemQuality.Legendary do
      root:CreateCheckbox(GetRarityLabel(quality), IsRarityShown, ToggleRarity, quality)
    end
  end)
  return dropdown
end

-- The stats pane's Clear filters button: with its ranges (stats and level) gone, unticks the
-- stat columns of the category on show and ticks every rarity again, then filters the results
-- on show. The next search sends no filters.
local function ClearFilters()
  Module.db.statColumns[ns.Categories:GetColumnsKey(searchedKey)] = nil
  usableBox:SetChecked(false)
  uncollectedBox:SetChecked(false)
  for quality in pairs(RARITY_FILTERS) do
    shownRarities[quality] = true
  end
  rarityDropdown:SetDefaultText(GetRaritySummary())
  rarityDropdown:GenerateMenu()
  View:QueueRefresh()
end

-- Makes a check box in the search row for one of the auction house's own search filters, its
-- label ending a gap before rightNeighbour; it applies from the next search.
local function CreateSearchFilterBox(label, rightNeighbour)
  local Style = Jukahama.Style
  local spacing = Style.Layout.SPACING
  local box = Style:CreateCheckbox(pane, label)
  -- The box's label hangs off its right side, so the box sits that much further left.
  box:SetPoint("RIGHT", rightNeighbour, "LEFT",
    -(spacing * 2 + math.ceil(box.Text:GetUnboundedStringWidth())), 0)
  return box
end

-- Builds the panes the first time the tab opens.
local function Build()
  local Style = Jukahama.Style
  local metrics = Style.Auction
  local spacing = Style.Layout.SPACING

  local categoriesPane = CreateFrame("Frame", nil, pane)
  categoriesPane:SetPoint("TOPLEFT", metrics.EDGE, metrics.PANES_TOP)
  categoriesPane:SetPoint("BOTTOMLEFT", metrics.EDGE, metrics.PANES_BOTTOM)
  categoriesPane:SetWidth(metrics.CATEGORY_WIDTH)
  ns.Categories:Create(categoriesPane, OnCategoryChosen)

  local statsPane = CreateFrame("Frame", nil, pane)
  statsPane:SetPoint("TOPRIGHT", -metrics.EDGE, metrics.PANES_TOP)
  statsPane:SetPoint("BOTTOMRIGHT", -metrics.EDGE, metrics.PANES_BOTTOM)
  statsPane:SetWidth(metrics.STATS_MIN_WIDTH)
  -- The pane widens to fit its stats' names; the results take what is left.
  ns.Stats:Create(statsPane, function()
    View:QueueRefresh()
  end, OnColumnToggled, function(width)
    statsPane:SetWidth(width)
  end, ClearFilters)

  resultsPane = CreateFrame("Frame", nil, pane)
  resultsPane:SetPoint("TOPLEFT", categoriesPane, "TOPRIGHT", spacing, 0)
  resultsPane:SetPoint("BOTTOMRIGHT", statsPane, "BOTTOMLEFT", -spacing, 0)
  ns.Results:Create(resultsPane, function()
    View:QueueRefresh()
  end)

  -- The search row, right of the window's portrait: above the results and the stats pane.
  -- The Search button spans the filters pane, just above it and level with the search box, short
  -- of the pane's right edge by Blizzard's refresh button, which sits right of it (a gap either
  -- side). Refresh waits for a first search.
  local searchButton = Style:CreateButton(pane, L["Search"])
  local buttonGap = metrics.SEARCH_TOP - Style.Button.HEIGHT - metrics.PANES_TOP
  searchButton:SetPoint("BOTTOMLEFT", statsPane, "TOPLEFT", 0, buttonGap)
  searchButton:SetPoint("BOTTOMRIGHT", statsPane, "TOPRIGHT",
    -(spacing * 2 + metrics.REFRESH_SIZE), buttonGap)
  searchButton:SetScript("OnClick", RunSearch)
  refreshButton = CreateFrame("Button", nil, pane, Style.Templates.REFRESH_BUTTON)
  refreshButton:SetSize(metrics.REFRESH_SIZE, metrics.REFRESH_SIZE)
  refreshButton:SetPoint("LEFT", searchButton, "RIGHT", spacing, 0)
  refreshButton:SetScript("OnClick", OnRefreshClick)
  refreshButton:HookScript("OnEnter", function(button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip_SetTitle(GameTooltip, L["Search again"])
    GameTooltip:Show()
  end)
  refreshButton:HookScript("OnLeave", GameTooltip_Hide)
  refreshButton:Disable()

  -- Left of the Search button: the usable and uncollected boxes. The rarity menu heads the
  -- filters pane, on the results' column headers' row.
  uncollectedBox = CreateSearchFilterBox(L["Uncollected"], searchButton)
  usableBox = CreateSearchFilterBox(L["Usable"], uncollectedBox)
  rarityDropdown = CreateRarityDropdown(statsPane)
  ns.Stats:SetHeaderControl(rarityDropdown)
  searchBox = Style:CreateSearchBox(pane)
  searchBox:SetPoint("TOPLEFT", metrics.EDGE + metrics.CATEGORY_WIDTH + spacing
    + Style.Toolbar.SEARCH_INSET, metrics.SEARCH_TOP)
  searchBox:SetPoint("RIGHT", usableBox, "LEFT", -spacing * 2, 0)
  searchBox.Instructions:SetText(L["Search the auction house"])
  -- Hooked, not set: the template's own handler tidies the box.
  searchBox:HookScript("OnEnterPressed", RunSearch)

  -- The status line along the bottom, under the results.
  statusText = Style:CreateText(pane, "SMALL")
  statusText:SetPoint("BOTTOMLEFT", metrics.STATUS_LEFT, metrics.STATUS_BOTTOM)
  statusText:SetPoint("RIGHT", resultsPane, "RIGHT")

  -- Results stream in over many frames; sorting them all again every frame would hitch.
  ns.Search:SetChangedCallback(function()
    View:QueueRefresh(metrics.LOAD_REFRESH_SECONDS)
  end)
  isBuilt = true
end

-- Fills the pane on its first update after opening: still before that frame is drawn, but
-- outside the click that opened the tab.
local function FinishOpening()
  pane:SetScript("OnUpdate", nil)
  local start = debugprofilestop()
  ns.Categories:Fill()
  Refresh()
  -- Back from an item's buy screen: the item clicked is still highlighted, and comes into view.
  ns.Results:RevealSelected()
  Jukahama:Debug(("Auction: finished opening on its first update in %.1f ms"):format(
    debugprofilestop() - start))
end

-- Opens the tab's pane: widens the auction house for it, builds it the first time, and fills it
-- on its first update.
local function OnPaneShow()
  local start = debugprofilestop()
  -- At least the tab's width; a window grown for many columns (or kept wide on an item's buy
  -- screen) stays as it is, so returning to the tab never jumps.
  local wideWidth = Jukahama.Style.Auction.WIDE_WIDTH
  if AuctionHouseFrame:GetWidth() < wideWidth then
    Jukahama.Movers:SetPanelWidth(AuctionHouseFrame, wideWidth)
  end
  local isFirst = not isBuilt
  if isFirst then
    Build()
  end
  pane:SetScript("OnUpdate", FinishOpening)
  Jukahama:Debug(("Auction: opened in %.1f ms%s"):format(debugprofilestop() - start,
    isFirst and " (built the window)" or ""))
end

-- Searches every category for text, as asked of Blizzard's hidden search bar (by an addon such
-- as CraftersJournal); an empty search there is Blizzard's own and is left alone.
function View:SearchFor(text)
  if not isBuilt or text == "" then
    return
  end
  searchBox:SetText(text)
  category, chosenKey = nil, nil
  ns.Categories:ClearSelection()
  RunSearch()
end

-- Makes the tab's empty pane over the auction house; it is built when first shown.
function View:CreatePane(auctionHouse)
  pane = CreateFrame("Frame", nil, auctionHouse)
  pane:SetAllPoints()
  pane:Hide()
  pane:SetScript("OnShow", OnPaneShow)
  -- Leaving the tab or closing the auction house closes its rarity menu if open.
  pane:HookScript("OnHide", function(frame)
    Jukahama.Style:ClosePopupsIn(frame)
  end)
  -- Leaving the tab (or closing the auction house) gives it back its own width.
  self.pane = pane
  return pane
end
