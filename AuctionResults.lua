local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L

local GameTooltip = GameTooltip

-- The results list in the middle of the tab: one row per kind of item listed, with columns for
-- its name, any stats the player picked, how many are listed and the lowest price. Clicking a
-- column header sorts by it; clicking a row opens Blizzard's own buy screen for it.
local Results = {}
ns.Results = Results

-- The fixed columns' keys (what sorting by each compares).
local NAME, QUANTITY, PRICE = "name", "quantity", "price"

local math_max, math_ceil, math_floor = math.max, math.ceil, math.floor

-- Stat values with fractions (damage per second) show at most this many decimals.
local DECIMALS_FORMAT = "%.2f"

local scrollBox, headerBar, measurer
-- What the list says while it has no rows, and the spinner (with "Searching") while it loads.
local messageText, spinner
local headers = {}
-- The columns on show, left to right: { key, label, isStat, width (measured; the name column
-- takes what is left), left, right }, reused.
local columns = {}
local columnCount = 0
local sortKey, isDescending = PRICE, false
-- The entry last clicked (whose buy screen opened), kept highlighted for the way back.
local selectedEntry
local onSortChanged

-- Returns the column number i's table, made the first time there are that many.
local function GetColumn(i)
  local column = columns[i]
  if not column then
    column = {}
    columns[i] = column
  end
  return column
end

-- Returns header button number i, made the first time there are that many columns.
local function GetHeader(i)
  local header = headers[i]
  if not header then
    header = Jukahama.Style:CreateColumnHeader(headerBar, "")
    header:SetScript("OnClick", function(button)
      Results:SetSort(button.column.key, button.column.isStat)
    end)
    headers[i] = header
  end
  return header
end

-- Returns a number as shown: whole numbers as they are, others rounded to two decimals with
-- any trailing zeros dropped (12.50 shows as 12.5).
local function FormatNumber(value)
  if value == math_floor(value) then
    return tostring(value)
  end
  local text = DECIMALS_FORMAT:format(value):gsub("0+$", ""):gsub("%.$", "")
  return text
end

-- Returns an entry's price as shown, and its width; worked out once per entry, as a listing's
-- price never changes.
local function GetPriceText(entry)
  if not entry.priceText then
    entry.priceText = Jukahama.Style:FormatMoney(entry.price)
    entry.priceWidth = measurer:GetUnboundedStringWidthForText(entry.priceText)
  end
  return entry.priceText, entry.priceWidth
end

-- Returns an entry's value in a stat column, or in the level column its required level.
local function GetStatValue(entry, key)
  if key == ns.Stats.LEVEL_KEY then
    return entry.requiredLevel
  end
  return entry.stats[key]
end

-- Returns an entry's item link: its sample listing's (with its random suffix), else the item's.
local function GetItemLink(entry)
  local itemKey = entry.itemKey
  return C_AuctionHouse.GetItemKeySampleLink(itemKey) or ("item:" .. itemKey.itemID)
end

-- Returns the widest content of column number i among entries: its widest price, or for numbers
-- (quantities, stats) the width of the largest, which has the most digits.
local function MeasureContent(i, entries)
  local key = columns[i].key
  if key == PRICE then
    -- A price with the owned-listing checkmark after it is that much wider.
    local metrics = Jukahama.Style.Auction
    local markWidth = Jukahama.Style.Layout.SPACING + metrics.OWNED_ICON_SIZE
    local widest = 0
    for e = 1, #entries do
      local entry = entries[e]
      local _, width = GetPriceText(entry)
      widest = math_max(widest, width + (entry.ownsListing and markWidth or 0))
    end
    return widest
  end
  local largest = 0
  for e = 1, #entries do
    local entry = entries[e]
    local value
    if key == QUANTITY then
      value = entry.quantity
    else
      value = GetStatValue(entry, key) or 0
    end
    largest = math_max(largest, value)
  end
  return measurer:GetUnboundedStringWidthForText(FormatNumber(largest))
end

-- Sizes every column after the name to fit its header (with room for its sort arrow) and its
-- widest content among entries, plus the label inset either side, as the browser window's
-- columns do (BrowserColumns.lua). Returns the width all of them want, the name column at its
-- preferred width; the name column is given whatever is left once the window is sized.
local function MeasureColumns(entries)
  local metrics = Jukahama.Style.ColumnHeader
  local inset = metrics.TEXT_INSET
  local fixed = 0
  for i = 2, columnCount do
    local header = GetHeader(i)
    header:SetText(columns[i].label)
    local width = math_max(header.Text:GetUnboundedStringWidth() + metrics.ARROW_GAP
      + header.Arrow:GetWidth(), MeasureContent(i, entries))
    columns[i].width = math_ceil(width) + inset * 2
    fixed = fixed + columns[i].width
  end
  return fixed + Jukahama.Style.Auction.NAME_PREFERRED_WIDTH, fixed
end

-- Places the header buttons for the columns on show, at their measured widths.
local function LayoutHeaders()
  local Style = Jukahama.Style
  local x = 0
  for i = 1, columnCount do
    local column = columns[i]
    local header = GetHeader(i)
    local width = column.width
    header.column = column
    header:SetText(column.label)
    header:ClearAllPoints()
    header:SetPoint("TOPLEFT", x, 0)
    header:SetWidth(width)
    Style:SetColumnSortArrow(header, column.key == sortKey, isDescending)
    header:Show()
    column.left, column.right = x, x + width
    x = x + width
  end
  for i = columnCount + 1, #headers do
    headers[i]:Hide()
  end
end

-- Returns a row's text for column number i, made the first time a row needs that many.
local function GetCellText(row, i)
  local text = row.cells[i]
  if not text then
    text = Jukahama.Style:CreateText(row, "BODY")
    text:SetWordWrap(false)
    row.cells[i] = text
  end
  return text
end

-- Shows the item's tooltip: the sample listing's link, else the item with its suffix; and says
-- so when some of the listings are the player's own.
local function OnRowEnter(row)
  local entry = row.entry
  local itemKey = entry.itemKey
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  local link = C_AuctionHouse.GetItemKeySampleLink(itemKey)
  if link then
    GameTooltip:SetHyperlink(link)
  else
    GameTooltip:SetItemKey(itemKey.itemID, itemKey.itemLevel, itemKey.itemSuffix,
      C_AuctionHouse.GetItemKeyRequiredLevel(itemKey))
  end
  if entry.ownsListing then
    GameTooltip_AddBlankLineToTooltip(GameTooltip)
    GameTooltip_AddNormalLine(GameTooltip, L["Some of these listings are yours."])
  end
  GameTooltip:Show()
end

-- Hides the row's tooltip.
local function OnRowLeave(row)
  if GameTooltip:IsOwned(row) then
    GameTooltip:Hide()
  end
end

-- Opens the tab's item view for the row's item (its listings and buying), remembering the item
-- so the list shows it again on the way back. A modified click is Blizzard's own instead:
-- Shift links the item in chat, Ctrl shows it in the dressing room.
local function OnRowClick(row)
  if IsModifiedClick() and HandleModifiedItemClick(GetItemLink(row.entry)) then
    return
  end
  C_Sound.PlaySound(Jukahama.Style.ClickSounds.ON)
  selectedEntry = row.entry
  ns.ItemView:Open(row.entry)
end

-- Fills a pooled row for an entry, in the columns on show.
local function InitRow(row, entry)
  local Style = Jukahama.Style
  local metrics = Style.ItemGrid
  if not row.cells then
    row.cells = {}
    row:SetScript("OnEnter", OnRowEnter)
    row:SetScript("OnLeave", OnRowLeave)
    row:SetScript("OnClick", OnRowClick)
    Style:SetUpRowHighlight(row)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(metrics.LIST_ICON_SIZE, metrics.LIST_ICON_SIZE)
    row.icon:SetPoint("LEFT", Style.ColumnHeader.TEXT_INSET, 0)
    row.name = Style:CreateText(row, "BODY")
    row.name:SetWordWrap(false)
    row.name:SetPoint("LEFT", row.icon, "RIGHT", metrics.SPACING, 0)
    row.owned = row:CreateTexture(nil, "ARTWORK")
    row.owned:SetAtlas(Style.Atlases.OWNED_AUCTION)
    row.owned:SetSize(Style.Auction.OWNED_ICON_SIZE, Style.Auction.OWNED_ICON_SIZE)
  end
  row.entry = entry
  Style:SetRowSelected(row, entry == selectedEntry)
  row.icon:SetTexture(entry.icon)
  row.name:SetText(entry.name)
  -- Only the colour: the fourth value returned is the quality's hex string, not an alpha.
  local r, g, b = C_Item.GetItemQualityColor(entry.quality)
  row.name:SetTextColor(r, g, b)
  row.name:SetPoint("RIGHT", row, "LEFT", columns[1].right, 0)
  local inset = Style.ColumnHeader.TEXT_INSET
  for i = 2, columnCount do
    local column = columns[i]
    local text = GetCellText(row, i)
    text:ClearAllPoints()
    text:SetPoint("LEFT", column.left + inset, 0)
    text:SetPoint("RIGHT", row, "LEFT", column.right - inset, 0)
    -- Costs line up on the left (Style.Money); counts and stats on the right, digit under digit.
    if column.key == PRICE then
      text:SetJustifyH(Style.Money.COST_JUSTIFY_H)
      local priceText, priceWidth = GetPriceText(entry)
      text:SetText(priceText)
      -- Blizzard's checkmark after the price when some listings are the player's own.
      row.owned:ClearAllPoints()
      row.owned:SetPoint("LEFT", text, "LEFT", priceWidth + Style.Layout.SPACING, 0)
      row.owned:SetShown(entry.ownsListing == true)
    elseif column.key == QUANTITY then
      text:SetJustifyH("RIGHT")
      text:SetText(entry.quantity)
    else
      text:SetJustifyH("RIGHT")
      local value = GetStatValue(entry, column.key)
      text:SetText(value and FormatNumber(value) or "")
    end
    text:Show()
  end
  for i = columnCount + 1, #row.cells do
    row.cells[i]:Hide()
  end
end

-- Builds the list in parent, its column headers along its top; onSortChangedCallback runs when
-- a header is clicked.
function Results:Create(parent, onSortChangedCallback)
  local Style = Jukahama.Style
  onSortChanged = onSortChangedCallback
  local metrics = Style.Auction
  -- As Blizzard's results list: headers along the top, the inset and its background below them.
  ns.AddBlizzardBackdrop(parent, AuctionHouseFrame.BrowseResultsFrame.ItemList.Background,
    Style.ColumnHeader.HEIGHT, true)
  headerBar = CreateFrame("Frame", nil, parent)
  headerBar:SetPoint("TOPLEFT", metrics.RESULTS_HEADER_LEFT, -metrics.RESULTS_HEADER_TOP)
  headerBar:SetPoint("TOPRIGHT", -metrics.RESULTS_HEADER_RIGHT, -metrics.RESULTS_HEADER_TOP)
  headerBar:SetHeight(Style.ColumnHeader.HEIGHT)
  -- Measures text widths in the rows' font without showing anything.
  measurer = Style:CreateText(headerBar, "BODY")
  measurer:Hide()
  local view
  scrollBox, view = Style:CreateScrollList(parent, Style.ItemGrid.LIST_ROW_HEIGHT)
  scrollBox:SetPoint("TOPLEFT", headerBar, "BOTTOMLEFT", 0, -metrics.RESULTS_LIST_GAP)
  scrollBox:SetPoint("RIGHT", headerBar)
  scrollBox:SetPoint("BOTTOM", 0, metrics.RESULTS_LIST_BOTTOM)
  view:SetElementInitializer("Button", InitRow)

  -- Said over the list while it has no rows, as on Blizzard's: a line of text near the top, or
  -- the loading spinner with "Searching" above it.
  messageText = Style:CreateText(parent, "HEADER")
  messageText:SetPoint("TOP", scrollBox, "TOP", 0, -metrics.MESSAGE_TOP)
  messageText:SetPoint("LEFT", scrollBox, "LEFT")
  messageText:SetPoint("RIGHT", scrollBox, "RIGHT")
  messageText:SetJustifyH("CENTER")
  messageText:Hide()
  spinner = CreateFrame("Frame", nil, parent, Style.Templates.SPINNER)
  spinner:SetSize(metrics.SPINNER_SIZE, metrics.SPINNER_SIZE)
  spinner:SetPoint("CENTER", scrollBox)
  local searching = Style:CreateText(spinner, "HUGE")
  searching:SetPoint("BOTTOM", spinner, "TOP", 0, metrics.SEARCHING_GAP)
  searching:SetText(SEARCHING)
  spinner:Hide()
end

-- Shows a message over the list while it has no rows (text), or the loading spinner (isSearching);
-- neither when it has rows (text nil, isSearching false).
function Results:SetMessage(text, isSearching)
  messageText:SetText(text or "")
  messageText:SetShown(text ~= nil)
  spinner:SetShown(isSearching)
end

-- Sets the columns: the name, the stat columns (stat keys in statColumnKeys, in order), the
-- quantity and the price. They are measured and laid out by SetEntries, which follows.
function Results:SetColumns(statColumnKeys)
  local column = GetColumn(1)
  column.key, column.label, column.isStat = NAME, L["Name"], false
  columnCount = 1
  for _, statKey in ipairs(statColumnKeys) do
    columnCount = columnCount + 1
    column = GetColumn(columnCount)
    column.key, column.label, column.isStat = statKey, ns.Stats.GetName(statKey), true
  end
  columnCount = columnCount + 1
  column = GetColumn(columnCount)
  column.key, column.label, column.isStat = QUANTITY, L["Available"], false
  columnCount = columnCount + 1
  column = GetColumn(columnCount)
  column.key, column.label, column.isStat = PRICE, L["Price"], false
  -- A stat column that went away cannot stay the sort.
  local isSortShown = false
  for i = 1, columnCount do
    isSortShown = isSortShown or columns[i].key == sortKey
  end
  if not isSortShown then
    sortKey, isDescending = PRICE, false
  end
end

-- Brings the item last clicked back into view, without gliding, for the return from its buy
-- screen. Nothing happens when it is no longer listed.
function Results:RevealSelected()
  if selectedEntry then
    scrollBox:ScrollToElementData(selectedEntry, ScrollBoxConstants.AlignNearest, 0,
      ScrollBoxConstants.NoScrollInterpolation)
  end
end

-- Forgets the item last clicked, for a new search.
function Results:ClearSelection()
  selectedEntry = nil
end

-- Sorts by a column: a new column sorts its natural way (stats highest first, others lowest
-- first); the same column again turns the order round.
function Results:SetSort(key, isStat)
  if key == sortKey then
    isDescending = not isDescending
  else
    sortKey, isDescending = key, isStat == true
  end
  LayoutHeaders()
  onSortChanged()
end

-- Compares two entries by the sort column, then by name and price so ties keep a steady order.
local function Compare(a, b)
  local left, right
  if sortKey == NAME then
    left, right = a.name, b.name
  elseif sortKey == PRICE then
    left, right = a.price, b.price
  elseif sortKey == QUANTITY then
    left, right = a.quantity, b.quantity
  else
    left, right = GetStatValue(a, sortKey) or 0, GetStatValue(b, sortKey) or 0
  end
  if left ~= right then
    if isDescending then
      return left > right
    end
    return left < right
  end
  if a.name ~= b.name then
    return a.name < b.name
  end
  return a.price < b.price
end

-- Shows entries (all loaded), sorted by the chosen column, with every column sized to fit them;
-- keeps the scroll position. onWidthWanted(width) runs once the columns are measured, with the
-- width the list wants (its columns, and its insets either side), so the window can make room
-- before the name column takes what is left.
function Results:SetEntries(shownEntries, onWidthWanted)
  local metrics = Jukahama.Style.Auction
  table.sort(shownEntries, Compare)
  local wanted, fixed = MeasureColumns(shownEntries)
  onWidthWanted(wanted + metrics.RESULTS_HEADER_LEFT + metrics.RESULTS_HEADER_RIGHT)
  columns[1].width = math_max(metrics.NAME_MIN_WIDTH, headerBar:GetWidth() - fixed)
  LayoutHeaders()
  Jukahama.Style:SetListEntries(scrollBox, shownEntries)
end
