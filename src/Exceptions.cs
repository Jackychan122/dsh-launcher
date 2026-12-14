using System;

namespace DshLauncher
{
    // Something went wrong that the user can act on; the message is shown as it is.
    internal sealed class LauncherException : Exception
    {
        internal LauncherException(string message) : base(message) { }
    }

    // The user closed the splash while the server was still starting.
    internal sealed class LaunchCancelledException : Exception
    {
    }
}
