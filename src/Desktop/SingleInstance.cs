using System;
using System.Security.Principal;
using System.Threading;
using System.Windows.Threading;

namespace Dodo.Desktop;

internal sealed class SingleInstance : IDisposable
{
    private readonly EventWaitHandle activation;
    private readonly EventWaitHandle acknowledged;
    private readonly Mutex mutex;
    private RegisteredWaitHandle? listener;

    internal SingleInstance()
    {
        using var identity = WindowsIdentity.GetCurrent();
        var name = $@"Local\Capin.{identity.User!.Value}";
        activation = new EventWaitHandle(false, EventResetMode.AutoReset, name + ".Activate");
        try
        {
            acknowledged = new EventWaitHandle(false, EventResetMode.AutoReset, name + ".Acknowledged");
            try
            {
                mutex = new Mutex(false, name + ".Instance");
            }
            catch
            {
                acknowledged.Dispose();
                throw;
            }
        }
        catch
        {
            activation.Dispose();
            throw;
        }
    }

    internal bool TryStart()
    {
        try
        {
            IsPrimary = mutex.WaitOne(0);
        }
        catch (AbandonedMutexException)
        {
            IsPrimary = true;
        }

        if (IsPrimary) return true;

        acknowledged.Reset();
        WaitHandle[] responses = [mutex, acknowledged];
        // Concurrent launches share the acknowledgment event, so retry if another launch consumes it.
        for (var attempt = 0; attempt < 40; attempt++)
        {
            activation.Set();
            try
            {
                var response = WaitHandle.WaitAny(responses, 250);
                if (response == WaitHandle.WaitTimeout) continue;
                IsPrimary = response == 0;
            }
            catch (AbandonedMutexException)
            {
                IsPrimary = true;
            }

            return IsPrimary;
        }

        return false;
    }

    private bool IsPrimary { get; set; }

    internal void Listen(Dispatcher dispatcher, Action reveal)
    {
        void RevealAndAcknowledge()
        {
            if (dispatcher.HasShutdownStarted) return;
            reveal();
            acknowledged.Set();
        }

        listener = ThreadPool.RegisterWaitForSingleObject(activation, (_, _) =>
            dispatcher.BeginInvoke(DispatcherPriority.Normal, (Action)RevealAndAcknowledge),
            null, Timeout.Infinite, executeOnlyOnce: false);
    }

    public void Dispose()
    {
        if (listener is not null)
        {
            using var stopped = new ManualResetEvent(false);
            if (listener.Unregister(stopped)) stopped.WaitOne();
        }

        if (IsPrimary) mutex.ReleaseMutex();
        mutex.Dispose();
        acknowledged.Dispose();
        activation.Dispose();
    }
}
