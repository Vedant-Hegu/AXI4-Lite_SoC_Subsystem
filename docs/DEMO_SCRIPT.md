# Live Demonstration Script (5–7 Minutes)

Follow this sequence to demonstrate the full AXI4-Lite SoC hardware simulation, FastAPI backend, React web dashboard, and PySide6 desktop application together. All expected responses below come directly from the RTL behavior.

---

## 0:00 – 0:45 | Launch Backend & Open Web Dashboard

1. **Terminal 1 (project root)**: Start the FastAPI + Cocotb backend:
   ```powershell
   .\.venv\Scripts\python.exe -m uvicorn backend.main:app --host 127.0.0.1 --port 8000
   ```
   - Expect Uvicorn listening on `http://127.0.0.1:8000`.
2. **Terminal 2 (`frontend/`)**: Start the Vite server:
   ```powershell
   Set-Location frontend
   npm.cmd run dev -- --host 127.0.0.1 --port 5173
   ```
3. Open `http://127.0.0.1:5173/` in the browser.
   - **Observe**: Header shows `API: Connected`, `WS: connected`, `SIM: STOPPED`, `IRQ_OUT: 0`. Execute/Reset/GPIO/Counter buttons remain disabled while stopped.

---

## 0:45 – 1:30 | Start Simulation & Inspect Register Map

4. Click **Start Simulation**.
   - **Observe**: `SIM` transitions to `RUNNING`, a real Windows `Simulator PID` appears, simulation time starts advancing after reset (`40 ns`), and **Register Explorer (17/17)** fills from real AXI reads:
     - `RB0`–`RB7` (`0x00000000`–`0x0000001C`) = `0x00000000`
     - `THRESHOLD` (`0x00000108`) = `0x0000000F`
     - `PERIPH_ID` (`0x00000110`) = `0xA4100100`
   - Point out that `simulation_started` and live `axi_read` events appear immediately inside **Live Event Log (`/ws/events`)**.

---

## 1:30 – 2:30 | AXI Write, Masked WSTRB, Readback & Fault Responses

5. **AXI Write (`RB0`, full `WSTRB`)**:
   - Mode: `WRITE`, Address: `0x00000000`, Write Data: `0x11223344`, `WSTRB = 0xF`, `AW/W Skew = 2`.
   - Click **Execute AXI WRITE**.
   - **Observe**: `BRESP: OKAY` (`5 cycles` due to skew=2), Transaction History logs `#1 WRITE 0x00000000 (RB0) 0x11223344 OKAY`, and Register Explorer `RB0` shows `0x11223344`.
6. **Masked Byte Write (`WSTRB = 0x9`)**:
   - Toggle off `STRB[2]` and `STRB[1]` so only `STRB[3]` and `STRB[0]` remain active (`WSTRB: 0x9`).
   - Write Data: `0xAA0000BB`, click **Execute AXI WRITE**.
   - **Observe**: `RB0` becomes `0xAA2233BB` (outer bytes `[31:24]` and `[7:0]` overwritten; middle bytes `0x2233` preserved).
7. **AXI Readback**:
   - Switch to `READ` mode, Address `0x00000000`, click **Execute AXI READ**.
   - **Observe**: `RDATA (HEX): 0xAA2233BB`, `RRESP: OKAY`.
8. **Invalid / Fault Address Check (optional 15s highlight)**:
   - Read unmapped `0x00000300` -> `RRESP: DECERR`, `RDATA: 0xDEADBEEF`.

---

## 2:30 – 3:30 | GPIO Output & Two-Stage Input Synchronization

9. **Drive `GPIO_OUT` and `GPIO_OE`**:
   - Write `0x12340001` to `0x00000200` (`GPIO_OUT`, `WSTRB = 0xF`) and `0xFFFF00FF` to `0x00000204` (`GPIO_OE`).
   - **Observe** in **GPIO Peripheral**: `Output Pin (gpio_out / gpio_oe)` updates to `0x12340001 / 0xFFFF00FF`, showing active output bits and byte-direction indicators.
10. **Demonstrate 2-FF Input Synchronizer (`gpio_in_meta` -> `gpio_in_sync`)**:
    - In **GPIO Peripheral**, enter `0xCAFE5A5A` with **Settle Clocks = `0`** and click **Apply External `gpio_in`**.
    - **Observe**: `External Input Pin (gpio_in)` shows `0xCAFE5A5A`, while `Synchronized Reg (GPIO_IN @ 0x0208)` stays `0x00000000` with the amber warning `2-FF Sync Latency Active: gpio_in pin != GPIO_IN yet`.
    - Click **Step** (`+4` clocks) in the top bar (or apply again with `settle_cycles = 3`).
    - **Observe**: After clocking through both synchronizer flip-flops, `GPIO_IN @ 0x0208` updates to `0xCAFE5A5A` and the warning clears.

---

## 3:30 – 4:45 | Counter, Interrupt Trigger & W1C Clear

11. **Configure Counter**:
    - In **Counter & Interrupt Controller**, set Threshold = `0x00000003`, check `ENABLE`, `IRQ_EN`, `SOFT_RST`, leave `AUTO_RELOAD` unchecked, and click **Configure Counter**.
12. **Trigger Interrupt**:
    - Click **+5 clks**.
    - **Observe**: Header updates to `IRQ_OUT: 1 (ASSERTED)`, Counter panel shows `IRQ ASSERTED (1)`, `OVF_STICKY: 1`, `IRQ_PENDING: 1`, `Match Count: 1`, `STATUS_RAW: 0x00000106` (with `COUNT = 0` because one-shot mode stops after hitting `THRESHOLD`), and **Live Event Log** records `interrupt_event`.
13. **Clear via W1C**:
    - Click **Clear OVF_STICKY (W1C)** (issues real AXI write `0x00000002` to `0x00000104`).
    - **Observe**: `IRQ_OUT` returns to `IDLE (0)`, `OVF_STICKY: 0`, `IRQ_PENDING: 0`, `STATUS_RAW: 0x00000100`.
    - Filter **Live Event Log** using `GPIO_IRQ` and `AXI` pills to inspect the streamed JSON events.

---

## 4:45 – 6:00 | Connect PySide6 Desktop App to the Same Live Simulation

14. **Terminal 3 (project root)**: Launch the PySide6 desktop client while keeping the web dashboard open:
    ```powershell
    .\.venv\Scripts\python.exe desktop\main.py --backend-url http://127.0.0.1:8000
    ```
    - **Observe**: Desktop immediately displays `API: Connected`, `WS: connected`, `SIM: RUNNING`, the **exact same `Simulator PID`**, and loads all 17 registers—including `RB0 = 0xAA2233BB`, `GPIO_IN = 0xCAFE5A5A`, and `GPIO_OUT = 0x12340001`—proving both UIs share the single persistent Cocotb + Icarus simulation.
15. Execute an AXI write (`0xDEADC0DE` to `RB1` `0x00000004`) and click **Reset SoC** from the desktop app.
    - **Observe**: Desktop updates its table/history, and the web dashboard receives the `axi_write`, `register_changed`, and `simulation_reset` events live over WebSocket.
16. Click **Stop** to terminate the `vvp` child process cleanly (`SIM: STOPPED`).
