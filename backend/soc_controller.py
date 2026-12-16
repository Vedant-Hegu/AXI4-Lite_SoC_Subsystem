"""Persistent simulation controller and memory-map service for AXI4-Lite SoC Explorer."""

from __future__ import annotations

import asyncio
import atexit
import json
import os
import queue
import subprocess
import sys
import threading
import time
from collections import deque
from pathlib import Path
from typing import Any

import cocotb_tools.config as cocotb_cfg
import find_libpython
from cocotb_tools.runner import get_runner

RPC_PREFIX = "@@RPC@@"

REGISTER_MAP: tuple[dict[str, Any], ...] = (
    *[
        {
            "address": i * 4,
            "name": f"RB{i}",
            "peripheral": "reg_bank",
            "access": "RW",
        }
        for i in range(8)
    ],
    {"address": 0x00000100, "name": "CTRL", "peripheral": "ctrl_status_regs", "access": "RW"},
    {"address": 0x00000104, "name": "STATUS", "peripheral": "ctrl_status_regs", "access": "RO/W1C"},
    {"address": 0x00000108, "name": "THRESHOLD", "peripheral": "ctrl_status_regs", "access": "RW"},
    {"address": 0x0000010C, "name": "COUNT", "peripheral": "ctrl_status_regs", "access": "RO"},
    {"address": 0x00000110, "name": "PERIPH_ID", "peripheral": "ctrl_status_regs", "access": "RO"},
    {"address": 0x00000200, "name": "GPIO_OUT", "peripheral": "gpio_periph", "access": "RW"},
    {"address": 0x00000204, "name": "GPIO_OE", "peripheral": "gpio_periph", "access": "RW"},
    {"address": 0x00000208, "name": "GPIO_IN", "peripheral": "gpio_periph", "access": "RO"},
    {"address": 0x0000020C, "name": "SCRATCH", "peripheral": "gpio_periph", "access": "RW"},
)

REG_BY_ADDR: dict[int, dict[str, Any]] = {r["address"]: r for r in REGISTER_MAP}


class ExplorerError(Exception):
    """Base error for simulation controller operations."""


class ValidationError(ExplorerError):
    """Raised when an input address, data value, or parameter is invalid."""


class SimulationNotRunningError(ExplorerError):
    """Raised when an operation requires an active simulation."""


class SimulationAlreadyRunningError(ExplorerError):
    """Raised when attempting to start an already running simulation."""


class ConcurrentCommandError(ExplorerError):
    """Raised when a command arrives while another simulator command is in flight."""


class SimulationTimeoutError(ExplorerError):
    """Raised when the simulator subprocess fails to respond before timeout."""


class SimulationCrashError(ExplorerError):
    """Raised when the simulator subprocess exits unexpectedly."""


def _validate_u32(val: Any, name: str) -> int:
    if isinstance(val, bool) or not isinstance(val, int):
        raise ValidationError(f"{name} must be an integer, got {type(val).__name__}")
    if val < 0 or val > 0xFFFFFFFF:
        raise ValidationError(f"{name} out of 32-bit unsigned range [0, 0xFFFFFFFF]: {val}")
    return val


def _validate_int_range(val: Any, name: str, lo: int, hi: int) -> int:
    if isinstance(val, bool) or not isinstance(val, int):
        raise ValidationError(f"{name} must be an integer, got {type(val).__name__}")
    if val < lo or val > hi:
        raise ValidationError(f"{name} must be in range [{lo}, {hi}], got {val}")
    return val


class AXI4LiteSoCController:
    """Thread-safe controller managing a persistent Cocotb + Icarus Verilog SoC process."""

    def __init__(
        self,
        project_root: Path | None = None,
        build_dir: Path | None = None,
        rpc_timeout_s: float = 5.0,
    ) -> None:
        self.project_root = (
            Path(project_root) if project_root is not None else Path(__file__).resolve().parent.parent
        )
        self.build_dir = (
            Path(build_dir) if build_dir is not None else self.project_root / "sim" / "explorer_build"
        )
        self.rpc_timeout_s = float(rpc_timeout_s)

        self._cmd_lock = threading.Lock()
        self._state_lock = threading.Lock()
        self._sub_lock = threading.Lock()

        self._proc: subprocess.Popen[str] | None = None
        self._reader_thread: threading.Thread | None = None
        self._resp_q: queue.Queue[dict[str, Any]] = queue.Queue()
        self._log_tail: deque[str] = deque(maxlen=100)

        self._state: str = "STOPPED"
        self._last_error: str | None = None
        self._req_seq: int = 0
        self._txn_count: int = 0
        self._pins: dict[str, Any] = {
            "gpio_in": 0,
            "gpio_out": 0,
            "gpio_oe": 0,
            "irq_out": 0,
            "sim_time_ns": 0.0,
        }

        self._subscribers: list[tuple[asyncio.AbstractEventLoop, asyncio.Queue[dict[str, Any]]]] = []
        atexit.register(self.shutdown_if_running)

    # ------------------------------------------------------------------
    # Event Subscription & Emission (WebSocket Bridge)
    # ------------------------------------------------------------------
    def subscribe_events(
        self, loop: asyncio.AbstractEventLoop
    ) -> asyncio.Queue[dict[str, Any]]:
        q: asyncio.Queue[dict[str, Any]] = asyncio.Queue(maxsize=256)
        with self._sub_lock:
            self._subscribers.append((loop, q))
        return q

    def unsubscribe_events(self, q: asyncio.Queue[dict[str, Any]]) -> None:
        with self._sub_lock:
            self._subscribers = [(lp, item) for lp, item in self._subscribers if item is not q]

    def _emit_event(self, event_type: str, data: dict[str, Any] | None = None) -> None:
        payload = {
            "event": event_type,
            "timestamp": time.time(),
            "state": self._state,
            "sim_time_ns": self._pins.get("sim_time_ns", 0.0),
            "data": data or {},
        }
        with self._sub_lock:
            subs = list(self._subscribers)
        for loop, q in subs:
            if loop.is_closed():
                continue

            def _enqueue(target_q=q, msg=payload) -> None:
                if target_q.full():
                    try:
                        target_q.get_nowait()
                    except asyncio.QueueEmpty:
                        pass
                try:
                    target_q.put_nowait(msg)
                except asyncio.QueueFull:
                    pass

            loop.call_soon_threadsafe(_enqueue)

    # ------------------------------------------------------------------
    # Build & Process Lifecycle Helpers
    # ------------------------------------------------------------------
    def _rtl_sources(self) -> list[Path]:
        rtl = self.project_root / "rtl"
        return [
            rtl / "axi4_lite_slave_if.v",
            rtl / "addr_decoder.v",
            rtl / "reg_bank.v",
            rtl / "ctrl_status_regs.v",
            rtl / "gpio_periph.v",
            rtl / "resp_router.v",
            rtl / "axi4_lite_soc_top.v",
        ]

    def _ensure_compiled(self) -> Path:
        self.build_dir.mkdir(parents=True, exist_ok=True)
        vvp_path = self.build_dir / "sim.vvp"
        sources = self._rtl_sources()
        for src in sources:
            if not src.is_file():
                raise ExplorerError(f"Missing RTL source file: {src}")

        need_build = not vvp_path.is_file()
        if not need_build:
            vvp_mtime = vvp_path.stat().st_mtime
            need_build = any(src.stat().st_mtime > vvp_mtime for src in sources)

        if need_build:
            runner = get_runner("icarus")
            runner.build(
                sources=sources,
                hdl_toplevel="axi4_lite_soc_top",
                build_dir=self.build_dir,
                always=True,
            )
        if not vvp_path.is_file():
            raise ExplorerError(f"Icarus build did not produce {vvp_path}")
        return vvp_path

    def _build_worker_env(self) -> dict[str, str]:
        libpython = find_libpython.find_libpython()
        if not libpython:
            raise ExplorerError("Unable to locate libpython for Cocotb VPI embedding")

        env = os.environ.copy()
        env["COCOTB_TEST_MODULES"] = "backend.sim_worker"
        env["COCOTB_TOPLEVEL"] = "axi4_lite_soc_top"
        env["TOPLEVEL_LANG"] = "verilog"
        env["PYGPI_PYTHON_BIN"] = sys.executable
        env["PATH"] = env.get("PATH", "") + os.pathsep + str(cocotb_cfg.libs_dir)
        py_path_entries = [str(self.project_root)] + [p for p in sys.path if p]
        env["PYTHONPATH"] = os.pathsep.join(py_path_entries)
        env["GPI_USERS"] = ";".join([libpython, cocotb_cfg.pygpi_entry_point()])
        env["COCOTB_RESULTS_FILE"] = str(self.build_dir / "results.xml")
        return env

    def _stdout_reader(self, proc: subprocess.Popen[str]) -> None:
        assert proc.stdout is not None
        try:
            for raw_line in proc.stdout:
                line = raw_line.rstrip("\r\n")
                if line.startswith(RPC_PREFIX):
                    body = line[len(RPC_PREFIX) :]
                    try:
                        msg = json.loads(body)
                        self._resp_q.put(msg)
                    except json.JSONDecodeError as exc:
                        self._log_tail.append(f"[RPC PARSE ERROR] {exc}: {body}")
                else:
                    if line:
                        self._log_tail.append(line)
        finally:
            self._resp_q.put({"_eof": True, "returncode": proc.poll()})

    def _cleanup_process(self, expected_stop: bool = False, reason: str | None = None) -> None:
        proc = self._proc
        self._proc = None
        if proc is not None:
            try:
                if proc.stdin and not proc.stdin.closed:
                    proc.stdin.close()
            except OSError:
                pass
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=2.0)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=2.0)
            try:
                if proc.stdout and not proc.stdout.closed:
                    proc.stdout.close()
            except OSError:
                pass

        with self._state_lock:
            if expected_stop:
                self._state = "STOPPED"
                self._last_error = None
            else:
                self._state = "ERROR"
                self._last_error = reason or "Simulator terminated unexpectedly"

    def shutdown_if_running(self) -> None:
        """Best-effort interpreter-exit cleanup."""
        if self._proc is not None:
            try:
                self.stop_simulation()
            except Exception:
                self._cleanup_process(expected_stop=True)

    def _acquire_op_lock(self, op_name: str) -> None:
        if not self._cmd_lock.acquire(blocking=False):
            raise ConcurrentCommandError(
                f"Cannot execute '{op_name}': another simulation command is already active"
            )

    def _ensure_alive_locked(self) -> None:
        if self._proc is None or self._state != "RUNNING":
            raise SimulationNotRunningError("Simulation is not running")
        if self._proc.poll() is not None:
            rc = self._proc.poll()
            tail = " | ".join(list(self._log_tail)[-5:])
            msg = f"Simulator process exited unexpectedly (rc={rc}): {tail}"
            self._cleanup_process(expected_stop=False, reason=msg)
            self._emit_event("error", {"error": msg, "type": "SimulationCrashError"})
            raise SimulationCrashError(msg)

    def _update_pins_and_events(self, new_pins: dict[str, Any]) -> None:
        old_pins = dict(self._pins)
        self._pins = dict(new_pins)

        if (
            new_pins.get("gpio_in") != old_pins.get("gpio_in")
            or new_pins.get("gpio_out") != old_pins.get("gpio_out")
            or new_pins.get("gpio_oe") != old_pins.get("gpio_oe")
        ):
            self._emit_event(
                "gpio_changed",
                {
                    "gpio_in": new_pins.get("gpio_in"),
                    "gpio_out": new_pins.get("gpio_out"),
                    "gpio_oe": new_pins.get("gpio_oe"),
                },
            )

        if new_pins.get("irq_out") != old_pins.get("irq_out"):
            self._emit_event(
                "interrupt_event",
                {"irq_out": new_pins.get("irq_out")},
            )

    def _send_rpc_locked(
        self, payload: dict[str, Any], timeout_s: float | None = None
    ) -> dict[str, Any]:
        self._ensure_alive_locked()
        assert self._proc is not None and self._proc.stdin is not None

        self._req_seq += 1
        req_id = self._req_seq
        msg = dict(payload)
        msg["id"] = req_id

        # Drain any stale EOF/unclaimed items before sending fresh command
        while True:
            try:
                stale = self._resp_q.get_nowait()
                if stale.get("_eof"):
                    err = "Simulator stream closed unexpectedly"
                    self._cleanup_process(expected_stop=False, reason=err)
                    self._emit_event("error", {"error": err, "type": "SimulationCrashError"})
                    raise SimulationCrashError(err)
            except queue.Empty:
                break

        try:
            self._proc.stdin.write(json.dumps(msg) + "\n")
            self._proc.stdin.flush()
        except OSError as exc:
            err = f"Failed to write command to simulator: {exc}"
            self._cleanup_process(expected_stop=False, reason=err)
            self._emit_event("error", {"error": err, "type": "SimulationCrashError"})
            raise SimulationCrashError(err) from exc

        wait_s = self.rpc_timeout_s if timeout_s is None else float(timeout_s)
        deadline = time.monotonic() + wait_s

        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                err = f"Timed out waiting {wait_s:.2f}s for simulator response to '{payload.get('op')}'"
                self._cleanup_process(expected_stop=False, reason=err)
                self._emit_event("timeout", {"op": payload.get("op"), "error": err})
                self._emit_event("error", {"error": err, "type": "SimulationTimeoutError"})
                raise SimulationTimeoutError(err)

            try:
                resp = self._resp_q.get(timeout=remaining)
            except queue.Empty:
                continue

            if resp.get("_eof"):
                rc = resp.get("returncode")
                tail = " | ".join(list(self._log_tail)[-5:])
                err = f"Simulator crashed during '{payload.get('op')}' (rc={rc}): {tail}"
                self._cleanup_process(expected_stop=False, reason=err)
                self._emit_event("error", {"error": err, "type": "SimulationCrashError"})
                raise SimulationCrashError(err)

            if resp.get("id") == req_id:
                if "pins" in resp:
                    self._update_pins_and_events(resp["pins"])
                if not resp.get("ok", False):
                    err_text = resp.get("error", "Unknown simulation error")
                    err_type = resp.get("error_type", "ExplorerError")
                    if err_type == "AXITimeoutError":
                        self._emit_event("timeout", {"op": payload.get("op"), "error": err_text})
                        raise SimulationTimeoutError(err_text)
                    self._emit_event("error", {"op": payload.get("op"), "error": err_text})
                    raise ExplorerError(err_text)
                return resp

    # ------------------------------------------------------------------
    # Public Controller API
    # ------------------------------------------------------------------
    def get_status(self) -> dict[str, Any]:
        """Return current simulation state, pin snapshot, and counters without racing RPC."""
        with self._state_lock:
            alive = self._proc is not None and self._proc.poll() is None
            if self._state == "RUNNING" and not alive:
                self._state = "ERROR"
                self._last_error = "Simulator process terminated unexpectedly"
            return {
                "state": self._state,
                "alive": alive,
                "pid": self._proc.pid if (self._proc is not None and alive) else None,
                "sim_time_ns": self._pins.get("sim_time_ns", 0.0),
                "txn_count": self._txn_count,
                "busy": self._cmd_lock.locked(),
                "pins": dict(self._pins),
                "last_error": self._last_error,
            }

    def start_simulation(self) -> dict[str, Any]:
        """Compile RTL if needed and launch the persistent Cocotb + Icarus process."""
        self._acquire_op_lock("start_simulation")
        try:
            if self._proc is not None and self._proc.poll() is None and self._state == "RUNNING":
                raise SimulationAlreadyRunningError("Simulation is already running")

            if self._proc is not None:
                self._cleanup_process(expected_stop=True)

            with self._state_lock:
                self._state = "STARTING"
                self._last_error = None
                self._txn_count = 0

            self._resp_q = queue.Queue()
            self._log_tail.clear()

            vvp_path = self._ensure_compiled()
            env = self._build_worker_env()
            cmd = [
                "vvp",
                "-M",
                str(cocotb_cfg.libs_dir),
                "-m",
                cocotb_cfg.lib_entry("vpi", "icarus"),
                str(vvp_path),
                "-none",
            ]

            proc = subprocess.Popen(
                cmd,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                bufsize=1,
                env=env,
                cwd=str(self.build_dir),
            )
            self._proc = proc
            self._reader_thread = threading.Thread(
                target=self._stdout_reader, args=(proc,), daemon=True
            )
            self._reader_thread.start()

            deadline = time.monotonic() + max(self.rpc_timeout_s, 10.0)
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    err = "Timed out waiting for simulator startup ready event"
                    self._cleanup_process(expected_stop=False, reason=err)
                    self._emit_event("timeout", {"op": "start_simulation", "error": err})
                    raise SimulationTimeoutError(err)

                try:
                    msg = self._resp_q.get(timeout=remaining)
                except queue.Empty:
                    continue

                if msg.get("_eof"):
                    tail = " | ".join(list(self._log_tail)[-8:])
                    err = f"Simulator failed to start (rc={msg.get('returncode')}): {tail}"
                    self._cleanup_process(expected_stop=False, reason=err)
                    self._emit_event("error", {"op": "start_simulation", "error": err})
                    raise SimulationCrashError(err)

                if msg.get("event") == "ready":
                    with self._state_lock:
                        self._state = "RUNNING"
                        self._pins = dict(msg["pins"])
                    self._emit_event("simulation_started", {"pid": proc.pid, "pins": dict(self._pins)})
                    return self.get_status()
        finally:
            self._cmd_lock.release()

    def stop_simulation(self) -> dict[str, Any]:
        """Gracefully stop the persistent simulator subprocess."""
        self._acquire_op_lock("stop_simulation")
        try:
            if self._proc is None:
                with self._state_lock:
                    self._state = "STOPPED"
                return self.get_status()

            if self._proc.poll() is None and self._proc.stdin and not self._proc.stdin.closed:
                try:
                    self._proc.stdin.write(json.dumps({"id": -1, "op": "stop"}) + "\n")
                    self._proc.stdin.flush()
                    self._proc.wait(timeout=2.5)
                except (OSError, subprocess.TimeoutExpired):
                    pass

            self._cleanup_process(expected_stop=True)
            self._emit_event("simulation_stopped", {"txn_count": self._txn_count})
            return self.get_status()
        finally:
            self._cmd_lock.release()

    def reset_soc(self, cycles: int = 4) -> dict[str, Any]:
        """Assert active-low aresetn on the live SoC for `cycles` clocks."""
        cyc = _validate_int_range(cycles, "cycles", 1, 1000)
        self._acquire_op_lock("reset_soc")
        try:
            resp = self._send_rpc_locked({"op": "reset", "cycles": cyc})
            self._emit_event("simulation_reset", {"cycles": cyc, "pins": resp["pins"]})
            return {"ok": True, "cycles": cyc, "pins": resp["pins"]}
        finally:
            self._cmd_lock.release()

    def step_cycles(self, cycles: int = 1) -> dict[str, Any]:
        """Advance clock by `cycles` rising edges without executing an AXI transfer."""
        cyc = _validate_int_range(cycles, "cycles", 1, 100000)
        self._acquire_op_lock("step_cycles")
        try:
            timeout_s = max(self.rpc_timeout_s, cyc / 1000.0 + 2.0)
            resp = self._send_rpc_locked({"op": "step", "cycles": cyc}, timeout_s=timeout_s)
            return {"ok": True, "cycles": cyc, "pins": resp["pins"]}
        finally:
            self._cmd_lock.release()

    def _write_register_locked(
        self,
        addr: int,
        data: int,
        wstrb: int = 0xF,
        aw_w_skew: int = 0,
        bready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict[str, Any]:
        resp = self._send_rpc_locked(
            {
                "op": "write",
                "addr": addr,
                "data": data,
                "wstrb": wstrb,
                "aw_w_skew": aw_w_skew,
                "bready_delay": bready_delay,
                "timeout_cycles": timeout_cycles,
                "prot": prot,
            }
        )
        res = resp["result"]
        res["sim_time_ns"] = resp["pins"]["sim_time_ns"]
        self._txn_count += 1
        meta = REG_BY_ADDR.get(addr)
        res["register"] = meta["name"] if meta else None
        self._emit_event("axi_write", res)
        if res["bresp"] == 0 and meta is not None:
            self._emit_event(
                "register_changed",
                {
                    "address": addr,
                    "register": meta["name"],
                    "data": data,
                    "wstrb": wstrb,
                },
            )
        return res

    def _read_register_locked(
        self,
        addr: int,
        rready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict[str, Any]:
        resp = self._send_rpc_locked(
            {
                "op": "read",
                "addr": addr,
                "rready_delay": rready_delay,
                "timeout_cycles": timeout_cycles,
                "prot": prot,
            }
        )
        res = resp["result"]
        res["sim_time_ns"] = resp["pins"]["sim_time_ns"]
        self._txn_count += 1
        meta = REG_BY_ADDR.get(addr)
        res["register"] = meta["name"] if meta else None
        self._emit_event("axi_read", res)
        return res

    def write_register(
        self,
        address: int,
        data: int,
        wstrb: int = 0xF,
        aw_w_skew: int = 0,
        bready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict[str, Any]:
        """Perform an AXI4-Lite write transaction."""
        addr_v = _validate_u32(address, "address")
        data_v = _validate_u32(data, "data")
        strb_v = _validate_int_range(wstrb, "wstrb", 0, 0xF)
        skew_v = _validate_int_range(aw_w_skew, "aw_w_skew", -32, 32)
        bdel_v = _validate_int_range(bready_delay, "bready_delay", 0, 64)
        to_v = _validate_int_range(timeout_cycles, "timeout_cycles", 1, 10000)
        prot_v = _validate_int_range(prot, "prot", 0, 7)

        self._acquire_op_lock("write_register")
        try:
            return self._write_register_locked(
                addr_v, data_v, strb_v, skew_v, bdel_v, to_v, prot_v
            )
        finally:
            self._cmd_lock.release()

    def read_register(
        self,
        address: int,
        rready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict[str, Any]:
        """Perform an AXI4-Lite read transaction."""
        addr_v = _validate_u32(address, "address")
        rdel_v = _validate_int_range(rready_delay, "rready_delay", 0, 64)
        to_v = _validate_int_range(timeout_cycles, "timeout_cycles", 1, 10000)
        prot_v = _validate_int_range(prot, "prot", 0, 7)

        self._acquire_op_lock("read_register")
        try:
            return self._read_register_locked(addr_v, rdel_v, to_v, prot_v)
        finally:
            self._cmd_lock.release()

    def set_gpio_inputs(self, value: int, settle_cycles: int = 0) -> dict[str, Any]:
        """Drive external gpio_in[31:0] pins (and optionally step settle_cycles clocks)."""
        val_v = _validate_u32(value, "value")
        cyc_v = _validate_int_range(settle_cycles, "settle_cycles", 0, 1000)
        self._acquire_op_lock("set_gpio_inputs")
        try:
            resp = self._send_rpc_locked(
                {"op": "set_gpio_in", "value": val_v, "settle_cycles": cyc_v}
            )
            return resp["pins"]
        finally:
            self._cmd_lock.release()

    def read_gpio_outputs(self) -> dict[str, Any]:
        """Read external gpio_out/gpio_oe/gpio_in pins and GPIO peripheral registers via AXI."""
        self._acquire_op_lock("read_gpio_outputs")
        try:
            r_out = self._read_register_locked(0x00000200)
            r_oe = self._read_register_locked(0x00000204)
            r_in = self._read_register_locked(0x00000208)
            r_scr = self._read_register_locked(0x0000020C)
            return {
                "gpio_out_pin": self._pins["gpio_out"],
                "gpio_oe_pin": self._pins["gpio_oe"],
                "gpio_in_pin": self._pins["gpio_in"],
                "registers": {
                    "GPIO_OUT": r_out["data"],
                    "GPIO_OE": r_oe["data"],
                    "GPIO_IN": r_in["data"],
                    "SCRATCH": r_scr["data"],
                },
                "sim_time_ns": self._pins["sim_time_ns"],
            }
        finally:
            self._cmd_lock.release()

    def configure_counter(
        self,
        threshold: int,
        enable: bool = True,
        auto_reload: bool = False,
        irq_en: bool = True,
        soft_rst: bool = True,
    ) -> dict[str, Any]:
        """Program CSR THRESHOLD (0x0108) and CTRL (0x0100) via AXI writes."""
        thresh_v = _validate_u32(threshold, "threshold")
        ctrl_val = (
            (1 if enable else 0)
            | ((1 if auto_reload else 0) << 1)
            | ((1 if irq_en else 0) << 2)
            | ((1 if soft_rst else 0) << 3)
        )
        self._acquire_op_lock("configure_counter")
        try:
            # Pause before updating THRESHOLD, then write CTRL atomically
            w_th = self._write_register_locked(0x00000108, thresh_v, wstrb=0xF)
            w_ct = self._write_register_locked(0x00000100, ctrl_val, wstrb=0x1)
            return {
                "threshold": thresh_v,
                "ctrl": ctrl_val,
                "threshold_bresp": w_th["bresp_name"],
                "ctrl_bresp": w_ct["bresp_name"],
                "irq_out": self._pins["irq_out"],
                "sim_time_ns": self._pins["sim_time_ns"],
            }
        finally:
            self._cmd_lock.release()

    def read_interrupt_status(self) -> dict[str, Any]:
        """Read STATUS (0x0104) & COUNT (0x010C) via AXI and return decoded IRQ fields."""
        self._acquire_op_lock("read_interrupt_status")
        try:
            st = self._read_register_locked(0x00000104)
            cnt = self._read_register_locked(0x0000010C)
            val = st["data"]
            return {
                "irq_out": self._pins["irq_out"],
                "status_raw": val,
                "running": bool(val & 0x1),
                "ovf_sticky": bool((val >> 1) & 0x1),
                "irq_pending": bool((val >> 2) & 0x1),
                "match_count": (val >> 8) & 0xFF,
                "count": cnt["data"],
                "sim_time_ns": self._pins["sim_time_ns"],
            }
        finally:
            self._cmd_lock.release()

    def read_all_registers(self) -> list[dict[str, Any]]:
        """Read all 17 architectural registers across Slots 0, 1, and 2 via live AXI reads."""
        self._acquire_op_lock("read_all_registers")
        try:
            items: list[dict[str, Any]] = []
            for entry in REGISTER_MAP:
                res = self._read_register_locked(entry["address"])
                items.append(
                    {
                        "address": entry["address"],
                        "hex_address": f"0x{entry['address']:08X}",
                        "name": entry["name"],
                        "peripheral": entry["peripheral"],
                        "access": entry["access"],
                        "value": res["data"],
                        "hex_value": f"0x{res['data']:08X}",
                        "rresp": res["rresp"],
                        "rresp_name": res["rresp_name"],
                    }
                )
            return items
        finally:
            self._cmd_lock.release()
