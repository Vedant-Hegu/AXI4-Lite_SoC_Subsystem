export type SimState = 'STOPPED' | 'STARTING' | 'RUNNING' | 'ERROR';

export interface PinsSnapshot {
  gpio_in: number;
  gpio_out: number;
  gpio_oe: number;
  irq_out: number;
  sim_time_ns: number;
}

export interface SimStatus {
  state: SimState;
  alive: boolean;
  pid: number | null;
  sim_time_ns: number;
  txn_count: number;
  busy: boolean;
  pins: PinsSnapshot;
  last_error: string | null;
}

export interface ResetResponse {
  ok: boolean;
  cycles: number;
  pins: PinsSnapshot;
}

export interface StepResponse {
  ok: boolean;
  cycles: number;
  pins: PinsSnapshot;
}

export interface AXIReadRequest {
  address: string | number;
  rready_delay?: number;
  timeout_cycles?: number;
  prot?: number;
}

export interface AXIReadResponse {
  addr: number;
  data: number;
  rresp: number;
  rresp_name: string;
  cycles: number;
  sim_time_ns: number;
  register: string | null;
  hex_address: string;
  hex_data: string;
}

export interface AXIWriteRequest {
  address: string | number;
  data: string | number;
  wstrb?: number;
  aw_w_skew?: number;
  bready_delay?: number;
  timeout_cycles?: number;
  prot?: number;
}

export interface AXIWriteResponse {
  addr: number;
  data: number;
  wstrb: number;
  bresp: number;
  bresp_name: string;
  cycles: number;
  aw_w_skew: number;
  sim_time_ns: number;
  register: string | null;
  hex_address: string;
  hex_data: string;
}

export interface RegisterEntry {
  address: number;
  hex_address: string;
  name: string;
  peripheral: string;
  access: string;
  value: number;
  hex_value: string;
  rresp: number;
  rresp_name: string;
}

export interface RegistersResponse {
  count: number;
  registers: RegisterEntry[];
  status: SimStatus;
}

export interface GpioResponse {
  gpio_out_pin: number;
  gpio_oe_pin: number;
  gpio_in_pin: number;
  registers: {
    GPIO_OUT: number;
    GPIO_OE: number;
    GPIO_IN: number;
    SCRATCH: number;
  };
  sim_time_ns: number;
}

export interface CounterConfigRequest {
  threshold: string | number;
  enable: boolean;
  auto_reload: boolean;
  irq_en: boolean;
  soft_rst: boolean;
}

export interface CounterConfigResponse {
  threshold: number;
  ctrl: number;
  threshold_bresp: string;
  ctrl_bresp: string;
  irq_out: number;
  sim_time_ns: number;
}

export interface InterruptStatusResponse {
  irq_out: number;
  status_raw: number;
  running: boolean;
  ovf_sticky: boolean;
  irq_pending: boolean;
  match_count: number;
  count: number;
  sim_time_ns: number;
}

export interface WsEventMessage {
  event: string;
  timestamp?: number;
  state?: SimState;
  sim_time_ns?: number;
  data: Record<string, unknown>;
}

export interface TransactionRecord {
  id: number;
  direction: 'READ' | 'WRITE';
  addr: number;
  hex_address: string;
  register: string | null;
  data: number;
  hex_data: string;
  wstrb?: number;
  aw_w_skew?: number;
  ready_delay?: number;
  resp: number;
  resp_name: string;
  cycles: number;
  sim_time_ns: number;
  wall_time: string;
}

export type WsConnectionState = 'connecting' | 'connected' | 'disconnected' | 'reconnecting';
