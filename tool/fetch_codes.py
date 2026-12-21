#!/usr/bin/env python3
"""Fetch, decompress, deduplicate, and prioritize universal TV power IR codes.

Sources combined into `assets/tv_codes.json`:
1. Curated verified power toggle/off codes for popular Indian & global brands.
2. Verified TV power entries from `probonopd/irdb` (e.g. Acer AT3201W).
3. Parsed & raw TV power codes from `Lucaslhm/Flipper-IRDB/TVs/` (30+ brands).
4. Complete Adafruit / Ken Shirriff TV-B-Gone database (`WORLD_IR_CODES.h`:
   137 North America/Asia + 140 Europe/Middle East/Australia compressed codes).

Uses Python stdlib only. Run from the repo root:
    python3 tool/fetch_codes.py
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import re
import sys
import urllib.error
import urllib.request
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

USER_AGENT = "tvbgone-android-code-fetcher/1.0"
WORLD_CODES_URL = (
    "https://raw.githubusercontent.com/shirriff/Arduino-TV-B-Gone/master/WORLD_IR_CODES.h"
)
FLIPPER_API_BASE = (
    "https://api.github.com/repos/Lucaslhm/Flipper-IRDB/contents/TVs"
)
FLIPPER_RAW_BASE = (
    "https://raw.githubusercontent.com/Lucaslhm/Flipper-IRDB/main/TVs"
)
IRDB_RAW_BASE = "https://raw.githubusercontent.com/probonopd/irdb/master/codes"

STANDARD_CARRIERS = (30000, 33000, 36000, 37000, 38000, 40000, 56000)
MAX_TOTAL_DURATION_US = 1_500_000
MAX_TRAILING_SPACE_US = 60_000
DEFAULT_TRAILING_SPACE_US = 40_000

# Ordered so the top 25 distinct brands are hit within the first ~4–6 seconds.
PRIORITY_BRAND_ORDER = [
    "Samsung",
    "LG",
    "Sony",
    "Xiaomi / Mi",
    "Redmi TV",
    "OnePlus TV",
    "TCL",
    "Hisense",
    "Vu",
    "Panasonic",
    "Philips",
    "Toshiba",
    "Sharp",
    "Vizio",
    "Haier",
    "Thomson",
    "Acer",
    "Hitachi",
    "JVC",
    "Sanyo",
    "RCA",
    "Roku",
    "Grundig",
    "Blaupunkt",
    "Akai",
    "Daewoo",
    "Pioneer",
    "Insignia",
    "Westinghouse",
    "Zenith",
    "Magnavox",
    "Bush",
    "Element",
    "Emerson",
    "Sceptre",
    "ViewSonic",
    "Ffalcon",
    "Kogan",
    "TV-B-Gone (NA/Asia)",
    "TV-B-Gone (EU)",
]

FLIPPER_BRAND_FOLDERS = [
    "Samsung",
    "LG",
    "Sony",
    "Xiaomi",
    "TCL",
    "Hisense",
    "Panasonic",
    "Philips",
    "Toshiba",
    "Sharp",
    "Vizio",
    "Haier",
    "Thomson",
    "Hitachi",
    "JVC",
    "Sanyo",
    "RCA",
    "Roku",
    "Grundig",
    "Blaupunkt",
    "Akai",
    "Daewoo",
    "Pioneer",
    "Insignia",
    "Westinghouse",
    "Zenith",
    "Magnavox",
    "Bush",
    "Element",
    "Emerson",
    "Sceptre",
    "ViewSonic",
    "Ffalcon",
    "Kogan",
]

FLIPPER_BRAND_DISPLAY = {
    "Xiaomi": "Xiaomi / Mi",
}


# ---------------------------------------------------------------------------
# Protocol encoders (return even-length lists of strictly positive us ints)
# ---------------------------------------------------------------------------


def encode_nec_msb(
    code_32: int,
    header: tuple[int, int] = (9000, 4500),
    mark: int = 562,
    zero_space: int = 562,
    one_space: int = 1687,
    trail_space: int = DEFAULT_TRAILING_SPACE_US,
) -> list[int]:
    pulses = [header[0], header[1]]
    for bit_idx in range(31, -1, -1):
        bit = (code_32 >> bit_idx) & 1
        pulses.append(mark)
        pulses.append(one_space if bit else zero_space)
    pulses.append(mark)
    pulses.append(trail_space)
    return pulses


def encode_nec_bytes_lsb(
    b0: int,
    b1: int,
    b2: int,
    b3: int,
    header: tuple[int, int] = (9000, 4500),
    mark: int = 562,
    zero_space: int = 562,
    one_space: int = 1687,
    trail_space: int = DEFAULT_TRAILING_SPACE_US,
) -> list[int]:
    pulses = [header[0], header[1]]
    for byte in (b0, b1, b2, b3):
        for bit_idx in range(8):
            bit = (byte >> bit_idx) & 1
            pulses.append(mark)
            pulses.append(one_space if bit else zero_space)
    pulses.append(mark)
    pulses.append(trail_space)
    return pulses


def encode_sony_sirc(
    command: int, address: int, total_bits: int = 12, repeats: int = 2
) -> list[int]:
    cmd_bits = 7
    addr_bits = total_bits - cmd_bits
    bits = [(command >> i) & 1 for i in range(cmd_bits)]
    bits += [(address >> i) & 1 for i in range(addr_bits)]

    single_frame = [2400, 600]
    for b in bits:
        single_frame.append(1200 if b else 600)
        single_frame.append(600)

    frame_duration = sum(single_frame[:-1])
    gap = max(12000, 45000 - frame_duration)

    pulses: list[int] = []
    for r in range(repeats):
        pulses.extend(single_frame[:-1])
        pulses.append(gap if r < repeats - 1 else 20000)
    return pulses


def encode_panasonic_48(code_48: int) -> list[int]:
    pulses = [3456, 1728]
    for bit_idx in range(47, -1, -1):
        bit = (code_48 >> bit_idx) & 1
        pulses.append(432)
        pulses.append(1296 if bit else 432)
    pulses.append(432)
    pulses.append(DEFAULT_TRAILING_SPACE_US)
    return pulses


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


def encode_rc5(
    address_5bit: int,
    command_6bit: int,
    toggle: int = 0,
    extended_bit: int = 1,
    trail_space: int = DEFAULT_TRAILING_SPACE_US,
) -> list[int]:
    bits = [1, extended_bit & 1, toggle & 1]
    bits.extend((address_5bit >> i) & 1 for i in range(4, -1, -1))
    bits.extend((command_6bit >> i) & 1 for i in range(5, -1, -1))

    half_bits: list[bool] = []
    for b in bits:
        half_bits.extend([False, True] if b == 1 else [True, False])

    pulses = _coalesce_half_bits(half_bits, 889)
    if len(pulses) % 2 == 1:
        pulses.append(trail_space)
    else:
        pulses[-1] += trail_space
    return pulses


def encode_rc6_mode0(
    address_8bit: int,
    command_8bit: int,
    toggle: int = 0,
    trail_space: int = DEFAULT_TRAILING_SPACE_US,
) -> list[int]:
    half_bits: list[bool] = [True] * 6 + [False] * 2
    for b in (1, 0, 0, 0):
        half_bits.extend([True, False] if b == 1 else [False, True])
    if toggle & 1:
        half_bits.extend([True, True, False, False])
    else:
        half_bits.extend([False, False, True, True])

    data_bits = [(address_8bit >> i) & 1 for i in range(7, -1, -1)]
    data_bits += [(command_8bit >> i) & 1 for i in range(7, -1, -1)]
    for b in data_bits:
        half_bits.extend([True, False] if b == 1 else [False, True])

    pulses = _coalesce_half_bits(half_bits, 444)
    if len(pulses) % 2 == 1:
        pulses.append(trail_space)
    else:
        pulses[-1] += trail_space
    return pulses


def encode_rca(address_4bit: int, command_8bit: int) -> list[int]:
    """Encode RCA protocol (56 kHz, MSB-first: addr4, cmd8, ~addr4, ~cmd8)."""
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


# ---------------------------------------------------------------------------
# Normalization & validation helpers
# ---------------------------------------------------------------------------


def normalize_carrier_hz(freq_hz: int) -> int:
    """Snap ATtiny85 timer-rounded values within ±1.5 kHz to nominal IR bands."""
    best = min(STANDARD_CARRIERS, key=lambda c: abs(c - freq_hz))
    if abs(best - freq_hz) <= 1500:
        return best
    return freq_hz


def sanitize_pattern(raw_pulses: list[int]) -> list[int] | None:
    """Guarantee alternating strictly positive even-length microsecond array."""
    if not raw_pulses:
        return None

    # Walk ON/OFF pairs merging any zero-duration gap cleanly.
    cleaned: list[int] = []
    for idx, value in enumerate(raw_pulses):
        v = int(value)
        is_mark = (idx % 2) == 0
        if v <= 0:
            if not cleaned:
                continue
            if is_mark:
                # Zero mark: wait until next space adds to previous space.
                continue
            # Zero space: next mark will merge into previous mark.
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

    if any(v <= 0 for v in cleaned):
        return None
    if len(cleaned) < 6:
        return None
    if sum(cleaned) > MAX_TOTAL_DURATION_US:
        return None
    return cleaned


def pattern_signature(freq_hz: int, pattern: list[int]) -> tuple[int, tuple[int, ...]]:
    """Canonical signature ignoring trailing gap & <=50 us capture jitter."""
    body = pattern[:-1] if len(pattern) >= 2 else pattern
    quantized = tuple(max(1, round(v / 50)) for v in body)
    return (freq_hz, quantized)


# ---------------------------------------------------------------------------
# Source 1: Curated verified power codes (top Indian & global TV brands)
# ---------------------------------------------------------------------------


def build_curated_codes() -> list[dict[str, Any]]:
    return [
        {
            "brand": "Samsung",
            "protocol": "NECx2 · Power Toggle (0xE0E040BF)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(
                0xE0E040BF, header=(4500, 4500), mark=560, zero_space=560, one_space=1690
            ),
        },
        {
            "brand": "Samsung",
            "protocol": "NECx2 · Power Off (0xE0E019E6)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(
                0xE0E019E6, header=(4500, 4500), mark=560, zero_space=560, one_space=1690
            ),
        },
        {
            "brand": "LG",
            "protocol": "NEC · Power Toggle (0x20DF10EF)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(0x20DF10EF),
        },
        {
            "brand": "LG",
            "protocol": "NEC · Power Off (0x20DFA35C)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(0x20DFA35C),
        },
        {
            "brand": "Sony",
            "protocol": "SIRC 12-bit · Power Toggle (0xA90)",
            "frequencyHz": 40000,
            "pattern": encode_sony_sirc(0x15, 0x01, total_bits=12, repeats=2),
        },
        {
            "brand": "Sony",
            "protocol": "SIRC 12-bit · Power Off (0xF50)",
            "frequencyHz": 40000,
            "pattern": encode_sony_sirc(0x2F, 0x01, total_bits=12, repeats=2),
        },
        {
            "brand": "Xiaomi / Mi",
            "protocol": "NEC · Power Toggle (0x40BF10EF)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(0x40BF10EF),
        },
        {
            "brand": "Redmi TV",
            "protocol": "NEC · Power Toggle (0x00FF08F7)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(0x00FF08F7),
        },
        {
            "brand": "OnePlus TV",
            "protocol": "NEC · Power Toggle (0x00FF45BA)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(0x00FF45BA),
        },
        {
            "brand": "TCL",
            "protocol": "NEC · Power Toggle (0x57E318E7)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(0x57E318E7),
        },
        {
            "brand": "TCL",
            "protocol": "NEC · Power Off (0x57E3E817)",
            "frequencyHz": 38000,
            "pattern": encode_nec_msb(0x57E3E817),
        },
        {
            "brand": "Hisense",
            "protocol": "NEC · Power Toggle (0x04FB708F)",
            "frequencyHz": 38000,
            "pattern": encode_nec_bytes_lsb(0x04, 0xFB, 0x70, 0x8F),
        },
        {
            "brand": "Hisense",
            "protocol": "NEC · Power Off (0x04FB728D)",
            "frequencyHz": 38000,
            "pattern": encode_nec_bytes_lsb(0x04, 0xFB, 0x72, 0x8D),
        },
        {
            "brand": "Vu",
            "protocol": "NEC · Power Toggle (0x10EFEB14)",
            "frequencyHz": 38000,
            "pattern": encode_nec_bytes_lsb(0x08, 0xF7, 0xD7, 0x28),
        },
        {
            "brand": "Panasonic",
            "protocol": "Panasonic 48-bit · Power Toggle (0x40040100BCBD)",
            "frequencyHz": 37000,
            "pattern": encode_panasonic_48(0x40040100BCBD),
        },
        {
            "brand": "Panasonic",
            "protocol": "Panasonic 48-bit · Power Off (0x40040100FCFD)",
            "frequencyHz": 37000,
            "pattern": encode_panasonic_48(0x40040100FCFD),
        },
        {
            "brand": "Philips",
            "protocol": "RC5 · Power Toggle (0x0C)",
            "frequencyHz": 36000,
            "pattern": encode_rc5(address_5bit=0x00, command_6bit=0x0C, toggle=0),
        },
        {
            "brand": "Philips",
            "protocol": "RC6 Mode 0 · Power Toggle (0x0C)",
            "frequencyHz": 36000,
            "pattern": encode_rc6_mode0(address_8bit=0x00, command_8bit=0x0C, toggle=0),
        },
    ]


# ---------------------------------------------------------------------------
# Source 2: Verified probonopd/irdb TV CSVs (e.g. Acer AT3201W LCD TV)
# ---------------------------------------------------------------------------


def _http_get_text(url: str, timeout: int = 12) -> str:
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8", errors="replace")


def fetch_irdb_codes() -> list[dict[str, Any]]:
    entries: list[dict[str, Any]] = []
    targets = [
        ("Acer", "Acer/Unknown_AT3201W/97,99.csv", "AT3201W TV"),
    ]
    for brand, rel_path, model_note in targets:
        try:
            text = _http_get_text(f"{IRDB_RAW_BASE}/{rel_path}")
        except (urllib.error.URLError, TimeoutError) as exc:
            print(f"[warn] irdb fetch failed for {brand} ({rel_path}): {exc}", file=sys.stderr)
            continue
        for line in text.splitlines():
            parts = [p.strip() for p in line.split(",")]
            if len(parts) < 5:
                continue
            fn_name, proto, dev_s, sub_s, cmd_s = parts[:5]
            if "power" not in fn_name.lower():
                continue
            try:
                dev = int(dev_s)
                sub = int(sub_s)
                cmd = int(cmd_s)
            except ValueError:
                continue
            if proto.upper() == "NEC":
                b0 = dev & 0xFF
                b1 = ((~dev) & 0xFF) if sub < 0 else (sub & 0xFF)
                b2 = cmd & 0xFF
                b3 = (~cmd) & 0xFF
                entries.append(
                    {
                        "brand": brand,
                        "protocol": f"NEC · {model_note} (0x{b0:02X}{b1:02X}{b2:02X}{b3:02X})",
                        "frequencyHz": 38000,
                        "pattern": encode_nec_bytes_lsb(b0, b1, b2, b3),
                    }
                )
    return entries


# ---------------------------------------------------------------------------
# Source 3: Lucaslhm/Flipper-IRDB TV power codes
# ---------------------------------------------------------------------------


def _parse_hex_bytes(field: str) -> list[int]:
    return [int(tok, 16) for tok in field.strip().split() if re.fullmatch(r"[0-9A-Fa-f]{2}", tok)]


def _encode_flipper_parsed(block: dict[str, str]) -> tuple[int, str, list[int]] | None:
    proto = block.get("protocol", "").strip()
    addr = _parse_hex_bytes(block.get("address", ""))
    cmd = _parse_hex_bytes(block.get("command", ""))
    if not addr or not cmd:
        return None

    if proto == "NEC":
        b0 = addr[0]
        b1 = (~b0) & 0xFF
        b2 = cmd[0]
        b3 = (~b2) & 0xFF
        return (
            38000,
            f"NEC (0x{b0:02X}{b1:02X}{b2:02X}{b3:02X})",
            encode_nec_bytes_lsb(b0, b1, b2, b3),
        )
    if proto == "NECext" and len(addr) >= 2 and len(cmd) >= 2:
        b0, b1, b2, b3 = addr[0], addr[1], cmd[0], cmd[1]
        return (
            38000,
            f"NECext (0x{b0:02X}{b1:02X}{b2:02X}{b3:02X})",
            encode_nec_bytes_lsb(b0, b1, b2, b3),
        )
    if proto == "Samsung32":
        b0 = addr[0]
        b1 = addr[1] if len(addr) >= 2 and addr[1] != 0 else b0
        b2 = cmd[0]
        b3 = (~b2) & 0xFF
        return (
            38000,
            f"Samsung32 (0x{b0:02X}{b1:02X}{b2:02X}{b3:02X})",
            encode_nec_bytes_lsb(
                b0, b1, b2, b3, header=(4500, 4500), mark=560, zero_space=560, one_space=1690
            ),
        )
    if proto == "SIRC":
        return (
            40000,
            f"SIRC 12-bit (cmd 0x{cmd[0]:02X}, addr 0x{addr[0]:02X})",
            encode_sony_sirc(cmd[0], addr[0], total_bits=12, repeats=2),
        )
    if proto == "SIRC15":
        a15 = addr[0] | ((addr[1] & 0x01) << 8 if len(addr) >= 2 else 0)
        return (
            40000,
            f"SIRC 15-bit (cmd 0x{cmd[0]:02X}, addr 0x{a15:02X})",
            encode_sony_sirc(cmd[0], a15, total_bits=15, repeats=2),
        )
    if proto == "SIRC20":
        a20 = addr[0] | ((addr[1] & 0x1F) << 8 if len(addr) >= 2 else 0)
        return (
            40000,
            f"SIRC 20-bit (cmd 0x{cmd[0]:02X}, addr 0x{a20:03X})",
            encode_sony_sirc(cmd[0], a20, total_bits=20, repeats=2),
        )
    if proto == "RC5":
        return (
            36000,
            f"RC5 (addr 0x{addr[0]:02X}, cmd 0x{cmd[0]:02X})",
            encode_rc5(addr[0] & 0x1F, cmd[0] & 0x3F, toggle=0, extended_bit=1),
        )
    if proto == "RC5X":
        return (
            36000,
            f"RC5X (addr 0x{addr[0]:02X}, cmd 0x{cmd[0]:02X})",
            encode_rc5(addr[0] & 0x1F, cmd[0] & 0x3F, toggle=0, extended_bit=0),
        )
    if proto == "RC6":
        return (
            36000,
            f"RC6 Mode 0 (addr 0x{addr[0]:02X}, cmd 0x{cmd[0]:02X})",
            encode_rc6_mode0(addr[0], cmd[0], toggle=0),
        )
    if proto == "RCA":
        return (
            56000,
            f"RCA (addr 0x{addr[0]:02X}, cmd 0x{cmd[0]:02X})",
            encode_rca(addr[0], cmd[0]),
        )
    return None


def _parse_flipper_ir_file(brand: str, text: str) -> list[dict[str, Any]]:
    results: list[dict[str, Any]] = []
    block: dict[str, str] = {}

    def flush() -> None:
        if not block:
            return
        name = block.get("name", "")
        nl = name.lower()
        is_power = any(k in nl for k in ("power", "pwr", "standby", "on/off")) or (
            brand == "Xiaomi / Mi" and nl in ("open", "close")
        )
        # Skip discrete Power On only buttons for TV-B-Gone power-off sweep.
        is_power_on_only = (
            bool(re.search(r"(?:power|pwr)[_\s-]*on(?![a-z])", nl))
            and "off" not in nl
        )
        if is_power and not is_power_on_only:
            kind = block.get("type", "")
            if kind == "parsed":
                encoded = _encode_flipper_parsed(block)
                if encoded is not None:
                    freq, proto_label, pat = encoded
                    clean_pat = sanitize_pattern(pat)
                    if clean_pat is not None:
                        results.append(
                            {
                                "brand": brand,
                                "protocol": f"{proto_label} · {name}",
                                "frequencyHz": normalize_carrier_hz(freq),
                                "pattern": clean_pat,
                            }
                        )
            elif kind == "raw":
                try:
                    freq = int(block.get("frequency", "38000"))
                    raw_data = [int(x) for x in block.get("data", "").split()]
                except ValueError:
                    block.clear()
                    return
                if freq <= 0 or not raw_data:
                    block.clear()
                    return
                # Trim extremely long repeated raw holds (>160 entries) at first big gap.
                if len(raw_data) > 160:
                    cut = len(raw_data)
                    for i in range(21, len(raw_data), 2):
                        if raw_data[i] > 10000:
                            cut = i + 1
                            break
                    raw_data = raw_data[:cut]
                clean_pat = sanitize_pattern(raw_data)
                if clean_pat is not None:
                    results.append(
                        {
                            "brand": brand,
                            "protocol": f"RAW · {name}",
                            "frequencyHz": normalize_carrier_hz(freq),
                            "pattern": clean_pat,
                        }
                    )
        block.clear()

    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            if block and s.startswith("#"):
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
    return results


def _fetch_flipper_brand(folder: str, max_files: int = 3, max_codes: int = 4) -> list[dict[str, Any]]:
    brand = FLIPPER_BRAND_DISPLAY.get(folder, folder)
    url = f"{FLIPPER_API_BASE}/{folder}"
    try:
        items = json.loads(_http_get_text(url))
    except (urllib.error.URLError, TimeoutError, json.JSONDecodeError) as exc:
        print(f"[warn] Flipper API failed for {folder}: {exc}", file=sys.stderr)
        return []

    if not isinstance(items, list):
        return []
    ir_files = [x for x in items if isinstance(x, dict) and str(x.get("name", "")).endswith(".ir")]
    out: list[dict[str, Any]] = []
    seen_local: set[tuple[int, tuple[int, ...]]] = set()

    for item in ir_files[:max_files]:
        dl_url = item.get("download_url")
        if not dl_url:
            continue
        try:
            text = _http_get_text(dl_url)
        except (urllib.error.URLError, TimeoutError) as exc:
            print(f"[warn] Flipper file failed ({dl_url}): {exc}", file=sys.stderr)
            continue
        for entry in _parse_flipper_ir_file(brand, text):
            sig = pattern_signature(entry["frequencyHz"], entry["pattern"])
            if sig in seen_local:
                continue
            seen_local.add(sig)
            out.append(entry)
            if len(out) >= max_codes:
                return out
    return out


def _fetch_flipper_brand_local(
    folder: str, flipper_dir: Path, max_files: int = 8, max_codes: int = 4
) -> list[dict[str, Any]]:
    brand = FLIPPER_BRAND_DISPLAY.get(folder, folder)
    brand_dir = flipper_dir / folder
    if not brand_dir.is_dir():
        return []

    out: list[dict[str, Any]] = []
    seen_local: set[tuple[int, tuple[int, ...]]] = set()
    ir_files = sorted(p for p in brand_dir.rglob("*.ir") if p.is_file())
    for ir_path in ir_files[:max_files]:
        try:
            text = ir_path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for entry in _parse_flipper_ir_file(brand, text):
            sig = pattern_signature(entry["frequencyHz"], entry["pattern"])
            if sig in seen_local:
                continue
            seen_local.add(sig)
            out.append(entry)
            if len(out) >= max_codes:
                return out
    return out


def fetch_flipper_codes(
    max_workers: int = 8, flipper_dir: Path | None = None
) -> list[dict[str, Any]]:
    collected: list[dict[str, Any]] = []
    if flipper_dir is not None:
        tvs_dir = flipper_dir / "TVs" if (flipper_dir / "TVs").is_dir() else flipper_dir
        for folder in FLIPPER_BRAND_FOLDERS:
            collected.extend(_fetch_flipper_brand_local(folder, tvs_dir))
        return collected

    with concurrent.futures.ThreadPoolExecutor(max_workers=max_workers) as pool:
        future_map = {
            pool.submit(_fetch_flipper_brand, folder): folder
            for folder in FLIPPER_BRAND_FOLDERS
        }
        for fut in concurrent.futures.as_completed(future_map):
            collected.extend(fut.result())
    return collected


# ---------------------------------------------------------------------------
# Source 4: Adafruit / Ken Shirriff TV-B-Gone WORLD_IR_CODES.h
# ---------------------------------------------------------------------------


def _parse_c_int_array(text: str, symbol: str) -> list[int] | None:
    m = re.search(rf"\b{re.escape(symbol)}\s*\[\s*\]\s*(?:PROGMEM)?\s*=\s*\{{([^}}]*)\}}", text, re.S)
    if not m:
        return None
    tokens = re.findall(r"0x[0-9A-Fa-f]+|\d+", m.group(1))
    return [int(tok, 0) for tok in tokens]


def parse_world_ir_codes_h(text: str) -> list[dict[str, Any]]:
    """Decompress all NA and EU entries from TV-B-Gone `WORLD_IR_CODES.h`."""
    struct_re = re.compile(
        r"const\s+struct\s+IrCode\s+code_(na|eu)(\d+)Code\s*(?:PROGMEM)?\s*=\s*\{([^}]*)\}",
        re.S,
    )
    entries: list[dict[str, Any]] = []
    skipped_dc = 0
    skipped_invalid = 0

    for match in struct_re.finditer(text):
        region = match.group(1).upper()
        idx_str = match.group(2)
        body = match.group(3)

        # Remove line/block comments inside the struct initializer.
        body_clean = re.sub(r"//.*?$", "", body, flags=re.M)
        body_clean = re.sub(r"/\*.*?\*/", "", body_clean, flags=re.S)
        fields = [f.strip() for f in body_clean.split(",") if f.strip()]
        if len(fields) < 5:
            skipped_invalid += 1
            continue

        freq_match = re.search(r"freq_to_timerval\s*\(\s*(\d+)\s*\)", fields[0])
        if freq_match:
            raw_freq = int(freq_match.group(1))
        elif re.fullmatch(r"\d+", fields[0]):
            raw_freq = int(fields[0])
        else:
            skipped_invalid += 1
            continue

        if raw_freq <= 0:
            # Unmodulated DC entry (not supported by Android ConsumerIrManager).
            skipped_dc += 1
            continue

        try:
            numpairs = int(fields[1], 0)
            bitcompression = int(fields[2], 0)
        except ValueError:
            skipped_invalid += 1
            continue

        times_sym = fields[3]
        codes_sym = fields[4]
        times_vals = _parse_c_int_array(text, times_sym)
        codes_vals = _parse_c_int_array(text, codes_sym)
        if not times_vals or not codes_vals or numpairs <= 0 or bitcompression <= 0:
            skipped_invalid += 1
            continue

        # Build MSB-first bitstream matching Arduino-TV-B-Gone's `read_bits`.
        bits_left = 0
        cur_byte = 0
        code_pos = 0
        raw_us: list[int] = []
        valid = True

        for _ in range(numpairs):
            table_idx = 0
            for _ in range(bitcompression):
                if bits_left == 0:
                    if code_pos >= len(codes_vals):
                        valid = False
                        break
                    cur_byte = codes_vals[code_pos]
                    code_pos += 1
                    bits_left = 8
                bits_left -= 1
                bit = (cur_byte >> bits_left) & 1
                table_idx = (table_idx << 1) | bit
            if not valid:
                break
            pair_base = table_idx * 2
            if pair_base + 1 >= len(times_vals):
                valid = False
                break
            raw_us.append(times_vals[pair_base] * 10)
            raw_us.append(times_vals[pair_base + 1] * 10)

        if not valid:
            skipped_invalid += 1
            continue

        cleaned = sanitize_pattern(raw_us)
        if cleaned is None:
            skipped_invalid += 1
            continue

        norm_freq = normalize_carrier_hz(raw_freq)
        brand = "TV-B-Gone (NA/Asia)" if region == "NA" else "TV-B-Gone (EU)"
        khz = norm_freq / 1000.0
        khz_str = f"{round(khz)} kHz" if khz == round(khz) else f"{khz:.1f} kHz"
        entries.append(
            {
                "brand": brand,
                "protocol": f"{region} #{idx_str.zfill(3)} · {khz_str}",
                "frequencyHz": norm_freq,
                "pattern": cleaned,
            }
        )

    print(
        f"[info] WORLD_IR_CODES.h: decoded {len(entries)} codes "
        f"(skipped {skipped_dc} unmodulated DC, {skipped_invalid} invalid/oversized)"
    )
    return entries


# ---------------------------------------------------------------------------
# Deduplication, prioritization & output
# ---------------------------------------------------------------------------


def brand_priority(brand: str) -> tuple[int, str]:
    try:
        return (PRIORITY_BRAND_ORDER.index(brand), brand)
    except ValueError:
        return (len(PRIORITY_BRAND_ORDER), brand.lower())


def deduplicate_and_prioritize(all_entries: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], int]:
    # Sort so curated/named priority brands always win deduplication ties.
    by_brand: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for entry in all_entries:
        by_brand[entry["brand"]].append(entry)

    ordered_brands = sorted(by_brand.keys(), key=brand_priority)
    seen: set[tuple[int, tuple[int, ...]]] = set()
    final_codes: list[dict[str, Any]] = []
    duplicates = 0

    for brand in ordered_brands:
        for entry in by_brand[brand]:
            pat = sanitize_pattern(entry["pattern"])
            if pat is None:
                continue
            freq = int(entry["frequencyHz"])
            sig = pattern_signature(freq, pat)
            if sig in seen:
                duplicates += 1
                continue
            seen.add(sig)
            final_codes.append(
                {
                    "brand": brand,
                    "protocol": entry["protocol"],
                    "frequencyHz": freq,
                    "pattern": pat,
                }
            )

    # Move 1 primary code per top brand to the very front so the first ~25 codes
    # cover 25 distinct popular TV brands during the initial ~4–5 s of a sweep.
    primaries: list[dict[str, Any]] = []
    rest: list[dict[str, Any]] = []
    primary_brands: set[str] = set()
    for entry in final_codes:
        b = entry["brand"]
        if not b.startswith("TV-B-Gone") and b not in primary_brands and len(primary_brands) < 25:
            primary_brands.add(b)
            primaries.append(entry)
        else:
            rest.append(entry)

    return primaries + rest, duplicates


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate universal assets/tv_codes.json")
    parser.add_argument(
        "--world-codes-file",
        type=Path,
        default=None,
        help="Optional local path to WORLD_IR_CODES.h instead of fetching from GitHub.",
    )
    parser.add_argument(
        "--flipper-dir",
        type=Path,
        default=None,
        help="Optional local path to a cloned Flipper-IRDB repo (or its TVs/ directory).",
    )
    parser.add_argument(
        "--skip-flipper",
        action="store_true",
        help="Skip fetching Flipper-IRDB brand files.",
    )
    parser.add_argument(
        "--skip-irdb",
        action="store_true",
        help="Skip fetching probonopd/irdb CSV files.",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("assets/tv_codes.json"),
        help="Output JSON path (default: assets/tv_codes.json).",
    )
    args = parser.parse_args()

    collected: list[dict[str, Any]] = []
    curated = build_curated_codes()
    print(f"[info] Curated priority codes: {len(curated)}")
    collected.extend(curated)

    if not args.skip_irdb:
        irdb_codes = fetch_irdb_codes()
        print(f"[info] probonopd/irdb verified TV codes: {len(irdb_codes)}")
        collected.extend(irdb_codes)

    if not args.skip_flipper:
        flipper_codes = fetch_flipper_codes(flipper_dir=args.flipper_dir)
        print(f"[info] Flipper-IRDB TV power codes: {len(flipper_codes)}")
        collected.extend(flipper_codes)

    if args.world_codes_file is not None:
        world_text = args.world_codes_file.read_text(encoding="utf-8", errors="replace")
    else:
        print(f"[info] Fetching {WORLD_CODES_URL}")
        world_text = _http_get_text(WORLD_CODES_URL, timeout=20)
    world_codes = parse_world_ir_codes_h(world_text)
    collected.extend(world_codes)

    final_codes, dup_count = deduplicate_and_prioritize(collected)

    # Strict final invariant checks before writing output
    for i, entry in enumerate(final_codes):
        pat = entry["pattern"]
        assert isinstance(entry["brand"], str) and entry["brand"], f"Bad brand at {i}"
        assert isinstance(entry["protocol"], str) and entry["protocol"], f"Bad protocol at {i}"
        assert isinstance(entry["frequencyHz"], int) and entry["frequencyHz"] > 0, f"Bad freq at {i}"
        assert len(pat) > 0 and len(pat) % 2 == 0, f"Odd pattern at {i}: {entry['brand']}"
        assert all(isinstance(v, int) and v > 0 for v in pat), f"Non-positive pulse at {i}"
        assert sum(pat) <= MAX_TOTAL_DURATION_US, f"Pattern too long at {i}"

    args.output.parent.mkdir(parents=True, exist_ok=True)
    # Compact per-pattern formatting keeps 200+ codes readable and small on disk.
    args.output.write_text(json.dumps(final_codes, separators=(",", ":")) + "\n", encoding="utf-8")

    brand_counts = Counter(e["brand"] for e in final_codes)
    freq_counts = Counter(e["frequencyHz"] for e in final_codes)
    print(f"\n[done] Wrote {len(final_codes)} unique codes ({dup_count} duplicates removed) to {args.output}")
    print(f"[done] Distinct brands/groups: {len(brand_counts)}")
    print(f"[done] Carrier frequencies: {dict(sorted(freq_counts.items()))}")
    print("[done] First 25 sweep entries (Quick Sweep Top 25):")
    for idx, entry in enumerate(final_codes[:25], 1):
        print(f"  {idx:2d}. {entry['brand']:16s} | {entry['frequencyHz']} Hz | {entry['protocol']}")
    print("[done] File size:", f"{args.output.stat().st_size / 1024:.1f} KiB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
