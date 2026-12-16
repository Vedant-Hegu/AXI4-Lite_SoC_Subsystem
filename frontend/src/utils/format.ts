export function formatHex32(value: number | null | undefined): string {
  if (value === null || value === undefined || Number.isNaN(value)) {
    return '—';
  }
  return `0x${(value >>> 0).toString(16).toUpperCase().padStart(8, '0')}`;
}

export function formatBin32Grouped(value: number | null | undefined): string {
  if (value === null || value === undefined || Number.isNaN(value)) {
    return '—';
  }
  const bits = (value >>> 0).toString(2).padStart(32, '0');
  return bits.match(/.{1,4}/g)?.join(' ') ?? bits;
}

export function parseUint32Input(raw: string): { ok: true; value: number } | { ok: false; error: string } {
  const trimmed = raw.trim();
  if (!trimmed) {
    return { ok: false, error: 'Value cannot be empty' };
  }
  const hexMatch = /^0[xX]([0-9a-fA-F_]+)$/.exec(trimmed);
  const decMatch = /^([0-9_]+)$/.exec(trimmed);
  let parsed: number;
  if (hexMatch) {
    const clean = hexMatch[1].replace(/_/g, '');
    if (!clean) return { ok: false, error: 'Invalid hexadecimal value' };
    parsed = Number.parseInt(clean, 16);
  } else if (decMatch) {
    const clean = decMatch[1].replace(/_/g, '');
    parsed = Number.parseInt(clean, 10);
  } else {
    return { ok: false, error: 'Use 32-bit hex (0x...) or unsigned decimal integer' };
  }

  if (!Number.isFinite(parsed) || parsed < 0 || parsed > 0xffffffff) {
    return { ok: false, error: 'Value must fit within unsigned 32-bit range (0x00000000..0xFFFFFFFF)' };
  }
  return { ok: true, value: parsed >>> 0 };
}

export function formatSimTime(ns: number | null | undefined): string {
  if (ns === null || ns === undefined || Number.isNaN(ns)) {
    return '0 ns';
  }
  if (ns >= 1000) {
    return `${(ns / 1000).toFixed(2)} µs (${ns.toFixed(0)} ns)`;
  }
  return `${ns.toFixed(0)} ns`;
}

export function respTone(respName: string): 'ok' | 'warn' | 'err' {
  if (respName === 'OKAY') return 'ok';
  if (respName === 'SLVERR') return 'warn';
  return 'err';
}
