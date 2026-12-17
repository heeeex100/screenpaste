using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Automation;
using Dodo.Core;

namespace Dodo.Windows;

public static partial class DesktopCapture
{
    private const int RootWindow = 2; // GA_ROOT
    private const int MaxRegionDepth = 24;
    private const int MaxRegionNodes = 256;
    private const string ExplorerChromeBridge = "Microsoft.UI.Content.DesktopChildSiteBridge";
    private const string ExplorerPrimaryCommands = "FileExplorerCommandBar";
    private const string ExplorerSecondaryCommands = "FileExplorerSecondaryCommandBar";
    private static readonly TimeSpan RegionSearchBudget = TimeSpan.FromMilliseconds(180);

    // Call from an MTA worker. The budget limits new UI Automation requests, but a provider may delay a request.
    public static PixelRect? FindWindowRegion(DesktopWindowTarget target) =>
        FindWindowRegions(target) is [var first, ..] ? first : null;

    public static PixelRect[] FindWindowRegions(DesktopWindowTarget target)
    {
        if (target.Handle == IntPtr.Zero || target.Bounds.Width <= 0 || target.Bounds.Height <= 0)
            return [];

        try
        {
            return SearchWindowRegion(target);
        }
        catch (Exception error) when (error is ElementNotAvailableException or COMException
            or UnauthorizedAccessException or InvalidOperationException or Win32Exception or ArgumentException)
        {
            return [];
        }
    }

    private static PixelRect[] SearchWindowRegion(DesktopWindowTarget target)
    {
        var windowClass = new StringBuilder(64);
        bool explorer = GetClassName(target.Handle, windowClass, windowClass.Capacity) > 0 &&
            windowClass.ToString() is "CabinetWClass" or "ExploreWClass";
        var cache = new CacheRequest { TreeFilter = Automation.ControlViewCondition };
        cache.Add(AutomationElement.BoundingRectangleProperty);
        cache.Add(AutomationElement.ControlTypeProperty);
        cache.Add(AutomationElement.IsOffscreenProperty);
        cache.Add(AutomationElement.NameProperty);
        cache.Add(AutomationElement.IsGridItemPatternAvailableProperty);
        cache.Add(AutomationElement.NativeWindowHandleProperty);
        if (explorer)
        {
            cache.Add(AutomationElement.ClassNameProperty);
            cache.Add(AutomationElement.AutomationIdProperty);
        }

        var start = Stopwatch.GetTimestamp();
        var root = AutomationElement.FromHandle(target.Handle);
        if (root is null) return [];

        var regions = new HashSet<PixelRect>();
        var parentLists = new HashSet<PixelRect>();
        PixelRect? best = null;
        int bestRank = 0;
        var queue = new Queue<(AutomationElement Element, int Depth, PixelRect? ListClip)>();
        queue.Enqueue((root, 0, null));
        int inspected = 0;
        using (cache.Activate())
        {
            while (queue.Count > 0 && inspected < MaxRegionNodes &&
                Stopwatch.GetElapsedTime(start) < RegionSearchBudget)
            {
                var (parent, depth, listClip) = queue.Dequeue();
                var children = parent.FindAll(TreeScope.Children, Automation.ControlViewCondition);
                foreach (AutomationElement child in children)
                {
                    if (++inspected > MaxRegionNodes) break;
                    var info = child.Cached;
                    if (info.IsOffscreen) continue;

                    int nativeWindow = info.NativeWindowHandle;
                    if (nativeWindow != 0 && GetAncestor(new IntPtr(nativeWindow), RootWindow) != target.Handle)
                        continue;

                    Rect bounds = info.BoundingRectangle;
                    if (bounds.IsEmpty)
                    {
                        if (depth < MaxRegionDepth && MayContainRegions(info.ControlType))
                            queue.Enqueue((child, depth + 1, listClip));
                        continue;
                    }

                    if (ClipRegionAtPoint(bounds, target) is not PixelRect area)
                        continue;

                    if (explorer && info.ClassName == ExplorerChromeBridge &&
                        Stopwatch.GetElapsedTime(start) < RegionSearchBudget &&
                        FindExplorerCommandBar(child, bounds, target) is PixelRect commandBar)
                    {
                        regions.Add(commandBar);
                        best = commandBar;
                        bestRank = 3;
                    }

                    // Explorer rows can extend under the scrollbar and beyond the right edge of the list.
                    if (listClip is { } clip)
                    {
                        int left = Math.Max(clip.X, area.X), top = Math.Max(clip.Y, area.Y);
                        area = new PixelRect(left, top, Math.Min(clip.Right, area.Right) - left,
                            Math.Min(clip.Bottom, area.Bottom) - top);
                    }
                    bool cell = (bool)child.GetCachedPropertyValue(AutomationElement.IsGridItemPatternAvailableProperty);
                    int rank = RegionRank(info.ControlType, info.Name, area, target.Bounds, cell);
                    var type = info.ControlType;
                    bool listContainer = type == ControlType.List || type == ControlType.DataGrid || type == ControlType.Table;
                    bool listPart = type == ControlType.ListItem || type == ControlType.DataItem;
                    if (listContainer && IsRegionSize(area, target.Bounds)) parentLists.Add(area);
                    if (rank > 0 || listPart && IsRegionSize(area, target.Bounds))
                        regions.Add(area);
                    if (explorer && listClip.HasValue && type == ControlType.Text && area.Width >= 8 && area.Height >= 8 &&
                        area.Height < target.Bounds.Height / 4)
                        regions.Add(area);
                    if (rank > 0 && (rank > bestRank ||
                        rank == bestRank && best is PixelRect previous && PixelCount(area) < PixelCount(previous)))
                    {
                        best = area;
                        bestRank = rank;
                    }

                    // Keep the enclosing panel as fallback while looking for a button or cell.
                    if (rank < 6 && depth < MaxRegionDepth && MayContainRegions(info.ControlType))
                        queue.Enqueue((child, depth + 1, listContainer ? area : listClip));
                }
            }
        }
        // Use only a nested chain. Overlapping siblings must not move the frame sideways on Tab.
        // Explorer draws a strong rectangle around its empty file pane. Do not let the
        // generic visual-card fallback replace an empty-space whole-window selection.
        if (explorer && regions.Count == 0) return [target.Bounds];
        // Empty list space should retain the whole-window fallback.
        foreach (var list in parentLists)
            if (regions.Any(item => Encloses(list, item))) regions.Add(list);
        var ordered = regions.OrderBy(PixelCount).ToList();
        var chain = new List<PixelRect>();
        foreach (var item in ordered)
        {
            if (best is { } preferred && !Encloses(preferred, item) && !Encloses(item, preferred)) continue;
            if (chain.Count == 0 || Encloses(item, chain[^1])) chain.Add(item);
        }
        return chain.ToArray();

        static bool Encloses(PixelRect outer, PixelRect inner) =>
            outer.X <= inner.X && outer.Y <= inner.Y && outer.Right >= inner.Right && outer.Bottom >= inner.Bottom;
    }

    private static PixelRect? FindExplorerCommandBar(AutomationElement bridge, Rect bridgeBounds,
        DesktopWindowTarget target)
    {
        // Explorer exposes the command groups below its XAML bridge without the standard ToolBar control type.
        var commandGroups = new OrCondition(
            new PropertyCondition(AutomationElement.AutomationIdProperty, ExplorerPrimaryCommands),
            new PropertyCondition(AutomationElement.AutomationIdProperty, ExplorerSecondaryCommands));
        Rect primary = Rect.Empty;
        Rect secondary = Rect.Empty;
        foreach (AutomationElement group in bridge.FindAll(TreeScope.Descendants, commandGroups))
        {
            var info = group.Cached;
            if (info.IsOffscreen || info.ClassName != "ApplicationBar")
                continue;
            int nativeWindow = info.NativeWindowHandle;
            if (nativeWindow != 0 && GetAncestor(new IntPtr(nativeWindow), RootWindow) != target.Handle)
                continue;
            var bounds = Rect.Intersect(info.BoundingRectangle, bridgeBounds);
            if (bounds.IsEmpty) continue;
            if (info.AutomationId == ExplorerPrimaryCommands && primary.IsEmpty)
                primary = bounds;
            else if (info.AutomationId == ExplorerSecondaryCommands && secondary.IsEmpty)
                secondary = bounds;
        }

        if (!primary.IsEmpty && !secondary.IsEmpty &&
            primary.Top == secondary.Top && primary.Bottom == secondary.Bottom &&
            Candidate(Rect.Union(primary, secondary)) is PixelRect row)
            return row;
        return Candidate(primary) ?? Candidate(secondary);

        PixelRect? Candidate(Rect bounds) =>
            ClipRegionAtPoint(bounds, target) is PixelRect area && IsRegionSize(area, target.Bounds) ? area : null;
    }

    private static PixelRect? ClipRegionAtPoint(Rect bounds, DesktopWindowTarget target)
    {
        double left = Math.Max(bounds.Left, target.Bounds.X);
        double top = Math.Max(bounds.Top, target.Bounds.Y);
        double right = Math.Min(bounds.Right, target.Bounds.Right);
        double bottom = Math.Min(bounds.Bottom, target.Bounds.Bottom);
        if (!(target.X >= left && target.X < right && target.Y >= top && target.Y < bottom))
            return null;

        int x = (int)Math.Floor(left);
        int y = (int)Math.Floor(top);
        return new PixelRect(x, y, (int)Math.Ceiling(right) - x, (int)Math.Ceiling(bottom) - y);
    }

    private static long PixelCount(PixelRect area) => (long)area.Width * area.Height;

    private static bool IsRegionSize(PixelRect area, PixelRect window) =>
        area.Width >= 48 && area.Height >= 16 && PixelCount(area) < PixelCount(window) * 0.9;

    private static int RegionRank(ControlType type, string name, PixelRect area, PixelRect window, bool cell)
    {
        if (area.Width < 16 || area.Height < 12 || PixelCount(area) >= PixelCount(window) * 0.9)
            return 0;
        if (type == ControlType.Button || type == ControlType.SplitButton || type == ControlType.ComboBox)
            return 6;
        if (cell || type == ControlType.HeaderItem)
            return 5;
        if (!IsRegionSize(area, window))
            return 0;
        if (type == ControlType.ToolBar || type == ControlType.MenuBar)
            return 3;

        bool sidebarSize = area.Width <= window.Width * 0.45 && area.Height >= window.Height * 0.4;
        if ((type == ControlType.Group || type == ControlType.ListItem) &&
            !IsNavigationName(name) && area.Width >= 64 && area.Height >= 48 &&
            area.Height <= window.Height * 0.75 && area.Width <= window.Width * 0.95)
            return 4;
        if (!sidebarSize) return 0;

        if (IsStructural(type) && IsNavigationName(name))
            return 2;
        bool atSide = area.X - window.X <= window.Width * 0.12 || window.Right - area.Right <= window.Width * 0.12;
        return atSide && (type == ControlType.Tree || type == ControlType.List) ? 1 : 0;
    }

    private static bool IsNavigationName(string name) =>
        name.Equals("Navigation", StringComparison.OrdinalIgnoreCase) ||
        name.Contains("navigation pane", StringComparison.OrdinalIgnoreCase) ||
        name.Contains("sidebar", StringComparison.OrdinalIgnoreCase) ||
        name.Contains("side bar", StringComparison.OrdinalIgnoreCase) ||
        name.Contains("侧边栏", StringComparison.Ordinal) ||
        name.Contains("导航", StringComparison.Ordinal);

    private static bool IsStructural(ControlType type) =>
        type == ControlType.Pane || type == ControlType.Group || type == ControlType.Custom;

    private static bool MayContainRegions(ControlType type) =>
        IsStructural(type) || type == ControlType.Window || type == ControlType.Document ||
        type == ControlType.Tab || type == ControlType.TabItem || type == ControlType.ToolBar ||
        type == ControlType.MenuBar || type == ControlType.Table || type == ControlType.DataGrid ||
        type == ControlType.DataItem || type == ControlType.List || type == ControlType.ListItem ||
        type == ControlType.Header;

    [DllImport("user32.dll")]
    private static extern IntPtr GetAncestor(IntPtr window, int flags);
}
