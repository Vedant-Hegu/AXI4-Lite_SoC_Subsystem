# AXI4-Lite SoC Review Package Manifest

**Archive Name:** `AXI4_Lite_Project_Review.zip`  
**Package Updated:** 2026-12-15  
**Source Workspace:** `e:\visual main\AXI4_Lite_Project`  
**Total Included Files:** `104` (`7` RTL + `14` verification/testbench files + `9` backend files + `21` frontend files + `18` desktop files + `1` script + `3` synthesis files + `1` regression report + `5` UI screenshots + `14` docs in `docs/` + `11` root repository/audit/manifest files)

---

## 1. Included Files (Relative Paths Preserved)

### 1.1 Synthesizable RTL (`rtl/` — 7 files)
- `rtl/axi4_lite_slave_if.v` — 5-channel AXI4-Lite slave interface FSM (`AW`/`W` independent, `EXOKAY` -> `SLVERR`).
- `rtl/reg_bank.v` — 8 x 32-bit `RW` register bank (`0x0000_0000`–`0x0000_00FF`) with `WSTRB`.
- `rtl/ctrl_status_regs.v` — CSR & timer peripheral (`0x0000_0100`–`0x0000_01FF`) with `W1C`, `SOFT_RST`, `irq_out`.
- `rtl/addr_decoder.v` — Dual-channel combinational address decoder with `wr_decerr`/`rd_decerr`.
- `rtl/gpio_periph.v` — 32-bit GPIO & scratchpad (`0x0000_0200`–`0x0000_02FF`) with 2-FF `GPIO_IN` synchronizer.
- `rtl/resp_router.v` — Combinational read/write response router injecting `DECERR` + `32'hDEAD_BEEF`.
- `rtl/axi4_lite_soc_top.v` — Top-level SoC subsystem wiring.

### 1.2 Verification Infrastructure & Testbenches (`tb/` — 14 files)
- `tb/axi4_lite_protocol_monitor.v`
- `tb/axi4_lite_coverage.v`
- `tb/axi4_lite_soc_ref_model.v`
- `tb/axi4_lite_soc_wait_wrapper.v`
- `tb/tb_axi4_lite_slave_if.v`
- `tb/tb_reg_bank.v`
- `tb/tb_ctrl_status_regs.v`
- `tb/tb_addr_decoder.v`
- `tb/tb_gpio_periph.v`
- `tb/tb_resp_router.v`
- `tb/tb_axi4_lite_scoreboard.v`
- `tb/tb_axi4_lite_soc_top.v`
- `tb/tb_axi4_lite_soc_rand_stress.v`
- `tb/tb_axi4_lite_soc_wait.v`

### 1.3 Persistent Simulation Backend (`backend/` — 9 files)
- `backend/__init__.py`
- `backend/requirements.txt`
- `backend/axi4_lite_driver.py`
- `backend/sim_worker.py`
- `backend/soc_controller.py`
- `backend/main.py`
- `backend/tests/__init__.py`
- `backend/tests/test_api.py`
- `backend/tests/test_controller.py`

### 1.4 React + TypeScript Web Dashboard (`frontend/` — 21 files)
- `frontend/index.html`, `frontend/package.json`, `frontend/package-lock.json`, `frontend/tsconfig.json`, `frontend/vite.config.ts`
- `frontend/src/main.tsx`, `frontend/src/App.tsx`, `frontend/src/styles/index.css`
- `frontend/src/types/api.ts`, `frontend/src/utils/format.ts`, `frontend/src/api/client.ts`, `frontend/src/hooks/useEventSocket.ts`
- `frontend/src/components/SimulationControlBar.tsx`, `AxiTransactionPanel.tsx`, `RegisterExplorerPanel.tsx`, `GpioPanel.tsx`, `CounterInterruptPanel.tsx`, `TransactionHistoryPanel.tsx`, `LiveEventLogPanel.tsx`
- `frontend/src/test/setup.ts`, `frontend/src/test/App.test.tsx`

### 1.5 PySide6 Desktop Application (`desktop/` — 18 files)
- `desktop/__init__.py`, `desktop/requirements.txt`, `desktop/main.py`, `desktop/main_window.py`
- `desktop/api_client.py`, `desktop/ws_client.py`, `desktop/formatters.py`, `desktop/theme.py`
- `desktop/widgets/__init__.py`, `control_bar.py`, `axi_panel.py`, `register_panel.py`, `gpio_panel.py`, `counter_panel.py`, `history_panel.py`, `event_log_panel.py`
- `desktop/tests/__init__.py`, `desktop/tests/test_desktop.py`

### 1.6 Scripts, Synthesis & Regression Outputs (`scripts/`, `synth/`, `sim/` — 5 files)
- `scripts/run_regression.ps1`
- `synth/synth.ys`, `synth/synth.log`, `synth/module_stats.log`
- `sim/regression_report.md`

### 1.7 Documentation, Audits, Screenshots & Root Metadata (`docs/` + Root — 30 files)
- `docs/ARCHITECTURE.md`, `docs/PROJECT_SHOWCASE.md`, `docs/DEMO_SCRIPT.md`, `docs/EXPLORER_ARCHITECTURE.md`, `docs/SIMULATION_BACKEND.md`, `docs/WEB_DASHBOARD.md`, `docs/DESKTOP_APPLICATION.md`, `docs/GPIO_SYNCHRONIZATION.md`, `docs/WAIT_STATE_VERIFICATION.md`, `docs/RTL_QUALITY_AUDIT.md`, `docs/SYNTHESIS_STATISTICS.md`, `docs/TIMING_READINESS.md`, `docs/FPGA_PORTABILITY.md`, `docs/OPTIMIZATION_ROADMAP.md`
- `docs/screenshots/web_dashboard_running.png`, `web_dashboard_stopped.png`, `desktop_app_stopped.png`, `desktop_app_running_top.png`, `desktop_app_running_bottom.png`
- `.gitignore`, `requirements.txt`, `README.md`, `PROJECT_PROGRESS.md`, `FINAL_PROJECT_STATUS.md`, `RELEASE_CHECKLIST.md`, `REVIEW_PACKAGE_MANIFEST.md`, `TECHNICAL_AUDIT.md`, `AXI_PROTOCOL_AUDIT.md`, `VERIFICATION_GAP_ANALYSIS.md`, `RTL_IMPROVEMENT_ROADMAP.md`

---

## 2. Tools & Versions Used

| Tool | Exact Version | Purpose |
| --- | --- | --- |
| **Icarus Verilog (`iverilog` / `vvp`)** | `Icarus Verilog version 13.0 (stable) (v13_0)` | Verilog-2005 `-Wall` compilation, simulation & Cocotb VPI |
| **Yosys (`yosys`)** | `Yosys 0.66 (git sha1 7f8fdfd8d7bc08c749a2a969388d3425d4f369d5)` | Elaboration, latch check, generic synthesis |
| **Python (`.venv`)** | `Python 3.13.9` (`cocotb 2.1.0`, `fastapi 0.168.1`, `PySide6 6.12.1`) | Persistent simulation backend & desktop UI |
| **Node.js / npm** | `v26.3.1` / `11.16.0` (`npm.cmd`) | React + TypeScript + Vite + Vitest frontend |

---

## 3. Exact Validation Commands

```powershell
powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1
.\.venv\Scripts\python.exe -m pytest -v backend\tests desktop\tests
Set-Location frontend; npm.cmd run build; npm.cmd test
```

---

## 4. Intentionally Excluded Build & Temporary Artifacts

| Pattern / Directory | Reason Excluded |
| --- | --- |
| `.venv/`, `frontend/node_modules/`, `frontend/dist/`, `frontend/.vite/` | Environment/package caches and compiled bundles |
| `__pycache__/`, `.pytest_cache/`, `sim/explorer_build/`, `sim/results.xml` | Python/Cocotb runtime caches |
| `sim/*.vvp`, `sim/*.vcd` | Generated simulation binaries & waveform dumps |
| `synth/axi4_lite_soc_top_netlist.v` | Generated generic Verilog netlist (rebuilt by `yosys -s synth/synth.ys`) |
| `AXI4_Lite_Project_Review.zip` | Self-archive excluded |
