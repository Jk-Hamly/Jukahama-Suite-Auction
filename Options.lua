local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Module = ns.module

-- Registers the auction tab's page with the core options window.
function Module:RegisterOptionsPage()
  local Options = Jukahama.Options

  -- Builds the page the first time it is shown.
  local function BuildPage(panel)
    local layout = Options:CreateLayout(panel)
    Options:AddHeading(layout, L["Auction House"], "HEADING")
    Options:AddDescription(layout, L["The auction house's Buy tab, browsing listings by item "
      .. "stats. Filters and columns are chosen on the tab itself."])
    Options:AddHeading(layout, L["Stat columns"], "HEADER")
    Options:AddButton(layout, L["Forget every category's stat columns"], function()
      wipe(self.db.statColumns)
      ns.View:QueueRefresh()
    end, L["Each category remembers which stat columns its results show; this puts every "
      .. "category back to its usual columns."])
  end

  Options:RegisterPage(self.name, L["Auction House"], BuildPage,
    Jukahama.Style.Options.NAV_ICONS.auction)
end
