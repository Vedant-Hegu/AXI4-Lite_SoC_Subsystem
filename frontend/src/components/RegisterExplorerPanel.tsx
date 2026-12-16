import { useState } from 'react';
import { Database, RefreshCw } from 'lucide-react';
import type { RegisterEntry } from '../types/api';
import { formatBin32Grouped, formatHex32 } from '../utils/format';

interface RegisterExplorerPanelProps {
  registers: RegisterEntry[];
  isRunning: boolean;
  busy: boolean;
  onRefresh: () => void;
  onSelectRegister: (reg: RegisterEntry) => void;
}

const PERIPH_FILTERS = ['ALL', 'reg_bank', 'ctrl_status_regs', 'gpio_periph'] as const;

export function RegisterExplorerPanel({
  registers,
  isRunning,
  busy,
  onRefresh,
  onSelectRegister,
}: RegisterExplorerPanelProps) {
  const [filter, setFilter] = useState<(typeof PERIPH_FILTERS)[number]>('ALL');

  const visibleRegisters =
    filter === 'ALL' ? registers : registers.filter((r) => r.peripheral === filter);

  return (
    <section className="panel" data-testid="register-explorer-panel">
      <div className="panel-header">
        <div>
          <h2 className="panel-title">
            <Database size={15} />
            Register Explorer ({registers.length}/17)
          </h2>
          <div className="panel-subtitle">Live AXI readback across Slots 0, 1, and 2</div>
        </div>

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, alignItems: 'center' }}>
          <div className="filter-pills">
            {PERIPH_FILTERS.map((f) => (
              <button
                key={f}
                type="button"
                className={`btn btn-sm filter-pill ${filter === f ? 'active' : ''}`}
                onClick={() => setFilter(f)}
              >
                {f === 'ALL' ? 'All Slots' : f}
              </button>
            ))}
          </div>

          <button
            type="button"
            className="btn btn-sm"
            onClick={onRefresh}
            disabled={!isRunning || busy}
            data-testid="btn-refresh-registers"
          >
            <RefreshCw size={12} />
            Refresh
          </button>
        </div>
      </div>

      <div className="table-scroll">
        {registers.length === 0 ? (
          <div style={{ padding: 24, textAlign: 'center', color: 'var(--text-secondary)' }}>
            {isRunning
              ? 'No register snapshot loaded yet. Click Refresh to query all 17 registers from the simulator.'
              : 'Start the simulation to inspect live hardware register values.'}
          </div>
        ) : (
          <table>
            <thead>
              <tr>
                <th>Name</th>
                <th>Address</th>
                <th>Peripheral</th>
                <th>Access</th>
                <th>Hex Value</th>
                <th>Binary (31:0)</th>
                <th>Action</th>
              </tr>
            </thead>
            <tbody>
              {visibleRegisters.map((reg) => {
                const accessClass =
                  reg.access === 'RW' ? 'badge badge-accent' : reg.access.includes('W1C') ? 'badge badge-warn' : 'badge';
                return (
                  <tr key={reg.address} data-testid={`reg-row-${reg.name}`}>
                    <td className="mono" style={{ fontWeight: 600 }}>
                      {reg.name}
                    </td>
                    <td className="mono">{reg.hex_address || formatHex32(reg.address)}</td>
                    <td style={{ color: 'var(--text-secondary)' }}>{reg.peripheral}</td>
                    <td>
                      <span className={accessClass}>{reg.access}</span>
                    </td>
                    <td className="mono" data-testid={`reg-val-${reg.name}`}>
                      {reg.hex_value || formatHex32(reg.value)}
                    </td>
                    <td className="bin-text">{formatBin32Grouped(reg.value)}</td>
                    <td>
                      <button
                        type="button"
                        className="btn btn-sm"
                        onClick={() => onSelectRegister(reg)}
                        title="Load register into AXI Transaction Panel"
                      >
                        Load
                      </button>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        )}
      </div>
    </section>
  );
}
