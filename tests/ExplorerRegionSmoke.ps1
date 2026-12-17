# Windows File Explorer baseline. Opens and closes one new controlled window.
[CmdletBinding()]
param([switch]$InspectOnly, [switch]$ExpectPrecise, [switch]$StartApp, [string]$ProbeExe, [switch]$RegionAlt)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,WindowsBase,System.Drawing,System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ExplorerQa {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int height, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint message, IntPtr wp, IntPtr lp);
    [DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, uint a, out Rect value, int size);
}
'@
$null = [ExplorerQa]::SetThreadDpiAwarenessContext([IntPtr](-4))
$ae = [Windows.Automation.AutomationElement]
$control = [Windows.Automation.TreeWalker]::ControlViewWalker
$raw = [Windows.Automation.TreeWalker]::RawViewWalker
$fixtureFolder = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '../obj')).Path 'CapinExplorerRegionFixture'
$null = New-Item -ItemType Directory -Path $fixtureFolder -Force
if ($InspectOnly -and $ProbeExe) {
    $null = New-Item -ItemType Directory -Path (Join-Path $fixtureFolder 'CapinRegionRow') -Force
}
$shell = New-Object -ComObject Shell.Application
$known = @($shell.Windows() | ForEach-Object { $_.HWND })
$fixture = $null
$hwnd = [IntPtr]::Zero

function Find-Fixture {
    foreach ($window in $shell.Windows()) {
        try {
            if ($window.HWND -notin $known -and $window.LocationURL -and
                [Uri]::new($window.LocationURL).LocalPath.TrimEnd('\') -eq $fixtureFolder) { return $window }
        } catch {
            # An unrelated existing window can close while ShellWindows is enumerated.
        }
    }
}

function Describe-ExplorerNode($node, [switch]$AllowName) {
    $n = $node.Current
    $name = if ($AllowName -or $n.ControlType.ProgrammaticName -match 'ToolBar|MenuBar|Tree|Navigation') { $n.Name } else { '' }
    $nativeRoot = if ($n.NativeWindowHandle) { [ExplorerQa]::GetAncestor([IntPtr]$n.NativeWindowHandle, 2) } else { 0 }
    "type=$($n.ControlType.ProgrammaticName) id=$($n.AutomationId) class=$($n.ClassName) hwnd=$($n.NativeWindowHandle) nativeRoot=$nativeRoot off=$($n.IsOffscreen) rect=$($n.BoundingRectangle) name=$name"
}

function Describe-ExplorerPath($point) {
    "PATH $point"
    $node = $ae::FromPoint($point)
    for ($index = 0; $node -and $index -lt 16; $index++) {
        Describe-ExplorerNode $node
        if ($node.Current.NativeWindowHandle -eq $hwnd.ToInt64()) { break }
        $node = $raw.GetParent($node)
    }
}

function Import-CapinSmokeChecks {
    $mainScript = Get-Content (Join-Path $PSScriptRoot 'TrayDesktopSmoke.ps1') -Raw -Encoding utf8
    $start = $mainScript.IndexOf('Add-Type -TypeDefinition @"')
    $end = $mainScript.IndexOf('$exe = (Resolve-Path')
    # Helpers are imported into the script scope without launching the tray
    # scenario, which normally assumes no Capin process is active.
    $header = $mainScript.Substring($start, $end - $start).Replace('$ae =', '$script:ae =').
        Replace('$scope =', '$script:scope =').Replace('$desktop =', '$script:desktop =')
    . ([scriptblock]::Create($header))
    $ast = [scriptblock]::Create($mainScript).Ast
    $names = 'Wait','Find','ClickAt','Click-Ui','Window-ById','Get-TestOverlay','Key',
        'Send-CaptureHotkey','Point-At','Read-DesktopPixel','Cancel-Capture','Close-TestPin','Drag-Between',
        'Select-Ui','Get-TaskbarButton','Get-TrayIcon','Get-TrayCommand','Click-TrayCommand'
    foreach ($definition in $ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and
                $n.Name -in $names}, $true)) {
        $body = $definition.Extent.Text -replace "^function $($definition.Name)", "function script:$($definition.Name)"
        . ([scriptblock]::Create($body))
    }
}

function New-TestScreenBitmap($box) {
    $image = [Drawing.Bitmap]::new([int]$box.Width, [int]$box.Height)
    $graphics = [Drawing.Graphics]::FromImage($image)
    try { $graphics.CopyFromScreen([int]$box.X, [int]$box.Y, 0, 0, $image.Size) }
    catch { $image.Dispose(); throw }
    finally { $graphics.Dispose() }
    $image
}

function Compare-ExplorerPin($pin, $original) {
    $frame = $pin.Current.BoundingRectangle
    $region = (Find $pin $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
    if ($region.Width -ne $original.Width -or $region.Height -ne $original.Height) { return $false }
    $bitmap = [Drawing.Bitmap]::new([int]$frame.Width, [int]$frame.Height)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $dc = $graphics.GetHdc()
        try {
            if (![CloseTest]::PrintWindow([IntPtr]$pin.Current.NativeWindowHandle, $dc, 2)) {
                throw 'Cannot print the new test pin'
            }
        } finally { $graphics.ReleaseHdc($dc); $graphics.Dispose() }
        $left = [int]($region.X - $frame.X)
        $top = [int]($region.Y - $frame.Y)
        for ($i = 0; $i -lt $original.Height; $i++) {
            for ($j = 0; $j -lt $original.Width; $j++) {
                if (($bitmap.GetPixel($left + $j,$top + $i).ToArgb() -band 0xffffff) -ne
                    ($original.GetPixel($j,$i).ToArgb() -band 0xffffff)) {
                    return $false
                }
            }
        }
        return $true
    } finally { $bitmap.Dispose() }
}

function Test-ExplorerPoint($test, $checks, $windowBox) {
    $knownPins = @(Get-TestPins | ForEach-Object { $_.Current.NativeWindowHandle })
    $point = $test.Point
    Point-At ([Windows.Point]::new($windowBox.Right + 15, $windowBox.Top + 10))
    Start-Sleep -Milliseconds 200
    $expected = New-TestScreenBitmap $test.Box
    $base = @($checks | ForEach-Object { Read-DesktopPixel $_.Point.X $_.Point.Y })
    try {
        Send-CaptureHotkey 0x58
        $null = Wait 'Capin region capture overlay' { Get-TestOverlay $point }
        Point-At $point
        $watch = [Diagnostics.Stopwatch]::StartNew()
        do {
            Start-Sleep -Milliseconds 140
            $clear = @()
            for ($i = 0; $i -lt $checks.Count; $i++) {
                $check = $checks[$i].Point
                if ((Read-DesktopPixel $check.X $check.Y) -eq $base[$i]) { $clear += $checks[$i].Name }
            }
            $previewCorrect = if ($test.Name -eq 'whole') { $clear.Count -eq $checks.Count }
                else { $clear.Count -eq 1 -and $clear[0] -eq $test.Name }
            if ($test.Name -in 'command','secondary','gap') {
                $previewCorrect = $clear.Count -eq 3 -and
                    @($clear | Where-Object { $_ -notin 'command','secondary','gap' }).Count -eq 0
            }
        } while (!$previewCorrect -and $watch.ElapsedMilliseconds -lt 1700)
        "preview $($test.Name) unshaded=[$($clear -join ',')] point=$point expected=$($test.Box)"
        if (!$test.Click) {
            Cancel-Capture
            return
        }
        ClickAt $point.X $point.Y
        $pin = Wait "pin for $($test.Name)" {
            Get-TestPins | Where-Object { $_.Current.NativeWindowHandle -notin $knownPins } | Select-Object -First 1
        }
        try {
            $imageBox = (Find $pin $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
            $pixelMatch = Compare-ExplorerPin $pin $expected
            "pin $($test.Name) physical=$($imageBox.Width)x$($imageBox.Height) precise=$pixelMatch"
            $sizeCorrect = $imageBox.Width -eq $test.Box.Width -and $imageBox.Height -eq $test.Box.Height
            $failed = if ($test.Name -eq 'address') {
                # Address selection is a separate behavior. Whole-window fallback
                # is allowed, but the command-row rectangle would be misleading.
                $command = @($checks | Where-Object Name -eq 'command')[0].Box
                $clear.Count -eq 1 -and $clear[0] -eq 'command' -or
                    ($imageBox.Width -eq $command.Width -and $imageBox.Height -eq $command.Height)
            } elseif ($test.Name -eq 'whole') {
                # Native chrome can repaint on activation changes; rely on exact
                # frame size, untouched sample pixels and the manual pixel check.
                !$previewCorrect -or !$sizeCorrect
            } else {
                !$previewCorrect -or !$pixelMatch
            }
            if ($ExpectPrecise -and $failed) {
                Write-Warning "Precise region check failed for $($test.Name)"
                $script:failures++
            }
        } finally { Close-TestPin $pin }
    } finally {
        $expected.Dispose()
        if (Window-ById 'DesktopCaptureWindow') { Cancel-Capture }
    }
}

function Test-ExplorerRegressions($checks, $windowBox) {
    $point = $checks[-1].Point
    $originalPins = @(Get-TestPins | ForEach-Object { $_.Current.NativeWindowHandle })
    $null = [ExplorerQa]::SetForegroundWindow($hwnd)
    Send-CaptureHotkey 0x58
    $null = Wait 'Explorer overlay before cancel' { Get-TestOverlay $point }
    Point-At $point
    Cancel-Capture
    if (Get-TestPins | Where-Object { $_.Current.NativeWindowHandle -notin $originalPins }) {
        throw 'Cancel introduced a pin'
    }
    $dragStart = [Windows.Point]::new($point.X - 90, $point.Y - 70)
    $dragBox = [Windows.Rect]::new($dragStart.X, $dragStart.Y, 90, 70)
    $original = New-TestScreenBitmap $dragBox
    try {
        Send-CaptureHotkey 0x58
        $null = Wait 'Explorer overlay after cancel' { Get-TestOverlay $point }
        Drag-Between $dragStart $point
        $pin = Wait 'Explorer manual crop pin' {
            Get-TestPins | Where-Object { $_.Current.NativeWindowHandle -notin $originalPins } | Select-Object -First 1
        }
        try {
            if (!(Compare-ExplorerPin $pin $original)) { throw 'Explorer manual crop pixels did not match' }
        } finally { Close-TestPin $pin }
    } finally { $original.Dispose() }
    $null = [ExplorerQa]::SetForegroundWindow($hwnd)
    Point-At $checks[1].Point
    Send-CaptureHotkey 0x57
    $pin = Wait 'Explorer direct whole-window pin' {
        Get-TestPins | Where-Object { $_.Current.NativeWindowHandle -notin $originalPins } | Select-Object -First 1
    }
    try {
        $imageBox = (Find $pin $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
        if ($imageBox.Width -ne $windowBox.Width -or $imageBox.Height -ne $windowBox.Height) {
            throw "Direct whole-window capture returned $imageBox instead of Explorer frame $windowBox"
        }
    } finally { Close-TestPin $pin }
    'PASS Explorer cancel, reentry, 6,300-pixel manual crop, and direct whole-window hotkey'
}

function Get-TestPins {
    $condition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($ae::ProcessIdProperty,[int]$app.Id),
        [Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty,'PinWindow'))
    $desktop.FindAll([Windows.Automation.TreeScope]::Children,$condition)
}

try {
    if (!$InspectOnly) {
        $app = Get-Process Capin -ErrorAction SilentlyContinue
        if (!$app -and $StartApp) {
            $app = Start-Process -FilePath (Resolve-Path (Join-Path $PSScriptRoot '../dist/Screenpaste-win-x64/Capin.exe')).Path -WindowStyle Hidden -PassThru
            Start-Sleep -Milliseconds 700
        }
        if (@($app).Count -ne 1) { throw 'Expected exactly one Capin process when testing Explorer capture' }
        Import-CapinSmokeChecks
        if ($RegionAlt) {
            function Send-CaptureHotkey([byte]$keyCode) {
                $modifier = if ($keyCode -eq 0x58) {18} else {16}
                foreach ($vk in 17, $modifier, $keyCode) { Key $vk }
                foreach ($vk in $keyCode, $modifier, 17) { Key $vk -Up }
            }
        }
        $oldClipboard = [CloseTest]::GetClipboardSequenceNumber()
    }
    Start-Process -FilePath explorer.exe -ArgumentList "/n,`"$fixtureFolder`""
    for ($attempt = 0; !$fixture -and $attempt -lt 30; $attempt++) {
        $fixture = Find-Fixture
        if (!$fixture) { Start-Sleep -Milliseconds 250 }
    }
    if (!$fixture) { throw 'Explorer did not open the fixture in a separate new window' }
    $hwnd = [IntPtr]$fixture.HWND
    $screen = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $null = [ExplorerQa]::SetWindowPos($hwnd, [IntPtr]::Zero, $screen.Left + 135, $screen.Top + 130,
        [Math]::Min(1430, $screen.Width - 270), [Math]::Min(900, $screen.Height - 260), 0x0040)
    $null = [ExplorerQa]::SetForegroundWindow($hwnd)
    Start-Sleep -Milliseconds 550
    $bounds = [ExplorerQa+Rect]::new()
    if ([ExplorerQa]::DwmGetWindowAttribute($hwnd, 9, [ref]$bounds, 16) -ne 0) { throw 'Cannot obtain Explorer physical frame' }
    $dpi = [ExplorerQa]::GetDpiForWindow($hwnd)
    "Windows $([Environment]::OSVersion.Version), monitors $([Windows.Forms.Screen]::AllScreens.Count), dpi=$dpi hwnd=$hwnd frame=$($bounds.L),$($bounds.T),$($bounds.R),$($bounds.B)"
    $root = $ae::FromHandle($hwnd)
    'Root'
    Describe-ExplorerNode $root
    foreach ($kind in 'ToolBar','MenuBar','Tree','Edit','ComboBox','List') {
        $condition = [Windows.Automation.PropertyCondition]::new($ae::ControlTypeProperty,[Windows.Automation.ControlType]::$kind)
        foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)) {
            Describe-ExplorerNode $node
        }
    }
    'Root ControlView direct walker'
    for ($node = $control.GetFirstChild($root); $node; $node = $control.GetNextSibling($node)) {
        Describe-ExplorerNode $node
    }
    'Root ControlView direct query'
    foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Children,[Windows.Automation.Automation]::ControlViewCondition)) {
        Describe-ExplorerNode $node
    }
    'XAML bridge descendants in the command band'
    $bridge = $root.FindFirst([Windows.Automation.TreeScope]::Children,
        [Windows.Automation.PropertyCondition]::new($ae::ClassNameProperty, 'Microsoft.UI.Content.DesktopChildSiteBridge'))
    if ($bridge) {
        foreach ($node in $bridge.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Automation]::ControlViewCondition)) {
            $box = $node.Current.BoundingRectangle
            if (!$box.IsEmpty -and $box.Y -lt $bounds.T + 140 * $dpi / 96.0) { Describe-ExplorerNode $node }
        }
    }
    $scale = $dpi / 96.0
    foreach ($position in @(@(65,185), @(205,100), @(260,63), @(60,120))) {
        $point = [Windows.Point]::new($bounds.L + $position[0] * $scale, $bounds.T + $position[1] * $scale)
        Describe-ExplorerPath $point
    }
    if ($InspectOnly -and $ProbeExe) {
        function Get-RegionBox([string]$id) {
            $condition = [Windows.Automation.PropertyCondition]::new($ae::AutomationIdProperty, $id)
            $item = $root.FindFirst([Windows.Automation.TreeScope]::Descendants, $condition)
            if (!$item) { throw "Explorer region unavailable: $id" }
            $item.Current.BoundingRectangle
        }
        $nav = Get-RegionBox 'ProperTreeHost'
        $cmd = Get-RegionBox 'FileExplorerCommandBar'
        $second = Get-RegionBox 'FileExplorerSecondaryCommandBar'
        $cmd.Union($second)
        foreach ($box in @($nav,$cmd)) {
            $x = [int]($box.X + 90)
            $y = [int]($box.Y + [Math]::Min(120.0, $box.Height / 2))
            "EXPECTED $box"
            $result = & $ProbeExe --region-levels $hwnd.ToInt64() $bounds.L $bounds.T $bounds.R $bounds.B $x $y
            $result
            if ($LASTEXITCODE -or $result -notlike "*$box*") { throw "Missing level for $box" }
        }
        $entry = $root.FindFirst([Windows.Automation.TreeScope]::Descendants,
            [Windows.Automation.PropertyCondition]::new($ae::NameProperty, 'CapinRegionRow'))
        if (!$entry) { throw 'Fixture entry not found' }
        $box = $entry.Current.BoundingRectangle
        $list = $control.GetParent($entry).Current.BoundingRectangle
        $box.Intersect($list)
        $box.Intersect([Windows.Rect]::new($bounds.L,$bounds.T,$bounds.R-$bounds.L,$bounds.B-$bounds.T))
        "EXPECTED row $box"
        $x = [int]($box.X + 72)
        $y = [int]($box.Y + $box.Height / 2)
        $result = & $ProbeExe --region-levels $hwnd.ToInt64() $bounds.L $bounds.T $bounds.R $bounds.B $x $y
        $result
        if ($LASTEXITCODE -or $result -notlike "*$box*") { throw 'Missing row' }
        if ($result -notlike "*$list*") { throw 'Missing list' }
    }
    if (!$InspectOnly) {
        $winBox = [Windows.Rect]::new($bounds.L, $bounds.T, $bounds.R - $bounds.L, $bounds.B - $bounds.T)
        $nav = (Find $root $ae::AutomationIdProperty 'ProperTreeHost').Current.BoundingRectangle
        $command = (Find $root $ae::AutomationIdProperty 'FileExplorerCommandBar').Current.BoundingRectangle
        $secondary = (Find $root $ae::AutomationIdProperty 'FileExplorerSecondaryCommandBar').Current.BoundingRectangle
        $address = (Find $root $ae::AutomationIdProperty 'PART_AutoSuggestBox').Current.BoundingRectangle
        $row = $command
        if ($ExpectPrecise) { $row.Union($secondary) }
        $gap = [Windows.Point]::new(($command.Right + $secondary.Left) / 2, $command.Y + 42)
        $tests = @(
            @{ Name = 'navigation'; Box = $nav; Point = [Windows.Point]::new($nav.X + 90, $nav.Y + 120); Click = $true },
            @{ Name = 'command'; Box = $row; Point = [Windows.Point]::new($command.X + 100, $command.Y + 36); Click = $true },
            @{ Name = 'secondary'; Box = $row; Point = [Windows.Point]::new($secondary.X + 75, $secondary.Y + 36); Click = $true },
            @{ Name = 'gap'; Box = $row; Point = $gap; Click = $true },
            @{ Name = 'address'; Box = $address; Point = [Windows.Point]::new($address.X + 180, $address.Y + 27); Click = $true }
        )
        $checks = @($tests | ForEach-Object {
            @{ Name = $_.Name; Box = $_.Box; Point = $_.Point }
        })
        $checks += @{ Name = 'content'; Point = [Windows.Point]::new($winBox.Right - 180, $winBox.Bottom - 140) }
        $script:failures = 0
        foreach ($test in $tests) {
            $null = [ExplorerQa]::SetForegroundWindow($hwnd)
            Test-ExplorerPoint $test $checks $winBox
        }
        if ($ExpectPrecise) {
            Test-ExplorerPoint @{ Name = 'whole'; Box = $winBox; Point = $checks[-1].Point; Click = $true } $checks $winBox
            Test-ExplorerRegressions $checks $winBox
        }
        if ([CloseTest]::GetClipboardSequenceNumber() -ne $oldClipboard) { throw 'Clipboard sequence changed' }
        if ($failures) { throw "$failures Explorer region(s) failed precise capture" }
    }
} finally {
    if ($hwnd -ne [IntPtr]::Zero -and [ExplorerQa]::IsWindow($hwnd)) {
        $null = [ExplorerQa]::PostMessage($hwnd, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    }
}
