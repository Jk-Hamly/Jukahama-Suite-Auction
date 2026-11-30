local addonName, ns = ...
local Jukahama = Jukahama

-- The category list down the tab's left side, as on Blizzard's Buy tab: Blizzard's own
-- categories (AuctionCategories, read only) on Blizzard's own category buttons
-- (AuctionCategoryButtonTemplate, styled by its AuctionHouseFilterButton_SetUp), in an inset
-- with the same background as Blizzard's list. As there, the chosen category's sub-categories
-- open under it, and choosing it again closes it.
local Categories = {}
ns.Categories = Categories

-- Blizzard's flag on the WoW Token category, which is bought through its own screen.
local TOKEN_FLAG = "WOW_TOKEN_FLAG"
-- The key text searches without a category share for their stat columns.
local NO_CATEGORY_KEY = "*"
-- Blizzard's button styles for the levels of the tree (AuctionHouseFilterButton_SetUp).
local LEVEL_TYPES = { "category", "subCategory", "subSubCategory" }

local scrollBox
-- True once the list has been filled.
local isFilled = false
local onChosen
-- The chosen category's key (its names from the top, joined by "/"), or nil.
local selectedKey

-- True when key is the chosen category or one of its parents, whose children are open.
local function IsOnSelectedPath(key)
  return selectedKey ~= nil and (selectedKey == key
    or selectedKey:sub(1, #key + 1) == key .. "/")
end

-- Adds to list an element for each category, and its children's while it is on the chosen
-- path. Each element is new, as Blizzard's own list makes them: the scroll box matches buttons
-- to elements, so an element reused for another category would keep the first one's look. Each
-- is also the info Blizzard's button set-up reads (name, type, selected).
local function AddNodes(list, categories, depth, parentKey)
  for _, category in ipairs(categories) do
    if not category:HasFlag(TOKEN_FLAG) then
      local key = parentKey and (parentKey .. "/" .. category.name) or category.name
      list[#list + 1] = {
        category = category,
        key = key,
        parentKey = parentKey,
        name = category.name,
        type = LEVEL_TYPES[math.min(depth, #LEVEL_TYPES - 1) + 1],
        selected = key == selectedKey,
      }
      if category.subCategories and IsOnSelectedPath(key) then
        AddNodes(list, category.subCategories, depth + 1, key)
      end
    end
  end
end

-- Shows a button's hover glow only while the pointer is over it. Blizzard's category buttons
-- show and hide the glow in OnEnter and OnLeave; rebuilding the list reuses them for other
-- categories without either firing, which would leave the glow on the wrong one.
local function SyncHoverGlow(button)
  button.HighlightTexture:SetShown(button:IsMouseOver())
end

-- Lists the categories with the chosen one's path open. As Blizzard's own list does, the new
-- list replaces the old in one step, keeping the scroll position; emptying the list first would
-- scroll it to the top and back, and redraw every button twice.
local function Rebuild()
  local list = {}
  AddNodes(list, AuctionCategories, 0, nil)
  Jukahama.Style:SetListEntries(scrollBox, list)
  isFilled = true
  scrollBox:ForEachFrame(SyncHoverGlow)
end

-- A click chooses a category for the next search; choosing the chosen one again closes it,
-- going back to its parent or, at the top, to no category. Clicks never search by themselves.
local function OnButtonClick(button)
  local node = button.node
  C_Sound.PlaySound(Jukahama.Style.ClickSounds.ON)
  if node.key == selectedKey then
    selectedKey = node.parentKey
    Rebuild()
    onChosen(selectedKey and node.category.parent, selectedKey)
    return
  end
  selectedKey = node.key
  Rebuild()
  onChosen(node.category, node.key)
end

-- Fills a pooled Blizzard category button for an element.
local function InitButton(button, node)
  if not button.node then
    button:SetScript("OnClick", OnButtonClick)
  end
  button.node = node
  AuctionHouseFilterButton_SetUp(button, node)
end

-- Builds the list in parent, laid out as Blizzard's; onChosenCallback(category, key) runs when
-- one is chosen or closed (both nil when none is left chosen).
function Categories:Create(parent, onChosenCallback)
  local Style = Jukahama.Style
  local metrics = Style.Auction
  onChosen = onChosenCallback

  ns.AddBlizzardBackdrop(parent, AuctionHouseFrame.CategoriesList.Background, 0, false)

  scrollBox = CreateFrame("Frame", nil, parent, Style.Templates.LIST)
  scrollBox:SetPoint("TOPLEFT", metrics.CATEGORY_LIST_LEFT, -metrics.CATEGORY_LIST_TOP)
  scrollBox:SetPoint("BOTTOMRIGHT", -metrics.CATEGORY_LIST_RIGHT, metrics.CATEGORY_LIST_BOTTOM)
  local scrollBar = CreateFrame("EventFrame", nil, parent, Style.Templates.SCROLL_BAR)
  scrollBar:SetPoint("TOPLEFT", scrollBox, "TOPRIGHT", metrics.CATEGORY_BAR_GAP, 0)
  scrollBar:SetPoint("BOTTOMLEFT", scrollBox, "BOTTOMRIGHT", metrics.CATEGORY_BAR_GAP,
    metrics.CATEGORY_BAR_BOTTOM)
  local view = CreateScrollBoxListLinearView()
  view:SetPadding(0, 0, metrics.CATEGORY_LIST_PADDING, 0, 0)
  view:SetElementInitializer(Style.Templates.AUCTION_CATEGORY_BUTTON, InitButton)
  ScrollUtil.InitScrollBoxListWithScrollBar(scrollBox, scrollBar, view)
  Style:EnableSmoothScrolling(scrollBox, scrollBar)
end

-- Clears the chosen category, closing its path, for a search across every category.
function Categories:ClearSelection()
  selectedKey = nil
  Rebuild()
end

-- Lists the categories the first time the tab opens.
function Categories:Fill()
  if not isFilled then
    Rebuild()
  end
end

-- Returns the key stat columns are remembered under for a search in a category (or none).
function Categories:GetColumnsKey(categoryKey)
  return categoryKey or NO_CATEGORY_KEY
end
