# Run on an unlocked Windows desktop after building Desktop.csproj.
[CmdletBinding()]
param(
    [string] $Executable,
    [int] $ExistingProcessId,
    [string] $AssemblyDirectory,
    [string] $EvidenceDirectory,
    [switch] $Design,
    [switch] $FixedWorkbenchActions,
    [switch] $Capin,
    [switch] $RealCapture,
    [ValidateSet('Baseline', 'Release', 'LegacyEditor')]
    [string] $RegionPinBehavior = 'Release',
    [switch] $PinControls,
    [switch] $LargePinToolbar,
    [switch] $LargePinToolbarBaseline,
    [switch] $PinGripFeedback,
    [switch] $LegacyPinZoomGeometry,
    [switch] $FixedPinSize,
    [switch] $PinGripFeedbackBaseline,
    [switch] $PinClickThrough,
    [switch] $PinClickThroughBaseline,
    [switch] $SmallPinGrip,
    [switch] $FirstPinSelection,
    [switch] $ReadmeClipboard,
    [switch] $TranslationEntries,
    [string] $IconFolderScreenshot,
    [switch] $IconFolderBaseline,
    [switch] $FullHeightGrip,
    [switch] $GripBaseline,
    [switch] $LegacyPinGrip,
    [switch] $Ocr,
    [switch] $OcrToolbar,
    [switch] $ToolbarKeyboard,
    [ValidateSet('Region', 'Window')]
    [string] $PinHotkey,
    [switch] $LegacyAltHotkeys,
    [switch] $SkipPinHotkeys,
    [switch] $NoPhysicalInput
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, WindowsBase
Add-Type -AssemblyName System.Drawing
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DodoTestInput {
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; }
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetPhysicalCursorPos(out Point point);
    [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(Point point);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr window, uint flags);
    [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint data, UIntPtr info);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int w, int h, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern IntPtr GetLastActivePopup(IntPtr window);
    [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
    [StructLayout(LayoutKind.Sequential)] public struct CursorInfo { public int Size, Flags; public IntPtr Cursor; public Point Position; }
    [DllImport("user32.dll")] static extern bool GetCursorInfo(ref CursorInfo info);
    [DllImport("user32.dll")] static extern IntPtr LoadCursor(IntPtr instance, IntPtr name);
    public static bool IsMoveCursor() { return MatchesCursor(32646); }
    public static bool IsTextCursor() { return MatchesCursor(32513); }
    static bool MatchesCursor(int id) {
        var info = new CursorInfo { Size = Marshal.SizeOf(typeof(CursorInfo)) };
        return GetCursorInfo(ref info) && info.Cursor == LoadCursor(IntPtr.Zero, new IntPtr(id));
    }
    [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();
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
function Check-Point($point, $id) {
    $hit = $element::FromPoint($point)
    if (!$hit -or $hit.Current.ProcessId -ne $app.Id) { throw "Selection surface is obscured at $point" }
    while ($hit -and $hit.Current.AutomationId -ne $id) {
        $hit = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($hit)
    }
    if (!$hit) { throw "Point $point is outside $id" }
}
function Drag-Between($p1, $p2, [switch]$NoSettle) {
    if (![DodoTestInput]::SetCursorPos($p1.X, $p1.Y)) {
        throw [ComponentModel.Win32Exception]::new([Runtime.InteropServices.Marshal]::GetLastWin32Error())
    }
    Start-Sleep -Milliseconds 50
    [DodoTestInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    try {
        Start-Sleep -Milliseconds 60
        $null = [DodoTestInput]::SetCursorPos(($p1.X + $p2.X) / 2, ($p1.Y + $p2.Y) / 2)
        Start-Sleep -Milliseconds 75
        if (![DodoTestInput]::SetCursorPos($p2.X, $p2.Y)) { throw 'Cannot move cursor' }
        Start-Sleep -Milliseconds 100
    } finally { [DodoTestInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) }
    if (!$NoSettle) { Start-Sleep -Milliseconds 150 }
}
function Test-PinDrag($window, [switch]$Handle) {
    Focus-Window $window
    $area = (By-Id $window 'PinnedImage').Current.BoundingRectangle
    $p1 = [Windows.Point]::new([Math]::Round($area.Left + $area.Width / 2), [Math]::Round($area.Top + $area.Height / 2))
    $targetId = 'PinnedImage'
    if ($Handle) {
        $grip = By-Id $window 'PinDragHandle'
        if ($grip) {
            if ($grip.Current.IsOffscreen) { throw 'PinDragHandle is offscreen' }
            $bounds = $grip.Current.BoundingRectangle
            if ($bounds.IsEmpty -or $bounds.Width -le 0 -or $bounds.Height -le 0) {
                throw 'PinDragHandle has no usable bounds'
            }
            $p1 = [Windows.Point]::new([Math]::Round($bounds.Left + $bounds.Width / 2),
                [Math]::Round($bounds.Top + $bounds.Height / 2))
            $targetId = 'PinDragHandle'
        } else {
            if ($PinControls -and !$LegacyPinGrip) { throw 'PinDragHandle is missing' }
            $recognize = Wait-For 'visible old pin recognition button' {
                $button = By-Id $window 'RecognizePinButton'
                if ($button -and !$button.Current.IsOffscreen -and $button.Current.BoundingRectangle.Height -gt 0) { $button }
            }
            $button = $recognize.Current.BoundingRectangle
            $frame = $window.Current.BoundingRectangle
            $dpi = [DodoTestInput]::GetDpiForWindow([IntPtr]$window.Current.NativeWindowHandle)
            $p1.X = [Math]::Round($frame.Left + 14 * $dpi / 96)
            $p1.Y = [Math]::Round($button.Top + $button.Height / 2)
            if ($p1.X -ge $button.Left -or !$frame.Contains($p1)) { throw 'Old pin grip has no usable point' }
            $targetId = 'PinWindow'
        }
    }
    Check-Point $p1 $targetId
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

function Send-PinHotkey([byte] $vk) {
    $modifier = if ($LegacyAltHotkeys) { [byte]0x12 } else { [byte]0x10 }
    $keys = @([byte]0x11, $modifier, $vk)
    foreach ($key in $keys) { [DodoTestInput]::keybd_event($key, 0, 0, [UIntPtr]::Zero) }
    [array]::Reverse($keys)
    foreach ($key in $keys) { [DodoTestInput]::keybd_event($key, 0, 2, [UIntPtr]::Zero) }
}

$oldDpi = [DodoTestInput]::SetThreadDpiAwarenessContext([IntPtr](-4))
if ($LargePinToolbarBaseline) { $LargePinToolbar = $true }
if ($PinGripFeedbackBaseline) { $PinGripFeedback = $true }
if ($ExistingProcessId) {
    if (!$LargePinToolbar -and !$PinGripFeedback -and !$LegacyPinZoomGeometry) { throw 'Existing Capin is only supported for isolated pin tests' }
    $app = Get-Process -Id $ExistingProcessId -ErrorAction Stop
} elseif ($AssemblyDirectory) {
    $launcher = {
        $ErrorActionPreference = 'Stop'
        foreach ($name in @('Core','Windows','Providers','Capin')) {
            $assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path "$name.dll").Path)
        }
        $assembly.EntryPoint.Invoke($null, $null)
    }
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($launcher.ToString()))
    $app = Start-Process -FilePath (Get-Command pwsh.exe).Source -WindowStyle Hidden -WorkingDirectory (Resolve-Path $AssemblyDirectory).Path -ArgumentList '-STA','-NoProfile','-EncodedCommand',$encoded -PassThru
} else {
    if (!$Executable) { $Executable = Join-Path $PSScriptRoot '../src/Desktop/bin/Debug/net10.0-windows10.0.19041.0/Capin.exe' }
    $app = Start-Process -FilePath (Resolve-Path $Executable).Path -PassThru
}
try {
    $main = Wait-For 'MainWindow' { Window-ById 'MainWindow' }
    Write-Output "Windows $([Environment]::OSVersion.Version); window DPI $([DodoTestInput]::GetDpiForWindow([IntPtr]$main.Current.NativeWindowHandle))"
    if ($Capin) {
        if ($main.Current.Name -cne 'Capin') { throw 'Expected the Capin window title' }
        $duplicate = $main.FindFirst($desc, [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($element::NameProperty, 'Capin'),
            [Windows.Automation.PropertyCondition]::new($element::ControlTypeProperty, [Windows.Automation.ControlType]::Text)))
        if ($duplicate -and !$duplicate.Current.IsOffscreen) { throw 'Capin is repeated in the startup content' }
        Write-Output 'PASS CP01: the Capin title is exposed with no duplicate text in the startup content'
    }
    foreach ($id in 'CaptureDesktopButton', 'OpenTranslationWorkbenchButton') {
        $null = Wait-For "startup command $id" {
            $command = By-Id $main $id
            $command -and !$command.Current.IsOffscreen -and $command.Current.IsEnabled
        }
    }
    if ((By-Id $main 'DemoTab') -or (By-Id $main 'WorkbenchSource')) {
        throw 'Compact startup unexpectedly exposes a sample or a workbench draft'
    }
    Write-Output 'PASS PF01: compact launcher exposes region capture and workbench entry'
    if (!$Design -or $RealCapture -or $Ocr -or $OcrToolbar -or $ToolbarKeyboard -or $PinHotkey) {
        . (Join-Path $PSScriptRoot 'RealCapture.ps1')
        return
    }
    . (Join-Path $PSScriptRoot 'DesignSmoke.ps1')
} finally {
    if (!$ExistingProcessId) {
        if (!$app.HasExited) { $null = $app.CloseMainWindow(); $null = $app.WaitForExit(2000) }
        if (!$app.HasExited) { $app.Kill() }
    }
    $app.Dispose()
    $null = [DodoTestInput]::SetThreadDpiAwarenessContext($oldDpi)
}
