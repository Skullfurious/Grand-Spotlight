# Grand Spotlight

**A standalone quick-search bar (`Ctrl+Space`) for World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`).**

Open the bar from anywhere to run installed addon slash commands, jump into addon settings pages, toggle live Grand addon settings and safe WoW interface CVars, or locate NPCs, quests, services, and places. Works standalone with zero required dependencies, and connects automatically with **Grand Navigator**, **Grand Creator Kit**, **Grand Compass HUD**, **Grand Notifier**, **Grand Radar**, **Grand Dynamic Interface Events**, and **QuestieDB** when installed.

---

## Highlights

- **Accuracy-First 9-Tier Ranking & Fuzzy Search** — Ranks matches across all sources by relevance (exact primary, primary prefix with closer matches first, secondary exact, primary word-boundary, secondary prefix, substring, then typo-tolerant fuzzy matches) with alphabetical sorting as a final tiebreaker.
- **Installed Slash Commands** — Dynamically scans every registered slash command and its aliases, groups aliases together, and forwards optional arguments via `SlashCmdList` inside `pcall` without `RunMacroText`.
- **Addon Settings Pages, `[Setting]` & `[CVar]` Toggles** — Jump straight to any installed Grand addon or Blizzard AddOn options category by name, toggle live boolean `[Setting]` switches registered across all installed Grand addons (with live `[ON]`/`[OFF]` badges and combat-lockdown guards), and toggle a curated allowlist of safe WoW Forever/Classic `[CVar]` interface settings (filtered to client-available CVars and combat-guarded).
- **Smart NPC, Trainer, Ammo, Quest & Service Search** — Searches world zones via Blizzard map data standalone. With **QuestieDB** (`LibQuestieDB`), searches NPCs, quests, and natural service/shop variants (`nearest`/`nearby`/`closest`, `repair`, `inn`, `flight`, `bank`, `auction`, `stable`, `battle`, `vendor`, `shop`, `armor`, `goods`, `reagent`, `food`, `drink`, `spirit`, `rare`, `elite`, `boss`):
  - **Class-Name Trainer Priority:** searching a class name (such as `hunter`, `nearest hunter`, `hunter trainer`, or localized equivalents) ranks the nearest friendly class trainer above NPCs that merely contain that word in their name.
  - **Character-Aware `trainer`:** generic `trainer` surfaces nearest trainers for your own class, learned professions, Weapon Master, and Riding Trainer at the top while keeping specific queries like `alchemy trainer` or `mage trainer` working.
  - **Ranged-Weapon-Aware Ammo Vendors:** separates Arrow vendors (`arrows`, `bowyer`) from Bullet/Shot vendors (`bullets`, `shot`, `shells`, `gunsmith`), and prioritizes Arrow vendors when a Bow or Crossbow is equipped or Bullet vendors when a Gun is equipped on generic `ammo` searches.
- **Routing or Native Map Pin** — Picking a location routes directly through **Grand Navigator** (`GrandNavigatorAPI`, passing `title`, `npcId`, and `npcName` for 10 yd default arrival and automatic clearing when talking to the target NPC), or places a super-tracked native Blizzard map pin standalone.
- **Reveal Animation, Typing Shake & Ambient Weather** — Smooth open/close reveal animation matching Grand Compass HUD's XP Tooltip and Grand Notifier's tray (honoring `GrandCompassHUDDB.tipP` timings when present while keeping the search box immediately typable), toggleable **Typing Shake** micro-shake on keystrokes that shakes settled snow off the bar in **Grand Dynamic Interface Events**, animated scrolling scanlines, and corner ornaments.
- **Themes, Shared Hub & 9 Languages** — Includes all 24 built-in themes, custom themes and live preview from **Grand Creator Kit**, **Match All Grand Addons**, the shared **Grand Minimap Button**, and reload-free switching across English, German (`deDE`), Spanish (`esES` / `esMX`), French (`frFR`), Korean (`koKR`), Brazilian Portuguese (`ptBR` / `ptPT`), Russian (`ruRU`), Simplified Chinese (`zhCN`), and Traditional Chinese (`zhTW`).

---

## Installation & Access

1. Copy `GrandSpotlight` into `World of Warcraft\_forever_\Interface\AddOns\` and restart the game client.
2. Enable **Grand Spotlight** on the character select screen's AddOns list.
3. Press **Ctrl+Space** (bound automatically on Windows when free; set your own key under **Key Bindings > AddOns > Grand Spotlight** on macOS or if already bound), or type `/gspot` or `/grandspotlight`.
4. Open settings via `/gspot settings`, the shared **Grand Minimap Button**, or **Options > AddOns > Grand Spotlight**.

## Commands

| Command | Action |
|---|---|
| `/gspot` or `/grandspotlight` or `/gspot open` | Toggle the Spotlight search bar |
| `/gspot <query>` | Open Spotlight with `<query>` already typed |
| `/gspot settings` | Open **Options > AddOns > Grand Spotlight** |
| `/gspot reset` | Reset Grand Spotlight settings to defaults (keeps shared theme and minimap button) |
| `/gspot help` | Show command usage in chat |
| `/gdebug` | Print a concise status summary for every installed Grand addon (`/gdebug spotlight` for Spotlight details) |

---

## The Grand Addons Suite

All seven standalone addons for WoW Forever share the 24 built-in themes, **Match All Grand Addons**, scanline/ornament styling, and the **Grand Minimap Button**:

- **Grand Compass HUD** — Rotating compass bar with integrated XP fill, party portrait arrows, and world markers.
- **Grand Creator Kit** — Theme studio (colors, scanlines, corner ornaments, live preview).
- **Grand Navigator** — Navmesh pathfinding and multi-leg travel planning across Eastern Kingdoms, Kalimdor, and Zephras Isle; powers routing for picked Spotlight locations.
- **Grand Notifier** — Real-time combat, whisper, auction, mail, group, and character alerts with a swipeable tray and movable bell.
- **Grand Radar** — Standalone see-through vector overlay map with walls, roads, solid objects, contours, and quest or service marks.
- **Grand Spotlight** — Quick-search bar (`Ctrl+Space`) for slash commands, addon settings, live `[Setting]` and `[CVar]` toggles, and optional QuestieDB NPCs, quests, services, and places.
- **Grand Dynamic Interface Events** — Optional snow, rain, ashes and cinders over the interface, by zone and by the weather in the game.

---

## Architecture

| File | Role |
|---|---|
| `ThemeKit.lua` | Shared with every Grand addon: built-in themes, scanline scroll driver, shared settings/weather registries, matching, minimap hub |
| `Core.lua` | Saved settings, safe client helpers, coroutine slicer, keybind claim, hub and weather/settings registration |
| `Sources.lua` | Dynamic slash commands, addon settings discovery, `[Setting]`/`[CVar]` toggles, optional QuestieDB & map reader, routing/pin actions |
| `Search.lua` | Query parser, 9-tier ranking, typo-tolerant fuzzy matching, sliced search runner, result execution |
| `UI.lua` | Themed Spotlight bar, reveal animation, typing micro-shake, keyboard and mouse navigation |
| `Settings.lua` | `Options > AddOns > Grand Spotlight` panel |
| `Commands.lua` | `/gspot` and `/grandspotlight` slash commands |
| `Locales/` | Language runtime and translation files for all 9 languages (English + 8 locale files) |

---

## Status

Version `0.1.0`. Verified in an offline Lua 5.1 harness; in-game validation on WoW Forever is ongoing.

License: GPL-3.0-or-later.
