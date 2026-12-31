using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace Bf6ServerPicker
{
    public sealed class GameCaptureEventArgs : EventArgs
    {
        public readonly byte[] Image;

        internal GameCaptureEventArgs(byte[] image) { Image = image; }
    }

    public sealed class GameCapture : NativeWindow, IDisposable
    {
        private const int HotkeyId = 0xBF6;
        public bool Available { get; private set; }
        public event EventHandler<GameCaptureEventArgs> Captured;

        public GameCapture(IntPtr pickerWindow)
        {
            AssignHandle(pickerWindow);
            Available = RegisterHotKey(pickerWindow, HotkeyId, 0x4006, 0x77); // Ctrl+Shift+F8; ignore key repeats
            if (!Available) ReleaseHandle();
        }

        protected override void WndProc(ref Message message)
        {
            if (message.Msg == 0x0312 && message.WParam.ToInt32() == HotkeyId)
            {
                var handler = Captured;
                if (handler != null)
                {
                    var game = GetForegroundWindow();
                    if (IsBattlefield(game))
                        handler(this, new GameCaptureEventArgs(CaptureClient(game)));
                }
                return;
            }
            base.WndProc(ref message);
        }

        private static bool IsBattlefield(IntPtr window)
        {
            uint id;
            GetWindowThreadProcessId(window, out id);
            if (id == 0) return false;
            try
            {
                using (var process = Process.GetProcessById((int)id))
                    return String.Equals(process.ProcessName, "bf6", StringComparison.OrdinalIgnoreCase);
            }
            catch (ArgumentException) { return false; }
            catch (InvalidOperationException) { return false; }
        }

        public static bool IsForegroundGame()
        {
            return IsBattlefield(GetForegroundWindow());
        }

        public static byte[] CaptureForegroundGame()
        {
            var window = GetForegroundWindow();
            return IsBattlefield(window) ? CaptureClient(window) : null;
        }

        public static bool FocusGame()
        {
            foreach (var process in Process.GetProcessesByName("bf6"))
            {
                using (process)
                {
                    var window = process.MainWindowHandle;
                    if (window == IntPtr.Zero || !IsBattlefield(window)) continue;
                    if (IsIconic(window)) ShowWindowAsync(window, 9);
                    return SetForegroundWindow(window);
                }
            }
            return false;
        }

        public static void UseDarkTitleBar(IntPtr window)
        {
            int enabled = 1;
            DwmSetWindowAttribute(window, 20, ref enabled, sizeof(int));
        }

        private static byte[] CaptureClient(IntPtr window)
        {
            Rectangle bounds;
            Point topLeft = new Point(), bottomRight;
            if (!GetClientRect(window, out bounds))
                return null;
            bottomRight = new Point(bounds.Width, bounds.Height);
            if (!ClientToScreen(window, ref topLeft) || !ClientToScreen(window, ref bottomRight))
                return null;
            var client = Rectangle.FromLTRB(topLeft.X, topLeft.Y, bottomRight.X, bottomRight.Y);
            if (client.Width < 320 || client.Height < 200 || client.Width > 10000 || client.Height > 6000 ||
                !SystemInformation.VirtualScreen.Contains(client))
                return null;

            try
            {
                using (var bitmap = new Bitmap(client.Width, client.Height, PixelFormat.Format32bppRgb))
                using (var graphics = Graphics.FromImage(bitmap))
                using (var buffer = new MemoryStream())
                {
                    graphics.CopyFromScreen(topLeft, Point.Empty, client.Size);
                    if (GetForegroundWindow() != window)
                        return null;
                    bitmap.Save(buffer, ImageFormat.Png);
                    return buffer.ToArray();
                }
            }
            catch (System.ComponentModel.Win32Exception) { return null; }
            catch (ExternalException) { return null; }
        }

        public void Dispose()
        {
            if (!Available) return;
            UnregisterHotKey(Handle, HotkeyId);
            if (Handle != IntPtr.Zero) ReleaseHandle();
            Available = false;
        }

        [DllImport("user32.dll")] private static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint key);
        [DllImport("user32.dll")] private static extern bool UnregisterHotKey(IntPtr hwnd, int id);
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr hwnd, int command);
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int valueSize);
        [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] private static extern bool GetClientRect(IntPtr hwnd, out Rectangle rectangle);
        [DllImport("user32.dll")] private static extern bool ClientToScreen(IntPtr hwnd, ref Point point);
    }
}
