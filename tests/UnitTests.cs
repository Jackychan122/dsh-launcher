// Tests of the parts of the launcher that are pure logic: the Node.js range check and the reading
// of the URL that `dsh web` prints. Invoke-UnitTests.ps1 compiles them together with the two source
// files they cover, so they need nothing else of the launcher.
//
// The URL cases are the shapes `dsh web` has printed over its versions, taken from the published
// packages: 0.0.x and 0.1.0 without a token and with a "(LAN: ...)" suffix, 0.1.1 to 0.2.2 with a
// token, and from 0.2.3 on with further "<label>: <url>" lines after it.
using System;
using System.Collections.Generic;
using System.Net;

namespace DshLauncher.Tests
{
    internal static class UnitTests
    {
        private static int passed;
        private static int failed;

        private static int Main()
        {
            TestVersions();
            TestRanges();
            TestUrls();
            TestEndpoints();
            Console.WriteLine();
            Console.WriteLine(passed + " passed, " + failed + " failed");
            return failed == 0 ? 0 : 1;
        }

        private static void Check(bool condition, string what)
        {
            if (condition) { passed++; return; }
            failed++;
            Console.WriteLine("FAIL  " + what);
        }

        private static void Equal(string expected, string actual, string what)
        {
            Check(string.Equals(expected, actual, StringComparison.Ordinal), what + ": expected " + Show(expected) + ", got " + Show(actual));
        }

        private static string Show(string text) { return text == null ? "nothing" : "\"" + text + "\""; }

        // ---------------------------------------------------------------- version numbers
        private static void TestVersions()
        {
            SemVersion version;
            Check(SemVersion.TryParse("24.22.3", out version) && version.ToString() == "24.22.3", "\"24.22.3\" parses");
            Check(SemVersion.TryParse("v24.22.3", out version) && version.ToString() == "24.22.3", "\"v24.22.3\" parses (what node --version prints)");
            Check(SemVersion.TryParse("26.0.0-nightly20260101", out version) && version.ToString() == "26.0.0", "a pre-release tag is ignored");
            Check(SemVersion.TryParse("24.22", out version) && version.ToString() == "24.22.0", "\"24.22\" is 24.22.0");
            Check(SemVersion.TryParse("24", out version) && version.ToString() == "24.0.0", "\"24\" is 24.0.0");
            Check(!SemVersion.TryParse("", out version), "an empty string is no version");
            Check(!SemVersion.TryParse(null, out version), "null is no version");
            Check(!SemVersion.TryParse("node.js", out version), "\"node.js\" is no version");
        }

        // ---------------------------------------------------------------- engines.node ranges
        private static void TestRanges()
        {
            // what dsh has declared so far
            Range("24.22.2", "^24.22.3 || >=26.13.1", false);
            Range("24.22.3", "^24.22.3 || >=26.13.1", true);
            Range("24.24.0", "^24.22.3 || >=26.13.1", true);
            Range("25.9.9", "^24.22.3 || >=26.13.1", false);
            Range("26.0.0", "^24.22.3 || >=26.13.1", false);
            Range("26.13.1", "^24.22.3 || >=26.13.1", true);
            Range("27.0.0", "^24.22.3 || >=26.13.1", true);
            Range("24.9.0", ">=24.9.0", true);
            Range("24.8.9", ">=24.9.0", false);
            Range("18.20.4", ">=18", true);
            Range("17.9.9", ">=18", false);
            Range("22.1.0", "^18 || ^20 || >=22", true);
            Range("19.0.0", "^18 || ^20 || >=22", false);

            // the caret and the tilde, including on a 0.x version
            Range("1.2.3", "^1.2.3", true);
            Range("1.9.9", "^1.2.3", true);
            Range("2.0.0", "^1.2.3", false);
            Range("0.2.9", "^0.2.3", true);
            Range("0.3.0", "^0.2.3", false);
            Range("0.0.3", "^0.0.3", true);
            Range("0.0.4", "^0.0.3", false);
            Range("0.5.0", "^0.0.x", false);
            Range("1.2.9", "~1.2.3", true);
            Range("1.3.0", "~1.2.3", false);
            Range("1.2.2", "~1.2.3", false);
            Range("1.2.9", "~1.2", true);
            Range("1.9.9", "~1", true);

            // partial versions, and comparators on them
            Range("1.2.9", "1.2", true);
            Range("1.3.0", "1.2", false);
            Range("1.9.9", "1", true);
            Range("1.2.3", "1.2.3", true);
            Range("1.2.4", "1.2.3", false);
            Range("1.2.9", ">1.2", false);
            Range("1.3.0", ">1.2", true);
            Range("1.2.9", "<=1.2", true);
            Range("1.3.0", "<=1.2", false);
            Range("1.9.9", ">1", false);
            Range("2.0.0", ">1", true);
            Range("1.9.9", "<=1", true);
            Range("2.0.0", "<=1", false);
            Range("24.24.0", ">= 24.22.3 < 25", true);
            Range("25.0.0", ">= 24.22.3 < 25", false);

            // hyphen ranges
            Range("1.2.3", "1.2.3 - 2.3", true);
            Range("2.3.9", "1.2.3 - 2.3", true);
            Range("2.4.0", "1.2.3 - 2.3", false);
            Range("1.2.2", "1.2.3 - 2.3", false);
            Range("2.9.9", "1.2 - 2", true);
            Range("3.0.0", "1.2 - 2", false);

            // anything, nothing and nonsense
            Range("0.10.0", "*", true);
            Range("24.0.0", "", true);
            Range("24.0.0", null, true);
            Range("24.0.0", "   ", true);
            Range("18.0.0", "^18 || ", true);
            Range("18.0.0", "garbage", true);                 // a range that cannot be read rules nothing out
        }

        private static void Range(string version, string range, bool expected)
        {
            SemVersion parsed;
            SemVersion.TryParse(version, out parsed);
            bool actual = SemVerRange.IsSatisfied(parsed, range);
            Check(actual == expected, "Node " + version + " against \"" + range + "\": expected " + expected);
        }

        // ---------------------------------------------------------------- the announced URL
        private static void TestUrls()
        {
            const int port = 3080;
            const bool open = true, closed = false;             // whether the port is listening already
            const string modern = "dsh web: http://127.0.0.1:3080/?token=abcDEF-123_xyz\r\n";

            Equal("http://127.0.0.1:3080/?token=abcDEF-123_xyz", ServerOutput.FindUrl(modern, port, closed), "a token URL on a complete line");
            Equal("http://127.0.0.1:3080/?token=abcDEF-123_xyz", ServerOutput.FindUrl(modern, port, open), "a token URL, port open");
            Equal(null, ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080/?token=abcDEF-123_xyz", port, open), "a line without its newline is still being written");

            // 0.0.x: no token, and a LAN address in brackets after it
            Equal("http://127.0.0.1:3080", ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080 (LAN: http://192.168.1.5:3080)\n", port, closed), "0.0.x with a LAN suffix");
            Equal("http://127.0.0.1:3080", ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080\n", port, closed), "0.0.x without a LAN address");

            // 0.1.1 to 0.2.2: a token, and the LAN address again
            Equal("http://127.0.0.1:3080/?token=t0ken", ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080/?token=t0ken (LAN: http://192.168.1.5:3080/?token=t0ken)\n", port, closed), "0.1.x with a LAN suffix");

            // 0.2.3 on: one line per entry point, the web UI's first
            Equal("http://127.0.0.1:3080/?token=ma1n",
                  ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080/?token=ma1n\ndsh other: http://127.0.0.1:3080/other/?token=s1de\n", port, closed),
                  "other entry points are left alone");
            Equal("http://127.0.0.1:3080/?token=ma1n",
                  ServerOutput.FindUrl("web-app: mount\ndsh web: http://127.0.0.1:3080/?token=ma1n\ndsh other: http://127.0.0.1:3080/other/?token=s1de\nready\n", port, closed),
                  "noise around the lines is ignored");
            Equal("http://127.0.0.1:3080/?token=sec0nd",
                  ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080/?token=f1rst\ndsh web: http://127.0.0.1:3080/?token=sec0nd\n", port, closed),
                  "the last announcement wins (a server that restarted)");

            // other lines that begin the same way carry no URL
            Equal(null, ServerOutput.FindUrl("dsh web: listening on 0.0.0.0 over plain HTTP; restrict this port to a trusted proxy or network\ndsh web: opening the default browser; pass --no-open to disable\n", port, closed), "warning lines are not announcements");
            Equal(null, ServerOutput.FindUrl("dsh web: opening the default browser; pass --no-open to disable\nhttp://127.0.0.1:3080/\n", port, closed), "a bare address elsewhere, port closed");

            // no label at all: a URL at the root of this port is accepted once the port is listening,
            // and one with a token is preferred over one without
            Equal("http://127.0.0.1:3080/?token=n0label", ServerOutput.FindUrl("DeepSeek Harness is at http://127.0.0.1:3080/?token=n0label\n", port, open), "no label, port open");
            Equal("http://127.0.0.1:3080/?token=has", ServerOutput.FindUrl("x: http://127.0.0.1:3080/\ny: http://127.0.0.1:3080/?token=has\n", port, open), "unlabelled: the token-bearing URL is preferred");
            Equal("http://127.0.0.1:3080/", ServerOutput.FindUrl("x: http://127.0.0.1:3080/\n", port, open), "unlabelled without a token, port open");
            Equal(null, ServerOutput.FindUrl("DeepSeek Harness is at http://127.0.0.1:3080/?token=n0label\n", port, closed), "no label, port closed");
            Equal(null, ServerOutput.FindUrl("x: http://127.0.0.1:3080/other?token=x\n", port, open), "unlabelled and not the root");
            Equal(null, ServerOutput.FindUrl("x: http://127.0.0.1:8080/?token=x\n", port, open), "unlabelled and another port");

            // loopback spellings, colours, and the port the launcher asked for
            Equal("http://localhost:3080/?token=l", ServerOutput.FindUrl("dsh web: http://localhost:3080/?token=l\n", port, closed), "localhost");
            Equal("http://[::1]:3080/?token=v6", ServerOutput.FindUrl("dsh web: http://[::1]:3080/?token=v6\n", port, closed), "[::1]");
            Equal("http://127.0.0.1:3080/?token=c",
                  ServerOutput.FindUrl("\u001B[32mdsh web:\u001B[0m \u001B[36mhttp://127.0.0.1:3080/?token=c\u001B[0m\n", port, closed), "colour codes");
            Equal("http://127.0.0.1:3080/?token=full", ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080/?token=full.\n", port, closed), "a full stop after the URL is not part of it");
            Equal("http://127.0.0.1:3080/?token=quoted", ServerOutput.FindUrl("dsh web: <http://127.0.0.1:3080/?token=quoted>\n", port, closed), "angle brackets");
            Equal("http://127.0.0.1:3080/?token=other", ServerOutput.FindUrl("dsh web: http://127.0.0.1:3080/?token=other\n", 4080, closed), "a labelled URL is taken whatever its port: dsh chose it");
            Equal(null, ServerOutput.FindUrl("x: http://127.0.0.1:3080/?token=p\n", 4080, open), "unlabelled URLs must name the port asked for");

            Equal(null, ServerOutput.FindUrl(null, port, open), "no output");
            Equal(null, ServerOutput.FindUrl("", port, open), "empty output");
            Equal(null, ServerOutput.FindUrl("\n\n\n", port, open), "blank lines");
        }

        // ---------------------------------------------------------------- where a connection tells that the server serves
        private static void TestEndpoints()
        {
            Endpoint("http://127.0.0.1:3080/?token=abc", "127.0.0.1:3080", "a token URL");
            Endpoint("http://127.0.0.1:3080", "127.0.0.1:3080", "an address without a path");
            Endpoint("http://localhost:3080/?token=abc", "127.0.0.1:3080,::1:3080", "localhost: IPv4 first, then IPv6");
            Endpoint("http://[::1]:3080/?token=abc", "::1:3080", "[::1]");
            Endpoint("https://127.0.0.1:8443/", "127.0.0.1:8443", "another scheme and port");
            Endpoint("http://127.0.0.1/", "127.0.0.1:80", "no port: that of the scheme");
            Endpoint("http://192.168.1.5:3080/?token=abc", "", "another machine: nothing is known about where to connect");
            Endpoint("http://harness.example:3080/", "", "a host name");
            Endpoint("not a url", "", "not a URL");
            Endpoint(null, "", "nothing");
        }

        private static void Endpoint(string url, string expected, string what)
        {
            List<string> parts = new List<string>();
            foreach (IPEndPoint endpoint in ServerOutput.Endpoints(url)) parts.Add(endpoint.Address + ":" + endpoint.Port);
            Equal(expected, string.Join(",", parts.ToArray()), "endpoints of " + what);
        }
    }
}
