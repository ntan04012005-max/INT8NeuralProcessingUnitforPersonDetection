# run_all.ps1 -- bien dich va chay lai TOAN BO testbench cua Do an 2 (U01) bang mot lenh.
#
# Cach chay (PowerShell, trong thu muc U01_DA2_tong_hop):
#     powershell -ExecutionPolicy Bypass -File scripts\run_all.ps1
# Tuy chon:  -VsimBin "D:\altera\modelsim_ase\win32aloem"   (thu muc chua vsim.exe)
#            -Quick                                        (bo qua cac bai lau nhat)
#
# Hai thu vien:
#   sim_work\work_real : RTL THAT (bo nhan Booth muc cong)
#   sim_work\work_fast : giong het, chi thay mac_unit / brentkung_adder bang ban hanh vi
#                        (sim_fast\) de ModelSim ALTERA Starter khong bi giam toc
# Ket qua: results\logs\*.log va bang tong hop results\regression.txt

param(
    [string]$VsimBin = "D:\altera\modelsim_ase\win32aloem",
    [switch]$Quick
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$Lib  = Join-Path $Root "sim_work"
$Logs = Join-Path $Root "results\logs"
New-Item -ItemType Directory -Force $Lib, $Logs | Out-Null
$vlib = Join-Path $VsimBin "vlib.exe"; $vlog = Join-Path $VsimBin "vlog.exe"; $vsim = Join-Path $VsimBin "vsim.exe"

$M = Join-Path $Root "MAC-array"; $C = Join-Path $Root "npu_ctrl_ref"; $T = Join-Path $Root "npu_top"
$pkg  = @("$Root\common\npu_if_pkg.sv", "$C\npu_ctrl_pkg.sv")
$rtlB = @("ram_1r1w", "act_sram", "line_buffer", "loader", "writeback", "pool_unit", "addr_gen", "layer_ctrl", "npu_ctrl") |
        ForEach-Object { "$C\$_.sv" }
$rtlA = @("col_adder_tree", "pe_array", "act_dist", "mac_core", "epilogue", "win_shift", "ob_fifo", "npu_datapath") |
        ForEach-Object { "$M\$_.sv" }
$mulReal = @("$M\Booth_Encoder.v", "$M\Partial_Products.v", "$M\Partial_Products_Adder.v", "$M\brentkung_adder.sv", "$M\mac_unit.sv")
$mulFast = @("$Root\sim_fast\brentkung_adder_beh.sv", "$Root\sim_fast\mac_unit_beh.sv")
$tbs = @("$M\tb_mac_unit.sv", "$M\tb_pe_array.sv", "$M\tb_mac_core.sv", "$M\tb_epilogue.sv", "$M\tb_win_shift.sv",
         "$M\tb_npu_datapath.sv", "$C\tb_addr_gen.sv", "$C\tb_loader.sv", "$C\tb_writeback.sv", "$C\tb_pool_unit.sv",
         "$T\npu_top.sv", "$T\tb_npu_top.sv")

Write-Host "== Bien dich =="
if (-not (Test-Path "$Root\sim_fast\mac_unit_beh.sv")) { python "$Root\sim_fast\make_mac_unit_beh.py" }
foreach ($kind in @("real", "fast")) {
    $w = Join-Path $Lib "work_$kind"
    if (-not (Test-Path $w)) { & $vlib $w | Out-Null }
    $mul = if ($kind -eq "real") { $mulReal } else { $mulFast }
    $files = $pkg + $rtlB + $mul + $rtlA + $tbs
    $out = & $vlog -sv -work $w @files 2>&1
    $err = $out | Select-String -Pattern "\*\* Error"
    if ($err) { $err; throw "Bien dich thu vien $kind loi" }
    Write-Host "  thu vien $kind : OK"
}

# Anh bo nho cho tb_npu_top (anh ngau nhien seed 0 neu chua co)
if (-not (Test-Path "$T\npu_images.txt")) {
    Write-Host "== Sinh npu_images.txt (anh ngau nhien, seed 0) =="
    Push-Location $T; python gen_npu_images.py --seed 0 | Out-Null; Pop-Location
}

# (ten, thu muc chay, thu vien, tham so them, bai lau?)
$runs = @(
    @("tb_mac_unit",      $M, "real", @(),                                                     $true),
    @("tb_pe_array",      $M, "fast", @(),                                                     $false),
    @("tb_pe_array",      $M, "fast", @("-gBYPASS=1"),                                         $false),
    @("tb_mac_core",      $M, "fast", @(),                                                     $false),
    @("tb_mac_core",      $M, "fast", @("+VEC=pe_array_reference/vectors/vww_layers.txt"),     $false),
    @("tb_epilogue",      $M, "real", @(),                                                     $false),
    @("tb_win_shift",     $M, "real", @(),                                                     $false),
    @("tb_npu_datapath",  $M, "fast", @(),                                                     $true),
    @("tb_addr_gen",      $C, "real", @(),                                                     $false),
    @("tb_loader",        $C, "real", @(),                                                     $false),
    @("tb_writeback",     $C, "real", @(),                                                     $false),
    @("tb_pool_unit",     $C, "real", @(),                                                     $false),
    @("tb_npu_top",       $T, "fast", @(),                                                     $true)
)

$summary = @()
$i = 0
foreach ($r in $runs) {
    $i++
    $name, $dir, $kind, $extra, $slow = $r
    if ($Quick -and $slow) { $summary += "{0,-2} {1,-18} {2,-50} BO QUA (-Quick)" -f $i, $name, ($extra -join " "); continue }
    $log = Join-Path $Logs ("{0:D2}_{1}.log" -f $i, $name)
    $t0 = Get-Date
    Push-Location $dir
    & $vsim -c -lib (Join-Path $Lib "work_$kind") -l $log -wlfdeleteonquit -wlf (Join-Path $Lib "v$i.wlf") @extra $name `
        -do "run -all; quit -f" 2>&1 | Out-Null
    Pop-Location
    $sec = [int]((Get-Date) - $t0).TotalSeconds
    $txt = Get-Content $log -Raw
    $res = if ($txt -match "ALL TESTS PASSED") { "PASS" } else { "FAIL" }
    $line = "{0,-2} {1,-18} {2,-50} {3,-5} {4,4} s" -f $i, "$name[$kind]", ($extra -join " "), $res, $sec
    Write-Host $line
    $summary += $line
}
$summary | Set-Content (Join-Path $Root "results\regression.txt")
Write-Host "== Xong. Bang tong hop: results\regression.txt =="
