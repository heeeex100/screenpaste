using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;
using Dodo.Windows;

internal static class WindowsOcrLayoutCases
{
    public static void Run()
    {
        var cases = new[]
        {
            ("single line", new[] { (24, 24, "Read this page") }, "Read this page"),
            ("single column", new[] { (24, 24, "Read this page"), (24, 70, "Save your work"),
                (24, 116, "Check the result") }, "Read this page\nSave your work\nCheck the result"),
            ("aligned columns", new[] { (24, 24, "Read this page"), (500, 24, "Open the file"),
                (24, 70, "Save your work"), (500, 70, "Close the window") },
                "Read this page\nSave your work\nOpen the file\nClose the window"),
            ("staggered columns", new[] { (24, 24, "Read this page"), (500, 44, "Open the file"),
                (24, 70, "Save your work"), (500, 90, "Close the window") },
                "Read this page\nSave your work\nOpen the file\nClose the window"),
            ("heading and columns", new[] { (24, 12, "Read the complete instructions before you open the file"),
                (24, 70, "Read this page"), (500, 70, "Open the file"),
                (24, 116, "Save your work"), (500, 116, "Close the window") },
                "Read the complete instructions before you open the file\nRead this page\nSave your work\nOpen the file\nClose the window"),
        };

        var recognizer = new WindowsOcr();
        if (!WindowsOcr.GetAvailableLanguages().Contains(OcrLanguage.English))
        {
            Console.WriteLine("Windows OCR layout skipped: English language pack unavailable.");
            return;
        }

        foreach (var (name, drawing, expected) in cases)
        {
            PixelImage image = Draw(drawing);
            foreach (OcrLanguage language in new[] { OcrLanguage.English, OcrLanguage.Automatic })
            {
                string actual = recognizer.RecognizeAsync(image, language, CancellationToken.None).GetAwaiter().GetResult();
                if (actual != expected)
                    throw new InvalidOperationException($"Windows OCR {name} ({language}) expected [{expected}] but got [{actual}].");
                Console.WriteLine($"Windows OCR layout passed: {name} ({language}).");
            }
        }

        CheckPinWordBounds(recognizer);
    }

    private static void CheckPinWordBounds(WindowsOcr recognizer)
    {
        var words = new[] { (25, 24, "Read"), (105, 24, "this"), (185, 24, "page"),
            (25, 90, "Save"), (105, 90, "your"), (185, 90, "work") };
        var image = Draw(words);
        var result = recognizer.RecognizeLayoutAsync(image, OcrLanguage.English, CancellationToken.None)
            .GetAwaiter().GetResult();
        if (result.Text.Replace("\r\n", "\n") != "Read this page\nSave your work")
            throw new InvalidOperationException($"PT01 expected two readable lines, got [{result.Text}].");
        if (result.Spans.Count != words.Length)
            throw new InvalidOperationException($"PT01 expected {words.Length} recognized words, got {result.Spans.Count}.");

        foreach (var (word, span) in words.Zip(result.Spans))
        {
            if (result.Text.Substring(span.Start, span.Length) != word.Item3 ||
                Math.Abs(span.X - word.Item1) > 6 ||
                span.Y < word.Item2 || span.Y + span.Height > word.Item2 + 40 ||
                span.Width <= 0 || span.Width >= 80 || span.Height <= 0)
            {
                throw new InvalidOperationException($"PT01 expected {word} in source pixels, got {span}.");
            }
        }

        var first = result.Spans[1];
        var last = result.Spans[4];
        var selection = result.Text[first.Start..(last.Start + last.Length)].Replace("\r\n", "\n");
        if (selection != "this page\nSave your")
            throw new InvalidOperationException($"PT01 selected text offsets produced [{selection}].");
        Console.WriteLine("PASS PT01 Windows OCR source pixel rectangles and selected source text offsets.");
    }

    internal static readonly string[] FolderNames =
        ["cs", "de", "es", "fr", "it", "ja", "ko", "pl", "pt-BR", "ru", "tr", "zh-Hans", "zh-Hant"];
    internal static readonly int[] FolderRowCenters = [48, 99, 150, 201, 252, 303, 354, 405, 456, 507, 558, 609, 660];

    internal static void RunBanner(string path)
    {
        using var input = File.OpenRead(path);
        var decoder = BitmapDecoder.Create(input, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        var image = new FormatConvertedBitmap(decoder.Frames[0], PixelFormats.Bgra32, null, 0);
        var bounds = new System.Windows.Int32Rect(41, 42, 1327, 219);
        var pixels = new byte[bounds.Width * bounds.Height * 4];
        image.CopyPixels(bounds, pixels, bounds.Width * 4, 0);
        var region = new PixelImage(bounds.Width, bounds.Height, pixels);
        foreach (var language in new[] { OcrLanguage.Automatic, OcrLanguage.English, OcrLanguage.Chinese })
        {
            if (language != OcrLanguage.Automatic && !WindowsOcr.GetAvailableLanguages().Contains(language)) continue;
            var result = new WindowsOcr().RecognizeLayoutAsync(region, language, default).GetAwaiter().GetResult();
            Console.WriteLine($"{language}: {result.Text}");
            if (language == OcrLanguage.Automatic && WindowsOcr.GetAvailableLanguages().Contains(OcrLanguage.English))
            {
                if (!result.Text.Contains("updated to version V4.1-Flash-1017") ||
                    !result.Text.Contains("tasks to be") || !result.Text.Contains("fetch.") ||
                    result.Text.Contains('令') || result.Text.Contains('分') ||
                    !result.Spans.Any(s => result.Text.Substring(s.Start, s.Length).Contains("fetch")))
                    throw new Exception("Banner OCR text and selectable word bounds must use the same English candidate");
            }
        }
    }

    internal static PixelImage LoadFolderScreenshot(string path)
    {
        using var input = File.OpenRead(path);
        var decoder = BitmapDecoder.Create(input, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        var image = new FormatConvertedBitmap(decoder.Frames[0], PixelFormats.Bgra32, null, 0);
        if (image.PixelWidth != 1399 || image.PixelHeight != 681)
            throw new ArgumentException("Expected the 1399x681 reference folder screenshot.", nameof(path));
        var pixels = new byte[image.PixelWidth * image.PixelHeight * 4];
        image.CopyPixels(pixels, image.PixelWidth * 4, 0);
        return new PixelImage(image.PixelWidth, image.PixelHeight, pixels);
    }

    internal static void RunFolderIconOcr(string path, bool baseline)
    {
        var source = LoadFolderScreenshot(path);
        var ocr = new WindowsOcr();
        foreach (bool light in new[] { false, true })
        {
            var image = source;
            if (light)
            {
                var pixels = source.CopyPixels();
                for (var pixel = 0; pixel < pixels.Length; pixel += 4)
                {
                    if (Math.Abs(pixels[pixel] - pixels[pixel + 1]) > 18 ||
                        Math.Abs(pixels[pixel + 1] - pixels[pixel + 2]) > 18) continue;
                    for (var channel = 0; channel < 3; channel++)
                        pixels[pixel + channel] = (byte)(255 - pixels[pixel + channel]);
                }
                image = new PixelImage(source.Width, source.Height, pixels);
            }

            var column = Read(image.Crop(new PixelRect(14, 25, 142, 656)));
            int singleCount = 0, columnCount = 0, iconSpans = 0;
            foreach (var (name, y) in FolderNames.Zip(FolderRowCenters))
            {
                var row = Read(image.Crop(new PixelRect(14, y - 13, 142, 26)));
                var nameBoxes = FolderSpans(row, 13, 37, 142);
                var singleName = SpanText(row, nameBoxes);
                var columnName = SpanText(column, FolderSpans(column, y - 25, 37, 142));
                singleCount += singleName == name && row.Text == name ? 1 : 0;
                columnCount += columnName == name ? 1 : 0;
                iconSpans += FolderSpans(row, 13, 0, 36).Length + FolderSpans(column, y - 25, 0, 36).Length;
                Console.WriteLine($"{(light ? "light" : "original")} {name}: row [{row.Text}], name [{singleName}], column [{columnName}]");
            }
            Console.WriteLine($"FN01/FN03 {(light ? "light" : "original")}: row {singleCount}/13, column {columnCount}/13, icon boxes {iconSpans}.");
            if (!baseline && (singleCount != 13 || columnCount != 13 || iconSpans != 0))
                throw new InvalidOperationException("Icon-inclusive OCR omitted or misread a name, or recognized the icon as text.");
        }

        RecognizedTextLayout Read(PixelImage image) => ocr.RecognizeLayoutAsync(image, CancellationToken.None).GetAwaiter().GetResult();
    }

    internal static void RunFolderScale(string path, bool baseline)
    {
        var original = LoadFolderScreenshot(path);
        var source = BitmapSource.Create(original.Width, original.Height, 96, 96, PixelFormats.Bgra32, null,
            original.CopyPixels(), original.Width * 4);
        var ocr = new WindowsOcr();
        foreach (double scale in new[] { 1.75, 2.0 })
        {
            var scaled = new TransformedBitmap(source, new ScaleTransform(scale, scale));
            var bytes = new byte[scaled.PixelWidth * scaled.PixelHeight * 4];
            scaled.CopyPixels(bytes, scaled.PixelWidth * 4, 0);
            var image = new PixelImage(scaled.PixelWidth, scaled.PixelHeight, bytes);
            int At(double value) => (int)Math.Round(value * scale);
            var full = Read(image);
            var crop = new PixelRect(At(51), At(25), At(105), Math.Min(At(656), image.Height - At(25)));
            var names = Read(image.Crop(crop));
            string RowText(RecognizedTextLayout layout, int y, int left, int right) =>
                SpanText(layout, layout.Spans.Where(span => Math.Abs(span.Y + span.Height / 2 - y) <= At(15) &&
                    span.X + span.Width / 2 >= left && span.X + span.Width / 2 <= right).OrderBy(span => span.Start).ToArray());
            int fullNames = 0, columnNames = 0, dates = 0, types = 0;
            foreach (var (row, expected) in FolderRowCenters.Zip(FolderNames))
            {
                var fullText = RowText(full, At(row), At(51), At(155));
                var columnText = RowText(names, At(row) - crop.Y, 0, crop.Width);
                fullNames += fullText == expected ? 1 : 0;
                columnNames += columnText == expected ? 1 : 0;
                dates += RowText(full, At(row), At(465), At(650)).Replace(" ", "").Replace('：', ':') == "2026/11/309:53" ? 1 : 0;
                types += RowText(full, At(row), At(715), At(805)) == "文件夹" ? 1 : 0;
                if (fullText != expected || columnText != expected)
                    Console.WriteLine($"{scale}x [{expected}]: full [{fullText}], column [{columnText}]");
            }
            bool validGeometry = full.Spans.All(span => span.X >= 0 && span.Y >= 0 && span.Width > 0 && span.Height > 0 &&
                span.X + span.Width <= image.Width + .001 && span.Y + span.Height <= image.Height + .001);
            Console.WriteLine($"FT03 {scale}x {image.Width}x{image.Height}: full {fullNames}/13, column {columnNames}/13, " +
                $"dates {dates}/13, types {types}/13, source bounds={validGeometry}.");
            if (!baseline && (fullNames != 13 || columnNames != 13 || dates != 13 || types != 13 || !validGeometry))
                throw new InvalidOperationException("Scaled screenshot lost an expected name, date, type or source bounds.");
        }

        RecognizedTextLayout Read(PixelImage input) => ocr.RecognizeLayoutAsync(input, CancellationToken.None)
            .GetAwaiter().GetResult();
    }

    internal static void RunMixedShortLabels(bool baseline)
    {
        var ocr = new WindowsOcr();
        foreach (bool dark in new[] { false, true })
        {
            const int width = 720, height = 240;
            var visual = new DrawingVisual();
            using (var dc = visual.RenderOpen())
            {
                dc.DrawRectangle(dark ? Brushes.Black : Brushes.White, null, new Rect(0, 0, width, height));
                var foreground = dark ? Brushes.White : Brushes.Black;
                foreach (var (text, x, y, size) in new[]
                {
                    ("Read these notes before saving your changes.", 30, 17, 23),
                    ("Fit", 30, 91, 16), ("保存", 210, 91, 16), ("OK", 390, 91, 16), ("文", 560, 91, 16),
                    ("Your settings will be applied automatically.", 30, 165, 23)
                })
                    dc.DrawText(new FormattedText(text, CultureInfo.GetCultureInfo("en-US"), FlowDirection.LeftToRight,
                        new Typeface("Segoe UI"), size, foreground, 1), new Point(x, y));
                dc.DrawRoundedRectangle(Brushes.Gold, null, new Rect(670, 89, 24, 17), 3, 3);
            }
            var image = RenderPixels(visual, width, height);
            var result = ocr.RecognizeLayoutAsync(image, CancellationToken.None).GetAwaiter().GetResult();
            var labels = new[] { ("Fit", 22, 80), ("保存", 201, 268), ("OK", 380, 440), ("文", 550, 605) };
            foreach (var (label, left, right) in labels)
                Console.WriteLine($"FT05 {(dark ? "dark" : "light")} [{label}] -> [{SpanText(result, FolderSpans(result, 102, left, right))}]");
            var first = SpanText(result, FolderSpans(result, 31, 20, 650));
            var second = SpanText(result, FolderSpans(result, 179, 20, 650));
            Console.WriteLine($"FT05 paragraphs [{first}] / [{second}], icon boxes {FolderSpans(result, 100, 665, 708).Length}");
            if (!baseline && (SpanText(result, FolderSpans(result, 102, 22, 80)) != "Fit" ||
                SpanText(result, FolderSpans(result, 102, 201, 268)) != "保存" ||
                first != "Read these notes befO re savi ng your changes." ||
                second != "Your setti ngs will be applied automatically." ||
                FolderSpans(result, 100, 665, 708).Length != 0))
                throw new InvalidOperationException("Mixed-label OCR missed the short labels or altered baseline ordinary text and icon behavior.");
        }
    }

    internal static void RunFolderScreenshot(string path, bool baseline)
    {
        var image = LoadFolderScreenshot(path);
        var ocr = new WindowsOcr();
        RecognizedTextLayout Analyze(PixelImage input)
        {
            var result = ocr.RecognizeLayoutAsync(input, CancellationToken.None).GetAwaiter().GetResult();
            foreach (var span in result.Spans)
            {
                if (span.Start < 0 || span.Length <= 0 || span.Start > result.Text.Length - span.Length)
                    throw new InvalidOperationException("Folder OCR span escapes source text.");
                if (span.X < 0 || span.Y < 0 || span.Width <= 0 || span.Height <= 0 ||
                    span.X + span.Width > input.Width + 0.001 || span.Y + span.Height > input.Height + 0.001)
                    throw new InvalidOperationException("Folder OCR span escapes source pixels.");
            }
            return result;
        }

        var timer = Stopwatch.StartNew();
        var full = Analyze(image);
        timer.Stop();
        Console.WriteLine($"Full image first call: {timer.ElapsedMilliseconds} ms");
        var names = Analyze(image.Crop(new PixelRect(51, 25, 105, 656)));
        Console.WriteLine("Full OCR reading order:\n" + full.Text);
        Console.WriteLine("Name-column OCR reading order:\n" + names.Text);
        Console.WriteLine("Row | full name | full date | full type | column name | standalone name | full name boxes (x,y,w,h)");
        int fullMatches = 0, columnMatches = 0, singleMatches = 0, exactDates = 0, dateValues = 0, types = 0, iconSpans = 0;
        foreach (var (name, center) in FolderNames.Zip(FolderRowCenters))
        {
            var row = Analyze(image.Crop(new PixelRect(51, center - 15, 105, 30)));
            var nameSpans = FolderSpans(full, center, 51, 155);
            var fullName = SpanText(full, nameSpans);
            var dateSpans = FolderSpans(full, center, 465, 650);
            var date = dateSpans.Length == 0 ? string.Empty :
                full.Text[dateSpans.Min(span => span.Start)..dateSpans.Max(span => span.Start + span.Length)];
            var type = SpanText(full, FolderSpans(full, center, 715, 805));
            var column = SpanText(names, FolderSpans(names, center - 25, 0, 105));
            if (fullName == name) fullMatches++;
            if (column == name) columnMatches++;
            if (row.Text == name) singleMatches++;
            if (date == "2026/11/30 9:53") exactDates++;
            if (date.Replace(" ", string.Empty).Replace('：', ':') == "2026/11/309:53") dateValues++;
            if (type == "文件夹") types++;
            iconSpans += FolderSpans(full, center, 15, 48).Length;
            Console.WriteLine($"{name} | {fullName} | {date} | {type} | {column} | {row.Text} | " +
                string.Join(" ", nameSpans.Select(span => $"({span.X:0.##},{span.Y:0.##},{span.Width:0.##},{span.Height:0.##})")));
        }

        Console.WriteLine($"Summary: full {fullMatches}/13, name column {columnMatches}/13, single {singleMatches}/13, " +
            $"exact dates {exactDates}/13, date values {dateValues}/13, types {types}/13, false icon spans {iconSpans}");
        int adjacentNames = 0;
        for (int row = 0; row < FolderNames.Length - 1; row++)
        {
            var first = FolderSpans(full, FolderRowCenters[row], 51, 155);
            var last = FolderSpans(full, FolderRowCenters[row + 1], 51, 155);
            if (first.Length > 0 && last.Length > 0 && last[^1].Start >= first[0].Start &&
                full.Text[first[0].Start..(last[^1].Start + last[^1].Length)] == FolderNames[row] + "\n" + FolderNames[row + 1])
                adjacentNames++;
        }
        Console.WriteLine($"Exact adjacent full-image name ranges without other columns: {adjacentNames}/12.");
        var columnOrder = new[] { (Name: "name", Left: 51, Right: 155), (Name: "date", Left: 465, Right: 650),
                (Name: "type", Left: 715, Right: 805) }
            .Select(column => (column.Name, Start: FolderRowCenters.SelectMany(y => FolderSpans(full, y, column.Left, column.Right))
                .Select(span => span.Start).DefaultIfEmpty(int.MaxValue).Min()))
            .Where(column => column.Start != int.MaxValue).OrderBy(column => column.Start)
            .Select(column => column.Name);
        Console.WriteLine("Full-image first column occurrences: " + string.Join(" → ", columnOrder));
        timer.Restart();
        var repeated = Analyze(image);
        timer.Stop();
        Console.WriteLine($"Full image repeated call: {timer.ElapsedMilliseconds} ms");
        if (repeated.Text != full.Text || !repeated.Spans.SequenceEqual(full.Spans))
            throw new InvalidOperationException("Repeated folder screenshot OCR changed text or source spans.");
        if (!baseline && (fullMatches != FolderNames.Length || columnMatches != FolderNames.Length ||
            singleMatches != FolderNames.Length || adjacentNames != FolderNames.Length - 1 ||
            iconSpans != 0 || exactDates != FolderNames.Length || types != FolderNames.Length))
            throw new InvalidOperationException("Folder screenshot OCR did not preserve all names, ranges, types and exact date strings.");
    }

    internal static void RunFolderControl()
    {
        string[] labels = ["sv", "nl", "fi", "ro", "uk", "en-GB"];
        const int width = 780, height = 360;
        var visual = new DrawingVisual();
        using (var context = visual.RenderOpen())
        {
            context.DrawRectangle(Brushes.Black, null, new Rect(0, 0, width, height));
            for (var index = 0; index < labels.Length; index++)
            {
                int y = 42 + 51 * index;
                context.DrawRoundedRectangle(Brushes.DarkGoldenrod, null, new Rect(88, y - 8, 12, 10), 2, 2);
                context.DrawRoundedRectangle(Brushes.Goldenrod, null, new Rect(88, y - 5, 24, 11), 2, 2);
                foreach (var (x, text) in new[] { (132, labels[index]), (390, "文件夹"), (530, "2031/7/12 16:48") })
                {
                    context.DrawText(new FormattedText(text, CultureInfo.GetCultureInfo("en-US"),
                        FlowDirection.LeftToRight, new Typeface("Segoe UI"), 19, Brushes.White, 1),
                        new Point(x, y - 11));
                }
            }
        }
        var image = RenderPixels(visual, width, height);
        var layout = new WindowsOcr().RecognizeLayoutAsync(image, CancellationToken.None).GetAwaiter().GetResult();
        int names = 0, types = 0, dates = 0, iconSpans = 0;
        for (var index = 0; index < labels.Length; index++)
        {
            int center = 42 + 51 * index;
            var name = SpanText(layout, FolderSpans(layout, center, 126, 220));
            var type = SpanText(layout, FolderSpans(layout, center, 384, 462));
            var date = SpanText(layout, FolderSpans(layout, center, 520, 718));
            names += name == labels[index] ? 1 : 0;
            types += type == "文件夹" ? 1 : 0;
            dates += date.Replace(" ", string.Empty).Replace('：', ':') == "2031/7/1216:48" ? 1 : 0;
            iconSpans += FolderSpans(layout, center, 85, 118).Length;
            Console.WriteLine($"{labels[index]} | {name} | {type} | {date}");
        }
        Console.WriteLine($"Shifted synthetic control: names {names}/{labels.Length}, types {types}/{labels.Length}, " +
            $"date values {dates}/{labels.Length}, false icon spans {iconSpans}.");
    }

    internal static RecognizedTextSpan[] FolderSpans(RecognizedTextLayout layout, int centerY, int left, int right) =>
        layout.Spans.Where(span => Math.Abs(span.Y + span.Height / 2 - centerY) <= 15 &&
            span.X + span.Width / 2 >= left && span.X + span.Width / 2 <= right)
            .OrderBy(span => span.X).ToArray();

    private static string SpanText(RecognizedTextLayout layout, RecognizedTextSpan[] spans) =>
        spans.Length > 0 ? layout.Text[spans[0].Start..(spans[^1].Start + spans[^1].Length)] : string.Empty;

    internal static void RunShortText(bool baseline, bool automatic)
    {
        var recognizer = new WindowsOcr();
        var languages = WindowsOcr.GetAvailableLanguages();
        Console.WriteLine($"Native OCR languages: {string.Join(", ", languages)}. Mode: {(automatic ? "Automatic" : "Specified language")}.");
        foreach (var (language, samples) in new[]
        {
            (OcrLanguage.English, new[] { "OK", "Save now", "Fit to page" }),
            (OcrLanguage.Chinese, new[] { "文", "保存", "已保存" })
        })
        {
            if (!languages.Contains(language)) continue;
            int correct = 0, misread = 0, empty = 0, wordless = 0;
            foreach (var sample in samples)
            foreach (var fontSize in new[] { 10, 12, 16 })
            foreach (var padding in new[] { 0, 8 })
            {
                var image = DrawShortText(sample, fontSize, padding);
                var result = recognizer.RecognizeLayoutAsync(image, automatic ? OcrLanguage.Automatic : language,
                    CancellationToken.None).GetAwaiter().GetResult();
                Console.WriteLine($"{language} [{sample}] {fontSize}px padding={padding}: " +
                    $"{image.Width}x{image.Height} -> [{result.Text}] ({result.Spans.Count}) " +
                    string.Join(" ", result.Spans.Select(span => $"({span.X:0.##},{span.Y:0.##},{span.Width:0.##},{span.Height:0.##})")));
                if (result.Text.Length == 0) empty++;
                else if (result.Text != sample) misread++;
                else if (result.Spans.Count > 0) correct++;
                else wordless++;
                if (!baseline && result.Spans.Any(span => span.X < 0 || span.Y < 0 ||
                    span.X + span.Width > image.Width + 0.001 || span.Y + span.Height > image.Height + 0.001))
                    throw new InvalidOperationException("Short OCR span escapes source image");
            }

            Console.WriteLine($"Summary {language}: {correct} exact with spans, {misread} misread, {empty} blank results, {wordless} exact without spans.");
        }

        var rectangles = new DrawingVisual();
        using (var context = rectangles.RenderOpen())
        {
            context.DrawRectangle(Brushes.SteelBlue, null, new Rect(0, 0, 32, 16));
            context.DrawRectangle(Brushes.LightBlue, null, new Rect(0, 0, 16, 8));
            context.DrawRectangle(Brushes.Coral, null, new Rect(21, 8, 11, 8));
        }
        var folder = new DrawingVisual();
        using (var context = folder.RenderOpen())
        {
            context.DrawRectangle(Brushes.White, null, new Rect(0, 0, 28, 20));
            context.DrawRoundedRectangle(Brushes.DarkGoldenrod, null, new Rect(2, 4, 12, 10), 2, 2);
            context.DrawRoundedRectangle(Brushes.Goldenrod, null, new Rect(2, 7, 24, 11), 2, 2);
        }
        foreach (var (name, input) in new[]
        {
            ("blank white", Draw([(1, 1, " ")], width: 20, height: 12)),
            ("nontext color blocks", RenderPixels(rectangles, 32, 16)),
            ("folder icon", RenderPixels(folder, 28, 20)),
            ("normal-size English", Draw([(24, 24, "Read this page"), (24, 70, "Save your work")]))
        })
        {
            var result = recognizer.RecognizeLayoutAsync(input, CancellationToken.None).GetAwaiter().GetResult();
            Console.WriteLine($"Control {name}: [{result.Text}] ({result.Spans.Count})");
            if (name == "normal-size English" ? result.Text != "Read this page\nSave your work" || result.Spans.Count != 6
                : result.Text.Length != 0 || result.Spans.Count != 0)
                throw new InvalidOperationException($"Short-text OCR control failed: {name}");
        }
    }

    internal static PixelImage DrawShortText(string text, int fontSize, int padding)
    {
        var source = Draw([(16, 16, text)], 200, 64, fontSize);
        var bytes = source.CopyPixels();
        int left = source.Width, top = source.Height, right = -1, bottom = -1;
        for (int y = 0; y < source.Height; y++)
        for (int x = 0; x < source.Width; x++)
        {
            var index = (y * source.Width + x) * 4;
            if (bytes[index] == 255) continue;
            left = Math.Min(left, x);
            right = Math.Max(right, x);
            top = Math.Min(top, y);
            bottom = Math.Max(bottom, y);
        }
        return source.Crop(new PixelRect(left - padding, top - padding, right - left + 1 + 2 * padding, bottom - top + 1 + 2 * padding));
    }

    internal static PixelImage Draw((int X, int Y, string Text)[] drawing, int width = 900, int height = 180, double fontSize = 30)
    {
        var visual = new DrawingVisual();
        using (DrawingContext context = visual.RenderOpen())
        {
            context.DrawRectangle(Brushes.White, null, new Rect(0, 0, width, height));
            foreach (var (x, y, text) in drawing)
            {
                context.DrawText(new FormattedText(text, CultureInfo.GetCultureInfo("en-US"), FlowDirection.LeftToRight,
                    new Typeface("Segoe UI"), fontSize, Brushes.Black, 1), new Point(x, y));
            }
        }
        return RenderPixels(visual, width, height);
    }

    private static PixelImage RenderPixels(DrawingVisual visual, int width, int height)
    {
        var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        var pixels = new byte[width * height * 4];
        bitmap.CopyPixels(pixels, width * 4, 0);
        return new PixelImage(width, height, pixels);
    }
}
