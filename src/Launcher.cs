using System;
using System.Collections.Generic;
using System.IO;
using System.Threading;

namespace DshLauncher
{
    // One launch: start (or adopt) the server, open the window, then watch the window.
    internal static partial class Launcher
    {
        // Set when this launch brought an already open window forward instead of opening its own:
        // that window may have been on its way out, and the user must not be left with nothing.
        private static bool adoptedWindow;

        // Set when StartOrShow ended with the app window there. The watch starts from that fact: its
        // first look takes a scan of the process list, and a window closed in that time has been
        // closed, not never appeared.
        private static bool windowSeen;

        // Everything that starts, adopts or stops the server runs while holding the startup mutex, so a
        // quick close-and-reopen can neither run two servers at once nor stop the wrong one.
        internal static void Run()
        {
            bool keepServer = false;
            UnderStartupLock(delegate
            {
                try
                {
                    StartOrShow();
                    keepServer = true;
                }
                finally
                {
                    // never leave a hidden server behind when no window was opened
                    if (!keepServer) StopOwnedServer();
                }
            });
            WatchWindow();
        }

        // --quit: stop the server a launcher instance left running. Returns whether there was one.
        internal static bool Quit()
        {
            int pid;
            if (!TryReadPid(out pid) || !IsAlive(pid) || !IsOurServer(pid)) return false;
            StopServer(pid);
            return true;
        }

        // Runs an action while no other launcher instance is starting, adopting or stopping the server.
        internal static void UnderStartupLock(Action action)
        {
            bool acquired = false;
            using (Mutex startup = new Mutex(true, Settings.StartupMutex, out acquired))
            {
                try
                {
                    if (!acquired)
                    {
                        try { acquired = startup.WaitOne(Settings.BootTimeout + Settings.WindowTimeout + TimeSpan.FromSeconds(30)); }
                        catch (AbandonedMutexException) { acquired = true; }
                        if (!acquired)
                            throw new LauncherException("Another DSH Launcher is still busy. Give it a moment and try again.");
                    }
                    action();
                }
                finally { if (acquired) startup.ReleaseMutex(); }
            }
        }

        private static void StartOrShow()
        {
            LocateDsh();
            FindBrowser();
            BrowserProfileDir = BrowserExe == null
                ? null
                : Path.Combine(Settings.DataDirectory, "browser-" + Path.GetFileNameWithoutExtension(BrowserExe));

            // Already open with a server behind it, minimized or not: bring the window forward. The
            // instance that opened it is still watching it.
            List<IntPtr> open = FindAppWindows(ScanBrowserProcessesWithRetry() ?? new HashSet<uint>());
            if (open.Count > 0 && (ManagedServerPid() != 0 || IsPortOpen()))
            {
                Log.Info("app window already open; bringing it to the front");
                Activate(open[0]);
                // That window may just have been closed and still be on screen: make sure the user is
                // not left with nothing.
                Thread.Sleep(600);
                if (FindAppWindows(ScanBrowserProcesses()).Count > 0) { adoptedWindow = true; return; }
                Log.Info("that window was on its way out; starting over");
                open.Clear();
            }
            if (open.Count > 0)
            {
                // The window is still showing a page whose server is gone. Close it and start over
                // rather than leave a dead window next to a new one.
                Log.Info("the open app window has no server behind it any more; reopening it");
                foreach (IntPtr hwnd in open) NativeMethods.PostMessage(hwnd, NativeMethods.WM_CLOSE, IntPtr.Zero, IntPtr.Zero);
                DateTime gone = DateTime.UtcNow.AddSeconds(8);
                while (FindAppWindows(ScanBrowserProcesses()).Count > 0 && DateTime.UtcNow < gone) Thread.Sleep(400);
            }

            string url;
            using (SplashForm splash = new SplashForm())
            {
                splash.Show();
                url = EnsureServer(splash);
                splash.CloseByCode();
            }
            OpenWindow(url);
            if (BrowserExe == null) return;      // opened in a plain browser tab: nothing to wait for

            // Keep the startup mutex until the window really exists: the monitor re-checks for windows
            // under that mutex before it stops the server, so that must not happen in this gap.
            DateTime appeared = DateTime.UtcNow.Add(Settings.WindowTimeout);
            while (FindAppWindows(ScanBrowserProcesses()).Count == 0)
            {
                if (DateTime.UtcNow > appeared) { Log.Info("the app window did not appear"); return; }
                Thread.Sleep(500);
            }
            windowSeen = true;
        }

        internal static void TryDelete(string path)
        {
            try { if (File.Exists(path)) File.Delete(path); } catch { }
        }
    }
}
