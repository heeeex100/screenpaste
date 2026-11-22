# Run on an unlocked Windows desktop after building Desktop.csproj.
[CmdletBinding()]
param(
    [string] $Executable,
    [string] $AssemblyDirectory,
    [string] $EvidenceDirectory,
    [switch] $Design,
    [switch] $RealCapture,
    [switch] $Ocr
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DodoTestInput {
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint data, UIntPtr info);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern IntPtr GetLastActivePopup(IntPtr window);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, UIntPtr info);
}
'@
$element = [Windows.Automation.AutomationElement]
$desc = [Windows.Automation.TreeScope]::Descendants
$children = [Windows.Automation.TreeScope]::Children
$desktop = $element::RootElement

function Wait-For($label, [scriptblock] $probe) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    do {
        if ($app.HasExited) { throw "App exited with code $($app.ExitCode) while waiting for $label" }
        $value = & $probe
        if ($value) { return $value }
        Start-Sleep -Milliseconds 100
    } while ($timer.Elapsed.TotalSeconds -lt 8)
    throw "Timeout waiting for $label"
}
function By-Id($root, $id) {
    $condition = [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, $id)
    $root.FindFirst($desc, $condition)
}
function Window-ById($id) {
    $condition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
        [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, $id))
    $desktop.FindFirst($children, $condition)
}
function Press-Button($root, $id) {
    $button = Wait-For $id { By-Id $root $id }
    if (!$button.Current.IsEnabled) { throw "$id is disabled" }
    $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Expect-Text($root, $id, $text) {
    $null = Wait-For "$id = $text" {
        $label = By-Id $root $id
        $label -and !$label.Current.IsOffscreen -and $label.Current.Name -eq $text
    }
}
function Save-Evidence($window, $name, $cropTo = $null) {
    if (!$EvidenceDirectory) { return }
    $folder = [IO.Directory]::CreateDirectory($EvidenceDirectory)
    $rect = $window.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$rect.Width, [int]$rect.Height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $dc = $graphics.GetHdc()
    try {
        if (![DodoTestInput]::PrintWindow([IntPtr]$window.Current.NativeWindowHandle, $dc, 2)) {
            throw "Could not capture $name"
        }
    } finally { $graphics.ReleaseHdc($dc); $graphics.Dispose() }
    try {
        $path = Join-Path $folder.FullName $name
        if ($cropTo) {
            $bounds = $cropTo
            $relative = [Drawing.Rectangle]::new([int]($bounds.Left - $rect.Left),
                [int]($bounds.Top - $rect.Top), [int]$bounds.Width, [int]$bounds.Height)
            $relative = [Drawing.Rectangle]::Intersect($relative, [Drawing.Rectangle]::new(0, 0, $bitmap.Width, $bitmap.Height))
            $crop = $bitmap.Clone($relative, $bitmap.PixelFormat)
            try { $crop.Save($path, [Drawing.Imaging.ImageFormat]::Png) }
            finally { $crop.Dispose() }
        } else {
            $bitmap.Save($path, [Drawing.Imaging.ImageFormat]::Png)
        }
    } finally { $bitmap.Dispose() }
}
function Focus-Window($window) {
    if ($window.Current.ProcessId -ne $app.Id) { throw 'Unexpected process for focus target' }
    $hwnd = [IntPtr]$window.Current.NativeWindowHandle
    $null = [DodoTestInput]::SetForegroundWindow($hwnd)
    $null = Wait-For 'test window focus' { [DodoTestInput]::GetForegroundWindow() -eq $hwnd }
}
function Surface-Point($x, $y) {
    $bounds = $surface.Current.BoundingRectangle
    $scale = [Math]::Min($bounds.Width / 720, $bounds.Height / 420)
    [Windows.Point]::new(
        [Math]::Round($bounds.Left + ($bounds.Width - 720 * $scale) / 2 + $x * $scale),
        [Math]::Round($bounds.Top + ($bounds.Height - 420 * $scale) / 2 + $y * $scale))
}
function Check-Point($point, $id) {
    $hit = $element::FromPoint($point)
    if (!$hit -or $hit.Current.ProcessId -ne $app.Id) { throw "Selection surface is obscured at $point" }
    while ($hit -and $hit.Current.AutomationId -ne $id) {
        $hit = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($hit)
    }
    if (!$hit) { throw "Point $point is outside $id" }
}
function Drag-Row($top) {
    Focus-Window $main
    $p1 = Surface-Point 55 $top
    $p2 = Surface-Point 665 ($top + 125)
    Check-Point $p1 'SelectionSurface'
    Check-Point $p2 'SelectionSurface'
    Drag-Between $p1 $p2
}
function Drag-Between($p1, $p2) {
    if (![DodoTestInput]::SetCursorPos($p1.X, $p1.Y)) { throw 'Cannot move cursor' }
    Start-Sleep -Milliseconds 50
    [DodoTestInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    try {
        Start-Sleep -Milliseconds 60
        $null = [DodoTestInput]::SetCursorPos(($p1.X + $p2.X) / 2, ($p1.Y + $p2.Y) / 2)
        Start-Sleep -Milliseconds 75
        if (![DodoTestInput]::SetCursorPos($p2.X, $p2.Y)) { throw 'Cannot move cursor' }
        Start-Sleep -Milliseconds 100
    } finally { [DodoTestInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) }
    Start-Sleep -Milliseconds 150
}
function Test-PinDrag($window, [switch]$Handle) {
    Focus-Window $window
    $area = (By-Id $window 'PinnedImage').Current.BoundingRectangle
    $p1 = [Windows.Point]::new([Math]::Round($area.Left + $area.Width / 2), [Math]::Round($area.Top + $area.Height / 2))
    if ($Handle) {
        $button = (By-Id $window 'TranslatePinButton').Current.BoundingRectangle
        $p1.Y = [Math]::Round($button.Top + $button.Height / 2)
    }
    Check-Point $p1 'PinWindow'
    $before = $window.Current.BoundingRectangle
    $deltaX = -64
    if ($before.Left -lt 64) { $deltaX = 64 }
    Drag-Between $p1 ([Windows.Point]::new($p1.X + $deltaX, $p1.Y))
    $null = Wait-For 'pin moved along drag' {
        $after = $window.Current.BoundingRectangle
        [Math]::Abs($after.Left - $before.Left - $deltaX) -le 3
    }
    Write-Output "PASS P05: pin dragged $deltaX physical pixels (toolbar handle = $Handle)"
}
function Send-Key([byte] $vk, $window = $main) {
    Focus-Window $window
    [DodoTestInput]::keybd_event($vk, 0, 0, [UIntPtr]::Zero)
    [DodoTestInput]::keybd_event($vk, 0, 2, [UIntPtr]::Zero)
}

$oldDpi = [DodoTestInput]::SetThreadDpiAwarenessContext([IntPtr](-4))
if ($AssemblyDirectory) {
    $launcher = {
        $ErrorActionPreference = 'Stop'
        foreach ($name in @('Dodo.Core','Dodo.Windows','Dodo.Providers','Dodo.Desktop')) {
            $assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path "$name.dll").Path)
        }
        $assembly.EntryPoint.Invoke($null, $null)
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launcher.ToString()))
    $app = Start-Process -FilePath (Get-Command pwsh.exe).Source -WindowStyle Hidden -WorkingDirectory (Resolve-Path $AssemblyDirectory).Path -ArgumentList '-STA','-NoProfile','-EncodedCommand',$encoded -PassThru
} else {
    if (!$Executable) { $Executable = Join-Path $PSScriptRoot '../src/Desktop/bin/Debug/net10.0-windows10.0.19041.0/Dodo.Desktop.exe' }
    $app = Start-Process -FilePath (Resolve-Path $Executable).Path -PassThru
}
try {
    $main = Wait-For 'MainWindow' { Window-ById 'MainWindow' }
    Write-Output "Windows $([Environment]::OSVersion.Version); window DPI $([DodoTestInput]::GetDpiForWindow([IntPtr]$main.Current.NativeWindowHandle))"
    $null = Wait-For 'workbench selected at startup' {
        $draft = By-Id $main 'WorkbenchSource'
        $draft -and !$draft.Current.IsOffscreen
    }
    if ($RealCapture -or $Ocr) {
        . (Join-Path $PSScriptRoot 'RealCapture.ps1')
        return
    }
    if ($Design) {
        . (Join-Path $PSScriptRoot 'DesignSmoke.ps1')
        return
    }
    $demo = Wait-For 'sample tab' { By-Id $main 'DemoTab' }
    $demo.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()
    $surface = Wait-For 'SelectionSurface' { By-Id $main 'SelectionSurface' }
    $initialPrompt = (By-Id $main 'TranslationResult').Current.Name
    Drag-Row 71
    Expect-Text $main 'TranslationResult' $initialPrompt
    Drag-Row 225
    Expect-Text $main 'TranslationResult' $initialPrompt
    Send-Key 13
    Expect-Text $main 'TranslationResult' '请保存更改。'
    Drag-Row 71
    Press-Button $main 'ConfirmButton'
    Expect-Text $main 'TranslationResult' '请阅读说明。'
    Save-Evidence $main 'main-a.png'
    Drag-Row 225
    Send-Key 27
    $null = Wait-For 'cleared selection' { !(By-Id $main 'ConfirmButton').Current.IsEnabled }
    if ((Window-ById 'PinWindow') -or (By-Id $main 'TranslationResult').Current.Name -eq '请保存更改。') {
        throw 'Esc produced an unexpected pin or translation'
    }
    Write-Output 'PASS U01: drag, reselect, Enter, confirm button, Esc'

    Drag-Row 71
    Press-Button $main 'PinButton'
    $pin = Wait-For 'PinWindow' { Window-ById 'PinWindow' }
    $null = Wait-For 'pinned image visible' {
        $image = By-Id $pin 'PinnedImage'
        $image -and !$image.Current.IsOffscreen -and $image.Current.BoundingRectangle.Width -gt 0
    }
    # Move our pin below the drag endpoints while keeping part of its title bar visible.
    $bounds = $surface.Current.BoundingRectangle
    if (![DodoTestInput]::SetWindowPos([IntPtr]$pin.Current.NativeWindowHandle, [IntPtr]::Zero,
            $bounds.Left, ((Surface-Point 0 355).Y + 1), 0, 0, 0x15)) {
        throw 'Could not move test pin below selection surface'
    }
    Drag-Row 225
    Press-Button $main 'ConfirmButton'
    Expect-Text $main 'TranslationResult' '请保存更改。'
    Press-Button $pin 'TranslatePinButton'
    Expect-Text $pin 'PinnedTranslationResult' '请阅读说明。'
    Save-Evidence $main 'main-b.png'
    Save-Evidence $pin 'pin-a.png'
    Press-Button $pin 'ClosePinButton'
    $null = Wait-For 'pin closed' { !(Window-ById 'PinWindow') }
    Write-Output 'PASS U02: pinned image remains independently translatable after next selection'

    Drag-Row 225
    Press-Button $main 'ConfirmButton'
    Expect-Text $main 'TranslationResult' '请保存更改。'
    Press-Button $main 'PinButton'
    $confirmedPin = Wait-For 'pin from confirmed selection' { Window-ById 'PinWindow' }
    Save-Evidence $confirmedPin 'pin-before-translation.png'
    Test-PinDrag $confirmedPin
    Test-PinDrag $confirmedPin -Handle
    $tabs = @(foreach ($i in 1..3) {
        Send-Key 9 $confirmedPin
        Start-Sleep -Milliseconds 100
        $element::FocusedElement.Current.AutomationId
    })
    if ($tabs[0] -ne $tabs[2] -or $tabs -notcontains 'TranslatePinButton' -or $tabs -notcontains 'ClosePinButton') {
        throw "Unexpected Tab order: $tabs"
    }
    if ($tabs[2] -ne 'TranslatePinButton') { Send-Key 9 $confirmedPin }
    Send-Key 13 $confirmedPin
    Expect-Text $confirmedPin 'PinnedTranslationResult' '请保存更改。'
    Save-Evidence $confirmedPin 'confirmed-pin-b.png'
    Send-Key 27 $confirmedPin
    $null = Wait-For 'confirmed pin closed' { !(Window-ById 'PinWindow') }
    Write-Output 'PASS confirmed selection -> pin -> translate pinned B'
} finally {
    if (!$app.HasExited) { $null = $app.CloseMainWindow(); $null = $app.WaitForExit(2000) }
    if (!$app.HasExited) { $app.Kill() }
    $app.Dispose()
    $null = [DodoTestInput]::SetThreadDpiAwarenessContext($oldDpi)
}
