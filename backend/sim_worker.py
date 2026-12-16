"""Persistent Cocotb simulation worker bridging stdio JSON-RPC to axi4_lite_soc_top."""

from __future__ import annotations

import json
import queue
import sys
import threading
import cocotb
from cocotb.clock import Clock
from cocotb.utils import get_sim_time

from backend.axi4_lite_driver import AXI4LiteMaster, _sig_int


RPC_PREFIX = "@@RPC@@"


def _emit(payload: dict) -> None:
    sys.stdout.write(RPC_PREFIX + json.dumps(payload) + "\n")
    sys.stdout.flush()


def _sample_pins(dut) -> dict:
    return {
        "gpio_in": _sig_int(dut.gpio_in),
        "gpio_out": _sig_int(dut.gpio_out),
        "gpio_oe": _sig_int(dut.gpio_oe),
        "irq_out": _sig_int(dut.irq_out),
        "sim_time_ns": float(get_sim_time("ns")),
    }


@cocotb.test()
async def explorer_worker(dut) -> None:
    """Long-lived simulation coroutine serving interactive RPC commands."""
    master = AXI4LiteMaster(dut, clk_signal=dut.aclk)
    master.init_idle_sync()

    cocotb.start_soon(Clock(dut.aclk, 10, unit="ns").start())
    await master.reset(cycles=4)

    cmd_q: queue.Queue[dict] = queue.Queue()

    def _stdin_reader() -> None:
        while True:
            line = sys.stdin.readline()
            if not line:
                cmd_q.put({"id": None, "op": "stop"})
                break
            line = line.strip()
            if not line:
                continue
            try:
                cmd_q.put(json.loads(line))
            except Exception as exc:
                cmd_q.put({"id": None, "op": "_bad_json", "error": str(exc)})

    threading.Thread(target=_stdin_reader, daemon=True).start()

    _emit({"event": "ready", "pins": _sample_pins(dut)})

    while True:
        # Block cleanly between RPC commands so simulation time stays paused at 0% CPU.
        cmd = cmd_q.get()
        req_id = cmd.get("id")
        op = cmd.get("op")

        try:
            if op == "_bad_json":
                _emit({"id": req_id, "ok": False, "error": f"Invalid JSON command: {cmd.get('error')}"})
                continue

            if op == "stop":
                _emit({"id": req_id, "ok": True, "op": "stop", "pins": _sample_pins(dut)})
                break

            if op == "ping":
                _emit({"id": req_id, "ok": True, "op": "ping", "pins": _sample_pins(dut)})

            elif op == "reset":
                cycles = int(cmd.get("cycles", 4))
                await master.reset(cycles=cycles)
                _emit({"id": req_id, "ok": True, "op": "reset", "pins": _sample_pins(dut)})

            elif op == "step":
                cycles = int(cmd.get("cycles", 1))
                if cycles < 0:
                    raise ValueError("cycles must be >= 0")
                await master.step(cycles=cycles)
                _emit({"id": req_id, "ok": True, "op": "step", "cycles": cycles, "pins": _sample_pins(dut)})

            elif op == "write":
                res = await master.write(
                    addr=int(cmd["addr"]),
                    data=int(cmd["data"]),
                    wstrb=int(cmd.get("wstrb", 0xF)),
                    aw_w_skew=int(cmd.get("aw_w_skew", 0)),
                    bready_delay=int(cmd.get("bready_delay", 0)),
                    timeout_cycles=int(cmd.get("timeout_cycles", 64)),
                    prot=int(cmd.get("prot", 0)),
                )
                _emit({"id": req_id, "ok": True, "op": "write", "result": res, "pins": _sample_pins(dut)})

            elif op == "read":
                res = await master.read(
                    addr=int(cmd["addr"]),
                    rready_delay=int(cmd.get("rready_delay", 0)),
                    timeout_cycles=int(cmd.get("timeout_cycles", 64)),
                    prot=int(cmd.get("prot", 0)),
                )
                _emit({"id": req_id, "ok": True, "op": "read", "result": res, "pins": _sample_pins(dut)})

            elif op == "set_gpio_in":
                val = int(cmd["value"]) & 0xFFFFFFFF
                settle = int(cmd.get("settle_cycles", 0))
                dut.gpio_in.value = val
                if settle > 0:
                    await master.step(cycles=settle)
                _emit({"id": req_id, "ok": True, "op": "set_gpio_in", "pins": _sample_pins(dut)})

            elif op == "pins":
                _emit({"id": req_id, "ok": True, "op": "pins", "pins": _sample_pins(dut)})

            else:
                _emit({"id": req_id, "ok": False, "error": f"Unknown op: {op}"})

        except Exception as exc:
            _emit({"id": req_id, "ok": False, "op": op, "error": str(exc), "error_type": type(exc).__name__})
