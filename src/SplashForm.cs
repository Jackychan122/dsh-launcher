using System;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Reflection;
using System.Windows.Forms;

namespace DshLauncher
{
    // Shown while the server starts: without it a click on the shortcut would look like nothing happened.
    internal sealed class SplashForm : Form
    {
        private bool closed;
        private Stream iconStream;

        internal bool ClosedByUser { get; private set; }

        internal SplashForm()
        {
            bool chinese = CultureInfo.CurrentUICulture.TwoLetterISOLanguageName == "zh";
            Text = Settings.ProductName;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            MinimizeBox = false;
            ShowInTaskbar = true;
            StartPosition = FormStartPosition.CenterScreen;
            AutoScaleDimensions = new SizeF(96f, 96f);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(480, 200);
            BackColor = Color.White;
            Font = SystemFonts.MessageBoxFont;

            // .NET Framework's Icon class cannot read this icon from the exe path, so the same .ico is
            // embedded as a resource. GDI+ reads the stream lazily: keep it open for the form's lifetime.
            try
            {
                iconStream = Assembly.GetExecutingAssembly().GetManifestResourceStream("AppIcon.ico");
                Icon = new Icon(iconStream, new Size(32, 32));
            }
            catch { Icon = SystemIcons.Application; }

            PictureBox picture = new PictureBox();
            picture.Bounds = new Rectangle(30, 38, 124, 124);
            picture.SizeMode = PictureBoxSizeMode.Zoom;
            picture.Image = LoadLogo();
            Controls.Add(picture);

            Label title = new Label();
            title.Text = Settings.ProductName;
            title.AutoSize = true;
            title.Font = new Font(Font.FontFamily, 15.75f, FontStyle.Bold);
            title.ForeColor = Color.FromArgb(32, 36, 40);
            title.Location = new Point(180, 56);
            Controls.Add(title);

            Label status = new Label();
            status.Text = chinese ? "正在啟動 DeepSeek Harness（約需 15 秒），請稍候…" : "Starting DeepSeek Harness… (takes about 15 seconds)";
            status.AutoSize = true;
            status.ForeColor = Color.FromArgb(96, 104, 112);
            status.Location = new Point(182, 100);
            Controls.Add(status);

            ProgressBar progress = new ProgressBar();
            progress.Style = ProgressBarStyle.Marquee;
            progress.Bounds = new Rectangle(182, 132, 260, 12);
            Controls.Add(progress);

            FormClosing += delegate(object sender, FormClosingEventArgs e)
            {
                if (!closed) ClosedByUser = true;
            };
        }

        // The 512 px artwork embedded by build.ps1, reduced to what the picture box can show.
        private static Image LoadLogo()
        {
            using (Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("SplashLogo.png"))
            using (Image source = Image.FromStream(stream))
            {
                Bitmap logo = new Bitmap(256, 256);
                using (Graphics g = Graphics.FromImage(logo))
                {
                    g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                    g.PixelOffsetMode = System.Drawing.Drawing2D.PixelOffsetMode.HighQuality;
                    g.CompositingQuality = System.Drawing.Drawing2D.CompositingQuality.HighQuality;
                    g.DrawImage(source, new Rectangle(0, 0, 256, 256));
                }
                return logo;
            }
        }

        internal void CloseByCode()
        {
            closed = true;
            try { Close(); } catch { }
        }

        protected override void Dispose(bool disposing)
        {
            if (disposing && iconStream != null) { iconStream.Dispose(); iconStream = null; }
            base.Dispose(disposing);
        }
    }
}
