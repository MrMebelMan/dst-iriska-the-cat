# Iriska: Don't Starve Together pet mod

Multiplayer DST mod that adds Iriska, a cat. One Iriska per world, shared by all players.

## Decisions
- Single shared cat per world, not a per-player critter.
- Art: start from the game's Kittington critter art (bank `kittington`, build `kittington_build`); later replace the build with art drawn from photos of the real cat via the OpenAI image API (`art/`). Only the build (body-part images) changes; Kittington's animations are reused.
- Diet: like Kittington (omnivore, favourite food Fish Sticks, critter hunger via `perishable`).
- Obtaining: she is already there. One Iriska per world, spawned near the spawn portal on world start, or on load of an existing world that has none yet.
- `all_clients_require_mod = true`: the mod ships its own anim zip, so every client must download it.

## Layout
- `tools/`: `check_lua.py` (Lua checks, also `--tag vX.Y.Z` / `--version`), `check_speech.lua` (runs `modmain.lua` in a fake mod env, English and with a fake Russification Pack, and checks every character has all inspect lines; `--print` lists them), `release.sh`.
- `README.md`: install steps for players (Windows, Linux, macOS).
- `mod/`: the mod folder as the game loads it.
  - `modinfo.lua` (mod name "Iriska The Cat"), `modmain.lua` (assets, strings, adds `iriskaspawner` to the forest world).
  - `scripts/prefabs/iriska.lua`: adapted `MakeCritter` (critter_kitten): bank `iriska`, build `iriska_build`, tag `fedbyall` (anyone may feed her; `modmain.lua` adds Pet for players other than her leader, since the game offers it only to the leader), feeding sets the feeder as follower leader and queues the meowing cute emote; 10% of meals end in a Manure drop 20-60 s later (`POOP_*`), drawn at half size via a networked, saved flag added to `poop` in `modmain.lua`, knownlocation `home`. She sleeps (night or daytime nap) only without a leader or when the leader is settled: stayed within `SETTLE_RADIUS` for `SETTLE_TIME`, i.e. at base, not exploring.
  - `scripts/brains/iriskabrain.lua`: game `crittersbrain` copy; pounces (playful state) on butterflies/birds near her leader even while the leader moves, follows tightly while the leader moves, roams around an idle leader and now and then (40-120 s) walks to an item lying near her and bats at it (`playwithitem`: `emote_paw` or `interact_active`/`interact_passive`); without a leader she pounces, plays with items and wanders around `home`. The roam `Follow` max distance must equal the `Wander` distance: past it, `Wander` walks straight to the leader's position and pushes against the player.
  - `scripts/stategraphs/SGiriska.lua`: game `SGcritter_kitten` copy with Iriska's sounds and emote pool (petting plays `emote_pet` or `emote_combat2`; `emote_paw` only exists for the diagonal facings, so it plays only when `GetCurrentFacing()` is diagonal), requires the game's `SGcritter_common`.
  - Begging: when a player opens a `fridge` or `stewer` container within 15 units (`opencontainer` event on each player), with a 25% chance (240 s cooldown) she runs to them, stops 2.5 units away and plays `hungry` (annoyed meow) or the `emote_cute` hop every 3 s for 9 s, waking up if needed.
  - Rain: she counts as sheltered with a `shelter`-tagged entity (trees) within 2 units, as players do. Wet: no pouncing, naps or zoomies; complains (`hungry`) now and then; with an idle leader she sits under shelter within 7 units of them, otherwise sits still. Following an active leader still comes first.
  - Hiss (`hiss` state, `emote_combat` pre/loop/pst): at hounds, spiders, catcoons within 6 units that have a combat target and don't follow a player; 15 s cooldown.
  - Item batting picks `interact_active`, `interact_passive`, `emote_nuzzle`, `emote_combat2` or (diagonal facings) `emote_paw`, and nudges the item away (low `Launch`-style velocity) 12 frames in.
  - Hunger (`GetActivity`: 1 above 50% food, down to 0.4 when starving): walk speed scales with it (min 0.5x), emote, pounce, item play and zoomies happen less, naps more; begging chance rises to 100% and its cooldown drops to 60 s.
  - Heat (daytime world temperature >= `HOT_TEMP` 55): she seeks shade like rain shelter (same `shelter` check), naps only in shade but more often (70%, 90 s cooldown), no hunting or zoomies.
  - Lightning (`ms_sendlightningstrike` within 20 units): wakes, runs 10 units away from the strike for 2.5 s, then hisses toward it.
  - `sanityaura` `SANITYAURA_SMALL_TINY` (about 80 sanity per day at her side, with distance falloff).
  - Tag `scarytoprey`, as players have: rabbits, birds, butterflies, gobblers, penguins, moles flee from her. Rabbits are pounce prey too; she gives up a chase after 6 s.
  - Glowing eyes: every client (common part of the prefab) checks every 0.5 s and, at night while she is awake, draws the `eye` symbol unlit (`SetSymbolLightOverride`) with bloom; the server tags her `iriska_sleeping` on `gotosleep`/`onwakeup` so clients can see she has her eyes closed.
  - Inspect lines: `scripts/iriska_speech.lua` (plain data, `require`d by `modmain.lua`) has `en` and `ru` tables: per speaking character (`GENERIC` = Wilson, WILLOW ... WANDA) a line for `GENERIC` and each mood the prefab's `inspectable.getstatus` returns (ZOOMIES, SLEEPING, BEGGING, WET, HOT, STARVING, HUNGRY). Wes (mime) and Wonkey (monkey speech) get theirs from the game; modded characters fall back to `GENERIC`. `ru` is used when the Russification Pack for DST (workshop 1240565842, priority 2023, loads first) runs in full mode: it exposes `GLOBAL.mods.RussianLanguagePack` with `RegisterRussianName(key, name, gender, walkto, defaultaction, capitalized)` for the name's cases (capitalized = true, or actions read "Погладить ириску") and `CurrentTranslationType` / `TranslationTypes.FontsOnly`.
  - Zoomies (`zoomies*` states): 5-8 segments, 70% zigs, each either a sprint (`walk_loop` at 1.8x, motor speed 10, sharp random turns) or a zig (`interact_active` frames 8-64 only, chained hops restart at 24, since frames 0-4 and 68+ are sitting; its drawing hops back and forth along her facing, while she slides sideways, perpendicular to her rotation, so it zig-zags from any camera angle; she is first turned to a side facing). Each segment checks walkable ground and walls/structures ahead. The brain is stopped while zooming; she meows at the start and on 85% of direction changes (new segments, at least 1.5 s apart), and ends with `walk_pst` and sometimes a lick. Scheduled in `iriska.lua`: once at a random moment 5-60 s after dusk starts (waking her if asleep), 35% chance of another at night. Test: `c_findnext("iriska").sg:GoToState("zoomies")`.
  - `scripts/components/iriskaspawner.lua`: forest-only world component; on load and at every new day, spawns her at the `multiplayer_portal` if no `iriska` exists (next to the first joining player if there is no portal). Critters have no health, so she can't die; the daily check covers removal.
  - `anim/`: zips written by `art/ build`.
- `art/`: art pipeline (Python, uv). `klei.py` reads/writes KTEX textures, `build.bin`, `anim.bin`; `iriska_art.py` is the CLI; `prompt.txt` is the image prompt template; `prompts/<symbol>.txt` adds instructions for one part (e.g. `eye`); `photos/` holds the cat photos (max 15).
- `art/work/`, `ref/`: generated, gitignored.

## Game paths (this machine)
- Install: `~/.local/share/Steam/steamapps/common/Don't Starve Together` (`<game>`). Never edit files there except the mod link in `<game>/mods/`.
- Game Lua source: `<game>/data/databundles/scripts.zip`. Extract for reading: `unzip -q "<game>/data/databundles/scripts.zip" -d ref/`.
- Kittington anims: `<game>/data/anim/kittington_{build,basic,emotes,traits,jump}.zip`.
- Logs: `~/.klei/DoNotStarveTogether/client_log.txt`, `master_server_log.txt`, `caves_server_log.txt`.

## Modding reference
- `modinfo.lua`: `name`, `description`, `author`, `version`, `api_version = 10`, `dst_compatible = true`, `all_clients_require_mod = true`, `client_only_mod = false`, `server_filter_tags`, optional `icon_atlas`/`icon`, `configuration_options`.
- `modmain.lua` runs in a mod env: game globals via `GLOBAL.X`; register `PrefabFiles = {...}` and `Assets = { Asset("ANIM", "anim/iriska_build.zip") }`; hooks `AddPrefabPostInit`, `AddComponentPostInit`, `AddRecipe2`, `AddSimPostInit`; strings via `GLOBAL.STRINGS.NAMES.IRISKA` and `STRINGS.CHARACTERS.GENERIC.DESCRIBE.IRISKA`.
- Prefab network split: code before `inst.entity:SetPristine()` runs on server and clients (transform, anim state, network, tags); after `if not TheWorld.ismastersim then return inst end` it is server only (components, brain, stategraph). Client-visible state goes through tags, replicas or net vars.
- Base code to copy from (in `scripts.zip`): `prefabs/critters.lua` (`MakeCritter("critter_kitten", "kittington", 6, ...)`, six-faced), `brains/crittersbrain.lua`, `stategraphs/SGcritter_kitten.lua` + `SGcritter_common.lua`. Vanilla critters are per player (`petleash` component on the player, `follower` with that player as leader, adopted at the Critter Den via `critter_kitten_builder`); Iriska needs her own world-level spawn and leader handling.
- Use `AnimState:SetBank("iriska")` + `AnimState:SetBuild("iriska_build")`, with `Asset("ANIM", ...)` for `anim/iriska_build.zip` and `anim/iriska_{basic,emotes,traits,jump}.zip` (jump = boat hopping). The `iriska_*` anims are Kittington's re-banked copies (Kittington stays untouched for other players' critters) with `EAR_FOLLOW_HEAD` edits: in sleep anims the ears are rotated to the head's up direction and raised by `SLEEP_EAR_RAISE` along it, so the round head doesn't hide them.

## Art pipeline (`art/`)
Run everything from `art/`. On NixOS enter `nix-shell shell.nix` first (puts zlib on the loader path for PyPI Pillow); elsewhere just use `uv`.
```
uv run python iriska_art.py extract                 # Kittington parts -> work/kittington/parts/<symbol>/<symbol>-<frame>.png (127 parts)
uv run python iriska_art.py generate --dry-run      # list API calls
uv run python iriska_art.py generate --symbols head --limit 1   # needs OPENAI_API_KEY and photos/
uv run python iriska_art.py recolour --symbols catcoon_tail,catcoon_tail_flick   # no API: Kittington frames recoloured with colours learned from generated body frames
uv run python iriska_art.py tail-strip              # 1 API call: one straight Iriska tail -> work/iriska/tail_strip.png (prompt: tail_prompt.txt)
uv run python iriska_art.py tail                    # no API: bend the strip along every Kittington tail frame (--puff for thickness)
uv run python iriska_art.py copy-frame nose-7 nose-0   # neutral "w" mouth instead of Kittington's frowning default mouth
uv run python iriska_art.py generate --symbols eye --frames 0,4 --variant lidded   # variant set from prompts/variants/lidded.txt -> work/iriska/variants/lidded/
uv run python iriska_art.py variants                # work/variants.html: idle front/side for current + each variant
uv run python iriska_art.py use-variant lidded      # copy a variant's parts into work/iriska/parts
uv run python iriska_art.py extra leg_up               # 1 API call: a part Kittington doesn't have (prompts/extra/leg_up.txt) -> work/iriska/extra/leg_up.png, added as symbol leg_up on atlas-1
uv run python iriska_art.py blank --symbols mask        # part not drawn at all (Kittington's catcoon bandit mask; Iriska has none)
uv run python iriska_art.py preview                 # work/preview.html: every animation of the iriska bank as an auto-cropped WebP (X_pre/X_loop/X_pst joined into one clip) + every part
uv run python iriska_art.py sound                   # ../sounds/*.mp3 -> ../mod/sound/iriska.fev + iriska.fsb (needs wine + ffmpeg, see Sound)
uv run python iriska_art.py icon                    # ../mod/modicon.tex + modicon.xml (128x128 front idle frame; preview work/modicon.png)
uv run python iriska_art.py build                   # ../mod/anim/iriska_build.zip (atlas-0 + atlas-1) and iriska_{basic,emotes,traits,jump}.zip
```
- `generate` skips parts that already exist (`--force` redoes them); outputs go to `work/iriska/parts/`, the raw 1024px API image next to each as `*.raw.png`. Delete a part file to regenerate it.
- Use `generate` for parts with few frames and `recolour` for parts with many animation frames (tail: 73): separate API calls per frame put patches in different places and flicker; `recolour` maps Kittington luminance to Iriska colours by quantile matching against the `--source` symbol's generated frames, so every frame gets the same mapping.
- Default model `gpt-image-2.6-sunburst` (`--model`, `--quality low|medium|high|xhigh|max`). Images API `edits`: up to 16 input images, `background=transparent`.
- Format facts: KTEX header bitfield is platform(4) compression(5, DXT5=2) type(4) mips(5) flags(2) fill(12), then per mip `u16 w, u16 h, u16 pitch, u32 size`. Atlas pixels are premultiplied alpha, and rows are bottom-up (parts are flipped to upright). Each build frame's triangles clip what the game draws, so art outside the original silhouette is cut off; the preview shows exactly that.
- `preview` and `build` stretch each generated part so its opaque area matches the original part's (the API tends to draw smaller); files in `work/iriska/parts/` stay as generated. Parts in `CORE_ONLY` (`eye`) are fitted to and clipped by the original's opaque core (alpha > `CORE_ALPHA`), because Kittington's eyes include a glow halo the API fills with fur.
- `klei.write_anim_file` round-trips Kittington's anim.bin byte for byte.
- `build` writes a new `build.bin` (`klei.write_build`, byte-identical round trip) named `iriska_build`, with Kittington's geometry except: `SYMBOL_SCALE` resizes parts around their anchor (anchor = the part's local origin, e.g. the tail base), and parts saved with a `local_rect` PNG text chunk (the bent tail) get one quad covering their whole atlas region at that rect instead of Kittington's tight triangles. Atlas regions never move; a bigger rect just means lower resolution.
- Re-quadded parts (anything saved with `local_rect`: tail, round head, `copy-frame` swaps) are packed into a separate `atlas-1.tex` (vertex `w` = atlas index), because Kittington's atlas packs parts by their outlines and the bounding rectangles of neighbours overlap.
- Free-shape parts (`FREE_SHAPE`, the round `head`): the API gets the part with extra room around it (`FREE_FILL`); the whole drawing is kept at the part's scale and saved with a `local_rect`, so it is re-quadded like the tail instead of being fitted to Kittington's outline.
- `api_edit` prints tokens and approximate cost per call (about $0.09 for a 1024px high-quality part with 4 photos).
- `FRAME_SCALE` / `FRAME_OFFSET` resize or move one symbol frame (on top of `SYMBOL_SCALE`); the side nose (`nose-1`, Kittington's drawing) is 0.8x and lower on the snout. The `variants` page renders Kittington's poses, not the `iriska` bank, so judge face edits with `preview`.
- `emote_hoba` (new anim in `iriska_emotes`): sitting front pose from `emote_lick` frame 0; the hind leg is replaced by the `leg_up` extra symbol, which unfolds from the hip to straight up, holds about 2 s, folds back (`HOBA_*` settings). The mod still has to add it to her random emotes.
- Tail look (no API): `tail.py` flattens the strip's ring bands (`DESTRIPE`), darkens the tip (`TIP_DARK`) and tapers it (`TAPER`); size via `SYMBOL_SCALE`.
- Tail: `tail.py` skeletonises each Kittington tail frame (scikit-image), orders the centreline from the anchor, and samples the strip by arc length and signed distance, so all 73 frames show the same tail.

## Sound
- DST plays only FMOD Ex events: `sound/iriska.fev` (event list, FEV4) + `sound/iriska.fsb` (audio, FSB5), registered in `modmain.lua` as `Asset("SOUNDPACKAGE", ...)` / `Asset("SOUND", ...)`. Events play as `iriska/iriska/<event>` (project/group/event).
- Recordings live in `sounds/*.mp3`. `iriska_art.py sound` converts them to 16-bit mono 44.1 kHz WAV, groups them into events by file name (`sound.EVENT_RULES`: annoyed/plead -> `meow_annoyed`, murr/purr -> `murr`, angry/attack/hiss -> `hiss`, everything else -> `meow`), fills `art/sound_template.fdp` and builds with FMOD Designer's `fmod_designercl.exe` under Wine. Each event's sound definition is `shuffle`: all its recordings play in random order before any repeats.
- FMOD Designer 4.44 ships only in the Windows depot of Steam's *Don't Starve Mod Tools* (app 245850): force Proton for it in Steam so the Windows files download (`mod_tools/FMOD_Designer`). Wine prefix: `art/work/wine`.
- Run: `nix-shell -p wineWow64Packages.stable ffmpeg --run "nix-shell shell.nix --run 'uv run python iriska_art.py sound'"` (shell.nix can't be combined with `-p`).
- Template: derived once from a real DST mod project (new GUIDs); events are 3D one-shots (`x_3d`, sound loopmode 1, min 3 / max 30 distance) in category `set_sfx/creature`, so the game's SFX volume applies.
- In `SGiriska.lua`: cute emote (also after every meal) and an occasional idle meow -> `meow`, hungry -> `meow_annoyed`, nuzzle and pet -> `murr`, combat loop -> `hiss`.

## Testing in game
1. DST ignores a symlinked mod folder. Make `<game>/mods/iriska-dev` a real folder whose entries link back: `for f in modinfo.lua modmain.lua modicon.tex modicon.xml scripts anim sound; do ln -s ~/dst/mod/$f "<game>/mods/iriska-dev/$f"; done`. A folder ending in `-dev` shows as "Iriska The Cat (dev)"; never enable it together with the Workshop copy. (new top-level files in `mod/` need a new link).
2. Start DST, Mods: enable Iriska, host a world.
3. Check `master_server_log.txt` / `client_log.txt` for Lua errors.
4. Console (backtick key, on the host): `c_findnext("iriska")` to locate her, `c_give("fishsticks")` to get food, `TheWorld:PushEvent("ms_nextphase")` to step dusk/night, `c_findnext("iriska").sg:GoToState("zoomies")` for zoomies.
5. Lua syntax: `nix-shell -p lua5_1 --run 'luac -p <file>'` (DST runs Lua 5.1); game Lua files use CRLF, convert copies with `sed -i 's/\r$//'`.

## Releases
- `version` in `mod/modinfo.lua` is the version; a release is the git tag `vX.Y.Z` matching it. `tools/release.sh X.Y.Z "notes"` sets the version, runs the checks, commits `chore: release vX.Y.Z` and tags.
- CI (`.github/workflows/ci.yml`): every push and PR runs `tools/check_lua.py` (Lua 5.1 syntax + every global must be in its allowlists, verified against the game's scripts / mod env) and `tools/check_speech.lua`; a `v*` tag also checks the tag against modinfo and attaches `iriska-the-cat-vX.Y.Z.zip` (folder `iriska/`) to a GitHub release whose notes are the annotated tag message above GitHub's generated changelog (a re-run updates an existing release); Actions, CI, Run workflow (on `main`, input `tag`) builds the release for an existing tag if the tag push did not trigger it.
- Workshop item: https://steamcommunity.com/sharedfiles/filedetails/?id=3848855967 (folder `workshop-3848855967` for subscribers).
- Steam Workshop uploads go through Klei's ModUploader (Steam: Don't Starve Mod Tools, under Proton; select the published mod, Update Data = `mods/iriska-dev`, patch notes, Publish). It writes `mod.manifest` (a per-file hash list every DST Workshop mod has) and refuses an unchanged version; `steamcmd workshop_build_item` can't produce the manifest. Preview image must be JPG: `workshop_preview.jpg`.

## Conventions
- Lua follows the game scripts' style (tabs/4 spaces as in the copied file, `local function`, `inst.components.x`).
- Python: `ruff check` and `ruff format` clean (config in `art/pyproject.toml`).
- Comments: none by default, at most one short line.
