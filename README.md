# Grand Spotlight

A quick-search bar (`Ctrl+Space`) for World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`). Pop it open from anywhere to run addon slash commands, jump into addon settings, flip live toggles and interface CVars, or find NPCs, quests, trainers, vendors, and zones without digging through menus.

![Search and set a route](docs/GrandSpotlight.gif)

## What You Can Search

- **Slash commands:** Finds every installed addon's slash commands and aliases, groups aliases together, and passes along any arguments you type.
- **Settings and live toggles:** Jump straight to any Blizzard AddOn or Grand addon options page by name, flip live `[Setting]` switches across installed Grand addons (showing `[ON]` / `[OFF]` right in the list), and toggle a curated list of safe WoW `[CVar]` interface settings.
- **Zones, NPCs, quests, and services:** Searches world zones on its own. With QuestieDB installed, it also searches NPCs, quests, and service keywords (`nearest`/`nearby`/`closest`, `repair`, `inn`, `flight`, `bank`, `auction`, `stable`, `battle`, `vendor`, `shop`, `armor`, `goods`, `reagent`, `food`, `drink`, `spirit`, `rare`, `elite`, `boss`).
- **Smart trainers and ammo:** Searching a class name (like `hunter` or `nearest mage`) puts the nearest friendly class trainer at the top. Typing `trainer` surfaces nearby trainers for your own class, learned professions, Weapon Master, and Riding Trainer. Searching `ammo` favors arrow vendors when you have a bow or crossbow equipped and bullet vendors when you use a gun (or search `arrows` / `bullets` directly).
- **Routing or map pins:** Selecting a location starts a walkable route through Grand Navigator when installed (clearing automatically when you talk to the target NPC), or drops a standard tracked Blizzard map pin when used standalone.
- **Typo-tolerant and tactile:** Handles typos cleanly, opens with a smooth reveal, and includes an optional **Typing Shake** effect that also shakes settled snow off the bar in Grand Dynamic Interface Events.

## Installation and Commands

1. Copy `GrandSpotlight` into `World of Warcraft\_forever_\Interface\AddOns\` and restart the game client.
2. Enable **Grand Spotlight** on the character select screen.
3. Press **Ctrl+Space** (bound automatically on Windows when free; set your own key under **Key Bindings > AddOns > Grand Spotlight** on macOS or if already bound), or type `/gspot` or `/grandspotlight`.
4. Open settings via `/gspot settings`, the shared **Grand Minimap Button**, or **Options > AddOns > Grand Spotlight**.

| Command | What it does |
|---|---|
| `/gspot` or `/grandspotlight` or `/gspot open` | Toggle the Spotlight search bar |
| `/gspot <query>` | Open Spotlight with `<query>` already typed |
| `/gspot settings` | Open Grand Spotlight options |
| `/gspot reset` | Reset Spotlight settings to defaults (keeps shared theme and minimap button) |
| `/gspot help` | Show command usage in chat |
| `/gdebug` | Print a short status summary for every installed Grand addon (`/gdebug spotlight` for details) |

## Themes, Languages, and Other Grand Addons

Includes all 24 shared Grand themes, custom themes and live preview from Grand Creator Kit (with scanlines and corner ornaments), Match All Grand Addons, and the Grand Minimap Button. Switches live without a `/reload` across 9 languages (English, German, Spanish, French, Korean, Brazilian Portuguese, Russian, Simplified Chinese, and Traditional Chinese).

Other Grand addons (each works standalone):

- [Grand Compass HUD](https://github.com/Skullfurious/Grand-Compass-HUD): rotating compass bar, XP fill, party portrait arrows, and world markers.
- [Grand Creator Kit](https://github.com/Skullfurious/Grand-Creator-Kit): theme editor with live preview.
- [Grand Navigator](https://github.com/Skullfurious/Grand-Navigator): walkable navmesh routing and multi-leg trip planning.
- [Grand Notifier](https://github.com/Skullfurious/GrandNotifier): combat, whisper, auction, mail, and group alerts with a swipeable tray.
- [Grand Radar](https://github.com/Skullfurious/Grand-Radar): see-through vector map overlay.
- [Grand Dynamic Interface Events](https://github.com/Skullfurious/Grand-Dynamic-Interface-Events): snow, rain, and ashes over your interface.

## License

GNU General Public License v3.0 or later. See `LICENSE` and `NOTICE.md`.

Creator:

![Skullfurious](docs/Skullfurious-Idle.gif)
