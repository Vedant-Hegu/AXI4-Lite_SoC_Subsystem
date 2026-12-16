"""Reusable Cocotb AXI4-Lite Master Driver for axi4_lite_soc_top."""

from __future__ import annotations

from cocotb.triggers import RisingEdge

RESP_NAMES = {
    0: "OKAY",
    1: "EXOKAY",
    2: "SLVERR",
    3: "DECERR",
}


class AXITimeoutError(TimeoutError):
    """Raised when an AXI4-Lite transaction exceeds timeout_cycles."""


def _sig_int(signal) -> int:
    """Safely convert a resolved Cocotb signal handle to int."""
    val_str = str(signal.value)
    if "x" in val_str.lower() or "z" in val_str.lower():
        raise RuntimeError(f"Unresolved X/Z value on signal {signal._name}: {val_str}")
    return int(signal.value)


class AXI4LiteMaster:
    """Coroutine-based AXI4-Lite Master BFM supporting independent AW/W skew."""

    def __init__(self, dut, clk_signal=None):
        self.dut = dut
        self.clk = clk_signal if clk_signal is not None else dut.aclk

    def init_idle_sync(self) -> None:
        """Initialize all master-driven signals synchronously before clock start."""
        self.dut.aresetn.value = 0
        self.dut.s_axi_awaddr.value = 0
        self.dut.s_axi_awprot.value = 0
        self.dut.s_axi_awvalid.value = 0
        self.dut.s_axi_wdata.value = 0
        self.dut.s_axi_wstrb.value = 0
        self.dut.s_axi_wvalid.value = 0
        self.dut.s_axi_bready.value = 0
        self.dut.s_axi_araddr.value = 0
        self.dut.s_axi_arprot.value = 0
        self.dut.s_axi_arvalid.value = 0
        self.dut.s_axi_rready.value = 0
        self.dut.gpio_in.value = 0

    async def step(self, cycles: int = 1) -> None:
        """Advance simulation by `cycles` rising clock edges."""
        for _ in range(cycles):
            await RisingEdge(self.clk)

    async def reset(self, cycles: int = 4) -> None:
        """Assert active-low aresetn, clear master channels, then release reset."""
        if cycles < 1:
            cycles = 1
        self.dut.aresetn.value = 0
        self.dut.s_axi_awaddr.value = 0
        self.dut.s_axi_awprot.value = 0
        self.dut.s_axi_awvalid.value = 0
        self.dut.s_axi_wdata.value = 0
        self.dut.s_axi_wstrb.value = 0
        self.dut.s_axi_wvalid.value = 0
        self.dut.s_axi_bready.value = 0
        self.dut.s_axi_araddr.value = 0
        self.dut.s_axi_arprot.value = 0
        self.dut.s_axi_arvalid.value = 0
        self.dut.s_axi_rready.value = 0
        for _ in range(cycles):
            await RisingEdge(self.clk)
        self.dut.aresetn.value = 1
        await RisingEdge(self.clk)

    async def write(
        self,
        addr: int,
        data: int,
        wstrb: int = 0xF,
        aw_w_skew: int = 0,
        bready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict:
        """
        Execute one AXI4-Lite write transaction.

        aw_w_skew == 0 : assert AWVALID and WVALID simultaneously
        aw_w_skew > 0  : AWVALID asserted first; WVALID delayed by `aw_w_skew` cycles
        aw_w_skew < 0  : WVALID asserted first; AWVALID delayed by `abs(aw_w_skew)` cycles
        """
        addr_u32 = addr & 0xFFFFFFFF
        data_u32 = data & 0xFFFFFFFF
        strb_u4 = wstrb & 0xF
        prot_u3 = prot & 0x7

        aw_delay = -aw_w_skew if aw_w_skew < 0 else 0
        w_delay = aw_w_skew if aw_w_skew > 0 else 0

        self.dut.s_axi_awaddr.value = addr_u32 if aw_delay == 0 else 0
        self.dut.s_axi_awprot.value = prot_u3 if aw_delay == 0 else 0
        self.dut.s_axi_awvalid.value = 1 if aw_delay == 0 else 0

        self.dut.s_axi_wdata.value = data_u32 if w_delay == 0 else 0
        self.dut.s_axi_wstrb.value = strb_u4 if w_delay == 0 else 0
        self.dut.s_axi_wvalid.value = 1 if w_delay == 0 else 0

        self.dut.s_axi_bready.value = 1 if bready_delay <= 0 else 0

        aw_done = False
        w_done = False
        b_wait = max(0, bready_delay)
        cycles = 0

        while cycles < timeout_cycles:
            await RisingEdge(self.clk)
            cycles += 1

            # Sample handshakes occurring on this clock edge before driving next cycle
            aw_valid_now = _sig_int(self.dut.s_axi_awvalid) == 1
            aw_ready_now = _sig_int(self.dut.s_axi_awready) == 1
            w_valid_now = _sig_int(self.dut.s_axi_wvalid) == 1
            w_ready_now = _sig_int(self.dut.s_axi_wready) == 1
            b_valid_now = _sig_int(self.dut.s_axi_bvalid) == 1
            b_ready_now = _sig_int(self.dut.s_axi_bready) == 1

            if aw_valid_now and aw_ready_now and not aw_done:
                aw_done = True
                self.dut.s_axi_awvalid.value = 0

            if w_valid_now and w_ready_now and not w_done:
                w_done = True
                self.dut.s_axi_wvalid.value = 0

            if aw_done and w_done and b_valid_now and b_ready_now:
                bresp = _sig_int(self.dut.s_axi_bresp)
                self.dut.s_axi_bready.value = 0
                return {
                    "addr": addr_u32,
                    "data": data_u32,
                    "wstrb": strb_u4,
                    "bresp": bresp,
                    "bresp_name": RESP_NAMES.get(bresp, f"UNKNOWN({bresp})"),
                    "cycles": cycles,
                    "aw_w_skew": aw_w_skew,
                }

            # Advance delayed AW / W launches
            if not aw_done and not aw_valid_now:
                if aw_delay > 1:
                    aw_delay -= 1
                else:
                    aw_delay = 0
                    self.dut.s_axi_awaddr.value = addr_u32
                    self.dut.s_axi_awprot.value = prot_u3
                    self.dut.s_axi_awvalid.value = 1

            if not w_done and not w_valid_now:
                if w_delay > 1:
                    w_delay -= 1
                else:
                    w_delay = 0
                    self.dut.s_axi_wdata.value = data_u32
                    self.dut.s_axi_wstrb.value = strb_u4
                    self.dut.s_axi_wvalid.value = 1

            # Handle optional BREADY backpressure once BVALID asserts
            if b_valid_now and not b_ready_now:
                if b_wait > 1:
                    b_wait -= 1
                else:
                    b_wait = 0
                    self.dut.s_axi_bready.value = 1

        # Cleanly deassert valid/ready on timeout before raising
        self.dut.s_axi_awvalid.value = 0
        self.dut.s_axi_wvalid.value = 0
        self.dut.s_axi_bready.value = 0
        raise AXITimeoutError(
            f"AXI4-Lite write timeout after {timeout_cycles} cycles "
            f"(addr=0x{addr_u32:08X}, aw_done={aw_done}, w_done={w_done})"
        )

    async def read(
        self,
        addr: int,
        rready_delay: int = 0,
        timeout_cycles: int = 64,
        prot: int = 0,
    ) -> dict:
        """Execute one AXI4-Lite read transaction with optional RREADY backpressure."""
        addr_u32 = addr & 0xFFFFFFFF
        prot_u3 = prot & 0x7

        self.dut.s_axi_araddr.value = addr_u32
        self.dut.s_axi_arprot.value = prot_u3
        self.dut.s_axi_arvalid.value = 1
        self.dut.s_axi_rready.value = 1 if rready_delay <= 0 else 0

        ar_done = False
        r_wait = max(0, rready_delay)
        cycles = 0

        while cycles < timeout_cycles:
            await RisingEdge(self.clk)
            cycles += 1

            ar_valid_now = _sig_int(self.dut.s_axi_arvalid) == 1
            ar_ready_now = _sig_int(self.dut.s_axi_arready) == 1
            r_valid_now = _sig_int(self.dut.s_axi_rvalid) == 1
            r_ready_now = _sig_int(self.dut.s_axi_rready) == 1

            if ar_valid_now and ar_ready_now and not ar_done:
                ar_done = True
                self.dut.s_axi_arvalid.value = 0

            if ar_done and r_valid_now and r_ready_now:
                rdata = _sig_int(self.dut.s_axi_rdata)
                rresp = _sig_int(self.dut.s_axi_rresp)
                self.dut.s_axi_rready.value = 0
                return {
                    "addr": addr_u32,
                    "data": rdata,
                    "rresp": rresp,
                    "rresp_name": RESP_NAMES.get(rresp, f"UNKNOWN({rresp})"),
                    "cycles": cycles,
                }

            if r_valid_now and not r_ready_now:
                if r_wait > 1:
                    r_wait -= 1
                else:
                    r_wait = 0
                    self.dut.s_axi_rready.value = 1

        self.dut.s_axi_arvalid.value = 0
        self.dut.s_axi_rready.value = 0
        raise AXITimeoutError(
            f"AXI4-Lite read timeout after {timeout_cycles} cycles "
            f"(addr=0x{addr_u32:08X}, ar_done={ar_done})"
        )
