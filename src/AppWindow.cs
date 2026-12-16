using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Management;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace DshLauncher
{
    // The app window: a Chrome/Edge window in app mode (no address bar) with a profile of its own.
    internal static partial class Launcher
    {
        private static void OpenWindow(string url)
        {
            if (BrowserExe == null)
            {
                // A plain tab: it gets the same launch URL, but the launcher cannot see when it closes.
                Log.Info("neither Chrome nor Edge was found; opening " + Log.HideToken(url) + " in the default browser, which is not watched");
                Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
                return;
            }
            PrepareBrowserProfile();
            string arguments = "--user-data-dir=\"" + BrowserProfileDir + "\" --app=" + url +
                               " --no-first-run --no-default-browser-check --disable-features=Translate" +
                               // Closing the window must close the browser: Edge otherwise keeps a
                               // background process with the profile alive, which a relaunch then meets.
                               " --disable-background-mode";
            if (!string.IsNullOrEmpty(Settings.BrowserArgs)) arguments += " " + Settings.BrowserArgs;
            Log.Info("opening the app window: " + BrowserExe + " " + Log.HideToken(arguments));
            Process.Start(new ProcessStartInfo(BrowserExe, arguments) { UseShellExecute = false, CreateNoWindow = true });
        }

        // The window profile is private to this app. Keep the browser from offering to translate the UI,
        // and from asking to restore pages after Windows ended it without a clean exit.
        private static void PrepareBrowserProfile()
        {
            try
            {
                HashSet<uint> inUse = TryScanBrowserProcesses();
                if (inUse == null || inUse.Count > 0) return;      // in use by a running instance, or unknown: leave it alone
                string preferences = Path.Combine(BrowserProfileDir, "Default", "Preferences");
                if (!File.Exists(preferences))
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(preferences));
                    File.WriteAllText(preferences, "{\"translate\":{\"enabled\":false},\"background_mode\":{\"enabled\":false}}");
                    return;
                }
                string text = File.ReadAllText(preferences);
                string patched = Regex.Replace(text, "\"exit_type\"\\s*:\\s*\"[^\"]*\"", "\"exit_type\":\"Normal\"");
                patched = Regex.Replace(patched, "\"exited_cleanly\"\\s*:\\s*(true|false)", "\"exited_cleanly\":true");
                if (patched != text) File.WriteAllText(preferences, patched);
            }
            catch (Exception ex) { Log.Info("could not prepare the browser profile: " + ex.Message); }
        }

        // Runs until every app window is gone, then stops the server that belongs to the app.
        private static void WatchWindow()
        {
            if (BrowserExe == null) return;                            // a plain browser tab cannot be watched

            bool startedOver = false;
            if (adoptedWindow)
            {
                adoptedWindow = false;
                // This launch adopted a window that may have been closing: give it a moment to
                // prove it is staying. If it closes after all, open a window of our own (once),
                // rather than leave the user who clicked the icon again with nothing.
                DateTime settled = DateTime.UtcNow.AddSeconds(4);
                while (DateTime.UtcNow < settled)
                {
                    HashSet<uint> pids = ScanBrowserProcessesWithRetry();
                    if (pids == null) continue;                        // could not look: nothing is known about the window yet
                    if (FindAppWindows(pids).Count == 0)
                    {
                        Log.Info("the window that was adopted closed after all; starting over");
                        try { UnderStartupLock(delegate { StartOrShow(); }); }
                        catch { StopOwnedServer(); throw; }          // never a server with no window behind it
                        startedOver = true;
                        break;
                    }
                    Thread.Sleep(400);
                }
                if (!startedOver)
                {
                    Log.Info("another launcher instance is already watching the window");
                    return;
                }
            }

            bool acquired;
            using (Mutex monitor = new Mutex(true, Settings.MonitorMutex, out acquired))
            {
                if (!acquired && startedOver)
                {
                    // The instance whose window closed is on its way out too; give it a moment to
                    // finish, so that this one does not leave the new window without a watcher.
                    try { acquired = monitor.WaitOne(TimeSpan.FromSeconds(15)); }
                    catch (AbandonedMutexException) { acquired = true; }
                }
                if (!acquired) { Log.Info("another launcher instance is already watching the window"); return; }
                try
                {
                    Log.Info("watching the app window");
                    HashSet<uint> pids = new HashSet<uint>();
                    // Seen already, unless this launch gave up waiting for it: a window that is gone on
                    // the first look here was closed in between.
                    bool seenWindow = windowSeen;
                    int closedPolls = 0;
                    DateTime started = DateTime.UtcNow;
                    while (true)
                    {
                        List<IntPtr> windows = FindAppWindows(pids);
                        if (windows.Count == 0)
                        {
                            HashSet<uint> scanned = ScanBrowserProcessesWithRetry();   // catch a browser process that appeared later
                            if (scanned == null) { Thread.Sleep(2000); continue; }    // could not look: this poll says nothing
                            pids = scanned;
                            windows = FindAppWindows(pids);
                        }

                        if (windows.Count > 0)
                        {
                            seenWindow = true;
                            closedPolls = 0;
                        }
                        else if (seenWindow)
                        {
                            closedPolls++;
                            if (closedPolls >= 2 && ConfirmClosedAndStop()) return;
                        }
                        else if (DateTime.UtcNow - started > Settings.WindowTimeout)
                        {
                            Log.Info("no app window appeared; leaving the server running");
                            return;
                        }
                        Thread.Sleep(2000);
                    }
                }
                finally { monitor.ReleaseMutex(); }
            }
        }

        // The window has been gone for two polls. Look once more while no other launcher instance can
        // be opening a window, and only then stop the server. Returns true when nothing is left to watch.
        private static bool ConfirmClosedAndStop()
        {
            bool closed = false;
            try
            {
                UnderStartupLock(delegate
                {
                    HashSet<uint> pids = ScanBrowserProcessesWithRetry();
                    if (pids == null) return;                           // could not look: keep watching, look again later
                    if (FindAppWindows(pids).Count > 0)
                    {
                        Log.Info("the app window was reopened; keeping the server");
                        return;
                    }
                    closed = true;
                    int pid = ManagedServerPid();
                    if (pid != 0)
                    {
                        Log.Info("app window closed");
                        StopServer(pid);
                    }
                    else
                    {
                        Log.Info("app window closed (no launcher-managed server was running)");
                        TryDelete(Settings.ServerPidFile);
                        TryDelete(Settings.ServerUrlFile);
                    }
                });
            }
            catch (Exception ex) { Log.Info("could not confirm the close yet: " + ex.Message); }
            return closed;
        }

        // What the last process scan that could not read the process list said, or null once one has
        // worked again. The launcher keeps looking for as long as the list stays unreadable, so the
        // failure goes into the log once, not on every poll.
        private static string scanFailure;

        // Browser processes (and their helpers) that were started with this install's profile directory,
        // or null when the process list could not be read. A failed scan says nothing and must never be
        // taken for "no window": stopping the server aborts whatever the app is running.
        private static HashSet<uint> TryScanBrowserProcesses()
        {
            if (BrowserExe == null || BrowserProfileDir == null) return new HashSet<uint>();
            try
            {
                HashSet<uint> pids = new HashSet<uint>();
                using (ManagementObjectSearcher searcher = new ManagementObjectSearcher(
                    "SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name='" + Path.GetFileName(BrowserExe) + "'"))
                using (ManagementObjectCollection found = searcher.Get())
                {
                    foreach (ManagementObject item in found)
                    {
                        string commandLine = item["CommandLine"] as string;
                        if (string.IsNullOrEmpty(commandLine)) continue;
                        if (commandLine.IndexOf(BrowserProfileDir, StringComparison.OrdinalIgnoreCase) < 0) continue;
                        pids.Add(Convert.ToUInt32(item["ProcessId"]));
                    }
                }
                scanFailure = null;
                return pids;
            }
            catch (Exception ex)
            {
                if (scanFailure != ex.Message) { scanFailure = ex.Message; Log.Info("process scan failed: " + ex.Message); }
                return null;
            }
        }

        // The same with a few retries; still null when the process list could not be read at all.
        private static HashSet<uint> ScanBrowserProcessesWithRetry()
        {
            for (int attempt = 1; ; attempt++)
            {
                HashSet<uint> pids = TryScanBrowserProcesses();
                if (pids != null || attempt >= 3) return pids;
                Thread.Sleep(1000);
            }
        }

        // The same with "could not read" folded into "none", for callers that only look again afterwards.
        private static HashSet<uint> ScanBrowserProcesses()
        {
            HashSet<uint> pids = TryScanBrowserProcesses();
            return pids ?? new HashSet<uint>();
        }

        // Visible top-level windows of those processes that are the app window (not a permission prompt
        // or tooltip), minimized ones included. Largest first, minimized ones first of all.
        private static List<IntPtr> FindAppWindows(HashSet<uint> pids)
        {
            List<KeyValuePair<long, IntPtr>> found = new List<KeyValuePair<long, IntPtr>>();
            if (pids.Count > 0)
            {
                NativeMethods.EnumWindows(delegate(IntPtr hwnd, IntPtr state)
                {
                    uint pid;
                    NativeMethods.GetWindowThreadProcessId(hwnd, out pid);
                    if (!pids.Contains(pid) || !NativeMethods.IsWindowVisible(hwnd)) return true;
                    NativeMethods.RECT rect;
                    if (!NativeMethods.GetWindowRect(hwnd, out rect)) return true;
                    long width = rect.Right - rect.Left;
                    long height = rect.Bottom - rect.Top;
                    // A minimized window reports the size of its taskbar button, but the app is open as
                    // far as the user is concerned, so it must not be mistaken for closed.
                    bool minimized = NativeMethods.IsIconic(hwnd);
                    if (!minimized && (width < 300 || height < 150)) return true;
                    StringBuilder name = new StringBuilder(128);
                    NativeMethods.GetClassName(hwnd, name, name.Capacity);
                    if (name.ToString() != Settings.WindowClass) return true;
                    // largest first; a minimized window goes before any visible one, so that bringing
                    // the app forward restores it rather than raises a dialog that happens to be open
                    // next to it
                    found.Add(new KeyValuePair<long, IntPtr>(minimized ? long.MaxValue / 2 + Math.Max(0, width * height) : width * height, hwnd));
                    return true;
                }, IntPtr.Zero);
            }
            found.Sort(delegate(KeyValuePair<long, IntPtr> a, KeyValuePair<long, IntPtr> b) { return b.Key.CompareTo(a.Key); });

            List<IntPtr> windows = new List<IntPtr>();
            foreach (KeyValuePair<long, IntPtr> entry in found) windows.Add(entry.Value);
            return windows;
        }

        private static void Activate(IntPtr hwnd)
        {
            try
            {
                if (NativeMethods.IsIconic(hwnd)) NativeMethods.ShowWindow(hwnd, NativeMethods.SW_RESTORE);
                // a process that is not in the foreground may only take it after this nudge
                NativeMethods.keybd_event(0x12, 0, 0, UIntPtr.Zero);                     // VK_MENU down
                NativeMethods.keybd_event(0x12, 0, 2, UIntPtr.Zero);                     // VK_MENU up
                NativeMethods.SetForegroundWindow(hwnd);
            }
            catch (Exception ex) { Log.Info("could not focus the window: " + ex.Message); }
        }
    }
}
