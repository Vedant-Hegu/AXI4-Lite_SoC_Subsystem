<#
.SYNOPSIS
    Automated build, simulation, and synthesis regression runner for the AXI4-Lite SoC Subsystem.
.DESCRIPTION
    1. Compiles every unit, system, and randomized/stress testbench using iverilog (-g2005 -Wall).
    2. Runs all simulations using vvp.
    3. Verifies PASS/FAIL markers and checks for [FAIL]/[ERROR]/[PROTO VIOLATION]/[REF MISMATCH]/[FATAL].
    4. Runs Yosys elaboration & synthesis check (synth/synth.ys).
    5. Saves a consolidated regression report to sim/regression_report.md.
    6. Exits with nonzero status (1) if any compilation, simulation, or synthesis check fails.
#>

param(
    [string]$Seed = "",
    [string]$ReportPath = "sim/regression_report.md"
)

$ErrorActionPreference = "Continue"

$ProjectRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Push-Location $ProjectRoot

try {
    New-Item -ItemType Directory -Force -Path "sim", "synth" | Out-Null

    $Targets = @(
        @{
            Name       = "tb_axi4_lite_slave_if"
            Sources    = @("rtl/axi4_lite_slave_if.v", "tb/axi4_lite_protocol_monitor.v", "tb/tb_axi4_lite_slave_if.v")
            Vvp        = "sim/tb_axi4_lite_slave_if.vvp"
            PassMarker = "ALL TESTS PASSED \(tb_axi4_lite_slave_if\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_reg_bank"
            Sources    = @("rtl/reg_bank.v", "tb/tb_reg_bank.v")
            Vvp        = "sim/tb_reg_bank.vvp"
            PassMarker = "ALL TESTS PASSED \(tb_reg_bank\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_ctrl_status_regs"
            Sources    = @("rtl/ctrl_status_regs.v", "tb/tb_ctrl_status_regs.v")
            Vvp        = "sim/tb_ctrl_status_regs.vvp"
            PassMarker = "ALL TESTS PASSED \(tb_ctrl_status_regs\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_addr_decoder"
            Sources    = @("rtl/addr_decoder.v", "tb/tb_addr_decoder.v")
            Vvp        = "sim/tb_addr_decoder.vvp"
            PassMarker = "ALL TESTS PASSED \(tb_addr_decoder\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_gpio_periph"
            Sources    = @("rtl/gpio_periph.v", "tb/tb_gpio_periph.v")
            Vvp        = "sim/tb_gpio_periph.vvp"
            PassMarker = "ALL TESTS PASSED \(tb_gpio_periph\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_resp_router"
            Sources    = @("rtl/resp_router.v", "tb/tb_resp_router.v")
            Vvp        = "sim/tb_resp_router.vvp"
            PassMarker = "ALL TESTS PASSED \(tb_resp_router\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_axi4_lite_scoreboard"
            Sources    = @("tb/axi4_lite_soc_ref_model.v", "tb/tb_axi4_lite_scoreboard.v")
            Vvp        = "sim/tb_axi4_lite_scoreboard.vvp"
            PassMarker = "ALL TESTS PASSED \(tb_axi4_lite_scoreboard\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_axi4_lite_soc_top"
            Sources    = @(
                "rtl/axi4_lite_slave_if.v", "rtl/addr_decoder.v", "rtl/reg_bank.v",
                "rtl/ctrl_status_regs.v", "rtl/gpio_periph.v", "rtl/resp_router.v",
                "rtl/axi4_lite_soc_top.v", "tb/axi4_lite_protocol_monitor.v",
                "tb/axi4_lite_soc_ref_model.v", "tb/tb_axi4_lite_soc_top.v"
            )
            Vvp        = "sim/tb_axi4_lite_soc_top.vvp"
            PassMarker = "SYSTEM TESTS PASSED \(tb_axi4_lite_soc_top\)"
            ExtraArgs  = @()
        },
        @{
            Name       = "tb_axi4_lite_soc_rand_stress"
            Sources    = @(
                "rtl/axi4_lite_slave_if.v", "rtl/addr_decoder.v", "rtl/reg_bank.v",
                "rtl/ctrl_status_regs.v", "rtl/gpio_periph.v", "rtl/resp_router.v",
                "rtl/axi4_lite_soc_top.v", "tb/axi4_lite_protocol_monitor.v",
                "tb/axi4_lite_coverage.v", "tb/axi4_lite_soc_ref_model.v",
                "tb/tb_axi4_lite_soc_rand_stress.v"
            )
            Vvp        = "sim/tb_axi4_lite_soc_rand_stress.vvp"
            PassMarker = "STATUS: ALL RANDOMIZED & STRESS TESTS PASSED"
            ExtraArgs  = if ($Seed -ne "") { @("+SEED=$Seed") } else { @() }
        },
        @{
            Name       = "tb_axi4_lite_soc_wait"
            Sources    = @(
                "rtl/axi4_lite_slave_if.v", "rtl/addr_decoder.v", "rtl/reg_bank.v",
                "rtl/ctrl_status_regs.v", "rtl/gpio_periph.v", "rtl/resp_router.v",
                "tb/axi4_lite_soc_wait_wrapper.v", "tb/axi4_lite_protocol_monitor.v",
                "tb/axi4_lite_coverage.v", "tb/axi4_lite_soc_ref_model.v",
                "tb/tb_axi4_lite_soc_wait.v"
            )
            Vvp        = "sim/tb_axi4_lite_soc_wait.vvp"
            PassMarker = "WAIT TESTS PASSED \(tb_axi4_lite_soc_wait\)"
            ExtraArgs  = @()
        }
    )

    $Results = @()
    $AnyFailed = $false
    $StartTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss"

    Write-Host "============================================================"
    Write-Host "AXI4-Lite SoC Regression Started: $StartTime"
    Write-Host "============================================================"

    foreach ($t in $Targets) {
        $name = $t.Name
        Write-Host "`n---> [$name] Compiling..."
        $compileArgs = @("-g2005", "-Wall", "-o", $t.Vvp) + $t.Sources
        $compileOut = (& iverilog @compileArgs 2>&1) | Out-String
        $compileRc = $LASTEXITCODE
        $compileWarn = ($compileOut -match "warning:")
        $compileStatus = if ($compileRc -eq 0) { if ($compileWarn) { "PASS (WARN)" } else { "PASS" } } else { "FAIL" }

        $simStatus = "SKIP"
        $summaryLine = ""
        $simOut = ""

        if ($compileRc -ne 0) {
            $AnyFailed = $true
            Write-Host "[$name] COMPILE FAILED (exit=$compileRc)"
            Write-Host $compileOut
            $summaryLine = "Compile error"
        } else {
            Write-Host "---> [$name] Simulating..."
            $vvpArgs = @($t.Vvp) + $t.ExtraArgs
            $simOut = (& vvp @vvpArgs 2>&1) | Out-String
            $simRc = $LASTEXITCODE

            $hasPass = ($simOut -match $t.PassMarker)
            $hasBadLines = ($simOut -match "\[(FAIL|ERROR|PROTO VIOLATION|REF MISMATCH|FATAL)\]")

            if ($simRc -eq 0 -and $hasPass -and -not $hasBadLines) {
                $simStatus = "PASS"
                $matchLine = ($simOut -split "`r?`n" | Where-Object { $_ -match $t.PassMarker } | Select-Object -First 1)
                $summaryLine = $matchLine.Trim()
                Write-Host "[$name] PASS: $summaryLine"
            } else {
                $simStatus = "FAIL"
                $AnyFailed = $true
                $summaryLine = "Simulation failed (rc=$simRc, passMarker=$hasPass, errFlag=$hasBadLines)"
                Write-Host "[$name] FAIL: $summaryLine"
                Write-Host $simOut
            }
        }

        $Results += [PSCustomObject]@{
            Target      = $name
            Compile     = $compileStatus
            Simulation  = $simStatus
            Summary     = $summaryLine
            SimOutput   = $simOut
            CompileOut  = $compileOut
        }
    }

    # Yosys synthesis & quality check
    Write-Host "`n---> [yosys_synth] Running synth/synth.ys..."
    $synthOut = (& yosys -q -l synth/synth.log -s synth/synth.ys 2>&1) | Out-String
    $synthRc = $LASTEXITCODE
    $synthLog = if (Test-Path "synth/synth.log") { Get-Content "synth/synth.log" -Raw } else { "" }
    $synthZeroProblems = ($synthLog -match "Found and reported 0 problems")
    $synthHasLatch = ($synthLog -cmatch "(?m)^Latch inferred" -or $synthLog -match '\$dlatch')
    $synthStatus = if ($synthRc -eq 0 -and $synthZeroProblems -and -not $synthHasLatch) { "PASS" } else { "FAIL" }
    if ($synthStatus -ne "PASS") { $AnyFailed = $true }
    Write-Host "[yosys_synth] $synthStatus (rc=$synthRc, zeroProblems=$synthZeroProblems, latch=$synthHasLatch)"

    # Build consolidated markdown regression report
    $EndTime = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $OverallStatus = if ($AnyFailed) { "FAILED" } else { "PASSED" }

    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine("# AXI4-Lite SoC Subsystem — Regression Report")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("- **Started**: $StartTime")
    [void]$sb.AppendLine("- **Finished**: $EndTime")
    [void]$sb.AppendLine("- **Overall Status**: **$OverallStatus**")
    if ($Seed -ne "") {
        [void]$sb.AppendLine("- **Seed Override**: ``$Seed``")
    } else {
        [void]$sb.AppendLine("- **Seed**: Default reproducible seed (``0x20261215`` / ``539365909``)")
    }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("## Testbench Results")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine('| Target | Compile (`-g2005 -Wall`) | Simulation | Summary |')
    [void]$sb.AppendLine("| :--- | :---: | :---: | :--- |")
    foreach ($r in $Results) {
        [void]$sb.AppendLine("| ``$($r.Target)`` | $($r.Compile) | **$($r.Simulation)** | $($r.Summary) |")
    }
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("## Synthesis Check (`synth/synth.ys`)")
    [void]$sb.AppendLine("")
    [void]$sb.AppendLine("- **Status**: **$synthStatus**")
    [void]$sb.AppendLine("- **Exit Code**: $synthRc")
    [void]$sb.AppendLine("- **Latches Inferred**: $synthHasLatch")
    [void]$sb.AppendLine("- **Log File**: [synth/synth.log](../synth/synth.log)")

    # Include Coverage & Verification Summary from rand_stress run
    $randRes = $Results | Where-Object { $_.Target -eq "tb_axi4_lite_soc_rand_stress" } | Select-Object -First 1
    if ($randRes -and $randRes.SimOutput) {
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine("## Randomized & Stress Run Output")
        [void]$sb.AppendLine("")
        [void]$sb.AppendLine('```text')
        [void]$sb.AppendLine($randRes.SimOutput.Trim())
        [void]$sb.AppendLine('```')
    }

    Set-Content -Path $ReportPath -Value $sb.ToString() -Encoding UTF8

    Write-Host "`n============================================================"
    Write-Host "REGRESSION $OverallStatus | Report saved to: $ReportPath"
    Write-Host "============================================================"

    if ($AnyFailed) { exit 1 } else { exit 0 }
} finally {
    Pop-Location
}
