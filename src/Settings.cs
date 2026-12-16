using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;

namespace DshLauncher
{
    // Where things live. Normal installs never need to set anything: the defaults are right.
    // The environment variables exist for the test-suite (which runs an isolated instance next to
    // a real one) and for unusual setups.
    internal static class Settings
    {
        internal const string ProductName = "DSH Launcher";
        internal const string WindowClass = "Chrome_WidgetWin_1";
        internal const int DefaultPort = 3080;

        // How long a server may take to print its URL, and how long the browser may take to show the
        // window. A browser on a busy machine (a CI runner with a second job next to it) has been
        // seen to need more than a minute for its first window; giving up at 60 s was too soon.
        internal static readonly TimeSpan BootTimeout = ResolveBootTimeout();
        internal static readonly TimeSpan WindowTimeout = TimeSpan.FromSeconds(120);

        internal static readonly string ExeDirectory = AppDomain.CurrentDomain.BaseDirectory;
        internal static readonly string DataDirectory = ResolveDataDirectory();
        internal static readonly int Port = ResolvePort();
        internal static readonly string BaseUrl = "http://127.0.0.1:" + Port + "/";

        internal static readonly string ServerLog = Path.Combine(DataDirectory, "server.log");
        internal static readonly string ServerPreviousLog = Path.Combine(DataDirectory, "server.previous.log");
        internal static readonly string ServerPidFile = Path.Combine(DataDirectory, "server.pid");
        internal static readonly string ServerUrlFile = Path.Combine(DataDirectory, "server.url");
        internal static readonly string LauncherLog = Path.Combine(DataDirectory, "launcher.log");
        internal static readonly string DshNote = Path.Combine(DataDirectory, "dsh.txt");

        // DSH_LAUNCHER_DSH_BIN: the dsh to use when it is not found: its folder, its package.json, or
        // the script behind its dsh command.
        internal static readonly string DshBinOverride = Environment.GetEnvironmentVariable("DSH_LAUNCHER_DSH_BIN");

        // DSH_LAUNCHER_BROWSER_ARGS: more arguments for the browser that shows the window, for a
        // machine that needs one (--disable-gpu, --force-device-scale-factor=1.25). They come last,
        // so they win when they repeat one of the launcher's own.
        internal static readonly string BrowserArgs = Environment.GetEnvironmentVariable("DSH_LAUNCHER_BROWSER_ARGS");

        // Mutexes are per data directory, so two installs (or the test-suite) never see each other's.
        internal static readonly string StartupMutex = @"Local\DSHLauncher.Startup." + InstanceKey();
        internal static readonly string MonitorMutex = @"Local\DSHLauncher.Monitor." + InstanceKey();

        private static string ResolveDataDirectory()
        {
            string overrideDirectory = Environment.GetEnvironmentVariable("DSH_LAUNCHER_DATA");
            if (!string.IsNullOrEmpty(overrideDirectory)) return Path.GetFullPath(overrideDirectory);
            return Path.Combine(ExeDirectory, "data");
        }

        private static int ResolvePort()
        {
            int port;
            return int.TryParse(Environment.GetEnvironmentVariable("DSH_LAUNCHER_PORT"), out port) && port > 0 && port < 65536 ? port : DefaultPort;
        }

        // DSH_LAUNCHER_BOOT_TIMEOUT: how long a server may take to come up, in seconds. For the
        // test-suite, which has no four minutes to spare for a server that is "older than a boot".
        private static TimeSpan ResolveBootTimeout()
        {
            int seconds;
            return int.TryParse(Environment.GetEnvironmentVariable("DSH_LAUNCHER_BOOT_TIMEOUT"), out seconds) && seconds > 0
                ? TimeSpan.FromSeconds(seconds)
                : TimeSpan.FromSeconds(240);
        }

        private static string InstanceKey()
        {
            using (SHA256 hash = SHA256.Create())
            {
                byte[] digest = hash.ComputeHash(Encoding.UTF8.GetBytes(DataDirectory.ToUpperInvariant()));
                StringBuilder text = new StringBuilder();
                for (int i = 0; i < 8; i++) text.Append(digest[i].ToString("x2"));
                return text.ToString();
            }
        }
    }
}
