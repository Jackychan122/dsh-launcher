using System;
using System.IO;
using System.Text.RegularExpressions;

namespace DshLauncher
{
    // A small append-only log in the data directory: the first place to look when something is off.
    internal static class Log
    {
        private const long MaxBytes = 262144;

        internal static void Info(string message)
        {
            try
            {
                if (File.Exists(Settings.LauncherLog) && new FileInfo(Settings.LauncherLog).Length > MaxBytes)
                    File.WriteAllText(Settings.LauncherLog, "");
                File.AppendAllText(Settings.LauncherLog, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss ") + message + Environment.NewLine);
            }
            catch { }
        }

        internal static void Error(string message)
        {
            Info("ERROR " + message);
        }

        // The launch URL carries a token that logs into the local server; keep it out of the log.
        internal static string HideToken(string text)
        {
            return Regex.Replace(text, "token=\\S+", "token=<hidden>");
        }
    }
}
