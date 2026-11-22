# OCR tests may only claim an empty clipboard in a dedicated test session.
Add-Type -TypeDefinition @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

public sealed class OcrTestClipboard : IDisposable {
    [DllImport("user32.dll")] static extern bool OpenClipboard(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool CloseClipboard();
    [DllImport("user32.dll")] static extern int CountClipboardFormats();
    [DllImport("user32.dll")] static extern IntPtr GetClipboardOwner();
    [DllImport("user32.dll")] static extern bool EmptyClipboard();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] static extern IntPtr SetClipboardData(uint format, IntPtr data);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalAlloc(uint flags, UIntPtr bytes);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalLock(IntPtr handle);
    [DllImport("kernel32.dll")] static extern bool GlobalUnlock(IntPtr handle);
    [DllImport("kernel32.dll")] static extern IntPtr GlobalFree(IntPtr handle);

    readonly IntPtr hwnd;
    readonly int appId;
    bool claimed;
    public OcrTestClipboard(IntPtr hwnd, int appId) {
        this.hwnd = hwnd;
        this.appId = appId;
        Open();
        try { RequireTestOrEmpty(); }
        finally { CloseClipboard(); }
    }
    void Open() {
        for (int i = 0; i < 100; i++) {
            if (OpenClipboard(hwnd)) return;
            Thread.Sleep(100);
        }
        throw new Exception("Clipboard is busy; stopped test");
    }
    void RequireTestOrEmpty() {
        if (CountClipboardFormats() == 0) return;
        uint pid;
        GetWindowThreadProcessId(GetClipboardOwner(), out pid);
        if (!claimed || (pid != appId && pid != Process.GetCurrentProcess().Id))
            throw new Exception("SKIP: nonempty clipboard; use a dedicated account with an empty clipboard");
    }
    public void SetMarker(string marker) {
        Open();
        try {
            // Check again under the same lock used to write, in case another program copied data.
            RequireTestOrEmpty();
            byte[] bytes = System.Text.Encoding.Unicode.GetBytes(marker + "\0");
            IntPtr data = GlobalAlloc(2, (UIntPtr)bytes.Length);
            if (data == IntPtr.Zero) throw new OutOfMemoryException();
            try {
                IntPtr p = GlobalLock(data);
                if (p == IntPtr.Zero) throw new Exception("Cannot lock marker buffer");
                try { Marshal.Copy(bytes, 0, p, bytes.Length); } finally { GlobalUnlock(data); }
                if (!EmptyClipboard() || SetClipboardData(13, data) == IntPtr.Zero)
                    throw new Exception("Cannot place test marker");
                data = IntPtr.Zero;
                claimed = true;
            } finally { if (data != IntPtr.Zero) GlobalFree(data); }
        } finally { CloseClipboard(); }
    }
    public void Dispose() {
        if (!claimed) return;
        Open();
        try {
            RequireTestOrEmpty();
            if (!EmptyClipboard()) throw new Exception("Cannot remove test fixture from clipboard");
        } finally { CloseClipboard(); }
    }
}
'@
