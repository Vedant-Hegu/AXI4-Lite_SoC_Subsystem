# Engineering Project — Living Progress Log

**Last updated:** 13 December 2026  
**Project:** AXI4-Lite SoC Subsystem  
**Sprint:** Two days, 10 hours per day  
**Purpose:** Keep this file updated so another ChatGPT account or AI agent can continue from the exact project state.

## 1. Overall goal

The user is an ENTC engineering student building a strong, truthful technical portfolio across RTL/VLSI/FPGA, embedded systems, SoC architecture, computer architecture, hardware acceleration and software/AI systems.

The user intends to build all 13 projects in the broader portfolio plan over time. The immediate commitment is to build **one project — the AXI4-Lite SoC Subsystem — in a focused two-day sprint**.

The user wants to understand the engineering, implement it, test, debug and document it. Avoid unexplained code dumps and superficial GitHub projects.

## 2. Agreed two-day project scope

### Day 1 — AXI4-Lite slave
- Learn the five AXI4-Lite channels.
- Understand VALID/READY handshakes.
- Understand independent AW and W channel behavior.
- Learn read transactions.
- Design and implement a register-bank slave.
- Support byte strobes (`WSTRB`).
- Handle reset and read/write responses.
- Build a self-checking testbench and inspect waveforms.

### Day 2 — SoC subsystem
- Add address decoding.
- Connect multiple slaves/register banks.
- Implement basic interconnect and response routing.
- Run integration tests, including invalid addresses and back-to-back transactions.
- Run Yosys synthesis and record actual results.
- Prepare README, architecture diagram, test instructions and limitations.

**Definition of done:** RTL compiles; read/write/reset behavior passes; byte strobes are handled; multiple slaves work; invalid addresses are handled; integration tests pass; synthesis is run; documentation matches implemented and verified features.

This is a two-day working prototype, not a claim of a complete industry-scale AXI interconnect or formal verification.

## 3. Schedule and development environment

- User confirmed **10 hours per day**.
- User is unsure whether to use Windows or Linux/WSL.
- Recommendation already given: start with existing Windows + VS Code + Icarus Verilog + GTKWave setup. Do not spend Day 1 migrating operating systems.
- Known tools/experience: Icarus Verilog, GTKWave, Yosys, Python, NumPy, Git/GitHub.
- Environment verification is pending. Ask the user to run:

```bash
iverilog -V
gtkwave --version
yosys -V
python --version
git --version
```

Do not assume every tool is installed. Troubleshoot only what is missing. Potential later additions: Verilator, cocotb and formal verification tools.

## 4. Progress so far

### Completed learning
Introduced the five AXI4-Lite channels:

| Channel | Purpose |
|---|---|
| AW — Write Address | Carries write address |
| W — Write Data | Carries write data |
| B — Write Response | Returns write response |
| AR — Read Address | Carries read address |
| R — Read Data | Returns read data and response status |

Introduced the handshake rule:

```text
Transfer = VALID && READY
```

A transfer occurs on the active clock edge when both VALID and READY are HIGH. The sender must keep VALID and its payload stable until the handshake completes.

### Exercise 1 — correct
Scenario:

```text
First clock:
AWVALID = 1
AWREADY = 0

Second clock:
AWVALID = 1
AWREADY = 1
```

User answered **B — second clock cycle**. Correct. There is no transfer in the first cycle because READY is low; the address is accepted on the second active clock edge when both signals are high.

### Write transaction introduced
Example: write decimal `25` to address `0x04`.

- AW channel carries address (`AWADDR`).
- W channel carries data (`WDATA`).
- B channel returns write response.

Signals introduced:
`AWADDR`, `AWVALID`, `AWREADY`, `WDATA`, `WSTRB`, `WVALID`, `WREADY`, `BRESP`, `BVALID`, `BREADY`.

Important concept: **AW and W are independent channels.** Their handshakes may happen in different clock cycles. The slave must not assume that address and data arrive together.

`WSTRB` was introduced as a byte-enable signal selecting which bytes of a data word are updated. The implementation is intended to support it.

### Exercise 2 — awaiting user answer
Scenario:

```text
Clock 1:
AWVALID = 1
AWREADY = 1

WVALID  = 1
WREADY  = 0

Clock 2:
AWVALID = 0
WVALID  = 1
WREADY  = 1
```

Question: After which clock cycle have both the write address and write data been accepted?

- A: After clock 1
- B: After clock 2
- C: Both are accepted in clock 1
- D: Neither is accepted

**Not answered yet.** Correct answer is B: the address is accepted in clock 1; the data is accepted in clock 2.

## 5. Immediate next steps

1. Ask the user to answer Exercise 2.
2. Explain the independent AW/W handshakes.
3. Teach the AXI4-Lite read transaction (AR and R).
4. Explain response codes and byte strobes at beginner-friendly level.
5. Ask for the five environment command outputs.
6. Design the minimum slave architecture and signal list before coding.
7. Implement incrementally with the user; avoid unexplained code dumps.
8. Create a self-checking testbench and inspect waveforms.
9. At the end of Day 1, record modules created, tests run, pass/fail results and unresolved bugs.
10. Day 2: add address decoding, multiple slaves, integration tests, synthesis and documentation.

## 6. User's engineering background

- ENTC student with foundational digital logic knowledge: logic gates, flip-flops, K-maps, counters and FSMs.
- Completed an 8-tap FIR low-pass filter in Verilog: modular delay line, multiplier bank, balanced adder tree and fixed-point scaling. Used Icarus Verilog, GTKWave, Yosys and a Python/NumPy reference model; RTL matched the reference for 256 samples. No actual FPGA implementation or technology-specific timing closure.
- Edge Keyword Spotting: ESP32, INMP441 I2S microphone, MFCC, compact CNN and TensorFlow Lite Micro. INT8 model reported as 11.8 KB vs 32.3 KB FP32; full system had an unresolved calibration issue.
- Other projects: Bipedal Walker RL (PPO/Gymnasium), Smart Energy Meter (ESP32/Firebase/web dashboard), Maze Solver (C++/raylib, BFS/DFS/A*) and AgriCalc (Python Tkinter, ESP32, sensors and ThingSpeak).
- Laptop: Lenovo Legion, Intel i5-10300H, GTX 1650, 16 GB RAM.
- No FPGA board is confirmed available.

## 7. Broader 13-project portfolio (long-term)

### Electronics / VLSI / Embedded
1. E1 — RV32IM pipelined RISC-V core with coverage-driven verification.
2. E2 — AXI4-Lite SoC subsystem.
3. E3 — CDC library with formal proof.
4. E4 — 256-point streaming fixed-point FFT engine.
5. E5 — ESP32 A/B OTA firmware with rollback.

### Software / AI systems
6. S1 — Transformer inference engine in C++.
7. S2 — LSM-tree storage engine.
8. S3 — Raft distributed key-value store with linearizability checker.
9. S4 — Streaming ASR pipeline.
10. S5 — Vector search engine.

### Hybrid hardware + AI
11. H1 — INT8 GEMM/convolution accelerator.
12. H2 — Custom RISC-V instruction extension on Ibex.
13. H3 — TinyML anomaly detection.

The earlier 15-day plan proposed AXI4-Lite, a mini RV32I CPU and INT8 GEMM. That plan is **not the immediate scope anymore**: the user explicitly chose to spend two days on only the AXI4-Lite project. The remaining projects stay on the long-term roadmap.

## 8. Rules for every agent continuing this work

- Read this file before continuing.
- Teach before coding; explain purpose, interface, behavior and timing.
- Introduce one concept at a time and use practical examples.
- Ask the user to reason through timing and design decisions.
- Do not silently change project scope.
- Build small modules before integration.
- A successful compile is not proof of correct hardware behavior.
- Use self-checking tests where practical and inspect waveforms.
- Record bugs, fixes, test commands, results and limitations.
- Do not claim formal verification, full AXI compliance, FPGA deployment or timing closure unless actually achieved and evidenced.
- Distinguish clearly between **completed and tested**, **implemented but not tested**, **in progress**, and **planned**.
- At each session end, update this file with the date, work completed, tests run, results, known issues and exact next step.
- Preserve the user's ownership and understanding; do not simply generate a finished project for them.

## 9. Session update template

Append a new dated entry after each session:

```markdown
### Session — YYYY-MM-DD
**Day / phase:**
**Topics learned:**
**Files/modules changed:**
**Tests/commands run:**
**Results:**
**Bugs and fixes:**
**Still incomplete:**
**Next exact step:**
```

## Current state in one sentence

The user has committed 10 hours/day for a two-day AXI4-Lite SoC subsystem prototype; Day 1 protocol learning has started, Exercise 1 was answered correctly, Exercise 2 is awaiting an answer, environment checks are pending, and no RTL implementation has yet been reported.
