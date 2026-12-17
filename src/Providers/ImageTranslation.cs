using System.Globalization;

namespace Dodo.Providers;

// Coordinates are relative to the original image, independent of preview size and screen DPI.
public sealed record ImageTextBlock(double Left, double Top, double Width, double Height, string Text);

public sealed record ImageTranslation(string Text, IReadOnlyList<ImageTextBlock> Blocks)
{
    public static ImageTranslation Parse(string response)
    {
        var lines = new List<string>();
        var blocks = new List<ImageTextBlock>();
        bool usable = true;
        var content = response.Trim();
        if (content.StartsWith("```", StringComparison.Ordinal) && content.EndsWith("```", StringComparison.Ordinal)
            && content.IndexOf('\n') is int first && first >= 0 && first + 1 < content.Length - 3)
            content = content[(first + 1)..^3].Trim();

        foreach (var raw in content.Split('\n'))
        {
            var line = raw.Trim();
            if (line.Length == 0) { lines.Add(""); continue; }
            var end = line.IndexOf("]]", StringComparison.Ordinal);
            if (!line.StartsWith("[[", StringComparison.Ordinal) || end < 2 || end > 80)
            {
                usable = false;
                lines.Add(raw.TrimEnd());
                continue;
            }
            var coordinates = line[2..end].Split(',');
            var text = line[(end + 2)..].Trim();
            if (coordinates.Length != 4 || text.Length == 0)
            {
                usable = false;
                lines.Add(line);
                continue;
            }
            lines.Add(text);
            if (!usable || blocks.Count >= 150 ||
                !Coordinate(coordinates[0], out var x) || !Coordinate(coordinates[1], out var y) ||
                !Coordinate(coordinates[2], out var right) || !Coordinate(coordinates[3], out var bottom) ||
                right <= x || bottom <= y || blocks.Any(b => x < b.Left + b.Width - 1e-8 &&
                    right > b.Left && y < b.Top + b.Height - 1e-8 && bottom > b.Top))
            {
                usable = false;
                continue;
            }
            blocks.Add(new(x, y, right - x, bottom - y, text));
        }
        return new(string.Join(Environment.NewLine, lines), usable ? blocks : []);

        static bool Coordinate(string value, out double result)
        {
            bool valid = int.TryParse(value, NumberStyles.Integer, CultureInfo.InvariantCulture, out int number);
            result = number / 1000d;
            return valid && number is >= 0 and <= 1000;
        }
    }
}
