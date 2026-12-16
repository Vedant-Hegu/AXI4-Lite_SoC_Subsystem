import { useState } from 'react';
import {
  Activity,
  AlertTriangle,
  Cpu,
  Play,
  RefreshCw,
  RotateCcw,
  Square,
  StepForward,
  Wifi,
  WifiOff,
  X,
} from 'lucide-react';
import type { SimStatus, WsConnectionState } from '../types/api';
import { formatSimTime } from '../utils/format';

interface SimulationControlBarProps {
  status: SimStatus | null;
  backendReachable: boolean;
  wsState: WsConnectionState;
  busy: boolean;
  activeOpLabel: string | null;
  errorMessage: string | null;
  onDismissError: () => void;
  onStart: () => void;
  onStop: () => void;
  onReset: (cycles: number) => void;
  onStep: (cycles: number) => void;
  onRefreshAll: () => void;
  onReconnectWs: () => void;
}

export function SimulationControlBar({
  status,
  backendReachable,
  wsState,
  busy,
  activeOpLabel,
  errorMessage,
  onDismissError,
  onStart,
  onStop,
  onReset,
  onStep,
  onRefreshAll,
  onReconnectWs,
}: SimulationControlBarProps) {
  const [resetCycles, setResetCycles] = useState(4);
  const [stepCycles, setStepCycles] = useState(4);

  const simState = status?.state ?? 'STOPPED';
  const isRunning = simState === 'RUNNING';
  const isStarting = simState === 'STARTING';
  const irqHigh = (status?.pins.irq_out ?? 0) === 1;

  const stateBadgeClass =
    simState === 'RUNNING'
      ? 'badge badge-ok'
      : simState === 'ERROR'
        ? 'badge badge-err'
        : simState === 'STARTING'
          ? 'badge badge-warn'
          : 'badge';

  const wsBadgeClass =
    wsState === 'connected'
      ? 'badge badge-ok'
      : wsState === 'connecting' || wsState === 'reconnecting'
        ? 'badge badge-warn'
        : 'badge badge-err';

  const combinedError = errorMessage || status?.last_error || null;

  return (
    <header className="control-header">
      <div className="control-top-row">
        <div className="brand-block">
          <div className="brand-icon" aria-hidden="true">
            <Cpu size={18} />
          </div>
          <div>
            <h1 className="brand-title">AXI4-Lite SoC Explorer</h1>
            <div className="brand-sub">
              Persistent Cocotb + Icarus Verilog (axi4_lite_soc_top) Interactive Dashboard
            </div>
          </div>
        </div>

        <div className="status-pills">
          <span className={backendReachable ? 'badge badge-ok' : 'badge badge-err'} data-testid="backend-status">
            <Activity size={12} />
            API: {backendReachable ? 'Connected' : 'Disconnected'}
          </span>

          <span className={wsBadgeClass} data-testid="ws-status">
            {wsState === 'connected' ? <Wifi size={12} /> : <WifiOff size={12} />}
            WS: {wsState}
          </span>
          {wsState !== 'connected' && (
            <button type="button" className="btn btn-sm" onClick={onReconnectWs} disabled={busy}>
              Reconnect WS
            </button>
          )}

          <span className={stateBadgeClass} data-testid="sim-state-badge">
            SIM: {simState}
          </span>

          <span className={irqHigh ? 'badge badge-err' : 'badge'} data-testid="header-irq-badge">
            IRQ_OUT: {irqHigh ? '1 (ASSERTED)' : '0'}
          </span>

          {busy && activeOpLabel && (
            <span className="badge badge-accent" data-testid="busy-badge">
              Working: {activeOpLabel}...
            </span>
          )}
        </div>
      </div>

      <div className="control-bottom-row">
        <div className="metrics-row">
          <div className="metric-item">
            <span className="metric-label">Simulator PID</span>
            <span className="metric-val" data-testid="sim-pid">
              {status?.pid ?? '—'}
            </span>
          </div>
          <div className="metric-item">
            <span className="metric-label">Simulation Time</span>
            <span className="metric-val" data-testid="sim-time">
              {formatSimTime(status?.sim_time_ns)}
            </span>
          </div>
          <div className="metric-item">
            <span className="metric-label">AXI Transactions</span>
            <span className="metric-val" data-testid="sim-txn-count">
              {status?.txn_count ?? 0}
            </span>
          </div>
        </div>

        <div className="action-group">
          <button
            type="button"
            className="btn btn-ok"
            onClick={onStart}
            disabled={busy || isRunning || isStarting}
            data-testid="btn-start-sim"
          >
            <Play size={13} />
            Start Simulation
          </button>

          <button
            type="button"
            className="btn btn-danger"
            onClick={onStop}
            disabled={busy || (!isRunning && !isStarting)}
            data-testid="btn-stop-sim"
          >
            <Square size={13} />
            Stop
          </button>

          <div className="inline-input-group">
            <span>rst clk</span>
            <input
              type="number"
              min={1}
              max={1000}
              value={resetCycles}
              onChange={(e) => setResetCycles(Math.max(1, Math.min(1000, Number(e.target.value) || 4)))}
              aria-label="Reset clock cycles"
            />
          </div>
          <button
            type="button"
            className="btn"
            onClick={() => onReset(resetCycles)}
            disabled={busy || !isRunning}
            data-testid="btn-reset-sim"
          >
            <RotateCcw size={13} />
            Reset SoC
          </button>

          <div className="inline-input-group">
            <span>step</span>
            <input
              type="number"
              min={1}
              max={100000}
              value={stepCycles}
              onChange={(e) => setStepCycles(Math.max(1, Math.min(100000, Number(e.target.value) || 1)))}
              aria-label="Step clock cycles"
            />
          </div>
          <button
            type="button"
            className="btn"
            onClick={() => onStep(stepCycles)}
            disabled={busy || !isRunning}
            data-testid="btn-step-sim"
          >
            <StepForward size={13} />
            Step
          </button>

          <button
            type="button"
            className="btn"
            onClick={onRefreshAll}
            disabled={busy || !isRunning}
            data-testid="btn-refresh-all"
          >
            <RefreshCw size={13} />
            Refresh State
          </button>
        </div>
      </div>

      {combinedError && (
        <div className="error-banner" role="alert" data-testid="error-banner">
          <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
            <AlertTriangle size={15} />
            <span>{combinedError}</span>
          </div>
          {errorMessage && (
            <button type="button" className="btn btn-sm" onClick={onDismissError} aria-label="Dismiss error">
              <X size={12} />
            </button>
          )}
        </div>
      )}
    </header>
  );
}
