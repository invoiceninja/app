# Crashes the app the way a native crash does, as a user who allows crash
# reports, and fails unless the runner wrote the report the app sends on its
# next start (docs/windows-hang-reports.md). Run on Windows, after
#   flutter build windows --release -t tools/tray_smoke/main.dart
param([string]$Exe = "build\windows\x64\runner\Release\InvoiceNinja.exe")
$ErrorActionPreference = 'Stop'

function Fail([string]$why) {
  Write-Host "::error::$why"
  if (Test-Path $log) { Get-Content $log | Write-Host }
  exit 1
}

# No "stopped working" dialog to hold the crashed process open.
$wer = 'HKCU:\Software\Microsoft\Windows\Windows Error Reporting'
New-Item -Path $wer -Force | Out-Null
Set-ItemProperty -Path $wer -Name DontShowUI -Value 1 -Type DWord

$reports = Join-Path $env:LOCALAPPDATA 'InvoiceNinja\hangs'
Get-ChildItem $reports -Filter 'crash-*' -ErrorAction SilentlyContinue | Remove-Item

$log = Join-Path $env:TEMP 'crash-smoke.log'
Remove-Item $log -ErrorAction SilentlyContinue
$env:NINJA_TRAY_SMOKE_LOG = $log
$env:NINJA_CRASH_SMOKE = '1'
$app = Start-Process -FilePath (Resolve-Path $Exe) -PassThru
$null = $app.Handle
if (-not $app.WaitForExit(120000)) {
  Write-Host "responding: $($app.Responding)"
  Get-ChildItem $reports -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "file: $($_.Name) $($_.Length)" }
  Get-ChildItem $reports -Filter 'crash-*.json' -ErrorAction SilentlyContinue | ForEach-Object { Get-Content $_.FullName -Raw | Write-Host }
  Get-Process InvoiceNinja, WerFault -ErrorAction SilentlyContinue | ForEach-Object { Write-Host "process: $($_.Name) $($_.Id)" }
  $app.Kill()
  Fail 'it did not crash within two minutes'
}
if (-not ((Test-Path $log) -and ((Get-Content $log) -contains 'CRASHING'))) {
  Fail "it exited ($($app.ExitCode)) before it crashed"
}
Write-Host ("ok: it crashed, exit code 0x{0:X8}" -f $app.ExitCode)

$sidecar = Get-ChildItem $reports -Filter 'crash-*.json' -ErrorAction SilentlyContinue |
  Select-Object -First 1
if ($null -eq $sidecar) { Fail "no crash report in $reports" }
$report = Get-Content $sidecar.FullName -Raw | ConvertFrom-Json
Write-Host "report: $(Get-Content $sidecar.FullName -Raw)"
if ($report.kind -ne 'crash') { Fail "kind is $($report.kind)" }
if ($report.exceptionCode -ne '0xC0000005') { Fail "exception $($report.exceptionCode)" }
if ($report.module -ne 'ucrtbase.dll') { Fail "module $($report.module)" }
if ($report.access -ne 'read' -or $report.nearNull -ne $true) { Fail 'not a null read' }
if (-not $report.dump) { Fail "no dump: $($report.dumpError)" }
$dump = Join-Path $reports $report.dump
if (-not (Test-Path $dump) -or (Get-Item $dump).Length -lt 1024) { Fail 'the dump is missing or empty' }
Write-Host "ok: a report of a $($report.exceptionCode) in $($report.module), with a $((Get-Item $dump).Length)-byte dump"
