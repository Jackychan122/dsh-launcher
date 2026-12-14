using System;
using System.Net;
using System.Text.RegularExpressions;

namespace DshLauncher
{
    // The URL that `dsh web` announces. That line has changed shape between versions of dsh: an
    // address with or without a token, followed or not by " (LAN: ...)", and in newer versions by
    // further "<label>: <url>" lines for other entry points. So little is relied on here: that dsh
    // labels its own line "dsh web", and that the server listens on the port the launcher asked for.
    internal static class ServerOutput
    {
        private static readonly Regex AnsiEscape = new Regex(@"\x1B\[[0-9;]*[A-Za-z]", RegexOptions.Compiled);
        private static readonly Regex Url = new Regex(@"https?://[^\s<>""']+", RegexOptions.Compiled);

        // The last URL among the complete lines of `text`: the one on the "dsh web" line when there
        // is such a line, otherwise (when `allowUnlabelled` is true, i.e. the port is listening) the
        // last loopback URL that points at the root of the given port. What follows the last newline
        // is left out, as it may still be being written.
        public static string FindUrl(string text, int port, bool allowUnlabelled)
        {
            if (string.IsNullOrEmpty(text)) return null;
            int lastNewline = text.LastIndexOf('\n');
            if (lastNewline < 0) return null;

            string labelled = null, root = null, rootWithToken = null;
            foreach (string raw in text.Substring(0, lastNewline + 1).Split('\n'))
            {
                string line = AnsiEscape.Replace(raw.TrimEnd('\r'), "");
                MatchCollection matches = Url.Matches(line);
                if (matches.Count == 0) continue;
                if (line.TrimStart().StartsWith("dsh web:", StringComparison.OrdinalIgnoreCase))
                    labelled = PunctuationFree(matches[0].Value);
                foreach (Match match in matches)
                {
                    string candidate = PunctuationFree(match.Value);
                    if (!IsRootOnPort(candidate, port)) continue;
                    root = candidate;
                    if (candidate.IndexOf("token=", StringComparison.OrdinalIgnoreCase) >= 0) rootWithToken = candidate;
                }
            }
            if (labelled != null) return labelled;
            return allowUnlabelled ? (rootWithToken ?? root) : null;
        }

        private static string PunctuationFree(string url)
        {
            return url.TrimEnd(')', ']', ',', ';', '.', '"', '\'', '>');     // punctuation that may follow a URL
        }

        // Where a connection tells whether the server behind an announced URL is serving: loopback, on
        // the port of the URL. Empty for a URL that names another host (nothing is known about where
        // to connect then, so nothing is waited for) or is not a URL at all.
        public static IPEndPoint[] Endpoints(string url)
        {
            Uri uri;
            if (!Uri.TryCreate(url, UriKind.Absolute, out uri)) return new IPEndPoint[0];
            string host = uri.Host.Trim('[', ']');
            if (string.Equals(host, "localhost", StringComparison.OrdinalIgnoreCase))
                return new[] { new IPEndPoint(IPAddress.Loopback, uri.Port), new IPEndPoint(IPAddress.IPv6Loopback, uri.Port) };
            IPAddress address;
            if (!IPAddress.TryParse(host, out address) || !IPAddress.IsLoopback(address)) return new IPEndPoint[0];
            return new[] { new IPEndPoint(address, uri.Port) };
        }

        private static bool IsRootOnPort(string url, int port)
        {
            Uri uri;
            if (!Uri.TryCreate(url, UriKind.Absolute, out uri)) return false;
            bool loopback = uri.Host == "127.0.0.1" || uri.Host == "localhost" || uri.Host == "::1" || uri.Host == "[::1]";
            return loopback && uri.Port == port && uri.AbsolutePath == "/";
        }
    }
}
