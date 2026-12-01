# Iriska The Cat

<img src="workshop_preview.jpg" alt="Iriska in game" width="320">

A Don't Starve Together mod that adds Iriska, a chubby fluffy cat, to your world. There is one Iriska per world, shared by all players. She appears near the portal and follows whoever fed her last.

What she does:
- Eats almost anything and loves Fish Sticks. The hungrier she gets, the slower and lazier she is, and the more she begs for food.
- Being near her slowly restores sanity.
- Naps when her player settles down at base, plays with butterflies, birds and rabbits, and bats at items lying around.
- Gets the evening zoomies.
- Meows.
- Begs when someone opens an Ice Box or Crock Pot.
- Hides from rain and heat under trees.
- Hisses at hounds, spiders and catcoons that are fighting, and bolts from lightning.
- Sometimes leaves a small manure after a meal.

## Install

**Steam Workshop (easiest):** subscribe to [Iriska The Cat](https://steamcommunity.com/sharedfiles/filedetails/?id=3848855967), then enable it in the world's Mods tab when hosting. Players who join get it automatically.

### Manual install

Without the Workshop, every player who joins a world with Iriska needs the mod installed the same way, with the folder named `iriska`.

1. Download `iriska-the-cat-vX.Y.Z.zip` from [Releases](https://github.com/MrMebelMan/dst-iriska-the-cat/releases) (it contains the `iriska` folder), or take the `mod` folder of this repository and rename it to `iriska`.
2. Put the `iriska` folder into the game's `mods` folder.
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
