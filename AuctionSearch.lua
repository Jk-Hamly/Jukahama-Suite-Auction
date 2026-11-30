local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Module = ns.module

local debugprofilestop = debugprofilestop
local C_AuctionHouse = C_AuctionHouse

-- The tab's searches. The auction house keeps one set of browse results for the whole game, so
-- a search sent anywhere else (Blizzard's Buy tab, Auctionator) replaces ours; the tab notices
-- and stops following them. Every page of a search is loaded, as filtering and sorting by stats
-- need them all, and each kind of item's stats are read from its sample link a few at a time per
-- frame (Style.Auction.FRAME_BUDGET_MS) as they arrive.
local Search = {}
ns.Search = Search

-- Results come back cheapest first; the tab sorts them itself afterwards.
local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
-- Item links for items without a sample listing: plain, and with a random suffix.
local PLAIN_LINK_FORMAT = "item:%d"
local SUFFIX_LINK_FORMAT = "item:%d::::::%d"
-- Followed while one of the tab's searches is the auction house's current one.
local RESULT_EVENTS = {
  "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
  "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
  "AUCTION_HOUSE_BROWSE_FAILURE",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
  "ITEM_KEY_ITEM_INFO_RECEIVED",
  "GET_ITEM_INFO_RECEIVED",
  "EXTRA_BROWSE_INFO_RECEIVED",
}

-- One entry per kind of item listed: { result (Blizzard's browse result), itemKey, name,
-- quality, icon, requiredLevel, quantity, price, stats (stat key -> value) }. name and stats
-- are nil until the item's data has loaded.
local entries = {}
-- Entries waiting to be read, queue[queueStart] to queue[queueEnd] (kept as indexes: the read
-- part of the queue is cleared as it goes, and Lua's # is undefined on a table with holes); and
-- those waiting for item data to load.
local queue, queueStart, queueEnd, waiting = {}, 1, 0, {}
-- Every stat key some loaded entry has, for the stats pane.
local statKeys = {}
local driver
local state = "IDLE"
local isFollowing, isSending, wantsMore = false, false, false
-- While paused (an item view is open), no more pages are asked for, so the item's own query is
-- not kept waiting behind them by the auction house's throttle.
local isPaused = false
local pendingQuery
local onChanged

-- Calls the change callback (the view queues one refresh per frame from it).
local function NotifyChanged()
  if onChanged then
    onChanged()
  end
end

-- Reads an entry's name and stats; false while the game is still loading the item's data.
local function LoadEntry(entry)
  local itemKey = entry.itemKey
  if not entry.name then
    local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
    if not info then
      return false
    end
    entry.name, entry.quality, entry.icon = info.itemName, info.quality, info.iconFileID
    entry.requiredLevel = C_AuctionHouse.GetItemKeyRequiredLevel(itemKey)
  end
  if not entry.stats then
    -- The sample link when the auction house has one; else a link built from the item and its
    -- random suffix ("of the Bear"), which sits seventh in an item link. Without the suffix,
    -- such items would read as having none of their stats.
    local link = C_AuctionHouse.GetItemKeySampleLink(itemKey)
    if not link then
      local suffix = itemKey.itemSuffix
      -- UNVERIFIED: that ItemKey.itemSuffix is the link's random suffix ID on Forever.
      link = suffix ~= 0 and SUFFIX_LINK_FORMAT:format(itemKey.itemID, suffix)
        or PLAIN_LINK_FORMAT:format(itemKey.itemID)
    end
    local stats = C_Item.GetItemStats(link)
    if not stats then
      C_Item.RequestLoadItemDataByID(itemKey.itemID)
      return false
    end
    -- A bag's (or quiver's) slot count, which the auction house gives as its extra browse info,
    -- as its own Containers column shows; it counts as a stat, so it filters, sorts and shows as
    -- a column like one. Until the auction house has it, the entry waits for it.
    local classID = select(6, C_Item.GetItemInfoInstant(itemKey.itemID))
    if classID == Enum.ItemClass.Container or classID == Enum.ItemClass.Quiver then
      local slots = C_AuctionHouse.GetExtraBrowseInfo(itemKey)
      if not slots then
        return false
      end
      stats[ns.Stats.BAG_SLOTS_KEY] = slots
    end
    entry.stats = stats
    for key in pairs(stats) do
      statKeys[key] = true
    end
  end
  return true
end

-- Reads queued entries until this frame's budget is spent; goes on next frame while any remain.
local function ProcessQueue()
  local deadline = debugprofilestop() + Jukahama.Style.Auction.FRAME_BUDGET_MS
  local isChanged = false
  while queueStart <= queueEnd do
    local entry = queue[queueStart]
    queue[queueStart] = nil
    queueStart = queueStart + 1
    if LoadEntry(entry) then
      isChanged = true
    else
      waiting[#waiting + 1] = entry
    end
    if debugprofilestop() > deadline then
      break
    end
  end
  if queueStart > queueEnd then
    queueStart, queueEnd = 1, 0
    driver:SetScript("OnUpdate", nil)
  end
  if isChanged then
    NotifyChanged()
  end
end

-- Queues entries for reading and starts the per-frame reader.
local function Enqueue(entry)
  queueEnd = queueEnd + 1
  queue[queueEnd] = entry
  driver:SetScript("OnUpdate", ProcessQueue)
end

-- Drops every entry, and everything queued or waiting to be read.
local function ClearEntries()
  wipe(entries)
  wipe(statKeys)
  wipe(waiting)
  wipe(queue)
  queueStart, queueEnd = 1, 0
  if driver then
    driver:SetScript("OnUpdate", nil)
  end
end

-- Adds Blizzard browse results as entries.
local function AddResults(results)
  for i = 1, #results do
    local result = results[i]
    local entry = {
      result = result,
      itemKey = result.itemKey,
      quantity = result.totalQuantity,
      price = result.minPrice,
      ownsListing = result.containsOwnerItem,
    }
    entries[#entries + 1] = entry
    Enqueue(entry)
  end
end

-- Asks for the next page while the throttle allows; otherwise once it does.
local function RequestMore()
  if C_AuctionHouse.HasFullBrowseResults() then
    wantsMore = false
    state = "DONE"
    return
  end
  if isPaused then
    wantsMore = true
  elseif C_AuctionHouse.IsThrottledMessageSystemReady() then
    wantsMore = false
    C_AuctionHouse.RequestMoreBrowseResults()
  else
    wantsMore = true
  end
end

-- Sends a query as the tab's own, so the hook on SendBrowseQuery does not take it for another's.
local function Dispatch(query)
  pendingQuery = nil
  isSending = true
  C_AuctionHouse.SendBrowseQuery(query)
  isSending = false
end

-- Follows the auction house's results while they are the tab's.
local function OnResultEvent(_, event, ...)
  if event == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" then
    ClearEntries()
    state = "LOADING"
    AddResults(C_AuctionHouse.GetBrowseResults())
    RequestMore()
  elseif event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then
    AddResults((...))
    RequestMore()
  elseif event == "AUCTION_HOUSE_BROWSE_FAILURE" then
    state = "FAILED"
  elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    if pendingQuery then
      Dispatch(pendingQuery)
    elseif wantsMore then
      RequestMore()
    end
    return
  else
    -- Item data (or a bag's slot count) arrived: read the entries that were waiting for it.
    for i = 1, #waiting do
      Enqueue(waiting[i])
      waiting[i] = nil
    end
    return
  end
  NotifyChanged()
end

-- Starts or stops following the results events.
local function SetFollowing(isOn)
  if isOn == isFollowing then
    return
  end
  isFollowing = isOn
  for _, event in ipairs(RESULT_EVENTS) do
    if isOn then
      Module:RegisterEvent(event, OnResultEvent)
    else
      Module:UnregisterEvent(event)
    end
  end
end

-- A browse search sent by anyone else replaces the tab's results; stop following them.
local function OnAnyBrowseQuery()
  if not isSending and isFollowing then
    SetFollowing(false)
    pendingQuery, wantsMore = nil, false
    state = "REPLACED"
    NotifyChanged()
  end
end

-- Pauses asking for more pages (isPaused), or carries on where it stopped.
function Search:SetPaused(paused)
  isPaused = paused
  if not paused and wantsMore and isFollowing then
    RequestMore()
  end
end

-- Sets the callback for changed results (new entries, loaded stats, a new state).
function Search:SetChangedCallback(callback)
  onChanged = callback
  if not driver then
    driver = CreateFrame("Frame")
    hooksecurefunc(C_AuctionHouse, "SendBrowseQuery", OnAnyBrowseQuery)
  end
end

-- Searches for text (may be ""), within an auction category from Blizzard's AuctionCategories
-- (or nil for every category), for items whose required level is in minLevel to maxLevel
-- (either may be nil: no limit that way), of the qualities in qualityFilters (Blizzard's
-- Enum.AuctionHouseFilter quality filters; nil or empty for every quality).
function Search:Send(text, category, minLevel, maxLevel, qualityFilters)
  self:Reset()
  local query = {
    searchString = text,
    sorts = SORTS,
    minLevel = minLevel,
    maxLevel = maxLevel,
    filters = {},
    itemClassFilters = category and category.filters,
  }
  if category and category.implicitFilter then
    query.filters[1] = category.implicitFilter
  end
  if qualityFilters then
    for _, filter in ipairs(qualityFilters) do
      query.filters[#query.filters + 1] = filter
    end
  end
  state = "SEARCHING"
  SetFollowing(true)
  if C_AuctionHouse.IsThrottledMessageSystemReady() then
    Dispatch(query)
  else
    pendingQuery = query
  end
  NotifyChanged()
end

-- Drops the results and stops following the auction house.
function Search:Reset()
  SetFollowing(false)
  ClearEntries()
  pendingQuery, wantsMore = nil, false
  state = "IDLE"
end

-- Returns every entry found so far (loaded or not), and the stat keys among them.
function Search:GetEntries()
  return entries, statKeys
end

-- Returns what the results list says while it has no rows to show (shownCount kinds of item
-- pass the filters), as Blizzard's list does, and whether it is still searching (a spinner
-- shows); nil when it has rows.
function Search:GetListMessage(shownCount)
  if shownCount > 0 then
    return nil, false
  end
  if state == "SEARCHING" or state == "LOADING" then
    return nil, true
  elseif state == "FAILED" then
    return L["The search failed. Try again."], false
  elseif state == "REPLACED" then
    return L["Another search replaced these results. Search again to refresh them."], false
  elseif state == "DONE" then
    return #entries == 0 and BROWSE_NO_RESULTS or L["No results match your filters."], false
  end
  return L["Choose a category or search by name."], false
end

-- Describes the search for the status line.
function Search:GetStatusText(shownCount)
  if state == "SEARCHING" then
    return L["Searching..."]
  elseif state == "LOADING" then
    return L["Loading results... %d so far"]:format(#entries)
  elseif state == "FAILED" then
    return L["The search failed. Try again."]
  elseif state == "REPLACED" then
    return L["Another search replaced these results. Search again to refresh them."]
  elseif state == "DONE" then
    return L["%d of %d kinds of item shown"]:format(shownCount, #entries)
  end
  return L["Choose a category or search by name."]
end
