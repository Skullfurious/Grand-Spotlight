# Grand Spotlight — Next Steps

## Scheduled

- **Class-name trainer priority & character-aware `trainer` search:** boost nearest `<Class>` Trainer ahead of NPC name matches when typing a class name (e.g. `hunter`), and when typing `trainer` surface nearest trainers for the character's own class, learned professions (`GetSkillLineInfo`), and weapon/riding skills.
- **Ranged-aware ammo/arrow/bullet/shot vendors:** distinguish Arrow vs Bullet/Shot vendors from QuestieDB item/subname data (`class 6`, subclass `2` arrows / `3` bullets) so `arrows` and `bullets`/`shot` resolve accurately, and generic `ammo` prioritizes the type matching the character's equipped ranged weapon (`GetInventoryItemID("player", 18)` + `GetItemInfoInstant`).
- In-game testing across combat lockdown, `/reload`, `/g` slash ranking, fuzzy shop/service queries (`nearby armr shop`, `nearest armor store`, `nearby ammo shop`, `nearest vendor`), GrandNavigator NPC auto-clear on arrival/talk, live theme/language switches, QuestieDB present/absent, and GrandNavigator present/absent.
- Set `CF_API_TOKEN` repo secret and publish first release (`v0.1.0`).

## Optional ideas

- Optional future sources: player spells/mounts/toys (safe non-combat lookup or tooltip), recent search history, or quick macro triggers.
