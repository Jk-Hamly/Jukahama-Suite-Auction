local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L

local GameTooltip = GameTooltip

-- The item view: clicking a result in the tab opens this in its place, instead of Blizzard's buy
-- screen, and Back returns to the results as they were. Across the top, the item; under it, a
-- box kept for a histogram of the item's prices, and the list of every listing (its price per
-- item, how many are available at it, and time left); on the right, buying, by quantity
-- (starting at one), always from the cheapest up, at each listing's price per item. Listings
-- are shown, not picked. A commodity (copper ore) is one purchase however many are bought, through Blizzard's own
-- buy dialog, which waits for the server's price and asks to confirm. Items are one purchase per
-- item, and the game needs a click for each: the player confirms the batch once (its count and
-- total), then each click on the Buy button buys one item, the cheapest left, with its buyout
-- (CLAUDE.md section 3 exception), waiting for the server's answer and the listings' update
-- before the next, and never spending past the total confirmed; an item sold to someone else
-- meanwhile is skipped for the next cheapest. Listings with no buyout and the player's own are
-- left out.
local ItemView = {}
ns.ItemView = ItemView

-- Listings come back cheapest first.
local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
-- Followed while the view is open.
local LISTING_EVENTS = {
  "ITEM_SEARCH_RESULTS_UPDATED",
  "ITEM_SEARCH_RESULTS_ADDED",
  "COMMODITY_SEARCH_RESULTS_UPDATED",
  "COMMODITY_SEARCH_RESULTS_ADDED",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
  "AUCTION_HOUSE_PURCHASE_COMPLETED",
  "AUCTION_HOUSE_SHOW_ERROR",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
}

local itemPane, nameText, icon, scrollBox, messageText
local quantityBox, unitPriceText, totalPriceText, noteText, buyButton, cancelButton
-- The result on show (from the tab's results), its item key and item ID, and whether it is a
-- commodity; the listings read (Blizzard's search result tables); and the search's state.
local entry, itemKey, itemID, isCommodity
local listings = {}
local isFollowing, isQueryPending, wantsMore = false, false, false
-- Buying: the listings the quantity takes now (and the same as a set, for the rows' highlight),
-- and whether the player was asked to confirm. Once confirmed, an item batch: how many items it
-- buys and has bought, the total confirmed and what it has spent; the auction whose purchase is
-- waiting for the server, with that listing's count and price then; and whether the listings
-- are being brought up to date before the next item.
local plan, planned = {}, {}
local isConfirming = false
local batchTarget, batchBought, batchLimit, batchSpent
local waitingAuctionID, waitingQuantity, waitingPrice
local isAwaitingListings = false
-- The auction house's answers meaning the item was no longer listed when bought; the batch goes
-- on with the next cheapest instead of stopping.
local LISTING_GONE_ERRORS = {
  [Enum.AuctionHouseError.ItemNotFound] = true,
  [Enum.AuctionHouseError.ItemNotAvailable] = true,
  [Enum.AuctionHouseError.NotEnoughItems] = true,
}
-- A purchase the server has not answered in time (or whose message it dropped) is checked
-- against the listings: its listing gone or smaller means bought; unchanged means it can be
-- tried again. The timer waiting for an answer (or for the listings), and whether the listings
-- are being checked.
local answerTimer
local isVerifying = false
-- The last word on buying (a batch bought, stopped, or a purchase to try again), shown in the
-- buy panel until the next purchase or a new quantity.
local statusNote

-- True when itemKey is the one on show.
local function IsShownItemKey(key)
  return itemKey ~= nil and key ~= nil and key.itemID == itemKey.itemID
    and key.itemLevel == itemKey.itemLevel and key.itemSuffix == itemKey.itemSuffix
    and key.battlePetSpeciesID == itemKey.battlePetSpeciesID
end

-- Returns a listing's price: a commodity's unit price, an item's buyout, else its next bid.
local function GetListingPrice(listing)
  if isCommodity then
    return listing.unitPrice
  end
  return listing.buyoutAmount or listing.minBid or listing.bidAmount or 0
end

-- Returns a listing's time left as Blizzard's lists show it (red when nearly over).
local function GetTimeLeftText(listing)
  if listing.timeLeftSeconds then
    return AuctionHouseUtil.FormatTimeLeft(listing.timeLeftSeconds, listing)
  end
  return AuctionHouseUtil.GetTimeLeftBandText(listing.timeLeft)
end

-- Returns the quantity typed in the quantity box, at least one.
local function GetQuantity()
  return math.max(1, quantityBox:GetNumber())
end

-- True for an item listing the batch can buy from: it has a buyout and is not the player's own.
local function IsBuyable(listing)
  return isCommodity or (listing.buyoutAmount ~= nil and not listing.containsOwnerItem)
end

-- Works out what quantity costs, from the cheapest listings up, at each one's price per item,
-- filling plan with the listings it takes. Returns the total price and the quantity found.
local function MakePlan(quantity)
  wipe(plan)
  wipe(planned)
  local total, found = 0, 0
  for _, listing in ipairs(listings) do
    if found >= quantity then
      break
    end
    if IsBuyable(listing) then
      local take = math.min(quantity - found, listing.quantity)
      total = total + take * GetListingPrice(listing)
      found = found + take
      plan[#plan + 1] = listing
      planned[listing] = true
    end
  end
  return total, found
end

-- Marks a row as taken by the quantity (or the batch) being bought.
local function UpdateRowMark(row)
  Jukahama.Style:SetRowSelected(row, planned[row.listing] == true)
end

-- Stops waiting for an answer to a purchase, or for the listings.
local function ClearWait()
  if answerTimer then
    answerTimer:Cancel()
    answerTimer = nil
  end
  waitingAuctionID, waitingQuantity, waitingPrice = nil, nil, nil
  isVerifying, isAwaitingListings = false, false
end

-- Ends an item batch (done, stopped or cancelled), with note saying how it went.
local function EndBatch(note)
  ClearWait()
  batchTarget, batchBought, batchLimit, batchSpent = nil, nil, nil, nil
  isConfirming = false
  quantityBox:Enable()
  -- The next purchase starts from one item again.
  quantityBox:SetNumber(1)
  statusNote = note
end

-- Brings the buy panel up to date: the price of the quantity typed (or of what is left of the
-- batch), which listings it takes, and what the Buy button does next.
local function UpdateBuyPanel()
  local Style = Jukahama.Style
  cancelButton:SetShown(isConfirming or batchTarget ~= nil)
  if batchTarget then
    -- Buying a confirmed batch: one item per click, the next once the last is through and the
    -- listings show it.
    MakePlan(batchTarget - batchBought)
    scrollBox:ForEachFrame(UpdateRowMark)
    buyButton:SetText((isVerifying and L["Checking..."])
      or (waitingAuctionID and L["Buying..."])
      or (isAwaitingListings and L["Updating..."])
      or L["Buy %d of %d"]:format(batchBought + 1, batchTarget))
    buyButton:SetEnabled(waitingAuctionID == nil and not isAwaitingListings)
    noteText:SetText(statusNote or L["One item per click."])
    return
  end
  local quantity = GetQuantity()
  local total, found = MakePlan(quantity)
  scrollBox:ForEachFrame(UpdateRowMark)
  local canAfford = total <= GetMoney()
  totalPriceText:SetText(found > 0 and Style:FormatMoney(total, canAfford) or "")
  unitPriceText:SetText(found > 0 and Style:FormatMoney(math.floor(total / found)) or "")
  local canBuy = found >= quantity and canAfford
  if isConfirming then
    buyButton:SetText(L["Confirm: buy %d"]:format(quantity))
    noteText:SetText(L["Buys %d, cheapest first, one click each."]:format(quantity))
  else
    buyButton:SetText(L["Buy now"])
    if found < quantity and #listings > 0 then
      noteText:SetText(L["Only %d available to buy."]:format(found))
    else
      noteText:SetText(statusNote or "")
    end
  end
  buyButton:SetEnabled(canBuy)
end

-- Stops waiting for the listings after a purchase when they never came: the next item can be
-- tried anyway (if its listing has gone, the server refuses it and the batch stops).
local function OnListingsTimeout()
  answerTimer = nil
  if isAwaitingListings then
    isAwaitingListings = false
    UpdateBuyPanel()
  end
end

-- One item of the batch was bought: counts it, and either ends the batch or waits for the
-- listings to show the purchase before the next.
local function OnItemBought()
  local spent = waitingPrice
  ClearWait()
  batchBought = batchBought + 1
  batchSpent = batchSpent + spent
  if batchBought >= batchTarget then
    EndBatch(L["Bought %d."]:format(batchBought))
  else
    isAwaitingListings = true
    answerTimer = C_Timer.NewTimer(Jukahama.Style.Auction.PURCHASE_ANSWER_SECONDS,
      OnListingsTimeout)
  end
  C_AuctionHouse.RefreshItemSearchResults(itemKey)
end

-- Settles a purchase being checked, from the listings just read (once they are all in): its
-- listing gone, or with fewer items, means it was bought; unchanged means it can be tried again.
local function SettleVerifiedPurchase()
  if not C_AuctionHouse.HasFullItemSearchResults(itemKey) then
    return
  end
  for _, listing in ipairs(listings) do
    if listing.auctionID == waitingAuctionID and listing.quantity >= waitingQuantity then
      ClearWait()
      statusNote = L["That purchase did not go through. Click to try again."]
      return
    end
  end
  OnItemBought()
end

-- Reads the listings the auction house has for the item now, shows them, and updates buying.
local function ReadListings()
  wipe(listings)
  if isCommodity then
    for i = 1, C_AuctionHouse.GetNumCommoditySearchResults(itemID) do
      listings[i] = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    end
  else
    for i = 1, C_AuctionHouse.GetNumItemSearchResults(itemKey) do
      listings[i] = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    end
  end
  if isVerifying and not isCommodity then
    SettleVerifiedPurchase()
  elseif isAwaitingListings then
    -- The listings show the last purchase: the next item can be bought.
    if answerTimer then
      answerTimer:Cancel()
      answerTimer = nil
    end
    isAwaitingListings = false
  end
  Jukahama.Style:SetListEntries(scrollBox, listings)
  messageText:SetText(#listings == 0 and BROWSE_NO_RESULTS or "")
  UpdateBuyPanel()
end

-- Asks for the next page of listings while the throttle allows; otherwise once it does.
local function RequestMore()
  local hasFull
  if isCommodity then
    hasFull = C_AuctionHouse.HasFullCommoditySearchResults(itemID)
  else
    hasFull = C_AuctionHouse.HasFullItemSearchResults(itemKey)
  end
  if hasFull then
    wantsMore = false
  elseif C_AuctionHouse.IsThrottledMessageSystemReady() then
    wantsMore = false
    if isCommodity then
      C_AuctionHouse.RequestMoreCommoditySearchResults(itemID)
    else
      C_AuctionHouse.RequestMoreItemSearchResults(itemKey)
    end
  else
    wantsMore = true
  end
end

-- Asks the auction house for the item's listings, now or once the throttle allows.
local function SendQuery()
  if C_AuctionHouse.IsThrottledMessageSystemReady() then
    isQueryPending = false
    C_AuctionHouse.SendSearchQuery(itemKey, SORTS, true)
  else
    isQueryPending = true
  end
end

-- Gives up checking a purchase the listings never came back for: it can be tried again (a
-- second try at one already bought is refused by the server, which stops the batch).
local function OnVerifyTimeout()
  answerTimer = nil
  if isVerifying then
    ClearWait()
    statusNote = L["No answer from the auction house. Click to try again."]
    UpdateBuyPanel()
  end
end

-- No answer to a purchase in time, or the auction house dropped a message: checks the
-- listings to learn whether it went through, and stops waiting if even that gets no answer.
local function VerifyPurchase()
  if answerTimer then
    answerTimer:Cancel()
  end
  isVerifying = true
  answerTimer = C_Timer.NewTimer(Jukahama.Style.Auction.PURCHASE_ANSWER_SECONDS, OnVerifyTimeout)
  C_AuctionHouse.RefreshItemSearchResults(itemKey)
  UpdateBuyPanel()
end

-- The answer to a purchase did not come in time.
local function OnAnswerTimeout()
  answerTimer = nil
  if waitingAuctionID and not isVerifying then
    VerifyPurchase()
  end
end

-- Follows the item's listings, and the answers to purchases, while the view is open.
local function OnListingEvent(_, event, ...)
  if event == "ITEM_SEARCH_RESULTS_UPDATED" or event == "ITEM_SEARCH_RESULTS_ADDED" then
    if not isCommodity and IsShownItemKey((...)) then
      ReadListings()
      RequestMore()
    end
  elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED"
      or event == "COMMODITY_SEARCH_RESULTS_ADDED" then
    if isCommodity and (...) == itemID then
      ReadListings()
      RequestMore()
    end
  elseif event == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then
    if isQueryPending then
      SendQuery()
    elseif wantsMore then
      RequestMore()
    end
  elseif event == "AUCTION_HOUSE_PURCHASE_COMPLETED" and not isCommodity then
    if waitingAuctionID and (...) == waitingAuctionID then
      OnItemBought()
      UpdateBuyPanel()
    else
      -- Bought some other way: the list loses it.
      C_AuctionHouse.RefreshItemSearchResults(itemKey)
    end
  elseif event == "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" and waitingAuctionID
      and not isVerifying then
    -- Too much at once: the purchase may not have reached the server.
    VerifyPurchase()
  elseif event == "AUCTION_HOUSE_SHOW_ERROR" and waitingAuctionID then
    if LISTING_GONE_ERRORS[(...)] then
      -- The item was no longer listed (sold to someone else meanwhile): nothing was bought,
      -- and once the listings update the next click buys the cheapest one left.
      ClearWait()
      isAwaitingListings = true
      answerTimer = C_Timer.NewTimer(Jukahama.Style.Auction.PURCHASE_ANSWER_SECONDS,
        OnListingsTimeout)
      statusNote = L["That one was no longer listed. Click to buy the next cheapest."]
    else
      -- Any other refusal (not enough money, say) stops the batch there.
      EndBatch(L["A purchase failed, so the rest were not bought."])
    end
    C_AuctionHouse.RefreshItemSearchResults(itemKey)
    UpdateBuyPanel()
  end
end

-- Starts or stops following the listings' events.
local function SetFollowing(isOn)
  if isOn == isFollowing then
    return
  end
  isFollowing = isOn
  for _, event in ipairs(LISTING_EVENTS) do
    if isOn then
      Jukahama.Events:Register(ItemView, event, OnListingEvent)
    else
      Jukahama.Events:Unregister(ItemView, event)
    end
  end
end

-- Buys one item of the batch, the cheapest left, with its buyout; this click is the one the game
-- asks for. Stops the batch when none is left, or when it would spend past the total confirmed
-- (cheaper ones having sold meanwhile).
local function BuyNextItem()
  local listing
  for _, candidate in ipairs(listings) do
    if IsBuyable(candidate) then
      listing = candidate
      break
    end
  end
  if not listing then
    EndBatch(L["None left to buy; bought %d."]:format(batchBought))
  elseif batchSpent + listing.buyoutAmount > batchLimit then
    EndBatch(L["Prices went up, so the rest were not bought; bought %d."]:format(batchBought))
  else
    statusNote = nil
    -- UNVERIFIED: that a buyout on a listing showing several available buys one of them.
    waitingAuctionID, waitingQuantity = listing.auctionID, listing.quantity
    waitingPrice = listing.buyoutAmount
    answerTimer = C_Timer.NewTimer(Jukahama.Style.Auction.PURCHASE_ANSWER_SECONDS,
      OnAnswerTimeout)
    C_AuctionHouse.PlaceBid(listing.auctionID, listing.buyoutAmount)
  end
  UpdateBuyPanel()
end

-- The Buy button. A commodity's quantity goes to Blizzard's buy dialog. For items, the first
-- click asks to confirm the batch; confirming buys its first item, and each click after buys
-- the next.
local function OnBuyClick()
  local quantity = GetQuantity()
  if isCommodity then
    local total, found = MakePlan(quantity)
    if found >= quantity then
      AuctionHouseFrame:StartCommoditiesPurchase(itemID, quantity, math.floor(total / quantity),
        total)
    end
    return
  end
  if batchTarget then
    BuyNextItem()
  elseif isConfirming then
    local total = MakePlan(quantity)
    batchTarget, batchBought, batchLimit, batchSpent = quantity, 0, total, 0
    isConfirming = false
    quantityBox:Disable()
    BuyNextItem()
  else
    isConfirming = true
    UpdateBuyPanel()
  end
end

-- Cancels the batch, or the confirmation asked for; items already bought stay bought.
local function OnCancelClick()
  EndBatch()
  UpdateBuyPanel()
end

-- Shows an item listing's own link (with its suffix and any sockets) as its tooltip.
local function OnListingEnter(row)
  local link = row.listing.itemLink
  if link then
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    GameTooltip:SetHyperlink(link)
    GameTooltip:Show()
  end
end

-- Hides a listing's tooltip.
local function OnListingLeave(row)
  if GameTooltip:IsOwned(row) then
    GameTooltip:Hide()
  end
end

-- Fills a pooled listing row: its price (left-aligned, with Blizzard's checkmark when it is the
-- player's own), its quantity and its time left; marked when the quantity takes it.
local function InitListing(row, listing)
  local Style = Jukahama.Style
  local metrics = Style.Auction
  local inset = Style.ColumnHeader.TEXT_INSET
  if not row.price then
    row:SetScript("OnEnter", OnListingEnter)
    row:SetScript("OnLeave", OnListingLeave)
    Style:SetUpRowHighlight(row)
    row.timeLeft = Style:CreateText(row, "BODY")
    row.timeLeft:SetPoint("RIGHT", -inset, 0)
    row.timeLeft:SetWidth(metrics.LISTING_TIME_WIDTH - inset * 2)
    row.timeLeft:SetJustifyH("RIGHT")
    row.quantity = Style:CreateText(row, "BODY")
    row.quantity:SetPoint("RIGHT", -(metrics.LISTING_TIME_WIDTH + inset), 0)
    row.quantity:SetJustifyH("RIGHT")
    row.price = Style:CreateText(row, "BODY")
    row.price:SetPoint("LEFT", inset, 0)
    row.price:SetJustifyH(Style.Money.COST_JUSTIFY_H)
    row.owned = row:CreateTexture(nil, "ARTWORK")
    row.owned:SetAtlas(Style.Atlases.OWNED_AUCTION)
    row.owned:SetSize(metrics.OWNED_ICON_SIZE, metrics.OWNED_ICON_SIZE)
    row.owned:SetPoint("LEFT", row.price, "RIGHT", Style.Layout.SPACING, 0)
  end
  row.listing = listing
  row.price:SetText(Style:FormatMoney(GetListingPrice(listing)))
  row.owned:SetShown(listing.containsOwnerItem)
  row.quantity:SetText(listing.quantity)
  row.timeLeft:SetText(GetTimeLeftText(listing))
  UpdateRowMark(row)
end

-- Makes a label in the buy panel's label column, just above below.
local function CreatePanelLabel(parent, label, below)
  local Style = Jukahama.Style
  local labelText = Style:CreateText(parent, "HEADER")
  labelText:SetPoint("BOTTOMLEFT", below, "TOPLEFT", 0, Style.Layout.SPACING)
  labelText:SetWidth(Style.Auction.BUY_LABEL_WIDTH)
  labelText:SetText(label)
  return labelText
end

-- Makes a label and the value beside it in the buy panel, just above below; the value is
-- left-aligned at the panel's value column (costs are left-aligned, CLAUDE.md section 6) and
-- stays on one line. Returns the value's font string, and the label.
local function CreatePanelLine(parent, label, below)
  local Style = Jukahama.Style
  local spacing = Style.Layout.SPACING
  local labelText = CreatePanelLabel(parent, label, below)
  local value = Style:CreateText(parent, "BODY")
  value:SetPoint("LEFT", labelText, "RIGHT", spacing, 0)
  value:SetPoint("RIGHT", -spacing, 0)
  value:SetJustifyH(Style.Money.COST_JUSTIFY_H)
  value:SetWordWrap(false)
  return value, labelText
end

-- Builds the buy panel in parent, stacked up from its foot: the Buy button (level with the
-- list's last row), Cancel above it while a batch is confirmed or being bought, a note, then
-- the total, the unit price, the quantity and the "Buy" heading.
local function BuildBuyPanel(parent)
  local Style = Jukahama.Style
  local metrics = Style.Auction
  local spacing = Style.Layout.SPACING
  buyButton = Style:CreateButton(parent, L["Buy now"])
  buyButton:SetPoint("BOTTOMLEFT", 0, metrics.RESULTS_LIST_BOTTOM)
  buyButton:SetPoint("BOTTOMRIGHT", -spacing, metrics.RESULTS_LIST_BOTTOM)
  buyButton:SetScript("OnClick", OnBuyClick)
  cancelButton = Style:CreateButton(parent, CANCEL)
  cancelButton:SetPoint("BOTTOMLEFT", buyButton, "TOPLEFT", 0, spacing)
  cancelButton:SetPoint("BOTTOMRIGHT", buyButton, "TOPRIGHT", 0, spacing)
  cancelButton:SetScript("OnClick", OnCancelClick)
  cancelButton:Hide()
  noteText = Style:CreateText(parent, "SMALL")
  -- The note sits on Cancel while it shows, else straight on Buy now, so no gap is left where
  -- the hidden Cancel button would be; everything above follows it.
  local function PlaceNote()
    noteText:ClearAllPoints()
    local below = cancelButton:IsShown() and cancelButton or buyButton
    noteText:SetPoint("BOTTOMLEFT", below, "TOPLEFT", 0, spacing)
    noteText:SetPoint("RIGHT", -spacing, 0)
  end
  cancelButton:HookScript("OnShow", PlaceNote)
  cancelButton:HookScript("OnHide", PlaceNote)
  PlaceNote()

  local totalLabel, unitLabel
  totalPriceText, totalLabel = CreatePanelLine(parent, L["Total"], noteText)
  unitPriceText, unitLabel = CreatePanelLine(parent, L["Unit price"], totalLabel)
  local quantityLabel = CreatePanelLabel(parent, L["Quantity"], unitLabel)
  quantityBox = Style:CreateNumberBox(parent, metrics.QUANTITY_BOX_WIDTH)
  quantityBox:SetPoint("LEFT", quantityLabel, "RIGHT", spacing, 0)
  -- A new quantity drops a confirmation asked for, which was for the old one.
  local function OnQuantityChanged()
    isConfirming, statusNote = false, nil
    UpdateBuyPanel()
  end
  -- Only what the player types counts: the view setting it back to one keeps its note.
  quantityBox:SetOnValueChangedCallback(function(_, isUserInput)
    if isUserInput then
      OnQuantityChanged()
    end
  end)
  quantityBox:SetOnValueFinalizedCallback(OnQuantityChanged)
  quantityBox:SetScript("OnEnterPressed", EditBox_ClearFocus)
  local heading = Style:CreateText(parent, "HEADING")
  heading:SetPoint("BOTTOMLEFT", quantityLabel, "TOPLEFT", 0, spacing * 2)
  heading:SetText(L["Buy"])
end

-- Builds the listings list in parent, as the results list is built: Blizzard's list background
-- under fixed headers (price, quantity, time left), and the pooled rows.
local function BuildListings(parent)
  local Style = Jukahama.Style
  local metrics = Style.Auction
  ns.AddBlizzardBackdrop(parent, AuctionHouseFrame.BrowseResultsFrame.ItemList.Background,
    Style.ColumnHeader.HEIGHT, true)
  local headerBar = CreateFrame("Frame", nil, parent)
  headerBar:SetPoint("TOPLEFT", metrics.RESULTS_HEADER_LEFT, -metrics.RESULTS_HEADER_TOP)
  headerBar:SetPoint("TOPRIGHT", -metrics.RESULTS_HEADER_RIGHT, -metrics.RESULTS_HEADER_TOP)
  headerBar:SetHeight(Style.ColumnHeader.HEIGHT)
  local timeHeader = Style:CreateColumnHeader(headerBar, L["Time left"])
  timeHeader:SetPoint("TOPRIGHT")
  timeHeader:SetWidth(metrics.LISTING_TIME_WIDTH)
  local quantityHeader = Style:CreateColumnHeader(headerBar, L["Available"])
  quantityHeader:SetPoint("TOPRIGHT", timeHeader, "TOPLEFT")
  quantityHeader:SetWidth(metrics.LISTING_QUANTITY_WIDTH)
  local priceHeader = Style:CreateColumnHeader(headerBar, L["Price"])
  priceHeader:SetPoint("TOPLEFT")
  priceHeader:SetPoint("TOPRIGHT", quantityHeader, "TOPLEFT")

  local view
  scrollBox, view = Style:CreateScrollList(parent, Style.ItemGrid.LIST_ROW_HEIGHT)
  scrollBox:SetPoint("TOPLEFT", headerBar, "BOTTOMLEFT", 0, -metrics.RESULTS_LIST_GAP)
  scrollBox:SetPoint("RIGHT", headerBar)
  scrollBox:SetPoint("BOTTOM", 0, metrics.RESULTS_LIST_BOTTOM)
  view:SetElementInitializer("Button", InitListing)
  messageText = Style:CreateText(parent, "HEADER")
  messageText:SetPoint("TOP", scrollBox, "TOP", 0, -metrics.MESSAGE_TOP)
  messageText:SetJustifyH("CENTER")
end

-- Shows the item's tooltip over its icon at the top.
local function OnIconEnter(frame)
  GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
  GameTooltip:SetHyperlink(C_AuctionHouse.GetItemKeySampleLink(itemKey)
    or ("item:" .. itemKey.itemID))
  GameTooltip:Show()
end

-- Builds the view the first time an item is opened, laid out on the tab's own grid.
local function Build(auctionHouse)
  local Style = Jukahama.Style
  local metrics = Style.Auction
  local spacing = Style.Layout.SPACING
  itemPane = CreateFrame("Frame", nil, auctionHouse)
  itemPane:SetAllPoints()
  itemPane:Hide()
  -- Leaving the view lets the results go on loading their pages.
  itemPane:SetScript("OnHide", function()
    SetFollowing(false)
    ns.Search:SetPaused(false)
  end)

  -- The top row, right of the window's portrait: Back, then the item.
  local back = Style:CreateButton(itemPane, BACK)
  back:SetPoint("TOPLEFT", metrics.EDGE + metrics.CATEGORY_WIDTH + spacing, metrics.SEARCH_TOP)
  back:SetScript("OnClick", function()
    ItemView:Close(true)
  end)
  local iconFrame = CreateFrame("Frame", nil, itemPane)
  iconFrame:SetSize(metrics.ITEM_ICON_SIZE, metrics.ITEM_ICON_SIZE)
  iconFrame:SetPoint("LEFT", back, "RIGHT", spacing * 2, 0)
  iconFrame:SetScript("OnEnter", OnIconEnter)
  iconFrame:SetScript("OnLeave", GameTooltip_Hide)
  icon = iconFrame:CreateTexture(nil, "ARTWORK")
  icon:SetAllPoints()
  nameText = Style:CreateText(itemPane, "HEADING")
  nameText:SetPoint("LEFT", iconFrame, "RIGHT", spacing, 0)
  nameText:SetPoint("RIGHT", -metrics.EDGE, 0)
  nameText:SetWordWrap(false)

  local buyPane = CreateFrame("Frame", nil, itemPane)
  buyPane:SetPoint("TOPRIGHT", -metrics.EDGE, metrics.PANES_TOP)
  buyPane:SetPoint("BOTTOMRIGHT", -metrics.EDGE, metrics.PANES_BOTTOM)
  buyPane:SetWidth(metrics.STATS_MIN_WIDTH)
  BuildBuyPanel(buyPane)

  local listPane = CreateFrame("Frame", nil, itemPane)
  local listTop = metrics.PANES_TOP - metrics.HISTOGRAM_HEIGHT - spacing
  listPane:SetPoint("TOPLEFT", metrics.EDGE, listTop)
  listPane:SetPoint("BOTTOMRIGHT", buyPane, "BOTTOMLEFT", -spacing, 0)
  BuildListings(listPane)

  -- Blizzard's refresh button under the listings' right edge, as on the results: asks for a
  -- fresh copy of the listings.
  local refreshButton = CreateFrame("Button", nil, itemPane, Style.Templates.REFRESH_BUTTON)
  refreshButton:SetSize(metrics.REFRESH_SIZE, metrics.REFRESH_SIZE)
  refreshButton:SetPoint("TOPRIGHT", listPane, "BOTTOMRIGHT", 0,
    -(metrics.PANES_BOTTOM - metrics.REFRESH_SIZE) / 2)
  refreshButton:SetScript("OnClick", SendQuery)
  refreshButton:HookScript("OnEnter", function(button)
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    GameTooltip_SetTitle(GameTooltip, L["Refresh listings"])
    GameTooltip:Show()
  end)
  refreshButton:HookScript("OnLeave", GameTooltip_Hide)

  -- Kept for a histogram of the item's prices.
  local histogram = CreateFrame("Frame", nil, itemPane, Style.Templates.FLOATING_PANEL)
  histogram:SetPoint("TOPLEFT", metrics.EDGE, metrics.PANES_TOP)
  histogram:SetPoint("BOTTOMRIGHT", listPane, "TOPRIGHT", 0, spacing)
  local histogramTitle = Style:CreateText(histogram, "HEADER")
  local inset = Style.ColumnHeader.TEXT_INSET
  histogramTitle:SetPoint("TOPLEFT", inset, -inset)
  histogramTitle:SetText(L["Price history"])
  local histogramNote = Style:CreateText(histogram, "MUTED")
  histogramNote:SetPoint("CENTER")
  histogramNote:SetText(L["A histogram of this item's prices will show here."])
end

-- Opens the view on a result from the tab (resultEntry: its entry, with its browse result),
-- in the results' place, and asks for its listings.
function ItemView:Open(resultEntry)
  local start = debugprofilestop()
  local auctionHouse = AuctionHouseFrame
  local isFirst = not itemPane
  if isFirst then
    Build(auctionHouse)
  end
  entry = resultEntry
  itemKey, itemID = entry.itemKey, entry.itemKey.itemID
  local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
  isCommodity = info ~= nil and info.isCommodity
  icon:SetTexture(entry.icon)
  nameText:SetText(entry.name)
  local r, g, b = C_Item.GetItemQualityColor(entry.quality)
  nameText:SetTextColor(r, g, b)
  EndBatch()
  wipe(listings)
  Jukahama.Style:SetListEntries(scrollBox, listings)
  messageText:SetText(SEARCHING)
  quantityBox:SetNumber(1)
  UpdateBuyPanel()
  ns.View.pane:Hide()
  itemPane:Show()
  SetFollowing(true)
  -- The results stop asking for pages meanwhile, so this query is not kept waiting behind them;
  -- and listings the auction house still has from a recent look show at once, while a fresh
  -- copy is asked for.
  ns.Search:SetPaused(true)
  if C_AuctionHouse.HasSearchResults(itemKey) then
    ReadListings()
  end
  SendQuery()
  Jukahama:Debug(("Auction: item view opened in %.1f ms%s"):format(debugprofilestop() - start,
    isFirst and " (built the window)" or ""))
end

-- Closes the view; with toResults, the tab's results come back as they were (the item clicked
-- still highlighted and in view).
function ItemView:Close(toResults)
  if itemPane and itemPane:IsShown() then
    itemPane:Hide()
    if toResults then
      ns.View.pane:Show()
    end
  end
end
