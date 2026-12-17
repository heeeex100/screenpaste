using System;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Threading;
using Dodo.Core;
using Dodo.Windows;
using Microsoft.Win32;

namespace Dodo.Desktop;

internal sealed class ScrollCaptureWindow : Window
{
    private readonly TaskCompletionSource<PixelImage?> result = new(TaskCreationOptions.RunContinuationsAsynchronously);
    internal Task<PixelImage?> Completion => result.Task;
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(240) };
    private readonly ScrollStitcher stitcher;
    private readonly PixelRect area;
    private readonly TextBlock status = DesktopStyle.Label("", 13, DesktopStyle.Ink);
    private PixelImage? sample;
    private bool settled, escapeRegistered;
    private IntPtr handle;

    internal ScrollCaptureWindow(PixelRect area, PixelImage first)
    {
        this.area = area;
        stitcher = new(first);
        sample = first;
        settled = true;
        Title = "Capin 长截图";
        DesktopStyle.Dialog(this);
        AutomationProperties.SetAutomationId(this, "ScrollCapture");
        ShowInTaskbar = ShowActivated = false;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        SizeToContent = SizeToContent.Height;
        Width = Math.Min(500, SystemParameters.WorkArea.Width);
        Topmost = true;
        Left = SystemParameters.WorkArea.Left + (SystemParameters.WorkArea.Width - Width) / 2;
        Top = SystemParameters.WorkArea.Top + 8;
        var row = new DockPanel { Margin = new Thickness(10) };
        var done = DesktopStyle.Action("完成钉住", "ScrollFinish", primary: true);
        var cancel = DesktopStyle.Action("取消", "ScrollCancel", quiet: true);
        done.Click += (_, _) => Finish();
        cancel.Click += (_, _) => Close();
        foreach (var item in new[] { done, cancel })
        {
            DockPanel.SetDock(item, Dock.Right);
            row.Children.Add(item);
        }
        status.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAutomationId(status, "ScrollProgress");
        row.Children.Add(status);
        Content = new Border { Child = row, BorderThickness = new Thickness(1), BorderBrush = DesktopStyle.GlassEdge };
        PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape) Close(); };
        timer.Tick += (_, _) => ReadFrame();
        Loaded += (_, _) =>
        {
            handle = new WindowInteropHelper(this).Handle;
            if (area.Height < 64 || area.Width < 16)
            {
                status.Text = "选区太小。可钉住首屏，或取消后扩大范围。";
                return;
            }
            if (!SetWindowDisplayAffinity(handle, 0x11))
            {
                status.Text = "无法从截图中排除工具条。可钉住首屏。";
                return;
            }
            escapeRegistered = RegisterHotKey(handle, 1, 0x4000, 0x1B);
            HwndSource.FromHwnd(handle)?.AddHook(OnMessage);
            SystemEvents.DisplaySettingsChanged += DisplayChanged;
            status.Text = $"已截 {area.Height} px · 向下滚动，停一下自动拼接";
            timer.Start();
        };
    }

    private void DisplayChanged(object? sender, EventArgs args) => Dispatcher.BeginInvoke(new Action(() =>
    {
        timer.Stop();
        status.Text = "显示器布局已改变，已停止拼接。";
    }));

    private IntPtr OnMessage(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == 0x0312 && wParam.ToInt32() == 1)
        {
            handled = true;
            Dispatcher.BeginInvoke(new Action(() => { if (IsVisible) Close(); }));
        }
        return IntPtr.Zero;
    }

    private void ReadFrame(bool final = false)
    {
        try
        {
            var frame = DesktopCapture.CaptureArea(area);
            bool same = sample != null && sample.SamePixels(frame);
            if (same && settled) return;
            sample = frame;
            if (!same && !final) { settled = false; return; }
            settled = true;
            var step = stitcher.Append(frame);
            status.Text = step switch
            {
                ScrollStep.Unmatched => $"已保留 {stitcher.Height} px · 请稍向上回滚，增加重叠",
                ScrollStep.Limit => "已到长图上限，请完成钉住。",
                _ => $"已截 {stitcher.Height} px · 可继续向下滚动"
            };
            if (step == ScrollStep.Limit) timer.Stop();
        }
        catch (Exception)
        {
            timer.Stop();
            status.Text = "截取中断，已保留成功拼接的部分。";
        }
    }

    private void Finish()
    {
        if (timer.IsEnabled) ReadFrame(final: true);
        result.TrySetResult(stitcher.Finish());
        Close();
    }

    protected override void OnClosed(EventArgs e)
    {
        timer.Stop();
        SystemEvents.DisplaySettingsChanged -= DisplayChanged;
        if (escapeRegistered) UnregisterHotKey(handle, 1);
        result.TrySetResult(null);
        base.OnClosed(e);
    }

    [DllImport("user32.dll")] private static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);
    [DllImport("user32.dll")] private static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr hwnd, int id);
}
