# Smalland Stinkball Mod

A UE4SS Lua mod for **Smalland: Survive the Wilds**. It adds the Stinkball, a separate throwable item. Hit an animal with one and it's knocked out like in a taming trap, then it either breaks free or wakes up as your companion. Bosses can be caught too, at lower odds.

## Install

1. Install [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) for the game (made with v4.0.0).
2. Copy the `SmallandStinkball` folder into `SMALLAND\SMALLAND\Binaries\Win64\ue4ss\Mods\`.
3. Restart the game.

Back up your save before using it.

## Playing

- Craft Stinkballs where you craft stink bombs: same ingredients, 10 per batch.
- When you have none, 50 are added to your inventory after a few seconds. Set `AutoGive = false` to turn this off.
- The Stinkball has to hit the animal itself.
- Weakened animals are easier to catch.
- The party limit is 4 companions.
- In multiplayer, the host needs the mod.

| Keys | Action |
|---|---|
| Ctrl+Shift+O | Give 50 Stinkballs |
| Ctrl+Shift+I | Put a Stinkball in your hand |
| Ctrl+Shift+P | Write a status report to `ue4ss\UE4SS.log` |

Catch chances and other settings are in `SmallandStinkball/Scripts/config.lua`.

## Status

v15. The latest fix, for equipping and throwing the separate item, has passed simulated tests but hasn't been confirmed in the game yet.

Unofficial fan mod, not affiliated with the game's developers.
