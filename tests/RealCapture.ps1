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
    private static readonly ManualResetEvent Ready = new ManualResetEvent(false);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    public static IntPtr Open(int x, int y) {
        var thread = new Thread(delegate() {
            SetThreadDpiAwarenessContext(new IntPtr(-4));
            target = new CaptureTarget { FormBorderStyle = FormBorderStyle.None, TopMost = true,
                StartPosition = FormStartPosition.Manual, Location = new Point(x, y), ClientSize = new Size(320, 240),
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
        if (pattern != 0) {
            e.Graphics.Clear(Color.White);
            if (pattern == 1) {
                using (var font = new Font("Arial", 32, FontStyle.Regular, GraphicsUnit.Pixel)) {
                    e.Graphics.DrawString("Read this page", font, Brushes.Black, 28, 65);
                    e.Graphics.DrawString("Save your work", font, Brushes.Black, 28, 116);
                }
            }
            return;
        }
        int w = ClientSize.Width / 2, h = ClientSize.Height / 2;
        for (int i = 0; i < 4; i++)
            using (var brush = new SolidBrush(Blocks[i]))
                e.Graphics.FillRectangle(brush, (i % 2) * w, (i / 2) * h, w, h);
    }
    public static void HideTarget() { target.Invoke(new Action(target.Hide)); }
    public static void ShowTarget() { target.Invoke(new Action(delegate { target.Show(); target.Refresh(); })); }
    public static void CloseTarget() { target.Invoke(new Action(target.Close)); }
    public static void SetPattern(int value) {
        target.Invoke(new Action(delegate { pattern = value; target.Show(); target.Refresh(); }));
    }
    public static void Verify(Bitmap region) {
        int w = region.Width, h = region.Height;
        if (w < 40 || h < 30 || Math.Abs(w / (double)h - 4.0/3.0) > 0.04)
            throw new Exception("Unexpected rendered image size: " + region.Size);
        int verified = 0;
        for (int y = 2; y < h - 2; y++)
        for (int x = 2; x < w - 2; x++) {
            // Independent of display scale. Ignore interpolation at the one sharp color transition.
            if (Math.Abs(x - w / 2) <= 3 || Math.Abs(y - h / 2) <= 3) continue;
            Color expected = Blocks[(x >= w/2 ? 1 : 0) + (y >= h/2 ? 2 : 0)];
            Color actual = region.GetPixel(x, y);
            if (Math.Max(Math.Abs(expected.R-actual.R), Math.Max(Math.Abs(expected.G-actual.G), Math.Abs(expected.B-actual.B))) > 2)
                throw new Exception("Unexpected target color at " + x + "," + y + ": " + actual + " expected " + expected);
            verified++;
        }
        Console.WriteLine("PASS R02: matched " + verified + " rendered target pixels in " + w + "x" + h + " image");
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
function Verify-PinImage($pin) {
    $image = Wait-For 'pinned captured image' { By-Id $pin 'PinnedImage' }
    $frame = $pin.Current.BoundingRectangle
    $region = $image.Current.BoundingRectangle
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
            [CaptureTarget]::Verify($cropped)
            if ($EvidenceDirectory) {
                $folder = [IO.Directory]::CreateDirectory($EvidenceDirectory)
                $cropped.Save((Join-Path $folder.FullName 'captured-target.png'), [Drawing.Imaging.ImageFormat]::Png)
            }
        } finally { $cropped.Dispose() }
    } finally { $bitmap.Dispose() }
}

$mainBounds = $main.Current.BoundingRectangle
$targetHwnd = [CaptureTarget]::Open(($mainBounds.Left + 40), ($mainBounds.Top + 140))
try {
    $target = $element::FromHandle($targetHwnd)
    $rect = $target.Current.BoundingRectangle
    $center = [Windows.Point]::new([int]($rect.Left + $rect.Width / 2), [int]($rect.Top + $rect.Height / 2))
    if ($Ocr) {
        . (Join-Path $PSScriptRoot 'OcrSmoke.ps1')
        return
    }
    $p1 = [Windows.Point]::new($center.X - 80, $center.Y - 60)
    $p2 = [Windows.Point]::new($center.X + 80, $center.Y + 60)
    $null = Wait-For 'test pattern visible' {
        ($element::FromPoint($p1)).Current.ProcessId -eq $PID -and ($element::FromPoint($p2)).Current.ProcessId -eq $PID
    }
    Press-Button $main 'CaptureDesktopButton'
    $null = Wait-For 'desktop overlay' { Window-ById 'DesktopCaptureWindow' }
    [CaptureTarget]::HideTarget()
    $overlay = Wait-For 'frozen image overlay over target' { Get-TestOverlay $center }
    Focus-Window $overlay
    Check-Point $p1 'DesktopCaptureWindow'
    Check-Point $p2 'DesktopCaptureWindow'
    Drag-Between $p1 $p2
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
    Press-Button $overlay 'DesktopCaptureConfirmButton'
    $pin = Wait-For 'captured region pin' { Window-ById 'PinWindow' }
    Verify-PinImage $pin
    if ($Design) { Save-Evidence $pin 'desktop-pin.png' }
    Press-Button $pin 'ClosePinButton'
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
} finally { [CaptureTarget]::CloseTarget() }
