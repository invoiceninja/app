# Puts the Windows tray timer (windows/runner/tray_timer.cpp) through everything
# that could crash the app, and fails if it does, or if the ninja (drawn in
# Dart, frame by frame) can't be drawn and put on the icon, with the window
# shown or hidden. Run on Windows, after
#   flutter build windows --release -t tools/tray_smoke/main.dart
param([string]$Exe = "build\windows\x64\runner\Release\InvoiceNinja.exe")
$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class Win {
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern IntPtr FindWindow(string cls, string title);
  [DllImport("user32.dll")]
  public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")]
  public static extern IntPtr SendMessageTimeout(IntPtr h, uint m, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr result);
  [DllImport("user32.dll")]
  public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern uint RegisterWindowMessage(string name);
  [DllImport("user32.dll")]
  public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")]
  public static extern IntPtr GetParent(IntPtr h);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  public static extern int GetClassName(IntPtr h, System.Text.StringBuilder name, int length);
  public delegate bool EachWindow(IntPtr h, IntPtr data);
  [DllImport("user32.dll")]
  public static extern bool EnumWindows(EachWindow each, IntPtr data);
  // What Flutter counts before it asks Dart whether to quit: the windows of a
  // process that nothing owns. It asks only with one left.
  public static string Unowned(int pid) {
    var found = new System.Collections.Generic.List<string>();
    EnumWindows((h, _) => {
      uint owner;
      GetWindowThreadProcessId(h, out owner);
      if (owner == (uint)pid && GetParent(h) == IntPtr.Zero) {
        var name = new System.Text.StringBuilder(256);
        GetClassName(h, name, 256);
        found.Add(name + (IsWindowVisible(h) ? "" : " (hidden)"));
      }
      return true;
    }, IntPtr.Zero);
    return string.Join(", ", found);
  }
}
'@

$log = Join-Path $env:TEMP 'tray-smoke.log'
Remove-Item $log -ErrorAction SilentlyContinue
$env:NINJA_TRAY_SMOKE_LOG = $log
$app = Start-Process -FilePath (Resolve-Path $Exe) -PassThru
# Or its exit code is never known.
$null = $app.Handle

function Fail([string]$why) {
  Write-Host "::error::$why"
  if (Test-Path $log) { Get-Content $log | Write-Host }
  if (-not $app.HasExited) { $app.Kill() }
  exit 1
}
function Alive([string]$after) {
  Start-Sleep -Milliseconds 1500
  if ($app.HasExited) {
    Fail ("The app died after {0}: 0x{1:X8}" -f $after, $app.ExitCode)
  }
  Write-Host "ok: $after"
}
function Until([string]$what, [scriptblock]$test, [int]$seconds = 60) {
  for ($i = 0; $i -lt $seconds * 4; $i++) {
    if ($app.HasExited) { Fail ("The app died before {0}: 0x{1:X8}" -f $what, $app.ExitCode) }
    if (& $test) { Write-Host "ok: $what"; return }
    Start-Sleep -Milliseconds 250
  }
  Fail "Never: $what"
}
function Logged([string]$line) { (Test-Path $log) -and ((Get-Content $log) -contains $line) }
# The ninja's frames that reached the icon, from the line $after on: drawn,
# with the disc in them (at least half the square solid), and taken.
function Frames([string]$after) {
  $lines = @(Get-Content $log)
  $from = if ($after -eq '') { 0 } else { [Array]::IndexOf($lines, $after) }
  if ($from -lt 0) { return @() }
  @($lines[$from..($lines.Count - 1)] | Where-Object {
    $_ -match '^ICON (\d+) opaque=(\d+) set$' -and [int]$Matches[2] -gt ([int]$Matches[1] * [int]$Matches[1] / 2)
  })
}
function NoFailedFrames {
  $failed = @(Get-Content $log | Where-Object { $_ -like 'ICON FAILED*' })
  if ($failed.Count -gt 0) { Fail ('A frame was not put on the icon: ' + $failed[0]) }
}

Until 'it starts' { Logged 'READY' } 120
$drawn = Frames ''
if ($drawn.Count -eq 0) { Fail 'The ninja was never drawn on the icon' }
NoFailedFrames
Write-Host ("ok: the ninja drawn, {0} frames" -f $drawn.Count)
$main = [Win]::FindWindow('FLUTTER_RUNNER_WIN32_WINDOW', 'Invoice Ninja')
$tray = [Win]::FindWindow('InvoiceNinjaTray', $null)
if ($main -eq [IntPtr]::Zero -or $tray -eq [IntPtr]::Zero) { Fail 'A window is missing' }

# With no taskbar there is no icon, and closing the window rightly quits.
if ([Win]::FindWindow('Shell_TrayWnd', $null) -eq [IntPtr]::Zero) { Fail 'This machine has no taskbar' }

$icon = 0x8001       # WM_APP + 1
$close = 0x0010
$cancel = 0x001F     # WM_CANCELMODE: closes an open menu
function Post($window, [uint32]$message, [int]$l = 0) {
  $null = [Win]::PostMessage($window, $message, [IntPtr]::Zero, [IntPtr]$l)
}

# NIN_SELECT, NIN_KEYSELECT, WM_CONTEXTMENU; and one twice over, as Enter is.
foreach ($event in 0x400, 0x401, 0x7B) {
  Post $tray $icon $event
  Post $tray $icon $event
  Alive ("the menu opening on 0x{0:X}" -f $event)
  Post $tray $cancel
  Alive 'it closing'
}

# Explorer restarting, the theme changing, the display's scale, its sleep.
Post $tray ([Win]::RegisterWindowMessage('TaskbarCreated'))
foreach ($message in 0x02E0, 0x007E) { Post $tray $message }
# WM_SETTINGCHANGE, which can't be posted.
$result = [IntPtr]::Zero
$null = [Win]::SendMessageTimeout($tray, 0x001A, [IntPtr]::Zero, [IntPtr]::Zero, 0, 5000, [ref]$result)
Alive 'the taskbar changing'
Post $tray $close
Alive "its own window being closed"

# The window hides, and comes back.
Post $main $close
Until 'closing hides it' { -not [Win]::IsWindowVisible($main) } 10
Until 'Dart is told' { Logged 'CLOSED' } 10
# Closing hides the window while a timer runs, and the icon goes on moving:
# dart:ui must still draw with no window on screen (docs/menu-bar-timer.md).
Until 'a move played with the window hidden' { Logged 'HIDDEN DONE' } 30
if ([Win]::IsWindowVisible($main)) { Fail 'The window came back while the ninja moved' }
$hidden = Frames 'CLOSED'
if ($hidden.Count -lt 5) { Fail ("Only {0} frames reached the icon with the window hidden" -f $hidden.Count) }
NoFailedFrames
Write-Host ("ok: {0} frames drawn and shown with the window hidden" -f $hidden.Count)

Post $tray $icon 0x400
Alive 'the menu, with the window hidden'
Post $tray $cancel
$second = Start-Process -FilePath (Resolve-Path $Exe) -PassThru
$null = $second.Handle
if (-not $second.WaitForExit(20000)) { $second.Kill(); Fail 'A second copy kept running' }
Until 'opening it again shows it' { [Win]::IsWindowVisible($main) } 10
Post $tray $icon 0x400
Start-Sleep -Milliseconds 700
Post $main $close
Alive 'closing it with the menu open'
Post $tray $cancel

Write-Host ('Windows that count: ' + [Win]::Unowned($app.Id))

# With the session ending the close is meant, and Dart is asked first.
Post $main 0x0016 0   # WM_ENDSESSION, not ending
Alive 'a session that does not end'
$null = [Win]::PostMessage($main, 0x0016, [IntPtr]1, [IntPtr]1)
Start-Sleep -Milliseconds 500
if (-not $app.HasExited) { Post $main $close }
if (-not $app.WaitForExit(20000)) { Fail 'It would not quit' }
if ($app.ExitCode -ne 0) { Fail ("It quit with 0x{0:X8}" -f $app.ExitCode) }
if (-not (Logged 'EXIT ASKED')) { Fail 'Dart was not asked before it quit' }
Write-Host 'ok: it quits'
Get-Content $log | Write-Host
