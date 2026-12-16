using System;
using System.IO;
using System.Windows.Forms;

namespace DshLauncher
{
    internal static class Program
    {
        // exit codes
        private const int Ok = 0;
        private const int Failed = 1;

        private const string HelpText =
            "DSH Launcher starts the DeepSeek Harness web server (the npm package @deepseek-ai/dsh)\r\n" +
            "and shows it as a standalone window. Closing that window stops the server again.\r\n" +
            "\r\n" +
            "Options:\r\n" +
            "  (none)         start, or bring the open window to the front\r\n" +
            "  --quit         stop the background server and exit\r\n" +
            "  --no-dialogs   never show message boxes; errors go to data\\launcher.log\r\n" +
            "  --help         show this text\r\n" +
            "\r\n" +
            "Environment variables (normally not needed):\r\n" +
            "  DSH_LAUNCHER_PORT      server port, default 3080\r\n" +
            "  DSH_LAUNCHER_DSH_BIN   the dsh to use when it is not found: its folder, its package.json or its dsh script\r\n" +
            "  DSH_LAUNCHER_BROWSER_ARGS  more arguments for the browser window, appended to the launcher's own\r\n" +
            "  DSH_LAUNCHER_BROWSER   a browser to use: a path, or \"chrome\" or \"edge\"\r\n" +
            "  DSH_LAUNCHER_DATA      data directory, default <exe folder>\\data\r\n" +
            "  DSH_LAUNCHER_BOOT_TIMEOUT  seconds a server may take to come up, default 240 (for the test-suite)";

        [STAThread]
        private static int Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            bool dialogs = Array.IndexOf(args, "--no-dialogs") < 0;

            try { Directory.CreateDirectory(Settings.DataDirectory); } catch { }
            Log.Info("start (version " + typeof(Program).Assembly.GetName().Version + ", data " + Settings.DataDirectory + ")");

            if (Array.IndexOf(args, "--help") >= 0)
            {
                if (dialogs) ShowMessage(HelpText, MessageBoxIcon.Information);
                return Ok;
            }

            if (Array.IndexOf(args, "--quit") >= 0)
            {
                bool stopped = false;
                try
                {
                    Launcher.UnderStartupLock(delegate { stopped = Launcher.Quit(); });
                    Log.Info(stopped ? "--quit: server stopped" : "--quit: no server was running");
                }
                catch (Exception ex) { return Fail("--quit failed: " + ex.Message, dialogs); }
                return stopped ? Ok : Failed;
            }

            try
            {
                Launcher.Run();
                return Ok;
            }
            catch (LaunchCancelledException)
            {
                Log.Info("launch cancelled");
                return Ok;
            }
            catch (LauncherException ex)
            {
                return Fail(ex.Message, dialogs);
            }
            catch (Exception ex)
            {
                Log.Error(ex.ToString());
                return Fail("Unexpected error:\r\n" + ex.Message + "\r\n\r\nDetails are in the log:\r\n" + Settings.LauncherLog, dialogs);
            }
        }

        private static int Fail(string message, bool dialogs)
        {
            Log.Error(message);
            if (dialogs) ShowMessage(message, MessageBoxIcon.Error);
            return Failed;
        }

        private static void ShowMessage(string text, MessageBoxIcon icon)
        {
            try { MessageBox.Show(text, Settings.ProductName, MessageBoxButtons.OK, icon); }
            catch { }
        }
    }
}
