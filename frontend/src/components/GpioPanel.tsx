import { useEffect, useState } from 'react';
import { Cable, RefreshCw } from 'lucide-react';
import type { GpioResponse, PinsSnapshot } from '../types/api';
import { formatHex32, parseUint32Input } from '../utils/format';

interface GpioPanelProps {
  gpio: GpioResponse | null;
  livePins: PinsSnapshot | null;
  isRunning: boolean;
  busy: boolean;
  onApplyInputs: (value: string, settleCycles: number) => Promise<void>;
  onRefreshGpio: () => void;
}

function BitByteBank({
  title,
  value,
  interactive,
  outStyle,
  onToggleBit,
}: {
  title: string;
  value: number;
  interactive?: boolean;
  outStyle?: boolean;
  onToggleBit?: (bit: number) => void;
}) {
  const bytes = [3, 2, 1, 0];
  return (
    <div>
      <div style={{ fontSize: 11, color: 'var(--text-secondary)', marginBottom: 6 }}>{title}</div>
      <div className="pin-bytes-grid">
        {bytes.map((b) => (
          <div key={b} className="pin-byte-box">
            <div className="pin-byte-label">
              Bits [{b * 8 + 7}:{b * 8}]
            </div>
            <div className="pin-bits-row">
              {[7, 6, 5, 4, 3, 2, 1, 0].map((offset) => {
                const bit = b * 8 + offset;
                const high = ((value >>> bit) & 1) === 1;
                const cls = high ? (outStyle ? 'pin-bit out-high' : 'pin-bit high') : 'pin-bit';
                if (interactive && onToggleBit) {
                  return (
                    <button
                      key={bit}
                      type="button"
                      className={cls}
                      onClick={() => onToggleBit(bit)}
                      title={`Toggle gpio_in[${bit}]`}
                      data-testid={`gpio-in-bit-${bit}`}
                    >
                      {bit}
                    </button>
                  );
                }
                return (
                  <div key={bit} className={cls} title={`Bit ${bit}: ${high ? 1 : 0}`}>
                    {high ? '1' : '0'}
                  </div>
                );
              })}
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}

export function GpioPanel({
  gpio,
  livePins,
  isRunning,
  busy,
  onApplyInputs,
  onRefreshGpio,
}: GpioPanelProps) {
  const [inputDraft, setInputDraft] = useState(0);
  const [inputHex, setInputHex] = useState('0x00000000');
  const [settleCycles, setSettleCycles] = useState(2);
  const [localError, setLocalError] = useState<string | null>(null);

  const syncedPinVal = gpio?.gpio_in_pin ?? livePins?.gpio_in ?? 0;

  useEffect(() => {
    if (livePins) {
      const u32 = livePins.gpio_in >>> 0;
      setInputDraft(u32);
      setInputHex(formatHex32(u32));
    }
  }, [livePins?.gpio_in]);

  const toggleDraftBit = (bit: number) => {
    const next = (inputDraft ^ (1 << bit)) >>> 0;
    setInputDraft(next);
    setInputHex(formatHex32(next));
    setLocalError(null);
  };

  const handleHexChange = (txt: string) => {
    setInputHex(txt);
    const parsed = parseUint32Input(txt);
    if (parsed.ok) {
      setInputDraft(parsed.value);
      setLocalError(null);
    }
  };

  const handleApply = async (e: React.FormEvent) => {
    e.preventDefault();
    const parsed = parseUint32Input(inputHex);
    if (!parsed.ok) {
      setLocalError(parsed.error);
      return;
    }
    setLocalError(null);
    await onApplyInputs(formatHex32(parsed.value), settleCycles);
  };

  const gpioOutPin = gpio?.gpio_out_pin ?? livePins?.gpio_out ?? 0;
  const gpioOePin = gpio?.gpio_oe_pin ?? livePins?.gpio_oe ?? 0;
  const gpioInReg = gpio?.registers.GPIO_IN;

  const syncMismatch = gpio !== null && (syncedPinVal >>> 0) !== (gpio.registers.GPIO_IN >>> 0);

  return (
    <section className="panel" data-testid="gpio-panel">
      <div className="panel-header">
        <div>
          <h2 className="panel-title">
            <Cable size={15} />
            GPIO Peripheral (Inputs, Synchronizer & Outputs)
          </h2>
          <div className="panel-subtitle">
            External gpio_in passes through 2-FF gpio_in_meta -&gt; gpio_in_sync before GPIO_IN
          </div>
        </div>
        <button
          type="button"
          className="btn btn-sm"
          onClick={onRefreshGpio}
          disabled={!isRunning || busy}
          data-testid="btn-refresh-gpio"
        >
          <RefreshCw size={12} />
          Refresh GPIO
        </button>
      </div>

      <div className="panel-body">
        <div className="gpio-summary-grid">
          <div className="kv-card">
            <div className="kv-card-label">External Input Pin (gpio_in)</div>
            <div className="kv-card-val" style={{ color: '#6ee7b7' }} data-testid="gpio-in-pin-val">
              {isRunning || gpio ? formatHex32(syncedPinVal) : '—'}
            </div>
          </div>
          <div className="kv-card">
            <div className="kv-card-label">Synchronized Reg (GPIO_IN @ 0x0208)</div>
            <div className="kv-card-val" style={{ color: '#6ee7b7' }} data-testid="gpio-in-reg-val">
              {gpio ? formatHex32(gpioInReg) : '—'}
            </div>
          </div>
          <div className="kv-card">
            <div className="kv-card-label">Output Pin (gpio_out / gpio_oe)</div>
            <div className="kv-card-val" style={{ color: '#7dd3fc' }} data-testid="gpio-out-pin-val">
              {isRunning || gpio ? `${formatHex32(gpioOutPin)} / ${formatHex32(gpioOePin)}` : '—'}
            </div>
          </div>
        </div>

        {syncMismatch && (
          <div className="badge badge-warn" style={{ alignSelf: 'flex-start' }}>
            2-FF Sync Latency Active: gpio_in pin != GPIO_IN yet (step clocks to settle)
          </div>
        )}

        <form onSubmit={handleApply} style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <div className="field-grid">
            <div className="field">
              <label htmlFor="gpio-in-hex">Drive External gpio_in[31:0] (hex/dec)</label>
              <input
                id="gpio-in-hex"
                className="mono"
                type="text"
                value={inputHex}
                onChange={(e) => handleHexChange(e.target.value)}
                data-testid="gpio-in-hex-input"
              />
            </div>

            <div className="field">
              <label htmlFor="gpio-settle">Settle Clocks (2-FF sync needs &gt;= 2)</label>
              <input
                id="gpio-settle"
                type="number"
                min={0}
                max={1000}
                value={settleCycles}
                onChange={(e) => setSettleCycles(Math.max(0, Math.min(1000, Number(e.target.value) || 0)))}
                data-testid="gpio-settle-input"
              />
            </div>
          </div>

          <BitByteBank
            title="Interactive Input Pin Selector (gpio_in[31:0] — click bits to toggle before applying)"
            value={inputDraft}
            interactive
            onToggleBit={toggleDraftBit}
          />

          {localError && (
            <div className="error-banner" role="alert">
              <span>{localError}</span>
            </div>
          )}

          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <button
              type="submit"
              className="btn btn-primary"
              disabled={!isRunning || busy}
              data-testid="btn-apply-gpio-in"
            >
              Apply External gpio_in
            </button>
            <button
              type="button"
              className="btn btn-sm"
              onClick={() => {
                setInputDraft(0);
                setInputHex('0x00000000');
              }}
            >
              Clear Draft (0x0)
            </button>
            <button
              type="button"
              className="btn btn-sm"
              onClick={() => {
                setInputDraft(0xa5a55a5a);
                setInputHex('0xA5A55A5A');
              }}
            >
              Pattern 0xA5A55A5A
            </button>
          </div>
        </form>

        <BitByteBank
          title={`External Driven Outputs (gpio_out pin = ${formatHex32(gpioOutPin)} | GPIO_OUT reg = ${gpio ? formatHex32(gpio.registers.GPIO_OUT) : '—'})`}
          value={gpioOutPin}
          outStyle
        />

        <BitByteBank
          title={`Direction / Output Enable (gpio_oe pin = ${formatHex32(gpioOePin)}, 1=OUT, 0=IN/Hi-Z | SCRATCH = ${gpio ? formatHex32(gpio.registers.SCRATCH) : '—'})`}
          value={gpioOePin}
          outStyle
        />
      </div>
    </section>
  );
}
