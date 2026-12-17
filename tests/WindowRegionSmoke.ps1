# Invoked by TrayDesktopSmoke.ps1 -WindowRegions after opening the isolated app.
Add-Type -ReferencedAssemblies WindowsBase, PresentationCore, PresentationFramework, System.Xaml -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

public sealed class WindowRegionTarget : Window {
    private Dispatcher dispatcher;
    private IntPtr hwnd;
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int height, uint f);

    public static WindowRegionTarget Open(int x, int y) {
        WindowRegionTarget window = null;
        using (var ready = new ManualResetEvent(false)) {
            var thread = new Thread(delegate() {
                SetThreadDpiAwarenessContext(new IntPtr(-4));
                window = new WindowRegionTarget();
                window.dispatcher = Dispatcher.CurrentDispatcher;
                window.Show();
                window.hwnd = new WindowInteropHelper(window).Handle;
                SetWindowPos(window.hwnd, IntPtr.Zero, x, y, 0, 0, 0x15);
                window.UpdateLayout();
                ready.Set();
                Dispatcher.Run();
            });
            thread.IsBackground = true;
            thread.SetApartmentState(ApartmentState.STA);
            thread.Start();
            if (!ready.WaitOne(6000)) throw new Exception("Semantic fixture did not open");
        }
        return window;
    }
    public IntPtr WindowHandle() { return hwnd; }
    public void CloseWindow() {
        dispatcher.Invoke(new Action(delegate { Close(); dispatcher.BeginInvokeShutdown(DispatcherPriority.Normal); }));
    }
    private WindowRegionTarget() {
        Title = "Capin Region QA";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        Width = 350;
        Height = 235;
        Topmost = true;
        ShowActivated = false;
        ShowInTaskbar = false;
        UseLayoutRounding = true;
        var layout = new Grid { Background = Brushes.White };
        layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(95) });
        layout.ColumnDefinitions.Add(new ColumnDefinition());
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(32) });
        layout.RowDefinitions.Add(new RowDefinition());
        var toolbar = new ToolBar { Background = Brushes.SkyBlue };
        var button = new Button { Content = "Toolbar sample" };
        AutomationProperties.SetAutomationId(button, "FixtureButton");
        toolbar.Items.Add(button);
        AutomationProperties.SetName(toolbar, "Fixture toolbar");
        Grid.SetColumnSpan(toolbar, 2);
        layout.Children.Add(toolbar);
        var sidebar = new TreeView { Background = Brushes.Honeydew };
        sidebar.Items.Add(new TreeViewItem { Header = "Sidebar sample" });
        sidebar.Items.Add(new TreeViewItem { Header = "Folder one" });
        sidebar.Items.Add(new TreeViewItem { Header = "Folder two" });
        AutomationProperties.SetName(sidebar, "Fixture sidebar");
        Grid.SetRow(sidebar, 1);
        layout.Children.Add(sidebar);
        var label = new TextBlock { Text = "Sample text", Foreground = Brushes.Black, FontSize = 24,
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(30, 28, 0, 0) };
        AutomationProperties.SetAutomationId(label, "FixtureText");
        Grid.SetColumn(label, 1);
        Grid.SetRow(label, 1);
        layout.Children.Add(label);
        var card = new GroupBox { Header = "Card", Width = 100, Height = 70, Background = Brushes.AliceBlue,
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(8, 80, 0, 0) };
        AutomationProperties.SetAutomationId(card, "FixtureCard");
        Grid.SetColumn(card, 1);
        Grid.SetRow(card, 1);
        layout.Children.Add(card);
        var grid = new DataGrid { Width = 106, Height = 70, HeadersVisibility = DataGridHeadersVisibility.None,
            IsReadOnly = true, RowHeight = 30, ColumnWidth = new DataGridLength(50),
            HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
            Margin = new Thickness(118, 80, 0, 0), ItemsSource = new [] { new { A = "v1", B = "v2" } } };
        Grid.SetColumn(grid, 1);
        Grid.SetRow(grid, 1);
        layout.Children.Add(grid);
        Content = layout;
    }
}
'@

function Read-TestRegion([int]$x, [int]$y, [int]$width, [int]$height) {
    $bitmap = [Drawing.Bitmap]::new($width, $height)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    try { $graphics.CopyFromScreen($x, $y, 0, 0, $bitmap.Size) }
    catch { $bitmap.Dispose(); throw }
    finally { $graphics.Dispose() }
    $bitmap
}

function Test-WindowRegions {
    $x = [int]($center.X - 180)
    $y = [int]($center.Y - 120)
    $fixture = [WindowRegionTarget]::Open($x, $y)
    try {
        $native = [CloseTest+Rect]::new()
        $handle = $fixture.WindowHandle()
        if (![CloseTest]::GetWindowRect($handle, [ref]$native)) { throw 'Cannot read fixture bounds' }
        $root = $ae::FromHandle($handle)
        $toolbar = Wait 'accessible fixture toolbar' {
            Find $root $ae::NameProperty 'Fixture toolbar'
        }
        $sidebar = Wait 'accessible fixture sidebar' {
            Find $root $ae::NameProperty 'Fixture sidebar'
        }
        $toolbarBox = $toolbar.Current.BoundingRectangle
        $sidebarBox = $sidebar.Current.BoundingRectangle
        $textBox = (Find $root $ae::AutomationIdProperty 'FixtureText').Current.BoundingRectangle
        $toolbarPoint = [Windows.Point]::new($toolbarBox.Right - 52, $toolbarBox.Top + $toolbarBox.Height / 2)
        $sidebarPoint = [Windows.Point]::new($sidebarBox.Left + 55, $sidebarBox.Top + 16)
        $toolbarSample = [Windows.Point]::new($toolbarBox.Right - 25, $toolbarBox.Top + 25)
        $sidebarSample = [Windows.Point]::new($sidebarBox.Left + 30, $sidebarBox.Bottom - 20)
        $bodySample = [Windows.Point]::new($native.R - 42, $native.B - 52)
        $null = Wait 'fixture unobscured and rendered' {
            $point = [CloseTest+Point]::new()
            $point.X = [int]$bodySample.X; $point.Y = [int]$bodySample.Y
            [CloseTest]::GetAncestor([CloseTest]::WindowFromPoint($point), 2) -eq $handle -and
                (Read-DesktopPixel $bodySample.X $bodySample.Y) -eq [Drawing.Color]::White.ToArgb()
        }
        Write-Output "DPI $([CloseTest]::GetDpiForWindow($handle)), fixture toolbar $($toolbar.Current.ControlType.ProgrammaticName) $toolbarBox, sidebar $($sidebar.Current.ControlType.ProgrammaticName) $sidebarBox"
        $toolbarColor = Read-DesktopPixel $toolbarSample.X $toolbarSample.Y
        $sidebarColor = Read-DesktopPixel $sidebarSample.X $sidebarSample.Y

        # The pointer stays away from the fixture until the capture overlay
        # appears, so no target-button hover style enters the baseline.
        foreach ($entry in @(
            @{ Name = 'toolbar'; Box = $toolbarBox; Point = $toolbarPoint; IsToolbar = $true },
            @{ Name = 'sidebar'; Box = $sidebarBox; Point = $sidebarPoint; IsToolbar = $false }
        )) {
            $box = $entry.Box
            $point = $entry.Point
            $expected = Read-TestRegion $box.Left $box.Top $box.Width $box.Height
            try {
                $null = Start-CaptureFromTray '截图'
                Point-At $point
                $null = Wait "$($entry.Name) preview excludes the other region" {
                    $toolbarVisible = (Read-DesktopPixel $toolbarSample.X $toolbarSample.Y) -eq $toolbarColor
                    $sidebarVisible = (Read-DesktopPixel $sidebarSample.X $sidebarSample.Y) -eq $sidebarColor
                    $toolbarVisible -eq $entry.IsToolbar -and $sidebarVisible -ne $entry.IsToolbar
                }
                ClickAt $point.X $point.Y
                $pin = Wait "$($entry.Name) pin" { Window-ById 'PinWindow' }
                Verify-PinImage $pin -Width $box.Width -Height $box.Height -Expected $expected
                Close-TestPin $pin
                $null = Wait "$($entry.Name) pin closed" { !(Window-ById 'PinWindow') }
                Write-Output "PASS DW01 $($entry.Name) grouped preview and click"
            } finally { $expected.Dispose() }
        }

        $cell = Find $root $ae::NameProperty 'v1'
        if ($cell.Current.ControlType -eq [Windows.Automation.ControlType]::Text) {
            $cell = [Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($cell)
        }
        if (!$cell.GetCurrentPropertyValue($ae::IsGridItemPatternAvailableProperty) -or
            $cell.Current.BoundingRectangle.Width -gt 0.2 * $toolbarBox.Width) { throw 'Expected one grid cell' }
        foreach ($element in @(
            (Find $root $ae::AutomationIdProperty 'FixtureButton'),
            (Find $root $ae::AutomationIdProperty 'FixtureCard'),
            $cell
        )) {
            $box = $element.Current.BoundingRectangle
            $type = $element.Current.ControlType.ProgrammaticName
            if ($box.Width -lt 20 -or $box.Height -lt 12) { throw "Invalid fixture $type $box" }
            $expected = Read-TestRegion $box.Left $box.Top $box.Width $box.Height
            try {
                $null = Start-CaptureFromTray '截图'
                $center = [Windows.Point]::new($box.Left + $box.Width/2, $box.Top + $box.Height/2)
                Point-At $center
                Start-Sleep -Milliseconds 550
                ClickAt $center.X $center.Y
                $pin = Wait "$type pin" { Window-ById 'PinWindow' }
                Verify-PinImage $pin -Width $box.Width -Height $box.Height -Expected $expected
                Close-TestPin $pin
                $null = Wait "$type closed" { !(Window-ById 'PinWindow') }
                Write-Output "PASS DW04 $type $box"
            } finally { $expected.Dispose() }
        }
        $whole = Read-TestRegion $native.L $native.T ($native.R - $native.L) ($native.B - $native.T)
        try {
            $null = Start-CaptureFromTray '截图'
            Point-At $bodySample
            $null = Wait 'plain content falls back to whole-window preview' {
                (Read-DesktopPixel $toolbarSample.X $toolbarSample.Y) -eq $toolbarColor -and
                (Read-DesktopPixel $sidebarSample.X $sidebarSample.Y) -eq $sidebarColor
            }
            Cancel-Capture
            if (Window-ById 'PinWindow') { throw 'Esc unexpectedly pinned a window' }
            $null = Start-CaptureFromTray '截图'
            ClickAt $bodySample.X $bodySample.Y
            $pin = Wait 'whole-window fallback pin' { Window-ById 'PinWindow' }
            Verify-PinImage $pin -Width $whole.Width -Height $whole.Height -Expected $whole

            $image = (Find $pin $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
            $null = Wait 'OCR selects the sample text after the good-status label is removed' {
                foreach ($fraction in 0.15,0.30,0.55,0.75) {
                    Point-At ([Windows.Point]::new($image.Left + $textBox.Left - $native.L + $textBox.Width * $fraction,
                        $image.Top + $textBox.Top - $native.T + $textBox.Height / 2))
                    Start-Sleep -Milliseconds 55
                    if ([CloseTest]::IsTextCursor()) { return $true }
                }
            }
            $status = Find $pin $ae::AutomationIdProperty 'PinnedBackgroundRecognitionStatus'
            if ($status -and !$status.Current.IsOffscreen -and $status.Current.Name -eq '文字可选') {
                throw 'Successful OCR still displays 文字可选'
            }
            Close-TestPin $pin
            $null = Wait 'fallback pin closed' { !(Window-ById 'PinWindow') }
            Write-Output 'PASS DW03 text cursor appears over recognized words without the selectable notice'

            if (!$SkipDefaultHotkeys) {
                Point-At $toolbarPoint
                Send-CaptureHotkey 0x57
                $pin = Wait 'direct Ctrl+Shift+W still pins the whole window above a toolbar' { Window-ById 'PinWindow' }
                # Cursor movement before direct capture can change the toolbar item hover style.
                $image = (Find $pin $ae::AutomationIdProperty 'PinnedImage').Current.BoundingRectangle
                if ($image.Width -ne $whole.Width -or $image.Height -ne $whole.Height) {
                    throw "Direct whole-window hotkey selected a subregion $image"
                }
                Close-TestPin $pin
                $null = Wait 'direct pin closed' { !(Window-ById 'PinWindow') }
                Write-Output 'PASS DW02 Ctrl+Shift+W over a toolbar still pins the whole window'
            }
        } finally { $whole.Dispose() }

        $dragEnd = [Windows.Point]::new($toolbarPoint.X + 152, $toolbarPoint.Y + 80)
        $dragImage = Read-TestRegion $toolbarPoint.X $toolbarPoint.Y 152 80
        try {
            $null = Start-CaptureFromTray '截图'
            Drag-Between $toolbarPoint $dragEnd
            $pin = Wait 'manual pin starting inside a toolbar' { Window-ById 'PinWindow' }
            Verify-PinImage $pin -Width 152 -Height 80 -Expected $dragImage
            Close-TestPin $pin
            $null = Wait 'manual pin closed' { !(Window-ById 'PinWindow') }
        } finally { $dragImage.Dispose() }
        Write-Output 'PASS DW02 Esc and reentry, whole-window fallback and manual drag starting in a semantic region'
    } finally { $fixture.CloseWindow() }
}
