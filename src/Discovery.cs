using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Windows.Forms;
using Microsoft.Win32;

namespace DshLauncher
{
    // Finding the three programs the launcher builds on: dsh, a Node.js that can run it, and a browser.
    // Nothing about a version of dsh is known here; whatever depends on one is read from the package.
    internal static partial class Launcher
    {
        private const string DshRelativePackage = @"@deepseek-ai\dsh";      // where npm -g puts it: <root>\node_modules\@deepseek-ai\dsh
        private const string DefaultDshBin = @"lib\bin.js";                 // used only when the package does not say

        private static string DshBin;               // the script behind its `dsh` command
        private static string DshVersion = "";      // the version in its package.json
        private static string DshEnginesNode;       // the Node.js range it asks for, when it names one
        private static string BrowserExe;
        private static string BrowserProfileDir;

        private static void LocateDsh()
        {
            DshVersion = "";
            DshEnginesNode = null;
            string manifest = FindDshManifest();                  // null: the override names a script on its own
            Dictionary<string, object> package = ReadManifest(manifest);
            if (package != null)
            {
                DshVersion = Text(package, "version") ?? "";
                Dictionary<string, object> engines = package.ContainsKey("engines") ? package["engines"] as Dictionary<string, object> : null;
                DshEnginesNode = engines == null ? null : Text(engines, "node");
            }

            DshBin = manifest == null
                ? Path.GetFullPath(Settings.DshBinOverride)
                : Path.GetFullPath(Path.Combine(Path.GetDirectoryName(manifest), BinFromManifest(package) ?? DefaultDshBin));
            if (!File.Exists(DshBin))
                throw new LauncherException("DeepSeek Harness is installed, but its entry point was not found:\r\n\r\n" + DshBin +
                                            "\r\n\r\nThe package may be broken. Install it again:\r\n\r\nnpm install -g @deepseek-ai/dsh");
            Log.Info("dsh" + (DshVersion.Length > 0 ? " " + DshVersion : "") + ": " + DshBin);
        }

        // The package.json of the installed dsh; null when only a bare script is known (the
        // override names one and there is no package.json around it).
        private static string FindDshManifest()
        {
            string over = Settings.DshBinOverride;
            if (!string.IsNullOrEmpty(over))
            {
                string path = Path.GetFullPath(over);
                if (Directory.Exists(path)) return Path.Combine(path, "package.json");                       // the package directory
                if (File.Exists(path))
                {
                    if (path.EndsWith("package.json", StringComparison.OrdinalIgnoreCase)) return path;     // the manifest itself
                    string guessed = Path.GetFullPath(Path.Combine(path, @"..\..\package.json"));            // the script: npm puts it two levels down
                    return File.Exists(guessed) ? guessed : null;                                             // the script, on its own
                }
                throw new LauncherException("DSH_LAUNCHER_DSH_BIN points to\r\n\r\n" + path + "\r\n\r\nwhich does not exist.");
            }

            // The places npm -g uses by default; only when none has dsh is npm itself asked.
            List<string> roots = new List<string> {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), @"npm\node_modules"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), @"nodejs\node_modules") };
            string nvmSymlink = Environment.GetEnvironmentVariable("NVM_SYMLINK");
            if (!string.IsNullOrEmpty(nvmSymlink)) roots.Add(Path.Combine(nvmSymlink, "node_modules"));
            string manifest = FirstDshManifest(roots);
            if (manifest == null) manifest = FirstDshManifest(new List<string> { NpmGlobalRoot() });
            if (manifest == null)
                throw new LauncherException("The DeepSeek Harness npm package (@deepseek-ai/dsh) was not found.\r\n\r\nInstall it with:\r\n\r\nnpm install -g @deepseek-ai/dsh");
            return manifest;
        }

        private static string FirstDshManifest(List<string> roots)
        {
            foreach (string root in roots)
            {
                if (string.IsNullOrEmpty(root)) continue;
                string manifest = Path.Combine(root, DshRelativePackage, "package.json");
                if (File.Exists(manifest)) return manifest;
            }
            return null;
        }

        // `npm root -g`: the global package directory, which depends on how Node and npm were set up.
        private static string NpmGlobalRoot()
        {
            try
            {
                ProcessStartInfo info = new ProcessStartInfo(
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "cmd.exe"), "/d /c npm root -g");
                info.UseShellExecute = false;
                info.CreateNoWindow = true;
                info.RedirectStandardOutput = true;
                info.RedirectStandardError = true;
                using (Process npm = Process.Start(info))
                {
                    Task stderr = npm.StandardError.ReadToEndAsync();
                    string root = npm.StandardOutput.ReadToEnd().Trim();
                    if (!npm.WaitForExit(15000)) { npm.Kill(); return null; }
                    return npm.ExitCode == 0 && root.Length > 0 ? root : null;
                }
            }
            catch { return null; }
        }

        // The script behind the package's `dsh` command, relative to the package; null when the
        // manifest does not say (or cannot be read).
        private static string BinFromManifest(Dictionary<string, object> package)
        {
            try
            {
                if (package == null || !package.ContainsKey("bin")) return null;
                Dictionary<string, object> commands = package["bin"] as Dictionary<string, object>;
                if (commands == null) return Text(package, "bin");
                if (commands.ContainsKey("dsh") && commands["dsh"] is string) return (string)commands["dsh"];
                foreach (object command in commands.Values) if (command is string) return (string)command;
                return null;
            }
            catch { return null; }
        }

        private static Dictionary<string, object> ReadManifest(string path)
        {
            try
            {
                return path == null ? null : new JavaScriptSerializer().Deserialize<Dictionary<string, object>>(File.ReadAllText(path));
            }
            catch { return null; }
        }

        private static string Text(Dictionary<string, object> dictionary, string key)
        {
            string text = dictionary.ContainsKey(key) ? Convert.ToString(dictionary[key]) : null;
            return string.IsNullOrEmpty(text) ? null : text;
        }

        // The Node.js that can run dsh: the one on the PATH when it can, because that is the one
        // the user chose; otherwise the newest installed one that can. Version managers keep their
        // versions side by side, and those are searched too, so that switching versions with
        // nvm-windows, Volta or fnm afterwards cannot break the app.
        private static string FindNode(out string nodeDir, SplashForm splash)
        {
            List<NodeCandidate> found = new List<NodeCandidate>();
            Action<string, bool> consider = delegate(string exe, bool onPath)
            {
                if (string.IsNullOrEmpty(exe) || !File.Exists(exe)) return;
                exe = Path.GetFullPath(exe);
                if (found.Exists(delegate(NodeCandidate known) { return string.Equals(known.Exe, exe, StringComparison.OrdinalIgnoreCase); })) return;
                SemVersion version;
                if (NodeVersion(exe, out version)) found.Add(new NodeCandidate(exe, version, onPath));
                if (splash != null) Application.DoEvents();                 // asking Node what it is takes a moment each
            };
            Action<string, string> considerVersions = delegate(string parent, string relativeExe)
            {
                try
                {
                    if (string.IsNullOrEmpty(parent) || !Directory.Exists(parent)) return;
                    foreach (string dir in Directory.GetDirectories(parent)) consider(Path.Combine(dir, relativeExe), false);
                }
                catch { }
            };

            foreach (string entry in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';'))
            {
                string dir = entry.Trim().Trim('"');
                if (dir.Length > 0) consider(Path.Combine(dir, "node.exe"), true);
            }

            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string roamingAppData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            string nvmHome = Environment.GetEnvironmentVariable("NVM_HOME");
            if (string.IsNullOrEmpty(nvmHome)) nvmHome = Path.Combine(roamingAppData, "nvm");       // nvm-windows, per-user install
            considerVersions(nvmHome, "node.exe");
            considerVersions(Path.Combine(localAppData, "nvm"), "node.exe");
            string voltaHome = Environment.GetEnvironmentVariable("VOLTA_HOME");
            if (string.IsNullOrEmpty(voltaHome)) voltaHome = Path.Combine(localAppData, "Volta");
            considerVersions(Path.Combine(voltaHome, @"tools\image\node"), "node.exe");
            considerVersions(Path.Combine(voltaHome, @"tools\node"), "node.exe");
            string fnmDir = Environment.GetEnvironmentVariable("FNM_DIR");
            if (string.IsNullOrEmpty(fnmDir)) fnmDir = Path.Combine(roamingAppData, "fnm");
            considerVersions(Path.Combine(fnmDir, "node-versions"), @"installation\node.exe");

            string needed = DshEnginesNode == null
                ? ""
                : " DeepSeek Harness " + (DshVersion.Length > 0 ? DshVersion + " " : "") + "asks for Node.js " + DshEnginesNode + ".";
            NodeCandidate newest = NewestNode(found, false, false);
            if (newest == null)
                throw new LauncherException("Node.js was not found." + needed + "\r\n\r\nInstall it from https://nodejs.org and try again.");

            NodeCandidate chosen = NewestNode(found, true, true) ?? NewestNode(found, false, true);
            if (chosen == null)
                throw new LauncherException("The newest installed Node.js is " + newest.Version + "." + needed +
                                            "\r\n\r\nUpdate Node.js and try again.");
            Log.Info("node: " + chosen.Exe + " (" + chosen.Version + ")" +
                     (DshEnginesNode == null ? "" : ", dsh asks for " + DshEnginesNode) +
                     (chosen.OnPath ? "" : "; the Node.js on the PATH cannot run this dsh"));
            nodeDir = Path.GetDirectoryName(chosen.Exe);
            return chosen.Exe;
        }

        private sealed class NodeCandidate
        {
            internal readonly string Exe;
            internal readonly SemVersion Version;
            internal readonly bool OnPath;

            internal NodeCandidate(string exe, SemVersion version, bool onPath) { Exe = exe; Version = version; OnPath = onPath; }
        }

        // The newest Node found: only those on the PATH, or only those that satisfy dsh's range,
        // when asked. Null when there is none.
        private static NodeCandidate NewestNode(List<NodeCandidate> found, bool onPath, bool thatCanRunDsh)
        {
            NodeCandidate best = null;
            foreach (NodeCandidate candidate in found)
            {
                if (onPath && !candidate.OnPath) continue;
                if (thatCanRunDsh && !SemVerRange.IsSatisfied(candidate.Version, DshEnginesNode)) continue;
                if (best == null || candidate.Version > best.Version ||
                    (candidate.Version.CompareTo(best.Version) == 0 && StringComparer.OrdinalIgnoreCase.Compare(candidate.Exe, best.Exe) < 0)) best = candidate;
            }
            return best;
        }

        // What node.exe says it is. Its file version is no use: a version manager may put a shim of
        // its own under that name on the PATH.
        private static bool NodeVersion(string exe, out SemVersion version)
        {
            try
            {
                ProcessStartInfo info = new ProcessStartInfo(exe, "--version") { UseShellExecute = false, CreateNoWindow = true };
                info.RedirectStandardOutput = true;
                info.RedirectStandardError = true;
                info.WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
                using (Process node = Process.Start(info))
                {
                    Task stderr = node.StandardError.ReadToEndAsync();
                    string line = node.StandardOutput.ReadLine();
                    if (!node.WaitForExit(10000)) { node.Kill(); version = default(SemVersion); return false; }
                    version = default(SemVersion);
                    return node.ExitCode == 0 && line != null && SemVersion.TryParse(line.Trim(), out version);
                }
            }
            catch { version = default(SemVersion); return false; }
        }

        // Chrome, or Edge when Edge is the default browser. Null when neither is installed.
        private static void FindBrowser()
        {
            string programFiles = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
            string programFilesX86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            List<string> chrome = new List<string> {
                Path.Combine(programFiles, @"Google\Chrome\Application\chrome.exe"),
                Path.Combine(programFilesX86, @"Google\Chrome\Application\chrome.exe"),
                Path.Combine(localAppData, @"Google\Chrome\Application\chrome.exe") };
            List<string> edge = new List<string> {
                Path.Combine(programFilesX86, @"Microsoft\Edge\Application\msedge.exe"),
                Path.Combine(programFiles, @"Microsoft\Edge\Application\msedge.exe") };
            List<List<string>> order = new List<List<string>> { chrome, edge };

            // DSH_LAUNCHER_BROWSER: a browser the user named (a path, or "chrome"/"edge"). It lets a
            // machine with both installed be tried against the other one as well.
            string forced = Environment.GetEnvironmentVariable("DSH_LAUNCHER_BROWSER");
            if (!string.IsNullOrEmpty(forced))
            {
                List<string> paths = new List<string>();
                if (forced.Equals("chrome", StringComparison.OrdinalIgnoreCase)) paths = chrome;
                else if (forced.Equals("edge", StringComparison.OrdinalIgnoreCase) || forced.Equals("msedge", StringComparison.OrdinalIgnoreCase)) paths = edge;
                else paths.Add(forced);
                foreach (string path in paths)
                    if (File.Exists(path))
                    {
                        BrowserExe = path;
                        Log.Info("browser: " + BrowserExe + " (DSH_LAUNCHER_BROWSER)");
                        return;
                    }
                throw new LauncherException("DSH_LAUNCHER_BROWSER names a browser that is not there:\r\n\r\n" + forced);
            }

            try
            {
                string progId = Convert.ToString(Registry.GetValue(
                    @"HKEY_CURRENT_USER\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http\UserChoice", "ProgId", ""));
                if (progId.StartsWith("MSEdge", StringComparison.OrdinalIgnoreCase)) { order.Clear(); order.Add(edge); order.Add(chrome); }
            }
            catch { }

            foreach (List<string> group in order)
                foreach (string path in group)
                    if (File.Exists(path))
                    {
                        BrowserExe = path;
                        Log.Info("browser: " + BrowserExe);
                        return;
                    }
            Log.Info("neither Chrome nor Edge was found; the default browser will be used");
        }
    }
}
