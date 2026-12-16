import { useEffect, useState } from 'react';
import { ArrowRightLeft, CheckCircle2, XCircle } from 'lucide-react';
import type { AXIReadRequest, AXIWriteRequest, TransactionRecord } from '../types/api';
import { formatBin32Grouped, formatHex32, parseUint32Input, respTone } from '../utils/format';

export interface AxiPreset {
  label: string;
  address: string;
  defaultData?: string;
}

const PRESETS: AxiPreset[] = [
  { label: 'RB0 (0x00000000) — RW', address: '0x00000000', defaultData: '0x12345678' },
  { label: 'RB3 (0x0000000C) — RW', address: '0x0000000C', defaultData: '0xAABBCCDD' },
  { label: 'CTRL (0x00000100) — RW', address: '0x00000100', defaultData: '0x0000000D' },
  { label: 'STATUS (0x00000104) — RO/W1C', address: '0x00000104', defaultData: '0x00000002' },
  { label: 'THRESHOLD (0x00000108) — RW', address: '0x00000108', defaultData: '0x00000004' },
  { label: 'COUNT (0x0000010C) — RO', address: '0x0000010C' },
  { label: 'PERIPH_ID (0x00000110) — RO (SLVERR on Wr)', address: '0x00000110', defaultData: '0xDEADBEEF' },
  { label: 'GPIO_OUT (0x00000200) — RW', address: '0x00000200', defaultData: '0xCAFE0001' },
  { label: 'GPIO_OE (0x00000204) — RW', address: '0x00000204', defaultData: '0x0000FFFF' },
  { label: 'GPIO_IN (0x00000208) — RO', address: '0x00000208' },
  { label: 'SCRATCH (0x0000020C) — RW', address: '0x0000020C', defaultData: '0x5A5A5A5A' },
  { label: 'Unmapped Slot 3 (0x00000300) — DECERR', address: '0x00000300', defaultData: '0x11111111' },
];

interface AxiTransactionPanelProps {
  isRunning: boolean;
  busy: boolean;
  externalSelection?: { address: string; data?: string; mode?: 'READ' | 'WRITE'; key: number } | null;
  lastTransaction: TransactionRecord | null;
  onExecuteRead: (req: AXIReadRequest) => Promise<void>;
  onExecuteWrite: (req: AXIWriteRequest) => Promise<void>;
}

export function AxiTransactionPanel({
  isRunning,
  busy,
  externalSelection,
  lastTransaction,
  onExecuteRead,
  onExecuteWrite,
}: AxiTransactionPanelProps) {
  const [mode, setMode] = useState<'READ' | 'WRITE'>('WRITE');
  const [addressText, setAddressText] = useState('0x00000000');
  const [dataText, setDataText] = useState('0xCAFEBABE');
  const [wstrb, setWstrb] = useState(0xf);
  const [awWSkew, setAwWSkew] = useState(0);
  const [readyDelay, setReadyDelay] = useState(0);
  const [timeoutCycles, setTimeoutCycles] = useState(64);
  const [prot, setProt] = useState(0);
  const [localError, setLocalError] = useState<string | null>(null);

  useEffect(() => {
    if (!externalSelection) return;
    setAddressText(externalSelection.address);
    if (externalSelection.data !== undefined) {
      setDataText(externalSelection.data);
    }
    if (externalSelection.mode) {
      setMode(externalSelection.mode);
    }
    setLocalError(null);
  }, [externalSelection]);

  const toggleStrobeBit = (bit: number) => {
    setWstrb((prev) => prev ^ (1 << bit));
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    setLocalError(null);

    const addrParsed = parseUint32Input(addressText);
    if (!addrParsed.ok) {
      setLocalError(`Address: ${addrParsed.error}`);
      return;
    }

    if (mode === 'WRITE') {
      const dataParsed = parseUint32Input(dataText);
      if (!dataParsed.ok) {
        setLocalError(`Write Data: ${dataParsed.error}`);
        return;
      }
      await onExecuteWrite({
        address: formatHex32(addrParsed.value),
        data: formatHex32(dataParsed.value),
        wstrb,
        aw_w_skew: awWSkew,
        bready_delay: readyDelay,
        timeout_cycles: timeoutCycles,
        prot,
      });
    } else {
      await onExecuteRead({
        address: formatHex32(addrParsed.value),
        rready_delay: readyDelay,
        timeout_cycles: timeoutCycles,
        prot,
      });
    }
  };

  const skewLabel =
    awWSkew === 0
      ? 'Simultaneous (0)'
      : awWSkew > 0
        ? `AW first (+${awWSkew} clk)`
        : `W first (${awWSkew} clk)`;

  return (
    <section className="panel" data-testid="axi-panel">
      <div className="panel-header">
        <h2 className="panel-title">
          <ArrowRightLeft size={15} />
          AXI4-Lite Transaction Driver
        </h2>
        <span className="panel-subtitle">5-channel master BFM</span>
      </div>

      <form className="panel-body" onSubmit={handleSubmit}>
        <div className="segmented" role="group" aria-label="AXI Operation Mode">
          <button
            type="button"
            className={mode === 'WRITE' ? 'active' : ''}
            onClick={() => setMode('WRITE')}
            data-testid="mode-write-btn"
          >
            WRITE (AW + W + B)
          </button>
          <button
            type="button"
            className={mode === 'READ' ? 'active' : ''}
            onClick={() => setMode('READ')}
            data-testid="mode-read-btn"
          >
            READ (AR + R)
          </button>
        </div>

        <div className="field">
          <label htmlFor="axi-preset-select">Quick Address Preset</label>
          <select
            id="axi-preset-select"
            value=""
            onChange={(e) => {
              const preset = PRESETS.find((p) => p.address === e.target.value);
              if (preset) {
                setAddressText(preset.address);
                if (preset.defaultData) setDataText(preset.defaultData);
                setLocalError(null);
              }
            }}
          >
            <option value="">Select register or address region...</option>
            {PRESETS.map((p) => (
              <option key={p.address} value={p.address}>
                {p.label}
              </option>
            ))}
          </select>
        </div>

        <div className="field-grid">
          <div className="field">
            <label htmlFor="axi-addr-input">32-bit Address (hex/dec)</label>
            <input
              id="axi-addr-input"
              className="mono"
              type="text"
              value={addressText}
              onChange={(e) => setAddressText(e.target.value)}
              placeholder="0x00000000"
              data-testid="axi-addr-input"
            />
          </div>

          <div className="field">
            <label htmlFor="axi-data-input">
              {mode === 'WRITE' ? '32-bit Write Data (WDATA)' : 'Write Data (unused on READ)'}
            </label>
            <input
              id="axi-data-input"
              className="mono"
              type="text"
              value={dataText}
              disabled={mode === 'READ'}
              onChange={(e) => setDataText(e.target.value)}
              placeholder="0x00000000"
              data-testid="axi-data-input"
            />
          </div>
        </div>

        {mode === 'WRITE' && (
          <div className="field">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <label>
                Byte Write Strobe (WSTRB): <span className="mono">0x{wstrb.toString(16).toUpperCase()}</span>
              </label>
              <div style={{ display: 'flex', gap: 4 }}>
                <button type="button" className="btn btn-sm" onClick={() => setWstrb(0xf)}>
                  All (0xF)
                </button>
                <button type="button" className="btn btn-sm" onClick={() => setWstrb(0x0)}>
                  None (0x0)
                </button>
              </div>
            </div>
            <div className="wstrb-grid">
              {[3, 2, 1, 0].map((bit) => {
                const active = ((wstrb >> bit) & 1) === 1;
                return (
                  <button
                    key={bit}
                    type="button"
                    className={`wstrb-btn ${active ? 'on' : ''}`}
                    onClick={() => toggleStrobeBit(bit)}
                    data-testid={`wstrb-bit-${bit}`}
                  >
                    <span>STRB[{bit}]</span>
                    <span style={{ fontSize: 10 }}>
                      B{bit} ({active ? 'EN' : 'MASK'})
                    </span>
                  </button>
                );
              })}
            </div>
          </div>
        )}

        <div className="field-grid">
          {mode === 'WRITE' && (
            <div className="field">
              <label htmlFor="aw-w-skew">
                AW/W Skew: <span className="mono">{skewLabel}</span>
              </label>
              <input
                id="aw-w-skew"
                type="number"
                min={-32}
                max={32}
                value={awWSkew}
                onChange={(e) => setAwWSkew(Math.max(-32, Math.min(32, Number(e.target.value) || 0)))}
                data-testid="axi-skew-input"
              />
            </div>
          )}

          <div className="field">
            <label htmlFor="ready-delay">
              {mode === 'WRITE' ? 'BREADY Backpressure (cycles)' : 'RREADY Backpressure (cycles)'}
            </label>
            <input
              id="ready-delay"
              type="number"
              min={0}
              max={64}
              value={readyDelay}
              onChange={(e) => setReadyDelay(Math.max(0, Math.min(64, Number(e.target.value) || 0)))}
              data-testid="axi-ready-delay-input"
            />
          </div>

          <div className="field">
            <label htmlFor="timeout-cycles">Timeout (cycles)</label>
            <input
              id="timeout-cycles"
              type="number"
              min={1}
              max={10000}
              value={timeoutCycles}
              onChange={(e) => setTimeoutCycles(Math.max(1, Math.min(10000, Number(e.target.value) || 64)))}
            />
          </div>

          <div className="field">
            <label htmlFor="axi-prot">AWPROT / ARPROT (0..7)</label>
            <input
              id="axi-prot"
              type="number"
              min={0}
              max={7}
              value={prot}
              onChange={(e) => setProt(Math.max(0, Math.min(7, Number(e.target.value) || 0)))}
            />
          </div>
        </div>

        {localError && (
          <div className="error-banner" role="alert">
            <span>{localError}</span>
          </div>
        )}

        <button
          type="submit"
          className="btn btn-primary"
          disabled={!isRunning || busy}
          data-testid="btn-execute-axi"
        >
          {busy ? 'Executing Transaction...' : `Execute AXI ${mode}`}
        </button>

        {lastTransaction && (
          <div className="result-card" data-testid="last-axi-result">
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
              <span style={{ display: 'inline-flex', alignItems: 'center', gap: 6, fontWeight: 600 }}>
                {lastTransaction.resp === 0 ? (
                  <CheckCircle2 size={14} color="#10b981" />
                ) : (
                  <XCircle size={14} color="#f59e0b" />
                )}
                Last {lastTransaction.direction} ({lastTransaction.register ?? 'Unmapped'})
              </span>
              <span
                className={`badge badge-${respTone(lastTransaction.resp_name)}`}
                data-testid="last-axi-resp"
              >
                {lastTransaction.direction === 'WRITE' ? 'BRESP' : 'RRESP'}: {lastTransaction.resp_name}
              </span>
            </div>

            <div className="field-grid" style={{ fontSize: 12 }}>
              <div>
                <span className="metric-label">Address</span>
                <div className="mono">{lastTransaction.hex_address}</div>
              </div>
              <div>
                <span className="metric-label">
                  {lastTransaction.direction === 'READ' ? 'RDATA (Hex)' : 'WDATA (Hex)'}
                </span>
                <div className="mono" data-testid="last-axi-data">
                  {lastTransaction.hex_data}
                </div>
              </div>
            </div>

            <div className="bin-text">BIN: {formatBin32Grouped(lastTransaction.data)}</div>
            <div className="panel-subtitle">
              Completed in {lastTransaction.cycles} cycles @ {lastTransaction.sim_time_ns} ns
            </div>
          </div>
        )}
      </form>
    </section>
  );
}
