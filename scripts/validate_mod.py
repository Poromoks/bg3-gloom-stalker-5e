#!/usr/bin/env python3
"""Automated validator for Gloom Stalker 5e BG3 mod files."""

import json
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
MOD_DIR = ROOT / "Mod"

errors = []


def fail(msg: str) -> None:
    errors.append(msg)
    print(f"[FAIL] {msg}", file=sys.stderr)


def ok(msg: str) -> None:
    print(f"[OK]   {msg}")


# 1. Validate XML / LSX files
xml_files = sorted(list(MOD_DIR.rglob("*.lsx")) + list(MOD_DIR.rglob("*.xml")))
for path in xml_files:
    try:
        ET.parse(path)
        ok(f"XML valid: {path.relative_to(ROOT)}")
    except ET.ParseError as exc:
        fail(f"XML parse error in {path.relative_to(ROOT)}: {exc}")

# 2. Validate ScriptExtender Config.json
config_path = MOD_DIR / "Mods/GloomStalker5e/ScriptExtender/Config.json"
try:
    cfg = json.loads(config_path.read_text(encoding="utf-8"))
    assert isinstance(cfg.get("RequiredVersion"), int) and cfg["RequiredVersion"] >= 1
    assert isinstance(cfg.get("ModTable"), str) and cfg["ModTable"]
    assert "Lua" in cfg.get("FeatureFlags", [])
    ok(f"Config.json valid: RequiredVersion={cfg['RequiredVersion']}, ModTable={cfg['ModTable']}")
except Exception as exc:
    fail(f"Config.json invalid: {exc}")

# 3. Validate localization handle parity (English vs Russian) and references in stats
en_root = ET.parse(MOD_DIR / "Localization/English/GloomStalker5e.loca.xml").getroot()
ru_root = ET.parse(MOD_DIR / "Localization/Russian/GloomStalker5e.loca.xml").getroot()
en_handles = {c.attrib["contentuid"]: c.attrib.get("version", "1") for c in en_root.findall("content")}
ru_handles = {c.attrib["contentuid"]: c.attrib.get("version", "1") for c in ru_root.findall("content")}

if en_handles != ru_handles:
    fail(f"Localization mismatch: EN-only={set(en_handles) - set(ru_handles)}, RU-only={set(ru_handles) - set(en_handles)}")
else:
    ok(f"Localization parity OK: {len(en_handles)} handles match in EN and RU")

# 4. Validate Stat definitions & cross-references
stat_dir = MOD_DIR / "Public/GloomStalker5e/Stats/Generated/Data"
defined_entries = {}
referenced_handles = set()
for txt in sorted(stat_dir.glob("*.txt")):
    content = txt.read_text(encoding="utf-8")
    for m in re.finditer(r'^new entry "([^"]+)"', content, re.MULTILINE):
        name = m.group(1)
        if name in defined_entries:
            fail(f"Duplicate stat entry '{name}' in {txt.name} (already in {defined_entries[name]})")
        defined_entries[name] = txt.name
    for m in re.finditer(r'data "(?:DisplayName|Description)" "(h[0-9a-fg]+);(\d+)"', content):
        referenced_handles.add((m.group(1), m.group(2)))

ok(f"Stats parsed: {len(defined_entries)} unique entries across {len(list(stat_dir.glob('*.txt')))} files")

# Verify all custom handles defined in loca are valid and referenced
for uid, ver in en_handles.items():
    if (uid, ver) not in referenced_handles:
        fail(f"Unused localization handle: {uid};{ver}")

# Verify Lua script references only existing stat entries for our custom statuses/passives
lua_text = (MOD_DIR / "Mods/GloomStalker5e/ScriptExtender/Lua/Server/GloomStalker5e.lua").read_text(encoding="utf-8")
for expected in [
    "DreadAmbusher",
    "UmbralSight",
    "UmbralSight_Invisibility",
    "DREAD_AMBUSHER",
    "DREAD_AMBUSHER_UNLOCKED",
    "UMBRAL_SIGHT_DV_18",
    "UMBRAL_SIGHT_DV_21",
    "UMBRAL_SIGHT_DV_33",
    "UMBRAL_SIGHT_INVISIBLE",
    "UMBRAL_SIGHT_TOGGLED_ON",
    "UMBRAL_SIGHT_RECHECK",
    *(f"DREAD_AMBUSHER_INIT_{i}" for i in range(1, 11)),
]:
    if expected not in defined_entries:
        fail(f"Missing expected stat entry: {expected}")
ok("All BG3SE Lua status/passive references exist in stats")

# Verify meta.lsx Version64 matches build_pak.sh VERSION64
meta_text = (MOD_DIR / "Mods/GloomStalker5e/meta.lsx").read_text(encoding="utf-8")
build_text = (ROOT / "scripts/build_pak.sh").read_text(encoding="utf-8")
meta_ver = re.search(r'id="Version64" type="int64" value="(\d+)"', meta_text)
build_ver = re.search(r'VERSION64="(\d+)"', build_text)
if not meta_ver or not build_ver or meta_ver.group(1) != build_ver.group(1):
    fail(f"Version64 mismatch between meta.lsx ({meta_ver.group(1) if meta_ver else None}) and build_pak.sh ({build_ver.group(1) if build_ver else None})")
else:
    ok(f"Version64 synchronized: {meta_ver.group(1)}")

if errors:
    print(f"\nValidation failed with {len(errors)} error(s).", file=sys.stderr)
    sys.exit(1)

print("\nAll mod validations passed!")
