import type {
  AXIReadRequest,
  AXIReadResponse,
  AXIWriteRequest,
  AXIWriteResponse,
  CounterConfigRequest,
  CounterConfigResponse,
  GpioResponse,
  InterruptStatusResponse,
  PinsSnapshot,
  RegistersResponse,
  ResetResponse,
  SimStatus,
  StepResponse,
} from '../types/api';

const API_BASE = (import.meta.env.VITE_API_BASE as string | undefined)?.replace(/\/+$/, '') || '';

export class ApiError extends Error {
  status: number;
  detail: string;

  constructor(status: number, detail: string) {
    super(detail);
    this.name = 'ApiError';
    this.status = status;
    this.detail = detail;
  }
}

async function requestJson<T>(path: string, init?: RequestInit): Promise<T> {
  let response: Response;
  try {
    response = await fetch(`${API_BASE}${path}`, {
      ...init,
      headers: {
        'Content-Type': 'application/json',
        ...(init?.headers ?? {}),
      },
    });
  } catch (err) {
    const message = err instanceof Error ? err.message : 'Network connection failed';
    throw new ApiError(0, `Backend unreachable: ${message}`);
  }

  let body: unknown = null;
  try {
    body = await response.json();
  } catch {
    body = null;
  }

  if (!response.ok) {
    const detail =
      body && typeof body === 'object' && 'detail' in body && typeof (body as { detail: unknown }).detail === 'string'
        ? (body as { detail: string }).detail
        : `HTTP ${response.status} ${response.statusText}`;
    throw new ApiError(response.status, detail);
  }

  return body as T;
}

export const socApi = {
  getStatus(): Promise<SimStatus> {
    return requestJson<SimStatus>('/api/status');
  },
  startSimulation(): Promise<SimStatus> {
    return requestJson<SimStatus>('/api/simulation/start', { method: 'POST' });
  },
  stopSimulation(): Promise<SimStatus> {
    return requestJson<SimStatus>('/api/simulation/stop', { method: 'POST' });
  },
  resetSoc(cycles = 4): Promise<ResetResponse> {
    return requestJson<ResetResponse>('/api/simulation/reset', {
      method: 'POST',
      body: JSON.stringify({ cycles }),
    });
  },
  stepCycles(cycles = 1): Promise<StepResponse> {
    return requestJson<StepResponse>('/api/simulation/step', {
      method: 'POST',
      body: JSON.stringify({ cycles }),
    });
  },
  axiRead(req: AXIReadRequest): Promise<AXIReadResponse> {
    return requestJson<AXIReadResponse>('/api/axi/read', {
      method: 'POST',
      body: JSON.stringify(req),
    });
  },
  axiWrite(req: AXIWriteRequest): Promise<AXIWriteResponse> {
    return requestJson<AXIWriteResponse>('/api/axi/write', {
      method: 'POST',
      body: JSON.stringify(req),
    });
  },
  getRegisters(): Promise<RegistersResponse> {
    return requestJson<RegistersResponse>('/api/registers');
  },
  getGpio(): Promise<GpioResponse> {
    return requestJson<GpioResponse>('/api/gpio');
  },
  setGpioInputs(value: string | number, settleCycles = 2): Promise<PinsSnapshot> {
    return requestJson<PinsSnapshot>('/api/gpio/inputs', {
      method: 'POST',
      body: JSON.stringify({ value, settle_cycles: settleCycles }),
    });
  },
  configureCounter(req: CounterConfigRequest): Promise<CounterConfigResponse> {
    return requestJson<CounterConfigResponse>('/api/counter/configure', {
      method: 'POST',
      body: JSON.stringify(req),
    });
  },
  getInterruptStatus(): Promise<InterruptStatusResponse> {
    return requestJson<InterruptStatusResponse>('/api/interrupt');
  },
};

export function buildEventsWsUrl(): string {
  const customBase = (import.meta.env.VITE_API_BASE as string | undefined)?.trim();
  if (customBase) {
    const clean = customBase.replace(/\/+$/, '').replace(/^http/i, 'ws');
    return `${clean}/ws/events`;
  }
  const proto = window.location.protocol === 'https:' ? 'wss:' : 'ws:';
  return `${proto}//${window.location.host}/ws/events`;
}
