# Grand Spotlight

Standalone quick-search bar (`Ctrl+Space`) for World of Warcraft Forever (Interface `16001`). Searches installed addon slash commands, addon settings pages, and optional QuestieDB NPCs, quests, services and places. Routes through `GrandNavigatorAPI` when installed or sets a native Blizzard map pin standalone. Rules shared by every Grand addon are in `..\AGENTS.md` (the maintainer's working folder, not part of this repository). Read it first unless it is already in context.

## Status

- Initial dev version `0.1.0` (`## Version: 0.1.0`, `GS.version = "0.1.0"`) with an `Unreleased` section in `CHANGELOG.txt`. CurseForge project (`1918613`, slug `grand-spotlight`) and GitHub repo (`Skullfurious/Grand-Spotlight`) created; not yet tagged or published.
- Accuracy-first multi-tier ranking, typo-tolerant fuzzy search, proximity/shop/service variants (armor, ranged-weapon-aware ammo/arrows/bullets/shot, vendor, repair, goods, reagents, food/drink), class-name trainer priority and character-aware `trainer` search (own class, learned professions, Weapon Master, Riding Trainer), `GrandNavigatorAPI.Go` NPC metadata (`title`, `npcId`, `npcName`), `[Setting]` Grand addon boolean toggles, `[CVar]` allowlisted interface CVar toggles, toggleable typing micro-shake with `"spotlight"` weather bounding-box snow shake-off, ThemeKit scanlines + corner ornaments on the Spotlight bar and settings dropdown popup, centered footer hint/status blurb (`Search /commands...`), and the open/close reveal animation (matching XP Tooltip / Grand Notifier and reading `GrandCompassHUDDB.tipP` with standalone defaults) are implemented and verified offline.
- **Next:** in-game testing on WoW Forever and publishing the first release (`v0.1.0`; see `NEXT_STEPS.md`).
- Backlog: `NEXT_STEPS.md`.

## Facts

- Repository: `Skullfurious/Grand-Spotlight` (public). CurseForge: Project ID `1918613`, slug `grand-spotlight`.
- Commands: `/gspot`, `/grandspotlight` (`help`, `open`, `settings`, `reset`, or `<query>`; plus shared `/gdebug` / `/gdebug spotlight`). Keybind: `GRANDSPOTLIGHT_TOGGLE` (`Ctrl+Space` default when free, skipped on macOS).
- Saved variables: `GrandSpotlightDB` (`theme`, `language`, `sources`, `keySets`, `themeLink`, `themeCache`, `grandHub`). Licence: GPL-3.0-or-later.
- Version: `## Version` in `GrandSpotlight.toc` and `GS.version` in `Core.lua`.
- Globals: `GrandSpotlight`, `GrandSpotlightDB`, `GrandThemeLink`, `GrandSpotlight_Binding`, `BINDING_*`, `SLASH_*`.

## Where things live

| File | Role |
|---|---|
| `Locales\Setup.lua`, `Locales\Locale.lua`, `Locales\*.lua` | Runtime localization and 8 translations (master `Locale.lua` in `..\locale-kit`) |
| `ThemeKit.lua` | Copy; change only the master in `..\theme-kit`. Built-in themes, shared matching, minimap hub |
| `Core.lua` | Saved settings, safe client wrappers, coroutine slicer, ThemeKit/hub registration, default keybind claim |
| `Sources.lua` | Dynamic slash-command scanner, Blizzard/Grand settings discovery, optional QuestieDB NPC/quest/service/place reader, GrandNavigatorAPI routing + map-pin fallback |
| `Search.lua` | Query parser, multi-source ranking, sliced async search runner, row execution |
| `UI.lua` | Themed Spotlight search bar, keyboard/mouse navigation, debounced typing |
| `Settings.lua` | `Options > AddOns > Grand Spotlight` panel (theme, hub, sources, language, keybind readout) |
| `Commands.lua` | `/gspot` and `/grandspotlight` slash commands |

## Fixed rules

- Must work standalone with zero optional dependencies installed (`GrandCreatorKit`, `GrandNavigator`, `Questie` are all optional).
- Only interact with `GrandNavigator` through its public `GrandNavigatorAPI` (`version == 1`); never read internal `GrandNavigator` tables.
- Never call `RunMacroText` or taint secure Blizzard UI; invoke `SlashCmdList` handlers and Blizzard Settings/Map APIs inside `pcall` and respect `InCombatLockdown()`.
- Saved themes, `themeLink`, and `grandHub` survive updates and `GS.Reset()`.

## Checks

```powershell
cd D:\dev\mods\wowf
python theme-kit\test.py
python locale-kit\locales.py check --strict GrandSpotlight
```

## Release checklist

1. Update `CHANGELOG.txt` and `README.md`.
2. Run full checks (`theme-kit\test.py` and `locale-kit\locales.py check --strict`).
3. When asked and `X-Curse-Project-ID` is set: run `..\publish.ps1 GrandSpotlight <Version>`.
