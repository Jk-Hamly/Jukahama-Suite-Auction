local addonName, ns = ...
local Jukahama = Jukahama

-- A tab in Blizzard's own auction house that browses its listings with stat filters and stat
-- columns. Blizzard's window stays as it is (CLAUDE.md section 3 exception), so addons that live
-- in it, such as Auctionator and CraftersJournal, keep working; a result's buy screen is
-- Blizzard's own.
local Module = Jukahama:RegisterModule("Auction", {
  defaults = {
    enabled = true,
    -- The stat columns shown in the results, per auction category: category key ->
    -- { stat key = true }. A text search without a category has its own key.
    statColumns = {},
  },
})
ns.module = Module

-- Gives a pane the look of one of Blizzard's auction house lists: the inset border, from top
-- pixels down (below a header row), and the same background art as blizzardBackground (that
-- list's Background texture), whichever art this client's auction house uses. The art keeps its
-- own size, or with isStretched fills the inset.
function ns.AddBlizzardBackdrop(pane, blizzardBackground, top, isStretched)
  local Style = Jukahama.Style
  local inset = Style.Auction.BACKGROUND_INSET
  local border = CreateFrame("Frame", nil, pane, Style.Templates.NINE_SLICE)
  border:SetPoint("TOPLEFT", 0, -top)
  border:SetPoint("BOTTOMRIGHT")
  NineSliceUtil.ApplyLayoutByName(border, Style.Templates.INSET_LAYOUT)
  local background = pane:CreateTexture(nil, "BACKGROUND")
  local atlas = blizzardBackground:GetAtlas()
  if atlas then
    background:SetAtlas(atlas)
  else
    background:SetTexture(blizzardBackground:GetTexture())
    background:SetTexCoord(blizzardBackground:GetTexCoord())
  end
  background:SetPoint("TOPLEFT", inset, -(top + inset))
  if isStretched then
    background:SetPoint("BOTTOMRIGHT", -inset, inset)
  else
    background:SetSize(blizzardBackground:GetSize())
  end
end

-- Blizzard's auction house addon, loaded when the auction house is first opened.
local AUCTION_HOUSE_ADDON = "Blizzard_AuctionHouseUI"

function Module:OnInitialize()
  -- Always on, with no switch (CLAUDE.md section 7 exception): this undoes one set before.
  self.db.enabled = true
  self:RegisterOptionsPage()
end

-- Re-applies the settings after the profile changed: the results' stat columns.
function Module:OnProfileChanged()
  self.db.enabled = true
  ns.View:QueueRefresh()
end

-- Adds the tab once Blizzard's auction house has loaded.
local function OnAddonLoaded(_, _, loadedName)
  if loadedName == AUCTION_HOUSE_ADDON then
    Module:UnregisterEvent("ADDON_LOADED")
    ns.Tab:Create()
  end
end

function Module:OnEnable()
  if C_AddOns.IsAddOnLoaded(AUCTION_HOUSE_ADDON) then
    ns.Tab:Create()
  else
    self:RegisterEvent("ADDON_LOADED", OnAddonLoaded)
  end
  -- Closing the auction house ends its listings; the tab starts empty next time.
  self:RegisterEvent("AUCTION_HOUSE_CLOSED", function()
    ns.Search:Reset()
  end)
end
