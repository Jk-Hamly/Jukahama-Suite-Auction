local addonName, ns = ...
local Jukahama = Jukahama

-- The tab replaces what Blizzard's Buy tab shows (CLAUDE.md section 3 exception). Blizzard's
-- Buy tab button stays as it is, so the row of tabs keeps Blizzard's own layout. Its display
-- mode is kept too, as other code sets it: the Buy tab button, the auction house as it opens,
-- the Back button of an item's buy screen, and addons (CraftersJournal's Back step). Each time
-- it is set, the tab's own display mode follows at once, so all of these land on the tab, with
-- the Buy tab button marked as the selected one. Searches started on Blizzard's hidden search
-- bar (CraftersJournal's "search the auction house") run in the tab. An item's buy screen keeps
-- the tab's wider window, so going there and back does not jump.
local Tab = {}
ns.Tab = Tab

-- The tab's own display mode: no Blizzard pane. It is ours alone, so any other mode means the
-- player left the tab.
local OWN_MODE = {}

-- True for the display modes of an item's buy screen, reached from the tab's results.
local function IsBuyScreen(mode)
  local modes = AuctionHouseFrameDisplayMode
  return mode == modes.ItemBuy or mode == modes.CommoditiesBuy
end

-- Follows the auction house's display mode. Blizzard's Buy mode turns into the tab's own (its
-- panes were shown a moment ago, and are hidden again by this). The tab's mode shows the tab,
-- widened, under the Buy tab button; an item's buy screen keeps the width; anything else (Sell,
-- Auctions, Auctionator's tabs) gives the auction house back its own width.
local function OnDisplayModeSet(auctionHouse, mode)
  if mode == AuctionHouseFrameDisplayMode.Buy then
    auctionHouse:SetDisplayMode(OWN_MODE)
    return
  end
  if mode == OWN_MODE then
    for _, tab in ipairs(auctionHouse.Tabs) do
      if tab == auctionHouse.BuyTab then
        PanelTemplates_SelectTab(tab)
      else
        PanelTemplates_DeselectTab(tab)
      end
    end
    auctionHouse:SetTitle(AUCTION_HOUSE_FRAME_TITLE_BUY)
    -- Arriving at the tab always shows its results, even if an item view was open.
    ns.ItemView:Close(false)
    ns.View.pane:Show()
    return
  end
  ns.ItemView:Close(false)
  ns.View.pane:Hide()
  if not IsBuyScreen(mode) then
    Jukahama.Movers:SetPanelWidth(auctionHouse, nil)
  end
end

-- A search started on Blizzard's hidden search bar (by an addon) runs in the tab instead.
local function OnBlizzardSearchStarted(searchBar)
  ns.View:SearchFor(searchBar.SearchBox:GetText())
end

-- Closing the auction house gives it back its own width for next time.
local function OnAuctionHouseHide(auctionHouse)
  Jukahama.Movers:SetPanelWidth(auctionHouse, nil)
end

-- Builds the tab's (still empty) pane, filled the first time it opens, and leads Blizzard's Buy
-- mode to it.
function Tab:Create()
  local auctionHouse = AuctionHouseFrame
  if not auctionHouse then
    Jukahama:Debug("Auction: Blizzard's auction house frame is missing; no tab added")
    return
  end
  ns.View:CreatePane(auctionHouse)
  hooksecurefunc(auctionHouse, "SetDisplayMode", OnDisplayModeSet)
  hooksecurefunc(auctionHouse.SearchBar, "StartSearch", OnBlizzardSearchStarted)
  auctionHouse:HookScript("OnHide", OnAuctionHouseHide)
  -- The auction house is opening now: show the tab rather than Blizzard's Buy panes.
  if auctionHouse:IsShown() then
    auctionHouse:SetDisplayMode(OWN_MODE)
  end
end
