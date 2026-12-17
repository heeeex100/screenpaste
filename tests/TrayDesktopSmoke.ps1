# Run with Windows PowerShell 5.1 in the unlocked interactive Windows session.
[CmdletBinding()]
param([string] $Executable, [switch] $SkipDefaultHotkeys, [switch] $ShortcutEditor, [switch] $MergedSettings,
      [switch] $SettingsSidebar, [string] $SidebarEvidence, [switch] $LeaveSettingsOpen,
      [switch] $AutoWindow, [switch] $WindowRegions, [switch] $PinCloseMenu, [switch] $RefinedLayout)

if (!$Executable) { $Executable = Join-Path $PSScriptRoot '../dist/Screenpaste-win-x64/Capin.exe' }
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase,System.Windows.Forms,System.Drawing
if (@(@($ShortcutEditor, $MergedSettings, $SettingsSidebar, $AutoWindow, $WindowRegions, $PinCloseMenu) | Where-Object { $_ }).Count -gt 1) {
    throw 'Choose a single focused scenario.'
}
if ($LeaveSettingsOpen -and !$SettingsSidebar) { throw 'LeaveSettingsOpen requires SettingsSidebar.' }
if ($RefinedLayout -and !$SettingsSidebar) { throw 'RefinedLayout requires SettingsSidebar.' }
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class CloseTest {
 [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
 [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
 [DllImport("user32.dll")] public static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
  [DllImport("user32.dll")] public static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern uint GetClipboardSequenceNumber();
 [DllImport("user32.dll")] static extern bool GetCursorInfo(ref CursorInfo info);
 [DllImport("user32.dll")] static extern IntPtr LoadCursor(IntPtr instance,IntPtr id);
 [StructLayout(LayoutKind.Sequential)] struct CursorInfo { public int Size,Flags; public IntPtr Cursor; public Point Position; }
 public static bool IsTextCursor() {
    var info = new CursorInfo { Size = Marshal.SizeOf(typeof(CursorInfo)) };
    return GetCursorInfo(ref info) && info.Cursor == LoadCursor(IntPtr.Zero,new IntPtr(32513));
 }
 [DllImport("user32.dll")] public static extern IntPtr FindWindow(string cls,string name);
 [DllImport("user32.dll")] public static extern IntPtr WindowFromPoint(Point point);
 [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr hwnd,uint flags);
 [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint processId);
 [DllImport("user32.dll")] public static extern IntPtr GetDC(IntPtr hwnd);
 [DllImport("user32.dll")] public static extern int ReleaseDC(IntPtr hwnd,IntPtr dc);
 [DllImport("gdi32.dll")] public static extern uint GetPixel(IntPtr dc,int x,int y);
 [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr hwnd,System.Text.StringBuilder name,int capacity);

 [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int w,int h,uint flags);
 [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hwnd,IntPtr dc,uint flags);
 [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr hwnd,uint msg,IntPtr wParam,IntPtr lParam,uint flags,uint timeout,out UIntPtr result);
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out Rect r);
 [DllImport("user32.dll", SetLastError=true)] public static extern bool RegisterHotKey(IntPtr h,int id,uint modifiers,uint key);
 [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr h,int id);
 [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L,T,R,B; }
 [StructLayout(LayoutKind.Sequential)] public struct Point { public int X,Y; }
}
"@
$null = [CloseTest]::SetThreadDpiAwarenessContext([IntPtr](-4))
$ae = [Windows.Automation.AutomationElement]
$scope = [Windows.Automation.TreeScope]::Descendants
$desktop = $ae::RootElement
$exe = (Resolve-Path $Executable).Path
$settings = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) DodoScreenTranslate
$path = Join-Path $settings 'close-behavior.txt'
if (Get-Process Capin -ErrorAction SilentlyContinue) { throw 'Existing Capin process. No changes made.' }
$hotkeyPath = Join-Path $settings 'hotkeys.json'
$noticePath = Join-Path $settings 'hotkeys-registration-notice.txt'
$noticeFile = Get-Item -LiteralPath $noticePath -ErrorAction SilentlyContinue
if ($MergedSettings -and ((Test-Path -LiteralPath $hotkeyPath) -or ($noticeFile -and $noticeFile.Length -ne 0))) {
    throw 'Existing hotkey configuration or notification signature. No changes made.'
}
$hadOldSettings = Test-Path -LiteralPath $path
if ($hadOldSettings) { $oldSettings = [IO.File]::ReadAllBytes($path) }
$cfgExisted = Test-Path -LiteralPath $settings
$cb = [CloseTest]::GetClipboardSequenceNumber()
$procs = [Collections.Generic.List[Diagnostics.Process]]::new()
function Wait($label,[scriptblock]$action) {
 $timeout = [Diagnostics.Stopwatch]::StartNew()
 do {
  $value = & $action
  if ($value) { return $value }
  Start-Sleep -Milliseconds 90
 } while ($timeout.Elapsed.TotalSeconds -lt 5)
 throw "Timeout waiting for $label"
}
function Find($root,$property,$value) {
 $root.FindFirst($scope,[Windows.Automation.PropertyCondition]::new($property,$value))
}
function Select-Ui($root,[string]$regex,[string]$type) {
 $condition = [Windows.Automation.PropertyCondition]::new($ae::ControlTypeProperty,[Windows.Automation.ControlType]::$type)
 foreach ($item in $root.FindAll($scope,$condition)) {
  if (!$item.Current.IsOffscreen -and $item.Current.Name -match $regex -and !$item.Current.BoundingRectangle.IsEmpty) { $item }
 }
}
function ClickAt($x,$y,[switch]$Right) {
 if (![CloseTest]::SetCursorPos([int]$x,[int]$y)) { throw "Cannot send mouse input" }
 Start-Sleep -Milliseconds 75
 if ($Right) { $down=8; $up=16 } else { $down=2; $up=4 }
 [CloseTest]::mouse_event($down,0,0,0,[UIntPtr]::Zero)
 Start-Sleep -Milliseconds 80
 [CloseTest]::mouse_event($up,0,0,0,[UIntPtr]::Zero)
}
function Click-Ui($node,[switch]$Right) {
 $b=$node.Current.BoundingRectangle
 ClickAt ($b.Left+$b.Width/2) ($b.Top+$b.Height/2) -Right:$Right
}
function Test-TitleCloseHit([IntPtr]$handle, [int]$x, [int]$y) {
    $result = [UIntPtr]::Zero
    $point = [IntPtr]((($y -band 0xFFFF) -shl 16) -bor ($x -band 0xFFFF))
    $sent = [CloseTest]::SendMessageTimeout($handle, 0x84, [IntPtr]::Zero, $point, 2, 500, [ref]$result)
    $sent -ne [IntPtr]::Zero -and $result.ToUInt64() -eq 20
}

function Click-TitleClose($window, [IntPtr]$handle) {
    $node = Select-Ui $window '^(Close|关闭)$' Button | Select-Object -First 1
    if ($node) {
        $bounds = $node.Current.BoundingRectangle
        $x = [int]($bounds.Left + $bounds.Width / 2)
        $y = [int]($bounds.Top + $bounds.Height / 2)
        if (Test-TitleCloseHit $handle $x $y) { ClickAt $x $y; return }
    }

    $bounds = [CloseTest+Rect]::new()
    if (![CloseTest]::GetWindowRect($handle, [ref]$bounds)) { throw 'Cannot get native window bounds' }
    $scale = [CloseTest]::GetDpiForWindow($handle) / 96.0
    foreach ($top in 18, 12, 24, 9) {
        foreach ($right in 24, 20, 16, 12, 36, 42) {
            $x = [int]($bounds.R - $right * $scale)
            $y = [int]($bounds.T + $top * $scale)
            if (Test-TitleCloseHit $handle $x $y) { ClickAt $x $y; return }
        }
    }
    throw "Cannot identify the native close button on HWND $handle"
}

function Find-Dialog {
 $desktop.FindFirst($scope,[Windows.Automation.AndCondition]::new(
  [Windows.Automation.OrCondition]::new(
   [Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty,'CloseConfirmationWindow'),
   [Windows.Automation.PropertyCondition]::new($ae::NameProperty,'关闭 Capin')),
  [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty,[int]$app.Id)))
}
function Key([byte]$vk,[switch]$Up) {
 [CloseTest]::keybd_event($vk,0,2*[int]$Up.IsPresent,[UIntPtr]::Zero)
}
function Get-TaskbarButton {
 $taskbar = $ae::FromHandle([CloseTest]::FindWindow('Shell_TrayWnd',$null))
 $button = Select-Ui $taskbar '^Capin(?: 设置)?(?:$|\s*[-–,，])' Button | Select-Object -First 1
 if ($button) { return $button }

}
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System;
using System.Threading;
using System.Drawing;
using System.Windows.Forms;
using System.Runtime.InteropServices;

public sealed class CaptureTarget : Form {
    private static readonly Color[] Blocks = { Color.CornflowerBlue, Color.Gold, Color.SeaGreen, Color.Orchid };
    private static CaptureTarget target;
    private int pattern;
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    public static IntPtr Open(int x, int y, int width, int height) {
        target = OpenWindow(x, y, width, height, 0);
        return target.WindowHandle();
    }
    public static CaptureTarget OpenWindow(int x, int y, int width, int height, int pattern) {
        CaptureTarget window = null;
        using (var ready = new ManualResetEvent(false)) {
            var thread = new Thread(delegate() {
                SetThreadDpiAwarenessContext(new IntPtr(-4));
                window = new CaptureTarget { FormBorderStyle = FormBorderStyle.None, TopMost = true, pattern = pattern,
                    StartPosition = FormStartPosition.Manual, Location = new Point(x, y), ClientSize = new Size(width, height),
                    AutoScaleMode = AutoScaleMode.None, ShowInTaskbar = false, Text = "Dodo Capture QA Target" };
                window.Shown += delegate { window.Refresh(); ready.Set(); };
                Application.Run(window);
            });
            thread.IsBackground = true;
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            if (!ready.WaitOne(5000)) throw new Exception("Target window did not open");
        }
        return window;
    }
    public IntPtr WindowHandle() { return (IntPtr)Invoke(new Func<IntPtr>(delegate { return Handle; })); }
    public void CloseWindow() { Invoke(new Action(Close)); }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override void OnPaint(PaintEventArgs e) {
        int w = ClientSize.Width / 2, h = ClientSize.Height / 2;
        for (int i = 0; i < 4; i++)
            using (var brush = new SolidBrush(Blocks[(i + (pattern == 3 ? 1 : 0)) % Blocks.Length]))
                e.Graphics.FillRectangle(brush, (i % 2) * w, (i / 2) * h, w, h);
    }
    public static void CloseTarget() { target.CloseWindow(); }
    public static void SetPattern(int value) {
        target.Invoke(new Action(delegate { target.pattern = value; target.Show(); target.Refresh(); }));
    }
    public static void Verify(Bitmap region, int offset, int width, int height) {
        int w = region.Width, h = region.Height;
        if (w != width || h != height)
            throw new Exception("Expected " + width + "x" + height + " physical pixels, got " + region.Size);
        int verified = 0;
        for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++) {
            Color expected = Blocks[((x >= w/2 ? 1 : 0) + (y >= h/2 ? 2 : 0) + offset) % Blocks.Length];
            Color actual = region.GetPixel(x, y);
            if (actual.R != expected.R || actual.G != expected.G || actual.B != expected.B)
                throw new Exception("Unexpected target color at " + x + "," + y + ": " + actual + " expected " + expected);
            verified++;
        }
        Console.WriteLine("Matched " + verified + " rendered target pixels in " + w + "x" + h + " image (pattern offset " + offset + ")");
    }
    public static void VerifyPixels(Bitmap region, Bitmap expected) {
        if (region.Size != expected.Size) throw new Exception("Pin differs from frozen target dimensions");
        for (int y = 0; y < region.Height; y++)
        for (int x = 0; x < region.Width; x++)
            if ((region.GetPixel(x, y).ToArgb() & 0xffffff) != (expected.GetPixel(x, y).ToArgb() & 0xffffff))
                throw new Exception("Unexpected target pixel at " + x + "," + y);
        Console.WriteLine("Matched " + region.Width * region.Height + " captured region pixels");
    }
}
'@

function Get-TestOverlay($point) {
    $window = $ae::FromPoint($point)
    while ($window -and $window.Current.ProcessId -eq $app.Id) {
        if ($window.Current.AutomationId -eq 'DesktopCaptureWindow') { return $window }
        $window = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($window)
    }
}
function Verify-PinImage($pin, [int]$offset = 0, [int]$Width = 160, [int]$Height = 120, [Drawing.Bitmap]$Expected = $null) {
    $bounds = Wait "pinned ${Width}x${Height} image layout" {
        $image = Find $pin $ae::AutomationIdProperty 'PinnedImage'
        if ($image) {
            $frame = $pin.Current.BoundingRectangle
            $region = $image.Current.BoundingRectangle
            if (!$frame.IsEmpty -and !$region.IsEmpty -and $frame.Width -gt 0 -and $region.Width -gt 0) {
                [pscustomobject]@{ Frame = $frame; Region = $region }
            }
        }
    }
    $frame = $bounds.Frame
    $region = $bounds.Region
    if ($region.Width -ne $Width -or $region.Height -ne $Height -or !$frame.Contains($region)) {
        throw "Expected ${Width}x${Height} image inside pin window, got image [$region] and window [$frame]"
    }
    $bitmap = [Drawing.Bitmap]::new([int]$frame.Width, [int]$frame.Height)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $dc = $graphics.GetHdc()
        try {
            if (![CloseTest]::PrintWindow([IntPtr]$pin.Current.NativeWindowHandle, $dc, 2)) {
                throw 'Cannot read test pin'
            }
        } finally { $graphics.ReleaseHdc($dc); $graphics.Dispose() }
        $rectangle = [Drawing.Rectangle]::new([int]($region.Left - $frame.Left), [int]($region.Top - $frame.Top),
            [int]$region.Width, [int]$region.Height)
        $cropped = $bitmap.Clone($rectangle, $bitmap.PixelFormat)
        try {
            if ($Expected) { [CaptureTarget]::VerifyPixels($cropped, $Expected) }
            else { [CaptureTarget]::Verify($cropped, $offset, $Width, $Height) }
        } finally { $cropped.Dispose() }
    } finally { $bitmap.Dispose() }
}

function Drag-Between($p1, $p2) {
    if (![CloseTest]::SetCursorPos($p1.X, $p1.Y)) {
        throw [ComponentModel.Win32Exception]::new("Cannot move cursor")
    }
    Start-Sleep -Milliseconds 50
    [CloseTest]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    try {
        Start-Sleep -Milliseconds 60
        $null = [CloseTest]::SetCursorPos(($p1.X + $p2.X) / 2, ($p1.Y + $p2.Y) / 2)
        Start-Sleep -Milliseconds 75
        if (![CloseTest]::SetCursorPos($p2.X, $p2.Y)) { throw 'Cannot move cursor' }
        Start-Sleep -Milliseconds 100
    } finally { [CloseTest]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) }
    Start-Sleep -Milliseconds 150
}

function Window-ById($id) {
    $desktop.FindFirst([Windows.Automation.TreeScope]::Children,
        [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty, $id),
            [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty, [int]$app.Id)))
}

function Get-TrayIcon {
    $tray = $ae::FromHandle([CloseTest]::FindWindow('Shell_TrayWnd', $null))
    $taskButton = Get-TaskbarButton
    $iconCondition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($ae::NameProperty, 'Capin'),
        [Windows.Automation.PropertyCondition]::new($ae::ControlTypeProperty, [Windows.Automation.ControlType]::Button),
        [Windows.Automation.PropertyCondition]::new($ae::IsOffscreenProperty, $false))
    $findIcon = {
        $desktop.FindAll($scope, $iconCondition) |
            Where-Object { !$_.Current.BoundingRectangle.IsEmpty -and (!$taskButton -or !$_.Equals($taskButton)) -and
                (!($AutoWindow -or $RefinedLayout) -or $_.Current.AutomationId -eq 'NotifyItemIcon') } |
            Select-Object -Last 1
    }
    $icon = & $findIcon
    if ($icon) { return $icon }
    $chevron = Select-Ui $tray '隐藏的图标|隐藏图标|hidden icons' Button | Select-Object -First 1
    if (!$chevron) { throw 'Cannot find the tray overflow button' }
    Click-Ui $chevron
    Wait 'Capin overflow icon' $findIcon
}

function Get-TrayCommand($name) {
    $desktop.FindFirst($scope, [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($ae::NameProperty, $name),
        [Windows.Automation.PropertyCondition]::new($ae::ControlTypeProperty, [Windows.Automation.ControlType]::MenuItem),
        [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty, [int]$app.Id)))
}

function Click-TrayCommand($name) {
    Click-Ui (Get-TrayIcon) -Right
    Click-Ui (Wait "tray command $name" { Get-TrayCommand $name })
}

function Launch {
    $script:app = Start-Process -FilePath $exe -PassThru
    $procs.Add($app)
    for ($i = 0; $i -lt 12; $i++) {
        if ($app.HasExited -or (Window-ById 'MainWindow') -or (Get-TaskbarButton)) {
            throw 'Expected a running tray process with no normal window at cold startup'
        }
        Start-Sleep -Milliseconds 100
    }
}

function Get-SettingsWindow {
    $window = Window-ById 'MainWindow'
    if ($window -and $window.Current.Name -ceq 'Capin 设置' -and
        ((Find $window $ae::AutomationIdProperty 'GeneralSettingsNav') -or
         (Find $window $ae::AutomationIdProperty 'SettingsView'))) { $window }
}

function Open-Settings {
    Click-TrayCommand '设置'
    $script:main = Wait 'Capin settings' { Get-SettingsWindow }
    $script:hwnd = [IntPtr]$main.Current.NativeWindowHandle
}

function Check-SettingsRestored {
    $null = Wait 'same settings window restored and focused' {
        !$app.HasExited -and [CloseTest]::IsWindowVisible($hwnd) -and
            ![CloseTest]::IsIconic($hwnd) -and [CloseTest]::GetForegroundWindow() -eq $hwnd -and
            (Get-SettingsWindow).Current.NativeWindowHandle -eq $hwnd
    }
}

function Check-Mode($expected) {
    $combo = Wait 'close behavior combo' { Find $main $ae::AutomationIdProperty CloseBehavior }
    $selection = @($combo.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection())
    if ($selection.Count -ne 1 -or $selection[0].Current.Name -cne $expected) {
        throw "Expected close behavior '$expected'"
    }
}

function Set-Mode($name, $value) {
    $combo = Find $main $ae::AutomationIdProperty CloseBehavior
    Click-Ui $combo
    $null = Wait 'close behavior combo expanded' {
        $combo.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Current.ExpandCollapseState.ToString() -eq 'Expanded'
    }
    Key 36
    Key 36 -Up
    $steps = switch ($value) { Minimize { 0 } Ask { 1 } Exit { 2 } }
    for ($i = 0; $i -lt $steps; $i++) {
        Key 40
        Key 40 -Up
    }
    Key 13
    Key 13 -Up
    $null = Wait 'close behavior combo collapsed' {
        $combo.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Current.ExpandCollapseState.ToString() -eq 'Collapsed'
    }
    Check-SettingsRestored
    Check-Mode $name
    $null = Wait "saved mode '$value'" { (Test-Path -LiteralPath $path) -and (Get-Content -LiteralPath $path -Raw).Trim() -ceq $value }
    $label = Find $main $ae::NameProperty '关闭窗口时'
    if ($label -and !$label.Current.BoundingRectangle.IsEmpty) { Click-Ui $label }
}

function Check-Exited {
    if (!$app.WaitForExit(5000) -or $app.ExitCode -ne 0) {
        throw "Expected Capin PID $($app.Id) to exit with code 0"
    }
}

function Get-ShortcutWindow {
    $desktop.FindFirst([Windows.Automation.TreeScope]::Children,
        [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($ae::NameProperty, '全局快捷键'),
            [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty, [int]$app.Id)))
}

function Test-ShortcutEditor {
    if (Get-ShortcutWindow) { throw 'Shortcut editor opened at cold startup' }
    Click-TrayCommand '快捷键'
    $editor = Wait 'shortcut editor opened directly from tray' { Get-ShortcutWindow }
    $editorHandle = [IntPtr]$editor.Current.NativeWindowHandle
    $editorDpi = [CloseTest]::GetDpiForWindow($editorHandle)
    if (Window-ById 'MainWindow') { throw 'Opening shortcuts also opened the main window' }

    foreach ($row in 'PinRegion', 'PinWindow', 'PinClipboard', 'CaptureTranslate') {
        if (!(Find $editor $ae::AutomationIdProperty "Record${row}HotKeyButton")) {
            throw "Shortcut row $row is missing"
        }
    }
    $gesture = Find $editor $ae::AutomationIdProperty 'PinRegionHotKeyGesture'
    $savedGesture = $gesture.Current.Name
    $record = Find $editor $ae::AutomationIdProperty 'RecordPinRegionHotKeyButton'
    $save = Find $editor $ae::AutomationIdProperty 'SaveHotKeySettingsButton'
    $cancel = Find $editor $ae::AutomationIdProperty 'CancelHotKeySettingsButton'
    if (!$savedGesture -or !$record -or !$save -or !$cancel) { throw 'Missing shortcut editor controls' }

    foreach ($command in '快捷键', '设置') {
        Click-TrayCommand $command
        $null = Wait "tray $command restores the same editor" {
            (Get-ShortcutWindow).Current.NativeWindowHandle -eq $editorHandle -and
                [CloseTest]::GetForegroundWindow() -eq $editorHandle -and !(Window-ById 'MainWindow')
        }
    }

    Click-Ui $record
    $null = Wait 'shortcut recording starts' {
        !$save.Current.IsEnabled -and $gesture.Current.Name -ceq '请按下组合键…'
    }
    Key 27
    Key 27 -Up
    $null = Wait 'first Esc preserves the original key and focus' {
        $save.Current.IsEnabled -and $gesture.Current.Name -ceq $savedGesture -and
            $ae::FocusedElement.Current.AutomationId -ceq 'RecordPinRegionHotKeyButton'
    }
    Key 27
    Key 27 -Up
    $null = Wait 'second Esc closes the shortcut editor' { !(Get-ShortcutWindow) }
    Click-TrayCommand '快捷键'
    $editor = Wait 'shortcut editor reopened from tray' { Get-ShortcutWindow }
    if ((Find $editor $ae::AutomationIdProperty 'PinRegionHotKeyGesture').Current.Name -cne $savedGesture) {
        throw 'Canceling changed the saved binding'
    }
    Click-Ui (Find $editor $ae::AutomationIdProperty 'CancelHotKeySettingsButton')
    $null = Wait 'Cancel closes the reopened shortcut editor' { !(Get-ShortcutWindow) }
    Write-Output "PASS cold tray shortcut entry, same modal on repeated entry, both Esc paths and Cancel, DPI $editorDpi"

    Open-Settings
    foreach ($id in 'CloseBehavior', 'RecognitionSettings', 'TranslationSettingsButton') {
        if (!(Find $main $ae::AutomationIdProperty $id)) { throw "Missing setting $id" }
    }
    if (Find $main $ae::AutomationIdProperty 'HotKeySettings') { throw 'Settings still has a shortcut entry' }
    Write-Output 'PASS Settings retains close behavior, OCR languages and translation settings'
    Click-TrayCommand '退出'
    Check-Exited
    Launch
}

function Get-KeyCap($command) {
    Find $main $ae::AutomationIdProperty "${command}HotKeyGesture"
}

function Wait-KeyCap($command, $text) {
    $null = Wait "$command keycap '$text'" { (Get-KeyCap $command).Current.Name -ceq $text }
}

function Start-KeyRecording($command) {
    Click-Ui (Get-KeyCap $command)
    Wait-KeyCap $command '请按下组合键…'
}

function Get-VisibleSetting($id) {
    $control = Find $main $ae::AutomationIdProperty $id
    if ($control -and !$control.Current.IsOffscreen -and !$control.Current.BoundingRectangle.IsEmpty) {
        $control
    }
}

function Select-SettingsPage($navigationId, $contentId) {
    $navigation = Wait "$navigationId visible" { Get-VisibleSetting $navigationId }
    Click-Ui $navigation
    $content = Wait "$contentId visible" { Get-VisibleSetting $contentId }
    if ($navigation.Current.BoundingRectangle.Right -gt $content.Current.BoundingRectangle.Left) {
        throw "$contentId should be to the right of the navigation"
    }
    Check-SettingsRestored
}

function Assert-NoShortcutStatus($command) {
    if (Get-VisibleSetting "${command}HotKeyStatus") {
        throw "Ordinary $command keycap shows a separate status"
    }
}

function Save-SidebarEvidence([string]$destination) {
    $bounds = [CloseTest+Rect]::new()
    if (![CloseTest]::GetWindowRect($hwnd, [ref]$bounds)) { throw 'Cannot read settings window bounds' }
    $bitmap = [Drawing.Bitmap]::new($bounds.R - $bounds.L, $bounds.B - $bounds.T)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try {
            $dc = $graphics.GetHdc()
            try {
                if (![CloseTest]::PrintWindow($hwnd, $dc, 2)) { throw 'Cannot capture settings window' }
            } finally { $graphics.ReleaseHdc($dc) }
        } finally { $graphics.Dispose() }
        $bitmap.Save($destination, [Drawing.Imaging.ImageFormat]::Png)
    } finally { $bitmap.Dispose() }
}

function Test-SettingsSidebar {
    Open-Settings
    $pages = [ordered]@{
        GeneralSettingsNav = 'CloseBehavior'
        HotKeySettingsNav = 'ResetHotKeysButton'
        RecognitionSettingsNav = 'VisionLocalLanguage'
        TranslationSettingsNav = 'TranslationProviderInput'
    }
    foreach ($id in $pages.Keys) {
        Select-SettingsPage $id $pages[$id]
        foreach ($otherId in $pages.Keys) {
            $expected = if ($id -ceq $otherId) { '当前页面' } else { '' }
            if ([string](Get-VisibleSetting $otherId).Current.ItemStatus -cne $expected) {
                throw "Unexpected navigation state for $otherId on $id"
            }
        }
    }

    $bounds = [CloseTest+Rect]::new()
    if (![CloseTest]::GetWindowRect($hwnd, [ref]$bounds)) { throw 'Cannot read settings window bounds' }
    $dpi = [CloseTest]::GetDpiForWindow($hwnd)
    if ($SidebarEvidence) {
        $prefix = Join-Path ([IO.Path]::GetDirectoryName($SidebarEvidence)) ([IO.Path]::GetFileNameWithoutExtension($SidebarEvidence))
        $viewport = Get-VisibleSetting 'SettingsView'
        if ($viewport.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern).Current.VerticallyScrollable) {
            throw 'Translation settings should fit the default window height'
        }
        if (Get-VisibleSetting 'TranslationKeyState') {
            if (Get-VisibleSetting 'TranslationApiKeyInput') { throw 'Saved key still displays a password box' }
            if (!(Get-VisibleSetting 'ChangeTranslationKey')) { throw 'Missing replacement action' }
            Write-Output 'PASS saved key state visible with password box hidden'
        }
        Save-SidebarEvidence "$prefix-translation.png"
    }
    $shortHeight = [int](310 * $dpi / 96)
    if (![CloseTest]::SetWindowPos($hwnd, [IntPtr]::Zero, 0, 0, $bounds.R - $bounds.L, $shortHeight, 0x16)) {
        throw 'Could not shorten the settings window'
    }
    $viewport = Wait 'shortened translation viewport can scroll' {
        $node = Get-VisibleSetting 'SettingsView'
        if ($node) {
            $scrollPattern = $node.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
            if ($scrollPattern.Current.VerticallyScrollable) { $node }
        }
    }
    $before = @(foreach ($id in $pages.Keys) {
        (Wait "shortened window $id" { Get-VisibleSetting $id }).Current.BoundingRectangle
    })
    foreach ($rectangle in $before) {
        if ($rectangle.Left -ne $before[0].Left -or $rectangle.Width -ne $before[0].Width) {
            throw 'Sidebar navigation entries do not share the same width and left edge'
        }
    }
    $scroll = $viewport.GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
    $scroll.SetScrollPercent(-1, 100)
    $null = Wait 'right viewport scrolls to the bottom' {
        $scroll.Current.VerticalScrollPercent -ge 99 -and (Get-VisibleSetting 'SaveTranslationSettingsButton')
    }
    $after = @($pages.Keys | ForEach-Object { (Get-VisibleSetting $_).Current.BoundingRectangle })
    if ($after.Count -ne $before.Count) { throw 'Right-side scroll hid a navigation item' }
    for ($i = 0; $i -lt $before.Count; $i++) {
        if ($before[$i] -ne $after[$i]) { throw 'Scrolling the right side moved a sidebar navigation item' }
    }
    Select-SettingsPage 'GeneralSettingsNav' 'CloseBehavior'
    $null = [CloseTest]::SetWindowPos($hwnd, [IntPtr]::Zero, 0, 0, $bounds.R - $bounds.L, $bounds.B - $bounds.T, 0x16)
    $null = Wait 'settings restored to its original height' {
        $restored = [CloseTest+Rect]::new()
        [CloseTest]::GetWindowRect($hwnd, [ref]$restored) -and
            ($restored.B - $restored.T) -eq ($bounds.B - $bounds.T)
    }
    if ($SidebarEvidence) { Save-SidebarEvidence $SidebarEvidence }
    Write-Output "PASS SB01: four equal sidebar entries, selected state follows all pages, right content scrolls while sidebar stays fixed at 310 DIP, DPI $dpi"
    if ($RefinedLayout) { Test-RefinedLayout $bounds $dpi }
    if ($LeaveSettingsOpen) {
        $script:leaveTestApp = $true
        Write-Output "Settings left open at original size on PID $($app.Id)"
    } else {
        Click-TrayCommand '退出'
        Check-Exited
    }
}

function Test-RefinedLayout($windowBounds, $dpi) {
    $height = ($windowBounds.B - $windowBounds.T) * 96 / $dpi
    if ($height -gt 460) { throw "Refined settings window is too tall at $height DIP" }
    $description = Get-VisibleSetting 'CloseBehaviorDescription'
    if (!$description -or [string]::IsNullOrWhiteSpace($description.Current.Name)) {
        throw 'General settings do not explain the active close behavior'
    }
    Select-SettingsPage 'HotKeySettingsNav' 'ResetHotKeysButton'
    $caps = @(foreach ($name in 'PinRegion','PinWindow','PinClipboard','CaptureTranslate') {
        (Get-KeyCap $name).Current.BoundingRectangle
    })
    foreach ($cap in $caps) {
        if ($cap.IsEmpty -or [Math]::Abs($cap.Width - $caps[0].Width) -gt 1 -or
            [Math]::Abs($cap.Right - $caps[0].Right) -gt 1) {
            throw 'All four keycaps must share one right-aligned column'
        }
    }
    if ($SidebarEvidence) {
        $prefix = Join-Path ([IO.Path]::GetDirectoryName($SidebarEvidence)) ([IO.Path]::GetFileNameWithoutExtension($SidebarEvidence))
        Save-SidebarEvidence "$prefix-hotkeys.png"
    }
    Write-Output "PASS RF01 compact window $height DIP, close behavior description, and four aligned keycaps"

    Click-Ui (Get-TrayIcon) -Right
    $null = Wait 'tray items visible' { Get-TrayCommand '截图' }
    if ((Get-TrayCommand '识别') -or (Get-TrayCommand '翻译')) { throw 'Unexpected extra capture entries' }
    $labels = '截图','钉住剪贴板','临时隐藏贴图','恢复上次关闭的贴图','关闭贴图','最近关闭','翻译工作台','设置','退出'
    $items = @($labels | ForEach-Object {
        $item = Get-TrayCommand $_
        if (!$item -or $item.Current.IsOffscreen) { throw "Missing tray item $_" }
        $item
    })
    for ($i = 1; $i -lt $items.Count; $i++) {
        if ($items[$i].Current.BoundingRectangle.Top -le $items[$i - 1].Current.BoundingRectangle.Top) {
            throw 'Tray menu grouping order differs'
        }
    }
    $captureGap = $items[1].Current.BoundingRectangle.Top - $items[0].Current.BoundingRectangle.Bottom
    $settingsGap = $items[6].Current.BoundingRectangle.Top - $items[5].Current.BoundingRectangle.Bottom
    if ($captureGap -lt 2 -or $settingsGap -lt 2) { throw 'The expected tray group separators are missing' }
    if ($items[4].Current.IsEnabled) { throw 'Close Pin should be disabled when no pins exist' }
    if ($SidebarEvidence) {
        Save-TrayMenuEvidence $items[0] "$prefix-tray.png"
    }
    Click-Ui $items[0]
    $overlay = Wait 'refined capture overlay' { Get-TestOverlay $center }
    $hint = Find $overlay $ae::AutomationIdProperty 'DesktopCaptureHint'
    if (!$hint -or $hint.Current.Name -notmatch '单击选中高亮区域.*拖动可自由框选.*Esc') {
        throw "Refined selection hint missing: $($hint.Current.Name)"
    }
    Cancel-Capture
    if (Window-ById 'PinWindow') { throw 'Esc unexpectedly created a pin' }
    Write-Output 'PASS RF02 tray menu groups and updated capture hint; Esc returned without pinning'

    $captureTarget = [CaptureTarget]::Open([int]($center.X - 160), [int]($center.Y - 120), 320, 240)
    try {
        $null = Start-CaptureFromTray '截图'
        Drag-Between $p1 $p2
        $pin = Wait 'test pin exists for tray submenu' { Window-ById 'PinWindow' }
        Verify-PinImage $pin
        Click-Ui (Get-TrayIcon) -Right
        $parent = Wait 'tray Close Pin enabled' {
            $item = Get-TrayCommand '关闭贴图'
            if ($item -and $item.Current.IsEnabled) { $item }
        }
        $box = $parent.Current.BoundingRectangle
        Point-At ([Windows.Point]::new($box.X + $box.Width / 2, $box.Y + $box.Height / 2))
        $child = Wait 'visible controlled pin in tray submenu' {
            $item = Get-TrayCommand '贴图 1 · 160×120'
            if ($item -and !$item.Current.IsOffscreen) { $item }
        }
        if ($SidebarEvidence) { Save-TrayMenuEvidence $child "$prefix-submenu.png" }
        Click-Ui $child
        $null = Wait 'submenu closes the controlled pin' { !(Window-ById 'PinWindow') }
        Write-Output 'PASS RF03 disabled command before pinning; enabled submenu displayed and closed its controlled pin'
    } finally {
        [CaptureTarget]::CloseTarget()
    }
}

function Save-TrayMenuEvidence($item, [string]$file) {
    $box = $item.Current.BoundingRectangle
    $cursor = [CloseTest+Point]::new()
    $cursor.X = [int]($box.X + $box.Width / 2)
    $cursor.Y = [int]($box.Y + $box.Height / 2)
    Point-At ([Windows.Point]::new($box.X + 8, $cursor.Y))
    Start-Sleep -Milliseconds 500
    $menuHandle = [CloseTest]::GetAncestor([CloseTest]::WindowFromPoint($cursor),2)
    $rect = [CloseTest+Rect]::new()
    $actualProcess = [uint32]0
    $null = [CloseTest]::GetWindowThreadProcessId($menuHandle,[ref]$actualProcess)
    if ($actualProcess -ne $app.Id -or ![CloseTest]::GetWindowRect($menuHandle,[ref]$rect)) {
        throw "Cannot locate only the Capin tray menu for $file"
    }
    $bmp = [Drawing.Bitmap]::new($rect.R - $rect.L, $rect.B - $rect.T)
    $graphics = [Drawing.Graphics]::FromImage($bmp)
    try {
        $dc = $graphics.GetHdc()
        try {
            if (![CloseTest]::PrintWindow($menuHandle, $dc, 2)) { throw 'Could not read the tray menu surface' }
        } finally { $graphics.ReleaseHdc($dc) }
        $bmp.Save($file,[Drawing.Imaging.ImageFormat]::Png)
        Write-Output "Saved menu evidence $file"
    } finally { $graphics.Dispose(); $bmp.Dispose() }
}

function Assert-HotKeyRegistration([int]$key, [bool]$registered) {
    $probeId = 0x7240
    $available = [CloseTest]::RegisterHotKey([IntPtr]::Zero, $probeId, 6, $key)
    if ($available) { $null = [CloseTest]::UnregisterHotKey([IntPtr]::Zero, $probeId) }
    elseif ([Runtime.InteropServices.Marshal]::GetLastWin32Error() -ne 1409) {
        throw "Could not probe Windows registration for key $key"
    }
    if ($available -eq $registered) { throw "Unexpected Windows registration for key $key" }
}

function Test-MergedSettings {
    Click-Ui (Get-TrayIcon) -Right
    $settingsItem = Wait 'tray Settings menu item' { Get-TrayCommand '设置' }
    if (Get-TrayCommand '快捷键') { throw 'Tray still has a separate shortcut entry' }
    Click-Ui $settingsItem
    $script:main = Wait 'merged Capin Settings' { Get-SettingsWindow }
    $script:hwnd = [IntPtr]$main.Current.NativeWindowHandle
    Click-TrayCommand '设置'
    Check-SettingsRestored
    $closeCombo = Wait 'General shows Close behavior by default' { Get-VisibleSetting 'CloseBehavior' }
    $originalClose = @($closeCombo.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection())[0].Current.Name
    Select-SettingsPage 'RecognitionSettingsNav' 'VisionLocalLanguage'
    Select-SettingsPage 'TranslationSettingsNav' 'TranslationProviderInput'
    Select-SettingsPage 'GeneralSettingsNav' 'CloseBehavior'
    Check-Mode $originalClose
    Select-SettingsPage 'HotKeySettingsNav' 'ResetHotKeysButton'
    if (Get-VisibleSetting 'CloseBehavior') { throw 'General content is still visible on the shortcut page' }
    Write-Output "PASS SN01: four left navigation items switch the content on the right in the same settings window, DPI $([CloseTest]::GetDpiForWindow($hwnd))"
    $defaults = [ordered]@{
        PinRegion = 'Ctrl+Shift+X'
        PinWindow = 'Ctrl+Shift+W'

        PinClipboard = '未设置'
        CaptureTranslate = 'Ctrl+Shift+T'
    }
    foreach ($command in $defaults.Keys) {
        Wait-KeyCap $command $defaults[$command]
        Assert-NoShortcutStatus $command
    }
    Write-Output 'PASS MS01: single tray settings entry, same window on repeat, all settings controls and four keycaps'
    Write-Output 'PASS SN02: ordinary keycaps omit a separate status and empty keycaps read 未设置'

    Assert-HotKeyRegistration 0x86 $false
    Start-KeyRecording 'PinRegion'
    Send-CaptureHotkey 0x86
    Wait-KeyCap 'PinRegion' 'Ctrl+Shift+F23'
    Assert-HotKeyRegistration 0x86 $true
    Assert-HotKeyRegistration 0x58 $false
    $firstConfig = Wait 'instant hotkey settings file' {
        if (Test-Path -LiteralPath $hotkeyPath) { Get-Content -LiteralPath $hotkeyPath -Raw }
    }
    Click-TrayCommand '退出'
    Check-Exited
    Launch
    Open-Settings
    Select-SettingsPage 'HotKeySettingsNav' 'ResetHotKeysButton'
    Wait-KeyCap 'PinRegion' 'Ctrl+Shift+F23'
    Assert-HotKeyRegistration 0x86 $true
    Write-Output 'PASS MS02: keycap records directly, registers immediately and survives process restart'

    Start-KeyRecording 'PinRegion'
    $null = Wait 'begin recording shows row-local status' {
        (Get-VisibleSetting 'PinRegionHotKeyStatus').Current.Name -ceq '录制中'
    }
    Key 27
    Key 27 -Up
    Wait-KeyCap 'PinRegion' 'Ctrl+Shift+F23'
    Assert-NoShortcutStatus 'PinRegion'
    if ((Get-Content -LiteralPath $hotkeyPath -Raw) -cne $firstConfig) { throw 'Escape changed the saved hotkeys' }
    Assert-HotKeyRegistration 0x86 $true

    Start-KeyRecording 'PinWindow'
    Send-CaptureHotkey 0x86
    $null = Wait 'duplicate shortcut has a row-local error' {
        (Find $main $ae::AutomationIdProperty 'PinWindowHotKeyStatus').Current.Name -ceq '已分配'
    }
    Assert-HotKeyRegistration 0x57 $true
    Assert-HotKeyRegistration 0x86 $true
    if ((Get-Content -LiteralPath $hotkeyPath -Raw) -cne $firstConfig) { throw 'Duplicate shortcut changed the saved hotkeys' }
    Key 27
    Key 27 -Up
    Wait-KeyCap 'PinWindow' 'Ctrl+Shift+W'
    Write-Output 'PASS MS04: duplicate shortcut identifies the edited row and preserves the prior registrations and file'

    $conflictId = 0x7241
    if (![CloseTest]::RegisterHotKey([IntPtr]::Zero, $conflictId, 6, 0x87)) {
        throw 'Cannot reserve the fixture shortcut Ctrl+Shift+F24'
    }
    try {
        Start-KeyRecording 'PinRegion'
        Send-CaptureHotkey 0x87
        $conflictState = Find $main $ae::AutomationIdProperty 'PinRegionHotKeyStatus'
        $conflictLabel = 'Windows registration conflict has a row-local error'
        $missingChord = '未收到组合键，可能已被其他程序占用，请换一组或按 Esc 取消。'
        try {
            $null = Wait $conflictLabel {
                $conflictState.Current.Name -ceq '已被占用' -or
                    (Find $main $ae::AutomationIdProperty 'PinRegionHotKeyDetail').Current.Name -ceq $missingChord
            }
        } catch {
            if ($_.Exception.Message -cne "Timeout waiting for $conflictLabel") { throw }
        }
        $statusText = $conflictState.Current.Name
        $detailText = (Find $main $ae::AutomationIdProperty 'PinRegionHotKeyDetail').Current.Name
        $keyCapText = (Get-KeyCap 'PinRegion').Current.Name
        Write-Output "MS04 external conflict: keycap='$keyCapText', status='$statusText', detail='$detailText'"
        Assert-HotKeyRegistration 0x86 $true
        if ((Get-Content -LiteralPath $hotkeyPath -Raw) -cne $firstConfig) { throw 'Windows conflict changed the saved hotkeys' }
        if ($statusText -ceq '已被占用') {
            Write-Output 'PASS MS04: Windows conflict identifies the edited row and preserves the prior registration and file'
        } elseif ($keyCapText -ceq '请按下组合键…' -and $statusText -ceq '录制中') {
            if ($detailText -ceq $missingChord) {
                Write-Output 'PASS MS04: intercepted chord shows a row-local missing chord hint and preserves the prior registration and file'
            } else {
                Write-Warning 'MS04 external conflict did not show a registration error or a missing chord hint.'
            }
            Key 27
            Key 27 -Up
            Wait-KeyCap 'PinRegion' 'Ctrl+Shift+F23'
            $null = Wait 'Esc hides the original shortcut status and clears the hint' {
                !(Get-VisibleSetting 'PinRegionHotKeyStatus') -and
                    !(Get-VisibleSetting 'PinRegionHotKeyDetail')
            }
        } else {
            throw 'Unexpected keycap or status after the Windows registration conflict'
        }
    } finally {
        $null = [CloseTest]::UnregisterHotKey([IntPtr]::Zero, $conflictId)
    }
    Wait-KeyCap 'PinRegion' 'Ctrl+Shift+F23'

    Start-KeyRecording 'PinWindow'
    Key 8
    Key 8 -Up
    Wait-KeyCap 'PinWindow' '未设置'
    Assert-NoShortcutStatus 'PinWindow'
    Assert-HotKeyRegistration 0x57 $false
    if ((Get-Content -LiteralPath $hotkeyPath -Raw) -ceq $firstConfig) { throw 'Backspace did not change the saved hotkeys' }
    Write-Output 'PASS MS03: Esc preserved the previous binding and Backspace cleared and released a binding'

    Click-Ui (Find $main $ae::AutomationIdProperty 'ResetHotKeysButton')
    foreach ($command in $defaults.Keys) { Wait-KeyCap $command $defaults[$command] }
    Assert-HotKeyRegistration 0x86 $false
    Assert-HotKeyRegistration 0x58 $true
    Assert-HotKeyRegistration 0x57 $true
    Assert-HotKeyRegistration 0x54 $true
    Select-SettingsPage 'GeneralSettingsNav' 'CloseBehavior'
    Check-Mode $originalClose
    Click-TrayCommand '退出'
    Check-Exited
    Launch
    Open-Settings
    Check-Mode $originalClose
    Select-SettingsPage 'HotKeySettingsNav' 'ResetHotKeysButton'
    foreach ($command in $defaults.Keys) { Wait-KeyCap $command $defaults[$command] }
    Write-Output 'PASS MS05: all defaults restored and persisted, custom key released, existing close behavior preserved'
    Click-TrayCommand '退出'
    Check-Exited
    Launch
}

function Test-Settings {
    Open-Settings
    Check-Mode '最小化到任务栏'
    Click-TitleClose $main $hwnd
    $null = Wait 'default close minimizes settings without a dialog' {
        !$app.HasExited -and !(Find-Dialog) -and [CloseTest]::IsIconic($hwnd) -and [CloseTest]::IsWindowVisible($hwnd)
    }
    Click-Ui (Wait 'taskbar settings button' { Get-TaskbarButton })
    Check-SettingsRestored
    Write-Output "PASS cold tray startup, right-click Settings, default minimize and taskbar restore, DPI $([CloseTest]::GetDpiForWindow($hwnd))"

    Click-TitleClose $main $hwnd
    $icon = Get-TrayIcon
    Click-Ui $icon
    Click-Ui $icon
    Check-SettingsRestored
    Click-TitleClose $main $hwnd
    $secondary = Start-Process -FilePath $exe -PassThru
    try {
        if (!$secondary.WaitForExit(5000) -or $secondary.ExitCode -ne 0) { throw 'Secondary launch did not exit normally' }
        Check-SettingsRestored
    } finally { $secondary.Dispose() }
    Write-Output 'PASS physical tray double-click and repeat launch restore the same HWND'

    Set-Mode '询问' 'Ask'
    Click-TitleClose $main $hwnd
    $dialog = Wait 'Ask mode confirmation' { Find-Dialog }
    Click-Ui (Find $dialog $ae::AutomationIdProperty CloseCancel)
    Check-SettingsRestored
    Click-TrayCommand '退出'
    Check-Exited
    Launch
    Open-Settings
    Check-Mode '询问'
    Click-TitleClose $main $hwnd
    $dialog = Wait 'persisted Ask mode confirmation' { Find-Dialog }
    Click-Ui (Find $dialog $ae::AutomationIdProperty CloseMinimizeToTaskbar)
    $null = Wait 'Ask dialog minimize leaves settings on the taskbar' { !(Find-Dialog) -and [CloseTest]::IsIconic($hwnd) }
    Click-Ui (Wait 'taskbar settings button' { Get-TaskbarButton })
    Check-SettingsRestored
    Click-TitleClose $main $hwnd
    $dialog = Wait 'Ask mode confirmation before exit' { Find-Dialog }
    Click-Ui (Find $dialog $ae::AutomationIdProperty CloseExit)
    Check-Exited
    Write-Output 'PASS Ask persists and supports Cancel, Minimize, and Exit; tray Exit bypasses Ask'

    Launch
    Open-Settings
    Set-Mode '退出' 'Exit'
    Click-TitleClose $main $hwnd
    Check-Exited
    Launch
    Open-Settings
    Check-Mode '退出'
    Click-TitleClose $main $hwnd
    Check-Exited
    Write-Output 'PASS Exit mode exits directly and persists after another cold tray startup'
}

function Cancel-Capture {
    Key 27
    Key 27 -Up
    $null = Wait 'overlay dismissed' { !(Window-ById 'DesktopCaptureWindow') }
}

function Start-CaptureFromTray($name) {
    Click-TrayCommand $name
    Wait "$name overlay at test target" { Get-TestOverlay $center }
}

function Test-CaptureCommand($name, $buttonId, $buttonText) {
    $overlay = Start-CaptureFromTray $name
    if ($name -eq '截图') {
        $null = Wait 'active overlay before annotation' {
            [CloseTest]::GetForegroundWindow() -eq [IntPtr]$overlay.Current.NativeWindowHandle
        }
        Key 113; Key 113 -Up
        $null = Wait 'annotation hint after pressing F2' {
            (Find $overlay $ae::AutomationIdProperty DesktopCaptureHint).Current.Name -match '框选后标注'
        }
    }
    Drag-Between $p1 $p2
    $null = Wait "$name selection action '$buttonText'" {
        $button = Find $overlay $ae::AutomationIdProperty $buttonId
        $button -and !$button.Current.IsOffscreen -and $button.Current.IsEnabled -and $button.Current.Name -ceq $buttonText
    }
    Cancel-Capture
    if (Window-ById 'PinWindow') { throw "Canceling tray command $name created a pin" }
}

function Send-CaptureHotkey([byte]$keyCode) {
    foreach ($vk in 17, 16, $keyCode) { Key $vk }
    foreach ($vk in $keyCode, 16, 17) { Key $vk -Up }
}

function Close-TestPin($pin) {
    $image = (Find $pin $ae::AutomationIdProperty PinnedImage).Current.BoundingRectangle
    ClickAt ($image.Left + $image.Width / 2) ($image.Top + $image.Height / 2) -Right
    $close = Wait 'Close Pin in the right-click menu' {
        $condition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty, [int]$app.Id),
            [Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty, 'PinClose'))
        $desktop.FindFirst($scope, $condition)
    }
    Click-Ui $close
}

function Read-DesktopPixel([int]$x, [int]$y) {
    $screenDc = [CloseTest]::GetDC([IntPtr]::Zero)
    if (!$screenDc) { throw 'Could not get desktop device context' }
    try {
        $color = [CloseTest]::GetPixel($screenDc, $x, $y)
        if ($color -eq [uint32]::MaxValue) { throw "Could not read desktop pixel $x,$y" }
        [Drawing.Color]::FromArgb($color -band 255, ($color -shr 8) -band 255, ($color -shr 16) -band 255).ToArgb()
    } finally { $null = [CloseTest]::ReleaseDC([IntPtr]::Zero, $screenDc) }
}

function Point-At($point) {
    if (![CloseTest]::SetCursorPos([int]$point.X, [int]$point.Y)) { throw 'Cannot move pointer' }
}

function Find-BlankDesktopPoint {
    $screen = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    foreach ($row in 1..9) {
        foreach ($column in 1..9) {
            $point = [CloseTest+Point]::new()
            $point.X = [int]($screen.Left + $column * $screen.Width / 10)
            $point.Y = [int]($screen.Top + $row * $screen.Height / 10)
            $root = [CloseTest]::GetAncestor([CloseTest]::WindowFromPoint($point), 2)
            $class = [Text.StringBuilder]::new(64)
            if ([CloseTest]::GetClassName($root, $class, $class.Capacity) -and
                $class.ToString() -in 'Progman', 'WorkerW') {
                return $point
            }
        }
    }

    $tray = [CloseTest]::FindWindow('Shell_TrayWnd', $null)
    $trayBounds = [CloseTest+Rect]::new()
    if ($tray -and [CloseTest]::GetWindowRect($tray, [ref]$trayBounds)) {
        $point = [CloseTest+Point]::new()
        $point.X = [int]($trayBounds.L + ($trayBounds.R - $trayBounds.L) / 4)
        $point.Y = [int](($trayBounds.T + $trayBounds.B) / 2)
        if ([CloseTest]::GetAncestor([CloseTest]::WindowFromPoint($point), 2) -eq $tray) {
            return $point
        }
    }
}

function Test-AutoWindow {
    $lowerPoint = [Windows.Point]::new($center.X - 100, $center.Y)
    $overlapPoint = [Windows.Point]::new($center.X + 35, $center.Y + 10)
    $lowerSample = [Windows.Point]::new($center.X - 130, $center.Y - 85)
    $upperSample = [Windows.Point]::new($center.X + 185, $center.Y + 78)
    $upper = [CaptureTarget]::OpenWindow([int]($center.X + 20), [int]($center.Y - 30), 240, 130, 3)
    try {
        foreach ($item in @(@($target, $lowerSample), @($upper.WindowHandle(), $upperSample))) {
            $nativeBounds = [CloseTest+Rect]::new()
            $null = [CloseTest]::GetWindowRect($item[0], [ref]$nativeBounds)
            $nativePoint = [CloseTest+Point]::new()
            $nativePoint.X = $item[1].X
            $nativePoint.Y = $item[1].Y
            $hit = [CloseTest]::WindowFromPoint($nativePoint)
            $owner = [uint32]0
            $null = [CloseTest]::GetWindowThreadProcessId($hit, [ref]$owner)
            $hitClass = [Text.StringBuilder]::new(64)
            $null = [CloseTest]::GetClassName($hit, $hitClass, $hitClass.Capacity)
            $hitProcess = Get-Process -Id $owner -ErrorAction SilentlyContinue
            Write-Output "Target HWND $($item[0]) bounds ($($nativeBounds.L),$($nativeBounds.T))–($($nativeBounds.R),$($nativeBounds.B)), sample $($item[1]) HWND $hit class $hitClass process $($hitProcess.ProcessName) ARGB $(Read-DesktopPixel $item[1].X $item[1].Y)"
        }
        $lowerColor = Wait 'lower target colors rendered' {
            $color = Read-DesktopPixel $lowerSample.X $lowerSample.Y
            if ($color -eq [Drawing.Color]::CornflowerBlue.ToArgb()) { $color }
        }
        $upperColor = Wait 'upper target colors rendered' {
            $color = Read-DesktopPixel $upperSample.X $upperSample.Y
            if ($color -eq [Drawing.Color]::CornflowerBlue.ToArgb()) { $color }
        }
        $null = Start-CaptureFromTray '截图'
        Point-At $lowerPoint
        $null = Wait 'hover reveals only the lower window' {
            (Read-DesktopPixel $lowerSample.X $lowerSample.Y) -eq $lowerColor -and
            (Read-DesktopPixel $upperSample.X $upperSample.Y) -ne $upperColor
        }
        Point-At $overlapPoint
        $null = Wait 'hover in overlap reveals only the front window' {
            (Read-DesktopPixel $lowerSample.X $lowerSample.Y) -ne $lowerColor -and
            (Read-DesktopPixel $upperSample.X $upperSample.Y) -eq $upperColor
        }
        Cancel-Capture
        if (Window-ById 'PinWindow') { throw 'Esc on hover created a pin' }
        $null = Start-CaptureFromTray '截图'
        ClickAt $overlapPoint.X $overlapPoint.Y
        $first = Wait 'whole front window pin on click' { Window-ById 'PinWindow' }
        Verify-PinImage $first -Offset 1 -Width 240 -Height 130
        $firstHandle = [IntPtr]$first.Current.NativeWindowHandle
        Write-Output 'PASS AW01/AW04 switched hover preview by Z-order and clicked the front window'
    } finally { $upper.CloseWindow() }

    if (![CloseTest]::SetWindowPos($firstHandle, [IntPtr](-1), [int]($center.X - 60), [int]($center.Y - 55), 0, 0, 0x11)) {
        throw 'Cannot position whole-window test pin over the lower target'
    }
    $null = Wait 'old pin overlaps the lower target' { $ae::FromPoint($center).Current.ProcessId -eq $app.Id }
    $null = Start-CaptureFromTray '截图'
    ClickAt $center.X $center.Y
    $second = Wait 'whole lower window pin on click behind old pin' {
        $desktop.FindAll([Windows.Automation.TreeScope]::Children, [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty, 'PinWindow'),
            [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty, [int]$app.Id))) |
            Where-Object { $_.Current.NativeWindowHandle -ne $firstHandle } | Select-Object -First 1
    }
    Verify-PinImage $first -Offset 1 -Width 240 -Height 130
    Verify-PinImage $second -Width 320 -Height 240
    Close-TestPin $second
    Close-TestPin $first
    $null = Wait 'whole-window pins closed' { !(Window-ById 'PinWindow') }
    Write-Output 'PASS AW04 old pin did not affect the candidate or frozen pixels'

    if (!$SkipDefaultHotkeys) {
        Point-At $center
        Send-CaptureHotkey 0x58
        $null = Wait 'Ctrl+Shift+X overlay' { Get-TestOverlay $center }
        ClickAt $center.X $center.Y
        $pin = Wait 'Ctrl+Shift+X whole window pin' { Window-ById 'PinWindow' }
        $null = Wait 'Ctrl+Shift+X activates its pin' { [CloseTest]::GetForegroundWindow() -eq [IntPtr]$pin.Current.NativeWindowHandle }
        Verify-PinImage $pin -Width 320 -Height 240
        Close-TestPin $pin
        $null = Wait 'shortcut whole-window pin closed' { !(Window-ById 'PinWindow') }
        Write-Output 'PASS AW01 default Ctrl+Shift+X used the same whole-window click'

        Point-At $center
        Send-CaptureHotkey 0x57
        $pin = Wait 'Ctrl+Shift+W existing whole-window pin' { Window-ById 'PinWindow' }
        $null = Wait 'Ctrl+Shift+W activates its pin' { [CloseTest]::GetForegroundWindow() -eq [IntPtr]$pin.Current.NativeWindowHandle }
        Verify-PinImage $pin -Width 320 -Height 240
        Close-TestPin $pin
        $null = Wait 'existing shortcut whole-window pin closed' { !(Window-ById 'PinWindow') }
        Write-Output 'PASS existing Ctrl+Shift+W whole-window capture'
    }

    $blank = Find-BlankDesktopPoint
    $null = Start-CaptureFromTray '截图'
    if ($blank -and (Get-TestOverlay ([Windows.Point]::new($blank.X, $blank.Y)))) {
        ClickAt $blank.X $blank.Y
        Start-Sleep -Milliseconds 200
        if (!(Get-TestOverlay $center) -or (Window-ById 'PinWindow')) {
            throw 'Single click on shell background changed the selection state'
        }
        Write-Output 'PASS AW03 blank shell click kept capture open without pinning'
    } else {
        Write-Warning 'AW03 blank click unverified because no unobstructed shell background was found'
    }
    Drag-Between $p1 $p2
    $pin = Wait 'manual drag pin' { Window-ById 'PinWindow' }
    Verify-PinImage $pin
    Close-TestPin $pin
    $null = Wait 'manual drag pin closed' { !(Window-ById 'PinWindow') }
    Write-Output 'PASS AW02 manual drag and AW03 Esc then reentry'
    Test-CaptureCommand '截图' DesktopEditorCopyButton '复制'
    Write-Output 'PASS F2 before selection opens annotation and export; Esc cancels'
}

function Test-Capture {
    $null = Start-CaptureFromTray '截图'
    Cancel-Capture
    if (Window-ById 'PinWindow') { throw 'Cancel made a pin' }
    $null = Start-CaptureFromTray '截图'
    Drag-Between $p1 $p2
    $first = Wait 'first region pin' { Window-ById 'PinWindow' }
    $null = Wait 'new pin accepts Ctrl+C without another click' {
        [CloseTest]::GetForegroundWindow() -eq [IntPtr]$first.Current.NativeWindowHandle
    }
    Verify-PinImage $first

    [CaptureTarget]::SetPattern(3)
    $firstHandle = [IntPtr]$first.Current.NativeWindowHandle
    if (![CloseTest]::SetWindowPos($firstHandle, [IntPtr](-1), [int]($center.X - 60), [int]($center.Y - 55), 0, 0, 0x11)) {
        throw 'Cannot position old test pin over the rotated target'
    }
    $null = Wait 'old pin overlaps the next selection' { $ae::FromPoint($center).Current.ProcessId -eq $app.Id }
    $null = Start-CaptureFromTray '截图'
    Drag-Between $p1 $p2
    $second = Wait 'second region pin' {
        $desktop.FindAll([Windows.Automation.TreeScope]::Children, [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty, 'PinWindow'),
            [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty, [int]$app.Id))) |
            Where-Object { $_.Current.NativeWindowHandle -ne $firstHandle } | Select-Object -First 1
    }
    Verify-PinImage $first
    Verify-PinImage $second -Offset 1
    if ($PinCloseMenu) {
        Test-PinCloseMenu $first $second
        return
    }
    Close-TestPin $second
    Close-TestPin $first
    $null = Wait 'both test pins closed' { !(Window-ById 'PinWindow') }
    [CaptureTarget]::SetPattern(0)
    Write-Output 'PASS tray pin, Esc and reentry, two exact images when previous pin overlapped'

    if (!$ShortcutEditor -and !$MergedSettings) {
        Test-CaptureCommand '截图' DesktopEditorCopyButton '复制'
        Write-Output 'PASS screenshot reaches annotation and cancels'
    }

    if (!$SkipDefaultHotkeys) {
        Send-CaptureHotkey 0x58
        $null = Wait 'Ctrl+Shift+X overlay' { Get-TestOverlay $center }
        Cancel-Capture
        Send-CaptureHotkey 0x58
        $null = Wait 'Ctrl+Shift+X overlay on reentry' { Get-TestOverlay $center }
        Drag-Between $p1 $p2
        $pin = Wait 'Ctrl+Shift+X pin' { Window-ById 'PinWindow' }
        Verify-PinImage $pin
        Close-TestPin $pin
        $null = Wait 'Ctrl+Shift+X test pin closed' { !(Window-ById 'PinWindow') }
        if ($ShortcutEditor -or $MergedSettings) {
            Write-Output 'PASS default Ctrl+Shift+X while resident, Esc and exact pixels on reentry'
            return
        }

        $null = [CloseTest]::SetCursorPos($center.X, $center.Y)
        Send-CaptureHotkey 0x57
        $pin = Wait 'Ctrl+Shift+W pin' { Window-ById 'PinWindow' }
        Verify-PinImage $pin -Width 320 -Height 240
        Close-TestPin $pin
        $null = Wait 'Ctrl+Shift+W test pin closed' { !(Window-ById 'PinWindow') }

        Send-CaptureHotkey 0x54
        $overlay = Wait 'Ctrl+Shift+T overlay' { Get-TestOverlay $center }
        Drag-Between $p1 $p2
        $null = Wait 'Ctrl+Shift+T translation action' {
            $confirm = Find $overlay $ae::AutomationIdProperty DesktopCaptureConfirmButton
            $confirm -and $confirm.Current.Name -ceq '翻译'
        }
        Cancel-Capture
        Write-Output 'PASS default Ctrl+Shift+X, Ctrl+Shift+W and Ctrl+Shift+T while resident'
    }
}

function Test-PinCloseMenu($first, $second) {
    $firstHandle = [IntPtr]$first.Current.NativeWindowHandle
    $secondHandle = [IntPtr]$second.Current.NativeWindowHandle
    $left = [int]($center.X - 300)
    $right = [int]($center.X + 200)
    $top = [int]($center.Y - 110)
    if (![CloseTest]::SetWindowPos($firstHandle, [IntPtr](-1), $left, $top, 0, 0, 0x11) -or
        ![CloseTest]::SetWindowPos($secondHandle, [IntPtr](-1), $right, $top, 0, 0, 0x11)) {
        throw 'Cannot position both test pins in the controlled window area'
    }
    $firstBox = Wait 'both test pins moved apart' {
        $box = $first.Current.BoundingRectangle
        if ([Math]::Abs($box.Left - $left) -lt 24 -and
            [Math]::Abs($second.Current.BoundingRectangle.Left - $right) -lt 24 -and
            !$box.IntersectsWith($second.Current.BoundingRectangle)) { $box }
    }

    function Get-OpenPinMenu {
        $condition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty, [int]$app.Id),
            [Windows.Automation.PropertyCondition]::new($ae::ControlTypeProperty, [Windows.Automation.ControlType]::MenuItem))
        $desktop.FindAll($scope,$condition) |
            Where-Object { !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty } |
            Sort-Object { $_.Current.BoundingRectangle.Top }
    }

    $picture = (Find $second $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
    ClickAt ($picture.X + $picture.Width / 2) ($picture.Y + $picture.Height / 2) -Right
    $items = @(Wait 'image right-click includes Close Pin' {
        $menu = @(Get-OpenPinMenu)
        if ($menu.Current.Name -contains '关闭贴图') { $menu }
    })
    if ($items[-1].Current.Name -ne '关闭贴图') { throw 'Close Pin is not the final visible menu command' }
    $rightClickIds = @($items | ForEach-Object { $_.Current.AutomationId })
    foreach ($id in 'PinTopmost','PinClickThrough','PinCopy','PinHide') {
        if ($id -notin $rightClickIds) { throw "Existing pin command $id is missing" }
    }
    if ($items[0].Current.AutomationId -ne 'PinCopy' -or
        ($items | Where-Object { $_.Current.AutomationId -eq 'PinHide' }).Current.Name -ne '隐藏贴图（从托盘恢复）') {
        throw 'Pin menu no longer begins with Copy or does not clearly label Hide Pin'
    }
    $vision = $items | Where-Object { $_.Current.AutomationId -eq 'PinTranslateImage' }
    if (!$vision) { throw 'Missing direct image translation' }
    Click-Ui $vision
    $dialog = Wait 'local image preview' { Window-ById 'ImageTranslationWindow' }
    $submit = Wait 'send button' { Find $dialog $ae::AutomationIdProperty 'ImageTranslationSubmit' }
    if ($submit.Current.Name -ne '发送图片并翻译') { throw 'Expected explicit upload action' }
    Write-Output "PASS image translation preview; send enabled=$($submit.Current.IsEnabled)"
    $dialog.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern).Close()
    $null = Wait 'preview closed' { !(Window-ById 'ImageTranslationWindow') }
    ClickAt ($picture.X + $picture.Width / 2) ($picture.Y + $picture.Height / 2) -Right
    $items = @(Wait 'right-click after preview' {
        $menu = @(Get-OpenPinMenu)
        if ($menu.Current.Name -contains '关闭贴图') { $menu }
    })
    Click-Ui $items[-1]
    $null = Wait 'right-click closes only the second pin' {
        $pin = Window-ById 'PinWindow'
        $pin -and $pin.Current.NativeWindowHandle -eq $firstHandle -and
            ![CloseTest]::IsWindowVisible($secondHandle)
    }
    if ($first.Current.BoundingRectangle -ne $firstBox) { throw 'Surviving pin was moved or resized' }
    Verify-PinImage $first
    Write-Output 'PASS PC11 image right-click Close Pin at bottom closes only the chosen pin; survivor position and pixels match'

    foreach ($id in 'PinOptionsButton','ClosePinButton','PinDragHandle') {
        if (Find $first $ae::AutomationIdProperty $id) { throw "Unexpected footer control $id" }
    }
    $image = (Find $first $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
    if ($firstBox.Width -gt $image.Width + 26 -or $firstBox.Height -gt $image.Height + 26) {
        throw 'Unnecessary footer or padding'
    }
    ClickAt ($firstBox.Left + 3) ($firstBox.Top + $firstBox.Height / 2) -Right
    $options = @(Wait 'edge right click' {
        $menu = @(Get-OpenPinMenu)
        if ($menu.Current.Name -contains '关闭贴图') { $menu }
    })
    Click-Ui $options[-1]
    $null = Wait 'edge menu closes the remaining pin' { !(Window-ById 'PinWindow') }
    Write-Output 'PASS PC12 compact pin with right-click on edge'
}

try {
    if (!$ShortcutEditor -and !$MergedSettings -and !$SettingsSidebar -and !$AutoWindow -and !$WindowRegions -and !$PinCloseMenu -and $hadOldSettings) { Remove-Item -LiteralPath $path }
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $center = [Windows.Point]::new([Math]::Floor($bounds.Left + $bounds.Width / 2), [Math]::Floor($bounds.Top + $bounds.Height / 2))
    if ($AutoWindow -or $WindowRegions -or $PinCloseMenu -or $RefinedLayout) {
        $center = [Windows.Point]::new([Math]::Floor($bounds.Left + $bounds.Width / 4), [Math]::Floor($bounds.Top + $bounds.Height / 4))
    }
    $p1 = [Windows.Point]::new($center.X - 80, $center.Y - 60)
    $p2 = [Windows.Point]::new($center.X + 80, $center.Y + 60)
    Write-Output "Windows $([Environment]::OSVersion.Version), monitors $([Windows.Forms.Screen]::AllScreens.Count)"
    Launch
    if ($SettingsSidebar) {
        Test-SettingsSidebar
        return
    }
    if ($ShortcutEditor) { Test-ShortcutEditor }
    if ($MergedSettings) { Test-MergedSettings }
    if ($WindowRegions) {
        . (Join-Path $PSScriptRoot 'WindowRegionSmoke.ps1')
        Test-WindowRegions
        return
    }
    $target = [CaptureTarget]::Open([int]($center.X - 160), [int]($center.Y - 120), 320, 240)
    if ($AutoWindow) {
        Write-Output "Capture target DPI $([CloseTest]::GetDpiForWindow($target)), primary bounds $([Windows.Forms.Screen]::PrimaryScreen.Bounds)"
        Test-AutoWindow
        return
    }
    Test-Capture
    [CaptureTarget]::CloseTarget()
    $target = $null
    if (!$ShortcutEditor -and !$MergedSettings -and !$PinCloseMenu) { Test-Settings }
} finally {
    if ($target) { [CaptureTarget]::CloseTarget() }
    if ($app -and !$app.HasExited -and !$leaveTestApp) {
        try {
            if (Window-ById 'DesktopCaptureWindow') { Cancel-Capture }
            if (Find-Dialog) {
                $dialog = Find-Dialog
                Click-Ui (Find $dialog $ae::AutomationIdProperty CloseExit)
            } else { Click-TrayCommand '退出' }
            Check-Exited
        } catch { Write-Warning "Test process PID $($app.Id) needs normal cleanup: $_" }
    }
    foreach ($process in $procs) { $process.Dispose() }
    if ($MergedSettings) {
        if (Test-Path -LiteralPath $hotkeyPath) { Remove-Item -LiteralPath $hotkeyPath }
        if ($noticeFile) {
            if (!(Test-Path -LiteralPath $noticePath) -or (Get-Item -LiteralPath $noticePath).Length -ne 0) {
                [IO.File]::WriteAllBytes($noticePath, [byte[]]@())
            }
        } elseif (Test-Path -LiteralPath $noticePath) {
            Remove-Item -LiteralPath $noticePath
        }
        if (!$cfgExisted -and (Test-Path -LiteralPath $settings) -and !(Get-ChildItem -LiteralPath $settings -Force)) {
            Remove-Item -LiteralPath $settings
        }
    } elseif (!$ShortcutEditor -and !$SettingsSidebar -and !$AutoWindow -and !$WindowRegions -and !$PinCloseMenu) {
        if ($hadOldSettings) { [IO.File]::WriteAllBytes($path, [byte[]]$oldSettings) }
        elseif (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }
        if (!$cfgExisted -and (Test-Path -LiteralPath $settings) -and !(Get-ChildItem -LiteralPath $settings -Force)) {
            Remove-Item -LiteralPath $settings
        }
    }
    if ([CloseTest]::GetClipboardSequenceNumber() -ne $cb) { throw "Clipboard sequence changed from $cb" }
    if ($MergedSettings) { Write-Output 'Original hotkey file state restored, clipboard sequence unchanged' }
    elseif ($ShortcutEditor -or $SettingsSidebar -or $AutoWindow -or $WindowRegions -or $PinCloseMenu) { Write-Output 'Clipboard sequence unchanged' }
    else { Write-Output 'Original close-behavior file state restored, clipboard sequence unchanged' }
}
