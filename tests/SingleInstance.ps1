# Run on an isolated Windows test desktop with no existing Capin process.
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)] [string] $Executable,
    [Parameter(Mandatory = $true)] [string] $CopyExecutable
)

$ErrorActionPreference = 'Stop'
$Executable = (Resolve-Path -LiteralPath $Executable).Path
$CopyExecutable = (Resolve-Path -LiteralPath $CopyExecutable).Path
if ($Executable -eq $CopyExecutable) { throw 'Supply two distinct Capin directories' }
foreach ($path in @($Executable, $CopyExecutable)) {
    if ([IO.Path]::GetFileName($path) -cne 'Capin.exe') { throw "Unexpected executable name: $path" }
    foreach ($name in 'Capin.dll', 'Capin.deps.json', 'Capin.runtimeconfig.json') {
        if (!(Test-Path -LiteralPath (Join-Path (Split-Path $path) $name) -PathType Leaf)) {
            throw "Missing $name beside $path"
        }
    }
}
$session = (Get-Process -Id $PID).SessionId
if (Get-Process -Name Capin -ErrorAction SilentlyContinue | Where-Object SessionId -eq $session) {
    throw 'Capin is already running in this session. Use an isolated Windows test desktop.'
}

Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CapinTestWindow {
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr window, int command);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr window);
}
'@

$started = [Collections.Generic.List[Diagnostics.Process]]::new()
function Launch($path) {
    $process = Start-Process -FilePath $path -PassThru
    $started.Add($process)
    $process
}
function Wait-Until($description, [scriptblock] $probe) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        $result = & $probe
        if ($result) { return $result }
        Start-Sleep -Milliseconds 50
    } while ($timer.Elapsed.TotalSeconds -lt 12)
    throw "Timeout: $description"
}
function Main-Handle($process) {
    $process.Refresh()
    if (!$process.HasExited -and $process.MainWindowTitle -ceq 'Capin') {
        $process.MainWindowHandle
    }
}
function Assert-Secondary($process, $primary, $window) {
    if (!$process.WaitForExit(12000) -or $process.ExitCode -ne 0) {
        throw "Secondary PID $($process.Id) did not exit successfully"
    }
    $null = Wait-Until 'original visible, restored Capin window' {
        (Main-Handle $primary) -eq $window -and
            [CapinTestWindow]::IsWindowVisible($window) -and ![CapinTestWindow]::IsIconic($window)
    }
}
function Close-Primary($process) {
    if (!$process.CloseMainWindow() -or !$process.WaitForExit(12000) -or $process.ExitCode -ne 0) {
        throw "Primary PID $($process.Id) did not close normally"
    }
}

try {
    $first = Launch $Executable
    $window = Wait-Until 'initial primary window' { Main-Handle $first }
    Assert-Secondary (Launch $Executable) $first $window
    Assert-Secondary (Launch $CopyExecutable) $first $window
    Write-Output "PASS SI01, PID $($first.Id), HWND $window, Windows $([Environment]::OSVersion.Version), DPI $([CapinTestWindow]::GetDpiForWindow($window))"

    $element = [Windows.Automation.AutomationElement]
    $root = $element::FromHandle($window)
    $scope = [Windows.Automation.TreeScope]::Descendants
    $open = [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'OpenTranslationWorkbenchButton')
    $root.FindFirst($scope, $open).GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    $source = [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'WorkbenchSource')
    $editor = Wait-Until 'workbench source editor' { $root.FindFirst($scope, $source) }
    $draft = 'Capin single-instance draft'
    $editor.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($draft)
    foreach ($state in 'minimized', 'hidden') {
        if ($state -eq 'minimized') {
            if (![CapinTestWindow]::ShowWindowAsync($window, 6)) { throw 'Cannot minimize the window' }
            $null = Wait-Until 'minimized window' { [CapinTestWindow]::IsIconic($window) }
        } else {
            $more = [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'WorkbenchOptionsButton')
            $root.FindFirst($scope, $more).GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            $hide = [Windows.Automation.AndCondition]::new(
                [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'HideToTray'),
                [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, $first.Id))
            $item = Wait-Until 'workbench HideToTray menu item' {
                $element::RootElement.FindFirst($scope, $hide)
            }
            $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            $null = Wait-Until 'hidden window' { ![CapinTestWindow]::IsWindowVisible($window) }
        }
        Assert-Secondary (Launch $CopyExecutable) $first $window
        $root = $element::FromHandle($window)
        $editor = $root.FindFirst($scope, $source)
        if (!$editor -or $editor.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne $draft) {
            throw "Workbench draft changed after restoring window state $state"
        }
    }
    Write-Output 'PASS SI02, minimized and hidden window restored with the same draft'
    Close-Primary $first

    $coldFirst = Launch $Executable
    $coldSecond = Launch $CopyExecutable
    if (Main-Handle $coldFirst) { throw 'The second cold launch arrived after the first window. Rerun SI03.' }
    $cold = @($coldFirst; $coldSecond; Launch $Executable; Launch $CopyExecutable)
    $winner = Wait-Until 'cold-start primary' {
        foreach ($process in $cold) {
            if (Main-Handle $process) { return $process }
        }
    }
    $window = Main-Handle $winner
    foreach ($process in $cold) {
        if ($process.Id -ne $winner.Id) { Assert-Secondary $process $winner $window }
    }
    Close-Primary $winner
    $restart = Launch $CopyExecutable
    $null = Wait-Until 'primary after normal exit' { Main-Handle $restart }
    if (!$restart.CloseMainWindow()) { throw "Could not close restart PID $($restart.Id)" }
    $wasExiting = !$restart.HasExited
    $successor = Launch $Executable
    if (!$restart.WaitForExit(12000) -or $restart.ExitCode -ne 0) {
        throw "Restart PID $($restart.Id) did not close normally"
    }
    $null = Wait-Until 'primary started immediately after close request' { Main-Handle $successor }
    Close-Primary $successor
    Write-Output "PASS SI03, one survivor from four cold launches (PID $($winner.Id)), restarted as PID $($restart.Id) and immediately relaunched as PID $($successor.Id), previous process alive before relaunch: $wasExiting"
} finally {
    foreach ($process in $started) {
        if (!$process.HasExited) { $null = $process.CloseMainWindow(); $null = $process.WaitForExit(2000) }
        if (!$process.HasExited) { $process.Kill(); $null = $process.WaitForExit(2000) }
        $process.Dispose()
    }
}
