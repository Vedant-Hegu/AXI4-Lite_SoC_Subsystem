# AXI4-Lite SoC Explorer — Public Release Checklist

Pre-publish audit checklist for `AXI4_Lite_Project` prior to pushing to a public GitHub repository.

---

## 1. Repository & Tracking Hygiene
- [x] `.gitignore` created covering `.venv/`, `frontend/node_modules/`, `frontend/dist/`, `__pycache__/`, `.pytest_cache/`, `sim/*.vvp`, `sim/*.vcd`, `sim/explorer_build/`, `sim/results.xml`, and `synth/axi4_lite_soc_top_netlist.v`.
- [x] Root `requirements.txt` provided alongside complete `backend/requirements.txt` (`find_libpython>=0.5.0` explicit) and `desktop/requirements.txt` (`pytest>=9.0.0` included).
- [x] Actual Web and Desktop screenshots saved under `docs/screenshots/` and embedded via relative paths in `README.md`.
- [x] `docs/PROJECT_SHOWCASE.md` and `docs/DEMO_SCRIPT.md` added for technical readers and live walkthroughs.
- [x] No credentials, tokens, `.env` secrets, or API keys present anywhere in the repository.
- [x] Production RTL (`rtl/*.v`) and Verilog testbenches (`tb/*.v`) remain completely unmodified.

## 2. Verification & Build Checks (Re-run Before Tagging Release)
- [ ] Run RTL + Yosys regression: `powershell -ExecutionPolicy Bypass -File scripts/run_regression.ps1` (`10/10` testbenches + Yosys PASS, `0` latches).
- [ ] Run Python backend & desktop suites: `.\.venv\Scripts\python.exe -m pytest -v backend\tests desktop\tests`.
- [ ] Run frontend typecheck, production bundle, and tests: `Set-Location frontend; npm.cmd run build; npm.cmd test`.
- [ ] Verify `AXI4_Lite_Project_Review.zip` and `REVIEW_PACKAGE_MANIFEST.md` match current source files (no temporary `.vvp`/`.vcd`/`node_modules`/`.venv` included).

## 3. Manual Steps Required Before Public GitHub Push
- [ ] Review `git status` after initializing or inspecting local repository state to confirm `.gitignore` skips `.venv/`, `frontend/node_modules/`, `frontend/dist/`, `sim/*.vvp`, `sim/*.vcd`, `sim/explorer_build/`, and `synth/axi4_lite_soc_top_netlist.v`.
- [ ] Decide whether to keep `AXI4_Lite_Project_Review.zip` locally for offline grading/submission or exclude `*.zip` before pushing to GitHub (~2 MB binary).
- [ ] Test setup once on a fresh machine or clean directory (verify `iverilog`/`vvp` `>= 13.0` and `yosys` on `PATH` and run `pip install -r requirements.txt` + `npm install`). **Note:** Fresh-machine setup on an unconfigured OS has not yet been executed externally; setup steps were verified only in this configured Windows environment.
- [ ] Add an open-source `LICENSE` file (e.g., MIT) if publishing publicly on GitHub.
- [ ] Create GitHub remote and push explicitly when ready (`git init`/remote creation deliberately left unexecuted until user approval).
