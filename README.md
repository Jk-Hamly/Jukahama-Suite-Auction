# Jukahama Suite - Auction

**Shop the auction house by stats: filter and sort every listing by what the item actually does.**

Auction turns the auction house's Buy tab into a stat browser. Pick a category, tick the stats you
care about, and see every matching item with its stats in columns, sorted however you like.

*Requires [Jukahama Suite - Core](https://www.curseforge.com/wow/addons/jukahama-suite-core).*

## Features

- **Category tree** on the left: Weapons, Armor (down to Mail > Chest, Feet, Hands...),
  Containers, Consumables, Trade Goods, Ammo and more.
- **Stat columns** that fit the category, such as Armor for armor, plus **Available** and
  **Price**. Click any header to sort.
- **Stat filters** on the right:
  - Rarity
  - Requirements: level range
  - Attributes: Strength, Agility, Stamina, Intellect, Spirit
  - Offense: Attack Power, Ranged Attack Power, Spell Power, Spell Damage, Healing, Hit, Crit,
    Expertise, Spell Piercing
  - *Clear filters* to start over
- **Usable** and **Uncollected** checkboxes beside the search box.
- A running count, such as *4572 of 4572 kinds of item shown*.
- **Item view:** click a result to see its listings and buy. Commodities use Blizzard's own buy
  dialog. To buy several of an item, confirm the count and total once, then each click buys the
  cheapest one left, never spending past the total you confirmed.
- The auction house widens while the tab is shown, to fit the columns, and goes back to its own size
  on any other tab.

## Works alongside

Blizzard's auction house window stays in place, so **Auctionator**, **CraftersJournal** and other
auction addons keep working, and their searches still run.

## Removing it

Remove the folder and Blizzard's Buy tab comes back unchanged.

## Source code

This addon is open source on GitHub: [Jk-Hamly/Jukahama-Suite-Auction](https://github.com/Jk-Hamly/Jukahama-Suite-Auction), one of the Jukahama Suite's repositories (one per addon). Its code is under the MIT License, so you are free to use, change and share it; the game data and art it ships keep their own licences (see its LICENSE.txt).

## Credits

The suite's data and art come from these sources, with thanks. Their licences travel with the
data that uses them.

- **Blizzard Entertainment**: World of Warcraft: Forever's art, interface templates and client
  data, which every window and the map's images are made from. World of Warcraft is a trademark of
  Blizzard Entertainment, Inc.; this suite is not affiliated with or endorsed by Blizzard.
- **MapGen**: the world and dungeon map images and zone data, rendered from the game client's
  files.
- **AI-generated art**: the Alliance and Horde wax seals on the work order page, made for the
  suite (not covered by the code's MIT License).
- **[forever-db](https://github.com/foreverfraddons/forever-db)** (GPL-3.0): WoW Forever's
  townsfolk, vendors and their stock, mailboxes, dungeon entrances, and the boats and zeppelins
  with their routes.
- **Data from [ForeverDB.net](https://foreverdb.net)** (GPL-3.0): the Warband Journal's dungeon
  and raid bosses and what each drops, with drop chances from players' kills in WoW Forever
  (Classic's from cMaNGOS classic-db where Forever has none).
- **[cMaNGOS classic-db](https://github.com/cmangos/classic-db)** (GPL-3.0): what each NPC does,
  vendors' stock, dungeons' levels, where instance entrances lead and where bosses stand.
- **WoW Forever and WoW Classic client tables** (from [wago.tools](https://wago.tools);
  Blizzard Entertainment's game data): where each instance portal stands, so every door of an
  instance has its own entrance, every recipe a work order can ask for, with its materials, and
  the flight masters the map finds the player from inside instances.
- **[Dungeon Journal](https://www.curseforge.com/wow/addons/dungeonjournal)** by Exehn: the idea of
  finding the player inside instances from the game's navigation distances to flight masters.
  The map's way of doing it is written anew, with none of its code.

Through forever-db:

- [QuestieDB (WoW Forever)](https://github.com/Questie/QuestieDB) (GPL-3.0)
- [VMaNGOS world database](https://github.com/vmangos/core) (GPL-2.0-or-later)
- [pfQuest database](https://github.com/shagu/pfQuest) (MIT)
- [AllTheThings (WoW Forever database)](https://github.com/ATTWoWAddon/AllTheThings) (MIT)
- WoW Forever client tables ([wago.tools](https://wago.tools), via AllTheThings): Blizzard
  Entertainment's game data
- [LegacyForever](https://github.com/cjber/legacy-forever) (GPL-3.0-or-later)
- [Shortest Path Forever](https://github.com/cjber/shortest-path-forever) (GPL-3.0-or-later)
- [Drop Tables](https://github.com/valcheffnet/DropTables) (CC BY-SA 4.0), with Blackthornes
  Farmer (MIT), EG Link (CC BY 4.0) and Everloot (CC BY-SA 4.0) data
- WoW Forever client terrain ([wago.tools](https://wago.tools)), zone borders after OpenMap's
  method (MIT)
