# Grand Spotlight — Next Steps

## Scheduled

- **Animate Spotlight opening like XP Tooltip / GrandNotifier:** add the matching reveal/open animation (and corner-ornament/content fade, zero allocations in `OnUpdate`, reading `GrandCompassHUDDB.tipP` timings when available with matching standalone defaults) when opening/closing the Spotlight search bar.
- In-game testing across combat lockdown, `/reload`, `/g` slash ranking, fuzzy shop/service queries (`nearby armr shop`, `nearest armor store`, `nearby ammo shop`, `nearest vendor`), GrandNavigator NPC auto-clear on arrival/talk, live theme/language switches, QuestieDB present/absent, and GrandNavigator present/absent.
- Set `CF_API_TOKEN` repo secret and publish first release (`v0.1.0`).

## Optional ideas

- Optional future sources: player spells/mounts/toys (safe non-combat lookup or tooltip), recent search history, or quick macro triggers.
- Optional polish — typing micro-shake (toggleable): subtle 1–2 px damped shake on keystrokes in the Spotlight search box, with a toggle so players can disable it if they prefer a still bar.
