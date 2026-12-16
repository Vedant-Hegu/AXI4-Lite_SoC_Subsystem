import { useState } from 'react';
import { Bell, BellOff, Eraser, RefreshCw, StepForward, Timer } from 'lucide-react';
import type { CounterConfigRequest, InterruptStatusResponse } from '../types/api';
import { formatHex32, parseUint32Input } from '../utils/format';

interface CounterInterruptPanelProps {
  interruptStatus: InterruptStatusResponse | null;
  irqPin: number;
  isRunning: boolean;
  busy: boolean;
  onConfigureCounter: (req: CounterConfigRequest) => Promise<void>;
  onStepCycles: (cycles: number) => Promise<void>;
  onClearStickyW1c: () => Promise<void>;
  onRefreshInterrupt: () => void;
}

export function CounterInterruptPanel({
  interruptStatus,
  irqPin,
  isRunning,
  busy,
  onConfigureCounter,
  onStepCycles,
  onClearStickyW1c,
  onRefreshInterrupt,
}: CounterInterruptPanelProps) {
  const [thresholdText, setThresholdText] = useState('0x00000004');
  const [enable, setEnable] = useState(true);
  const [autoReload, setAutoReload] = useState(false);
  const [irqEn, setIrqEn] = useState(true);
  const [softRst, setSoftRst] = useState(true);
  const [localError, setLocalError] = useState<string | null>(null);

  const handleApply = async (e: React.FormEvent) => {
    e.preventDefault();
    const parsed = parseUint32Input(thresholdText);
    if (!parsed.ok) {
      setLocalError(`Threshold: ${parsed.error}`);
      return;
    }
    setLocalError(null);
    await onConfigureCounter({
      threshold: formatHex32(parsed.value),
      enable,
      auto_reload: autoReload,
      irq_en: irqEn,
      soft_rst: softRst,
    });
  };

  const irqActive = (interruptStatus?.irq_out ?? irqPin) === 1;

  return (
    <section className="panel" data-testid="counter-panel">
      <div className="panel-header">
        <div>
          <h2 className="panel-title">
            <Timer size={15} />
            Counter & Interrupt Controller (ctrl_status_regs)
          </h2>
          <div className="panel-subtitle">THRESHOLD @ 0x0108, CTRL @ 0x0100, STATUS @ 0x0104, COUNT @ 0x010C</div>
        </div>

        <button
          type="button"
          className="btn btn-sm"
          onClick={onRefreshInterrupt}
          disabled={!isRunning || busy}
          data-testid="btn-refresh-irq"
        >
          <RefreshCw size={12} />
          Refresh Status
        </button>
      </div>

      <div className="panel-body">
        <div className="gpio-summary-grid">
          <div className="kv-card">
            <div className="kv-card-label">Live COUNT (0x010C)</div>
            <div className="kv-card-val" data-testid="counter-count-val">
              {interruptStatus ? `${interruptStatus.count} (${formatHex32(interruptStatus.count)})` : '—'}
            </div>
          </div>

          <div className="kv-card">
            <div className="kv-card-label">Match Count (STATUS[15:8])</div>
            <div className="kv-card-val" data-testid="counter-match-val">
              {interruptStatus ? `${interruptStatus.match_count}` : '—'}
            </div>
          </div>

          <div className="kv-card">
            <div className="kv-card-label">Top-Level irq_out</div>
            <div className="kv-card-val" data-testid="counter-irq-out-val">
              <span className={irqActive ? 'badge badge-err' : 'badge'}>
                {irqActive ? <Bell size={12} /> : <BellOff size={12} />}
                {irqActive ? 'IRQ ASSERTED (1)' : 'IDLE (0)'}
              </span>
            </div>
          </div>
        </div>

        <div className="status-pills">
          <span className={interruptStatus?.running ? 'badge badge-ok' : 'badge'} data-testid="counter-running-badge">
            RUNNING: {interruptStatus ? (interruptStatus.running ? '1' : '0') : '—'}
          </span>
          <span
            className={interruptStatus?.ovf_sticky ? 'badge badge-warn' : 'badge'}
            data-testid="counter-ovf-badge"
          >
            OVF_STICKY: {interruptStatus ? (interruptStatus.ovf_sticky ? '1' : '0') : '—'}
          </span>
          <span
            className={interruptStatus?.irq_pending ? 'badge badge-err' : 'badge'}
            data-testid="counter-pending-badge"
          >
            IRQ_PENDING: {interruptStatus ? (interruptStatus.irq_pending ? '1' : '0') : '—'}
          </span>
          {interruptStatus && (
            <span className="badge mono">STATUS_RAW: {formatHex32(interruptStatus.status_raw)}</span>
          )}
        </div>

        <form onSubmit={handleApply} style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <div className="field">
            <label htmlFor="counter-threshold">Threshold (32-bit hex or dec)</label>
            <input
              id="counter-threshold"
              className="mono"
              type="text"
              value={thresholdText}
              onChange={(e) => setThresholdText(e.target.value)}
              data-testid="counter-threshold-input"
            />
          </div>

          <div className="checkbox-row">
            <label className="checkbox-item">
              <input
                type="checkbox"
                checked={enable}
                onChange={(e) => setEnable(e.target.checked)}
                data-testid="counter-enable-chk"
              />
              ENABLE (CTRL[0])
            </label>
            <label className="checkbox-item">
              <input
                type="checkbox"
                checked={autoReload}
                onChange={(e) => setAutoReload(e.target.checked)}
                data-testid="counter-autoreload-chk"
              />
              AUTO_RELOAD (CTRL[1])
            </label>
            <label className="checkbox-item">
              <input
                type="checkbox"
                checked={irqEn}
                onChange={(e) => setIrqEn(e.target.checked)}
                data-testid="counter-irqen-chk"
              />
              IRQ_EN (CTRL[2])
            </label>
            <label className="checkbox-item">
              <input
                type="checkbox"
                checked={softRst}
                onChange={(e) => setSoftRst(e.target.checked)}
                data-testid="counter-softrst-chk"
              />
              SOFT_RST (CTRL[3])
            </label>
          </div>

          {localError && (
            <div className="error-banner" role="alert">
              <span>{localError}</span>
            </div>
          )}

          <div className="action-group">
            <button
              type="submit"
              className="btn btn-primary"
              disabled={!isRunning || busy}
              data-testid="btn-apply-counter"
            >
              Configure Counter
            </button>

            <button
              type="button"
              className="btn"
              onClick={() => void onStepCycles(1)}
              disabled={!isRunning || busy}
            >
              <StepForward size={12} />
              +1 clk
            </button>

            <button
              type="button"
              className="btn"
              onClick={() => void onStepCycles(5)}
              disabled={!isRunning || busy}
              data-testid="btn-counter-step5"
            >
              <StepForward size={12} />
              +5 clks
            </button>

            <button
              type="button"
              className="btn"
              onClick={() => void onClearStickyW1c()}
              disabled={!isRunning || busy}
              data-testid="btn-clear-w1c"
            >
              <Eraser size={12} />
              Clear OVF_STICKY (W1C)
            </button>
          </div>
        </form>
      </div>
    </section>
  );
}
