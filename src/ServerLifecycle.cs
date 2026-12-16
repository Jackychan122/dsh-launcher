using System;
using System.Diagnostics;
using System.IO;
using System.Management;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

namespace DshLauncher
{
    // The `dsh web` process: how it is found, started, adopted, waited for and stopped.
    internal static partial class Launcher
    {
        // Set while this instance is responsible for a server it started itself.
        private static Process ServerProcess;

        // Whether `dsh web` is given --no-open. dsh has known the flag for a long time, but an
        // unknown option is a usage error, so it is not assumed: a server that dies complaining
        // about the flag is started once more without it, and that answer is kept per dsh version.
        private static bool? noOpen;
        private static readonly Regex Complaint = new Regex(@"unknown|unrecognized|unexpected|invalid|unsupported", RegexOptions.Compiled | RegexOptions.IgnoreCase);

        // Returns the URL to open once a server is serving: started here, or one that another launcher
        // instance is already starting or running.
        private static string EnsureServer(SplashForm splash)
        {
            bool portOpen = IsPortOpen();
            int pid = ManagedServerPid();
            // A launcher-managed server that is still booting, or already serving: never start a second one.
            bool adopted = pid != 0;
            DateTime started = DateTime.UtcNow;
            DateTime bootDeadline = started.Add(Settings.BootTimeout);

            if (adopted)
            {
                DateTime? processStarted = ProcessStartTime(pid);
                if (processStarted.HasValue) bootDeadline = processStarted.Value.Add(Settings.BootTimeout);
                // Only a server that is not listening can have failed to come up. One that has been up
                // for longer than a boot takes and is listening is serving (perhaps behind a window that
                // is merely minimized), so it must never be stopped as "never became ready": that
                // aborts whatever the app is running in it.
                if (bootDeadline < DateTime.UtcNow && !portOpen)
                {
                    Log.Info("the server started earlier (pid " + pid + ") never became ready; starting a new one");
                    StopServer(pid);
                    adopted = false;
                }
                else if (bootDeadline < DateTime.UtcNow)
                {
                    string ready = ReadUrlFile() ?? FindUrlInLog(processStarted ?? DateTime.MinValue.AddDays(1));
                    if (ready != null) WriteUrlFile(ready); else ready = Settings.BaseUrl;   // authenticated by the browser cookie
                    Log.Info("reusing the server that started earlier (pid " + pid + ")");
                    return ready;
                }
                else
                {
                    Log.Info(portOpen
                        ? "reusing the server that is already running (pid " + pid + ")"
                        : "a server started a moment ago is still booting (pid " + pid + "); waiting for it");
                    started = processStarted.HasValue ? processStarted.Value : DateTime.MinValue;
                }
            }
            else if (portOpen)
            {
                if (LooksLikeDsh())
                {
                    Log.Info("port " + Settings.Port + " is served by a dsh started outside this launcher; it is left alone");
                    return Settings.BaseUrl;   // authenticated by the browser cookie when it is still valid
                }
                throw new LauncherException("Port " + Settings.Port + " is already used by another program, so the DeepSeek Harness server cannot start.\r\nClose that program and try again.");
            }

            try
            {
                if (!adopted)
                {
                    started = StartServer(PassNoOpen(), splash);
                    bootDeadline = started.Add(Settings.BootTimeout);
                }
                string waitingFor = null;
                while (true)
                {
                    Application.DoEvents();
                    if (splash.ClosedByUser) throw new LaunchCancelledException();

                    string url = ReadUrlFile() ?? FindUrlInLog(started);
                    if (url != null)
                    {
                        // Announced is not the same as serving: older releases print their URL before they
                        // have finished booting, and one that dies in between is reported, not opened.
                        if (IsServing(url))
                        {
                            WriteUrlFile(url);
                            return url;
                        }
                        if (url != waitingFor) { waitingFor = url; Log.Info("the server announced its URL; waiting until it serves"); }
                    }
                    if (!IsAlive(adopted ? pid : ServerProcess.Id))
                    {
                        if (!adopted && noOpen == true && ComplainsAboutNoOpen())
                        {
                            Log.Info("this dsh does not accept --no-open; starting it again without the flag");
                            RememberRefusedNoOpen();
                            StopOwnedServer();
                            started = StartServer(false, splash);
                            bootDeadline = started.Add(Settings.BootTimeout);
                            continue;
                        }
                        throw new LauncherException("The DeepSeek Harness server stopped during startup.\r\n\r\n" + ServerLogTail());
                    }
                    if (DateTime.UtcNow > bootDeadline)
                        throw new LauncherException("DeepSeek Harness did not become ready within " + (int)Settings.BootTimeout.TotalSeconds + " seconds.\r\n\r\n" + ServerLogTail());
                    Thread.Sleep(100);
                }
            }
            catch
            {
                // whatever went wrong, this instance must not leave its server running
                if (adopted) StopServer(pid); else StopOwnedServer();
                throw;
            }
        }

        private static bool PassNoOpen()
        {
            if (!noOpen.HasValue) noOpen = !RefusedNoOpen();
            return noOpen.Value;
        }

        // data\dsh.txt names the dsh that refused --no-open, by version and by script, so that it is
        // not asked again until it changes.
        private static bool RefusedNoOpen()
        {
            try
            {
                if (!File.Exists(Settings.DshNote)) return false;
                string[] lines = File.ReadAllLines(Settings.DshNote);
                return lines.Length == 3 && lines[0] == "dsh " + DshVersion && lines[1] == DshBin && lines[2] == "no-open refused";
            }
            catch { return false; }
        }

        private static void RememberRefusedNoOpen()
        {
            noOpen = false;
            try { File.WriteAllLines(Settings.DshNote, new[] { "dsh " + DshVersion, DshBin, "no-open refused" }); }
            catch { }
        }

        // The server's output names --no-open as an option it does not know.
        private static bool ComplainsAboutNoOpen()
        {
            try
            {
                if (!File.Exists(Settings.ServerLog)) return false;
                foreach (string line in File.ReadAllLines(Settings.ServerLog))
                    if (line.IndexOf("--no-open", StringComparison.OrdinalIgnoreCase) >= 0 && Complaint.IsMatch(line)) return true;
                return false;
            }
            catch { return false; }
        }

        // Starts the server and returns the moment it was started (its output is dated from then on).
        private static DateTime StartServer(bool passNoOpen, SplashForm splash)
        {
            string nodeDir;
            string node = FindNode(out nodeDir, splash);
            TryDelete(Settings.ServerUrlFile);
            RotateServerLog();

            // cmd is only used to point the server's output at a file, so the server does not depend
            // on this launcher staying alive (there is no pipe to break).
            string arguments = "/d /s /c \"\"" + node + "\" \"" + DshBin + "\" web --port " + Settings.Port + (passNoOpen ? " --no-open" : "") +
                               " > \"" + Settings.ServerLog + "\" 2>&1\"";
            ProcessStartInfo info = new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "cmd.exe"), arguments);
            info.UseShellExecute = false;
            info.CreateNoWindow = true;
            info.WindowStyle = ProcessWindowStyle.Hidden;
            info.WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            info.EnvironmentVariables["PATH"] = nodeDir + ";" + (info.EnvironmentVariables["PATH"] ?? "");

            Log.Info("starting the server: " + node + " " + DshBin + " web --port " + Settings.Port + (passNoOpen ? " --no-open" : ""));
            DateTime started = DateTime.UtcNow;
            ServerProcess = Process.Start(info);
            File.WriteAllText(Settings.ServerPidFile, ServerProcess.Id.ToString());
            return started;
        }

        // Put the previous server's output aside before a new one starts, so it can still be read
        // after the fact and nothing of it is left in server.log.
        private static void RotateServerLog()
        {
            try
            {
                if (File.Exists(Settings.ServerPreviousLog)) File.Delete(Settings.ServerPreviousLog);
                if (File.Exists(Settings.ServerLog)) File.Move(Settings.ServerLog, Settings.ServerPreviousLog);
            }
            catch (Exception ex) { Log.Info("could not move the old server log aside: " + ex.Message); }
        }

        private static void StopOwnedServer()
        {
            if (ServerProcess == null) return;
            try { StopServer(ServerProcess.Id); } catch { }
            ServerProcess = null;
        }

        // Stops a server this launcher started and clears its pid/url files.
        private static void StopServer(int pid)
        {
            try
            {
                if (IsAlive(pid))
                {
                    Log.Info("stopping the server (pid " + pid + ")");
                    ProcessStartInfo info = new ProcessStartInfo(
                        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "taskkill.exe"),
                        "/PID " + pid + " /T /F");
                    info.UseShellExecute = false;
                    info.CreateNoWindow = true;
                    using (Process killer = Process.Start(info)) killer.WaitForExit(15000);
                }
            }
            catch (Exception ex) { Log.Info("could not stop the server: " + ex.Message); }
            finally
            {
                int recorded;
                if (!TryReadPid(out recorded) || recorded == pid) TryDelete(Settings.ServerPidFile);
                TryDelete(Settings.ServerUrlFile);
            }
        }

        // The pid of the cmd/node process a launcher instance started for dsh, or 0 when there is none.
        private static int ManagedServerPid()
        {
            int pid;
            return TryReadPid(out pid) && IsAlive(pid) && IsOurServer(pid) ? pid : 0;
        }

        private static DateTime? ProcessStartTime(int pid)
        {
            try { return Process.GetProcessById(pid).StartTime.ToUniversalTime(); }
            catch { return null; }
        }

        private static bool IsPortOpen()
        {
            return AcceptsConnections(new IPEndPoint(IPAddress.Loopback, Settings.Port));
        }

        // Whether the server behind the announced URL serves: a connection to its port is accepted.
        private static bool IsServing(string url)
        {
            IPEndPoint[] endpoints = ServerOutput.Endpoints(url);
            if (endpoints.Length == 0) return true;          // not a loopback URL: nothing to connect to
            foreach (IPEndPoint endpoint in endpoints)
                if (AcceptsConnections(endpoint)) return true;
            return false;
        }

        private static bool AcceptsConnections(IPEndPoint endpoint)
        {
            try
            {
                using (TcpClient client = new TcpClient())
                {
                    IAsyncResult pending = client.BeginConnect(endpoint.Address, endpoint.Port, null, null);
                    if (!pending.AsyncWaitHandle.WaitOne(500)) return false;
                    client.EndConnect(pending);
                    return true;
                }
            }
            catch { return false; }
        }

        // Newer dsh answers 401 without its launch token or session cookie; older releases served
        // the web shell directly (200) with DeepSeek Harness / __DSH_BOOT__ in the HTML.
        private static bool LooksLikeDsh()
        {
            try
            {
                HttpWebRequest request = (HttpWebRequest)WebRequest.Create(Settings.BaseUrl);
                request.Proxy = null;
                request.AllowAutoRedirect = false;
                request.Timeout = 3000;
                using (HttpWebResponse response = (HttpWebResponse)request.GetResponse())
                using (Stream stream = response.GetResponseStream())
                using (StreamReader reader = new StreamReader(stream, Encoding.UTF8))
                {
                    StringBuilder head = new StringBuilder();
                    char[] buffer = new char[4096];
                    int read;
                    while (head.Length < 16384 && (read = reader.Read(buffer, 0, buffer.Length)) > 0) head.Append(buffer, 0, read);
                    string page = head.ToString();
                    return page.IndexOf("DeepSeek Harness", StringComparison.OrdinalIgnoreCase) >= 0 ||
                           page.IndexOf("__DSH_BOOT__", StringComparison.Ordinal) >= 0;
                }
            }
            catch (WebException ex)
            {
                HttpWebResponse response = ex.Response as HttpWebResponse;
                return response != null && response.StatusCode == HttpStatusCode.Unauthorized;
            }
            catch { return false; }
        }

        // The URL the server has announced since the given moment: a line left behind by an earlier
        // server must never be mistaken for the new server's.
        private static string FindUrlInLog(DateTime notBefore)
        {
            try
            {
                if (!File.Exists(Settings.ServerLog)) return null;
                if (File.GetLastWriteTimeUtc(Settings.ServerLog) < notBefore.AddSeconds(-2)) return null;
                string text;
                using (FileStream file = new FileStream(Settings.ServerLog, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
                using (StreamReader reader = new StreamReader(file, Encoding.UTF8))
                    text = reader.ReadToEnd();
                return ServerOutput.FindUrl(text, Settings.Port, IsPortOpen());
            }
            catch { return null; }
        }

        private static string ReadUrlFile()
        {
            try
            {
                string url = File.Exists(Settings.ServerUrlFile) ? File.ReadAllText(Settings.ServerUrlFile).Trim() : "";
                return url.Length > 0 ? url : null;
            }
            catch { return null; }
        }

        private static void WriteUrlFile(string url)
        {
            try { File.WriteAllText(Settings.ServerUrlFile, url); } catch { }
        }

        private static bool TryReadPid(out int pid)
        {
            pid = 0;
            try
            {
                int parsed;
                if (File.Exists(Settings.ServerPidFile) && int.TryParse(File.ReadAllText(Settings.ServerPidFile).Trim(), out parsed) && parsed > 0)
                    pid = parsed;
            }
            catch { }
            return pid != 0;
        }

        private static bool IsAlive(int pid)
        {
            try { Process process = Process.GetProcessById(pid); return !process.HasExited; }
            catch { return false; }
        }

        // True when the pid is the cmd.exe a launcher starts for dsh (not some recycled pid). What
        // marks it is the server.log of this data directory, which the launcher points the server's
        // output at: nothing else has a reason to name that file.
        private static bool IsOurServer(int pid)
        {
            try
            {
                using (ManagementObjectSearcher searcher = new ManagementObjectSearcher("SELECT Name, CommandLine FROM Win32_Process WHERE ProcessId=" + pid))
                using (ManagementObjectCollection found = searcher.Get())
                {
                    foreach (ManagementObject item in found)
                    {
                        string commandLine = item["CommandLine"] as string;
                        return string.Equals(item["Name"] as string, "cmd.exe", StringComparison.OrdinalIgnoreCase) &&
                               commandLine != null && commandLine.IndexOf(Settings.ServerLog, StringComparison.OrdinalIgnoreCase) >= 0;
                    }
                }
            }
            catch { }
            return false;
        }

        // The last lines of the server's output, for error messages.
        private static string ServerLogTail()
        {
            try
            {
                if (!File.Exists(Settings.ServerLog)) return "The server wrote no output.";
                string[] lines = File.ReadAllLines(Settings.ServerLog);
                StringBuilder text = new StringBuilder("Last server output (").Append(Settings.ServerLog).AppendLine("):");
                for (int i = Math.Max(0, lines.Length - 12); i < lines.Length; i++) text.AppendLine(Log.HideToken(lines[i]));
                return text.ToString();
            }
            catch { return ""; }
        }
    }
}
