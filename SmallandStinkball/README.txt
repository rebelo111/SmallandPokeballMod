SmallandStinkball v15 - Smalland: Survive the Wilds (UE4SS)

Adds the Stinkball, a separate item. Throw one at an animal: it's knocked out
like in a taming trap, then breaks free or wakes up as your companion.
Stink bombs are normal weapons again.

INSTALL
  Copy the SmallandStinkball folder into:
    SMALLAND\SMALLAND\Binaries\Win64\ue4ss\Mods\
  Restart the game.

PLAYING
  - Craft Stinkballs where you craft stink bombs. Same ingredients, 10 a batch.
  - Whenever you have none, 50 are added to your inventory after a few seconds
    (AutoGive = false turns it off). Ctrl+Shift+O gives you another 50.
  - Ctrl+Shift+I puts a Stinkball in your hand, if using it doesn't.
  - The Stinkball has to hit the animal itself.
  - Weakened animals are easier to catch. Chances are in Scripts\config.lua.
  - The party limit is 4 companions. In multiplayer the host needs the mod.

TROUBLESHOOTING
  Ctrl+Shift+P writes a status report to ue4ss\UE4SS.log.
  If the Stinkball item can't be made, stink bombs catch animals instead.
  SeparateItem = false in config.lua goes back to that on purpose.

REMOVE
  Delete the folder. Leftover Stinkballs should turn into stink bomb-like items.
  Back up your save first.
