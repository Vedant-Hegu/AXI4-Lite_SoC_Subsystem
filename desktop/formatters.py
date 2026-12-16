"""Formatting and strict 32-bit unsigned integer parsing helpers."""

from __future__ import annotations

import re

_HEX_RE = re.compile(r"^0[xX]([0-9a-fA-F_]+)$")
_DEC_RE = re.compile(r"^([0-9_]+)$")


def format_hex32(value: int | None) -> str:
    """Format an unsigned 32-bit integer as 0xXXXXXXXX."""
    if value is None:
        return "—"
    return f"0x{value & 0xFFFFFFFF:08X}"


def format_bin32_grouped(value: int | None) -> str:
    """Format an unsigned 32-bit integer as 8 nibble-separated binary groups."""
    if value is None:
        return "—"
    bits = f"{value & 0xFFFFFFFF:032b}"
    return " ".join(bits[i : i + 4] for i in range(0, 32, 4))


def parse_uint32_input(raw: str) -> tuple[bool, int | str]:
    """Parse hex (0x...) or unsigned decimal text strictly inside [0, 0xFFFFFFFF]."""
    trimmed = raw.strip()
    if not trimmed:
        return False, "Value cannot be empty"

    m_hex = _HEX_RE.match(trimmed)
    m_dec = _DEC_RE.match(trimmed)

    if m_hex:
        clean = m_hex.group(1).replace("_", "")
        if not clean:
            return False, "Invalid hexadecimal value"
        val = int(clean, 16)
    elif m_dec:
        clean = m_dec.group(1).replace("_", "")
        val = int(clean, 10)
    else:
        return False, "Use 32-bit hex (0x...) or unsigned decimal integer"

    if val < 0 or val > 0xFFFFFFFF:
        return False, "Value must fit in unsigned 32-bit range (0x00000000..0xFFFFFFFF)"
    return True, val


def format_sim_time(ns: float | int | None) -> str:
    """Render simulation time cleanly in ns or us + ns."""
    if ns is None:
        return "0 ns"
    val = float(ns)
    if val >= 1000.0:
        return f"{val / 1000.0:.2f} µs ({val:.0f} ns)"
    return f"{val:.0f} ns"


def resp_tone(resp_name: str) -> str:
    """Return status tone ('ok', 'warn', 'err') for an AXI response name."""
    if resp_name == "OKAY":
        return "ok"
    if resp_name == "SLVERR":
        return "warn"
    return "err"
