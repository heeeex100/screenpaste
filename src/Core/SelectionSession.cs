using System;
using System.Threading;
using System.Threading.Tasks;

namespace Dodo.Core;

public interface ITranslator
{
    Task<string> TranslateAsync(string text, CancellationToken cancellationToken);
    Task<string> TranslateOcrAsync(string text, CancellationToken cancellationToken)
        => TranslateAsync(text, cancellationToken);
}

// A session belongs to its desktop window and receives selection commands on its UI thread.
public sealed class SelectionSession(SampleFrame frame, ITranslator translator)
{
    private PixelRect selection;
    private CancellationTokenSource active;
    public bool HasSelection => selection.Width > 0 && selection.Height > 0;

    public void Clear()
    {
        active?.Cancel();
        selection = default;
    }

    public void SetSelection(int x1, int y1, int x2, int y2)
    {
        Clear();
        x1 = Math.Clamp(x1, 0, frame.Image.Width);
        x2 = Math.Clamp(x2, 0, frame.Image.Width);
        y1 = Math.Clamp(y1, 0, frame.Image.Height);
        y2 = Math.Clamp(y2, 0, frame.Image.Height);
        selection = new PixelRect(Math.Min(x1, x2), Math.Min(y1, y2),
                                  Math.Abs(x2 - x1), Math.Abs(y2 - y1));
    }

    public SelectionSnapshot Pin()
    {
        if (!HasSelection)
            throw new InvalidOperationException("请先框选样图。");
        return new SelectionSnapshot(frame.Image.Crop(selection), frame.ReadText(selection));
    }

    public async Task<string> ConfirmAsync()
    {
        if (!HasSelection)
            throw new InvalidOperationException("请先框选样图。");
        active?.Cancel();
        using var request = new CancellationTokenSource();
        active = request;
        try
        {
            string result = await translator.TranslateAsync(frame.ReadText(selection), request.Token);
            request.Token.ThrowIfCancellationRequested();
            return result;
        }
        finally
        {
            if (ReferenceEquals(active, request))
                active = null;
        }
    }
}
