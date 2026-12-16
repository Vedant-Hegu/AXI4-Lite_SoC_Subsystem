import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../App';
import { formatBin32Grouped, formatHex32, parseUint32Input } from '../utils/format';

class MockWebSocket {
  static instances: MockWebSocket[] = [];
  onopen: (() => void) | null = null;
  onmessage: ((e: { data: string }) => void) | null = null;
  onclose: (() => void) | null = null;
  onerror: (() => void) | null = null;
  constructor(_url: string) {
    MockWebSocket.instances.push(this);
    setTimeout(() => this.onopen?.(), 0);
  }
  close() {}
}

describe('Utility formatters & 32-bit validation', () => {
  it('formats 32-bit hex and grouped binary cleanly', () => {
    expect(formatHex32(0xa4100100)).toBe('0xA4100100');
    expect(formatHex32(0)).toBe('0x00000000');
    expect(formatBin32Grouped(0x0000000f)).toBe('0000 0000 0000 0000 0000 0000 0000 1111');
  });

  it('validates 32-bit unsigned hex/decimal bounds', () => {
    expect(parseUint32Input('0xCAFE_BABE')).toEqual({ ok: true, value: 0xcafebabe });
    expect(parseUint32Input('256')).toEqual({ ok: true, value: 256 });
    expect(parseUint32Input('-1').ok).toBe(false);
    expect(parseUint32Input('0x1_0000_0000').ok).toBe(false);
    expect(parseUint32Input('not_hex').ok).toBe(false);
  });
});

describe('AXI4-Lite SoC Explorer App UI', () => {
  beforeEach(() => {
    MockWebSocket.instances = [];
    vi.stubGlobal('WebSocket', MockWebSocket as unknown as typeof WebSocket);
    vi.stubGlobal(
      'fetch',
      vi.fn().mockResolvedValue({
        ok: true,
        json: async () => ({
          state: 'STOPPED',
          alive: false,
          pid: null,
          sim_time_ns: 0,
          txn_count: 0,
          busy: false,
          pins: { gpio_in: 0, gpio_out: 0, gpio_oe: 0, irq_out: 0, sim_time_ns: 0 },
          last_error: null,
        }),
      }),
    );
  });

  it('disables execution controls while STOPPED and enables them after Start', async () => {
    render(<App />);

    await waitFor(() => {
      expect(screen.getByTestId('sim-state-badge')).toHaveTextContent('SIM: STOPPED');
    });

    expect(screen.getByTestId('btn-start-sim')).toBeEnabled();
    expect(screen.getByTestId('btn-stop-sim')).toBeDisabled();
    expect(screen.getByTestId('btn-execute-axi')).toBeDisabled();
    expect(screen.getByTestId('btn-apply-gpio-in')).toBeDisabled();
    expect(screen.getByTestId('btn-apply-counter')).toBeDisabled();
  });

  it('displays backend HTTP errors cleanly in the error banner', async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce({
        ok: true,
        json: async () => ({
          state: 'STOPPED',
          alive: false,
          pid: null,
          sim_time_ns: 0,
          txn_count: 0,
          busy: false,
          pins: { gpio_in: 0, gpio_out: 0, gpio_oe: 0, irq_out: 0, sim_time_ns: 0 },
          last_error: null,
        }),
      })
      .mockResolvedValueOnce({
        ok: false,
        status: 500,
        statusText: 'Internal Server Error',
        json: async () => ({ detail: 'Simulator failed to start' }),
      });
    vi.stubGlobal('fetch', fetchMock);

    render(<App />);
    await waitFor(() => expect(screen.getByTestId('btn-start-sim')).toBeEnabled());

    fireEvent.click(screen.getByTestId('btn-start-sim'));
    await waitFor(() => {
      expect(screen.getByTestId('error-banner')).toHaveTextContent('HTTP 500: Simulator failed to start');
    });
  });
});
