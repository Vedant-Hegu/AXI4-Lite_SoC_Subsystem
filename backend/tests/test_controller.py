"""Comprehensive tests for AXI4LiteSoCController against real RTL simulation."""

from __future__ import annotations

import threading
import time
import pytest

from backend.soc_controller import (
    AXI4LiteSoCController,
    ConcurrentCommandError,
    SimulationAlreadyRunningError,
    SimulationCrashError,
    SimulationNotRunningError,
    SimulationTimeoutError,
    ValidationError,
)


@pytest.fixture()
def ctrl():
    c = AXI4LiteSoCController(rpc_timeout_s=5.0)
    try:
        yield c
    finally:
        c.shutdown_if_running()


def test_startup_shutdown_and_repeated_commands(ctrl: AXI4LiteSoCController):
    st0 = ctrl.get_status()
    assert st0["state"] == "STOPPED"
    assert st0["alive"] is False

    # Commands before start must fail clearly
    with pytest.raises(SimulationNotRunningError):
        ctrl.read_register(0x00000000)

    st1 = ctrl.start_simulation()
    assert st1["state"] == "RUNNING"
    assert st1["alive"] is True
    assert st1["pid"] is not None

    with pytest.raises(SimulationAlreadyRunningError):
        ctrl.start_simulation()

    # Run 40 repeated transactions in one persistent simulation process
    pid = st1["pid"]
    for idx in range(20):
        reg_addr = (idx % 8) * 4
        val = (0xA5000000 + idx * 0x010101) & 0xFFFFFFFF
        w = ctrl.write_register(reg_addr, val, wstrb=0xF)
        assert w["bresp_name"] == "OKAY"
        r = ctrl.read_register(reg_addr)
        assert r["rresp_name"] == "OKAY"
        assert r["data"] == val

    assert ctrl.get_status()["pid"] == pid
    assert ctrl.get_status()["txn_count"] == 40

    st2 = ctrl.stop_simulation()
    assert st2["state"] == "STOPPED"
    assert st2["alive"] is False


def test_reset_wstrb_and_aw_w_skew(ctrl: AXI4LiteSoCController):
    ctrl.start_simulation()

    # AW-first (+3 skew) & W-first (-3 skew) with BREADY/RREADY backpressure
    w1 = ctrl.write_register(0x00000000, 0x11223344, wstrb=0xF, aw_w_skew=3, bready_delay=3)
    assert w1["bresp_name"] == "OKAY"

    w2 = ctrl.write_register(0x00000000, 0xAABBCCDD, wstrb=0x5, aw_w_skew=-3, bready_delay=2)
    assert w2["bresp_name"] == "OKAY"

    r1 = ctrl.read_register(0x00000000, rready_delay=3)
    assert r1["rresp_name"] == "OKAY"
    assert r1["data"] == 0x11BB33DD  # lanes 2 & 0 overwritten

    # Zero-byte WSTRB is an OKAY no-op
    w_noop = ctrl.write_register(0x00000000, 0xFFFFFFFF, wstrb=0x0)
    assert w_noop["bresp_name"] == "OKAY"
    assert ctrl.read_register(0x00000000)["data"] == 0x11BB33DD

    # Reset clears general registers and restores THRESHOLD=0xF
    ctrl.write_register(0x00000108, 0x12345678, wstrb=0xF)
    ctrl.reset_soc(cycles=4)
    assert ctrl.read_register(0x00000000)["data"] == 0x00000000
    assert ctrl.read_register(0x00000108)["data"] == 0x0000000F
    assert ctrl.read_register(0x00000110)["data"] == 0xA4100100


def test_gpio_sync_and_outputs(ctrl: AXI4LiteSoCController):
    ctrl.start_simulation()

    # Drive external GPIO inputs with 0 settle cycles first:
    # 1st AXI read captures gpio_in_sync at E2 pre-NBA (still 0 because E1 only updated meta!),
    # 2nd AXI read returns synchronized 0xCAFE5A5A cleanly!
    ctrl.set_gpio_inputs(0xCAFE5A5A, settle_cycles=0)
    r_early = ctrl.read_register(0x00000208)
    assert r_early["rresp_name"] == "OKAY"
    assert r_early["data"] == 0x00000000

    r_synced = ctrl.read_register(0x00000208)
    assert r_synced["rresp_name"] == "OKAY"
    assert r_synced["data"] == 0xCAFE5A5A

    # Set GPIO_OUT & GPIO_OE and inspect boundary pins + AXI registers
    ctrl.write_register(0x00000200, 0x1234ABCD, wstrb=0xF)
    ctrl.write_register(0x00000204, 0x0000FFFF, wstrb=0xF)
    ctrl.write_register(0x0000020C, 0xDEADBEEF, wstrb=0xF)
    gpio = ctrl.read_gpio_outputs()
    assert gpio["gpio_out_pin"] == 0x1234ABCD
    assert gpio["gpio_oe_pin"] == 0x0000FFFF
    assert gpio["registers"]["GPIO_OUT"] == 0x1234ABCD
    assert gpio["registers"]["GPIO_OE"] == 0x0000FFFF
    assert gpio["registers"]["SCRATCH"] == 0xDEADBEEF


def test_counter_and_interrupt_behavior(ctrl: AXI4LiteSoCController):
    ctrl.start_simulation()

    # Configure one-shot counter with threshold=3, irq_en=True
    cfg = ctrl.configure_counter(threshold=3, enable=True, auto_reload=False, irq_en=True, soft_rst=True)
    assert cfg["threshold_bresp"] == "OKAY"
    assert cfg["ctrl_bresp"] == "OKAY"

    ctrl.step_cycles(6)
    irq_st = ctrl.read_interrupt_status()
    assert irq_st["irq_out"] == 1
    assert irq_st["ovf_sticky"] is True
    assert irq_st["irq_pending"] is True
    assert irq_st["running"] is False
    assert irq_st["match_count"] == 1

    # Mask IRQ_EN -> irq_out drops while OVF_STICKY stays set
    ctrl.write_register(0x00000100, 0x0, wstrb=0x1)
    irq_masked = ctrl.read_interrupt_status()
    assert irq_masked["irq_out"] == 0
    assert irq_masked["ovf_sticky"] is True

    # Clear OVF_STICKY via W1C
    w_w1c = ctrl.write_register(0x00000104, 0x2, wstrb=0x1)
    assert w_w1c["bresp_name"] == "OKAY"
    irq_clr = ctrl.read_interrupt_status()
    assert irq_clr["ovf_sticky"] is False


def test_invalid_addresses_and_validation(ctrl: AXI4LiteSoCController):
    ctrl.start_simulation()

    # Input validation rejects negative / >32-bit / bad wstrb
    with pytest.raises(ValidationError):
        ctrl.read_register(-1)
    with pytest.raises(ValidationError):
        ctrl.write_register(0x1_0000_0000, 0)
    with pytest.raises(ValidationError):
        ctrl.write_register(0, 0, wstrb=0x10)

    # RTL error responses: RO writes, unaligned, OOB -> SLVERR; unmapped -> DECERR
    assert ctrl.write_register(0x0000010C, 0x1111)["bresp_name"] == "SLVERR"
    assert ctrl.write_register(0x00000110, 0x1111)["bresp_name"] == "SLVERR"
    assert ctrl.write_register(0x00000208, 0x1111)["bresp_name"] == "SLVERR"
    assert ctrl.write_register(0x00000001, 0x1111)["bresp_name"] == "SLVERR"
    assert ctrl.write_register(0x00000020, 0x1111)["bresp_name"] == "SLVERR"

    w_dec = ctrl.write_register(0x00000300, 0x1111)
    assert w_dec["bresp_name"] == "DECERR"
    r_dec = ctrl.read_register(0xFFFF_FFFC)
    assert r_dec["rresp_name"] == "DECERR"
    assert r_dec["data"] == 0xDEAD_BEEF


def test_overlapping_command_protection_and_crash_timeout_recovery():
    # 1. Overlapping command guard
    ctrl = AXI4LiteSoCController(rpc_timeout_s=5.0)
    try:
        ctrl.start_simulation()
        busy_errors: list[Exception] = []

        # Hold simulator busy with a long step while a second thread attempts write
        t = threading.Thread(target=lambda: ctrl.step_cycles(4000))
        t.start()
        # Wait briefly for thread 1 to acquire lock
        deadline = time.monotonic() + 2.0
        while not ctrl.get_status()["busy"] and time.monotonic() < deadline:
            time.sleep(0.001)

        try:
            ctrl.write_register(0x00000000, 0x55AA55AA)
        except ConcurrentCommandError as exc:
            busy_errors.append(exc)
        t.join(timeout=5.0)
        assert len(busy_errors) == 1

        # 2. Unexpected simulator process crash detection + recovery
        assert ctrl._proc is not None
        ctrl._proc.kill()
        ctrl._proc.wait(timeout=2.0)
        with pytest.raises(SimulationCrashError):
            ctrl.read_register(0x00000000)
        assert ctrl.get_status()["state"] == "ERROR"

        # Clean restart after crash
        st = ctrl.start_simulation()
        assert st["state"] == "RUNNING"
        ctrl.write_register(0x00000000, 0x42424242)
        assert ctrl.read_register(0x00000000)["data"] == 0x42424242
        ctrl.stop_simulation()
    finally:
        ctrl.shutdown_if_running()

    # 3. RPC timeout detection + recovery
    fast_timeout_ctrl = AXI4LiteSoCController(rpc_timeout_s=5.0)
    try:
        fast_timeout_ctrl.start_simulation()
        with pytest.raises(SimulationTimeoutError):
            with fast_timeout_ctrl._cmd_lock:
                fast_timeout_ctrl._send_rpc_locked(
                    {"op": "step", "cycles": 50000}, timeout_s=0.05
                )
        assert fast_timeout_ctrl.get_status()["state"] == "ERROR"
        # Verify clean restart after timeout error
        assert fast_timeout_ctrl.start_simulation()["state"] == "RUNNING"
        fast_timeout_ctrl.stop_simulation()
    finally:
        fast_timeout_ctrl.shutdown_if_running()
