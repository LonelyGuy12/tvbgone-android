#!/usr/bin/env python3
"""Compile a cloned Flipper-IRDB repository (`./raw_irdb/`) into split Android-ready JSON assets.

Outputs:
  assets/ir_db/index.json                     Lightweight category manifest
  assets/ir_db/power_sweeps/<category>.json   Deduplicated power/off codes per category
  assets/ir_db/categories/<category>.json     Full brand -> model -> command maps
                                              with a per-category deduplicated pattern pool

Uses Python stdlib only. Run from repository root:
    python3 tool/compile_irdb.py
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

STANDARD_CARRIERS = (30000, 33000, 36000, 37000, 38000, 40000, 56000)
MAX_TOTAL_DURATION_US = 1_500_000
MAX_TRAILING_SPACE_US = 60_000
DEFAULT_TRAILING_SPACE_US = 40_000

# (category_id, display_name, icon_key, source_folders)
CATEGORY_DEFS: list[tuple[str, str, str, tuple[str, ...]]] = [
    ("tvs", "TVs", "tv", ("TVs", "Universal_TV_Remotes")),
    ("acs", "ACs", "ac_unit", ("ACs",)),
    ("projectors", "Projectors", "videocam", ("Projectors",)),
    (
        "audio",
        "Audio & Soundbars",
        "speaker",
        (
            "SoundBars",
            "Audio_and_Video_Receivers",
            "Speakers",
            "CD_Players",
            "Head_Units",
            "MiniDisc",
        ),
    ),
    ("fans", "Fans", "wind_power", ("Fans",)),
    ("led_lighting", "LED Strips", "lightbulb", ("LED_Lighting",)),
    (
        "cable_boxes",
        "Set-Top Boxes",
        "router",
        ("Cable_Boxes", "DVB-T", "TV_Tuner", "Converters", "Streaming_Devices"),
    ),
    (
        "dvd_bluray",
        "DVD & Blu-Ray",
        "album",
        ("Blu-Ray", "DVD_Players", "VCR", "Laserdisc"),
    ),
    ("cameras", "Cameras", "photo_camera", ("Cameras", "CCTV")),
    (
        "heaters_air",
        "Heaters & Air",
        "air",
        ("Heaters", "Air_Purifiers", "Humidifiers", "Fireplaces", "Dust_Collectors"),
    ),
    (
        "displays",
        "Displays & Monitors",
        "monitor",
        ("Monitors", "Touchscreen_Displays", "Digital_Signs", "Whiteboards", "Picture_Frames"),
    ),
    (
        "other",
        "Other Devices",
        "devices_other",
        (
            "Toys",
            "Vacuum_Cleaners",
            "Car_Multimedia",
            "Multimedia",
            "Consoles",
            "Videoconferencing",
            "Bidet",
            "Clocks",
            "Computers",
            "Handicap_Ceiling_Lifts",
            "KVM",
            "KVMs",
            "SuperSonic",
            "Window_cleaners",
            "Miscellaneous",
        ),
    ),
]

FOLDER_TO_CATEGORY: dict[str, str] = {
    folder: cat_id
    for cat_id, _name, _icon, folders in CATEGORY_DEFS
    for folder in folders
}

# Prioritized brands per category so sweeps hit popular devices first.
PRIORITY_BRANDS: dict[str, list[str]] = {
    "tvs": [
        "Samsung", "LG", "Sony", "Xiaomi", "TCL", "Hisense", "Panasonic",
        "Philips", "Toshiba", "Sharp", "Vizio", "Haier", "Thomson", "Hitachi",
        "JVC", "Sanyo", "RCA", "Roku", "Grundig", "Blaupunkt", "Akai", "Daewoo",
        "Insignia", "Westinghouse", "Zenith", "Magnavox", "Bush", "Pioneer",
    ],
    "acs": [
        "LG", "Samsung", "Daikin", "Voltas", "Hitachi", "Panasonic", "Mitsubishi",
        "Carrier", "BlueStar", "Toshiba", "Haier", "Hisense", "Sharp", "Midea",
        "Gree", "Fujitsu", "Whirlpool", "TCL", "Frigidaire", "Electrolux",
    ],
    "projectors": [
        "Epson", "BenQ", "Optoma", "Sony", "Panasonic", "Acer", "LG", "ViewSonic",
        "NEC", "Hitachi", "Sharp", "Mitsubishi", "Casio", "InFocus", "Christie",
        "JVC", "XGIMI", "Anker", "Xiaomi",
    ],
    "audio": [
        "Samsung", "LG", "Sony", "Bose", "JBL", "Yamaha", "Denon", "Onkyo",
        "Pioneer", "Philips", "Vizio", "Polk", "Klipsch", "Sennheiser", "Harman",
        "Marantz", "Panasonic", "TCL", "Hisense", "Sonos", "Roku",
    ],
    "fans": [
        "Atomberg", "Havells", "Crompton", "Orient", "Usha", "Dyson", "Lasko",
        "Honeywell", "Hunter", "Vornado", "Bionaire", "Rowenta", "Pelonis",
    ],
    "cable_boxes": [
        "Tata", "Airtel", "Jio", "Dish", "Sky", "Comcast", "Xfinity", "ARRIS",
        "Roku", "Apple", "Amazon", "Humax", "DirectTV", "DirecTV", "Cisco",
        "Motorola", "Philips", "Technicolor",
    ],
    "dvd_bluray": [
        "Sony", "Samsung", "LG", "Panasonic", "Philips", "Pioneer", "Toshiba",
        "Sharp", "JVC", "Denon", "Yamaha", "Onkyo", "Hitachi", "Magnavox",
    ],
    "cameras": [
        "Canon", "Nikon", "Sony", "Fujifilm", "Panasonic", "Olympus", "Pentax",
        "Kodak", "Samsung", "GoPro", "Leica",
    ],
}

# Pre-compile regexes
_HEX_BYTE_RE = re.compile(r"^[0-9A-Fa-f]{2}$")
_POWER_NAME_RE = re.compile(r"(power|pwr|standby|on/off|off/on)", re.I)
_POWER_ON_ONLY_RE = re.compile(r"(?:power|pwr)[_\s-]*on(?![a-z])", re.I)


# ---------------------------------------------------------------------------
# Protocol encoders (bit-for-bit aligned with Flipper Zero firmware)
# ---------------------------------------------------------------------------


def _le_int(hex_bytes: list[int], count: int = 4) -> int:
    val = 0
    for i in range(min(count, len(hex_bytes))):
        val |= (hex_bytes[i] & 0xFF) << (8 * i)
    return val


def _encode_pdwm_lsb(
    value: int,
    num_bits: int,
    header: tuple[int, int],
    mark: int,
    zero_space: int,
    one_space: int,
    trail_space: int = DEFAULT_TRAILING_SPACE_US,
) -> list[int]:
    pulses = [header[0], header[1]]
    for bit_idx in range(num_bits):
        bit = (value >> bit_idx) & 1
        pulses.append(mark)
        pulses.append(one_space if bit else zero_space)
    pulses.append(mark)
    pulses.append(trail_space)
    return pulses


def encode_sirc(command: int, address: int, total_bits: int, repeats: int = 2) -> list[int]:
    cmd_bits = 7
    addr_bits = total_bits - cmd_bits
    bits = [(command >> i) & 1 for i in range(cmd_bits)]
    bits += [(address >> i) & 1 for i in range(addr_bits)]

    single = [2400, 600]
    for b in bits:
        single.append(1200 if b else 600)
        single.append(600)

    frame_dur = sum(single[:-1])
    gap = max(12000, 45000 - frame_dur)

    out: list[int] = []
    for r in range(repeats):
        out.extend(single[:-1])
        out.append(gap if r < repeats - 1 else 20000)
    return out


def _coalesce_half_bits(levels: list[bool], unit_us: int) -> list[int]:
    idx = 0
    while idx < len(levels) and not levels[idx]:
        idx += 1
    trimmed = levels[idx:]
    if not trimmed or not trimmed[0]:
        return []
    pulses: list[int] = []
    cur = trimmed[0]
    count = 1
    for state in trimmed[1:]:
        if state == cur:
            count += 1
        else:
            pulses.append(count * unit_us)
            cur = state
            count = 1
    pulses.append(count * unit_us)
    return pulses


def encode_rc5(address: int, command: int, extended_bit: int = 1, toggle: int = 0) -> list[int]:
    bits = [1, extended_bit & 1, toggle & 1]
    bits.extend((address >> i) & 1 for i in range(4, -1, -1))
    bits.extend((command >> i) & 1 for i in range(5, -1, -1))
    half_bits: list[bool] = []
    for b in bits:
        half_bits.extend([False, True] if b == 1 else [True, False])
    pulses = _coalesce_half_bits(half_bits, 889)
    if len(pulses) % 2 == 1:
        pulses.append(DEFAULT_TRAILING_SPACE_US)
    else:
        pulses[-1] += DEFAULT_TRAILING_SPACE_US
    return pulses


def encode_rc6(address: int, command: int, toggle: int = 0) -> list[int]:
    half_bits: list[bool] = [True] * 6 + [False] * 2
    for b in (1, 0, 0, 0):
        half_bits.extend([True, False] if b == 1 else [False, True])
    if toggle & 1:
        half_bits.extend([True, True, False, False])
    else:
        half_bits.extend([False, False, True, True])
    data_bits = [(address >> i) & 1 for i in range(7, -1, -1)]
    data_bits += [(command >> i) & 1 for i in range(7, -1, -1)]
    for b in data_bits:
        half_bits.extend([True, False] if b == 1 else [False, True])
    pulses = _coalesce_half_bits(half_bits, 444)
    if len(pulses) % 2 == 1:
        pulses.append(DEFAULT_TRAILING_SPACE_US)
    else:
        pulses[-1] += DEFAULT_TRAILING_SPACE_US
    return pulses


def encode_rca(address_4bit: int, command_8bit: int) -> list[int]:
    addr = address_4bit & 0xF
    cmd = command_8bit & 0xFF
    bits = (
        [(addr >> i) & 1 for i in range(3, -1, -1)]
        + [(cmd >> i) & 1 for i in range(7, -1, -1)]
        + [((addr ^ 0xF) >> i) & 1 for i in range(3, -1, -1)]
        + [((cmd ^ 0xFF) >> i) & 1 for i in range(7, -1, -1)]
    )
    pulses = [4000, 4000]
    for b in bits:
        pulses.append(500)
        pulses.append(2000 if b else 1000)
    pulses.append(500)
    pulses.append(DEFAULT_TRAILING_SPACE_US)
    return pulses


def encode_kaseikyo(address_u32: int, command_u16: int) -> list[int]:
    """Exact bit-packing from Flipper Zero's `infrared_encoder_kaseikyo_reset`."""
    id_bits = (address_u32 >> 24) & 0x03
    vendor_id = (address_u32 >> 8) & 0xFFFF
    genre1 = (address_u32 >> 4) & 0x0F
    genre2 = address_u32 & 0x0F

    d0 = vendor_id & 0xFF
    d1 = (vendor_id >> 8) & 0xFF
    vp = d0 ^ d1
    vp = (vp & 0x0F) ^ (vp >> 4)
    d2 = (vp & 0x0F) | (genre1 << 4)
    d3 = (genre2 & 0x0F) | ((command_u16 & 0x0F) << 4)
    d4 = (id_bits << 6) | ((command_u16 >> 4) & 0x3F)
    d5 = d2 ^ d3 ^ d4

    packed = d0 | (d1 << 8) | (d2 << 16) | (d3 << 24) | (d4 << 32) | (d5 << 40)
    return _encode_pdwm_lsb(packed, 48, (3456, 1728), 432, 432, 1296)


def encode_parsed(protocol: str, addr_bytes: list[int], cmd_bytes: list[int]) -> tuple[int, list[int]] | None:
    if not addr_bytes or not cmd_bytes:
        return None
    addr = _le_int(addr_bytes, 4)
    cmd = _le_int(cmd_bytes, 4)

    if protocol == "NEC":
        a = addr & 0xFF
        c = cmd & 0xFF
        val = a | (((~a) & 0xFF) << 8) | (c << 16) | (((~c) & 0xFF) << 24)
        return (38000, _encode_pdwm_lsb(val, 32, (9000, 4500), 562, 562, 1687))
    if protocol == "NECext":
        val = (addr & 0xFFFF) | ((cmd & 0xFFFF) << 16)
        return (38000, _encode_pdwm_lsb(val, 32, (9000, 4500), 562, 562, 1687))
    if protocol == "NEC42":
        a = addr & 0x1FFF
        c = cmd & 0xFF
        val = a | (((~a) & 0x1FFF) << 13) | (c << 26) | (((~c) & 0xFF) << 34)
        return (38000, _encode_pdwm_lsb(val, 42, (9000, 4500), 562, 562, 1687))
    if protocol == "NEC42ext":
        val = (addr & 0x3FFFFFF) | ((cmd & 0xFFFF) << 26)
        return (38000, _encode_pdwm_lsb(val, 42, (9000, 4500), 562, 562, 1687))
    if protocol == "Samsung32":
        a = addr & 0xFF
        sub = addr_bytes[1] if len(addr_bytes) >= 2 and addr_bytes[1] != 0 else a
        c = cmd & 0xFF
        val = a | ((sub & 0xFF) << 8) | (c << 16) | (((~c) & 0xFF) << 24)
        return (38000, _encode_pdwm_lsb(val, 32, (4500, 4500), 560, 560, 1690))
    if protocol == "SIRC":
        return (40000, encode_sirc(cmd & 0x7F, addr & 0x1F, total_bits=12, repeats=2))
    if protocol == "SIRC15":
        return (40000, encode_sirc(cmd & 0x7F, addr & 0xFF, total_bits=15, repeats=2))
    if protocol == "SIRC20":
        return (40000, encode_sirc(cmd & 0x7F, addr & 0x1FFF, total_bits=20, repeats=2))
    if protocol == "RC5":
        return (36000, encode_rc5(addr & 0x1F, cmd & 0x3F, extended_bit=1))
    if protocol == "RC5X":
        return (36000, encode_rc5(addr & 0x1F, cmd & 0x3F, extended_bit=0))
    if protocol == "RC6":
        return (36000, encode_rc6(addr & 0xFF, cmd & 0xFF))
    if protocol == "Kaseikyo":
        return (38000, encode_kaseikyo(addr, cmd & 0x3FF))
    if protocol == "RCA":
        return (56000, encode_rca(addr & 0x0F, cmd & 0xFF))
    if protocol == "Pioneer":
        a = addr & 0xFF
        c = cmd & 0xFF
        val = a | (((~a) & 0xFF) << 8) | (c << 16) | (((~c) & 0xFF) << 24)
        return (40000, _encode_pdwm_lsb(val, 32, (8500, 4225), 500, 500, 1500, trail_space=26000))
    return None


# ---------------------------------------------------------------------------
# Normalization, parsing, and naming helpers
# ---------------------------------------------------------------------------


def normalize_carrier_hz(freq_hz: int) -> int:
    best = min(STANDARD_CARRIERS, key=lambda c: abs(c - freq_hz))
    return best if abs(best - freq_hz) <= 1500 else freq_hz


def sanitize_pattern(raw_pulses: list[int]) -> list[int] | None:
    if not raw_pulses:
        return None
    cleaned: list[int] = []
    for idx, value in enumerate(raw_pulses):
        v = int(value)
        is_mark = (idx % 2) == 0
        if v <= 0:
            if not cleaned:
                continue
            if is_mark:
                continue
            cleaned.append(0)
            continue
        if cleaned and cleaned[-1] == 0:
            cleaned.pop()
            if cleaned:
                cleaned[-1] += v
            else:
                cleaned.append(v)
        else:
            cleaned.append(v)

    if cleaned and cleaned[-1] == 0:
        cleaned.pop()
    if not cleaned:
        return None

    if len(cleaned) % 2 == 1:
        cleaned.append(DEFAULT_TRAILING_SPACE_US)
    elif cleaned[-1] > MAX_TRAILING_SPACE_US:
        cleaned[-1] = DEFAULT_TRAILING_SPACE_US

    if len(cleaned) < 4 or any(v <= 0 for v in cleaned):
        return None
    if sum(cleaned) > MAX_TOTAL_DURATION_US:
        return None
    return cleaned


def pattern_signature(freq_hz: int, pattern: list[int]) -> tuple[int, tuple[int, ...]]:
    body = pattern[:-1] if len(pattern) >= 2 else pattern
    return (freq_hz, tuple(max(1, round(v / 50)) for v in body))


def prettify_label(raw: str) -> str:
    text = raw.replace("_", " ").strip()
    text = re.sub(r"\s+", " ", text)
    return text or "Unnamed"


def extract_brand_and_model(ir_path: Path, folder_root: Path) -> tuple[str, str]:
    rel = ir_path.relative_to(folder_root)
    if len(rel.parts) >= 2:
        brand = prettify_label(rel.parts[0])
        model_parts = [prettify_label(p) for p in rel.parts[1:-1]]
        model_parts.append(prettify_label(ir_path.stem))
        model = " · ".join(model_parts)
    else:
        stem = prettify_label(ir_path.stem)
        brand = "Universal" if folder_root.name == "Universal_TV_Remotes" else "Generic"
        model = stem
    return brand, model


def _parse_hex_bytes(field: str) -> list[int]:
    return [int(tok, 16) for tok in field.strip().split() if _HEX_BYTE_RE.fullmatch(tok)]


def is_power_command(name: str, category_id: str) -> bool:
    if _POWER_NAME_RE.search(name):
        # Skip discrete Power On only buttons in power-off sweeps.
        if _POWER_ON_ONLY_RE.search(name) and "off" not in name.lower():
            return False
        return True
    lower = name.lower().strip()
    if lower in ("off", "turn off", "power off", "sleep", "shut down", "shutdown"):
        return True
    if category_id == "tvs" and lower in ("open",):
        return True
    return False


def parse_ir_file(
    ir_path: Path, stats: Counter[str]
) -> list[dict[str, Any]]:
    try:
        text = ir_path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        stats["read_errors"] += 1
        return []

    commands: list[dict[str, Any]] = []
    block: dict[str, str] = {}

    def flush() -> None:
        if not block:
            return
        name = prettify_label(block.get("name", ""))
        kind = block.get("type", "").strip().lower()
        freq: int | None = None
        proto_label = ""
        pat: list[int] | None = None

        if kind == "parsed":
            proto = block.get("protocol", "").strip()
            addr = _parse_hex_bytes(block.get("address", ""))
            cmd = _parse_hex_bytes(block.get("command", ""))
            enc = encode_parsed(proto, addr, cmd)
            if enc is None:
                stats["unsupported_parsed"] += 1
                block.clear()
                return
            freq, raw_pat = enc
            pat = sanitize_pattern(raw_pat)
            proto_label = proto
        elif kind == "raw":
            try:
                raw_freq = int(block.get("frequency", "38000"))
                raw_data = [int(x) for x in block.get("data", "").split()]
            except ValueError:
                stats["invalid_raw"] += 1
                block.clear()
                return
            if raw_freq <= 0 or not raw_data:
                stats["invalid_raw"] += 1
                block.clear()
                return
            # Trim long repeated raw captures (>220 ints) at the first large frame gap.
            if len(raw_data) > 220:
                cut = len(raw_data)
                for i in range(21, len(raw_data), 2):
                    if raw_data[i] > 12000:
                        cut = i + 1
                        break
                raw_data = raw_data[:cut]
            freq = normalize_carrier_hz(raw_freq)
            pat = sanitize_pattern(raw_data)
            proto_label = "RAW"
        else:
            block.clear()
            return

        if pat is None or freq is None or freq <= 0:
            stats["dropped_invalid_pattern"] += 1
            block.clear()
            return

        stats["compiled_commands"] += 1
        commands.append(
            {
                "name": name,
                "protocol": proto_label,
                "frequencyHz": freq,
                "pattern": pat,
            }
        )
        block.clear()

    for line in text.splitlines():
        s = line.strip()
        if not s:
            continue
        if s.startswith("#"):
            if block:
                flush()
            continue
        if ":" not in s:
            continue
        key, val = s.split(":", 1)
        k = key.strip().lower()
        if k == "name" and block:
            flush()
        block[k] = val.strip()
    flush()
    return commands


def brand_sort_key(category_id: str, brand: str) -> tuple[int, str]:
    priorities = PRIORITY_BRANDS.get(category_id, [])
    bl = brand.lower()
    for idx, p in enumerate(priorities):
        if bl == p.lower() or p.lower() in bl:
            return (idx, bl)
    return (len(priorities), bl)


# ---------------------------------------------------------------------------
# Compiler pipeline
# ---------------------------------------------------------------------------


def compile_irdb(
    raw_root: Path,
    out_root: Path,
    include_converted: bool = False,
) -> None:
    if not raw_root.is_dir():
        raise FileNotFoundError(f"raw_irdb directory not found: {raw_root}")

    if out_root.exists():
        shutil.rmtree(out_root)
    categories_dir = out_root / "categories"
    sweeps_dir = out_root / "power_sweeps"
    categories_dir.mkdir(parents=True, exist_ok=True)
    sweeps_dir.mkdir(parents=True, exist_ok=True)

    # Group discovered .ir files by target category
    cat_files: dict[str, list[tuple[Path, Path]]] = defaultdict(list)
    for folder in sorted(raw_root.iterdir()):
        if not folder.is_dir() or folder.name.startswith("."):
            continue
        if folder.name == "_Converted_" and not include_converted:
            continue
        cat_id = FOLDER_TO_CATEGORY.get(folder.name, "other")
        for ir_file in sorted(folder.rglob("*.ir")):
            if ir_file.is_file():
                cat_files[cat_id].append((ir_file, folder))

    stats: Counter[str] = Counter()
    index_categories: list[dict[str, Any]] = []
    total_bytes = 0

    for cat_id, cat_name, icon_key, _folders in CATEGORY_DEFS:
        files = cat_files.get(cat_id, [])
        if not files:
            continue

        pattern_pool: list[list[int]] = []
        pattern_sig_to_id: dict[tuple[int, tuple[int, ...]], int] = {}

        # brand -> list of {"name": model, "commands": [...]}
        brands_map: dict[str, list[dict[str, Any]]] = defaultdict(list)
        power_candidates: list[dict[str, Any]] = []
        cat_cmd_count = 0
        cat_device_count = 0

        for ir_file, folder_root in files:
            parsed_cmds = parse_ir_file(ir_file, stats)
            if not parsed_cmds:
                continue

            brand, model = extract_brand_and_model(ir_file, folder_root)
            seen_model_sigs: set[tuple[str, tuple[int, tuple[int, ...]]]] = set()
            model_cmds: list[dict[str, Any]] = []

            for cmd in parsed_cmds:
                sig = pattern_signature(cmd["frequencyHz"], cmd["pattern"])
                # Deduplicate identical button+pulse inside a single model.
                model_key = (cmd["name"].lower(), sig)
                if model_key in seen_model_sigs:
                    stats["deduped_model_cmds"] += 1
                    continue
                seen_model_sigs.add(model_key)

                pid = pattern_sig_to_id.get(sig)
                if pid is None:
                    pid = len(pattern_pool)
                    pattern_sig_to_id[sig] = pid
                    pattern_pool.append(cmd["pattern"])

                model_cmds.append(
                    {
                        "name": cmd["name"],
                        "protocol": cmd["protocol"],
                        "frequencyHz": cmd["frequencyHz"],
                        "patternId": pid,
                    }
                )
                cat_cmd_count += 1

                if is_power_command(cmd["name"], cat_id):
                    power_candidates.append(
                        {
                            "brand": brand,
                            "model": model,
                            "name": cmd["name"],
                            "protocol": cmd["protocol"],
                            "frequencyHz": cmd["frequencyHz"],
                            "sig": sig,
                            "pattern": cmd["pattern"],
                        }
                    )

            if model_cmds:
                brands_map[brand].append({"name": model, "commands": model_cmds})
                cat_device_count += 1

        if cat_device_count == 0:
            continue

        # Sort brands alphabetically in category view, models alphabetically.
        sorted_brand_names = sorted(brands_map.keys(), key=lambda b: b.lower())
        brands_payload = [
            {
                "name": brand,
                "models": sorted(brands_map[brand], key=lambda m: m["name"].lower()),
            }
            for brand in sorted_brand_names
        ]

        # Build deduplicated power sweep prioritizing popular brands first
        # (1 primary power code per distinct priority brand first, then the rest).
        power_candidates.sort(
            key=lambda e: (
                brand_sort_key(cat_id, e["brand"]),
                0 if "off" in e["name"].lower() and "on" not in e["name"].lower() else 1,
                0 if e["name"].lower() == "power" else 1,
                e["model"].lower(),
            )
        )
        seen_power_sigs: set[tuple[int, tuple[int, ...]]] = set()
        deduped_power: list[dict[str, Any]] = []
        for cand in power_candidates:
            if cand["sig"] in seen_power_sigs:
                stats["deduped_power_codes"] += 1
                continue
            seen_power_sigs.add(cand["sig"])
            deduped_power.append(
                {
                    "brand": cand["brand"],
                    "model": cand["model"],
                    "name": cand["name"],
                    "protocol": cand["protocol"],
                    "frequencyHz": cand["frequencyHz"],
                    "pattern": cand["pattern"],
                }
            )

        # Round-robin first unique code per brand so sweeps cover maximum brands early.
        primaries: list[dict[str, Any]] = []
        rest: list[dict[str, Any]] = []
        seen_primary_brands: set[str] = set()
        for entry in deduped_power:
            bl = entry["brand"].lower()
            if bl not in seen_primary_brands:
                seen_primary_brands.add(bl)
                primaries.append(entry)
            else:
                rest.append(entry)
        ordered_power = primaries + rest

        # Write split category file & power sweep file
        cat_file = categories_dir / f"{cat_id}.json"
        sweep_file = sweeps_dir / f"{cat_id}.json"

        cat_payload = {
            "category": cat_id,
            "name": cat_name,
            "patterns": pattern_pool,
            "brands": brands_payload,
        }
        cat_bytes = json.dumps(cat_payload, separators=(",", ":")).encode("utf-8")
        cat_file.write_bytes(cat_bytes)

        sweep_bytes = json.dumps(ordered_power, separators=(",", ":")).encode("utf-8")
        sweep_file.write_bytes(sweep_bytes)

        total_bytes += len(cat_bytes) + len(sweep_bytes)

        index_categories.append(
            {
                "id": cat_id,
                "name": cat_name,
                "icon": icon_key,
                "deviceCount": cat_device_count,
                "brandCount": len(sorted_brand_names),
                "commandCount": cat_cmd_count,
                "uniquePatterns": len(pattern_pool),
                "powerSweepCount": len(ordered_power),
                "brands": sorted_brand_names,
            }
        )

        print(
            f"[ok] {cat_id:13s} | {cat_device_count:4d} remotes | "
            f"{len(sorted_brand_names):3d} brands | {cat_cmd_count:5d} cmds | "
            f"{len(pattern_pool):5d} uniq pats | {len(ordered_power):3d} power sweep | "
            f"cat={len(cat_bytes)/1024:6.1f} KiB, sweep={len(sweep_bytes)/1024:5.1f} KiB"
        )

    index_payload = {
        "version": 1,
        "categories": index_categories,
    }
    index_bytes = json.dumps(index_payload, separators=(",", ":")).encode("utf-8")
    (out_root / "index.json").write_bytes(index_bytes)
    total_bytes += len(index_bytes)

    print(
        f"\n[done] Compiled {len(index_categories)} categories -> {out_root} "
        f"(total {total_bytes / (1024 * 1024):.2f} MiB, index {len(index_bytes) / 1024:.1f} KiB)"
    )
    print(f"[stats] {dict(stats)}")


def main() -> int:
    parser = argparse.ArgumentParser(description="Compile raw_irdb into assets/ir_db/")
    parser.add_argument(
        "--raw-dir",
        type=Path,
        default=Path("raw_irdb"),
        help="Path to cloned Flipper-IRDB repository (default: raw_irdb).",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path("assets/ir_db"),
        help="Output directory (default: assets/ir_db).",
    )
    parser.add_argument(
        "--include-converted",
        action="store_true",
        help="Also include _Converted_/ legacy dumps (significantly increases asset size).",
    )
    args = parser.parse_args()
    compile_irdb(args.raw_dir, args.output_dir, include_converted=args.include_converted)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
