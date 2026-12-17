# Invoked by DesktopSmoke.ps1 -RealCapture after the isolated app window is ready.
Add-Type -ReferencedAssemblies System.Windows.Forms,System.Drawing -TypeDefinition @'
using System;
using System.Threading;
using System.Drawing;
using System.Windows.Forms;
using System.Runtime.InteropServices;

public sealed class CaptureTarget : Form {
    private static readonly Color[] Blocks = { Color.CornflowerBlue, Color.Gold, Color.SeaGreen, Color.Orchid };
    private static CaptureTarget target;
    private static int pattern;
    private static int clicks;
    public static int Clicks { get { return Volatile.Read(ref clicks); } }
    protected override void OnMouseDown(MouseEventArgs e) {
        if (e.Button == MouseButtons.Left) Interlocked.Increment(ref clicks);
        base.OnMouseDown(e);
    }
    private static Bitmap reference;
    public static void SetReference(string path) {
        target.Invoke(new Action(delegate {
            if (reference != null) reference.Dispose();
            using (var input = new Bitmap(path)) { reference = new Bitmap(input); }
            pattern = 6; target.Show(); target.Refresh();
        }));
    }
    private static readonly ManualResetEvent Ready = new ManualResetEvent(false);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    public static IntPtr Open(int x, int y, int width, int height) {
        var thread = new Thread(delegate() {
            SetThreadDpiAwarenessContext(new IntPtr(-4));
            target = new CaptureTarget { FormBorderStyle = FormBorderStyle.None, TopMost = true,
                StartPosition = FormStartPosition.Manual, Location = new Point(x, y), ClientSize = new Size(width, height),
                AutoScaleMode = AutoScaleMode.None, ShowInTaskbar = false, Text = "Dodo Capture QA Target" };
            target.Shown += delegate { target.Refresh(); Ready.Set(); };
            Application.Run(target);
        });
        thread.IsBackground = true;
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        if (!Ready.WaitOne(5000)) throw new Exception("Target window did not open");
        return (IntPtr)target.Invoke(new Func<IntPtr>(delegate { return target.Handle; }));
    }
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override void OnPaint(PaintEventArgs e) {
        if (pattern == 6 && reference != null) {
            e.Graphics.DrawImageUnscaled(reference, 0, 0);
            return;
        }
        if (pattern != 0 && pattern != 3) {
            e.Graphics.Clear(pattern == 5 ? Color.Gray : pattern == 4 ? Color.OrangeRed : Color.White);
            if (pattern == 1 || pattern == 7) {
                using (var font = new Font("Arial", 32, FontStyle.Regular, GraphicsUnit.Pixel)) {
                    e.Graphics.DrawString("Read this page", font, Brushes.Black, 28, 65);
                    e.Graphics.DrawString("Save your work", font, Brushes.Black, 28,
                        pattern == 7 ? ClientSize.Height - 100 : 116);
                }
            }
            return;
        }
        int w = ClientSize.Width / 2, h = ClientSize.Height / 2;
        for (int i = 0; i < 4; i++)
            using (var brush = new SolidBrush(Blocks[(i + (pattern == 3 ? 1 : 0)) % Blocks.Length]))
                e.Graphics.FillRectangle(brush, (i % 2) * w, (i / 2) * h, w, h);
    }
    public static void HideTarget() { target.Invoke(new Action(target.Hide)); }
    public static void ShowTarget() { target.Invoke(new Action(delegate { target.Show(); target.Refresh(); })); }
    public static void CloseTarget() { target.Invoke(new Action(target.Close)); }
    public static void SetPattern(int value) {
        target.Invoke(new Action(delegate { pattern = value; target.Show(); target.Refresh(); }));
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
}
'@

function Get-TestOverlay($point) {
    $window = $element::FromPoint($point)
    while ($window -and $window.Current.ProcessId -eq $app.Id) {
        if ($window.Current.AutomationId -eq 'DesktopCaptureWindow') { return $window }
        $window = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($window)
    }
}
function Verify-PinImage($pin, [int]$offset = 0, [switch]$SaveEvidence, [int]$Width = 160, [int]$Height = 120) {
    $bounds = Wait-For "pinned ${Width}x${Height} image layout" {
        $image = By-Id $pin 'PinnedImage'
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
            if (![DodoTestInput]::PrintWindow([IntPtr]$pin.Current.NativeWindowHandle, $dc, 2)) {
                throw 'Cannot read test pin'
            }
        } finally { $graphics.ReleaseHdc($dc); $graphics.Dispose() }
        $rectangle = [Drawing.Rectangle]::new([int]($region.Left - $frame.Left), [int]($region.Top - $frame.Top),
            [int]$region.Width, [int]$region.Height)
        $cropped = $bitmap.Clone($rectangle, $bitmap.PixelFormat)
        try {
            [CaptureTarget]::Verify($cropped, $offset, $Width, $Height)
            if ($EvidenceDirectory -and $SaveEvidence) {
                $folder = [IO.Directory]::CreateDirectory($EvidenceDirectory)
                $cropped.Save((Join-Path $folder.FullName 'captured-target.png'), [Drawing.Imaging.ImageFormat]::Png)
            }
        } finally { $cropped.Dispose() }
    } finally { $bitmap.Dispose() }
}

function Test-PinControls($pin) {
    if (By-Id $pin 'ResetPinZoomButton') { throw 'Unexpected image zoom control' }
    $image = By-Id $pin 'PinnedImage'
    $original = $image.Current.BoundingRectangle
    $point = [Windows.Point]::new($original.Left + $original.Width / 2, $original.Top + $original.Height / 2)
    Focus-Window $pin
    Check-Point $point 'PinnedImage'
    if (![DodoTestInput]::SetCursorPos($point.X, $point.Y)) { throw 'Cannot move cursor to test image' }
    [DodoTestInput]::mouse_event(0x0800, 0, 0, 120, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 350
    if ($image.Current.BoundingRectangle.Size -ne $original.Size) { throw 'Wheel changed original image size' }
    Verify-PinImage $pin
    Save-Evidence $pin 'pin-original.png'
    Write-Output 'PASS PC03: wheel preserved the original 160x120 image and all pixels'

    (By-Id $pin 'PinOptionsButton').SetFocus()
    $null = Wait-For 'pin options focused before keyboard traversal' { $element::FocusedElement.Current.AutomationId -eq 'PinOptionsButton' }
    Send-Key 13 $pin
    $menuItemCondition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
        [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'PinClickThrough'))
    $null = Wait-For 'Enter opens pin options' {
        $item = $desktop.FindFirst($desc, $menuItemCondition)
        $item -and !$item.Current.IsOffscreen
    }
    [DodoTestInput]::keybd_event(27, 0, 0, [UIntPtr]::Zero)
    [DodoTestInput]::keybd_event(27, 0, 2, [UIntPtr]::Zero)
    $null = Wait-For 'Esc returns focus from menu' { $element::FocusedElement.Current.AutomationId -eq 'PinOptionsButton' }
    Send-Key 9 $pin
    $null = Wait-For 'Tab reaches pin close' { $element::FocusedElement.Current.AutomationId -eq 'ClosePinButton' }
    Write-Output 'PASS PC04: Tab reaches options and close; Enter opens options and Esc dismisses the menu'
}

function Test-PhysicalPinClickThrough {
    $p1 = [Windows.Point]::new($center.X - 80, $center.Y - 60)
    $p2 = [Windows.Point]::new($center.X + 80, $center.Y + 60)
    $null = [DodoTestInput]::SetWindowPos($targetHwnd, [IntPtr](-1), 0, 0, 0, 0, 0x13)
    $null = Wait-For 'controlled click-through target owns both capture endpoints' {
        $element::FromPoint($p1).Current.ProcessId -eq $PID -and $element::FromPoint($p2).Current.ProcessId -eq $PID
    }
    $overlay = Start-RegionPinSelection
    Drag-Between $p1 $p2
    $pin = Wait-For 'click-through test pin' { Window-ById 'PinWindow' }
    Verify-PinImage $pin
    if (![DodoTestInput]::SetWindowPos($targetHwnd, [IntPtr](-2), 0, 0, 0, 0, 0x13)) {
        throw 'Cannot place the controlled target in the ordinary window stack'
    }
    if (![DodoTestInput]::SetWindowPos([IntPtr]$pin.Current.NativeWindowHandle, [IntPtr](-1),
        [int]($center.X - 80), [int]($center.Y - 60), 0, 0, 0x11)) {
        throw 'Cannot position the test pin over the cross-process target'
    }
    $bounds = (By-Id $pin 'PinnedImage').Current.BoundingRectangle
    $point = [Windows.Point]::new([int]($bounds.Left + $bounds.Width / 2),
        [int]($bounds.Top + $bounds.Height / 2))
    if (!$rect.Contains($point)) { throw "Pin image center $point misses controlled target $rect" }
    [CaptureTarget]::SetPattern(2)
    Verify-PinOnDesktop $pin 'image-before-click-through.png'
    $initial = [CaptureTarget]::Clicks
    Click-ResizeBand $point
    if ([CaptureTarget]::Clicks -ne $initial) { throw 'Initial image click should be handled by the pin' }
    Press-Button $pin 'PinOptionsButton'
    $menuItem = Wait-For 'pin click-through menu item' {
        $candidate = $desktop.FindFirst($desc, [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
            [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'PinClickThrough')))
        if ($candidate -and !$candidate.Current.IsOffscreen) { $candidate }
    }
    $menuItem.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    Start-Sleep -Milliseconds 250
    Verify-PinOnDesktop $pin 'image-during-click-through.png'
    Click-ResizeBand $point
    Start-Sleep -Milliseconds 350
    $forwarded = [CaptureTarget]::Clicks - $initial
    Write-Output "RP01 at $point, Capin PID $($app.Id), target PID $PID, target mouse presses during click-through: $forwarded"
    if ($PinClickThroughBaseline -and !(By-Id $pin 'RestorePinClickButton')) {
        Write-Output 'RP01 baseline: no restore button in the pin'
        return
    }
    $restore = Wait-For 'active click-through restore button' {
        $candidate = By-Id $pin 'RestorePinClickButton'
        if ($candidate -and !$candidate.Current.IsOffscreen) { $candidate }
    }
    $restoreBounds = $restore.Current.BoundingRectangle
    $restorePoint = [Windows.Point]::new([int]($restoreBounds.Left + $restoreBounds.Width / 2),
        [int]($restoreBounds.Top + $restoreBounds.Height / 2))
    Check-Point $restorePoint 'RestorePinClickButton'
    Click-ResizeBand $restorePoint
    $null = Wait-For 'actual bottom bar click restored the image' {
        $candidate = By-Id $pin 'RestorePinClickButton'
        !$candidate -or $candidate.Current.IsOffscreen
    }
    Click-ResizeBand $point
    Start-Sleep -Milliseconds 350
    if ([CaptureTarget]::Clicks -ne $initial + $forwarded) { throw 'A target click escaped after restore' }
    if ($forwarded -ne 1 -and !$PinClickThroughBaseline) { throw 'The underlying process did not receive exactly one click' }
    Write-Output 'RP01 bottom bar restored normal image input with a real click'
}

function Test-LargePinToolbar {
    if (Window-ById 'PinWindow') { throw 'Existing pin detected; no test pin was created' }
    $pin = $null
    $sequence = [DodoTestInput]::GetClipboardSequenceNumber()
    try {
        $p1 = [Windows.Point]::new($rect.Left + 15, $rect.Top + 12)
        $p2 = [Windows.Point]::new($rect.Right - 15, $rect.Bottom - 12)
        $overlay = Start-RegionPinSelection
        Drag-Between $p1 $p2
        $pin = Wait-For 'controlled large pin' { Window-ById 'PinWindow' }
        $pinHwnd = [IntPtr]$pin.Current.NativeWindowHandle
        $frame = $pin.Current.BoundingRectangle
        $work = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
        $null = [DodoTestInput]::SetWindowPos($pinHwnd, [IntPtr]::Zero, [int]$frame.Left,
            [int]($work.Bottom - $frame.Height - 1), 0, 0, 0x15)
        $image = By-Id $pin 'PinnedImage'
        $original = $image.Current.BoundingRectangle
        $zoom = By-Id $pin 'ResetPinZoomButton'
        $options = By-Id $pin 'PinOptionsButton'
        $menuCondition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
            [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'PinOpacityDecrease'))
        $feedbackText = -join ([char[]](0x5DF2, 0x6062, 0x590D, 0x539F, 0x59CB, 0x5C3A, 0x5BF8, 0xFF08, 0x31, 0x30, 0x30, 0x25, 0xFF09))
        $feedbackCondition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
            [Windows.Automation.PropertyCondition]::new($element::NameProperty, $feedbackText))
        function Confirm-ZoomFeedback {
            if ($LargePinToolbarBaseline) { return }
            $null = Wait-For 'visible zoom restore confirmation' {
                $feedback = $desktop.FindFirst($desc, $feedbackCondition)
                $feedback -and !$feedback.Current.IsOffscreen
            }
            Write-Output 'Visible zoom restore confirmation appeared'
        }
        function Hit-Control($control, [switch]$Edge, [switch]$Focused) {
            if (!$Focused) {
                Focus-Window $main
                if ([DodoTestInput]::GetForegroundWindow() -eq $pinHwnd) { throw 'Test pin remains focused' }
            }
            $area = $control.Current.BoundingRectangle
            $x = if ($Edge) { $area.Right - 3 } else { $area.Left + $area.Width / 2 }
            $point = [Windows.Point]::new([int]$x, [int]($area.Top + $area.Height / 2))
            $hit = $element::FromPoint($point)
            Write-Host "Toolbar $($control.Current.AutomationId), edge=$Edge, point=$point, actual hit=$($hit.Current.AutomationId)"
            Click-ResizeBand $point
        }
        if ($zoom) {
            Hit-Control $zoom
            Confirm-ZoomFeedback
            Write-Output "Zoom after first 100% click: $($zoom.Current.Name); image $($image.Current.BoundingRectangle)"
        }
        $opacity = 100
        foreach ($edge in $false, $true, $false) {
            Hit-Control $options -Edge:$edge
            $item = Wait-For "visible menu after actual options click, edge=$edge" {
                $candidate = $desktop.FindFirst($desc, $menuCondition)
                if ($candidate -and !$candidate.Current.IsOffscreen) { $candidate }
            }
            if ($item.Current.Name -notmatch "$opacity%") { throw "Expected the menu to report current opacity $opacity%" }
            if ($opacity -eq 80) {
                $area = $image.Current.BoundingRectangle
                Click-ResizeBand ([Windows.Point]::new([int]($area.Left + 50), [int]($area.Top + 50)))
                $null = Wait-For 'menu closes outside its bounds' {
                    $candidate = $desktop.FindFirst($desc, $menuCondition)
                    !$candidate -or $candidate.Current.IsOffscreen
                }
                break
            }
            Hit-Control $item -Focused
            $null = Wait-For 'menu closes after actual item click' {
                $candidate = $desktop.FindFirst($desc, $menuCondition)
                !$candidate -or $candidate.Current.IsOffscreen
            }
            Write-Output "Menu physically selected, edge=$edge"
            $opacity -= 10
        }
        $area = $image.Current.BoundingRectangle
        $null = [DodoTestInput]::SetCursorPos([int]($area.Left + 50), [int]($area.Top + 50))
        [DodoTestInput]::mouse_event(0x0800, 0, 0, 120, [UIntPtr]::Zero)
        if ($zoom) {
            $null = Wait-For 'large pin zooms' { $zoom.Current.Name -notmatch '100%' }
            Hit-Control $zoom -Edge
            Confirm-ZoomFeedback
            $null = Wait-For 'large pin zoom resets' {
                $zoom.Current.Name -match '100%' -and
                $image.Current.BoundingRectangle.Width -eq $original.Width -and
                $image.Current.BoundingRectangle.Height -eq $original.Height
            }
        } else {
            Start-Sleep -Milliseconds 350
            if ($image.Current.BoundingRectangle.Size -ne $original.Size) { throw 'Wheel changed original image size' }
        }
        Test-PinDrag $pin -Handle
        if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $sequence) { throw 'Toolbar test changed clipboard' }
    } finally {
        if ($pin) {
            $close = By-Id $pin 'ClosePinButton'
            if ($close -and !$close.Current.IsOffscreen) {
                Hit-Control $close -Focused
                $null = Wait-For 'closed only the controlled large pin' { !(Window-ById 'PinWindow') }
            }
        }
    }
}

function Test-PinGripFeedback {
    if (Window-ById 'PinWindow') { throw 'Existing pin detected; no test pin was created' }
    $sequence = [DodoTestInput]::GetClipboardSequenceNumber()
    $prompt = -join ([char[]](0x6309,0x4F4F,0x5DE6,0x952E,0x62D6,0x52A8,0x8D34,0x56FE))
    $promptCondition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
        [Windows.Automation.PropertyCondition]::new($element::NameProperty, $prompt))
    foreach ($size in @(@(2080,1140), @(185,125))) {
        [CaptureTarget]::SetPattern(1)
        $pin = $null
        try {
            $p1 = [Windows.Point]::new($rect.Left + 20, $rect.Top + 20)
            $p2 = [Windows.Point]::new($p1.X + $size[0], $p1.Y + $size[1])
            $overlay = Start-RegionPinSelection
            Drag-Between $p1 $p2
            $pin = Wait-For 'controlled grip test pin' { Window-ById 'PinWindow' }
            $image = By-Id $pin 'PinnedImage'
            $frame = $pin.Current.BoundingRectangle
            $work = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
            $null = [DodoTestInput]::SetWindowPos([IntPtr]$pin.Current.NativeWindowHandle, [IntPtr]::Zero,
                [int]$frame.Left, [int]($work.Bottom - $frame.Height - 1), 0, 0, 0x15)
            Start-Sleep -Milliseconds 950
            $photo = $image.Current.BoundingRectangle
            if ($photo.Width -ne $size[0] -or $photo.Height -ne $size[1]) {
                throw "Grip test pinned unexpected image dimensions: $photo"
            }
            $grip = By-Id $pin 'PinDragHandle'
            $area = $grip.Current.BoundingRectangle
            $dpi = [DodoTestInput]::GetDpiForWindow([IntPtr]$pin.Current.NativeWindowHandle)
            $status = By-Id $pin 'PinnedBackgroundRecognitionStatus'
            $bounds = if ($status) { $status.Current.BoundingRectangle } else { [Windows.Rect]::Empty }
            $statusWidth = if (!$bounds.IsEmpty) { [Math]::Round($bounds.Width * 96 / $dpi, 1) } else { 0 }
            $statusText = if ($status) { $status.Current.Name } else { '<hidden>' }
            $label = "$($size[0])x$($size[1])"
            Write-Output "Grip $label screen=$area; OCR adjacent full text=[$statusText], bounds=$bounds, actual width DIP=$statusWidth"
            Save-Evidence $pin "grip-$label.png" ([Windows.Rect]::new($area.Left - 4, $area.Top - 4,
                [Math]::Min($pin.Current.BoundingRectangle.Right - $area.Left, 350), $area.Height + 8))
            $point = [Windows.Point]::new([int]($area.Left + $area.Width / 2),
                [int]($area.Top + $area.Height / 2))
            Focus-Window $main
            if ([DodoTestInput]::GetForegroundWindow() -eq [IntPtr]$pin.Current.NativeWindowHandle) {
                throw 'Grip test pin remains focused before the first click'
            }
            Check-Point $point 'PinDragHandle'
            $position = $pin.Current.BoundingRectangle
            Click-ResizeBand $point
            if ($pin.Current.BoundingRectangle.Location -ne $position.Location) {
                throw 'A stationary grip click unexpectedly moved the pin'
            }
            if (!$PinGripFeedbackBaseline) {
                $null = Wait-For 'visible drag instruction after physical click' {
                    $tip = $desktop.FindFirst($desc, $promptCondition)
                    $tip -and !$tip.Current.IsOffscreen
                }
                Write-Output "Grip $label displayed the physical-click instruction"
            } else {
                $tip = $desktop.FindFirst($desc, $promptCondition)
                Write-Output "Grip $label baseline click prompt visible=$([bool]($tip -and !$tip.Current.IsOffscreen))"
            }
            Test-PinDrag $pin -Handle
        } finally {
            if ($pin) {
                $closeBounds = (By-Id $pin 'ClosePinButton').Current.BoundingRectangle
                Click-ResizeBand ([Windows.Point]::new([int]($closeBounds.Left + $closeBounds.Width / 2),
                    [int]($closeBounds.Top + $closeBounds.Height / 2)))
                $null = Wait-For 'closed the controlled grip test pin' { !(Window-ById 'PinWindow') }
            }
        }
    }
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $sequence) { throw 'Grip feedback test changed clipboard' }
}

function Test-LegacyPinZoomGeometry {
    if (Window-ById 'PinWindow') { throw 'Existing pin detected; no test pin was created' }
    $sequence = [DodoTestInput]::GetClipboardSequenceNumber()
    [CaptureTarget]::SetPattern(1)
    $pin = $null
    try {
        $p1 = [Windows.Point]::new($rect.Left + 20, $rect.Top + 20)
        $p2 = [Windows.Point]::new($p1.X + 1920, $p1.Y + 1350)
        $null = [DodoTestInput]::SetWindowPos($targetHwnd, [IntPtr](-1), 0, 0, 0, 0, 0x13)
        $null = Wait-For 'controlled zoom target owns both capture endpoints' {
            $element::FromPoint($p1).Current.ProcessId -eq $PID -and $element::FromPoint($p2).Current.ProcessId -eq $PID
        }
        $overlay = Start-RegionPinSelection
        Check-Point $p1 'DesktopCaptureWindow'
        Check-Point $p2 'DesktopCaptureWindow'
        Drag-Between $p1 $p2
        $pin = Wait-For 'controlled zoom test pin' { Window-ById 'PinWindow' }
        $image = By-Id $pin 'PinnedImage'
        $zoom = By-Id $pin 'ResetPinZoomButton'
        if (!$zoom) { throw 'The legacy zoom diagnostic requires a package with a zoom control' }
        $view = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($image)
        while ($view -and $view.Current.ControlType -ne [Windows.Automation.ControlType]::Pane) {
            $view = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($view)
        }
        function Record-Zoom([string]$phase) {
            $area = $image.Current.BoundingRectangle
            $panel = if ($view) { $view.Current.BoundingRectangle } else { '<not exposed>' }
            $windowBounds = $pin.Current.BoundingRectangle
            $name = $zoom.Current.Name
            Write-Output "$phase zoom=[$name], image=$area, viewport=$panel, window=$windowBounds"
        }
        function Turn-ZoomWheel([int]$delta) {
            $area = $image.Current.BoundingRectangle
            $viewportBounds = if ($view) { $view.Current.BoundingRectangle } else { $pin.Current.BoundingRectangle }
            $null = [DodoTestInput]::SetCursorPos([int]([Math]::Max($area.Left, $viewportBounds.Left) + 50),
                [int]([Math]::Max($area.Top, $viewportBounds.Top) + 50))
            $bits = [BitConverter]::ToUInt32([BitConverter]::GetBytes($delta), 0)
            [DodoTestInput]::mouse_event(0x0800, 0, 0, $bits, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 350
        }
        function Check-ZoomWord([double]$scale) {
            $area = $image.Current.BoundingRectangle
            $x = [int]($area.Left + 48 * $scale)
            $y = [int]($area.Top + 65 * $scale)
            $null = [DodoTestInput]::SetCursorPos($x, $y)
            Start-Sleep -Milliseconds 150
            Write-Output "Known word point ($x,$y), IBeam=$([DodoTestInput]::IsTextCursor())"
        }
        Focus-Window $pin
        Start-Sleep -Milliseconds 1000
        $original = $image.Current.BoundingRectangle
        Record-Zoom 'Original'
        Save-Evidence $pin 'zoom-original.png'
        Check-ZoomWord 1
        Turn-ZoomWheel 120
        Record-Zoom 'First wheel notch'
        Save-Evidence $pin 'zoom-115.png'
        Check-ZoomWord 1.15
        Turn-ZoomWheel 600
        Record-Zoom 'Over screen'
        Check-ZoomWord ([Math]::Pow(1.15, 6))
        Turn-ZoomWheel -240
        Record-Zoom 'Wheel down'
        Check-ZoomWord ([Math]::Pow(1.15, 4))
        $bounds = $zoom.Current.BoundingRectangle
        Click-ResizeBand ([Windows.Point]::new([int]($bounds.Left + $bounds.Width / 2),
            [int]($bounds.Top + $bounds.Height / 2)))
        $null = Wait-For 'real reset restores original image' {
            $zoom.Current.Name -match '100%' -and $image.Current.BoundingRectangle.Width -eq $original.Width -and
                $image.Current.BoundingRectangle.Height -eq $original.Height
        }
        Record-Zoom 'After real reset'
        Check-ZoomWord 1
    } finally {
        if ($pin) {
            $bounds = (By-Id $pin 'ClosePinButton').Current.BoundingRectangle
            $closePoint = [Windows.Point]::new([int]($bounds.Left + $bounds.Width / 2), [int]($bounds.Top + $bounds.Height / 2))
            if (!$pin.Current.BoundingRectangle.Contains($closePoint)) { throw "Zoomed pin close button is outside its window: $closePoint" }
            Click-ResizeBand $closePoint
            $null = Wait-For 'closed the controlled zoom test pin' { !(Window-ById 'PinWindow') }
        }
    }
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $sequence) { throw 'Zoom geometry test changed clipboard' }
}

function Test-FixedPinSize {
    $sequence = [DodoTestInput]::GetClipboardSequenceNumber()
    [CaptureTarget]::SetPattern(7)
    $p1 = [Windows.Point]::new($rect.Left + 12, $rect.Top + 14)
    foreach ($oversized in $false, $true) {
        $width = if ($oversized) { [int]($rect.Width - 20) } else { 800 }
        $height = if ($oversized) { [int]($rect.Height - 16) } else { 500 }
        $p2 = [Windows.Point]::new($p1.X + $width, $p1.Y + $height)
        $pin = $null
        try {
            $null = [DodoTestInput]::SetWindowPos($targetHwnd, [IntPtr](-1), 0, 0, 0, 0, 0x13)
            $null = Wait-For 'fixed size target owns both capture endpoints' {
                $element::FromPoint($p1).Current.ProcessId -eq $PID -and $element::FromPoint($p2).Current.ProcessId -eq $PID
            }
            $null = Start-RegionPinSelection
            Check-Point $p1 'DesktopCaptureWindow'
            Check-Point $p2 'DesktopCaptureWindow'
            Drag-Between $p1 $p2
            $pin = Wait-For 'original size test pin' { Window-ById 'PinWindow' }
            $image = By-Id $pin 'PinnedImage'
            $view = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($image)
            while ($view -and $view.Current.ControlType -ne [Windows.Automation.ControlType]::Pane) {
                $view = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($view)
            }
            if (!$view) { throw 'Could not find the image viewport' }
            Start-Sleep -Milliseconds 450
            $original = $image.Current.BoundingRectangle
            $window = $pin.Current.BoundingRectangle
            if ($original.IsEmpty -or (By-Id $pin 'ResetPinZoomButton')) {
                throw "Expected original image and no zoom button, got $original"
            }
            Write-Output "Fixed original image=$original, viewport=$($view.Current.BoundingRectangle), window=$window"
            Focus-Window $pin
            function Test-VisibleWord([double]$relativeY) {
                $area = $image.Current.BoundingRectangle
                $start = [Windows.Point]::new([int]($area.Left + 45), [int]($area.Top + $relativeY))
                $end = [Windows.Point]::new([int]($start.X + 72), [int]$start.Y)
                Check-Point $start 'PinnedImage'
                $null = [DodoTestInput]::SetCursorPos($start.X, $start.Y)
                $null = Wait-For "native OCR word hit at $start" { [DodoTestInput]::IsTextCursor() }
                function Get-BluePixelCount {
                    $bitmap = [Drawing.Bitmap]::new(112, 24)
                    try {
                        $graphics = [Drawing.Graphics]::FromImage($bitmap)
                        try { $graphics.CopyFromScreen([int]$start.X - 12, [int]$start.Y - 12, 0, 0, $bitmap.Size) }
                        finally { $graphics.Dispose() }
                        $count = 0
                        for ($i = 0; $i -lt $bitmap.Width; $i++) {
                            for ($j = 0; $j -lt $bitmap.Height; $j++) {
                                $pixel = $bitmap.GetPixel($i, $j)
                                if ($pixel.B -gt $pixel.R + 15) { $count++ }
                            }
                        }
                        $count
                    } finally { $bitmap.Dispose() }
                }
                $idle = Get-BluePixelCount
                [DodoTestInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
                try {
                    $null = [DodoTestInput]::SetCursorPos($end.X, $end.Y)
                    Start-Sleep -Milliseconds 170
                    $highlight = Get-BluePixelCount
                    Write-Output "Native OCR word $start remained selectable, held highlight $idle->$highlight"
                    if ($highlight -le $idle + 25) { throw 'Held mouse drag did not produce word highlight' }
                } finally {
                    try {
                        Send-Key 27 $pin
                        Start-Sleep -Milliseconds 80
                    } finally {
                        [DodoTestInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
                    }
                }
            }
            Test-VisibleWord 68
            $area = $view.Current.BoundingRectangle
            $null = [DodoTestInput]::SetCursorPos([int]($area.Left + $area.Width / 2), [int]($area.Top + $area.Height / 2))
            Start-Sleep -Milliseconds 100
            $down = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]-960), 0)
            [DodoTestInput]::mouse_event(0x0800, 0, 0, $down, [UIntPtr]::Zero)
            if ($oversized) {
                $null = Wait-For 'actual wheel scrolls the oversized source vertically' {
                    $image.Current.BoundingRectangle.Top -lt $original.Top
                }
                Test-VisibleWord ($height - 80)
                $bar = $view.FindAll($desc, [Windows.Automation.PropertyCondition]::new(
                    $element::ControlTypeProperty, [Windows.Automation.ControlType]::ScrollBar)) |
                    Where-Object { $_.Current.BoundingRectangle.Width -gt $_.Current.BoundingRectangle.Height } |
                    Select-Object -First 1
                if (!$bar) { throw 'Oversized source has no accessible horizontal scrollbar' }
                $barArea = $bar.Current.BoundingRectangle
                Click-ResizeBand ([Windows.Point]::new([int]($barArea.Right - $barArea.Height / 2),
                    [int]($barArea.Top + $barArea.Height / 2)))
                $null = Wait-For 'actual scrollbar click moves the oversized source horizontally' {
                    $image.Current.BoundingRectangle.Left -lt $original.Left
                }
                Write-Output "Actual vertical wheel and horizontal scrollbar moved the original image to $($image.Current.BoundingRectangle)"
            } else { Start-Sleep -Milliseconds 350 }
            $current = $image.Current.BoundingRectangle
            if ($current.Size -ne $original.Size -or $pin.Current.BoundingRectangle.Size -ne $window.Size) {
                throw 'Actual wheel changed fixed image or window size'
            }
            if (!$oversized) { Test-PinDrag $pin -Handle }
        } finally {
            if ($pin -and (Window-ById 'PinWindow')) {
                $bounds = (By-Id $pin 'ClosePinButton').Current.BoundingRectangle
                Click-ResizeBand ([Windows.Point]::new([int]($bounds.Left + $bounds.Width / 2),
                    [int]($bounds.Top + $bounds.Height / 2)))
                $null = Wait-For 'closed the fixed size test pin' { !(Window-ById 'PinWindow') }
            }
        }
    }
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $sequence) { throw 'Fixed size test changed clipboard' }
}

function Verify-FrozenBackground($overlay, $point, [Drawing.Color]$background, [switch]$Unshaded) {
    $bounds = $overlay.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$bounds.Width, [int]$bounds.Height)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        $dc = $graphics.GetHdc()
        try {
            if (![DodoTestInput]::PrintWindow([IntPtr]$overlay.Current.NativeWindowHandle, $dc, 2)) {
                throw 'Cannot read frozen overlay'
            }
        } finally { $graphics.ReleaseHdc($dc); $graphics.Dispose() }
        foreach ($dy in -16, 0, 16) {
            foreach ($dx in -16, 0, 16) {
                $pixel = $bitmap.GetPixel([int]($point.X - $bounds.Left + $dx), [int]($point.Y - $bounds.Top + $dy))
                if ($Unshaded) {
                    if ($pixel.R -ne $background.R -or $pixel.G -ne $background.G -or $pixel.B -ne $background.B) {
                        throw "Selection interior changed color at ($dx,$dy): $pixel"
                    }
                } else {
                    # The overlay shades only the exterior with ARGB(130, 16, 30, 26).
                    if ([Math]::Abs($pixel.R - (125 * $background.R + 130 * 16) / 255) -gt 3 -or
                        [Math]::Abs($pixel.G - (125 * $background.G + 130 * 30) / 255) -gt 3 -or
                        [Math]::Abs($pixel.B - (125 * $background.B + 130 * 26) / 255) -gt 3) {
                        throw "Frozen background did not match the shaded target at ($dx,$dy): $pixel"
                    }
                }
            }
        }
    } finally { $bitmap.Dispose() }
}

function Verify-PinOnDesktop($pin, [string] $EvidenceName) {
    $image = Wait-For 'pinned image visible on desktop' { By-Id $pin 'PinnedImage' }
    $region = $image.Current.BoundingRectangle
    $bitmap = [Drawing.Bitmap]::new([int]$region.Width, [int]$region.Height)
    try {
        $graphics = [Drawing.Graphics]::FromImage($bitmap)
        try {
            $graphics.CopyFromScreen([int]$region.Left, [int]$region.Top, 0, 0, $bitmap.Size)
        } finally { $graphics.Dispose() }
        [CaptureTarget]::Verify($bitmap, 0, 160, 120)
        if ($EvidenceDirectory -and $EvidenceName) {
            $folder = [IO.Directory]::CreateDirectory($EvidenceDirectory)
            $bitmap.Save((Join-Path $folder.FullName $EvidenceName), [Drawing.Imaging.ImageFormat]::Png)
        }
    } finally { $bitmap.Dispose() }
}

function Expect-CaptureSize($overlay, [int]$width, [int]$height) {
    # Windows PowerShell 5 reads this BOM-less script using the active ANSI code page.
    $multiply = [char]0x00D7
    $pixels = "$([char]0x50CF)$([char]0x7D20)"
    $status = $overlay.FindAll($desc, [Windows.Automation.Condition]::TrueCondition) |
        Where-Object { $_.Current.Name -match "^\d+ $multiply \d+ $pixels$" } |
        Select-Object -First 1
    $actual = if ($status) { $status.Current.Name } else { '<missing>' }
    if ($actual -ne "$width $multiply $height $pixels") {
        throw "R07 expected ${width}x${height}; received $actual"
    }
}

function Click-ResizeBand($point) {
    if (![DodoTestInput]::SetCursorPos($point.X, $point.Y)) { throw 'Cannot move cursor to resize band' }
    Start-Sleep -Milliseconds 50
    [DodoTestInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    [DodoTestInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
    Start-Sleep -Milliseconds 150
}

function Test-HotkeyTarget([switch]$MoveCursor) {
    [CaptureTarget]::ShowTarget()
    $null = Wait-For 'window hotkey target visible' {
        ($element::FromPoint($center)).Current.ProcessId -eq $PID
    }
    if ($MoveCursor -and ![DodoTestInput]::SetCursorPos($center.X, $center.Y)) {
        throw [ComponentModel.Win32Exception]::new([Runtime.InteropServices.Marshal]::GetLastWin32Error())
    }
    if ($MoveCursor) {
        $cursor = New-Object 'DodoTestInput+Point'
        if (![DodoTestInput]::GetPhysicalCursorPos([ref]$cursor) -or $cursor.X -ne $center.X -or $cursor.Y -ne $center.Y) {
            throw "Physical cursor ($($cursor.X), $($cursor.Y)) did not reach test target $center"
        }
        $hit = [DodoTestInput]::GetAncestor([DodoTestInput]::WindowFromPoint($cursor), 2)
        if ($hit -ne $targetHwnd) { throw "The native window hit did not match the target at $center" }
        Write-Host "CP03: physical cursor and native root hit match the target at $center"
    }
    $clipboardSequence = [DodoTestInput]::GetClipboardSequenceNumber()
    return $clipboardSequence
}

function Test-WindowHotkey {
    $clipboardSequence = Test-HotkeyTarget -MoveCursor
    Send-PinHotkey 0x57
    $hotkeyPin = Wait-For 'immediate pin of window under cursor' { Window-ById 'PinWindow' }
    if (Window-ById 'DesktopCaptureWindow') { throw 'Window hotkey opened an overlay' }
    Verify-PinImage $hotkeyPin -Width 320 -Height 240
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $clipboardSequence) {
        throw 'Window pin hotkey changed the clipboard'
    }
    Write-Output 'PASS PF03: the window hotkey directly pinned the complete 320x240 target without changing the clipboard'
    Press-Button $hotkeyPin 'ClosePinButton'
    $null = Wait-For 'window hotkey pin closed' { !(Window-ById 'PinWindow') }
}

function Test-RegionHotkey {
    $clipboardSequence = Test-HotkeyTarget
    Send-PinHotkey 0x58
    $overlay = Wait-For 'region hotkey overlay before cancellation' { Get-TestOverlay $center }
    Send-Key 27 $overlay
    $null = Wait-For 'region hotkey cancels without pin' {
        !(Window-ById 'DesktopCaptureWindow') -and !(Window-ById 'PinWindow')
    }
    Write-Output 'PASS GL02: the region hotkey starts capture and Esc cancels without a pin'
    Send-PinHotkey 0x58
    $overlay = Wait-For 'region hotkey overlay' { Get-TestOverlay $center }
    Drag-Between $p1 $p2
    if ($RegionPinBehavior -ne 'Release') { Send-Key 13 $overlay }
    $hotkeyPin = Wait-For 'region hotkey pin' { Window-ById 'PinWindow' }
    Verify-PinImage $hotkeyPin
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $clipboardSequence) {
        throw 'Region pin hotkey changed the clipboard'
    }
    Write-Output "PASS PF04: the region hotkey pinned exact pixels without changing the clipboard ($RegionPinBehavior)"
    Test-PinDrag $hotkeyPin
    Test-PinDrag $hotkeyPin -Handle
    Send-Key 27 $hotkeyPin
    $null = Wait-For 'region hotkey pin closed by Esc' { !(Window-ById 'PinWindow') }
}

function Start-RegionPinSelection {
    $launcher = Wait-For 'ready region pin launcher' { Window-ById 'MainWindow' }
    Press-Button $launcher 'CaptureDesktopButton'
    Wait-For 'region pin overlay' { Get-TestOverlay $center }
}

function Test-RegionPinRelease {
    $clipboardSequence = Test-HotkeyTarget
    [CaptureTarget]::SetPattern(5)
    $overlay = Start-RegionPinSelection
    Check-Point $p1 'DesktopCaptureWindow'
    Check-Point $p2 'DesktopCaptureWindow'
    if (![DodoTestInput]::SetCursorPos($p1.X, $p1.Y)) { throw 'Cannot reach test drag start' }
    Start-Sleep -Milliseconds 50
    [DodoTestInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    try {
        Start-Sleep -Milliseconds 60
        $null = [DodoTestInput]::SetCursorPos($center.X, $center.Y)
        Start-Sleep -Milliseconds 75
        if (![DodoTestInput]::SetCursorPos($p2.X, $p2.Y)) { throw 'Cannot reach test drag end' }
        Start-Sleep -Milliseconds 200
        $bitmap = [Drawing.Bitmap]::new(200, 160)
        try {
            $graphics = [Drawing.Graphics]::FromImage($bitmap)
            try { $graphics.CopyFromScreen([int]$p1.X - 20, [int]$p1.Y - 20, 0, 0, $bitmap.Size) }
            finally { $graphics.Dispose() }
            $fill = $bitmap.GetPixel(70, 70)
            $outside = $bitmap.GetPixel(10, 10)
            Write-Output "RP01: neutral gray (128,128,128) rendered as interior $fill and exterior $outside during drag"
            if ($EvidenceDirectory) {
                $null = New-Item -ItemType Directory -Force -Path $EvidenceDirectory
                $bitmap.Save((Join-Path $EvidenceDirectory "region-drag-$RegionPinBehavior.png"))
            }
            if ($RegionPinBehavior -eq 'Release' -and
                ($outside.B -le $outside.G -or $outside.G -le $outside.R -or $outside.R -lt 50 -or
                 $fill.R -lt 80)) {
                throw "Expected a translucent blue exterior and visible interior, got $outside and $fill"
            }
        } finally { $bitmap.Dispose() }
    } finally { [DodoTestInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) }
    if ($RegionPinBehavior -eq 'Baseline') {
        $null = Wait-For 'baseline toolbar awaits explicit confirmation' { By-Id $overlay 'DesktopCaptureConfirmButton' }
        if (Window-ById 'PinWindow') { throw 'Baseline already pinned at mouse release' }
        Send-Key 27 $overlay
        Write-Output 'RP02 baseline: selection remained open at mouse release'
        return
    }
    $grayPin = Wait-For 'first launcher pin immediately after mouse release' { Window-ById 'PinWindow' }
    Press-Button $grayPin 'ClosePinButton'
    $null = Wait-For 'gray pin closes' { !(Window-ById 'PinWindow') }

    [CaptureTarget]::SetPattern(0)
    $overlay = Start-RegionPinSelection
    Click-ResizeBand $center
    if (!(Window-ById 'DesktopCaptureWindow') -or (Window-ById 'PinWindow')) {
        throw 'Zero-area click did not leave capture available without a pin'
    }
    Drag-Between $p1 ([Windows.Point]::new($p2.X, $p1.Y))
    if (!(Window-ById 'DesktopCaptureWindow') -or (Window-ById 'PinWindow')) {
        throw 'Zero-height drag did not leave capture available without a pin'
    }
    Send-Key 27 $overlay
    $null = Wait-For 'Esc cancels without creating a pin' { !(Window-ById 'DesktopCaptureWindow') }
    $overlay = Start-RegionPinSelection
    Drag-Between $p1 $p2
    $pin = Wait-For 'launcher pin after cancel and reentry' { Window-ById 'PinWindow' }
    Verify-PinImage $pin -SaveEvidence
    if ($PinControls) {
        Test-PinDrag $pin
        Test-PinDrag $pin -Handle
        if (By-Id $pin 'PinDragHandle') { Test-PinControls $pin }
    }
    [CaptureTarget]::SetPattern(3)
    $oldHwnd = $pin.Current.NativeWindowHandle
    if (![DodoTestInput]::SetWindowPos([IntPtr]$oldHwnd, [IntPtr](-1),
        [int]($center.X - 60), [int]($center.Y - 55), 0, 0, 0x11)) {
        throw 'Cannot position old pin over new target'
    }
    Check-Point $center 'PinWindow'
    $overlay = Start-RegionPinSelection
    Drag-Between $p1 $p2
    $pinCondition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
        [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'PinWindow'))
    $newPin = Wait-For 'second launcher pin after mouse release' {
        $desktop.FindAll($children, $pinCondition) |
            Where-Object { $_.Current.NativeWindowHandle -ne $oldHwnd } |
            Select-Object -First 1
    }
    Verify-PinImage $pin
    Verify-PinImage $newPin 1
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $clipboardSequence) {
        throw 'Launcher region pinning changed the clipboard'
    }
    Write-Output 'PASS RP02-RP03: mouse release pins exact pixels on repeated launcher use; click, Esc, overlap and clipboard verified'
}

function Test-IconFolderSelection {
    $sequence = [DodoTestInput]::GetClipboardSequenceNumber()
    foreach ($row in @(@('ko',354), @('pl',405), @('zh-Hant',660))) {
        $name = $row[0]
        $y = [int]$row[1]
        [CaptureTarget]::SetReference((Resolve-Path $IconFolderScreenshot).Path)
        $null = [DodoTestInput]::SetWindowPos($targetHwnd, [IntPtr](-1), 0, 0, 0, 0, 0x0013)
        Start-Sleep -Milliseconds 300
        $targetHit = $element::FromPoint([Windows.Point]::new($rect.Left + 33, $rect.Top + $y))
        if ($targetHit.Current.ProcessId -ne $PID) { throw 'Reference crop is obscured before capture' }
        $overlay = Start-RegionPinSelection
        $p1 = [Windows.Point]::new($rect.Left + 14, $rect.Top + $y - 13)
        $p2 = [Windows.Point]::new($rect.Left + 156, $rect.Top + $y + 13)
        Check-Point $p1 'DesktopCaptureWindow'
        Check-Point $p2 'DesktopCaptureWindow'
        Drag-Between $p1 $p2
        $pin = Wait-For 'icon and name pinned together' { Window-ById 'PinWindow' }
        $image = (By-Id $pin 'PinnedImage').Current.BoundingRectangle
        if ($image.Width -ne 142 -or $image.Height -ne 26) { throw "Unexpected crop $image" }
        Start-Sleep -Milliseconds 850
        function Count-BlueInName {
            $bitmap = [Drawing.Bitmap]::new(96, 22)
            try {
                $graphics = [Drawing.Graphics]::FromImage($bitmap)
                try { $graphics.CopyFromScreen([Drawing.Point]::new($image.Left + 40, $image.Top + 2), [Drawing.Point]::Empty, $bitmap.Size) }
                finally { $graphics.Dispose() }
                $count = 0
                for ($iy = 0; $iy -lt $bitmap.Height; $iy++) {
                    for ($ix = 0; $ix -lt $bitmap.Width; $ix++) {
                        $c = $bitmap.GetPixel($ix, $iy)
                        if ($c.B -gt $c.R + 15) { $count++ }
                    }
                }
                return $count
            } finally { $bitmap.Dispose() }
        }
        Save-Evidence $pin "folder-${name}-before.png" $image
        $before = Count-BlueInName
        $aim = [Windows.Point]::new($image.Left + 47, $image.Top + 13)
        Check-Point $aim 'PinnedImage'
        $null = [DodoTestInput]::SetCursorPos($aim.X, $aim.Y)
        Start-Sleep -Milliseconds 100
        $cursor = [DodoTestInput]::IsTextCursor()
        $iconStart = [Windows.Point]::new($image.Left + 11, $image.Top + 13)
        $iconEnd = [Windows.Point]::new($image.Left + 30, $image.Top + 13)
        Check-Point $iconStart 'PinnedImage'
        Drag-Between $iconStart $iconEnd
        $onlyIcon = Count-BlueInName
        $end = [Windows.Point]::new($image.Right - 3, $image.Top + 13)
        Drag-Between $iconStart $end
        $fromIcon = Count-BlueInName
        Drag-Between $aim $end
        $inside = Count-BlueInName
        Save-Evidence $pin "folder-${name}-selected.png" $image
        Write-Output "FN02 $name actual launcher 142x26: IBeam=$cursor, idle=$before, icon-only=$onlyIcon, icon-to-name=$fromIcon, inside=$inside."
        if (!$IconFolderBaseline -and (!$cursor -or $fromIcon -le $before + 15 -or $inside -le $before + 15 -or $onlyIcon -gt $before + 15)) {
            throw "Icon crop selection failed for $name"
        }
        Press-Button $pin 'ClosePinButton'
        $null = Wait-For 'short name pin closed' { !(Window-ById 'PinWindow') }
    }
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $sequence) { throw 'Dragging wrote to clipboard' }
}

function Test-FirstPinSelection {
    [CaptureTarget]::SetPattern(1)
    $overlay = Start-RegionPinSelection
    $first = [Windows.Point]::new($rect.Left + 12, $rect.Top + 42)
    $last = [Windows.Point]::new($rect.Right - 12, $rect.Bottom - 25)
    Check-Point $first 'DesktopCaptureWindow'
    Check-Point $last 'DesktopCaptureWindow'
    Drag-Between $first $last -NoSettle
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $pin = Wait-For 'new text pin' { Window-ById 'PinWindow' }
    $shown = $clock.ElapsedMilliseconds
    $hwnd = [IntPtr]$pin.Current.NativeWindowHandle
    $image = (By-Id $pin 'PinnedImage').Current.BoundingRectangle
    $start = [Windows.Point]::new($image.Left + 32, $image.Top + 41)
    $end = [Windows.Point]::new($image.Left + 167, $image.Top + 41)
    $foreground = [DodoTestInput]::GetForegroundWindow() -eq $hwnd
    Check-Point $start 'PinnedImage'
    $null = [DodoTestInput]::SetCursorPos($start.X, $start.Y)
    $pressed = $clock.ElapsedMilliseconds
    $textCursor = [DodoTestInput]::IsTextCursor()
    $sequence = [DodoTestInput]::GetClipboardSequenceNumber()
    [DodoTestInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
    try {
        foreach ($step in 1..5) {
            $null = [DodoTestInput]::SetCursorPos(($start.X + ($end.X - $start.X) * $step / 5), $start.Y)
            Start-Sleep -Milliseconds 18
        }
    } finally { [DodoTestInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero) }
    $released = $clock.ElapsedMilliseconds
    Start-Sleep -Milliseconds 80
    function Count-SelectionPixels($area) {
        $bmp = [Drawing.Bitmap]::new(184, 24)
        try {
            $graphics = [Drawing.Graphics]::FromImage($bmp)
            try { $graphics.CopyFromScreen([Drawing.Point]::new($area.Left + 19, $area.Top + 29), [Drawing.Point]::Empty, $bmp.Size) }
            finally { $graphics.Dispose() }
            $count = 0
            for ($y = 0; $y -lt $bmp.Height; $y++) {
                for ($x = 0; $x -lt $bmp.Width; $x++) {
                    $color = $bmp.GetPixel($x,$y)
                    if ($color.B -gt $color.R + 15) { $count++ }
                }
            }
            return $count
        } finally { $bmp.Dispose() }
    }
    $firstPixels = Count-SelectionPixels $image
    Write-Output "FT01 first mouse drag: shown=${shown}ms, down=${pressed}ms, up=${released}ms after capture release; foreground before down=$foreground; text cursor before down=$textCursor; highlighted pixels=$firstPixels."
    $blank = [Windows.Point]::new($image.Left + 12, $image.Top + 12)
    Check-Point $blank 'PinnedImage'
    Drag-Between $blank $blank
    $idlePixels = Count-SelectionPixels $image
    Write-Output "FT01 unselected comparison: highlighted-color pixels=$idlePixels."
    Check-Point $start 'PinnedImage'
    Drag-Between $start $end
    $secondPixels = Count-SelectionPixels $image
    Write-Output "FT01 helpful comparison after OCR: highlighted pixels=$secondPixels."
    if ($secondPixels -le $idlePixels + 25) { throw 'Later mouse drag did not establish a visible OCR selection' }
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $sequence) { throw 'Dragging wrote to the system clipboard' }
}

function Test-ReadmeClipboard {
    . (Join-Path $PSScriptRoot 'OcrClipboard.ps1')
    $clipboard = $null
    $notepad = $null
    try {
        $clipboard = [OcrTestClipboard]::new($targetHwnd, $app.Id)
        if (Get-Process Notepad -ErrorAction SilentlyContinue) {
            Write-Warning 'Existing Notepad session remains untouched; only check the system clipboard'
        } else {
            Start-Process notepad.exe -WindowStyle Normal
            $notepad = Wait-For 'dedicated Notepad text window' {
                Get-Process Notepad -ErrorAction SilentlyContinue | Where-Object MainWindowHandle | Select-Object -First 1
            }
            $notepadWindow = $element::FromHandle($notepad.MainWindowHandle)
        }
        function Verify-NotepadPaste([string]$Expected) {
            if (!$notepad) { return }
            $notepadField = Wait-For 'Notepad editor' {
                $doc = $notepadWindow.FindFirst($desc, [Windows.Automation.PropertyCondition]::new(
                    $element::ControlTypeProperty, [Windows.Automation.ControlType]::Document))
                if ($doc -and !$doc.Current.IsOffscreen) { $doc }
            }
            Focus-Window $notepadWindow
            $notepadField.SetFocus()
            foreach ($key in 0x41, 0x56) {
                [DodoTestInput]::keybd_event(0x11, 0, 0, [UIntPtr]::Zero)
                [DodoTestInput]::keybd_event($key, 0, 0, [UIntPtr]::Zero)
                [DodoTestInput]::keybd_event($key, 0, 2, [UIntPtr]::Zero)
                [DodoTestInput]::keybd_event(0x11, 0, 2, [UIntPtr]::Zero)
                Start-Sleep -Milliseconds 100
            }
            $null = Wait-For 'pasted text in Notepad' {
                $notepadField.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern).
                    DocumentRange.GetText(-1).TrimEnd("`r", "`n") -ceq $Expected
            }
            Write-Output "RP03 Notepad pasted the exact fixture text: $Expected"
        }
        [CaptureTarget]::SetPattern(1)
        $first = [Windows.Point]::new($rect.Left + 12, $rect.Top + 42)
        $last = [Windows.Point]::new($rect.Right - 12, $rect.Bottom - 25)
        $clipboard.SetMarker('capin-test-text')
        $null = Start-RegionPinSelection
        Drag-Between $first $last
        $pin = Wait-For 'readme OCR selection pin' { Window-ById 'PinWindow' }
        $image = (By-Id $pin 'PinnedImage').Current.BoundingRectangle
        $word = [Windows.Point]::new($image.Left + 52, $image.Top + 40)
        $end = [Windows.Point]::new($image.Left + 208, $image.Top + 40)
        Check-Point $word 'PinnedImage'
        $null = [DodoTestInput]::SetCursorPos($word.X, $word.Y)
        $null = Wait-For 'OCR text cursor on Read' { [DodoTestInput]::IsTextCursor() }
        Drag-Between $word $end
        $null = Wait-For 'automatic text on mouse release' { [Windows.Forms.Clipboard]::GetText() -ceq 'Read this page' }
        Verify-NotepadPaste 'Read this page'
        Write-Output 'RP03 released mouse selection copied Read this page'
        $clipboard.SetMarker('capin-test-double-click')
        Focus-Window $pin
        $null = [DodoTestInput]::SetCursorPos($word.X, $word.Y)
        foreach ($click in 1..2) {
            [DodoTestInput]::mouse_event(2, 0, 0, 0, [UIntPtr]::Zero)
            [DodoTestInput]::mouse_event(4, 0, 0, 0, [UIntPtr]::Zero)
            Start-Sleep -Milliseconds 55
        }
        $null = Wait-For 'automatic double-click word copy' { [Windows.Forms.Clipboard]::GetText() -ceq 'Read' }
        Verify-NotepadPaste 'Read'
        Write-Output 'RP03 double click copied Read'
        Press-Button $pin 'ClosePinButton'
        $null = Wait-For 'selection pin closed' { !(Window-ById 'PinWindow') }
        $clipboard.SetMarker('capin-test-recognition')
        Press-Button $main 'CaptureText'
        $overlay = Wait-For 'recognition selection' { Get-TestOverlay $center }
        Drag-Between $first $last
        Press-Button $overlay 'DesktopCaptureConfirmButton'
        $pin = Wait-For 'launcher recognition pin' { Window-ById 'PinWindow' }
        $source = Wait-For 'recognized source below image' {
            $field = By-Id $pin 'PinnedRecognitionText'
            if ($field -and !$field.Current.IsOffscreen) { $field }
        }
        $expected = "Read this page`nSave your work"
        $null = Wait-For 'recognized original automatically copied' {
            ([Windows.Forms.Clipboard]::GetText() -replace "`r`n", "`n") -ceq $expected
        }
        if ($source.Current.BoundingRectangle.Top -lt (By-Id $pin 'PinnedImage').Current.BoundingRectangle.Bottom) {
            throw 'Original text overlaps the pin image'
        }
        Write-Output 'RP04 launcher recognition kept the source below its image and copied both lines'
    } finally {
        if ($notepad -and !$notepad.HasExited) { Stop-Process -Id $notepad.Id }
        if ($clipboard) { $clipboard.Dispose() }
    }
}

function Test-TranslationEntries {
    foreach ($entry in 'launcher', 'hotkey') {
        if ($entry -eq 'launcher') { Press-Button $main 'OpenWorkbenchButton' }
        else { Send-PinHotkey 0x54 }
        $overlay = Wait-For "translation capture via $entry" { Get-TestOverlay $center }
        Drag-Between ([Windows.Point]::new($center.X - 80, $center.Y - 60)) (
            [Windows.Point]::new($center.X + 80, $center.Y + 60))
        $button = By-Id $overlay 'DesktopCaptureConfirmButton'
        if (!$button -or $button.Current.Name -ne "$([char]0x7FFB)$([char]0x8BD1)") {
            throw "Expected translation confirmation after selecting via $entry"
        }
        Send-Key 27 $overlay
        $null = Wait-For "cancel translation via $entry" {
            !(Window-ById 'DesktopCaptureWindow') -and !(Window-ById 'PinWindow')
        }
        Write-Output "RP04 translation via $entry reached selection and cancelled cleanly"
    }
}

function Test-FullHeightGrip {
    [CaptureTarget]::SetPattern(0)
    $overlay = Start-RegionPinSelection
    $first = [Windows.Point]::new($center.X - 12, $rect.Top + 2)
    $last = [Windows.Point]::new($center.X + 12, $rect.Bottom - 2)
    Check-Point $first 'DesktopCaptureWindow'
    Check-Point $last 'DesktopCaptureWindow'
    Drag-Between $first $last
    $pin = Wait-For 'full-height target pin' { Window-ById 'PinWindow' }
    $work = [Windows.Forms.Screen]::FromHandle([IntPtr]$pin.Current.NativeWindowHandle).WorkingArea
    Focus-Window $pin
    $grip = By-Id $pin 'PinDragHandle'
    foreach ($axis in 'horizontal', 'vertical') {
        $before = $pin.Current.BoundingRectangle
        $bounds = $grip.Current.BoundingRectangle
        $point = [Windows.Point]::new([Math]::Round($bounds.Left + $bounds.Width / 2), [Math]::Round($bounds.Top + $bounds.Height / 2))
        Check-Point $point 'PinDragHandle'
        $end = if ($axis -eq 'horizontal') { [Windows.Point]::new($point.X + 48, $point.Y) }
               else { [Windows.Point]::new($point.X, $point.Y - 48) }
        Drag-Between $point $end
        $after = $pin.Current.BoundingRectangle
        Write-Output "MH02 full height $axis input 48px: pin height $($before.Height)/$($work.Height); dx=$($after.Left - $before.Left), dy=$($after.Top - $before.Top)"
        if ($axis -eq 'horizontal' -and [Math]::Abs($after.Left - $before.Left - 48) -gt 3) { throw 'Full-height pin did not move horizontally' }
        if ($axis -eq 'vertical' -and [Math]::Abs($after.Top - $before.Top) -gt 2) { throw 'Full-height pin escaped vertical work area' }
    }
}

function Test-SmallPinGrip {
    $failures = 0
    $sequence = [DodoTestInput]::GetClipboardSequenceNumber()
    foreach ($size in @(@(24, 18), @(700, 24), @(24, 600))) {
        $width = $size[0]
        $height = $size[1]
        [CaptureTarget]::SetPattern(0)
        $overlay = Start-RegionPinSelection
        $first = [Windows.Point]::new($center.X - $width / 2, $center.Y - $height / 2)
        $last = [Windows.Point]::new($center.X + $width / 2, $center.Y + $height / 2)
        Check-Point $first 'DesktopCaptureWindow'
        Check-Point $last 'DesktopCaptureWindow'
        Drag-Between $first $last
        $pin = Wait-For "pinned $width x $height target" { Window-ById 'PinWindow' }
        $pinHwnd = [IntPtr]$pin.Current.NativeWindowHandle
        $work = [Windows.Forms.Screen]::FromHandle($pinHwnd).WorkingArea
        Write-Output "MH01 fixture ${width}x${height}, work area $work"
        Verify-PinImage $pin -Width $width -Height $height
        $grip = By-Id $pin 'PinDragHandle'
        foreach ($where in 'first-unfocused', 'after-launcher-focus', 'center', 'left-of-dots', 'right-of-dots', 'left-edge-inward', 'right-edge-inward') {
            if ($where -eq 'after-launcher-focus') {
                $launcher = Wait-For 'launcher restored under pin' { Window-ById 'MainWindow' }
                Focus-Window $launcher
            } elseif ($where -ne 'first-unfocused') {
                Focus-Window $pin
            }
            $pinIsForeground = [DodoTestInput]::GetForegroundWindow() -eq $pinHwnd
            if ($where -like '*-edge-inward') {
                $frame = $pin.Current.BoundingRectangle
                $left = if ($where -eq 'left-edge-inward') { $work.Left } else { $work.Right - $frame.Width }
                if (![DodoTestInput]::SetWindowPos($pinHwnd, [IntPtr]::Zero, [int]$left, [int]$frame.Top, 0, 0, 0x15)) {
                    throw 'Could not position the test pin at the working-area edge'
                }
                Start-Sleep -Milliseconds 100
            }
            $bounds = $grip.Current.BoundingRectangle
            $fraction = switch ($where) {
                'left-of-dots' { 0.15 }
                'right-of-dots' { 0.85 }
                default { 0.5 }
            }
            $point = [Windows.Point]::new([Math]::Round($bounds.Left + $bounds.Width * $fraction),
                [Math]::Round($bounds.Top + $bounds.Height / 2))
            Check-Point $point 'PinDragHandle'
            if (![DodoTestInput]::SetCursorPos($point.X, $point.Y)) { throw 'Cannot position the test pointer' }
            Start-Sleep -Milliseconds 80
            $moveCursor = [DodoTestInput]::IsMoveCursor()
            $before = $pin.Current.BoundingRectangle
            $delta = if ($where -eq 'right-edge-inward' -or $before.Right + 64 -gt $work.Right) { -48 } else { 48 }
            Drag-Between $point ([Windows.Point]::new($point.X + $delta, $point.Y))
            $after = $pin.Current.BoundingRectangle
            $moved = $after.Left - $before.Left
            Write-Output "MH01 $where, foreground-before=$pinIsForeground, cursor=$moveCursor, dx=$moved/$delta, dy=$($after.Top - $before.Top)"
            if (!$moveCursor -or [Math]::Abs($moved - $delta) -gt 3 -or $after.Top -ne $before.Top) { $failures++ }
        }
        Verify-PinImage $pin -Width $width -Height $height
        Press-Button $pin 'ClosePinButton'
        $null = Wait-For 'grip test pin closed' { !(Window-ById 'PinWindow') }
    }
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $sequence) { throw 'Grip test changed the clipboard' }
    Write-Output "MH01 verified 21 actual drags with $failures discrepancies"
    if ($failures -and !$GripBaseline) { throw 'The widened grip did not move the pin as expected' }
}

$mainBounds = $main.Current.BoundingRectangle
$desktopWork = [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$targetTop = if ($LargePinToolbar -or $PinGripFeedback) { $desktopWork.Top + 30 } elseif ($IconFolderScreenshot) { $desktopWork.Top + 200 } elseif ($FullHeightGrip) { $desktopWork.Top } elseif ($ToolbarKeyboard) { 0 } else { $mainBounds.Top + 140 }
$targetWidth = if ($PinGripFeedback) { 2120 } elseif ($LargePinToolbar) { 1600 } elseif ($IconFolderScreenshot) { 1399 } elseif ($SmallPinGrip) { 840 } elseif ($ToolbarKeyboard -and $EvidenceDirectory) { 640 } else { 320 }
$targetHeight = if ($PinGripFeedback) { 1180 } elseif ($LargePinToolbar) { $desktopWork.Height - 125 } elseif ($IconFolderScreenshot) { 681 } elseif ($FullHeightGrip) { $desktopWork.Height } elseif ($SmallPinGrip) { 680 } elseif ($ToolbarKeyboard -and $EvidenceDirectory) { 360 } else { 240 }
$targetLeft = if ($LargePinToolbar -or $PinGripFeedback) { $desktopWork.Left + 40 } elseif ($IconFolderScreenshot) { $desktopWork.Left + 200 } else { $mainBounds.Left + 40 - ($targetWidth - 320) / 2 }
if ($LegacyPinZoomGeometry) {
    $targetTop = $desktopWork.Top + 30
    $targetLeft = $desktopWork.Left + 40
    $targetWidth = 1980
    $targetHeight = 1420
}
if ($FixedPinSize) {
    $targetTop = $desktopWork.Top
    $targetLeft = $desktopWork.Left
    $targetWidth = $desktopWork.Width
    $targetHeight = $desktopWork.Height
}
$targetHwnd = [CaptureTarget]::Open($targetLeft, $targetTop, $targetWidth, $targetHeight)
try {
    $target = $element::FromHandle($targetHwnd)
    $rect = $target.Current.BoundingRectangle
    $center = [Windows.Point]::new([int]($rect.Left + $rect.Width / 2), [int]($rect.Top + $rect.Height / 2))
    if ($LargePinToolbar) { Test-LargePinToolbar; return }
    if ($PinGripFeedback) { Test-PinGripFeedback; return }
    if ($LegacyPinZoomGeometry) { Test-LegacyPinZoomGeometry; return }
    if ($FixedPinSize) { Test-FixedPinSize; return }
    if ($PinClickThrough -or $PinClickThroughBaseline) { Test-PhysicalPinClickThrough; return }
    if ($ReadmeClipboard) { Test-ReadmeClipboard; return }
    if ($TranslationEntries) { Test-TranslationEntries; return }
    if ($IconFolderScreenshot) { Test-IconFolderSelection; return }
    if ($FirstPinSelection) { Test-FirstPinSelection; return }
    if ($FullHeightGrip) { Test-FullHeightGrip; return }
    if ($SmallPinGrip) { Test-SmallPinGrip; return }
    if ($Ocr) {
        . (Join-Path $PSScriptRoot 'OcrSmoke.ps1')
        return
    }
    if ($OcrToolbar -or $ToolbarKeyboard) {
        [CaptureTarget]::SetPattern(1)
        $textStart = [Windows.Point]::new($rect.Left + 12, $rect.Top + 42)
        $textEnd = [Windows.Point]::new($rect.Right - 12, $rect.Top + 186)
        $null = Wait-For 'real OCR toolbar target visible' {
            ($element::FromPoint($textStart)).Current.ProcessId -eq $PID -and
                ($element::FromPoint($textEnd)).Current.ProcessId -eq $PID
        }
        $clipboardSequence = [DodoTestInput]::GetClipboardSequenceNumber()
        $ocrEntry = if ($RegionPinBehavior -eq 'Release') { 'CaptureText' } else { 'CaptureDesktopButton' }
        Press-Button $main $ocrEntry
        $null = Wait-For 'real OCR toolbar overlay' { Window-ById 'DesktopCaptureWindow' }
        [CaptureTarget]::HideTarget()
        $overlay = Wait-For 'frozen target for toolbar OCR' { Get-TestOverlay $center }
        if ($ToolbarKeyboard) {
            $hint = By-Id $overlay 'DesktopCaptureHint'
            if ($hint -and !$hint.Current.IsOffscreen -and $hint.Current.Name -match 'Esc') {
                if (By-Id $overlay 'DesktopCaptureToolbar') { throw 'Toolbar appeared before selection' }
                $hintBounds = $hint.Current.BoundingRectangle
                $hintCenter = [Windows.Point]::new($hintBounds.Left + $hintBounds.Width / 2, $hintBounds.Top + $hintBounds.Height / 2)
                $hintEnd = [Windows.Point]::new($hintCenter.X + 12, $hintCenter.Y + 12)
                if (!$rect.Contains($hintCenter) -or !$rect.Contains($hintEnd)) {
                    throw 'The controlled target does not cover the pre-selection hint'
                }
                Drag-Between $hintCenter $hintEnd
                $null = Wait-For 'can start selecting under the pre-selection hint' {
                    $confirm = By-Id $overlay 'DesktopCaptureConfirmButton'
                    $confirm -and $confirm.Current.IsEnabled -and !$confirm.Current.IsOffscreen
                }
                Write-Output 'BI05: initial hint is visible and does not intercept hit testing'
            }
        }
        Check-Point $textStart 'DesktopCaptureWindow'
        Check-Point $textEnd 'DesktopCaptureWindow'
        Drag-Between $textStart $textEnd
        if (!$ToolbarKeyboard) {
            $null = Wait-For 'OCR capture still awaits explicit confirmation' {
                $confirm = By-Id $overlay 'DesktopCaptureConfirmButton'
                $confirm -and !$confirm.Current.IsOffscreen
            }
        }
        if ($ToolbarKeyboard) {
            $remainingHint = By-Id $overlay 'DesktopCaptureHint'
            if ($remainingHint -and !$remainingHint.Current.IsOffscreen) { throw 'Pre-selection hint remained visible after selection' }
            $size = "$([int]($textEnd.X - $textStart.X)) $([char]0x00d7) $([int]($textEnd.Y - $textStart.Y))"
            $null = Wait-For 'selection dimensions are visible' {
                $overlay.FindAll($desc, [Windows.Automation.Condition]::TrueCondition) |
                    Where-Object { !$_.Current.IsOffscreen -and $_.Current.Name.StartsWith($size) } |
                    Select-Object -First 1
            }
            $pinCommand = Wait-For 'pin button on selection toolbar' { By-Id $overlay 'DesktopCaptureConfirmButton' }
            $toolbarLeft = $pinCommand.Current.BoundingRectangle.Left
            Send-Key 39 $overlay
            $null = Wait-For 'Right arrow moves selection by one pixel' {
                $pinCommand.Current.BoundingRectangle.Left -eq $toolbarLeft + 1
            }
            Send-Key 37 $overlay
            $null = Wait-For 'Left arrow restores selection position' {
                $pinCommand.Current.BoundingRectangle.Left -eq $toolbarLeft
            }
            $commandIds = @('DesktopCaptureConfirmButton', 'DesktopEditorCopyButton', 'DesktopCaptureRecognizeButton',
                            'DesktopEditorToolsButton', 'DesktopEditorSaveButton')
            foreach ($id in $commandIds) {
                Send-Key 9 $overlay
                $null = Wait-For "Tab focus on $id" {
                    $focused = $element::FocusedElement
                    $focused.Current.ProcessId -eq $app.Id -and $focused.Current.AutomationId -eq $id
                }
            }
            Focus-Window $overlay
            [DodoTestInput]::keybd_event(0x10, 0, 0, [UIntPtr]::Zero)
            try {
                foreach ($id in 'DesktopEditorToolsButton', 'DesktopCaptureRecognizeButton') {
                    Send-Key 9 $overlay
                    $null = Wait-For "Shift+Tab focus on $id" {
                        $focused = $element::FocusedElement
                        $focused.Current.ProcessId -eq $app.Id -and $focused.Current.AutomationId -eq $id
                    }
                }
            } finally { [DodoTestInput]::keybd_event(0x10, 0, 2, [UIntPtr]::Zero) }
            if ($EvidenceDirectory) {
                $crop = [Windows.Rect]::Empty
                foreach ($id in $commandIds) { $crop.Union((By-Id $overlay $id).Current.BoundingRectangle) }
                $crop.Inflate(6, 5)
                if ($rect.Contains($crop)) { Save-Evidence $overlay 'toolbar-keyboard-focus.png' $crop }
                else { Write-Warning 'Toolbar crop extends beyond the controlled target and was skipped' }
            }
            Send-Key 13 $overlay
        } else {
            Press-Button $overlay 'DesktopCaptureRecognizeButton'
        }
        $source = Wait-For 'pin contains both OCR lines' {
            $pin = Window-ById 'PinWindow'
            if (!$pin) { return }
            $field = By-Id $pin 'PinnedRecognitionText'
            if (!$field -or $field.Current.IsOffscreen) { return }
            $value = $field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
            if (($value -replace "\r\n", "`n") -ceq "Read this page`nSave your work") { $field }
        }
        if ($source.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.IsReadOnly) {
            throw 'Pinned OCR source is read only'
        }
        Write-Output 'PASS GL05 desktop toolbar: local OCR kept the picture pinned and showed both lines for editing'
        if ($ToolbarKeyboard) { Write-Output 'PASS BI02: arrows moved the selection, Tab visited all five commands and Enter on Recognize opened the text on the pin' }
        return
    }
    $p1 = [Windows.Point]::new($center.X - 80, $center.Y - 60)
    $p2 = [Windows.Point]::new($center.X + 80, $center.Y + 60)
    if ($PinHotkey) {
        if ($Capin) {
            $expected = if ($PinHotkey -eq 'Window') { 'Ctrl+Shift+W' } else { 'Ctrl+Shift+X' }
            $activeLabel = $main.FindAll($desc, [Windows.Automation.Condition]::TrueCondition) |
                Where-Object { !$_.Current.IsOffscreen -and $_.Current.Name.Contains($expected) } |
                Select-Object -First 1
            if (!$activeLabel) {
                Write-Warning "CP03: $expected is not shown as active; no key input was sent"
                return
            }
        }
        if ($PinHotkey -eq 'Window') { Test-WindowHotkey } else { Test-RegionHotkey }
        return
    }
    if ($RegionPinBehavior -ne 'LegacyEditor') {
        Test-RegionPinRelease
        return
    }
    $null = Wait-For 'test pattern visible' {
        ($element::FromPoint($p1)).Current.ProcessId -eq $PID -and ($element::FromPoint($p2)).Current.ProcessId -eq $PID
    }
    $clipboardSequence = [DodoTestInput]::GetClipboardSequenceNumber()
    Press-Button $main 'CaptureDesktopButton'
    $null = Wait-For 'desktop overlay' { Window-ById 'DesktopCaptureWindow' }
    [CaptureTarget]::HideTarget()
    $overlay = Wait-For 'frozen image overlay over target' { Get-TestOverlay $center }
    Check-Point $p1 'DesktopCaptureWindow'
    Check-Point $p2 'DesktopCaptureWindow'
    Drag-Between $p1 $p2
    foreach ($id in 'DesktopCaptureConfirmButton', 'DesktopEditorCopyButton', 'DesktopCaptureRecognizeButton',
                    'DesktopEditorToolsButton', 'DesktopEditorSaveButton') {
        $null = Wait-For "available capture action $id" {
            $button = By-Id $overlay $id
            $button -and $button.Current.IsEnabled -and !$button.Current.IsOffscreen -and $button.Current.Name
        }
    }
    Verify-FrozenBackground $overlay ([Windows.Point]::new($p1.X + 30, $p1.Y + 27)) ([Drawing.Color]::CornflowerBlue) -Unshaded
    Verify-FrozenBackground $overlay ([Windows.Point]::new($p1.X - 30, $p1.Y - 27)) ([Drawing.Color]::CornflowerBlue)
    Write-Output 'PASS GL02: selection retains original color, exterior is shaded, and all five named actions are available'
    if ($Design) {
        $null = Wait-For 'capture action is available' { (By-Id $overlay 'DesktopCaptureConfirmButton').Current.IsEnabled }
        $toolbar = By-Id $overlay 'DesktopCaptureToolbar'
        if ($toolbar) {
            $toolbarBounds = $toolbar.Current.BoundingRectangle
        } else {
            $toolbarBounds = [Windows.Rect]::Empty
            foreach ($id in 'DesktopEditorSelectionButton', 'DesktopEditorMosaicButton', 'DesktopEditorRedoButton',
                            'DesktopEditorCopyButton', 'DesktopCaptureConfirmButton', 'DesktopCaptureCancelButton') {
                $button = By-Id $overlay $id
                if ($button) { $toolbarBounds.Union($button.Current.BoundingRectangle) }
            }
        }
        Save-Evidence $overlay 'capture-toolbar.png' $toolbarBounds
    }
    Send-Key 13 $overlay
    $pin = Wait-For 'captured region pin' { Window-ById 'PinWindow' }
    Verify-PinImage $pin -SaveEvidence
    if ([DodoTestInput]::GetClipboardSequenceNumber() -ne $clipboardSequence) {
        throw 'Enter on the region selection changed the clipboard'
    }
    Write-Output 'PASS PF02: Enter pinned the selected region without changing the clipboard'
    Write-Output 'PASS R02: first pin matches the frozen four-color target at 160x120 physical pixels'
    if ($Design) { Save-Evidence $pin 'desktop-pin.png' }
    if ($PinControls) {
        Test-PinDrag $pin
        Test-PinDrag $pin -Handle
        if (By-Id $pin 'PinDragHandle') { Test-PinControls $pin }
    }
    [CaptureTarget]::SetPattern(2)
    $main = Wait-For 'restored main window' { Window-ById 'MainWindow' }
    if (![DodoTestInput]::SetWindowPos([IntPtr]$pin.Current.NativeWindowHandle, [IntPtr](-1),
        [int]($center.X - 60), [int]($center.Y - 55), 0, 0, 0x11)) {
        throw 'Cannot position the old pin over the test pattern'
    }
    $null = Wait-For 'old pin over white target' { ($element::FromPoint($center)).Current.ProcessId -eq $app.Id }
    Verify-PinOnDesktop $pin
    Write-Output 'PASS GL03: desktop-composited pinned pixels retain target colors over a white background'
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        Check-Point $center 'PinWindow'
        Press-Button $main 'CaptureDesktopButton'
        $overlay = Wait-For 'frozen overlay over previous pin' { Get-TestOverlay $center }
        Verify-FrozenBackground $overlay $center ([Drawing.Color]::White)
        Send-Key 27 $overlay
        $null = Wait-For 'old pin restored after cancel' {
            !(Window-ById 'DesktopCaptureWindow') -and (Window-ById 'PinWindow')
        }
    }
    Write-Output 'PASS R04: three frozen captures contain the newly exposed background instead of the overlapping old pin'
    [CaptureTarget]::SetPattern(3)
    Press-Button $main 'CaptureDesktopButton'
    $overlay = Wait-For 'overlay for rotated target pattern' { Get-TestOverlay $center }
    Drag-Between $p1 $p2
    Press-Button $overlay 'DesktopCaptureConfirmButton'
    $oldHwnd = $pin.Current.NativeWindowHandle
    $pinCondition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new($element::ProcessIdProperty, [int]$app.Id),
        [Windows.Automation.PropertyCondition]::new($element::AutomationIdProperty, 'PinWindow'))
    $newPin = Wait-For 'second independent pin' {
        $desktop.FindAll($children, $pinCondition) |
            Where-Object { $_.Current.NativeWindowHandle -ne $oldHwnd } |
            Select-Object -First 1
    }
    Verify-PinImage $pin
    Verify-PinImage $newPin 1
    Write-Output 'PASS R05: both independently frozen pins match their respective target patterns'
    if (![DodoTestInput]::SetWindowPos([IntPtr]$newPin.Current.NativeWindowHandle, [IntPtr](-1),
        [int]($center.X - 60), [int]($center.Y - 55), 0, 0, 0x11)) {
        throw 'Cannot position the second pin over the test pattern'
    }
    for ($attempt = 0; $attempt -lt 4; $attempt++) {
        if ($attempt % 2 -eq 0) {
            [CaptureTarget]::SetPattern(2)
            $background = [Drawing.Color]::White
        } else {
            [CaptureTarget]::SetPattern(4)
            $background = [Drawing.Color]::OrangeRed
        }
        Check-Point $center 'PinWindow'
        Press-Button $main 'CaptureDesktopButton'
        $overlay = Wait-For 'overlay over two old pins' { Get-TestOverlay $center }
        Verify-FrozenBackground $overlay $center $background
        Send-Key 27 $overlay
        $null = Wait-For 'capture ready with both pins restored' {
            !(Window-ById 'DesktopCaptureWindow') -and
                $desktop.FindAll($children, $pinCondition).Count -eq 2 -and
                (By-Id $main 'CaptureDesktopButton').Current.IsEnabled
        }
    }
    Write-Output 'PASS R06: four alternating frozen backgrounds and rapid cancel/reentry with both pins restored'
    Press-Button $newPin 'ClosePinButton'
    [CaptureTarget]::SetPattern(0)
    if ($PinControls -and (By-Id $pin 'PinDragHandle')) {
        Focus-Window $pin
        (By-Id $pin 'ClosePinButton').SetFocus()
        $null = Wait-For 'close focused before Enter' { $element::FocusedElement.Current.AutomationId -eq 'ClosePinButton' }
        Send-Key 13 $pin
    } else {
        Press-Button $pin 'ClosePinButton'
    }
    $null = Wait-For 'test pin closed' { !(Window-ById 'PinWindow') }
    $main = Wait-For 'restored main window' { Window-ById 'MainWindow' }
    [CaptureTarget]::ShowTarget()
    Press-Button $main 'CaptureDesktopButton'
    $null = Wait-For 'second desktop overlay created' { Window-ById 'DesktopCaptureWindow' }
    [CaptureTarget]::HideTarget()
    $overlay = Wait-For 'second capture overlay' { Get-TestOverlay $center }
    Check-Point $p1 'DesktopCaptureWindow'
    Check-Point $p2 'DesktopCaptureWindow'
    Drag-Between $p1 $p2
    Send-Key 27 $overlay
    $null = Wait-For 'returned to main without pin' {
        !(Window-ById 'DesktopCaptureWindow') -and !(Window-ById 'PinWindow') -and (Window-ById 'MainWindow')
    }
    if (!(By-Id $main 'CaptureDesktopButton').Current.IsEnabled) { throw 'Capture did not re-enable after Esc' }
    Write-Output 'PASS R03: cancel returned to interactive main window without creating a pin'

    [CaptureTarget]::ShowTarget()
    Press-Button $main 'CaptureDesktopButton'
    $null = Wait-For 'resize desktop overlay created' { Window-ById 'DesktopCaptureWindow' }
    [CaptureTarget]::HideTarget()
    $overlay = Wait-For 'overlay for resize interaction' { Get-TestOverlay $center }
    Check-Point $p1 'DesktopCaptureWindow'
    Check-Point $p2 'DesktopCaptureWindow'
    Drag-Between $p1 $p2
    Expect-CaptureSize $overlay 160 120
    $insideLeftEdge = [Windows.Point]::new($p1.X + 4, $center.Y)
    Click-ResizeBand $insideLeftEdge
    Expect-CaptureSize $overlay 160 120
    Drag-Between $insideLeftEdge ([Windows.Point]::new($insideLeftEdge.X + 25, $insideLeftEdge.Y))
    Expect-CaptureSize $overlay 135 120
    $insideBottomRight = [Windows.Point]::new($p2.X - 4, $p2.Y - 4)
    Click-ResizeBand $insideBottomRight
    Expect-CaptureSize $overlay 135 120
    Drag-Between $insideBottomRight ([Windows.Point]::new($insideBottomRight.X + 13, $insideBottomRight.Y + 17))
    Expect-CaptureSize $overlay 148 137
    Send-Key 27 $overlay
    $null = Wait-For 'resize interaction returned to main' {
        !(Window-ById 'DesktopCaptureWindow') -and (Window-ById 'MainWindow')
    }
    Write-Output 'PASS R07: edge and corner clicks preserve selection; both drags resize by exact physical-pixel offsets'
    if (!$SkipPinHotkeys) {
        Test-WindowHotkey
        Test-RegionHotkey
    }
} finally { [CaptureTarget]::CloseTarget() }
