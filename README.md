# Grand Spotlight

**A quick-search bar (`Ctrl+Space`) for World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`).**

Open the bar from anywhere to run installed addon slash commands, jump directly into addon settings pages, or locate NPCs, quests, services and places. Works standalone with zero required dependencies, and connects automatically with **Grand Navigator**, **Grand Creator Kit**, and **QuestieDB** when installed.

---

## Highlights

- **Installed slash commands** — Dynamically scans every registered slash command and its aliases. Type `/cmd` or a keyword, optionally with arguments, and press Enter to run it.
- **Addon settings pages** — Jump straight to any installed Grand addon or Blizzard AddOn options category by name (for example, `radar`, `compass`, `notifier`, or `creator`).
- **NPCs, quests, services & places** — When QuestieDB (`LibQuestieDB`) is installed, search by name, title, quest, or service keyword (`repair`, `inn`, `flight`, `bank`, `auction`, `stable`, `battle`, `vendor`, `trainer`, `spirit`, `ammo`, `rare`, `elite`, `boss`). World zones are also searchable via Blizzard map data.
- **Routing or native map pin** — Picking a location routes directly through **Grand Navigator** (`GrandNavigatorAPI`) when installed, or places a super-tracked native Blizzard map pin standalone.
- **Themes & shared hub** — Includes all 24 built-in themes, live preview and custom themes from **Grand Creator Kit**, **Match All Grand Addons**, and the shared **Grand Minimap Button**.
- **Languages** — English, German, Spanish, French, Korean, Brazilian Portuguese, Russian, Simplified and Traditional Chinese. Switches live without a reload.

---

## Installation & Access

1. Copy `GrandSpotlight` into `World of Warcraft\_forever_\Interface\AddOns\` and restart the game client.
2. Enable **Grand Spotlight** on the character select screen's AddOns list.
3. Press **Ctrl+Space** (bound automatically on Windows when free; set your own key under **Key Bindings > AddOns > Grand Spotlight** on macOS or if already bound), or type `/gspot` or `/grandspotlight`.

## Commands

- `/gspot` or `/gspot open` — Toggle the Spotlight search bar.
- `/gspot <query>` — Open Spotlight with `<query>` already typed.
- `/gspot settings` — Open the settings page under **Options > AddOns > Grand Spotlight**.
- `/gspot reset` — Reset Grand Spotlight settings to defaults.
- `/gspot help` — Show command usage in chat.
- `/gdebug` — Print a concise status summary for every installed Grand addon (`/gdebug spotlight` for Spotlight details).

---

## Architecture

| File | Role |
|---|---|
| `ThemeKit.lua` | Shared with every Grand addon: built-in themes, matching, minimap hub |
| `Core.lua` | Saved settings, safe client helpers, coroutine slicer, keybind claim, hub registration |
| `Sources.lua` | Dynamic slash commands, addon settings discovery, optional QuestieDB & map reader, routing/pin actions |
| `Search.lua` | Query parser, ranking, sliced search runner, result execution |
| `UI.lua` | Themed Spotlight bar, keyboard and mouse navigation |
| `Settings.lua` | `Options > AddOns > Grand Spotlight` panel |
| `Commands.lua` | `/gspot` and `/grandspotlight` slash commands |
| `Locales/` | Language runtime and translations for all 8 languages |

---

## Status

Version `0.1.0` (early development). Verified in an offline Lua 5.1 harness; in-game testing on WoW Forever is next.

License: GPL-3.0-or-later.
