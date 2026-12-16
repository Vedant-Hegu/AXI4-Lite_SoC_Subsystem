import { History, Trash2 } from 'lucide-react';
import type { TransactionRecord } from '../types/api';
import { respTone } from '../utils/format';

interface TransactionHistoryPanelProps {
  history: TransactionRecord[];
  onClear: () => void;
  onReplayItem?: (item: TransactionRecord) => void;
}

export function TransactionHistoryPanel({
  history,
  onClear,
  onReplayItem,
}: TransactionHistoryPanelProps) {
  return (
    <section className="panel" data-testid="history-panel">
      <div className="panel-header">
        <div>
          <h2 className="panel-title">
            <History size={15} />
            Transaction History ({history.length})
          </h2>
          <div className="panel-subtitle">Completed AXI4-Lite read/write transfers with cycles & sim time</div>
        </div>
        <button
          type="button"
          className="btn btn-sm"
          onClick={onClear}
          disabled={history.length === 0}
          data-testid="btn-clear-history"
        >
          <Trash2 size={12} />
          Clear
        </button>
      </div>

      <div className="table-scroll" style={{ maxHeight: 320 }}>
        {history.length === 0 ? (
          <div style={{ padding: 20, textAlign: 'center', color: 'var(--text-secondary)' }}>
            No AXI transactions executed yet in this session.
          </div>
        ) : (
          <table>
            <thead>
              <tr>
                <th>#</th>
                <th>Type</th>
                <th>Address</th>
                <th>Data</th>
                <th>Params</th>
                <th>Resp</th>
                <th>Cycles</th>
                <th>Sim Time</th>
                <th>Wall</th>
              </tr>
            </thead>
            <tbody>
              {history.map((item) => (
                <tr
                  key={item.id}
                  onClick={() => onReplayItem?.(item)}
                  style={{ cursor: onReplayItem ? 'pointer' : 'default' }}
                  title={onReplayItem ? 'Click to load into AXI Driver' : undefined}
                >
                  <td className="mono">{item.id}</td>
                  <td>
                    <span className={item.direction === 'WRITE' ? 'badge badge-accent' : 'badge'}>
                      {item.direction}
                    </span>
                  </td>
                  <td className="mono">
                    {item.hex_address}
                    {item.register ? ` (${item.register})` : ''}
                  </td>
                  <td className="mono">{item.hex_data}</td>
                  <td className="mono" style={{ fontSize: 11, color: 'var(--text-secondary)' }}>
                    {item.direction === 'WRITE'
                      ? `strb=0x${(item.wstrb ?? 0xf).toString(16).toUpperCase()} skew=${item.aw_w_skew ?? 0} bdel=${item.ready_delay ?? 0}`
                      : `rdel=${item.ready_delay ?? 0}`}
                  </td>
                  <td>
                    <span className={`badge badge-${respTone(item.resp_name)}`}>{item.resp_name}</span>
                  </td>
                  <td className="mono">{item.cycles}</td>
                  <td className="mono">{item.sim_time_ns} ns</td>
                  <td className="mono" style={{ color: 'var(--text-muted)' }}>
                    {item.wall_time}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </section>
  );
}
