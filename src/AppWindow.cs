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
                if (ScanBrowserProcesses().Count > 0) return;          // in use by a running instance: leave it alone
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
                    if (FindAppWindows(ScanBrowserProcesses()).Count == 0)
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
                    bool seenWindow = false;
                    int closedPolls = 0;
                    DateTime started = DateTime.UtcNow;
                    while (true)
                    {
                        List<IntPtr> windows = FindAppWindows(pids);
                        if (windows.Count == 0)
                        {
                            pids = ScanBrowserProcesses();             // catch a browser process that appeared later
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
                    if (FindAppWindows(ScanBrowserProcesses()).Count > 0)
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

        // Browser processes (and their helpers) that were started with this install's profile directory.
        private static HashSet<uint> ScanBrowserProcesses()
        {
            HashSet<uint> pids = new HashSet<uint>();
            if (BrowserExe == null || BrowserProfileDir == null) return pids;
            try
            {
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
            }
            catch (Exception ex) { Log.Info("process scan failed: " + ex.Message); }
            return pids;
        }

        // Visible top-level windows of those processes that are big enough to be the app window (not a
        // permission prompt or tooltip). Largest first.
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
                    if (width < 300 || height < 150) return true;
                    StringBuilder name = new StringBuilder(128);
                    NativeMethods.GetClassName(hwnd, name, name.Capacity);
                    if (name.ToString() != Settings.WindowClass) return true;
                    found.Add(new KeyValuePair<long, IntPtr>(width * height, hwnd));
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
