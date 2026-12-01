"""Check the mod's Lua: syntax (Lua 5.1, as DST runs it) and globals.

A misspelled or misplaced local becomes a global lookup, which DST's strict mode turns into a crash at
runtime. Every global the mod reads or writes must be listed below; add a name only after finding it in
the game's scripts (data/databundles/scripts.zip) or the mod environment (scripts/mods.lua, modutil.lua).
"""

import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MOD = ROOT / "mod"

# game globals used by mod/scripts/**
GAME_GLOBALS = {
    "ACTIONS", "ActionNode", "AllPlayers", "Asset", "BT", "Brain", "BufferedAction", "Class", "CommonHandlers",
    "CommonStates", "CreateEntity", "DEGREES", "DefaultSleepTest", "DefaultWakeTest", "DoAction", "EventHandler",
    "FACING_DOWNLEFT", "FACING_LEFT", "FACING_RIGHT", "FACING_UPRIGHT", "FOODGROUP", "FRAMES", "FaceEntity",
    "FailIfRunningDecorator", "FindEntity", "FindWalkableOffset", "Follow", "GetRandomMinMax",
    "GetRandomWithVariance", "GetTime", "Leash", "LuckFormulas", "MakeCharacterPhysics", "PI", "Prefab",
    "PriorityNode", "RunAway", "SGCritterEvents", "SGCritterStates", "SequenceNode", "SpawnPrefab",
    "StandStill", "StandardSleepChecks", "StandardWakeChecks", "State", "StateGraph", "TUNING", "TWOPI",
    "TheSim", "TheWorld", "TimeEvent", "TryLuckRoll", "Vector3", "WaitNode", "Wander", "WhileNode", "distsq",
    "ipairs", "math", "pairs", "require", "table",
}  # fmt: skip
# mod environment of modmain.lua (scripts/mods.lua CreateEnvironment + modutil.lua)
MODENV_GLOBALS = {"AddComponentAction", "AddPrefabPostInit", "Asset", "GLOBAL", "pairs", "require", "table"}
MODMAIN_SETS = {"Assets", "PrefabFiles"}
# modinfo environment (modindex.lua InitializeModInfo)
MODINFO_GETS = {"folder_name"}
MODINFO_SETS = {
    "all_clients_require_mod", "api_version", "author", "client_only_mod", "description", "dst_compatible",
    "icon", "icon_atlas", "name", "server_filter_tags", "version",
}  # fmt: skip

GLOBAL_OP = re.compile(r"\b(GETGLOBAL|SETGLOBAL)\b.*;\s*(\w+)\s*$")


def luac() -> str:
    for name in (os.environ.get("LUAC"), "luac5.1", "luac"):
        if name and shutil.which(name):
            return name
    sys.exit("luac (Lua 5.1) not found; set LUAC")


def rules(path: Path) -> tuple[set[str], set[str]]:
    rel = path.relative_to(MOD).as_posix()
    if rel == "modinfo.lua":
        return MODINFO_GETS | MODINFO_SETS, MODINFO_SETS
    if rel == "modmain.lua":
        return MODENV_GLOBALS, MODMAIN_SETS
    return GAME_GLOBALS, set()


def check(path: Path, compiler: str) -> list[str]:
    rel = path.relative_to(ROOT).as_posix()
    res = subprocess.run([compiler, "-p", str(path)], capture_output=True, text=True)
    if res.returncode:
        return [f"{rel}: {res.stderr.strip()}"]
    listing = subprocess.run([compiler, "-l", "-p", str(path)], capture_output=True, text=True, check=True).stdout
    gets, sets = rules(path)
    errors = []
    for line in listing.splitlines():
        m = GLOBAL_OP.search(line)
        if not m:
            continue
        op, name = m.groups()
        allowed = gets if op == "GETGLOBAL" else sets
        if name not in allowed:
            what = "reads" if op == "GETGLOBAL" else "writes"
            errors.append(f"{rel}: {what} global '{name}' (undefined local, or add it to tools/check_lua.py)")
    return sorted(set(errors))


def modinfo_version() -> str:
    m = re.search(r'^version\s*=\s*"([^"]+)"', (MOD / "modinfo.lua").read_text(), re.M)
    if not m:
        sys.exit("mod/modinfo.lua has no version")
    return m.group(1)


def main() -> None:
    if len(sys.argv) == 3 and sys.argv[1] == "--tag":
        tag, version = sys.argv[2], modinfo_version()
        if tag != f"v{version}":
            sys.exit(f"tag {tag} does not match mod/modinfo.lua version {version}")
        print(f"tag {tag} matches modinfo version")
        return
    if len(sys.argv) == 2 and sys.argv[1] == "--version":
        print(modinfo_version())
        return
    compiler = luac()
    errors = [e for f in sorted(MOD.rglob("*.lua")) for e in check(f, compiler)]
    for e in errors:
        print(e)
    if errors:
        sys.exit(1)
    print(f"Lua OK ({len(list(MOD.rglob('*.lua')))} files)")


if __name__ == "__main__":
    main()
