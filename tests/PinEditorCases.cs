using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Dodo.Core;
using Dodo.Desktop;

internal static partial class TranslationWindowCases
{
    private static async Task ExerciseEditorViewport(string dir)
    {
        var pointer = System.Windows.Forms.Cursor.Position;
        var active = new List<PinEditorWindow>();
        PixelImage output = null;
        PinEditorWindow Open(PixelImage image)
        {
            var dialog = new PinEditorWindow(image, value => output = value, value => output = value) { Topmost = true };
            active.Add(dialog);
            dialog.Show();
            dialog.Activate();
            return dialog;
        }
        async Task Draw(Window editor, Point start, Point end)
        {
            var surface = Find<Grid>(editor, "EditCanvas");
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            var from = surface.PointToScreen(start);
            var to = surface.PointToScreen(end);
            foreach (var point in new[] { from, to })
                Require(WindowFromPoint(new ScreenPoint((int)point.X, (int)point.Y)) == new WindowInteropHelper(editor).Handle,
                    "Test gesture stays inside editor");
            SendMouse(0, from);
            await Task.Delay(80);
            SendPinTextMouse(2);
            try { await Task.Delay(80); SendMouse(0, to); await Task.Delay(100); }
            finally { SendPinTextMouse(4); }
            await Task.Delay(150);
        }
        static void KeyPress(Window editor, Key key)
        {
            var source = PresentationSource.FromVisual(editor);
            editor.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice, source, Environment.TickCount, key)
                { RoutedEvent = Keyboard.PreviewKeyDownEvent });
        }

        try
        {
            Require(PinEditorWindow.Constrain(EditorTool.Arrow, new Point(10, 10), new Point(15, 60)) == new Point(10, 60)
                && PinEditorWindow.Constrain(EditorTool.Crop, new Point(42, 24), new Point(0, 8)) == new Point(26, 8),
                "Constrained arrow and reverse square crop");
            const int width = 320, height = 3600;
            var tall = new PixelImage(width, height, Enumerable.Repeat((byte)255, width * height * 4).ToArray());
            var editor = Open(tall);
            editor.Width = editor.MinWidth;
            editor.Height = editor.MinHeight;
            await Task.Delay(250);
            Click(editor, "EditText");
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            var view = Find<EditorViewport>(editor,"EditViewport");
            Require(view.Ratio > .5 && view.ScrollableHeight > 0, "Long capture starts at a readable width");
            Click(editor, "EditFit");
            await Task.Delay(160);
            Require(view.Fitting && view.ScrollableHeight == 0, "Long screenshot fits");
            foreach (var id in new[] { "EditCaption", "EditRedo", "EditCopy", "EditPin", "EditFit", "EditRedact" })
            {
                var control = Find<FrameworkElement>(editor,id);
                var root = (FrameworkElement)editor.Content;
                var corner = control.TranslatePoint(new Point(control.ActualWidth, control.ActualHeight), root);
                Require(control.IsVisible && corner.X <= root.ActualWidth + 1 && corner.Y <= root.ActualHeight + 1, "Compact layout " + id);
            }
            SaveVisual((FrameworkElement)editor.Content, Path.Combine(dir, "compact-editor.png"));
            Click(editor, "EditActual");
            await Task.Delay(200);
            var canvas = view.Canvas;
            var p = canvas.PointToScreen(new Point(0, 100)) - canvas.PointToScreen(new Point(0, 0));
            Require(Math.Abs(p.Y - 100) < 1.1 && view.ScrollableHeight > 0, "One image pixel per monitor pixel");
            view.ScrollToBottom();
            await Task.Delay(150);
            Click(editor, "EditRedact");
            await Draw(editor, new Point(42, height - 100), new Point(102, height - 40));
            Click(editor, "EditCopy");
            Require(output.GetArgb(70, height - 70) == unchecked((int)0xff000000) && output.Width == width &&
                output.Height == height && output.GetArgb(70, 70) == -1, "Scrolled redaction original coordinates");
            var after = output;
            Click(editor, "EditZoomIn");
            await Task.Delay(120);
            Require(view.Ratio > 1, "Zoom in");
            Click(editor,"EditFit");
            Click(editor,"EditCopy");
            Require(output.SamePixels(after), "View changes never resample exported image");
            editor.Close();
            active.Remove(editor);
            Console.WriteLine("PASS compact viewport, long image, actual pixels, scrolled redaction and zoom invariance");

            var tiny = new PixelImage(42, 24, new byte[42 * 24 * 4]);
            editor = Open(tiny);
            await Task.Delay(160);
            Click(editor, "EditCopy");
            Require(output.SamePixels(tiny), "Tiny image retains pixels");
            editor.Close();
            active.Remove(editor);

            var input = new BitmapImage(new Uri(Path.Combine(dir, "general.png")));
            var sample = new FormatConvertedBitmap(input, PixelFormats.Bgra32, null, 0);
            var bytes = new byte[sample.PixelWidth * sample.PixelHeight * 4];
            sample.CopyPixels(bytes, sample.PixelWidth * 4, 0);
            var original = new PixelImage(sample.PixelWidth, sample.PixelHeight, bytes);
            editor = Open(original);
            await Task.Delay(240);
            var baseImage = Find<EditorViewport>(editor, "EditViewport").Canvas.Children.OfType<Image>().Single();
            var initial = baseImage.Source;
            Click(editor, "EditRectangle");
            Click(editor, "EditWidth2");
            await Draw(editor, new Point(644, 163), new Point(852, 215));
            Click(editor, "EditArrow");
            Click(editor, "EditWidth4");
            await Draw(editor, new Point(687, 300), new Point(735, 222));
            Click(editor, "EditText");
            var text = Find<TextBox>(editor, "EditCaption");
            await Draw(editor, new Point(700, 300), new Point(700, 300));
            text.Text = "取消这条标注";
            KeyPress(editor, Key.Escape);
            Require(text.Text.Length == 0 && editor.IsVisible, "Esc dismisses text only");
            await Draw(editor, new Point(700, 300), new Point(700, 300));
            text.Text = "选择识别语言";
            KeyPress(editor, Key.Enter);
            Require(text.Text.Length == 0, "Enter commits anchored caption");
            Require(ReferenceEquals(initial, baseImage.Source), "Vector edits leave original preview bitmap intact");
            Click(editor, "EditArrow");
            SaveVisual((FrameworkElement)editor.Content, Path.Combine(dir, "annotated.png"));
            Click(editor, "EditCopy");
            Require(!output.SamePixels(original), "Annotated copy");
            var annotated = output;
            Click(editor, "EditUndo");
            Click(editor, "EditCopy");
            Require(!output.SamePixels(annotated), "Anchored text was included");
            Click(editor,"EditRedo");
            Click(editor,"EditCopy");
            Require(output.SamePixels(annotated), "Redo restores exact annotated output");
            Click(editor, "EditColor2");
            Click(editor, "EditPen");
            await Draw(editor, new Point(200, 480), new Point(430, 480));
            Click(editor,"EditCopy");
            var ink = output.GetArgb(300, 480);
            Require((ink & 255) > ((ink >> 16) & 255), "Blue pen");
            Console.WriteLine("PASS tiny image, direct colors, cached vector preview, anchored text, Esc and Enter");
        }
        finally
        {
            foreach (var dialog in active)
            {
                if (!dialog.IsVisible) continue;
                var field = Elements(dialog).OfType<TextBox>().FirstOrDefault();
                field?.Clear();
                Click(dialog, "EditCopy");
                dialog.Close();
            }
            System.Windows.Forms.Cursor.Position = pointer;
        }
    }
}
