using System;
using System.Text.RegularExpressions;

namespace DshLauncher
{
    // A Node.js version number, as far as the launcher needs one: major.minor.patch. Pre-release
    // tags are ignored, because the node.exe builds that are installed side by side do not carry
    // them in a way a range could tell apart anyway.
    internal struct SemVersion : IComparable<SemVersion>
    {
        public readonly int Major;
        public readonly int Minor;
        public readonly int Patch;

        internal SemVersion(int major, int minor, int patch) { Major = major; Minor = minor; Patch = patch; }

        // "24.22.3", "v24.22.3", "24.22.3-nightly20260101", or a partial "24.22" and "24".
        public static bool TryParse(string text, out SemVersion version)
        {
            version = default(SemVersion);
            Match match = Regex.Match(text ?? "", @"^\s*v?(\d+)(?:\.(\d+))?(?:\.(\d+))?");
            if (!match.Success) return false;
            version = new SemVersion(int.Parse(match.Groups[1].Value),
                                     match.Groups[2].Success ? int.Parse(match.Groups[2].Value) : 0,
                                     match.Groups[3].Success ? int.Parse(match.Groups[3].Value) : 0);
            return true;
        }

        public int CompareTo(SemVersion other)
        {
            if (Major != other.Major) return Major.CompareTo(other.Major);
            if (Minor != other.Minor) return Minor.CompareTo(other.Minor);
            return Patch.CompareTo(other.Patch);
        }

        public static bool operator <(SemVersion a, SemVersion b) { return a.CompareTo(b) < 0; }
        public static bool operator >(SemVersion a, SemVersion b) { return a.CompareTo(b) > 0; }
        public static bool operator <=(SemVersion a, SemVersion b) { return a.CompareTo(b) <= 0; }
        public static bool operator >=(SemVersion a, SemVersion b) { return a.CompareTo(b) >= 0; }

        public override string ToString() { return Major + "." + Minor + "." + Patch; }
    }

    // Just enough of node-semver to answer one question: does this Node satisfy the "engines.node"
    // range that dsh declares? A range is alternatives separated by "||"; an alternative is
    // comparators separated by spaces, all of which must hold.
    internal static class SemVerRange
    {
        private static readonly Regex Comparator = new Regex(
            @"^(>=|<=|>|<|=|\^|~)?v?(\d+|[xX*])(?:\.(\d+|[xX*]))?(?:\.(\d+|[xX*]))?(?:[-+][\w.\-+]*)?$", RegexOptions.Compiled);
        private static readonly Regex OperatorSpace = new Regex(@"(>=|<=|>|<|=|\^|~)\s+", RegexOptions.Compiled);
        private static readonly Regex Hyphen = new Regex(@"^\s*(\S+)\s+-\s+(\S+)\s*$", RegexOptions.Compiled);

        // A range that is missing or unreadable asks for nothing.
        public static bool IsSatisfied(SemVersion version, string range)
        {
            if (string.IsNullOrWhiteSpace(range)) return true;
            foreach (string alternative in range.Split(new[] { "||" }, StringSplitOptions.None))
                if (Matches(version, alternative.Trim())) return true;
            return false;
        }

        private static bool Matches(SemVersion version, string alternative)
        {
            if (alternative.Length == 0) return true;
            Match hyphen = Hyphen.Match(alternative);                        // "1.2.3 - 2.3" is ">=1.2.3 <=2.3.x"
            if (hyphen.Success) return Matches(version, ">=" + hyphen.Groups[1].Value) && Matches(version, "<=" + hyphen.Groups[2].Value);
            string normalized = OperatorSpace.Replace(alternative, "$1");    // ">= 24.0.0" -> ">=24.0.0"
            foreach (string part in normalized.Split(new[] { ' ', '\t' }, StringSplitOptions.RemoveEmptyEntries))
                if (!MatchesComparator(version, part)) return false;
            return true;
        }

        // Partial versions stand for the versions they start: "24.9" is 24.9.x, "24" is 24.x.x.
        private static bool MatchesComparator(SemVersion version, string text)
        {
            Match match = Comparator.Match(text);
            if (!match.Success) return true;                                 // not understood: nothing to rule a Node out on

            int major = 0, minor = 0, patch = 0;
            bool any = !Number(match.Groups[2], out major);                 // "*" or "x": every version
            bool hasMinor = !any && Number(match.Groups[3], out minor);
            bool hasPatch = hasMinor && Number(match.Groups[4], out patch);
            if (any) return true;

            SemVersion bound = new SemVersion(major, minor, patch);
            SemVersion next = hasMinor ? new SemVersion(major, minor + 1, 0) : new SemVersion(major + 1, 0, 0);
            switch (match.Groups[1].Value)
            {
                case ">=": return version >= bound;
                case ">": return hasPatch ? version > bound : version >= next;
                case "<=": return hasPatch ? version <= bound : version < next;
                case "<": return version < bound;
                case "^": return version >= bound && version < CaretTop(major, minor, patch, hasMinor, hasPatch);
                case "~": return version >= bound && version < next;
                default: return version >= bound && (hasPatch ? version <= bound : version < next);   // "1.2.3" itself; "1.2.x"
            }
        }

        // "^1.2.3" stays below 2.0.0, "^0.2.3" below 0.3.0, "^0.0.3" below 0.0.4. A wildcard lets
        // out one more step: "^0.0.x" goes up to 0.1.0, "^0.x" to 1.0.0.
        private static SemVersion CaretTop(int major, int minor, int patch, bool hasMinor, bool hasPatch)
        {
            if (major > 0 || !hasMinor) return new SemVersion(major + 1, 0, 0);
            if (minor > 0 || !hasPatch) return new SemVersion(0, minor + 1, 0);
            return new SemVersion(0, 0, patch + 1);
        }

        private static bool Number(Group group, out int value)
        {
            value = 0;
            string text = group.Value;
            if (!group.Success || text.Length == 0 || !char.IsDigit(text[0])) return false;
            value = int.Parse(text);
            return true;
        }
    }
}
