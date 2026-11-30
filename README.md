# Iriska The Cat

A Don't Starve Together mod that adds Iriska, a chubby fluffy cat, to your world. There is one Iriska per world, shared by all players. She appears near the portal and follows whoever fed her last.

What she does:
- Eats almost anything (meat, veggies, cooked food) and loves Fish Sticks. The hungrier she gets, the slower and lazier she is, and the more she begs.
- Anyone can feed and pet her. Being near her slowly restores sanity.
- Naps (only when her player is settled at base), hunts butterflies, birds and rabbits, bats at items lying around.
- Evening zoomies with meows.
- Begs when someone opens an Ice Box or Crock Pot, hides from rain and heat under trees, hisses at hounds, spiders and catcoons that are fighting, bolts from lightning.
- Sometimes leaves a small manure after a meal.
- Speaks Russian when the [Russification Pack for DST](https://steamcommunity.com/sharedfiles/filedetails/?id=1240565842) is enabled.

## Install

The mod is not on the Steam Workshop. Every player who joins a world with Iriska needs the mod installed the same way, with the folder named `iriska`.

1. Get the `mod` folder of this repository (download the repository as a zip and unpack it, or clone it).
2. Copy the `mod` folder into the game's `mods` folder and rename the copy to `iriska`.
3. Start Don't Starve Together, open **Host Game**, pick a world, go to the **Mods** tab, enable **Iriska The Cat** and start.

Players who only join need step 1 and 2; the host enables the mod.

### Windows

`mods` folder (default Steam library):

```
C:\Program Files (x86)\Steam\steamapps\common\Don't Starve Together\mods\
```

If the game is in another Steam library: in Steam, right-click **Don't Starve Together**, **Manage**, **Browse local files**, then open `mods`.

Result: `...\Don't Starve Together\mods\iriska\modinfo.lua` exists.

### Linux

```
~/.local/share/Steam/steamapps/common/Don't Starve Together/mods/
```

From the repository folder:

```
cp -r mod "$HOME/.local/share/Steam/steamapps/common/Don't Starve Together/mods/iriska"
```

### macOS

The `mods` folder is inside the game's app bundle:

```
~/Library/Application Support/Steam/steamapps/common/Don't Starve Together/dontstarve_steam.app/Contents/mods/
```

In Finder: right-click `dontstarve_steam.app`, **Show Package Contents**, open `Contents/mods`. From the repository folder in Terminal:

```
cp -r mod "$HOME/Library/Application Support/Steam/steamapps/common/Don't Starve Together/dontstarve_steam.app/Contents/mods/iriska"
```

## Update

Replace the `iriska` folder with the new `mod` folder. All players need the same version; a mismatch can stop them from joining.

Steam updates of the game can clear the `mods` folder. If Iriska disappears from the Mods list, copy her in again.

## Uninstall

Disable the mod in the world's Mods tab, then delete the `iriska` folder.
