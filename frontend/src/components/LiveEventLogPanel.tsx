import { useMemo, useState } from 'react';
import { Radio, Trash2 } from 'lucide-react';
import type { LoggedWsEvent } from '../hooks/useEventSocket';
import type { WsConnectionState } from '../types/api';

interface LiveEventLogPanelProps {
  events: LoggedWsEvent[];
  wsState: WsConnectionState;
  onClear: () => void;
}

const EVENT_FILTERS = ['ALL', 'AXI', 'REGISTER', 'GPIO_IRQ', 'LIFECYCLE', 'ERROR'] as const;

function matchesFilter(evtName: string, filter: (typeof EVENT_FILTERS)[number]): boolean {
  if (filter === 'ALL') return true;
  if (filter === 'AXI') return evtName === 'axi_read' || evtName === 'axi_write';
  if (filter === 'REGISTER') return evtName === 'register_changed';
  if (filter === 'GPIO_IRQ') return evtName === 'gpio_changed' || evtName === 'interrupt_event';
  if (filter === 'LIFECYCLE') {
    return (
      evtName === 'status_snapshot' ||
      evtName === 'simulation_started' ||
      evtName === 'simulation_stopped' ||
      evtName === 'simulation_reset'
    );
  }
  return evtName === 'error' || evtName === 'timeout';
}

function eventBadgeClass(evtName: string): string {
  if (evtName === 'error' || evtName === 'timeout') return 'badge badge-err';
  if (evtName === 'interrupt_event') return 'badge badge-warn';
  if (evtName === 'simulation_started' || evtName === 'axi_write' || evtName === 'axi_read') {
    return 'badge badge-ok';
  }
  if (evtName === 'register_changed' || evtName === 'gpio_changed') return 'badge badge-accent';
  return 'badge';
}

export function LiveEventLogPanel({ events, wsState, onClear }: LiveEventLogPanelProps) {
  const [filter, setFilter] = useState<(typeof EVENT_FILTERS)[number]>('ALL');

  const filtered = useMemo(
    () => events.filter((e) => matchesFilter(e.event, filter)),
    [events, filter],
  );

  return (
    <section className="panel" data-testid="event-log-panel">
      <div className="panel-header">
        <div>
          <h2 className="panel-title">
            <Radio size={15} />
            Live Event Log (/ws/events, {filtered.length})
          </h2>
          <div className="panel-subtitle">Stream status: {wsState}</div>
        </div>

        <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6, alignItems: 'center' }}>
          <div className="filter-pills">
            {EVENT_FILTERS.map((f) => (
              <button
                key={f}
                type="button"
                className={`btn btn-sm filter-pill ${filter === f ? 'active' : ''}`}
                onClick={() => setFilter(f)}
              >
                {f}
              </button>
            ))}
          </div>

          <button
            type="button"
            className="btn btn-sm"
            onClick={onClear}
            disabled={events.length === 0}
            data-testid="btn-clear-events"
          >
            <Trash2 size={12} />
            Clear
          </button>
        </div>
      </div>

      <div className="panel-body">
        <div className="event-feed" data-testid="event-feed-list">
          {filtered.length === 0 ? (
            <div style={{ padding: 16, textAlign: 'center', color: 'var(--text-secondary)' }}>
              Waiting for WebSocket events from /ws/events...
            </div>
          ) : (
            filtered.map((evt) => (
              <div key={evt.id} className="event-row">
                <span style={{ color: 'var(--text-muted)' }}>{evt.receivedAt}</span>
                <span className={eventBadgeClass(evt.event)}>{evt.event}</span>
                <span style={{ color: 'var(--text-secondary)', wordBreak: 'break-word' }}>
                  {evt.sim_time_ns !== undefined ? `@${evt.sim_time_ns}ns ` : ''}
                  {JSON.stringify(evt.data)}
                </span>
              </div>
            ))
          )}
        </div>
      </div>
    </section>
  );
}
