import { useCallback, useEffect, useRef, useState } from 'react';
import { ApiError, socApi } from './api/client';
import { AxiTransactionPanel } from './components/AxiTransactionPanel';
import { CounterInterruptPanel } from './components/CounterInterruptPanel';
import { GpioPanel } from './components/GpioPanel';
import { LiveEventLogPanel } from './components/LiveEventLogPanel';
import { RegisterExplorerPanel } from './components/RegisterExplorerPanel';
import { SimulationControlBar } from './components/SimulationControlBar';
import { TransactionHistoryPanel } from './components/TransactionHistoryPanel';
import { useEventSocket } from './hooks/useEventSocket';
import type {
  AXIReadRequest,
  AXIWriteRequest,
  CounterConfigRequest,
  GpioResponse,
  InterruptStatusResponse,
  RegisterEntry,
  SimStatus,
  TransactionRecord,
  WsEventMessage,
} from './types/api';

const MAX_HISTORY = 150;

export function App() {
  const [status, setStatus] = useState<SimStatus | null>(null);
  const [backendReachable, setBackendReachable] = useState<boolean>(true);
  const [registers, setRegisters] = useState<RegisterEntry[]>([]);
  const [gpio, setGpio] = useState<GpioResponse | null>(null);
  const [interruptStatus, setInterruptStatus] = useState<InterruptStatusResponse | null>(null);
  const [history, setHistory] = useState<TransactionRecord[]>([]);
  const [lastTxn, setLastTxn] = useState<TransactionRecord | null>(null);
  const [activeOpLabel, setActiveOpLabel] = useState<string | null>(null);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const [axiSelection, setAxiSelection] = useState<{
    address: string;
    data?: string;
    mode?: 'READ' | 'WRITE';
    key: number;
  } | null>(null);

  const opLockRef = useRef(false);
  const txnSeqRef = useRef(1);
  const wasReachableRef = useRef(true);

  const formatError = (err: unknown): string => {
    if (err instanceof ApiError) {
      return err.status > 0 ? `HTTP ${err.status}: ${err.detail}` : err.detail;
    }
    return err instanceof Error ? err.message : String(err);
  };

  const refreshLiveStateSequential = useCallback(async () => {
    const [regsRes, gpioRes, irqRes] = [
      await socApi.getRegisters(),
      await socApi.getGpio(),
      await socApi.getInterruptStatus(),
    ];
    setRegisters(regsRes.registers);
    setStatus(regsRes.status);
    setGpio(gpioRes);
    setInterruptStatus(irqRes);
  }, []);

  const runExclusiveOp = useCallback(
    async (label: string, task: () => Promise<void>) => {
      if (opLockRef.current) return;
      opLockRef.current = true;
      setActiveOpLabel(label);
      setErrorMessage(null);
      try {
        await task();
        setBackendReachable(true);
        wasReachableRef.current = true;
      } catch (err) {
        if (err instanceof ApiError && err.status === 0) {
          setBackendReachable(false);
          wasReachableRef.current = false;
        }
        setErrorMessage(formatError(err));
      } finally {
        opLockRef.current = false;
        setActiveOpLabel(null);
      }
    },
    [],
  );

  const fetchStatusHeartbeat = useCallback(async () => {
    try {
      const nextStatus = await socApi.getStatus();
      setStatus(nextStatus);
      const reconnected = !wasReachableRef.current;
      setBackendReachable(true);
      wasReachableRef.current = true;

      if (nextStatus.state === 'STOPPED') {
        setRegisters([]);
        setGpio(null);
        setInterruptStatus(null);
      } else if (reconnected && nextStatus.state === 'RUNNING' && !opLockRef.current) {
        void runExclusiveOp('Sync on reconnect', refreshLiveStateSequential);
      }
    } catch (err) {
      if (err instanceof ApiError && err.status === 0) {
        setBackendReachable(false);
        wasReachableRef.current = false;
      }
    }
  }, [refreshLiveStateSequential, runExclusiveOp]);

  useEffect(() => {
    void (async () => {
      try {
        const s = await socApi.getStatus();
        setStatus(s);
        setBackendReachable(true);
        wasReachableRef.current = true;
        if (s.state === 'RUNNING') {
          await runExclusiveOp('Load live SoC state', refreshLiveStateSequential);
        }
      } catch (err) {
        setBackendReachable(false);
        wasReachableRef.current = false;
        setErrorMessage(formatError(err));
      }
    })();

    const id = window.setInterval(() => {
      void fetchStatusHeartbeat();
    }, 2500);
    return () => window.clearInterval(id);
  }, [fetchStatusHeartbeat, refreshLiveStateSequential, runExclusiveOp]);

  const handleWsEvent = useCallback((msg: WsEventMessage) => {
    if (msg.event === 'status_snapshot') {
      const snap = msg.data as unknown as SimStatus;
      if (snap && snap.state) {
        setStatus(snap);
        setBackendReachable(true);
      }
      return;
    }

    if (msg.event === 'simulation_stopped') {
      setStatus((prev) => (prev ? { ...prev, state: 'STOPPED', alive: false, pid: null } : prev));
      setRegisters([]);
      setGpio(null);
      setInterruptStatus(null);
    } else if (msg.event === 'error' || msg.event === 'timeout') {
      const errText = typeof msg.data?.error === 'string' ? msg.data.error : 'Simulation error';
      setErrorMessage(errText);
    }
  }, []);

  const { wsState, events, clearEvents, reconnect: reconnectWs } = useEventSocket(handleWsEvent);

  const handleStart = () =>
    void runExclusiveOp('Starting simulation', async () => {
      const s = await socApi.startSimulation();
      setStatus(s);
      await refreshLiveStateSequential();
    });

  const handleStop = () =>
    void runExclusiveOp('Stopping simulation', async () => {
      const s = await socApi.stopSimulation();
      setStatus(s);
      setRegisters([]);
      setGpio(null);
      setInterruptStatus(null);
    });

  const handleReset = (cycles: number) =>
    void runExclusiveOp('Resetting SoC', async () => {
      await socApi.resetSoc(cycles);
      await refreshLiveStateSequential();
    });

  const handleStep = (cycles: number) =>
    runExclusiveOp(`Stepping ${cycles} clocks`, async () => {
      await socApi.stepCycles(cycles);
      await refreshLiveStateSequential();
    });

  const handleRefreshAll = () =>
    void runExclusiveOp('Refreshing registers & peripherals', refreshLiveStateSequential);

  const handleAxiRead = (req: AXIReadRequest) =>
    runExclusiveOp('AXI Read', async () => {
      const res = await socApi.axiRead(req);
      const record: TransactionRecord = {
        id: txnSeqRef.current++,
        direction: 'READ',
        addr: res.addr,
        hex_address: res.hex_address,
        register: res.register,
        data: res.data,
        hex_data: res.hex_data,
        ready_delay: req.rready_delay ?? 0,
        resp: res.rresp,
        resp_name: res.rresp_name,
        cycles: res.cycles,
        sim_time_ns: res.sim_time_ns,
        wall_time: new Date().toLocaleTimeString(),
      };
      setLastTxn(record);
      setHistory((prev) => [record, ...prev].slice(0, MAX_HISTORY));
      await refreshLiveStateSequential();
    });

  const handleAxiWrite = (req: AXIWriteRequest) =>
    runExclusiveOp('AXI Write', async () => {
      const res = await socApi.axiWrite(req);
      const record: TransactionRecord = {
        id: txnSeqRef.current++,
        direction: 'WRITE',
        addr: res.addr,
        hex_address: res.hex_address,
        register: res.register,
        data: res.data,
        hex_data: res.hex_data,
        wstrb: res.wstrb,
        aw_w_skew: res.aw_w_skew,
        ready_delay: req.bready_delay ?? 0,
        resp: res.bresp,
        resp_name: res.bresp_name,
        cycles: res.cycles,
        sim_time_ns: res.sim_time_ns,
        wall_time: new Date().toLocaleTimeString(),
      };
      setLastTxn(record);
      setHistory((prev) => [record, ...prev].slice(0, MAX_HISTORY));
      await refreshLiveStateSequential();
    });

  const handleApplyGpioInputs = (value: string, settleCycles: number) =>
    runExclusiveOp('Applying GPIO inputs', async () => {
      await socApi.setGpioInputs(value, settleCycles);
      await refreshLiveStateSequential();
    });

  const handleConfigureCounter = (req: CounterConfigRequest) =>
    runExclusiveOp('Configuring counter', async () => {
      await socApi.configureCounter(req);
      await refreshLiveStateSequential();
    });

  const handleClearW1c = () =>
    runExclusiveOp('Clearing OVF_STICKY (W1C)', async () => {
      const res = await socApi.axiWrite({
        address: '0x00000104',
        data: '0x00000002',
        wstrb: 0x1,
      });
      const record: TransactionRecord = {
        id: txnSeqRef.current++,
        direction: 'WRITE',
        addr: res.addr,
        hex_address: res.hex_address,
        register: res.register,
        data: res.data,
        hex_data: res.hex_data,
        wstrb: res.wstrb,
        aw_w_skew: res.aw_w_skew,
        ready_delay: 0,
        resp: res.bresp,
        resp_name: res.bresp_name,
        cycles: res.cycles,
        sim_time_ns: res.sim_time_ns,
        wall_time: new Date().toLocaleTimeString(),
      };
      setLastTxn(record);
      setHistory((prev) => [record, ...prev].slice(0, MAX_HISTORY));
      await refreshLiveStateSequential();
    });

  const isRunning = status?.state === 'RUNNING';
  const busy = activeOpLabel !== null;

  return (
    <div className="app-shell">
      <SimulationControlBar
        status={status}
        backendReachable={backendReachable}
        wsState={wsState}
        busy={busy}
        activeOpLabel={activeOpLabel}
        errorMessage={errorMessage}
        onDismissError={() => setErrorMessage(null)}
        onStart={handleStart}
        onStop={handleStop}
        onReset={handleReset}
        onStep={handleStep}
        onRefreshAll={handleRefreshAll}
        onReconnectWs={reconnectWs}
      />

      <div className="dashboard-grid-top">
        <AxiTransactionPanel
          isRunning={isRunning}
          busy={busy}
          externalSelection={axiSelection}
          lastTransaction={lastTxn}
          onExecuteRead={handleAxiRead}
          onExecuteWrite={handleAxiWrite}
        />

        <RegisterExplorerPanel
          registers={registers}
          isRunning={isRunning}
          busy={busy}
          onRefresh={handleRefreshAll}
          onSelectRegister={(reg) =>
            setAxiSelection({
              address: reg.hex_address,
              data: reg.hex_value,
              mode: reg.access === 'RO' ? 'READ' : 'WRITE',
              key: Date.now(),
            })
          }
        />
      </div>

      <div className="dashboard-grid-mid">
        <GpioPanel
          gpio={gpio}
          livePins={status?.pins ?? null}
          isRunning={isRunning}
          busy={busy}
          onApplyInputs={handleApplyGpioInputs}
          onRefreshGpio={() =>
            void runExclusiveOp('Refreshing GPIO', async () => {
              const g = await socApi.getGpio();
              setGpio(g);
              const s = await socApi.getStatus();
              setStatus(s);
            })
          }
        />

        <CounterInterruptPanel
          interruptStatus={interruptStatus}
          irqPin={status?.pins.irq_out ?? 0}
          isRunning={isRunning}
          busy={busy}
          onConfigureCounter={handleConfigureCounter}
          onStepCycles={handleStep}
          onClearStickyW1c={handleClearW1c}
          onRefreshInterrupt={() =>
            void runExclusiveOp('Refreshing Interrupt/Counter', async () => {
              const irq = await socApi.getInterruptStatus();
              setInterruptStatus(irq);
              const s = await socApi.getStatus();
              setStatus(s);
            })
          }
        />
      </div>

      <div className="dashboard-grid-bottom">
        <TransactionHistoryPanel
          history={history}
          onClear={() => setHistory([])}
          onReplayItem={(item) =>
            setAxiSelection({
              address: item.hex_address,
              data: item.hex_data,
              mode: item.direction,
              key: Date.now(),
            })
          }
        />

        <LiveEventLogPanel events={events} wsState={wsState} onClear={clearEvents} />
      </div>
    </div>
  );
}

export default App;
