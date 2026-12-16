// Window enumeration for the test-suite. Invoke-LauncherTests.ps1 compiles it with Add-Type.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;

namespace DshLauncher.Tests
{
    public sealed class WindowInfo
    {
        public IntPtr Handle;
        public uint ProcessId;
        public string ClassName;
        public string Title;
        public int Left;
        public int Top;
        public int Width;
        public int Height;
    }

    public static class WindowProbe
    {
        private delegate bool EnumWindowsProc(IntPtr hwnd, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        private struct RECT { public int Left, Top, Right, Bottom; }

        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc callback, IntPtr lParam);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr hwnd, int command);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetClassName(IntPtr hwnd, StringBuilder name, int max);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] private static extern int GetWindowText(IntPtr hwnd, StringBuilder text, int max);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint processId);
        [DllImport("user32.dll")] private static extern bool GetWindowRect(IntPtr hwnd, out RECT rect);
        [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);
        [DllImport("user32.dll")] private static extern bool PrintWindow(IntPtr hwnd, IntPtr hdcBlt, uint flags);

        // A picture of the window itself, whatever happens to be on top of it on the desktop: this
        // reads the window, and nothing else on the screen.
        private static Bitmap Print(IntPtr handle)
        {
            RECT rect;
            if (!GetWindowRect(handle, out rect)) throw new InvalidOperationException("GetWindowRect failed");
            Bitmap bitmap = new Bitmap(rect.Right - rect.Left, rect.Bottom - rect.Top, PixelFormat.Format32bppArgb);
            using (Graphics graphics = Graphics.FromImage(bitmap))
            {
                IntPtr deviceContext = graphics.GetHdc();
                try { PrintWindow(handle, deviceContext, 2); }                  // PW_RENDERFULLCONTENT
                finally { graphics.ReleaseHdc(deviceContext); }
            }
            return bitmap;
        }

        // Saves a picture of the window itself.
        public static void Capture(IntPtr handle, string path)
        {
            using (Bitmap bitmap = Print(handle)) bitmap.Save(path, ImageFormat.Png);
        }

        // How many distinct colours the window shows, counted over a grid of its pixels. A page that
        // has not been drawn yet, or that failed to, is one flat surface: a handful of colours at
        // most, where a drawn page has hundreds.
        public static int ColourCount(IntPtr handle)
        {
            using (Bitmap bitmap = Print(handle))
            {
                BitmapData data = bitmap.LockBits(new Rectangle(0, 0, bitmap.Width, bitmap.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
                try
                {
                    byte[] pixels = new byte[data.Stride * bitmap.Height];
                    Marshal.Copy(data.Scan0, pixels, 0, pixels.Length);
                    HashSet<int> colours = new HashSet<int>();
                    for (int y = 40; y < bitmap.Height - 40; y += 6)             // the title bar aside
                        for (int x = 8; x < bitmap.Width - 8; x += 8)
                        {
                            int at = y * data.Stride + x * 4;
                            colours.Add(pixels[at] | pixels[at + 1] << 8 | pixels[at + 2] << 16);
                        }
                    return colours.Count;
                }
                finally { bitmap.UnlockBits(data); }
            }
        }

        // Visible top-level windows belonging to any of the processes.
        public static List<WindowInfo> VisibleWindows(HashSet<uint> processIds)
        {
            List<WindowInfo> windows = new List<WindowInfo>();
            if (processIds.Count == 0) return windows;
            EnumWindows(delegate(IntPtr hwnd, IntPtr state)
            {
                uint processId;
                GetWindowThreadProcessId(hwnd, out processId);
                if (!processIds.Contains(processId) || !IsWindowVisible(hwnd)) return true;
                RECT rect;
                if (!GetWindowRect(hwnd, out rect)) return true;
                StringBuilder className = new StringBuilder(256);
                GetClassName(hwnd, className, className.Capacity);
                StringBuilder title = new StringBuilder(512);
                GetWindowText(hwnd, title, title.Capacity);
                windows.Add(new WindowInfo {
                    Handle = hwnd, ProcessId = processId, ClassName = className.ToString(), Title = title.ToString(),
                    Left = rect.Left, Top = rect.Top, Width = rect.Right - rect.Left, Height = rect.Bottom - rect.Top
                });
                return true;
            }, IntPtr.Zero);
            return windows;
        }

        // Asks a window to close the way a click on its X button does.
        public static bool Close(IntPtr handle)
        {
            return PostMessage(handle, 0x0010, IntPtr.Zero, IntPtr.Zero);   // WM_CLOSE
        }

        // Minimizes a window the way a click on its minimize button does.
        public static bool Minimize(IntPtr handle)
        {
            return ShowWindow(handle, 6);                                   // SW_MINIMIZE
        }

        // Whether a window is minimized.
        public static bool IsMinimized(IntPtr handle)
        {
            return IsIconic(handle);
        }
    }
}
