"""Build Iriska's FMOD Designer project (.fdp) from sound_template.fdp and compile it to .fev/.fsb under Wine."""

import copy
import os
import shutil
import subprocess
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path

# file-name keyword -> event; recordings matching none go to "meow". Each event shuffles its recordings,
# so all of them play once in random order before any repeats.
EVENT_RULES = [
    (("annoyed", "plead"), "meow_annoyed"),
    (("murr", "purr"), "murr"),
    (("angry", "attack", "hiss"), "hiss"),
]
DEFAULT_EVENT = "meow"


def group_events(stems) -> dict[str, list[str]]:
    events = {DEFAULT_EVENT: [], **{event: [] for _, event in EVENT_RULES}}
    for stem in sorted(stems):
        event = next((ev for words, ev in EVENT_RULES if any(w in stem for w in words)), DEFAULT_EVENT)
        events[event].append(stem)
    return {ev: stems for ev, stems in events.items() if stems}


PROJECT = "iriska"
DESIGNER = (
    Path.home()
    / ".local/share/Steam/steamapps/common/Don't Starve Mod Tools/mod_tools/FMOD_Designer/fmod_designercl.exe"
)
WINEPREFIX = Path(__file__).resolve().parent / "work" / "wine"


def winpath(p: Path) -> str:
    return "Z:" + str(p.resolve()).replace("/", "\\")


def guid() -> str:
    return "{" + str(uuid.uuid4()) + "}"


def build_project(template: Path, wav_dir: Path, out: Path) -> dict[str, list[str]]:
    root = ET.parse(template).getroot()
    master = root.find("sounddeffolder")
    proto_sd = master.find("sounddef")
    group = root.find("eventgroup")
    proto_ev = group.find("event")
    bank = root.find("soundbank")
    proto_wave = bank.find("waveform")
    for el, parent in ((proto_sd, master), (proto_ev, group), (proto_wave, bank)):
        parent.remove(el)

    events = group_events(p.stem for p in wav_dir.glob("*.wav"))
    for name, stems in events.items():
        sd = copy.deepcopy(proto_sd)
        sd.find("name").text = f"/{name}"
        sd.find("guid").text = guid()
        wave_proto = sd.find("waveform")
        sd.remove(wave_proto)
        for stem in stems:
            w = copy.deepcopy(wave_proto)
            w.find("filename").text = f"{stem}.wav"
            w.find("soundbankname").text = PROJECT
            sd.append(w)
            bw = copy.deepcopy(proto_wave)
            bw.find("filename").text = f"{stem}.wav"
            bw.find("guid").text = guid()
            bank.append(bw)
        master.append(sd)

        ev = copy.deepcopy(proto_ev)
        ev.find("name").text = name
        ev.find("guid").text = guid()
        ev.find("layer/sound/name").text = f"/{name}"
        group.append(ev)

    root.find("_PC_audiosourcedirectory").text = winpath(wav_dir)
    ET.ElementTree(root).write(out, encoding="utf-8")
    return events


def compile_project(fdp: Path, out_dir: Path) -> None:
    out_dir.mkdir(parents=True, exist_ok=True)
    WINEPREFIX.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, WINEPREFIX=str(WINEPREFIX), WINEDEBUG="-all", WINEDLLOVERRIDES="mscoree,mshtml=")
    cmd = ["wine", str(DESIGNER), "-pc", "-b", winpath(out_dir), winpath(fdp)]
    subprocess.run(cmd, env=env, check=True, cwd=WINEPREFIX)
    shutil.rmtree(out_dir / ".fsbcache", ignore_errors=True)
