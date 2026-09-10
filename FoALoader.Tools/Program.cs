using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text.Json;
using System.Text;
using System.Text.Json.Nodes;
using System.Windows.Forms;

namespace FoALoader.Tools;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        var cliMode = args.Length > 0 && args[0].StartsWith("--", StringComparison.Ordinal);
        CrashLogger.Install();

        try
        {
            ApplicationConfiguration.Initialize();
            if (args.Length == 2 && string.Equals(args[0], "--capture-ui-screenshot", StringComparison.OrdinalIgnoreCase))
                return UiRegressionCapture.Capture(args[1]);
            if (args.Length == 2 && string.Equals(args[0], "--paint-tiny-regression", StringComparison.OrdinalIgnoreCase))
                return UiRegressionCapture.PaintTinyRegression(args[1]);
            if (args.Length == 2 && string.Equals(args[0], "--migration-controls-regression", StringComparison.OrdinalIgnoreCase))
                return UiRegressionCapture.MigrationControlsRegression(args[1]);
            if (args.Length == 3 && string.Equals(args[0], "--vortex-report-regression", StringComparison.OrdinalIgnoreCase))
                return UiRegressionCapture.VortexReportRegression(args[1], args[2]);
            if (args.Length == 4 && string.Equals(args[0], "--migration-workflow-regression", StringComparison.OrdinalIgnoreCase))
                return UiRegressionCapture.MigrationWorkflowRegression(args[1], args[2], args[3]);
            if (args.Length == 2 && string.Equals(args[0], "--report-page-navigation-regression", StringComparison.OrdinalIgnoreCase))
                return UiRegressionCapture.ReportPageNavigationRegression(args[1]);
            if (args.Length == 3 && string.Equals(args[0], "--startup-self-repair", StringComparison.OrdinalIgnoreCase))
                return UiRegressionCapture.RunStartupSelfRepair(args[1], args[2]);

            Application.Run(new MainForm());
            return 0;
        }
        catch (Exception ex)
        {
            CrashLogger.LogException("main", ex);
            if (!cliMode)
                CrashLogger.ShowRecoveryMessage(ex);
            return 1;
        }
    }
}

internal static class UiRegressionCapture
{
    public static int VortexReportRegression(string root, string outputPath)
    {
        var fullOutputPath = PrepareOutputPath(outputPath);
        var exitCode = 1;
        using var form = new MainForm { StartPosition = FormStartPosition.Manual, Location = new Point(-32000, -32000) };
        form.Shown += async (_, _) =>
        {
            try
            {
                var report = await form.RunVortexReportRegressionAsync(root, fullOutputPath + ".png");
                File.WriteAllText(fullOutputPath, JsonSerializer.Serialize(new { status = "PASS", report }, new JsonSerializerOptions { WriteIndented = true }));
                exitCode = 0;
            }
            catch (Exception ex) { File.WriteAllText(fullOutputPath, JsonSerializer.Serialize(new { status = "FAIL", error = ex.ToString() })); }
            finally { form.Close(); }
        };
        Application.Run(form);
        return exitCode;
    }

    public static int MigrationWorkflowRegression(string root, string package, string outputPath)
    {
        var fullOutputPath = PrepareOutputPath(outputPath);
        var exitCode = 1;
        using var form = new MainForm
        {
            StartPosition = FormStartPosition.Manual,
            Location = new Point(-32000, -32000)
        };
        form.Shown += async (_, _) =>
        {
            try
            {
                var results = await form.RunMigrationWorkflowRegressionAsync(root, package);
                File.WriteAllText(fullOutputPath, JsonSerializer.Serialize(new { status = "PASS", results }, new JsonSerializerOptions { WriteIndented = true }));
                exitCode = 0;
            }
            catch (Exception ex)
            {
                File.WriteAllText(fullOutputPath, JsonSerializer.Serialize(new { status = "FAIL", error = ex.ToString() }, new JsonSerializerOptions { WriteIndented = true }));
            }
            finally { form.Close(); }
        };
        Application.Run(form);
        return exitCode;
    }

    public static int MigrationControlsRegression(string outputPath)
    {
        var fullOutputPath = PrepareOutputPath(outputPath);
        using var form = new MainForm
        {
            StartPosition = FormStartPosition.Manual,
            Location = new Point(-32000, -32000),
            Size = new Size(1280, 960)
        };
        form.Show();
        Application.DoEvents();
        form.PerformLayout();
        var controls = Descendants(form).OfType<Button>().ToArray();
        var labels = new[] { "Back Up Loader", "Validate Backup", "Migrate Backend", "Roll Back Loader", "Vortex & Links" };
        var rows = labels.Select(label =>
        {
            var button = controls.Single(control => control.Text == label);
            return new { label, button.Enabled, button.Visible, button.Width, button.Height };
        }).ToArray();
        var last = controls.Single(control => control.Text == "Vortex & Links");
        var rail = last.Parent?.Parent as ScrollableControl;
        if (rail is null || !rail.AutoScroll) throw new InvalidOperationException("Command list must scroll.");
        rail.ScrollControlIntoView(last);
        Application.DoEvents();
        var lastBounds = rail.RectangleToClient(last.RectangleToScreen(last.ClientRectangle));
        var lastReachable = rail.ClientRectangle.IntersectsWith(lastBounds);
        using (var bitmap = new Bitmap(form.Width, form.Height))
        {
            form.DrawToBitmap(bitmap, new Rectangle(Point.Empty, form.Size));
            bitmap.Save(fullOutputPath + ".vortex.png", System.Drawing.Imaging.ImageFormat.Png);
        }
        rail.ScrollControlIntoView(controls.Single(control => control.Text == "Back Up Loader"));
        Application.DoEvents();
        using (var bitmap = new Bitmap(form.Width, form.Height))
        {
            form.DrawToBitmap(bitmap, new Rectangle(Point.Empty, form.Size));
            bitmap.Save(fullOutputPath + ".png", System.Drawing.Imaging.ImageFormat.Png);
        }
        var passed = lastReachable && rows.All(row => row.Enabled && row.Visible && row.Width >= 160 && row.Height >= 38);
        File.WriteAllText(fullOutputPath, JsonSerializer.Serialize(new { status = passed ? "PASS" : "FAIL", lastReachable, controls = rows }, new JsonSerializerOptions { WriteIndented = true }));
        form.Close();
        return passed ? 0 : 1;
    }

    private static IEnumerable<Control> Descendants(Control parent)
    {
        foreach (Control child in parent.Controls)
        {
            yield return child;
            foreach (var descendant in Descendants(child)) yield return descendant;
        }
    }

    public static int Capture(string outputPath)
    {
        try
        {
            var fullOutputPath = PrepareOutputPath(outputPath);

            using var form = new MainForm
            {
                StartPosition = FormStartPosition.Manual,
                Location = new Point(-32000, -32000),
                Size = new Size(1920, 1800)
            };
            form.Show();
            Application.DoEvents();
            form.PerformLayout();

            using var bitmap = new Bitmap(form.Width, form.Height);
            form.DrawToBitmap(bitmap, new Rectangle(Point.Empty, form.Size));
            using var stream = new MemoryStream();
            bitmap.Save(stream, System.Drawing.Imaging.ImageFormat.Png);
            File.WriteAllBytes(fullOutputPath, stream.ToArray());
            form.Close();
            return 0;
        }
        catch (Exception ex)
        {
            TryDeleteBrokenCapture(outputPath);
            Console.Error.WriteLine(ex);
            return 1;
        }
    }

    public static int PaintTinyRegression(string outputPath)
    {
        try
        {
            var fullOutputPath = PrepareOutputPath(outputPath);
            var sizes = new[]
            {
                new Size(1, 1),
                new Size(2, 2),
                new Size(3, 3),
                new Size(8, 2),
                new Size(2, 8)
            };

            foreach (var size in sizes)
            {
                using var panel = new FantasyPanel(null)
                {
                    Size = size
                };
                using var bitmap = new Bitmap(size.Width, size.Height);
                panel.DrawToBitmap(bitmap, new Rectangle(Point.Empty, size));
            }

            File.WriteAllText(fullOutputPath, "PASS: tiny FantasyPanel paint regression completed.");
            return 0;
        }
        catch (Exception ex)
        {
            TryDeleteBrokenCapture(outputPath);
            Console.Error.WriteLine(ex);
            return 1;
        }
    }

    public static int RunStartupSelfRepair(string root, string outputPath)
    {
        try
        {
            var fullOutputPath = PrepareOutputPath(outputPath);
            var result = StartupSelfRepair.Run(root);
            var payload = new
            {
                status = result.Status,
                root,
                checkedAtUtc = DateTime.UtcNow.ToString("o"),
                actions = result.Actions,
                findings = result.Findings
            };
            File.WriteAllText(fullOutputPath, JsonSerializer.Serialize(payload, new JsonSerializerOptions { WriteIndented = true }));
            return result.HasErrors ? 1 : 0;
        }
        catch (Exception ex)
        {
            TryDeleteBrokenCapture(outputPath);
            CrashLogger.LogException("startup-self-repair-cli", ex, root);
            Console.Error.WriteLine(ex);
            return 1;
        }
    }

    public static int ReportPageNavigationRegression(string outputPath)
    {
        try
        {
            var fullOutputPath = PrepareOutputPath(outputPath);
            var outputDirectory = Path.GetDirectoryName(fullOutputPath);
            if (string.IsNullOrWhiteSpace(outputDirectory))
                outputDirectory = Directory.GetCurrentDirectory();
            Directory.CreateDirectory(outputDirectory);

            var screenshotRoot = Path.Combine(
                Path.GetTempPath(),
                "FoALoader",
                "report-page-navigation",
                Path.GetFileName(fullOutputPath) + ".pages");
            Directory.CreateDirectory(screenshotRoot);

            var reports = MainForm.ReportPageTitles
                .Select(title => new ReportSnapshot(title, BuildRegressionReportText(title)))
                .ToArray();

            using var assets = UiAssets.Load();
            using var icon = IconTools.TryCreateIcon(assets.Logo);
            using var viewer = new ReportViewerForm(
                assets.Panel,
                assets.Button,
                assets.ButtonHover,
                icon,
                reports,
                () => reports,
                () => Task.CompletedTask)
            {
                StartPosition = FormStartPosition.Manual,
                Location = new Point(-32000, -32000),
                Size = new Size(1440, 980)
            };

            viewer.Show();
            Application.DoEvents();
            viewer.PerformLayout();

            var pageResults = new List<object>();
            for (var index = 0; index < MainForm.ReportPageTitles.Length; index++)
            {
                var title = MainForm.ReportPageTitles[index];
                viewer.SelectPage(title);
                Application.DoEvents();
                viewer.PerformLayout();

                var screenshotPath = Path.Combine(screenshotRoot, $"{index + 1:00}-{ToSafeFileName(title)}.png");
                using (var bitmap = new Bitmap(viewer.Width, viewer.Height))
                {
                    viewer.DrawToBitmap(bitmap, new Rectangle(Point.Empty, viewer.Size));
                    using var stream = new MemoryStream();
                    bitmap.Save(stream, System.Drawing.Imaging.ImageFormat.Png);
                    File.WriteAllBytes(screenshotPath, stream.ToArray());
                }

                var text = viewer.GetReportText(title) ?? string.Empty;
                var selectedTitle = viewer.SelectedTitle;
                var screenshot = new FileInfo(screenshotPath);
                pageResults.Add(new
                {
                    launcherButton = title,
                    selectedTitle,
                    titleMatched = string.Equals(title, selectedTitle, StringComparison.OrdinalIgnoreCase),
                    reportTextMatched = text.Contains(title, StringComparison.OrdinalIgnoreCase),
                    screenshotPath,
                    screenshotExists = screenshot.Exists,
                    screenshotBytes = screenshot.Exists ? screenshot.Length : 0,
                    width = viewer.Width,
                    height = viewer.Height
                });
            }

            var payload = new
            {
                status = pageResults.All(result =>
                {
                    var json = JsonSerializer.SerializeToNode(result)?.AsObject();
                    return json?["titleMatched"]?.GetValue<bool>() == true &&
                        json?["reportTextMatched"]?.GetValue<bool>() == true &&
                        json?["screenshotExists"]?.GetValue<bool>() == true &&
                        json?["screenshotBytes"]?.GetValue<long>() > 4096;
                }) ? "PASS" : "FAIL",
                checkedAtUtc = DateTime.UtcNow.ToString("o"),
                expectedPages = MainForm.ReportPageTitles,
                screenshotRoot,
                pageCount = pageResults.Count,
                pages = pageResults
            };

            File.WriteAllText(fullOutputPath, JsonSerializer.Serialize(payload, new JsonSerializerOptions { WriteIndented = true }));
            viewer.Close();
            return string.Equals(payload.status, "PASS", StringComparison.OrdinalIgnoreCase) ? 0 : 1;
        }
        catch (Exception ex)
        {
            TryDeleteBrokenCapture(outputPath);
            Console.Error.WriteLine(ex);
            return 1;
        }
    }

    private static string BuildRegressionReportText(string title)
    {
        return string.Join(
            Environment.NewLine,
            "FoA Loader Report Page Regression",
            $"Page: {title}",
            $"Regression marker: {ToSafeFileName(title).ToUpperInvariant()}",
            string.Empty,
            "This page is intentionally populated so the screenshot gate proves the selected report page is readable.");
    }

    private static string ToSafeFileName(string value)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var builder = new StringBuilder(value.Length);
        foreach (var character in value)
            builder.Append(invalid.Contains(character) || char.IsWhiteSpace(character) ? '-' : character);

        return builder.ToString().Trim('-');
    }

    private static string PrepareOutputPath(string outputPath)
    {
        var fullOutputPath = Path.GetFullPath(outputPath);
        var directory = Path.GetDirectoryName(fullOutputPath);
        if (!string.IsNullOrWhiteSpace(directory))
            Directory.CreateDirectory(directory);
        return fullOutputPath;
    }

    private static void TryDeleteBrokenCapture(string outputPath)
    {
        try
        {
            if (File.Exists(outputPath) && new FileInfo(outputPath).Length == 0)
                File.Delete(outputPath);
        }
        catch
        {
        }
    }
}

internal static class CrashLogger
{
    private static readonly object SyncRoot = new();
    private static bool _installed;
    private static bool _showingRecoveryMessage;

    public static void Install()
    {
        if (_installed)
            return;

        _installed = true;
        Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
        Application.ThreadException += (_, args) =>
        {
            LogException("ui-thread", args.Exception);
            ShowRecoveryMessage(args.Exception);
        };
        AppDomain.CurrentDomain.UnhandledException += (_, args) =>
        {
            if (args.ExceptionObject is Exception ex)
                LogException("appdomain-unhandled", ex, $"isTerminating={args.IsTerminating}");
            else
                LogMessage("appdomain-unhandled", $"Unhandled non-Exception object: {args.ExceptionObject}");
        };
        TaskScheduler.UnobservedTaskException += (_, args) =>
        {
            LogException("task-unobserved", args.Exception);
            args.SetObserved();
        };
    }

    public static void LogException(string stage, Exception exception, string? context = null)
    {
        var builder = new StringBuilder();
        builder.AppendLine();
        builder.AppendLine("==== FoALoader.Tools exception ====");
        builder.AppendLine($"UTC: {DateTime.UtcNow:o}");
        builder.AppendLine($"Stage: {stage}");
        builder.AppendLine($"Version: {typeof(Program).Assembly.GetName().Version}");
        builder.AppendLine($"Base directory: {AppContext.BaseDirectory}");
        if (!string.IsNullOrWhiteSpace(context))
            builder.AppendLine($"Context: {context}");
        builder.AppendLine(exception.ToString());
        Write(builder.ToString());
    }

    public static void LogMessage(string stage, string message)
    {
        Write($"{Environment.NewLine}==== FoALoader.Tools {stage} ===={Environment.NewLine}UTC: {DateTime.UtcNow:o}{Environment.NewLine}{message}{Environment.NewLine}");
    }

    public static void ShowRecoveryMessage(Exception exception)
    {
        if (!Environment.UserInteractive || _showingRecoveryMessage)
            return;

        try
        {
            _showingRecoveryMessage = true;
            MessageBox.Show(
                $"FoA Loader Tools recovered from an unexpected error.{Environment.NewLine}{Environment.NewLine}" +
                $"Details were written to:{Environment.NewLine}{GetLogPath()}{Environment.NewLine}{Environment.NewLine}" +
                $"If Windows blocks that path, check:{Environment.NewLine}{GetFallbackLogPath()}{Environment.NewLine}{Environment.NewLine}" +
                "The tool will keep running where Windows allows it. If it closes, reopen it and send the crash log.",
                "FoA Loader Tools",
                MessageBoxButtons.OK,
                MessageBoxIcon.Warning);
        }
        catch
        {
            // Logging must never fail because the fallback dialog failed.
        }
        finally
        {
            _showingRecoveryMessage = false;
        }
    }

    private static void Write(string text)
    {
        var primaryPath = GetLogPath();
        if (TryAppend(primaryPath, text))
            return;

        var fallbackPath = GetFallbackLogPath();
        var fallbackText =
            $"{Environment.NewLine}==== FoALoader.Tools crash-log fallback ===={Environment.NewLine}" +
            $"UTC: {DateTime.UtcNow:o}{Environment.NewLine}" +
            $"Primary log path was unavailable: {primaryPath}{Environment.NewLine}" +
            text;
        TryAppend(fallbackPath, fallbackText);
    }

    private static bool TryAppend(string path, string text)
    {
        try
        {
            FoALoader.Integration.WindowsLinks.AssertPrivatePath(path);
            if (path.StartsWith(AppContext.BaseDirectory, StringComparison.OrdinalIgnoreCase))
                new FoALoader.Integration.DeploymentGuard(AppContext.BaseDirectory).AssertPath(path);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            lock (SyncRoot)
                File.AppendAllText(path, text);
            return true;
        }
        catch
        {
            return false;
        }
    }

    public static string GetLogPath()
    {
        return Path.Combine(
            AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar),
            "FoALoader",
            "logs",
            "tools",
            "FoALoader.Tools.crash.log");
    }

    private static string GetFallbackLogPath()
    {
        return Path.Combine(
            Path.GetTempPath(),
            "FoALoader",
            "logs",
            "tools",
            "FoALoader.Tools.crash.log");
    }
}

internal sealed class MainForm : Form
{
    private const int ActionButtonCount = 24;
    private const int SkipIntroExpectedLength = 4_826_404;
    private const int SkipIntroSplashFlagOffset = 0x53C;
    private const string SkipIntroExpectedOriginalSha256 = "4AEA695BD0E4E9950EE7EC2A389D62338D5747399B7E526883281E1A1C868836";
    private const string SkipIntroExpectedPatchedSha256 = "613F3141D33C41FBC19807FBA750641CC6EE10C6A5383B7E2C6AE3055E832621";
    private const string SkipIntroBackupName = "globalgamemanagers.skip-intro-original";
    private static readonly string ToolScriptRootRelativePath = Path.Combine("FoALoader", "scripts");
    internal static readonly string[] ReportPageTitles =
    {
        "Command Output",
        "Diagnostics Summary",
        "Plugin Inventory",
        "Plugin Compatibility",
        "Duplicate Resolver",
        "Quarantine Manager",
        "Log Diagnostics",
        "Package Health",
        "Signing Readiness",
        "Loader Check"
    };

    private readonly TextBox _deploymentRoot = new();
    private readonly TextBox _packageRoot = new();
    private readonly Label _state = new();
    private readonly Label _summary = new();
    private readonly FindingsListView _findings = new();
    private readonly RichTextBox _output = new();
    private readonly RichTextBox _diagnosticsSummary = new();
    private readonly RichTextBox _pluginInventory = new();
    private readonly RichTextBox _pluginCompatibility = new();
    private readonly RichTextBox _duplicateResolver = new();
    private readonly RichTextBox _quarantineManager = new();
    private readonly RichTextBox _logDiagnostics = new();
    private readonly RichTextBox _packageHealth = new();
    private readonly RichTextBox _signingReadiness = new();
    private readonly RichTextBox _loaderCheck = new();
    private readonly Dictionary<string, HealthDashboardCard> _healthCards = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<FantasyButton> _actionButtons = new();
    private readonly UiAssets _assets;
    private readonly string _appRoot;
    private readonly Icon? _windowIcon;
    private StartupRepairResult? _startupRepairResult;
    private string? _lastSupportBundlePath;
    private ReportViewerForm? _reportViewer;
    private Control? _initialFocus;
    private bool _migrationFixtureConfirmation;

    public MainForm()
    {
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96f, 96f);

        _appRoot = AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        _assets = UiAssets.Load();
        _windowIcon = IconTools.TryCreateIcon(_assets.Logo);

        if (_windowIcon is not null)
            Icon = _windowIcon;

        Text = "FoA Loader Tools";
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(1160, 940);
        Size = GetInitialSize();
        BackColor = Theme.Window;
        ForeColor = Theme.Text;
        Font = new Font("Segoe UI", 9.5f, FontStyle.Regular);
        DoubleBuffered = true;

        BuildLayout();
        Shown += (_, _) =>
        {
            ResizeFindingsColumns();
            _initialFocus?.Focus();
        };
        SetDefaultRoots();
        _startupRepairResult = StartupSelfRepair.Run(_deploymentRoot.Text.Trim());
        ShowStartupRepairResult(_startupRepairResult);
        RefreshReportViewer();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _reportViewer?.Dispose();
            _windowIcon?.Dispose();
            _assets.Dispose();
        }

        base.Dispose(disposing);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        if (ClientSize.Width <= 0 || ClientSize.Height <= 0)
            return;

        using var brush = new LinearGradientBrush(ClientRectangle, Theme.Window, Theme.WindowBottom, 90f);
        e.Graphics.FillRectangle(brush, ClientRectangle);

        if (_assets.Banner is not null)
        {
            using var attributes = ImageTools.Fade(0.16f);
            var target = new Rectangle(0, 0, ClientSize.Width, 152);
            ImageTools.DrawImageCover(e.Graphics, _assets.Banner, target, attributes);
        }
    }

    private static Size GetInitialSize()
    {
        var area = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1220, 760);
        var width = Math.Min(area.Width - 48, Math.Max(1280, (int)Math.Round(area.Width * 0.88)));
        var height = Math.Min(area.Height - 64, Math.Max(820, (int)Math.Round(area.Height * 0.86)));
        return new Size(width, height);
    }

    private void BuildLayout()
    {
        var metrics = MeasureLayout();
        var root = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 3,
            Padding = new Padding(16, 12, 16, 16),
            BackColor = Color.Transparent
        };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.HeaderHeight));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.PathPanelHeight));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        Controls.Add(root);

        root.Controls.Add(BuildHeader(), 0, 0);
        root.Controls.Add(BuildPathPanel(metrics), 0, 1);
        root.Controls.Add(BuildMainPanel(metrics), 0, 2);
    }

    private static LayoutMetrics MeasureLayout()
    {
        using var titleFont = HeaderTitleFont();
        using var subtitleFont = HeaderSubtitleFont();
        using var pathLabelFont = PathLabelFont();
        using var compactButtonFont = ButtonFont(compact: true);
        using var actionButtonFont = ButtonFont(compact: false);
        using var stateFont = StateFont();
        using var summaryFont = SummaryFont();

        var headerText = TextHeight("FoA Loader", titleFont) + TextHeight("theB0yys", subtitleFont) + 24;
        var headerHeight = Math.Max(104, headerText);
        var pathRowContent = Math.Max(TextHeight("Game root", pathLabelFont), TextHeight("Browse", compactButtonFont));
        var pathRowHeight = Math.Max(58, pathRowContent + 34);
        var pathPanelHeight = Math.Max(164, (pathRowHeight * 2) + 34);
        var actionLabels = new[]
        {
            "Full Diagnostics",
            "Run Game Check",
            "Validate",
            "Repair",
            "Deploy",
            "Unblock",
            "Verify Package",
            "Plugin Inventory",
            "Resolve Duplicates",
            "Quarantine Manager",
            "Log Diagnostics",
            "Support Bundle",
            "Clean Diagnostics",
            "Organize Logs",
            "Signing Status",
            "Open Reports",
            "Open Bundles",
            "Open Logs"
        };
        var maxActionTextWidth = actionLabels.Select(label => TextWidth(label, actionButtonFont)).Max();
        var actionRowHeight = Math.Max(50, TextHeight("Full Diagnostics", actionButtonFont) + 26);
        var stateRowHeight = Math.Max(48, TextHeight("PASS / PACKAGE_HEALTHY", stateFont) + 18);
        var summaryRowHeight = Math.Max(40, TextHeight("No check has run in this session.", summaryFont) + 14);
        var dashboardRowHeight = Math.Max(142, TextHeight("Plugin Inventory", pathLabelFont) + TextHeight("Run Plugin Inventory.", summaryFont) + TextHeight("Inventory", compactButtonFont) + 76);
        var reportLauncherHeight = Math.Max(126, TextHeight("Report Pages", pathLabelFont) + (TextHeight("Diagnostics Summary", compactButtonFont) * 2) + 92);
        var pathLabelWidth = Math.Max(220, Math.Max(TextWidth("Game root", pathLabelFont), TextWidth("Package", pathLabelFont)) + 44);
        var browseButtonWidth = Math.Max(184, TextWidth("Browse", compactButtonFont) + 64);
        var commandRailWidth = Math.Max(380, maxActionTextWidth + 112);

        return new LayoutMetrics(
            headerHeight,
            pathPanelHeight,
            pathRowHeight,
            actionRowHeight,
            stateRowHeight,
            summaryRowHeight,
            dashboardRowHeight,
            reportLauncherHeight,
            pathLabelWidth,
            browseButtonWidth,
            commandRailWidth);
    }

    private static int TextHeight(string text, Font font)
    {
        return TextRenderer.MeasureText(text, font, new Size(4096, 4096), TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix).Height;
    }

    private static int TextWidth(string text, Font font)
    {
        return TextRenderer.MeasureText(text, font, new Size(4096, 4096), TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix).Width;
    }

    private static Font HeaderTitleFont()
    {
        return new Font("Segoe UI Semibold", 20f, FontStyle.Bold);
    }

    private static Font HeaderSubtitleFont()
    {
        return new Font("Segoe UI Semibold", 9f, FontStyle.Bold);
    }

    private static Font PathLabelFont()
    {
        return new Font("Segoe UI Semibold", 9f, FontStyle.Bold);
    }

    private static Font ButtonFont(bool compact)
    {
        return compact
            ? new Font("Segoe UI Semibold", 8.7f, FontStyle.Bold)
            : new Font("Segoe UI Semibold", 9.2f, FontStyle.Bold);
    }

    private static Font StateFont()
    {
        return new Font("Segoe UI Semibold", 16f, FontStyle.Bold);
    }

    private static Font SummaryFont()
    {
        return new Font("Segoe UI", 9.5f, FontStyle.Regular);
    }

    private Control BuildHeader()
    {
        var header = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            RowCount = 1,
            Margin = new Padding(0, 0, 0, 8),
            BackColor = Color.Transparent
        };
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 92));
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

        var logo = new PictureBox
        {
            Dock = DockStyle.Fill,
            Image = _assets.Logo,
            SizeMode = PictureBoxSizeMode.Zoom,
            Padding = new Padding(6),
            BackColor = Color.Transparent
        };
        header.Controls.Add(logo, 0, 0);

        var text = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 2,
            Margin = new Padding(10, 0, 0, 0),
            BackColor = Color.Transparent
        };
        text.RowStyles.Add(new RowStyle(SizeType.Percent, 68));
        text.RowStyles.Add(new RowStyle(SizeType.Percent, 32));
        header.Controls.Add(text, 1, 0);

        var title = new Label
        {
            Text = "FoA Loader",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Gold,
            Font = HeaderTitleFont(),
            TextAlign = ContentAlignment.BottomLeft,
            AutoEllipsis = false
        };
        text.Controls.Add(title, 0, 0);

        var subtitle = new Label
        {
            Text = "theB0yys",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Teal,
            Font = HeaderSubtitleFont(),
            TextAlign = ContentAlignment.TopLeft,
            AutoEllipsis = false
        };
        text.Controls.Add(subtitle, 0, 1);

        return header;
    }

    private Control BuildPathPanel(LayoutMetrics metrics)
    {
        var inputs = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(0, 0, 0, 10),
            Padding = new Padding(16, 12, 16, 12)
        };

        var inputGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 3,
            RowCount = 2,
            BackColor = Color.Transparent
        };
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, metrics.PathLabelWidth));
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, metrics.BrowseButtonWidth));
        inputGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.PathRowHeight));
        inputGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.PathRowHeight));
        inputs.Controls.Add(inputGrid);

        AddPathRow(inputGrid, 0, "Game root", _deploymentRoot, () => BrowseFolder(_deploymentRoot));
        AddPathRow(inputGrid, 1, "Package", _packageRoot, () => BrowseFolder(_packageRoot));

        return inputs;
    }

    private Control BuildMainPanel(LayoutMetrics metrics)
    {
        var main = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            RowCount = 1,
            Margin = new Padding(0),
            BackColor = Color.Transparent
        };
        main.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, metrics.CommandRailWidth));
        main.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

        var actions = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            AutoScroll = true,
            Margin = new Padding(0, 0, 12, 0),
            Padding = new Padding(14, 14, 14, 12)
        };
        main.Controls.Add(actions, 0, 0);

        var actionGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Top,
            AutoSize = true,
            ColumnCount = 1,
            RowCount = ActionButtonCount,
            BackColor = Color.Transparent
        };
        for (var i = 0; i < ActionButtonCount; i++)
            actionGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.ActionRowHeight));
        actions.Controls.Add(actionGrid);

        var validateButton = ActionButton("Full Diagnostics", RunFullDiagnosticsAsync);
        _initialFocus = validateButton;
        actionGrid.Controls.Add(validateButton, 0, 0);
        actionGrid.Controls.Add(ActionButton("Run Game Check", RunGameWithLoaderCheckAsync), 0, 1);
        actionGrid.Controls.Add(ActionButton("Validate", () => RunInstallerModeAsync("Check")), 0, 2);
        actionGrid.Controls.Add(ActionButton("Repair", () => RunInstallerModeAsync("Repair")), 0, 3);
        actionGrid.Controls.Add(ActionButton("Deploy", () => RunInstallerModeAsync("Deploy")), 0, 4);
        actionGrid.Controls.Add(ActionButton("Back Up Loader", () => RunMigrationModeAsync("Backup")), 0, 5);
        actionGrid.Controls.Add(ActionButton("Validate Backup", () => RunMigrationModeAsync("ValidateBackup")), 0, 6);
        actionGrid.Controls.Add(ActionButton("Migrate Backend", () => RunMigrationModeAsync("Migrate")), 0, 7);
        actionGrid.Controls.Add(ActionButton("Roll Back Loader", () => RunMigrationModeAsync("Rollback")), 0, 8);
        actionGrid.Controls.Add(ActionButton("Unblock", () => RunInstallerModeAsync("Unblock")), 0, 9);
        actionGrid.Controls.Add(ActionButton("Verify Package", RunPackageVerifyAsync), 0, 10);
        actionGrid.Controls.Add(ActionButton("Plugin Inventory", RunPluginInventoryAsync), 0, 11);
        actionGrid.Controls.Add(ActionButton("Resolve Duplicates", RunDuplicateResolverAsync), 0, 12);
        actionGrid.Controls.Add(ActionButton("Quarantine Manager", RunQuarantineManagerAsync), 0, 13);
        actionGrid.Controls.Add(ActionButton("Log Diagnostics", RunLogDiagnosticsAsync), 0, 14);
        actionGrid.Controls.Add(ActionButton("Support Bundle", RunSupportBundleAsync), 0, 15);
        actionGrid.Controls.Add(ActionButton("Clean Diagnostics", () => RunInstallerModeAsync("CleanDiagnostics")), 0, 16);
        actionGrid.Controls.Add(ActionButton("Organize Logs", () => RunInstallerModeAsync("OrganizeLogs")), 0, 17);
        actionGrid.Controls.Add(ActionButton("Skip Intro Patch", RunSkipIntroPatchAsync), 0, 18);
        actionGrid.Controls.Add(ActionButton("Signing Status", RunSigningReadinessAsync), 0, 19);
        actionGrid.Controls.Add(ActionButton("Open Reports", OpenReportFolder), 0, 20);
        actionGrid.Controls.Add(ActionButton("Open Bundles", OpenSupportBundleFolder), 0, 21);
        actionGrid.Controls.Add(ActionButton("Open Logs", OpenLogFolder), 0, 22);
        actionGrid.Controls.Add(ActionButton("Vortex & Links", RunVortexCheckAsync), 0, 23);

        var status = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(0),
            Padding = new Padding(16, 14, 16, 16)
        };
        main.Controls.Add(status, 1, 0);

        var statusGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 5,
            BackColor = Color.Transparent
        };
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.StateRowHeight));
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.SummaryRowHeight));
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.DashboardRowHeight));
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, metrics.ReportLauncherHeight));
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        status.Controls.Add(statusGrid);

        _state.Text = "Ready";
        _state.Dock = DockStyle.Fill;
        _state.ForeColor = Theme.Gold;
        _state.Font = StateFont();
        _state.TextAlign = ContentAlignment.MiddleLeft;
        _state.AutoEllipsis = false;
        statusGrid.Controls.Add(_state, 0, 0);

        _summary.Text = "No check has run in this session.";
        _summary.Dock = DockStyle.Fill;
        _summary.ForeColor = Theme.MutedText;
        _summary.Font = SummaryFont();
        _summary.TextAlign = ContentAlignment.MiddleLeft;
        _summary.AutoEllipsis = true;
        statusGrid.Controls.Add(_summary, 0, 1);

        statusGrid.Controls.Add(BuildHealthDashboard(), 0, 2);
        statusGrid.Controls.Add(BuildReportLauncherPanel(), 0, 3);

        _findings.Dock = DockStyle.Fill;
        _findings.Columns.Add("Severity", 92);
        _findings.Columns.Add("Code", 88);
        _findings.Columns.Add("Stage", 132);
        _findings.Columns.Add("Path", 230);
        _findings.Columns.Add("Message", 440);
        _findings.Resize += (_, _) => ResizeFindingsColumns();
        statusGrid.Controls.Add(_findings, 0, 4);

        return main;
    }

    private Control BuildHealthDashboard()
    {
        var dashboard = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 4,
            RowCount = 1,
            BackColor = Color.Transparent,
            Margin = new Padding(0, 4, 0, 12),
            Padding = Padding.Empty
        };

        for (var i = 0; i < 4; i++)
            dashboard.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 25));

        AddHealthCard(dashboard, 0, "Loader", "Full Diagnostics", RunFullDiagnosticsAsync, "Diagnostics Summary");
        AddHealthCard(dashboard, 1, "Package", "Verify Package", RunPackageVerifyAsync, "Package Health");
        AddHealthCard(dashboard, 2, "Plugins", "Inventory", RunPluginInventoryAsync, "Plugin Inventory");
        AddHealthCard(dashboard, 3, "Logs", "Log Check", RunLogDiagnosticsAsync, "Log Diagnostics");

        return dashboard;
    }

    private void AddHealthCard(TableLayoutPanel dashboard, int column, string title, string actionText, Func<Task> action, string reportTab)
    {
        var button = ActionButton(actionText, action, compact: true);
        button.MinimumSize = new Size(118, 34);
        button.Margin = new Padding(0, 4, 0, 0);

        var card = new HealthDashboardCard(title, button, () => OpenReportPage(reportTab))
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(column == 0 ? 0 : 6, 0, column == 3 ? 0 : 6, 0)
        };
        card.SetState("WARN", "Not checked yet.");

        _healthCards[title] = card;
        dashboard.Controls.Add(card, column, 0);
    }

    private Control BuildReportLauncherPanel()
    {
        var panel = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            RowCount = 2,
            BackColor = Color.Transparent,
            Margin = new Padding(0, 0, 0, 12)
        };
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        panel.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, ReportPageButtonWidth("Copy Bundle Path") + 16));
        panel.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
        panel.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

        var title = new Label
        {
            Text = "Report Pages",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Gold,
            Font = PathLabelFont(),
            TextAlign = ContentAlignment.MiddleLeft
        };
        panel.Controls.Add(title, 0, 0);

        var copyButton = ActionButton("Copy Bundle Path", CopySupportBundlePath, compact: true);
        copyButton.Margin = new Padding(8, 0, 0, 8);
        copyButton.MinimumSize = new Size(ReportPageButtonWidth("Copy Bundle Path"), 36);
        panel.Controls.Add(copyButton, 1, 1);

        var actions = new FlowLayoutPanel
        {
            Dock = DockStyle.Fill,
            BackColor = Color.Transparent,
            WrapContents = true,
            AutoScroll = false,
            Padding = Padding.Empty,
            Margin = Padding.Empty
        };
        panel.Controls.Add(actions, 0, 1);

        var refreshButton = ActionButton("Refresh Reports", () =>
        {
            RefreshReportViewer();
            if (_reportViewer is not null && !_reportViewer.IsDisposed)
                _reportViewer.UpdateReports(CreateReportSnapshots());
            return Task.CompletedTask;
        }, compact: true);
        AddReportLauncherButton(actions, refreshButton);

        var openPageButton = ActionButton("Open Report Page", OpenReportPageAsync, compact: true);
        AddReportLauncherButton(actions, openPageButton);

        var gateEvidenceButton = ActionButton("View Gate Evidence", ViewLatestGateEvidenceAsync, compact: true);
        AddReportLauncherButton(actions, gateEvidenceButton);

        foreach (var titleText in ReportPageTitles)
        {
            var button = ActionButton(titleText, () =>
            {
                OpenReportPage(titleText);
                return Task.CompletedTask;
            }, compact: true);
            AddReportLauncherButton(actions, button);
        }

        return panel;
    }

    private static int ReportPageButtonWidth(string text)
    {
        using var font = ButtonFont(compact: true);
        return Math.Max(164, TextWidth(text, font) + 48);
    }

    private static void AddReportLauncherButton(FlowLayoutPanel panel, FantasyButton button)
    {
        var width = ReportPageButtonWidth(button.Text);
        button.Dock = DockStyle.None;
        button.Margin = new Padding(0, 0, 8, 8);
        button.MinimumSize = new Size(width, 36);
        button.Size = new Size(width, 36);
        panel.Controls.Add(button);
    }

    private void AddPathRow(TableLayoutPanel grid, int row, string labelText, TextBox textBox, Action browse)
    {
        var label = new Label
        {
            Text = labelText,
            Dock = DockStyle.Fill,
            ForeColor = Theme.MutedText,
            Font = PathLabelFont(),
            TextAlign = ContentAlignment.MiddleLeft,
            AutoEllipsis = false,
            Margin = new Padding(0, 2, 10, 2)
        };
        grid.Controls.Add(label, 0, row);

        textBox.Dock = DockStyle.Fill;
        textBox.BorderStyle = BorderStyle.FixedSingle;
        textBox.BackColor = Theme.Input;
        textBox.ForeColor = Theme.Text;
        textBox.Font = new Font("Segoe UI", 9f, FontStyle.Regular);
        textBox.Margin = new Padding(0, 7, 10, 7);
        textBox.MinimumSize = new Size(80, 34);
        grid.Controls.Add(textBox, 1, row);

        var browseButton = ActionButton("Browse", () =>
        {
            browse();
            return Task.CompletedTask;
        }, compact: true);
        browseButton.Margin = new Padding(0, 6, 0, 6);
        grid.Controls.Add(browseButton, 2, row);
    }

    private FantasyButton ActionButton(string text, Func<Task> action, bool compact = false)
    {
        var button = new FantasyButton(_assets.Button, _assets.ButtonHover)
        {
            Text = text,
            Dock = DockStyle.Fill,
            Margin = compact ? new Padding(0, 6, 0, 6) : new Padding(0, 0, 0, 8),
            Font = ButtonFont(compact)
        };
        button.MinimumSize = compact ? new Size(108, 34) : new Size(160, 38);

        button.Click += async (_, _) =>
        {
            if (UseWaitCursor)
                return;

            await action().ConfigureAwait(true);
        };

        _actionButtons.Add(button);
        return button;
    }

    private void SetDefaultRoots()
    {
        _deploymentRoot.Text = _appRoot;
        _packageRoot.Text = _appRoot;

        var manifest = Path.Combine(_appRoot, "FoALoader.manifest.json");
        if (!File.Exists(manifest) && !IsUniversalPackageRoot(_appRoot))
        {
            var repoDist = FindRepoDist();
            if (repoDist is not null)
            {
                _deploymentRoot.Text = repoDist;
                _packageRoot.Text = repoDist;
            }
        }
    }

    private string? FindRepoDist()
    {
        var cursor = new DirectoryInfo(_appRoot);
        while (cursor is not null)
        {
            var candidate = Path.Combine(cursor.FullName, "bin", "dist", "win_x64", "FoALoader.manifest.json");
            if (File.Exists(candidate))
                return Path.GetDirectoryName(candidate);

            cursor = cursor.Parent;
        }

        return null;
    }

    private void BrowseFolder(TextBox target)
    {
        using var dialog = new FolderBrowserDialog
        {
            SelectedPath = Directory.Exists(target.Text) ? target.Text : _appRoot,
            UseDescriptionForTitle = true,
            Description = "Select folder"
        };

        if (dialog.ShowDialog(this) == DialogResult.OK)
            target.Text = dialog.SelectedPath;
    }

    private async Task RunInstallerModeAsync(string mode)
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        var packageRoot = _packageRoot.Text.Trim();
        var universalPackage = IsUniversalPackageRoot(packageRoot);
        var useUniversalInstaller = universalPackage && IsUniversalInstallerMode(mode);
        var scriptName = useUniversalInstaller
            ? "Invoke-FoAUniversalLoaderInstaller.ps1"
            : "Invoke-FoAMonoLoaderInstaller.ps1";
        var script = ResolveToolScript(packageRoot, scriptName);
        var toolMode = useUniversalInstaller ? MapUniversalInstallerMode(mode) : mode;

        var args = new List<string>
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-DeploymentRoot",
            deploymentRoot,
            "-Mode",
            toolMode,
            "-AsJson",
            "-NoThrow"
        };

        if (useUniversalInstaller ||
            string.Equals(mode, "Repair", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(mode, "Deploy", StringComparison.OrdinalIgnoreCase))
        {
            args.Add("-PackageRoot");
            args.Add(packageRoot);
        }

        await RunToolAsync(mode, "powershell.exe", args).ConfigureAwait(true);
    }

    private async Task RunMigrationModeAsync(string mode)
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        var packageRoot = _packageRoot.Text.Trim();
        if (mode == "Migrate" || mode == "Rollback")
        {
            var message = mode == "Migrate"
                ? $"Switch the loader to match the detected game runtime?\n\nGame root: {deploymentRoot}\n\nA validated backup is required. Plugins and configuration are preserved. The game must be closed."
                : $"Restore the loader files from the most recent migration backup?\n\nGame root: {deploymentRoot}\n\nThis restores the previous loader only. It does not change the game branch or restore user plugins. The game must be closed.";
            if (!_migrationFixtureConfirmation && MessageBox.Show(this, message, mode == "Migrate" ? "Migrate Backend" : "Roll Back Loader",
                    MessageBoxButtons.OKCancel, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.OK)
                return;
        }

        var script = ResolveToolScript(packageRoot, "Invoke-FoALoaderMigration.ps1");
        var args = new List<string>
        {
            "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", script,
            "-DeploymentRoot", deploymentRoot, "-Mode", mode, "-AsJson", "-NoThrow"
        };
        if (mode == "Backup") { args.Add("-PackageRoot"); args.Add(packageRoot); }
        if (mode == "Migrate") args.Add("-ConfirmMigration");
        if (mode == "Rollback") args.Add("-ConfirmRollback");
        await RunToolAsync(mode, "powershell.exe", args).ConfigureAwait(true);
    }

    internal async Task<IReadOnlyList<string>> RunMigrationWorkflowRegressionAsync(string root, string package)
    {
        // This CLI regression may only auto-confirm our non-executable fixture
        // inside the source checkout. It cannot be pointed at an installed game.
        var cursor = new DirectoryInfo(_appRoot);
        while (cursor is not null && !File.Exists(Path.Combine(cursor.FullName, "scripts", "foa-loader", "Test-FoALoaderMigration.ps1")))
            cursor = cursor.Parent;
        var fixtureRoot = cursor is null ? null : Path.Combine(cursor.FullName, "bin", "foa-loader-migration-tests") + Path.DirectorySeparatorChar;
        var fullRoot = Path.GetFullPath(root);
        if (fixtureRoot is null || !fullRoot.StartsWith(fixtureRoot, StringComparison.OrdinalIgnoreCase) ||
            File.ReadAllText(Path.Combine(fullRoot, "Fall of Avalon.exe")) != "fixture only; never executable")
            throw new InvalidOperationException("The migration UI regression requires its repository-owned synthetic fixture.");
        for (var directory = new DirectoryInfo(fullRoot); directory is not null; directory = directory.Parent)
            if ((directory.Attributes & FileAttributes.ReparsePoint) != 0)
                throw new InvalidOperationException("The migration UI fixture cannot use reparse points.");

        _deploymentRoot.Text = fullRoot;
        _packageRoot.Text = Path.GetFullPath(package);
        var results = new List<string>();
        _migrationFixtureConfirmation = true;
        try
        {
            foreach (var label in new[] { "Back Up Loader", "Validate Backup", "Migrate Backend", "Roll Back Loader" })
            {
                var button = _actionButtons.Single(candidate => candidate.Text == label);
                if (button.Parent?.Parent is ScrollableControl rail) rail.ScrollControlIntoView(button);
                button.PerformClick();
                var deadline = DateTime.UtcNow.AddMinutes(2);
                while (UseWaitCursor && DateTime.UtcNow < deadline) await Task.Delay(25);
                if (UseWaitCursor || !_state.Text.StartsWith("PASS /", StringComparison.Ordinal))
                    throw new InvalidOperationException($"{label}: {_state.Text}: {_summary.Text}");
                if (string.IsNullOrWhiteSpace(_summary.Text) || _summary.Text.Contains("with 0 findings", StringComparison.Ordinal))
                    throw new InvalidOperationException("Migration guidance was lost by the result parser.");
                results.Add($"{label}: {_summary.Text}");
            }
        }
        finally { _migrationFixtureConfirmation = false; }
        return results;
    }

    private Task RunPackageVerifyAsync()
    {
        var packageRoot = _packageRoot.Text.Trim();
        var universalPackage = IsUniversalPackageRoot(packageRoot);
        var scriptName = universalPackage
            ? "Test-FoAUniversalLoaderPackageLayout.ps1"
            : "Verify-FoAMonoLoaderPackage.ps1";
        var script = ResolveToolScript(packageRoot, scriptName);
        var args = new List<string>
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-PackageRoot",
            packageRoot
        };

        if (!universalPackage)
        {
            args.Add("-AllowRuntimeFiles");
            args.Add("-AsJson");
            args.Add("-NoThrow");
        }

        return RunToolAsync("Verify Package", "powershell.exe", args);
    }

    private Task RunPluginInventoryAsync()
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        if (FoALoaderContextDetector.Detect(deploymentRoot).Runtime == "IL2CPP")
            return RunIl2CppHealthAction("Plugin Inventory");

        var packageRoot = _packageRoot.Text.Trim();
        var script = ResolveToolScript(packageRoot, "Test-FoAMonoLoaderPlugins.ps1");

        return RunToolAsync("Plugin Inventory", "powershell.exe", new[]
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-DeploymentRoot",
            deploymentRoot,
            "-WriteReport",
            "-AsJson",
            "-NoThrow"
        });
    }

    private async Task RunDuplicateResolverAsync()
    {
        SetBusy(true);
        _state.Text = "Resolve Duplicates running";
        _state.ForeColor = Theme.Gold;
        _summary.Text = "Checking duplicate plugin GUIDs and assemblies...";
        _findings.Items.Clear();
        _output.Clear();

        try
        {
            var dryRun = await RunDuplicateResolverToolAsync(apply: false).ConfigureAwait(true);
            ApplyToolRunResult("Resolve Duplicates", dryRun);
            _duplicateResolver.Text = BuildDuplicateResolverReport(_deploymentRoot.Text.Trim());
            RefreshReportViewer(dryRun.Parsed);
            SelectReportPage("Duplicate Resolver");

            var candidateCount = ReadJsonInt(dryRun.Json, "quarantineCandidateCount");
            var dryRunFailed = string.Equals(dryRun.Parsed?.Status, "FAIL", StringComparison.OrdinalIgnoreCase) || dryRun.ExitCode != 0;
            if (dryRunFailed || candidateCount <= 0)
                return;

            var confirmation = MessageBox.Show(
                this,
                BuildDuplicateResolverPrompt(dryRun.Json, candidateCount),
                "Resolve Duplicate Plugins",
                MessageBoxButtons.YesNo,
                MessageBoxIcon.Warning,
                MessageBoxDefaultButton.Button2);

            if (confirmation != DialogResult.Yes)
                return;

            var applyRun = await RunDuplicateResolverToolAsync(apply: true).ConfigureAwait(true);
            ApplyToolRunResult("Resolve Duplicates", applyRun);
            _duplicateResolver.Text = BuildDuplicateResolverReport(_deploymentRoot.Text.Trim());
            RefreshReportViewer(applyRun.Parsed);
            SelectReportPage("Duplicate Resolver");
        }
        catch (Exception ex)
        {
            SetResult("FAIL", "DUPLICATE_RESOLVER_ERROR", ex.Message, Array.Empty<Finding>(), ex.ToString());
            _duplicateResolver.Text = ex.ToString();
            SelectReportPage("Duplicate Resolver");
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async Task<ToolRunView> RunDuplicateResolverToolAsync(bool apply)
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        var packageRoot = _packageRoot.Text.Trim();
        var script = ResolveToolScript(packageRoot, "Resolve-FoAMonoLoaderDuplicatePlugins.ps1");
        var args = new List<string>
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-DeploymentRoot",
            deploymentRoot,
            "-WriteReport",
            "-AsJson",
            "-NoThrow"
        };

        if (apply)
            args.Add("-Apply");

        var result = await ToolProcess.RunAsync("powershell.exe", args, _appRoot).ConfigureAwait(true);
        var output = string.IsNullOrWhiteSpace(result.Error)
            ? result.Output
            : result.Output + Environment.NewLine + result.Error;
        var parsed = ToolJson.TryParse(result.Output);
        var json = TryParseJsonObject(result.Output);
        return new ToolRunView(result.ExitCode, output, parsed, json);
    }

    private async Task RunQuarantineManagerAsync()
    {
        SetBusy(true);
        _state.Text = "Quarantine Manager running";
        _state.ForeColor = Theme.Gold;
        _summary.Text = "Reading quarantined duplicate plugin DLLs...";
        _findings.Items.Clear();
        _output.Clear();

        try
        {
            var listRun = await RunQuarantineManagerToolAsync("List", null).ConfigureAwait(true);
            ApplyToolRunResult("Quarantine Manager", listRun);
            _quarantineManager.Text = BuildQuarantineManagerReport(_deploymentRoot.Text.Trim());
            RefreshReportViewer(listRun.Parsed);
            SelectReportPage("Quarantine Manager");

            if (listRun.ExitCode != 0 || string.Equals(listRun.Parsed?.Status, "FAIL", StringComparison.OrdinalIgnoreCase))
                return;

            SetBusy(false);
            using var manager = new QuarantineManagerForm(
                _assets.Panel,
                _assets.Button,
                _assets.ButtonHover,
                _windowIcon,
                listRun.Json,
                async selectedPath =>
                {
                    var restoreRun = await RunQuarantineManagerToolAsync("Restore", selectedPath).ConfigureAwait(true);
                    ApplyToolRunResult("Quarantine Manager", restoreRun);
                    _quarantineManager.Text = BuildQuarantineManagerReport(_deploymentRoot.Text.Trim());
                    RefreshReportViewer(restoreRun.Parsed);
                    SelectReportPage("Quarantine Manager");
                    return restoreRun.Json;
                });
            manager.ShowDialog(this);
        }
        catch (Exception ex)
        {
            SetResult("FAIL", "QUARANTINE_MANAGER_ERROR", ex.Message, Array.Empty<Finding>(), ex.ToString());
            _quarantineManager.Text = ex.ToString();
            SelectReportPage("Quarantine Manager");
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async Task<ToolRunView> RunQuarantineManagerToolAsync(string mode, string? quarantinePath)
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        var packageRoot = _packageRoot.Text.Trim();
        var script = ResolveToolScript(packageRoot, "Manage-FoAMonoLoaderPluginQuarantine.ps1");
        var args = new List<string>
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-DeploymentRoot",
            deploymentRoot,
            "-Mode",
            mode,
            "-WriteReport",
            "-AsJson",
            "-NoThrow"
        };

        if (!string.IsNullOrWhiteSpace(quarantinePath))
        {
            args.Add("-QuarantinePath");
            args.Add(quarantinePath);
        }

        var result = await ToolProcess.RunAsync("powershell.exe", args, _appRoot).ConfigureAwait(true);
        var output = string.IsNullOrWhiteSpace(result.Error)
            ? result.Output
            : result.Output + Environment.NewLine + result.Error;
        var parsed = ToolJson.TryParse(result.Output);
        var json = TryParseJsonObject(result.Output);
        return new ToolRunView(result.ExitCode, output, parsed, json);
    }

    private void ApplyToolRunResult(string action, ToolRunView run)
    {
        var status = run.Parsed?.Status ?? (run.ExitCode == 0 ? "PASS" : "FAIL");
        var health = run.Parsed?.DuplicateResolverState ?? run.Parsed?.QuarantineManagerState ?? run.Parsed?.HealthState ?? action;
        var summary = run.Parsed?.Summary ?? $"Exit code {run.ExitCode}";
        if (run.Parsed is not null)
            RememberSupportBundle(run.Parsed);

        SetResult(status, health, summary, run.Parsed?.Findings ?? Array.Empty<Finding>(), run.Output);
    }

    private static string BuildDuplicateResolverPrompt(JsonObject? report, int candidateCount)
    {
        var builder = new StringBuilder();
        builder.AppendLine($"{candidateCount} duplicate plugin copy/copies can be moved out of BepInEx\\plugins.");
        builder.AppendLine();
        builder.AppendLine("This quarantines files under FoALoader\\quarantine\\plugins and does not delete plugins or configs.");
        builder.AppendLine("The newest duplicate copy is kept by default.");
        builder.AppendLine();
        builder.AppendLine("Candidates:");

        var actions = report?["actions"] as JsonArray;
        if (actions is null || actions.Count == 0)
        {
            builder.AppendLine("- None");
        }
        else
        {
            foreach (var action in actions.OfType<JsonObject>().Take(8))
            {
                builder.AppendLine($"- Move: {ReadJsonString(action, "path")}");
                builder.AppendLine($"  Keep: {ReadJsonArray(action, "keptPaths")}");
            }

            if (actions.Count > 8)
                builder.AppendLine($"- ... {actions.Count - 8} more");
        }

        builder.AppendLine();
        builder.AppendLine("Quarantine the listed duplicate copies now?");
        return builder.ToString();
    }

    private Task RunLogDiagnosticsAsync()
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        if (FoALoaderContextDetector.Detect(deploymentRoot).Runtime == "IL2CPP")
            return RunIl2CppHealthAction("Log Diagnostics");

        var packageRoot = _packageRoot.Text.Trim();
        var script = ResolveToolScript(packageRoot, "Test-FoAMonoLoaderLogDiagnostics.ps1");

        return RunToolAsync("Log Diagnostics", "powershell.exe", new[]
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-DeploymentRoot",
            deploymentRoot,
            "-WriteReport",
            "-AsJson",
            "-NoThrow"
        });
    }

    private Task RunFullDiagnosticsAsync()
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        if (FoALoaderContextDetector.Detect(deploymentRoot).Runtime == "IL2CPP")
            return RunIl2CppHealthAction("Full Diagnostics");

        var packageRoot = _packageRoot.Text.Trim();
        var script = ResolveToolScript(packageRoot, "Invoke-FoAMonoLoaderDiagnostics.ps1");

        return RunToolAsync("Full Diagnostics", "powershell.exe", new[]
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-DeploymentRoot",
            deploymentRoot,
            "-PackageRoot",
            packageRoot,
            "-AsJson",
            "-NoThrow"
        });
    }

    private Task RunIl2CppHealthAction(string action)
    {
        var root = _deploymentRoot.Text.Trim();
        var health = InspectIl2CppHealth(root);
        var findings = new List<Finding>();

        if (!health.LoaderHealthy)
            findings.Add(new Finding("Error", "IL2CPP-001", "loader", root, "The IL2CPP loader marker set or ownership record is incomplete."));
        if (!health.LogPresent)
            findings.Add(new Finding("Error", "IL2CPP-002", "runtime-log", health.LogPath, "BepInEx LogOutput.log was not found."));
        if (health.ErrorLines.Count > 0)
            findings.Add(new Finding("Error", "IL2CPP-003", "runtime-log", health.LogPath, $"BepInEx logged {health.ErrorLines.Count} error line(s)."));
        if (!health.StartupComplete)
            findings.Add(new Finding("Error", "IL2CPP-004", "runtime-log", health.LogPath, "BepInEx chainloader startup has not completed."));
        if (health.InteropFileCount == 0)
            findings.Add(new Finding("Error", "IL2CPP-005", "interop", Path.Combine(root, "BepInEx", "interop"), "No generated IL2CPP interop assemblies were found."));

        var status = findings.Count == 0 ? "PASS" : "FAIL";
        var state = findings.Count == 0 ? "IL2CPP_DIAGNOSTICS_HEALTHY" : "IL2CPP_DIAGNOSTICS_FAILED";
        var summary = action switch
        {
            "Plugin Inventory" when findings.Count == 0 => $"{health.LoadedPlugins.Count} IL2CPP plugins loaded successfully.",
            "Log Diagnostics" when findings.Count == 0 => "BepInEx IL2CPP log is clean; chainloader startup completed.",
            _ when findings.Count == 0 => $"IL2CPP loader healthy; {health.LoadedPlugins.Count} plugins loaded; {health.InteropFileCount} interop assemblies present.",
            _ => $"IL2CPP diagnostics found {findings.Count} blocking issue(s)."
        };
        var output = BuildIl2CppHealthReport(health);

        SetResult(status, state, summary, findings, output);
        _diagnosticsSummary.Text = output;
        _pluginInventory.Text = health.LoadedPlugins.Count == 0
            ? "No loaded IL2CPP plugins were found in the current BepInEx log."
            : "Loaded IL2CPP plugins:" + Environment.NewLine + string.Join(Environment.NewLine, health.LoadedPlugins.Select(plugin => $"- {plugin}"));
        _logDiagnostics.Text = output;
        UpdateHealthDashboard(root, null);
        SelectReportPage(action == "Plugin Inventory" ? "Plugin Inventory" : action == "Log Diagnostics" ? "Log Diagnostics" : "Diagnostics Summary");
        return Task.CompletedTask;
    }

    private static Il2CppHealth InspectIl2CppHealth(string root)
    {
        var context = FoALoaderContextDetector.Detect(root);
        var logPath = Path.Combine(root, "BepInEx", "LogOutput.log");
        var lines = File.Exists(logPath) ? File.ReadAllLines(logPath) : Array.Empty<string>();
        var loadedPlugins = lines
            .Where(line => line.Contains("Loading [", StringComparison.Ordinal))
            .Select(line =>
            {
                var start = line.IndexOf("Loading [", StringComparison.Ordinal) + "Loading [".Length;
                var end = line.IndexOf(']', start);
                return end > start ? line[start..end] : line[start..];
            })
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToArray();
        var errors = lines.Where(line => line.StartsWith("[Error", StringComparison.OrdinalIgnoreCase)).ToArray();
        var startupComplete = lines.Any(line => line.Contains("Chainloader startup complete", StringComparison.OrdinalIgnoreCase));
        var typeScanWarnings = lines.Count(line => line.Contains("ReflectionTypeLoadException", StringComparison.OrdinalIgnoreCase));
        var interopRoot = Path.Combine(root, "BepInEx", "interop");
        var interopFileCount = Directory.Exists(interopRoot)
            ? Directory.EnumerateFiles(interopRoot, "*.dll", SearchOption.TopDirectoryOnly).Count()
            : 0;

        return new Il2CppHealth(
            context.LoaderState == "FOA_LOADER_IL2CPP" && context.BepInEx6Complete,
            File.Exists(logPath),
            startupComplete,
            interopFileCount,
            loadedPlugins,
            errors,
            typeScanWarnings,
            logPath);
    }

    private static string BuildIl2CppHealthReport(Il2CppHealth health)
    {
        var builder = new StringBuilder();
        builder.AppendLine("FoA IL2CPP Loader Diagnostics");
        builder.AppendLine();
        builder.AppendLine($"Loader markers: {(health.LoaderHealthy ? "complete" : "incomplete")}");
        builder.AppendLine($"Chainloader startup: {(health.StartupComplete ? "complete" : "not complete")}");
        builder.AppendLine($"Loaded plugins: {health.LoadedPlugins.Count}");
        foreach (var plugin in health.LoadedPlugins)
            builder.AppendLine($"- {plugin}");
        builder.AppendLine($"Interop assemblies: {health.InteropFileCount}");
        builder.AppendLine($"BepInEx errors: {health.ErrorLines.Count}");
        builder.AppendLine($"Non-fatal Harmony type-scan warnings: {health.TypeScanWarningCount}");
        builder.AppendLine($"Log: {health.LogPath}");
        if (health.ErrorLines.Count > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Errors:");
            foreach (var line in health.ErrorLines.Take(10))
                builder.AppendLine(line);
        }
        return builder.ToString();
    }

    private sealed record Il2CppHealth(
        bool LoaderHealthy,
        bool LogPresent,
        bool StartupComplete,
        int InteropFileCount,
        IReadOnlyList<string> LoadedPlugins,
        IReadOnlyList<string> ErrorLines,
        int TypeScanWarningCount,
        string LogPath);

    private Task RunSupportBundleAsync()
    {
        var deploymentRoot = _deploymentRoot.Text.Trim();
        var packageRoot = _packageRoot.Text.Trim();
        var script = ResolveToolScript(packageRoot, "New-FoAMonoLoaderSupportBundle.ps1");

        return RunToolAsync("Support Bundle", "powershell.exe", new[]
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-DeploymentRoot",
            deploymentRoot,
            "-PackageRoot",
            packageRoot,
            "-AsJson",
            "-NoThrow"
        });
    }

    internal async Task<string> RunVortexReportRegressionAsync(string root, string screenshot)
    {
        _deploymentRoot.Text = root;
        var button = _actionButtons.Single(item => item.Text == "Vortex & Links");
        button.PerformClick();
        var started = Stopwatch.StartNew();
        while (UseWaitCursor && started.Elapsed < TimeSpan.FromSeconds(30)) await Task.Delay(50);
        if (UseWaitCursor || _reportViewer is null || _reportViewer.SelectedTitle != "Command Output")
            throw new InvalidOperationException("Vortex command did not complete and open its report.");
        var report = _reportViewer.GetReportText("Command Output") ?? string.Empty;
        if (!report.Contains("Vortex deployment and Windows links", StringComparison.Ordinal) || !report.Contains("Vortex file:", StringComparison.Ordinal))
            throw new InvalidOperationException("Vortex command did not render the fixture deployment evidence.");
        _reportViewer.Location = new Point(-32000, -32000);
        using var bitmap = new Bitmap(_reportViewer.Width, _reportViewer.Height);
        _reportViewer.DrawToBitmap(bitmap, new Rectangle(Point.Empty, _reportViewer.Size));
        bitmap.Save(screenshot, System.Drawing.Imaging.ImageFormat.Png);
        _reportViewer.Close();
        return report;
    }

    private async Task RunVortexCheckAsync()
    {
        SetBusy(true);
        try
        {
            var root = _deploymentRoot.Text.Trim();
            var state = await Task.Run(() => FoALoader.Integration.VortexDeployment.Inspect(root));
            var findings = state.Findings.Select(message => new Finding("Warning", "VTX-001", "vortex-deployment", root, message)).ToArray();
            SetResult(findings.Length > 0 ? "WARN" : "PASS", state.State, state.Summary, findings,
                FoALoader.Integration.VortexDeployment.Report(state));
            OpenReportPage("Command Output");
        }
        catch (Exception ex) { SetResult("FAIL", "VORTEX_CHECK_FAILED", ex.Message, Array.Empty<Finding>(), ex.ToString()); }
        finally { SetBusy(false); }
    }

    private Task RunSigningReadinessAsync()
    {
        var packageRoot = _packageRoot.Text.Trim();
        var script = ResolveToolScript(packageRoot, "Test-FoALoaderSigningReadiness.ps1");

        return RunToolAsync("Signing Status", "powershell.exe", new[]
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-PackageRoot",
            packageRoot,
            "-ExpectedState",
            "UnsignedDev",
            "-AsJson",
            "-NoThrow"
        });
    }

    private async Task RunSkipIntroPatchAsync()
    {
        SetBusy(true);
        _state.Text = "Skip Intro Patch running";
        _state.ForeColor = Theme.Gold;
        _summary.Text = "Installing Skip Intro and patching the supported Unity splash flag...";
        _findings.Items.Clear();
        _output.Clear();

        try
        {
            var result = await Task.Run(() => ApplySkipIntroPatch(_deploymentRoot.Text.Trim(), _packageRoot.Text.Trim())).ConfigureAwait(true);
            SetResult(result.Status, result.HealthState, result.Summary, result.Findings, result.Output);
            RefreshReportViewer();
            SelectReportPage("Command Output");
        }
        catch (Exception ex)
        {
            SetResult("FAIL", "SKIP_INTRO_PATCH_ERROR", ex.Message, Array.Empty<Finding>(), ex.ToString());
            SelectReportPage("Command Output");
        }
        finally
        {
            SetBusy(false);
        }
    }

    private async Task RunGameWithLoaderCheckAsync()
    {
        SetBusy(true);
        _state.Text = "Run Game Check running";
        _state.ForeColor = Theme.Gold;
        _summary.Text = "Launching FoA and checking loader bootstrap evidence...";
        _findings.Items.Clear();
        _output.Clear();

        try
        {
            var result = await Task.Run(() => RunLoaderCheck(_deploymentRoot.Text.Trim())).ConfigureAwait(true);
            SetResult(result.Status, result.HealthState, result.Summary, result.Findings, result.Output);
            _loaderCheck.Text = result.Output;
            RefreshReportViewer();
            SelectReportPage("Loader Check");
        }
        catch (Exception ex)
        {
            SetResult("FAIL", "LOADER_CHECK_ERROR", ex.Message, Array.Empty<Finding>(), ex.ToString());
            _loaderCheck.Text = ex.ToString();
            SelectReportPage("Loader Check");
        }
        finally
        {
            SetBusy(false);
        }
    }

    private static SkipIntroPatchResult ApplySkipIntroPatch(string root, string packageRoot)
    {
        var findings = new List<Finding>();
        var actions = new List<string>();
        var fullRoot = Path.GetFullPath(string.IsNullOrWhiteSpace(root) ? Environment.CurrentDirectory : root);
        var fullPackageRoot = Path.GetFullPath(string.IsNullOrWhiteSpace(packageRoot) ? fullRoot : packageRoot);
        var exePath = Path.Combine(fullRoot, "Fall of Avalon.exe");
        var managersPath = Path.Combine(fullRoot, "Fall of Avalon_Data", "globalgamemanagers");
        var backupPath = Path.Combine(Path.GetDirectoryName(managersPath) ?? fullRoot, SkipIntroBackupName);
        var pluginSource = Path.Combine(fullPackageRoot, "BepInEx", "plugins", "SkipIntro", "SkipIntro.dll");
        var pluginDestination = Path.Combine(fullRoot, "BepInEx", "plugins", "SkipIntro", "SkipIntro.dll");
        string? currentSha = null;
        int? currentByte = null;

        if (!Directory.Exists(fullRoot))
        {
            findings.Add(new Finding("Error", "SKIP-001", "skip-intro-patch", fullRoot, "Game root does not exist."));
            return BuildSkipIntroPatchResult("FAIL", "DEPLOYMENT_INVALID", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        if (!File.Exists(exePath))
        {
            findings.Add(new Finding("Error", "SKIP-002", "skip-intro-patch", fullRoot, "Fall of Avalon.exe was not found in the game root."));
            return BuildSkipIntroPatchResult("FAIL", "DEPLOYMENT_INVALID", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        if (!File.Exists(managersPath))
        {
            findings.Add(new Finding("Error", "SKIP-003", "skip-intro-patch", GetRelativeDisplayPath(fullRoot, managersPath), "globalgamemanagers was not found."));
            return BuildSkipIntroPatchResult("FAIL", "GLOBALGAMEMANAGERS_MISSING", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        if (FindRunningGameProcess(exePath) is not null || Process.GetProcessesByName("Fall of Avalon").Length > 0)
        {
            findings.Add(new Finding("Error", "SKIP-004", "skip-intro-patch", Path.GetFileName(exePath), "Fall of Avalon is running. Close the game before applying or restoring the splash patch."));
            return BuildSkipIntroPatchResult("FAIL", "GAME_RUNNING", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        var vortexGuard = new FoALoader.Integration.DeploymentGuard(fullRoot);
        vortexGuard.AssertPaths(new[] { pluginDestination, managersPath, backupPath });
        if (File.Exists(pluginSource))
        {
            if (PathsEqual(pluginSource, pluginDestination))
            {
                actions.Add("SkipIntro.dll is already in the game plugin folder.");
            }
            else
            {
                vortexGuard.AssertPath(pluginDestination);
                Directory.CreateDirectory(Path.GetDirectoryName(pluginDestination) ?? fullRoot);
                File.Copy(pluginSource, pluginDestination, overwrite: true);
                actions.Add($"Installed SkipIntro.dll to {GetRelativeDisplayPath(fullRoot, pluginDestination)}.");
            }
        }
        else if (File.Exists(pluginDestination))
        {
            actions.Add("SkipIntro.dll is already present in the game plugin folder.");
        }
        else
        {
            findings.Add(new Finding("Error", "SKIP-005", "skip-intro-plugin", GetRelativeDisplayPath(fullRoot, pluginDestination), "SkipIntro.dll was not found in the package root or game plugin folder."));
            return BuildSkipIntroPatchResult("FAIL", "SKIPINTRO_PLUGIN_MISSING", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        var managersInfo = new FileInfo(managersPath);
        if (managersInfo.Length != SkipIntroExpectedLength)
        {
            findings.Add(new Finding("Error", "SKIP-006", "globalgamemanagers-shape", GetRelativeDisplayPath(fullRoot, managersPath), $"Unsupported globalgamemanagers length {managersInfo.Length}. Expected {SkipIntroExpectedLength}."));
            return BuildSkipIntroPatchResult("FAIL", "GLOBALGAMEMANAGERS_UNSUPPORTED", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        if (managersInfo.Length <= SkipIntroSplashFlagOffset)
        {
            findings.Add(new Finding("Error", "SKIP-007", "globalgamemanagers-shape", GetRelativeDisplayPath(fullRoot, managersPath), "globalgamemanagers is shorter than the splash flag offset."));
            return BuildSkipIntroPatchResult("FAIL", "GLOBALGAMEMANAGERS_UNSUPPORTED", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        currentSha = GetSha256Hex(managersPath);
        currentByte = ReadByteAtOffset(managersPath, SkipIntroSplashFlagOffset);
        if (string.Equals(currentSha, SkipIntroExpectedPatchedSha256, StringComparison.OrdinalIgnoreCase) && currentByte == 0)
        {
            actions.Add("Unity splash flag is already patched.");
            return BuildSkipIntroPatchResult("PASS", "SKIP_INTRO_ALREADY_PATCHED", "Skip Intro is already installed and patched.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        if (!string.Equals(currentSha, SkipIntroExpectedOriginalSha256, StringComparison.OrdinalIgnoreCase) || currentByte != 1)
        {
            findings.Add(new Finding("Error", "SKIP-008", "globalgamemanagers-state", GetRelativeDisplayPath(fullRoot, managersPath), $"Unsupported globalgamemanagers state. SHA-256={currentSha} byte[0x{SkipIntroSplashFlagOffset:X}]=0x{currentByte.Value:X2}."));
            return BuildSkipIntroPatchResult("FAIL", "GLOBALGAMEMANAGERS_UNSUPPORTED", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        if (File.Exists(backupPath))
        {
            var backupSha = GetSha256Hex(backupPath);
            if (!string.Equals(backupSha, SkipIntroExpectedOriginalSha256, StringComparison.OrdinalIgnoreCase))
            {
                findings.Add(new Finding("Error", "SKIP-009", "globalgamemanagers-backup", GetRelativeDisplayPath(fullRoot, backupPath), $"Existing backup has unexpected SHA-256: {backupSha}."));
                return BuildSkipIntroPatchResult("FAIL", "SKIPINTRO_BACKUP_UNSUPPORTED", "Skip Intro patch not applied.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
            }

            actions.Add("Verified existing original globalgamemanagers backup.");
        }
        else
        {
            vortexGuard.AssertPath(backupPath);
            File.Copy(managersPath, backupPath);
            actions.Add($"Created original backup at {GetRelativeDisplayPath(fullRoot, backupPath)}.");
        }

        vortexGuard.AssertPath(managersPath);
        WriteByteAtOffset(managersPath, SkipIntroSplashFlagOffset, 0);
        actions.Add($"Patched globalgamemanagers byte 0x{SkipIntroSplashFlagOffset:X} from 01 to 00.");

        currentSha = GetSha256Hex(managersPath);
        currentByte = ReadByteAtOffset(managersPath, SkipIntroSplashFlagOffset);
        if (!string.Equals(currentSha, SkipIntroExpectedPatchedSha256, StringComparison.OrdinalIgnoreCase) || currentByte != 0)
        {
            findings.Add(new Finding("Error", "SKIP-010", "globalgamemanagers-verify", GetRelativeDisplayPath(fullRoot, managersPath), $"Patch verification failed. SHA-256={currentSha} byte[0x{SkipIntroSplashFlagOffset:X}]=0x{currentByte.Value:X2}."));
            return BuildSkipIntroPatchResult("FAIL", "SKIPINTRO_VERIFY_FAILED", "Skip Intro patch verification failed.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
        }

        return BuildSkipIntroPatchResult("PASS", "SKIP_INTRO_PATCHED", "Skip Intro installed and Unity splash flag patched.", fullRoot, fullPackageRoot, managersPath, backupPath, pluginSource, pluginDestination, currentSha, currentByte, actions, findings);
    }

    private static SkipIntroPatchResult BuildSkipIntroPatchResult(
        string status,
        string healthState,
        string summary,
        string root,
        string packageRoot,
        string managersPath,
        string backupPath,
        string pluginSource,
        string pluginDestination,
        string? currentSha,
        int? currentByte,
        IReadOnlyList<string> actions,
        IReadOnlyList<Finding> findings)
    {
        var builder = new StringBuilder();
        builder.AppendLine("Skip Intro Patch");
        builder.AppendLine();
        builder.AppendLine($"Status: {status}");
        builder.AppendLine(summary);
        builder.AppendLine($"Checked UTC: {DateTime.UtcNow:o}");
        builder.AppendLine($"Game root: {root}");
        builder.AppendLine($"Package root: {packageRoot}");
        builder.AppendLine($"globalgamemanagers: {managersPath}");
        builder.AppendLine($"Backup: {backupPath}");
        builder.AppendLine($"Plugin source: {pluginSource}");
        builder.AppendLine($"Plugin destination: {pluginDestination}");
        builder.AppendLine($"Expected length: {SkipIntroExpectedLength}");
        builder.AppendLine($"Splash flag offset: 0x{SkipIntroSplashFlagOffset:X}");
        builder.AppendLine($"Expected original SHA-256: {SkipIntroExpectedOriginalSha256}");
        builder.AppendLine($"Expected patched SHA-256: {SkipIntroExpectedPatchedSha256}");
        builder.AppendLine($"Current SHA-256: {FormatReportValue(currentSha)}");
        builder.AppendLine($"Current byte[0x{SkipIntroSplashFlagOffset:X}]: {FormatByte(currentByte)}");

        if (actions.Count > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Actions:");
            foreach (var action in actions)
                builder.AppendLine($"- {action}");
        }

        if (findings.Count > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Findings:");
            foreach (var finding in findings)
                builder.AppendLine($"- [{finding.Severity}] {finding.Code} {finding.Stage} {finding.Path} - {finding.Message}");
        }

        return new SkipIntroPatchResult(status, healthState, summary, findings, builder.ToString());
    }

    private static LoaderCheckResult RunLoaderCheck(string root)
    {
        var findings = new List<Finding>();
        var actions = new List<string>();
        var startedAtUtc = DateTime.UtcNow;
        var fullRoot = Path.GetFullPath(root);

        if (!Directory.Exists(fullRoot))
        {
            var finding = new Finding("Error", "FOA-001", "loader-check", fullRoot, "Deployment root does not exist.");
            return new LoaderCheckResult(
                "FAIL",
                "DEPLOYMENT_INVALID",
                "Loader entered process: NO",
                new[] { finding },
                $"FoA Loader run-game check{Environment.NewLine}Deployment root does not exist: {fullRoot}{Environment.NewLine}");
        }

        var exePath = FindFoAExecutable(fullRoot);
        if (exePath is null)
        {
            findings.Add(new Finding("Error", "FOA-001", "loader-check", fullRoot, "Could not find Fall of Avalon.exe in the deployment root."));
            return BuildLoaderCheckResult(fullRoot, null, startedAtUtc, false, false, false, null, null, null, actions, findings);
        }

        var localProxyPath = Path.Combine(fullRoot, "winhttp.dll");
        var localProxyPresent = File.Exists(localProxyPath);
        if (!localProxyPresent)
            findings.Add(new Finding("Error", "NAT-001", "native-proxy", "winhttp.dll", "Local Doorstop proxy DLL is missing."));

        var existingProcess = FindRunningGameProcess(exePath);
        Process? launchedProcess = null;
        if (existingProcess is not null)
        {
            actions.Add($"FoA was already running: pid={existingProcess.Id}");
        }
        else
        {
            try
            {
                launchedProcess = Process.Start(new ProcessStartInfo
                {
                    FileName = exePath,
                    WorkingDirectory = fullRoot,
                    UseShellExecute = true
                });
                actions.Add($"Launched {Path.GetFileName(exePath)}.");
            }
            catch (Exception ex)
            {
                findings.Add(new Finding("Error", "FOA-002", "game-launch", GetRelativeDisplayPath(fullRoot, exePath), $"Could not launch FoA: {ex.Message}"));
            }
        }

        Thread.Sleep(TimeSpan.FromSeconds(12));

        var process = existingProcess ?? launchedProcess ?? FindRunningGameProcess(exePath);
        var runningAfterWait = false;
        if (process is not null)
        {
            try
            {
                process.Refresh();
                runningAfterWait = !process.HasExited;
            }
            catch
            {
                runningAfterWait = false;
            }
        }

        var moduleEvidence = TryFindLoadedWinHttpModule(fullRoot, exePath, process, findings);
        var doorstopEvidence = ReadLogEvidence(
            fullRoot,
            "Doorstop",
            "doorstop",
            "doorstop*.log",
            startedAtUtc,
            "Doorstop started",
            "Proxy loaded",
            "Invoking method",
            "Done");
        var bootstrapEvidence = ReadSingleLogEvidence(
            fullRoot,
            "Bootstrap",
            Path.Combine("FoALoader", "logs", "bootstrap", "FoALoader.bootstrap.log"),
            "FoALoader.bootstrap.log",
            startedAtUtc,
            "FOA-BOOT-001",
            "FOA-BOOT-100",
            "FOA-BOOT-199");
        var bepinexEvidence = ReadSingleLogEvidence(
            fullRoot,
            "BepInEx",
            Path.Combine("BepInEx", "LogOutput.log"),
            null,
            startedAtUtc,
            "BepInEx",
            "Chainloader",
            "plugins to load");

        if (runningAfterWait && moduleEvidence.ModulePath is null && !moduleEvidence.AccessFailed)
            findings.Add(new Finding("Warning", "NAT-002", "process-module", GetRelativeDisplayPath(fullRoot, exePath), "FoA is running, but winhttp.dll was not visible in the loaded module list."));
        if (!doorstopEvidence.Current)
            findings.Add(new Finding("Warning", "NAT-003", "doorstop-log", doorstopEvidence.Path ?? "doorstop*.log", "No current Doorstop log was observed for this launch window."));
        if (!bootstrapEvidence.Current)
            findings.Add(new Finding("Warning", "MON-002", "bootstrap-log", bootstrapEvidence.Path ?? "FoALoader.bootstrap.log", "No current FoA bootstrap log was observed for this launch window."));
        if (!bepinexEvidence.Current)
            findings.Add(new Finding("Warning", "BEP-003", "bepinex-log", bepinexEvidence.Path ?? "BepInEx/LogOutput.log", "No current BepInEx chainloader log was observed for this launch window."));

        return BuildLoaderCheckResult(
            fullRoot,
            exePath,
            startedAtUtc,
            runningAfterWait,
            localProxyPresent,
            moduleEvidence.LocalProxyLoaded,
            doorstopEvidence,
            bootstrapEvidence,
            bepinexEvidence,
            actions,
            findings);
    }

    private static LoaderCheckResult BuildLoaderCheckResult(
        string root,
        string? exePath,
        DateTime startedAtUtc,
        bool runningAfterWait,
        bool localProxyPresent,
        bool localProxyLoaded,
        LogEvidence? doorstopEvidence,
        LogEvidence? bootstrapEvidence,
        LogEvidence? bepinexEvidence,
        IReadOnlyList<string> actions,
        IReadOnlyList<Finding> findings)
    {
        var loaderEntered = localProxyLoaded ||
                            (doorstopEvidence?.Matched == true && doorstopEvidence.Current) ||
                            (bootstrapEvidence?.Matched == true && bootstrapEvidence.Current);
        var hasErrors = findings.Any(finding => string.Equals(finding.Severity, "Error", StringComparison.OrdinalIgnoreCase));
        var status = hasErrors || !loaderEntered ? "FAIL" : findings.Any(finding => string.Equals(finding.Severity, "Warning", StringComparison.OrdinalIgnoreCase)) ? "WARN" : "PASS";
        var healthState = loaderEntered ? "LOADER_ENTERED_PROCESS" : "LOADER_NOT_CONFIRMED";
        var summary = $"Loader entered process: {(loaderEntered ? "YES" : "NO")}";

        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Run Game With Loader Check");
        builder.AppendLine();
        builder.AppendLine($"Status: {status}");
        builder.AppendLine(summary);
        builder.AppendLine($"Checked UTC: {DateTime.UtcNow:o}");
        builder.AppendLine($"Launch started UTC: {startedAtUtc:o}");
        builder.AppendLine($"Deployment root: {root}");
        builder.AppendLine($"Executable: {FormatReportValue(exePath)}");
        builder.AppendLine($"Game running after wait: {(runningAfterWait ? "YES" : "NO")}");
        builder.AppendLine($"Local winhttp.dll present: {(localProxyPresent ? "YES" : "NO")}");
        builder.AppendLine($"Local winhttp.dll loaded in process: {(localProxyLoaded ? "YES" : "NO")}");
        AppendLogEvidence(builder, "Doorstop log", doorstopEvidence);
        AppendLogEvidence(builder, "Bootstrap log", bootstrapEvidence);
        AppendLogEvidence(builder, "BepInEx log", bepinexEvidence);

        if (actions.Count > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Actions:");
            foreach (var action in actions)
                builder.AppendLine($"- {action}");
        }

        if (findings.Count > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Findings:");
            foreach (var finding in findings)
                builder.AppendLine($"- [{finding.Severity}] {finding.Code} {finding.Stage} {finding.Path} - {finding.Message}");
        }

        return new LoaderCheckResult(status, healthState, summary, findings, builder.ToString());
    }

    private static void AppendLogEvidence(StringBuilder builder, string label, LogEvidence? evidence)
    {
        builder.AppendLine();
        builder.AppendLine($"{label}:");
        if (evidence is null || evidence.Path is null)
        {
            builder.AppendLine("- Path: not found");
            builder.AppendLine("- Current launch evidence: NO");
            return;
        }

        builder.AppendLine($"- Path: {evidence.Path}");
        builder.AppendLine($"- Last write UTC: {evidence.LastWriteUtc:o}");
        builder.AppendLine($"- Current launch evidence: {(evidence.Current ? "YES" : "NO")}");
        builder.AppendLine($"- Expected marker found: {(evidence.Matched ? "YES" : "NO")}");
    }

    private static string? FindFoAExecutable(string root)
    {
        var preferred = Path.Combine(root, "Fall of Avalon.exe");
        if (File.Exists(preferred))
            return preferred;

        return Directory.GetFiles(root, "*.exe", SearchOption.TopDirectoryOnly)
            .Where(path =>
            {
                var name = Path.GetFileName(path);
                return name.Contains("Avalon", StringComparison.OrdinalIgnoreCase) &&
                       !name.Equals("FoALoader.Tools.exe", StringComparison.OrdinalIgnoreCase) &&
                       !name.Equals("BepInEx.Patcher.exe", StringComparison.OrdinalIgnoreCase);
            })
            .OrderBy(path => path.Length)
            .FirstOrDefault();
    }

    private static Process? FindRunningGameProcess(string exePath)
    {
        var processName = Path.GetFileNameWithoutExtension(exePath);
        foreach (var process in Process.GetProcessesByName(processName))
        {
            var path = TryGetMainModulePath(process);
            if (path is null || PathsEqual(path, exePath))
                return process;
        }

        return null;
    }

    private static ModuleEvidence TryFindLoadedWinHttpModule(string root, string exePath, Process? process, List<Finding> findings)
    {
        var candidates = new List<Process>();
        if (process is not null)
            candidates.Add(process);
        candidates.AddRange(Process.GetProcessesByName(Path.GetFileNameWithoutExtension(exePath)).Where(candidate => process is null || candidate.Id != process.Id));

        var localProxyPath = Path.Combine(root, "winhttp.dll");
        var accessFailed = false;
        foreach (var candidate in candidates)
        {
            try
            {
                candidate.Refresh();
                if (candidate.HasExited)
                    continue;

                foreach (ProcessModule module in candidate.Modules)
                {
                    if (!string.Equals(module.ModuleName, "winhttp.dll", StringComparison.OrdinalIgnoreCase))
                        continue;

                    var modulePath = module.FileName;
                    return new ModuleEvidence(modulePath, PathsEqual(modulePath, localProxyPath), accessFailed);
                }
            }
            catch (Exception ex)
            {
                accessFailed = true;
                findings.Add(new Finding("Warning", "NAT-004", "process-module", GetRelativeDisplayPath(root, exePath), $"Could not inspect process modules: {ex.Message}"));
            }
        }

        return new ModuleEvidence(null, false, accessFailed);
    }

    private static string? TryGetMainModulePath(Process process)
    {
        try
        {
            return process.MainModule?.FileName;
        }
        catch
        {
            return null;
        }
    }

    private static LogEvidence ReadLogEvidence(string root, string label, string organizedCategory, string filter, DateTime startedAtUtc, params string[] markers)
    {
        var candidates = new List<FileInfo>();
        var organizedRoot = Path.Combine(root, "FoALoader", "logs", organizedCategory);
        if (Directory.Exists(organizedRoot))
            candidates.AddRange(Directory.GetFiles(organizedRoot, filter, SearchOption.TopDirectoryOnly).Select(path => new FileInfo(path)));
        candidates.AddRange(Directory.GetFiles(root, filter, SearchOption.TopDirectoryOnly).Select(path => new FileInfo(path)));

        var latest = candidates
            .Where(file => file.Exists)
            .OrderByDescending(file => file.LastWriteTimeUtc)
            .FirstOrDefault();
        return latest is null
            ? new LogEvidence(label, null, DateTime.MinValue, false, false)
            : ReadLogEvidence(latest, startedAtUtc, markers);
    }

    private static LogEvidence ReadSingleLogEvidence(string root, string label, string primaryRelativePath, string? legacyFileName, DateTime startedAtUtc, params string[] markers)
    {
        var candidates = new List<FileInfo>();
        var primary = Path.Combine(root, primaryRelativePath);
        if (File.Exists(primary))
            candidates.Add(new FileInfo(primary));
        if (!string.IsNullOrWhiteSpace(legacyFileName))
        {
            var legacy = Path.Combine(root, legacyFileName);
            if (File.Exists(legacy))
                candidates.Add(new FileInfo(legacy));
        }

        var latest = candidates.OrderByDescending(file => file.LastWriteTimeUtc).FirstOrDefault();
        return latest is null
            ? new LogEvidence(label, null, DateTime.MinValue, false, false)
            : ReadLogEvidence(latest, startedAtUtc, markers);
    }

    private static LogEvidence ReadLogEvidence(FileInfo file, DateTime startedAtUtc, params string[] markers)
    {
        var tail = ReadFileTail(file.FullName, 96 * 1024);
        var matched = markers.Any(marker => tail.Contains(marker, StringComparison.OrdinalIgnoreCase));
        var current = file.LastWriteTimeUtc >= startedAtUtc.AddSeconds(-5);
        return new LogEvidence(file.Name, file.FullName, file.LastWriteTimeUtc, current, matched);
    }

    private static string ReadFileTail(string path, int maxBytes)
    {
        try
        {
            using var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var length = stream.Length;
            var offset = Math.Max(0, length - maxBytes);
            stream.Seek(offset, SeekOrigin.Begin);
            using var reader = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
            return reader.ReadToEnd();
        }
        catch
        {
            return string.Empty;
        }
    }

    private string ResolveToolScript(string packageRoot, string scriptName)
    {
        var candidates = new List<string>();
        if (!string.IsNullOrWhiteSpace(packageRoot))
        {
            foreach (var scriptRoot in ResolvePackageScriptRoots(packageRoot))
                candidates.Add(Path.Combine(scriptRoot, scriptName));
            candidates.Add(Path.Combine(packageRoot, scriptName));
        }

        candidates.Add(Path.Combine(_appRoot, ToolScriptRootRelativePath, scriptName));
        candidates.Add(Path.Combine(_appRoot, scriptName));

        return candidates.FirstOrDefault(File.Exists) ?? candidates[0];
    }

    private IEnumerable<string> ResolvePackageScriptRoots(string packageRoot)
    {
        var roots = new List<string>();
        if (string.IsNullOrWhiteSpace(packageRoot))
            return roots;

        roots.Add(Path.Combine(packageRoot, ToolScriptRootRelativePath));

        var context = FoALoaderContextDetector.Detect(_deploymentRoot.Text.Trim());
        foreach (var backendId in OrderedBackendIds(context.DesiredBackendDefault))
            roots.Add(Path.Combine(packageRoot, "FoALoader", "backends", backendId, ToolScriptRootRelativePath));

        return roots.Distinct(StringComparer.OrdinalIgnoreCase);
    }

    private static IEnumerable<string> OrderedBackendIds(string? preferredBackend)
    {
        if (string.Equals(preferredBackend, "IL2CPP", StringComparison.OrdinalIgnoreCase))
        {
            yield return "il2cpp-bepinex6";
            yield return "mono-bepinex5";
            yield break;
        }

        if (string.Equals(preferredBackend, "Mono", StringComparison.OrdinalIgnoreCase))
        {
            yield return "mono-bepinex5";
            yield return "il2cpp-bepinex6";
            yield break;
        }

        yield return "mono-bepinex5";
        yield return "il2cpp-bepinex6";
    }

    private static bool IsUniversalPackageRoot(string root)
    {
        if (string.IsNullOrWhiteSpace(root))
            return false;

        return File.Exists(Path.Combine(root, "FoALoader.universal.manifest.json")) ||
            Directory.Exists(Path.Combine(root, "FoALoader", "backends"));
    }

    private static bool IsUniversalInstallerMode(string mode)
    {
        return string.Equals(mode, "Check", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(mode, "Validate", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(mode, "Repair", StringComparison.OrdinalIgnoreCase) ||
            string.Equals(mode, "Deploy", StringComparison.OrdinalIgnoreCase);
    }

    private static string MapUniversalInstallerMode(string mode)
    {
        return string.Equals(mode, "Deploy", StringComparison.OrdinalIgnoreCase)
            ? "Deploy"
            : "Plan";
    }
    private Task CopySupportBundlePath()
    {
        try
        {
            var bundlePath = ResolveLatestSupportBundlePath();
            if (string.IsNullOrWhiteSpace(bundlePath))
            {
                SetResult("WARN", "COPY_BUNDLE_PATH", "No support bundle found. Run Full Diagnostics or Support Bundle first.", Array.Empty<Finding>(), string.Empty);
                RefreshReportViewer();
                return Task.CompletedTask;
            }

            Clipboard.SetText(bundlePath);
            _lastSupportBundlePath = bundlePath;
            SetResult("PASS", "COPY_BUNDLE_PATH", $"Copied {bundlePath}", Array.Empty<Finding>(), bundlePath);
            RefreshReportViewer();
        }
        catch (Exception ex)
        {
            SetResult("FAIL", "COPY_BUNDLE_PATH", ex.Message, Array.Empty<Finding>(), ex.ToString());
        }

        return Task.CompletedTask;
    }

    private Task OpenLogFolder()
    {
        return OpenDeploymentFolder("Open Logs", "FoALoader", "logs");
    }

    private Task OpenReportFolder()
    {
        return OpenDeploymentFolder("Open Reports", "FoALoader", "reports");
    }

    private Task OpenSupportBundleFolder()
    {
        return OpenDeploymentFolder("Open Bundles", "FoALoader", "support-bundles");
    }

    private Task ViewLatestGateEvidenceAsync()
    {
        var searchedRoots = EnumerateGateEvidenceRoots()
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToArray();

        try
        {
            var evidence = FindLatestGateEvidence(searchedRoots);
            if (evidence is null)
            {
                var finding = new Finding(
                    "Warning",
                    "GATE-001",
                    "release-gate",
                    "bin/foa-loader-release-gate/evidence",
                    "No report-page navigation gate evidence was found. Run the release gate first, then try again.");
                SetResult(
                    "WARN",
                    "GATE_EVIDENCE_NOT_FOUND",
                    "No latest release-gate report-page evidence found.",
                    new[] { finding },
                    BuildGateEvidenceSearchReport(searchedRoots, null));
                RefreshReportViewer();
                return Task.CompletedTask;
            }

            OpenShellPath(evidence.ScreenshotRoot);
            OpenShellPath(evidence.JsonSummary);
            SetResult(
                "PASS",
                "GATE_EVIDENCE_OPENED",
                $"Opened latest release-gate report-page evidence from {evidence.EvidenceRoot}.",
                Array.Empty<Finding>(),
                BuildGateEvidenceSearchReport(searchedRoots, evidence));
            RefreshReportViewer();
        }
        catch (Exception ex)
        {
            SetResult("FAIL", "GATE_EVIDENCE_OPEN_FAILED", ex.Message, Array.Empty<Finding>(), ex.ToString());
        }

        return Task.CompletedTask;
    }

    private Task OpenDeploymentFolder(string action, params string[] relativeParts)
    {
        var root = _deploymentRoot.Text.Trim();
        if (!Directory.Exists(root))
        {
            SetResult("FAIL", "DEPLOYMENT_INVALID", $"Folder not found: {root}", Array.Empty<Finding>(), string.Empty);
            return Task.CompletedTask;
        }

        try
        {
            var targetRoot = relativeParts.Aggregate(root, Path.Combine);
            Directory.CreateDirectory(targetRoot);
            Process.Start(new ProcessStartInfo
            {
                FileName = "explorer.exe",
                Arguments = Quote(targetRoot),
                UseShellExecute = true
            });
            SetResult("PASS", action.ToUpperInvariant().Replace(' ', '_'), $"Opened {targetRoot}.", Array.Empty<Finding>(), string.Empty);
            RefreshReportViewer();
        }
        catch (Exception ex)
        {
            SetResult("FAIL", action.ToUpperInvariant().Replace(' ', '_'), ex.Message, Array.Empty<Finding>(), ex.ToString());
        }

        return Task.CompletedTask;
    }

    private GateEvidence? FindLatestGateEvidence(IEnumerable<string> evidenceRoots)
    {
        return evidenceRoots
            .Select(TryReadGateEvidence)
            .Where(evidence => evidence is not null)
            .OrderByDescending(evidence => evidence!.LastWriteUtc)
            .FirstOrDefault();
    }

    private static GateEvidence? TryReadGateEvidence(string evidenceRoot)
    {
        if (!Directory.Exists(evidenceRoot))
            return null;

        var screenshotRoot = FindNewestDirectory(evidenceRoot, "desktop-tool-report-page-navigation-regression*.pages");
        var jsonSummary = FindGateEvidenceJson(evidenceRoot);
        if (screenshotRoot is null || jsonSummary is null)
            return null;

        var lastWriteUtc = screenshotRoot.LastWriteTimeUtc > jsonSummary.LastWriteTimeUtc
            ? screenshotRoot.LastWriteTimeUtc
            : jsonSummary.LastWriteTimeUtc;

        return new GateEvidence(
            evidenceRoot,
            screenshotRoot.FullName,
            jsonSummary.FullName,
            lastWriteUtc);
    }

    private IEnumerable<string> EnumerateGateEvidenceRoots()
    {
        foreach (var seed in new[] { _appRoot, _packageRoot.Text.Trim(), _deploymentRoot.Text.Trim(), Environment.CurrentDirectory })
        {
            if (string.IsNullOrWhiteSpace(seed))
                continue;

            string fullSeed;
            try
            {
                fullSeed = Path.GetFullPath(seed);
            }
            catch
            {
                continue;
            }

            foreach (var root in EnumerateGateEvidenceRootsFromSeed(fullSeed))
                yield return root;
        }
    }

    private static IEnumerable<string> EnumerateGateEvidenceRootsFromSeed(string seed)
    {
        yield return Path.Combine(seed, "bin", "foa-loader-release-gate", "evidence");
        yield return Path.Combine(seed, "foa-loader-release-gate", "evidence");
        yield return Path.Combine(seed, "FoALoader", "release-gate", "evidence");

        var current = Directory.Exists(seed)
            ? new DirectoryInfo(seed)
            : Directory.GetParent(seed);
        while (current is not null)
        {
            yield return Path.Combine(current.FullName, "bin", "foa-loader-release-gate", "evidence");
            yield return Path.Combine(current.FullName, "foa-loader-release-gate", "evidence");
            current = current.Parent;
        }
    }

    private static DirectoryInfo? FindNewestDirectory(string root, string pattern)
    {
        try
        {
            return new DirectoryInfo(root)
                .EnumerateDirectories(pattern, SearchOption.TopDirectoryOnly)
                .OrderByDescending(directory => directory.LastWriteTimeUtc)
                .FirstOrDefault();
        }
        catch
        {
            return null;
        }
    }

    private static FileInfo? FindGateEvidenceJson(string evidenceRoot)
    {
        var exact = Path.Combine(evidenceRoot, "desktop-tool-report-page-navigation-regression.json");
        if (File.Exists(exact))
            return new FileInfo(exact);

        try
        {
            var pageJson = new DirectoryInfo(evidenceRoot)
                .EnumerateFiles("desktop-tool-report-page-navigation-regression*.json", SearchOption.TopDirectoryOnly)
                .Where(file => !file.Name.Contains(".report-page-navigation-regression.", StringComparison.OrdinalIgnoreCase))
                .OrderByDescending(file => file.LastWriteTimeUtc)
                .FirstOrDefault();
            if (pageJson is not null)
                return pageJson;
        }
        catch
        {
            return null;
        }

        var summary = Path.Combine(evidenceRoot, "FoALoader.release-gate.summary.json");
        return File.Exists(summary) ? new FileInfo(summary) : null;
    }

    private static void OpenShellPath(string path)
    {
        Process.Start(new ProcessStartInfo
        {
            FileName = path,
            UseShellExecute = true
        });
    }

    private static string BuildGateEvidenceSearchReport(IEnumerable<string> searchedRoots, GateEvidence? evidence)
    {
        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Latest Gate Evidence");
        builder.AppendLine();
        if (evidence is not null)
        {
            builder.AppendLine("Opened:");
            builder.AppendLine($"- PNG folder: {evidence.ScreenshotRoot}");
            builder.AppendLine($"- JSON summary: {evidence.JsonSummary}");
            builder.AppendLine($"- Evidence root: {evidence.EvidenceRoot}");
            builder.AppendLine($"- Last write UTC: {evidence.LastWriteUtc:o}");
            builder.AppendLine();
        }
        else
        {
            builder.AppendLine("No complete report-page navigation gate evidence was found.");
            builder.AppendLine("Expected files:");
            builder.AppendLine("- desktop-tool-report-page-navigation-regression.pages");
            builder.AppendLine("- desktop-tool-report-page-navigation-regression.json");
            builder.AppendLine();
        }

        builder.AppendLine("Searched roots:");
        foreach (var root in searchedRoots)
            builder.AppendLine($"- {root}");
        return builder.ToString();
    }

    private async Task RunToolAsync(string action, string fileName, IEnumerable<string> arguments)
    {
        SetBusy(true);
        _state.Text = $"{action} running";
        _state.ForeColor = Theme.Gold;
        _summary.Text = "Working...";
        _findings.Items.Clear();
        _output.Clear();

        try
        {
            var result = await ToolProcess.RunAsync(fileName, arguments, _appRoot).ConfigureAwait(true);
            var parsed = ToolJson.TryParse(result.Output);
            var status = parsed?.Status ?? (result.ExitCode == 0 ? "PASS" : "FAIL");
            var health = parsed?.HealthState ?? parsed?.DiagnosticsState ?? parsed?.PluginState ?? parsed?.DuplicateResolverState ?? parsed?.QuarantineManagerState ?? parsed?.LogDiagnosticsState ?? parsed?.BundleState ?? parsed?.ReleaseState ?? parsed?.Mode ?? action;
            var summary = parsed?.Summary ?? $"Exit code {result.ExitCode}";
            var output = string.IsNullOrWhiteSpace(result.Error)
                ? result.Output
                : result.Output + Environment.NewLine + result.Error;

            if (parsed is not null)
                RememberSupportBundle(parsed);

            SetResult(status, health, summary, parsed?.Findings ?? Array.Empty<Finding>(), output);
            RefreshReportViewer(parsed);
        }
        catch (Exception ex)
        {
            SetResult("FAIL", action, ex.Message, Array.Empty<Finding>(), ex.ToString());
        }
        finally
        {
            SetBusy(false);
        }
    }

    private void SetBusy(bool busy)
    {
        UseWaitCursor = busy;
        foreach (var button in _actionButtons)
            button.Enabled = !busy;
    }

    private void SetResult(string status, string health, string summary, IReadOnlyList<Finding> findings, string output)
    {
        _state.Text = $"{status} / {health}";
        _state.ForeColor = status switch
        {
            "PASS" => Theme.Pass,
            "WARN" => Theme.Warn,
            "FAIL" => Theme.Fail,
            _ => Theme.Gold
        };
        _summary.Text = summary;
        _output.Text = output;
        _findings.Items.Clear();

        foreach (var finding in findings)
        {
            var item = new ListViewItem(finding.Severity);
            item.SubItems.Add(finding.Code);
            item.SubItems.Add(finding.Stage);
            item.SubItems.Add(finding.Path);
            item.SubItems.Add(finding.Message);
            item.ForeColor = finding.Severity switch
            {
                "Error" => Theme.Fail,
                "Warning" => Theme.Warn,
                _ => Theme.Text
            };
            _findings.Items.Add(item);
        }
    }

    private void RefreshReportViewer(ToolJson? parsed = null)
    {
        if (parsed is not null)
            RememberSupportBundle(parsed);

        var root = _deploymentRoot.Text.Trim();
        if (!Directory.Exists(root))
        {
            var message = $"Deployment folder not found: {root}";
            _diagnosticsSummary.Text = message;
            _pluginInventory.Text = message;
            _pluginCompatibility.Text = message;
            _duplicateResolver.Text = message;
            _quarantineManager.Text = message;
            _logDiagnostics.Text = message;
            _packageHealth.Text = message;
            _signingReadiness.Text = BuildSigningReadinessReport(_packageRoot.Text.Trim(), root);
            _loaderCheck.Text = "No loader check has run in this session.";
            UpdateHealthDashboard(root, parsed);
            return;
        }

        _diagnosticsSummary.Text = ReadTextFileOrMessage(
            Path.Combine(root, "FoALoader", "reports", "diagnostics", "FoALoaderDiagnostics_latest.txt"),
            "No latest diagnostics summary found. Run Full Diagnostics first.");
        _pluginInventory.Text = BuildPluginInventoryReport(root);
        _pluginCompatibility.Text = BuildPluginCompatibilityReport(root);
        _duplicateResolver.Text = BuildDuplicateResolverReport(root);
        _quarantineManager.Text = BuildQuarantineManagerReport(root);
        _logDiagnostics.Text = BuildLogDiagnosticsReport(root);
        _packageHealth.Text = BuildPackageHealthReport(root);
        _signingReadiness.Text = BuildSigningReadinessReport(_packageRoot.Text.Trim(), root);
        if (string.IsNullOrWhiteSpace(_loaderCheck.Text))
            _loaderCheck.Text = "No loader check has run in this session.";
        UpdateHealthDashboard(root, parsed);
    }

    private void ShowStartupRepairResult(StartupRepairResult result)
    {
        var context = FoALoaderContextDetector.Detect(_deploymentRoot.Text.Trim());
        if (result.Actions.Count == 0 && result.Findings.Count == 0 && !context.RequiresConfirmedMigration)
            return;

        var findings = result.Findings.Concat(context.Findings).ToArray();
        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader startup self-repair");
        builder.AppendLine();
        builder.AppendLine($"Status: {result.Status}");
        builder.AppendLine($"Runtime: {context.Runtime}");
        builder.AppendLine($"Loader state: {context.LoaderState}");
        builder.AppendLine($"Declared backend: {FormatReportValue(context.DeclaredBackend)}");
        builder.AppendLine($"Desired backend: {FormatReportValue(context.DesiredBackendDefault)}");
        builder.AppendLine($"Default action: {context.DefaultAction}");
        builder.AppendLine($"Package kind: {context.PackageKind}");
        builder.AppendLine($"Crash log: {CrashLogger.GetLogPath()}");
        if (result.Actions.Count > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Actions:");
            foreach (var action in result.Actions)
                builder.AppendLine($"- {action}");
        }

        if (findings.Length > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Findings:");
            foreach (var finding in findings)
                builder.AppendLine($"- [{finding.Severity}] {finding.Code} {finding.Stage} {finding.Path} - {finding.Message}");
        }

        SetResult(WorstStatus(result.Status, context.DashboardStatus), "STARTUP_SELF_REPAIR", $"{context.Summary}; startup self-repair completed with {findings.Length} finding(s).", findings, builder.ToString());
    }
    private void SelectReportPage(string title)
    {
        if (_reportViewer is not null && !_reportViewer.IsDisposed)
        {
            RefreshReportViewer();
            _reportViewer.UpdateReports(CreateReportSnapshots());
            _reportViewer.SelectPage(title);
        }
    }

    private Task OpenReportPageAsync()
    {
        OpenReportPage();
        return Task.CompletedTask;
    }

    private void OpenReportPage(string? selectedTitle = null)
    {
        RefreshReportViewer();
        var snapshots = CreateReportSnapshots();
        if (_reportViewer is null || _reportViewer.IsDisposed)
        {
            _reportViewer = new ReportViewerForm(
                _assets.Panel,
                _assets.Button,
                _assets.ButtonHover,
                _windowIcon,
                snapshots,
                () =>
                {
                    RefreshReportViewer();
                    return CreateReportSnapshots();
                },
                CopySupportBundlePath);
            _reportViewer.FormClosed += (_, _) => _reportViewer = null;
            _reportViewer.Show(this);
        }
        else
        {
            _reportViewer.UpdateReports(snapshots);
            if (_reportViewer.WindowState == FormWindowState.Minimized)
                _reportViewer.WindowState = FormWindowState.Normal;
            _reportViewer.Activate();
        }

        if (!string.IsNullOrWhiteSpace(selectedTitle))
            _reportViewer?.SelectPage(selectedTitle);
    }

    private IReadOnlyList<ReportSnapshot> CreateReportSnapshots()
    {
        return new[]
        {
            new ReportSnapshot("Command Output", _output.Text),
            new ReportSnapshot("Diagnostics Summary", _diagnosticsSummary.Text),
            new ReportSnapshot("Plugin Inventory", _pluginInventory.Text),
            new ReportSnapshot("Plugin Compatibility", _pluginCompatibility.Text),
            new ReportSnapshot("Duplicate Resolver", _duplicateResolver.Text),
            new ReportSnapshot("Quarantine Manager", _quarantineManager.Text),
            new ReportSnapshot("Log Diagnostics", _logDiagnostics.Text),
            new ReportSnapshot("Package Health", _packageHealth.Text),
            new ReportSnapshot("Signing Readiness", _signingReadiness.Text),
            new ReportSnapshot("Loader Check", _loaderCheck.Text)
        };
    }

    private void UpdateHealthDashboard(string root, ToolJson? parsed)
    {
        if (_healthCards.Count == 0)
            return;

        if (!Directory.Exists(root))
        {
            SetHealthCard("Loader", "FAIL", "Game root not found.");
            SetHealthCard("Package", "FAIL", "Game root not found.");
            SetHealthCard("Plugins", "FAIL", "Game root not found.");
            SetHealthCard("Logs", "FAIL", "Game root not found.");
            return;
        }

        var context = FoALoaderContextDetector.Detect(root);
        _summary.AccessibleDescription = context.Vortex?.Summary;
        foreach (var button in _actionButtons.Where(button => button.Text == "Vortex & Links"))
            button.AccessibleDescription = context.Vortex?.Summary;
        if (context.Vortex?.Manifests.Count > 0 && !_summary.Text.Contains("Vortex:", StringComparison.Ordinal))
            _summary.Text += " Vortex: deployment detected; see Vortex & Links.";
        var diagnostics = ReadJsonObject(Path.Combine(root, "FoALoader", "reports", "diagnostics", "FoALoaderDiagnostics_latest.json"));
        var pluginInventory = ReadJsonObject(Path.Combine(root, "FoALoader", "reports", "plugin-inventory", "FoALoaderPluginInventory_latest.json"));
        var logDiagnostics = ReadJsonObject(Path.Combine(root, "FoALoader", "reports", "log-diagnostics", "FoALoaderLogDiagnostics_latest.json"));
        var manifest = ReadJsonObject(Path.Combine(root, "FoALoader.manifest.json"));

        if (string.Equals(context.Runtime, "IL2CPP", StringComparison.OrdinalIgnoreCase))
        {
            var health = InspectIl2CppHealth(root);
            UpdateLoaderCard(context, null, null);
            UpdatePackageCard(root, _packageRoot.Text.Trim(), context, manifest, null);
            SetHealthCard(
                "Plugins",
                health.StartupComplete && health.LoadedPlugins.Count > 0 ? "PASS" : "FAIL",
                health.StartupComplete ? $"{health.LoadedPlugins.Count} IL2CPP plugins loaded successfully." : "IL2CPP chainloader startup is incomplete.");
            SetHealthCard(
                "Logs",
                health.LogPresent && health.ErrorLines.Count == 0 && health.StartupComplete ? "PASS" : "FAIL",
                health.LogPresent
                    ? $"{health.ErrorLines.Count} errors; chainloader {(health.StartupComplete ? "complete" : "incomplete")}."
                    : "BepInEx LogOutput.log was not found.");
            return;
        }

        UpdateLoaderCard(context, diagnostics, parsed);
        UpdatePackageCard(root, _packageRoot.Text.Trim(), context, manifest, diagnostics);
        UpdatePluginsCard(pluginInventory, parsed);
        UpdateLogsCard(root, logDiagnostics);
    }

    private void UpdateLoaderCard(LoaderRuntimeContext context, JsonObject? diagnostics, ToolJson? parsed)
    {
        if (diagnostics is not null)
        {
            var state = ReadJsonRawString(diagnostics, "diagnosticsState") ?? ReadJsonRawString(diagnostics, "healthState") ?? "DIAGNOSTICS_READY";
            var status = WorstStatus(context.DashboardStatus, StatusFromReport(diagnostics, state));
            SetHealthCard("Loader", status, $"{context.DashboardDetail} {state}; {CountReportFindings(diagnostics)} findings.");
            return;
        }

        var parsedState = parsed?.DiagnosticsState ?? parsed?.HealthState ?? parsed?.Mode;
        if (!string.IsNullOrWhiteSpace(parsedState) && parsed is not null)
        {
            var status = WorstStatus(context.DashboardStatus, StatusFromState(parsed.Status, parsedState!, parsed.Findings));
            SetHealthCard("Loader", status, $"{context.DashboardDetail} {parsedState}; {parsed.Findings.Count} findings.");
            return;
        }

        SetHealthCard("Loader", context.DashboardStatus, context.DashboardDetail);
    }

    private void UpdatePackageCard(string root, string packageRoot, LoaderRuntimeContext context, JsonObject? manifest, JsonObject? diagnostics)
    {
        var packageRootToUse = string.IsNullOrWhiteSpace(packageRoot) ? root : packageRoot;
        var universalManifest = ReadJsonObject(Path.Combine(packageRootToUse, "FoALoader.universal.manifest.json"));
        if (universalManifest is not null)
        {
            var universalVersion = ReadJsonRawString(universalManifest, "version") ?? "unknown version";
            var selected = context.DesiredBackendDefault ?? context.DeclaredBackend ?? "unknown backend";
            SetHealthCard("Package", "PASS", $"Universal package: {universalVersion}; selected {selected}.");
            return;
        }

        var packageManifest = ReadJsonObject(Path.Combine(packageRootToUse, "FoALoader.manifest.json"));
        if (manifest is null && packageManifest is not null)
            manifest = packageManifest;

        if (manifest is null)
        {
            SetHealthCard("Package", "WARN", $"No package manifest; detected {context.Runtime}/{context.LoaderState}.");
            return;
        }

        var packageComponent = FindDiagnosticsComponent(diagnostics, "Package Verification");
        if (packageComponent is not null)
        {
            var state = ReadJsonRawString(packageComponent, "state") ?? "PACKAGE_CHECKED";
            SetHealthCard("Package", StatusFromReport(packageComponent, state), FormatCardDetail(state, CountReportFindings(diagnostics)));
            return;
        }

        var version = ReadJsonRawString(manifest, "version") ?? "unknown version";
        var backend = ReadJsonRawString(manifest, "backend") ?? ReadJsonRawString(manifest, "targetRuntime") ?? context.DeclaredBackend ?? "unknown backend";
        SetHealthCard("Package", "PASS", $"Manifest present: {version}; {backend}.");
    }

    private static string WorstStatus(params string[] statuses)
    {
        if (statuses.Any(status => string.Equals(status, "FAIL", StringComparison.OrdinalIgnoreCase)))
            return "FAIL";
        if (statuses.Any(status => string.Equals(status, "WARN", StringComparison.OrdinalIgnoreCase)))
            return "WARN";
        if (statuses.Any(status => string.Equals(status, "PASS", StringComparison.OrdinalIgnoreCase)))
            return "PASS";
        return "WARN";
    }
    private void UpdatePluginsCard(JsonObject? pluginInventory, ToolJson? parsed)
    {
        if (pluginInventory is not null)
        {
            var state = ReadJsonRawString(pluginInventory, "pluginState") ?? "PLUGIN_INVENTORY_READY";
            var count = ReadJsonRawString(pluginInventory, "pluginCount") ?? "0";
            SetHealthCard("Plugins", StatusFromReport(pluginInventory, state), $"{state}; {count} plugins.");
            return;
        }

        if (!string.IsNullOrWhiteSpace(parsed?.PluginState))
        {
            SetHealthCard("Plugins", StatusFromState(parsed.Status, parsed.PluginState, parsed.Findings), FormatCardDetail(parsed.PluginState, parsed.Findings.Count));
            return;
        }

        SetHealthCard("Plugins", "WARN", "Run Plugin Inventory.");
    }

    private void UpdateLogsCard(string root, JsonObject? logDiagnostics)
    {
        var logRoot = Path.Combine(root, "FoALoader", "logs");
        var legacyLogCount = Directory.GetFiles(root, "*.log", SearchOption.TopDirectoryOnly)
            .Count(path =>
            {
                var name = Path.GetFileName(path);
                return !string.IsNullOrWhiteSpace(name) &&
                       (name.StartsWith("FoALoader.", StringComparison.OrdinalIgnoreCase) ||
                       (name.StartsWith("doorstop", StringComparison.OrdinalIgnoreCase) && name.EndsWith(".log", StringComparison.OrdinalIgnoreCase)) ||
                       (name.StartsWith("output_log", StringComparison.OrdinalIgnoreCase) && name.EndsWith(".txt", StringComparison.OrdinalIgnoreCase)));
            });

        if (legacyLogCount > 0)
        {
            SetHealthCard("Logs", "WARN", $"{legacyLogCount} root log file(s) need organizing.");
            return;
        }

        if (logDiagnostics is not null)
        {
            var state = ReadJsonRawString(logDiagnostics, "logDiagnosticsState") ?? "LOG_DIAGNOSTICS_READY";
            SetHealthCard("Logs", StatusFromReport(logDiagnostics, state), FormatCardDetail(state, CountReportFindings(logDiagnostics)));
            return;
        }

        if (Directory.Exists(logRoot))
        {
            SetHealthCard("Logs", "PASS", "Organized log root is ready.");
            return;
        }

        SetHealthCard("Logs", "WARN", "No organized logs yet.");
    }

    private void SetHealthCard(string title, string status, string detail)
    {
        if (_healthCards.TryGetValue(title, out var card))
            card.SetState(status, detail);
    }

    private static JsonObject? FindDiagnosticsComponent(JsonObject? diagnostics, string name)
    {
        if (diagnostics?["components"] is not JsonArray components)
            return null;

        return components
            .OfType<JsonObject>()
            .FirstOrDefault(component => string.Equals(ReadJsonRawString(component, "name"), name, StringComparison.OrdinalIgnoreCase));
    }

    private static string StatusFromReport(JsonObject report, string? state)
    {
        var findings = ReadFindings(report);
        return StatusFromState(ReadJsonRawString(report, "status"), state, findings);
    }

    private static string StatusFromState(string? status, string? state, IReadOnlyList<Finding> findings)
    {
        if (findings.Any(finding => string.Equals(finding.Severity, "Error", StringComparison.OrdinalIgnoreCase)))
            return "FAIL";

        if (string.Equals(status, "FAIL", StringComparison.OrdinalIgnoreCase) ||
            ContainsAny(state, "ERROR", "INVALID", "MISSING", "BLOCKED", "FAILED"))
        {
            return "FAIL";
        }

        if (findings.Any(finding => string.Equals(finding.Severity, "Warning", StringComparison.OrdinalIgnoreCase)) ||
            string.Equals(status, "WARN", StringComparison.OrdinalIgnoreCase) ||
            ContainsAny(state, "WARN", "WARNING", "PARTIAL", "NOT_RUN"))
        {
            return "WARN";
        }

        return "PASS";
    }

    private static bool ContainsAny(string? value, params string[] needles)
    {
        if (string.IsNullOrWhiteSpace(value))
            return false;

        return needles.Any(needle => value.Contains(needle, StringComparison.OrdinalIgnoreCase));
    }

    private static string FormatCardDetail(string state, int findingCount)
    {
        return $"{state}; {findingCount} finding{(findingCount == 1 ? string.Empty : "s")}.";
    }

    private static int CountReportFindings(JsonObject? report)
    {
        return report is null ? 0 : ReadFindings(report).Count;
    }

    private static IReadOnlyList<Finding> ReadFindings(JsonObject report)
    {
        var findings = new List<Finding>();
        if (report["findings"] is JsonObject singleFinding)
        {
            findings.Add(ReadFindingObject(singleFinding));
        }
        else if (report["findings"] is JsonArray array)
        {
            foreach (var item in array.OfType<JsonObject>())
                findings.Add(ReadFindingObject(item));
        }

        return findings;
    }

    private static Finding ReadFindingObject(JsonObject item)
    {
        return new Finding(
            ReadJsonRawString(item, "severity") ?? string.Empty,
            ReadJsonRawString(item, "code") ?? string.Empty,
            ReadJsonRawString(item, "stage") ?? string.Empty,
            ReadJsonRawString(item, "path") ?? string.Empty,
            ReadJsonRawString(item, "message") ?? string.Empty);
    }

    private static string? ReadJsonRawString(JsonObject obj, string name)
    {
        return JsonReportValue.ReadNullableString(obj, name);
    }

    private void RememberSupportBundle(ToolJson parsed)
    {
        var bundlePath = parsed.SupportBundlePath ?? parsed.BundlePath;
        if (!string.IsNullOrWhiteSpace(bundlePath))
            _lastSupportBundlePath = bundlePath;
    }

    private string? ResolveLatestSupportBundlePath()
    {
        if (!string.IsNullOrWhiteSpace(_lastSupportBundlePath) && File.Exists(_lastSupportBundlePath))
            return _lastSupportBundlePath;

        var root = _deploymentRoot.Text.Trim();
        if (!Directory.Exists(root))
            return null;

        var diagnosticsJson = ReadJsonObject(Path.Combine(root, "FoALoader", "reports", "diagnostics", "FoALoaderDiagnostics_latest.json"));
        var diagnosticsBundlePath = diagnosticsJson is null ? null : ReadJsonString(diagnosticsJson, "supportBundlePath");
        if (!string.IsNullOrWhiteSpace(diagnosticsBundlePath) && File.Exists(diagnosticsBundlePath))
            return diagnosticsBundlePath;

        var supportRoot = Path.Combine(root, "FoALoader", "support-bundles");
        if (!Directory.Exists(supportRoot))
            return null;

        return Directory.GetFiles(supportRoot, "FoALoaderSupport_*.zip", SearchOption.TopDirectoryOnly)
            .Select(path => new FileInfo(path))
            .OrderByDescending(file => file.LastWriteTimeUtc)
            .FirstOrDefault()
            ?.FullName;
    }

    private static string ReadTextFileOrMessage(string path, string message)
    {
        try
        {
            return File.Exists(path) ? File.ReadAllText(path) : message;
        }
        catch (Exception ex)
        {
            return $"Could not read {path}{Environment.NewLine}{ex.Message}";
        }
    }

    private static string BuildLogDiagnosticsReport(string root)
    {
        var textPath = Path.Combine(root, "FoALoader", "reports", "log-diagnostics", "FoALoaderLogDiagnostics_latest.txt");
        if (File.Exists(textPath))
            return ReadTextFileOrMessage(textPath, "Could not read latest log diagnostics summary.");

        var reportPath = Path.Combine(root, "FoALoader", "reports", "log-diagnostics", "FoALoaderLogDiagnostics_latest.json");
        var report = ReadJsonObject(reportPath);
        if (report is null)
            return "No latest log diagnostics report found. Run Log Diagnostics or Full Diagnostics first.";

        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Log Diagnostics");
        builder.AppendLine();
        builder.AppendLine($"Status: {ReadJsonString(report, "status")}");
        builder.AppendLine($"State: {ReadJsonString(report, "logDiagnosticsState")}");
        builder.AppendLine($"Checked UTC: {ReadJsonString(report, "checkedAtUtc")}");
        builder.AppendLine($"Log path: {ReadJsonString(report, "logPath")}");
        builder.AppendLine($"Log present: {ReadJsonString(report, "logPresent")}");
        builder.AppendLine($"Inspected lines: {ReadJsonString(report, "inspectedLineCount")}");

        if (report["checkpoints"] is JsonObject checkpoints)
        {
            builder.AppendLine();
            builder.AppendLine("Checkpoints:");
            builder.AppendLine($"- Preloader seen: {ReadJsonString(checkpoints, "preloaderSeen")}");
            builder.AppendLine($"- Chainloader seen: {ReadJsonString(checkpoints, "chainloaderSeen")}");
            builder.AppendLine($"- Plugin count: {ReadJsonString(checkpoints, "pluginCount")}");
        }

        builder.AppendLine();
        builder.AppendLine("Rule matches:");
        var matches = report["ruleMatches"] as JsonArray;
        if (matches is null || matches.Count == 0)
        {
            builder.AppendLine("- None");
        }
        else
        {
            foreach (var match in matches.OfType<JsonObject>())
                builder.AppendLine($"- [{ReadJsonString(match, "severity")}] {ReadJsonString(match, "code")} {ReadJsonString(match, "stage")} count={ReadJsonString(match, "count")} - {ReadJsonString(match, "message")}");
        }

        AppendFindings(builder, report);
        return builder.ToString();
    }

    private static string BuildPluginInventoryReport(string root)
    {
        var reportPath = Path.Combine(root, "FoALoader", "reports", "plugin-inventory", "FoALoaderPluginInventory_latest.json");
        var report = ReadJsonObject(reportPath);
        if (report is null)
            return "No latest plugin inventory report found. Run Plugin Inventory or Full Diagnostics first.";

        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Plugin Inventory");
        builder.AppendLine();
        builder.AppendLine($"Status: {ReadJsonString(report, "status")}");
        builder.AppendLine($"State: {ReadJsonString(report, "pluginState")}");
        builder.AppendLine($"Checked UTC: {ReadJsonString(report, "checkedAtUtc")}");
        builder.AppendLine($"Plugin count: {ReadJsonString(report, "pluginCount")}");
        builder.AppendLine($"Plugin root: {ReadJsonString(report, "pluginRoot")}");
        builder.AppendLine($"JSON report: {ReadJsonString(report, "jsonReportPath")}");
        builder.AppendLine($"CSV report: {ReadJsonString(report, "csvReportPath")}");
        AppendFindings(builder, report);

        builder.AppendLine();
        builder.AppendLine("Plugins:");
        var plugins = report["plugins"] as JsonArray;
        if (plugins is null || plugins.Count == 0)
        {
            builder.AppendLine("- None");
        }
        else
        {
            foreach (var item in plugins.OfType<JsonObject>())
            {
                builder.AppendLine($"- {ReadJsonString(item, "path")}");
                builder.AppendLine($"  Assembly: {ReadJsonString(item, "assemblyName")} {ReadJsonString(item, "assemblyVersion")}");
                builder.AppendLine($"  GUIDs: {ReadJsonArray(item, "pluginGuids")}");
                builder.AppendLine($"  Missing references: {ReadJsonArray(item, "missingReferences")}");
                builder.AppendLine($"  Zone blocked: {ReadJsonString(item, "zoneIdentifierBlocked")}");
            }
        }

        return builder.ToString();
    }

    private static string BuildPluginCompatibilityReport(string root)
    {
        var reportPath = Path.Combine(root, "FoALoader", "reports", "plugin-inventory", "FoALoaderPluginInventory_latest.json");
        var report = ReadJsonObject(reportPath);
        if (report is null)
            return "No latest plugin inventory report found. Run Plugin Inventory or Full Diagnostics first.";

        var plugins = report["plugins"] as JsonArray ?? new JsonArray();
        var pluginObjects = plugins.OfType<JsonObject>().ToArray();
        var duplicateGuidMap = pluginObjects
            .SelectMany(plugin => ReadJsonStringArray(plugin, "pluginGuids").Select(guid => new { Guid = guid, Plugin = plugin }))
            .GroupBy(item => item.Guid, StringComparer.OrdinalIgnoreCase)
            .Where(group => group.Count() > 1)
            .ToDictionary(group => group.Key, group => group.Select(item => ReadJsonString(item.Plugin, "path")).ToArray(), StringComparer.OrdinalIgnoreCase);
        var duplicateAssemblyMap = pluginObjects
            .Where(plugin => ReadJsonBoolean(plugin, "managedAssembly") && !string.IsNullOrWhiteSpace(ReadJsonRawString(plugin, "assemblyName")))
            .GroupBy(plugin => ReadJsonRawString(plugin, "assemblyName")!, StringComparer.OrdinalIgnoreCase)
            .Where(group => group.Count() > 1)
            .ToDictionary(group => group.Key, group => group.Select(plugin => ReadJsonString(plugin, "path")).ToArray(), StringComparer.OrdinalIgnoreCase);

        var missingDependency = pluginObjects
            .Where(plugin => ReadJsonStringArray(plugin, "missingReferences").Count > 0)
            .ToArray();
        var blockedFiles = pluginObjects
            .Where(plugin => ReadJsonBoolean(plugin, "zoneIdentifierBlocked"))
            .ToArray();
        var metadataFailures = pluginObjects
            .Where(plugin => !string.IsNullOrWhiteSpace(ReadJsonRawString(plugin, "metadataError")) || !ReadJsonBoolean(plugin, "managedAssembly"))
            .ToArray();
        var duplicatePluginIds = pluginObjects
            .Where(plugin => ReadJsonStringArray(plugin, "pluginGuids").Any(guid => duplicateGuidMap.ContainsKey(guid)))
            .ToArray();
        var duplicateAssemblyNames = pluginObjects
            .Where(plugin =>
            {
                var assemblyName = ReadJsonRawString(plugin, "assemblyName");
                return !string.IsNullOrWhiteSpace(assemblyName) && duplicateAssemblyMap.ContainsKey(assemblyName!);
            })
            .ToArray();

        var riskyPlugins = pluginObjects
            .Select(plugin => BuildPluginRisk(plugin, duplicateGuidMap, duplicateAssemblyMap))
            .Where(risk => risk.Score > 0)
            .OrderByDescending(risk => risk.Score)
            .ThenBy(risk => risk.Path, StringComparer.OrdinalIgnoreCase)
            .Take(10)
            .ToArray();

        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Plugin Compatibility Summary");
        builder.AppendLine();
        builder.AppendLine($"Status: {ReadJsonString(report, "status")}");
        builder.AppendLine($"State: {ReadJsonString(report, "pluginState")}");
        builder.AppendLine($"Checked UTC: {ReadJsonString(report, "checkedAtUtc")}");
        builder.AppendLine($"Plugin count: {ReadJsonString(report, "pluginCount")}");
        builder.AppendLine($"Report: {reportPath}");
        builder.AppendLine();
        builder.AppendLine("Grouped warnings:");
        AppendCompatibilityGroup(builder, "Missing dependency", missingDependency, plugin => ReadJsonArray(plugin, "missingReferences"));
        AppendCompatibilityGroup(builder, "Duplicate plugin ID", duplicatePluginIds, plugin =>
        {
            var duplicateIds = ReadJsonStringArray(plugin, "pluginGuids")
                .Where(guid => duplicateGuidMap.ContainsKey(guid))
                .ToArray();
            return duplicateIds.Length == 0 ? "None" : string.Join(", ", duplicateIds);
        });
        AppendCompatibilityGroup(builder, "Duplicate assembly", duplicateAssemblyNames, plugin => ReadJsonRawString(plugin, "assemblyName") ?? "Unknown assembly");
        AppendCompatibilityGroup(builder, "Blocked file", blockedFiles, _ => "Zone.Identifier present");
        AppendCompatibilityGroup(builder, "Metadata read failure", metadataFailures, plugin => ReadJsonRawString(plugin, "metadataError") ?? "Not a managed plugin assembly");

        if (duplicatePluginIds.Length > 0 || duplicateAssemblyNames.Length > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Guided repair:");
            builder.AppendLine("- Run Resolve Duplicates to preview older duplicate copies, then quarantine them under FoALoader/quarantine/plugins.");
        }

        builder.AppendLine();
        builder.AppendLine("Top 10 risky plugins:");
        if (riskyPlugins.Length == 0)
        {
            builder.AppendLine("- None");
        }
        else
        {
            foreach (var risk in riskyPlugins)
                builder.AppendLine($"- score={risk.Score} {risk.Path} :: {string.Join("; ", risk.Reasons)}");
        }

        return builder.ToString();
    }

    private static PluginRisk BuildPluginRisk(JsonObject plugin, IReadOnlyDictionary<string, string[]> duplicateGuidMap, IReadOnlyDictionary<string, string[]> duplicateAssemblyMap)
    {
        var reasons = new List<string>();
        var score = 0;
        var missingReferences = ReadJsonStringArray(plugin, "missingReferences");
        if (missingReferences.Count > 0)
        {
            score += 100 + (missingReferences.Count * 5);
            reasons.Add($"missing dependencies: {string.Join(", ", missingReferences)}");
        }

        var duplicateIds = ReadJsonStringArray(plugin, "pluginGuids")
            .Where(guid => duplicateGuidMap.ContainsKey(guid))
            .ToArray();
        if (duplicateIds.Length > 0)
        {
            score += 80 + (duplicateIds.Length * 5);
            reasons.Add($"duplicate plugin IDs: {string.Join(", ", duplicateIds)}");
        }

        var assemblyName = ReadJsonRawString(plugin, "assemblyName");
        if (!string.IsNullOrWhiteSpace(assemblyName) && duplicateAssemblyMap.ContainsKey(assemblyName!))
        {
            score += 70;
            reasons.Add($"duplicate assembly name: {assemblyName}");
        }

        if (ReadJsonBoolean(plugin, "zoneIdentifierBlocked"))
        {
            score += 60;
            reasons.Add("blocked file: Zone.Identifier present");
        }

        var metadataError = ReadJsonRawString(plugin, "metadataError");
        if (!string.IsNullOrWhiteSpace(metadataError) || !ReadJsonBoolean(plugin, "managedAssembly"))
        {
            score += 40;
            reasons.Add(string.IsNullOrWhiteSpace(metadataError) ? "metadata read failure" : $"metadata read failure: {metadataError}");
        }

        return new PluginRisk(ReadJsonString(plugin, "path"), score, reasons);
    }

    private static void AppendCompatibilityGroup(StringBuilder builder, string title, IReadOnlyList<JsonObject> plugins, Func<JsonObject, string> detail)
    {
        builder.AppendLine($"- {title}: {plugins.Count}");
        foreach (var plugin in plugins.Take(10))
            builder.AppendLine($"  - {ReadJsonString(plugin, "path")} :: {detail(plugin)}");
        if (plugins.Count > 10)
            builder.AppendLine($"  - ... {plugins.Count - 10} more");
    }

    private static string BuildDuplicateResolverReport(string root)
    {
        var textPath = Path.Combine(root, "FoALoader", "reports", "duplicate-resolver", "FoALoaderDuplicateResolver_latest.txt");
        if (File.Exists(textPath))
            return ReadTextFileOrMessage(textPath, "Could not read latest duplicate resolver summary.");

        var reportPath = Path.Combine(root, "FoALoader", "reports", "duplicate-resolver", "FoALoaderDuplicateResolver_latest.json");
        var report = ReadJsonObject(reportPath);
        if (report is null)
            return "No latest duplicate resolver report found. Run Resolve Duplicates after Plugin Inventory finds duplicate GUIDs or assemblies.";

        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Duplicate Plugin Resolver");
        builder.AppendLine();
        builder.AppendLine($"Status: {ReadJsonString(report, "status")}");
        builder.AppendLine($"State: {ReadJsonString(report, "duplicateResolverState")}");
        builder.AppendLine($"Checked UTC: {ReadJsonString(report, "checkedAtUtc")}");
        builder.AppendLine($"Duplicate groups: {ReadJsonString(report, "duplicateGroupCount")}");
        builder.AppendLine($"Quarantine candidates: {ReadJsonString(report, "quarantineCandidateCount")}");
        builder.AppendLine($"Quarantine root: {ReadJsonString(report, "quarantineRoot")}");

        builder.AppendLine();
        builder.AppendLine("Actions:");
        var actions = report["actions"] as JsonArray;
        if (actions is null || actions.Count == 0)
        {
            builder.AppendLine("- None");
        }
        else
        {
            foreach (var action in actions.OfType<JsonObject>())
            {
                builder.AppendLine($"- {ReadJsonString(action, "action")}: {ReadJsonString(action, "path")}");
                builder.AppendLine($"  Destination: {ReadJsonString(action, "destination")}");
                builder.AppendLine($"  Moved: {ReadJsonString(action, "moved")}");
                builder.AppendLine($"  Reasons: {ReadJsonArray(action, "reasons")}");
            }
        }

        AppendFindings(builder, report);
        return builder.ToString();
    }

    private static string BuildQuarantineManagerReport(string root)
    {
        var textPath = Path.Combine(root, "FoALoader", "reports", "quarantine-manager", "FoALoaderQuarantineManager_latest.txt");
        if (File.Exists(textPath))
            return ReadTextFileOrMessage(textPath, "Could not read latest quarantine manager summary.");

        var reportPath = Path.Combine(root, "FoALoader", "reports", "quarantine-manager", "FoALoaderQuarantineManager_latest.json");
        var report = ReadJsonObject(reportPath);
        if (report is null)
            return "No latest quarantine manager report found. Run Quarantine Manager after Resolve Duplicates quarantines duplicate plugin copies.";

        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Plugin Quarantine Manager");
        builder.AppendLine();
        builder.AppendLine($"Status: {ReadJsonString(report, "status")}");
        builder.AppendLine($"State: {ReadJsonString(report, "quarantineManagerState")}");
        builder.AppendLine($"Checked UTC: {ReadJsonString(report, "checkedAtUtc")}");
        builder.AppendLine($"Mode: {ReadJsonString(report, "mode")}");
        builder.AppendLine($"Quarantine root: {ReadJsonString(report, "quarantineRoot")}");
        builder.AppendLine($"Quarantined DLLs: {ReadJsonString(report, "quarantineCount")}");
        builder.AppendLine($"Restored DLLs: {ReadJsonString(report, "restoredCount")}");

        builder.AppendLine();
        builder.AppendLine("Quarantined plugins:");
        var plugins = report["quarantinedPlugins"] as JsonArray;
        if (plugins is null || plugins.Count == 0)
        {
            builder.AppendLine("- None");
        }
        else
        {
            foreach (var plugin in plugins.OfType<JsonObject>())
            {
                builder.AppendLine($"- {ReadJsonString(plugin, "relativeQuarantinePath")}");
                builder.AppendLine($"  Restore target: {ReadJsonString(plugin, "restoreRelativePath")}");
                builder.AppendLine($"  SHA256: {ReadJsonString(plugin, "sha256")}");
                builder.AppendLine($"  Can restore: {ReadJsonString(plugin, "canRestore")}");
                var blocked = ReadJsonRawString(plugin, "restoreBlockedReason");
                if (!string.IsNullOrWhiteSpace(blocked))
                    builder.AppendLine($"  Blocked: {blocked}");
            }
        }

        builder.AppendLine();
        builder.AppendLine("Actions:");
        var actions = report["actions"] as JsonArray;
        if (actions is null || actions.Count == 0)
        {
            builder.AppendLine("- None");
        }
        else
        {
            foreach (var action in actions.OfType<JsonObject>())
            {
                builder.AppendLine($"- {ReadJsonString(action, "action")}: {ReadJsonString(action, "source")} -> {ReadJsonString(action, "destination")}");
                builder.AppendLine($"  Moved: {ReadJsonString(action, "moved")}");
                builder.AppendLine($"  SHA256: {ReadJsonString(action, "sha256")}");
            }
        }

        if (report["duplicateResolutionEvidence"] is JsonObject evidence)
        {
            builder.AppendLine();
            builder.AppendLine("Duplicate-resolution evidence:");
            builder.AppendLine($"- Resolver reports: {ReadJsonString(evidence, "reportCount")}");
            builder.AppendLine($"- Active plugin DLLs: {ReadJsonString(evidence, "activePluginCount")}");
            builder.AppendLine($"- Quarantined plugin DLLs: {ReadJsonString(evidence, "quarantinedPluginCount")}");
            if (evidence["reports"] is JsonArray evidenceReports && evidenceReports.Count > 0)
            {
                foreach (var item in evidenceReports.OfType<JsonObject>().Take(8))
                    builder.AppendLine($"  - {ReadJsonString(item, "path")} :: {ReadJsonString(item, "duplicateResolverState")} apply={ReadJsonString(item, "apply")} moved={ReadJsonString(item, "movedCount")}");
            }
        }

        AppendFindings(builder, report);
        return builder.ToString();
    }

    private static string BuildSigningReadinessReport(string packageRoot, string deploymentRoot)
    {
        var root = Directory.Exists(packageRoot) ? packageRoot : deploymentRoot;
        var manifest = ReadJsonObject(Path.Combine(root, "FoALoader.manifest.json"));
        var contract = ReadJsonObject(Path.Combine(root, "FoALoader.vortex.contract.json"));
        var components = manifest?["components"] as JsonObject;
        var signing = contract?["signing"] as JsonObject;

        var builder = new StringBuilder();
        builder.AppendLine("FoA Loader Signed-Release Readiness");
        builder.AppendLine();
        builder.AppendLine($"Checked UTC: {DateTime.UtcNow:o}");
        builder.AppendLine($"Package root: {root}");
        builder.AppendLine($"Current status: {ReadJsonRawString(components ?? new JsonObject(), "desktopToolSigningState") ?? "unsigned-dev-build"}");
        builder.AppendLine($"Future status: {ReadJsonRawString(signing ?? new JsonObject(), "publicReleaseExpectedState") ?? "SignedRelease"}");
        builder.AppendLine($"Readiness script: {ReadJsonRawString(signing ?? new JsonObject(), "readinessScript") ?? "FoALoader/scripts/Test-FoALoaderSigningReadiness.ps1"}");
        builder.AppendLine();
        builder.AppendLine("Files requiring signing/reputation evidence:");
        foreach (var relativePath in new[] { "FoALoader.Tools.exe", "FoALoader.Tools.dll", "winhttp.dll" })
            AppendSigningFile(builder, root, relativePath);

        builder.AppendLine();
        builder.AppendLine("Public release gate:");
        builder.AppendLine("- Sign FoALoader.Tools.exe and FoALoader.Tools.dll with Authenticode.");
        builder.AppendLine("- Timestamp the signatures with the certificate authority timestamp service.");
        builder.AppendLine("- Keep winhttp.dll provenance documented as UnityDoorstop/BepInEx native proxy.");
        builder.AppendLine("- Re-run Test-FoALoaderSigningReadiness.ps1 with ExpectedState SignedRelease before upload.");

        return builder.ToString();
    }

    private static void AppendSigningFile(StringBuilder builder, string root, string relativePath)
    {
        var path = Path.Combine(root, relativePath);
        builder.AppendLine($"- {relativePath}");
        if (!File.Exists(path))
        {
            builder.AppendLine("  Status: MISSING");
            builder.AppendLine("  Timestamp: MISSING");
            return;
        }

        var signatureStatus = GetSignedFileStatus(path);
        builder.AppendLine($"  Status: {signatureStatus}");
        builder.AppendLine($"  SHA256: {GetSha256(path)}");
        builder.AppendLine($"  Last write UTC: {File.GetLastWriteTimeUtc(path):o}");
        builder.AppendLine(signatureStatus.Equals("Signed", StringComparison.OrdinalIgnoreCase)
            ? "  Timestamp: verify with Test-FoALoaderSigningReadiness.ps1 SignedRelease"
            : "  Timestamp: MISSING (unsigned dev)");
    }

    private string BuildPackageHealthReport(string root)
    {
        var builder = new StringBuilder();
        var packageRoot = _packageRoot.Text.Trim();
        var context = FoALoaderContextDetector.Detect(root);
        builder.AppendLine("FoA Loader Package Health");
        builder.AppendLine();
        builder.AppendLine($"Deployment root: {root}");
        builder.AppendLine($"Package root: {packageRoot}");
        builder.AppendLine();
        builder.AppendLine("Runtime/backend:");
        builder.AppendLine($"Runtime: {context.Runtime}");
        builder.AppendLine($"Loader state: {context.LoaderState}");
        builder.AppendLine($"Declared backend: {FormatReportValue(context.DeclaredBackend)}");
        builder.AppendLine($"Desired backend: {FormatReportValue(context.DesiredBackendDefault)}");
        builder.AppendLine($"Default action: {context.DefaultAction}");
        builder.AppendLine($"Doorstop target: {FormatReportValue(context.DoorstopTargetAssembly)}");
        builder.AppendLine($"BepInEx5 complete: {context.BepInEx5Complete}");
        builder.AppendLine($"BepInEx6 complete: {context.BepInEx6Complete}");
        builder.AppendLine($"Package kind: {context.PackageKind}");

        var universalManifestPath = Path.Combine(packageRoot, "FoALoader.universal.manifest.json");
        var universalManifest = ReadJsonObject(universalManifestPath);
        builder.AppendLine();
        if (universalManifest is not null)
        {
            builder.AppendLine("Universal package manifest: Present");
            builder.AppendLine($"Package: {ReadJsonString(universalManifest, "package")}");
            builder.AppendLine($"Version: {ReadJsonString(universalManifest, "version")}");
            builder.AppendLine($"Source commit: {ReadJsonString(universalManifest, "sourceCommit")}");
            builder.AppendLine($"Target runtimes: {ReadJsonArray(universalManifest, "targetRuntimes")}");
        }
        else
        {
            builder.AppendLine("Universal package manifest: Missing or unreadable");
        }

        var manifestPath = Path.Combine(root, "FoALoader.manifest.json");
        var manifest = ReadJsonObject(manifestPath);
        builder.AppendLine();
        if (manifest is null)
        {
            builder.AppendLine("Active manifest: Missing or unreadable");
        }
        else
        {
            builder.AppendLine("Active manifest: Present");
            builder.AppendLine($"Package: {ReadJsonString(manifest, "package")}");
            builder.AppendLine($"Version: {ReadJsonString(manifest, "version")}");
            builder.AppendLine($"Backend: {ReadJsonString(manifest, "backend")}");
            builder.AppendLine($"Source commit: {ReadJsonString(manifest, "sourceCommit")}");
            if (manifest["components"] is JsonObject components)
            {
                builder.AppendLine($"BepInEx: {ReadJsonString(components, "BepInEx")}");
                builder.AppendLine($"UnityDoorstop: {ReadJsonString(components, "UnityDoorstop")}");
                builder.AppendLine($"Doorstop flavor: {ReadJsonString(components, "UnityDoorstopWindowsFlavor")}");
                builder.AppendLine($"Diagnostics summary: {ReadJsonString(components, "diagnosticsSummaryPath")}");
            }
        }

        var packageManifestPath = Path.Combine(packageRoot, "FoALoader.manifest.json");
        if (!string.Equals(packageManifestPath, manifestPath, StringComparison.OrdinalIgnoreCase))
        {
            var packageManifest = ReadJsonObject(packageManifestPath);
            builder.AppendLine();
            builder.AppendLine(packageManifest is null ? "Package manifest: Missing or unreadable" : "Package manifest: Present");
            if (packageManifest is not null)
            {
                builder.AppendLine($"Package: {ReadJsonString(packageManifest, "package")}");
                builder.AppendLine($"Version: {ReadJsonString(packageManifest, "version")}");
                builder.AppendLine($"Backend: {ReadJsonString(packageManifest, "backend")}");
            }
        }

        if (context.Findings.Count > 0)
        {
            builder.AppendLine();
            builder.AppendLine("Detector findings:");
            foreach (var finding in context.Findings)
                builder.AppendLine($"- [{finding.Severity}] {finding.Code} {finding.Stage} {finding.Path} - {finding.Message}");
        }

        var diagnosticsPath = Path.Combine(root, "FoALoader", "reports", "diagnostics", "FoALoaderDiagnostics_latest.json");
        var diagnostics = ReadJsonObject(diagnosticsPath);
        builder.AppendLine();
        if (diagnostics is null)
        {
            builder.AppendLine("Latest diagnostics: None");
            builder.AppendLine("Run Full Diagnostics to populate package health details.");
        }
        else
        {
            builder.AppendLine("Latest diagnostics:");
            builder.AppendLine($"Status: {ReadJsonString(diagnostics, "status")}");
            builder.AppendLine($"State: {ReadJsonString(diagnostics, "diagnosticsState")}");
            builder.AppendLine($"Checked UTC: {ReadJsonString(diagnostics, "checkedAtUtc")}");
            builder.AppendLine($"Diagnostics JSON: {ReadJsonString(diagnostics, "latestReportPath")}");
            builder.AppendLine($"Diagnostics summary: {ReadJsonString(diagnostics, "latestSummaryTextPath")}");
            builder.AppendLine($"Support bundle: {ReadJsonString(diagnostics, "supportBundlePath")}");

            builder.AppendLine();
            builder.AppendLine("Components:");
            var components = diagnostics["components"] as JsonArray;
            if (components is null || components.Count == 0)
            {
                builder.AppendLine("- None");
            }
            else
            {
                foreach (var component in components.OfType<JsonObject>())
                    builder.AppendLine($"- {ReadJsonString(component, "name")}: {ReadJsonString(component, "status")} / {ReadJsonString(component, "state")}");
            }

            AppendFindings(builder, diagnostics);
        }

        var latestBundle = ResolveLatestSupportBundlePath();
        builder.AppendLine();
        builder.AppendLine($"Latest support bundle: {FormatReportValue(latestBundle)}");

        return builder.ToString();
    }
    private static JsonObject? ReadJsonObject(string path)
    {
        try
        {
            if (!File.Exists(path))
                return null;

            return JsonNode.Parse(File.ReadAllText(path)) as JsonObject;
        }
        catch
        {
            return null;
        }
    }

    private static JsonObject? TryParseJsonObject(string text)
    {
        try
        {
            return string.IsNullOrWhiteSpace(text) ? null : JsonNode.Parse(text) as JsonObject;
        }
        catch
        {
            return null;
        }
    }

    private static void AppendFindings(StringBuilder builder, JsonObject report)
    {
        builder.AppendLine();
        builder.AppendLine("Findings:");
        var findings = report["findings"] as JsonArray;
        if (findings is null || findings.Count == 0)
        {
            builder.AppendLine("- None");
            return;
        }

        foreach (var item in findings.OfType<JsonObject>())
        {
            builder.AppendLine($"- [{ReadJsonString(item, "severity")}] {ReadJsonString(item, "code")} {ReadJsonString(item, "stage")} {ReadJsonString(item, "path")} - {ReadJsonString(item, "message")}");
        }
    }

    private static string ReadJsonString(JsonObject obj, string name)
    {
        return JsonReportValue.Format(obj[name]);
    }

    private static string ReadJsonArray(JsonObject obj, string name)
    {
        return obj[name] is JsonArray array && array.Count > 0
            ? string.Join(", ", array.Select(FormatReportValue))
            : "None";
    }

    private static IReadOnlyList<string> ReadJsonStringArray(JsonObject obj, string name)
    {
        return obj[name] is JsonArray array
            ? array.Select(FormatReportValue).Where(value => !string.IsNullOrWhiteSpace(value) && value != "null").ToArray()
            : Array.Empty<string>();
    }

    private static bool ReadJsonBoolean(JsonObject obj, string name)
    {
        if (obj[name] is JsonValue value)
        {
            if (value.TryGetValue<bool>(out var boolValue))
                return boolValue;
            if (value.TryGetValue<string>(out var stringValue) && bool.TryParse(stringValue, out var parsed))
                return parsed;
        }

        return false;
    }

    private static int ReadJsonInt(JsonObject? obj, string name)
    {
        if (obj?[name] is not JsonValue value)
            return 0;

        if (value.TryGetValue<int>(out var intValue))
            return intValue;
        if (value.TryGetValue<long>(out var longValue))
            return longValue > int.MaxValue ? int.MaxValue : (int)longValue;
        if (value.TryGetValue<string>(out var stringValue) && int.TryParse(stringValue, NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed))
            return parsed;

        return 0;
    }

    private static string FormatReportValue(object? value)
    {
        return JsonReportValue.Format(value);
    }

    private static string GetSignedFileStatus(string path)
    {
        try
        {
            using var certificate = X509Certificate.CreateFromSignedFile(path);
            return certificate is null ? "NotSigned" : "Signed";
        }
        catch (CryptographicException)
        {
            return "NotSigned";
        }
        catch (Exception ex)
        {
            return $"Unknown ({ex.Message})";
        }
    }

    private static string GetSha256(string path)
    {
        try
        {
            using var stream = File.OpenRead(path);
            var hash = SHA256.HashData(stream);
            return "sha256:" + Convert.ToHexString(hash).ToLowerInvariant();
        }
        catch (Exception ex)
        {
            return $"unavailable: {ex.Message}";
        }
    }

    private static string GetSha256Hex(string path)
    {
        using var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        return Convert.ToHexString(SHA256.HashData(stream));
    }

    private static int ReadByteAtOffset(string path, int offset)
    {
        using var stream = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        stream.Seek(offset, SeekOrigin.Begin);
        return stream.ReadByte();
    }

    private static void WriteByteAtOffset(string path, int offset, byte value)
    {
        using var stream = File.Open(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
        stream.Seek(offset, SeekOrigin.Begin);
        stream.WriteByte(value);
        stream.Flush(flushToDisk: true);
    }

    private static string FormatByte(int? value)
    {
        return value.HasValue ? $"0x{value.Value:X2}" : "not read";
    }

    private void ResizeFindingsColumns()
    {
        if (_findings.Columns.Count != 5)
            return;

        var width = Math.Max(420, _findings.ClientSize.Width - 8);
        var severity = Math.Max(112, TextWidth("Severity", _findings.Font) + 24);
        var code = Math.Max(104, TextWidth("Code", _findings.Font) + 24);
        var stage = Math.Max(152, TextWidth("Stage", _findings.Font) + 24);
        var path = Math.Min(280, Math.Max(180, width / 4));
        var message = Math.Max(220, width - severity - code - stage - path);

        _findings.Columns[0].Width = severity;
        _findings.Columns[1].Width = code;
        _findings.Columns[2].Width = stage;
        _findings.Columns[3].Width = path;
        _findings.Columns[4].Width = message;
    }

    private static string Quote(string value)
    {
        return "\"" + value.Replace("\"", "\\\"") + "\"";
    }

    private static bool PathsEqual(string left, string right)
    {
        return string.Equals(Path.GetFullPath(left).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar), Path.GetFullPath(right).TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar), StringComparison.OrdinalIgnoreCase);
    }

    private static string GetRelativeDisplayPath(string root, string path)
    {
        try
        {
            return Path.GetRelativePath(root, path).Replace(Path.DirectorySeparatorChar, '/');
        }
        catch
        {
            return path;
        }
    }
}

internal static class JsonReportValue
{
    public static string? ReadNullableString(JsonObject obj, string name)
    {
        var value = obj[name];
        if (value is null)
            return null;

        return FormatValue(value, nullForEmpty: true);
    }

    public static string Format(object? value)
    {
        if (value is null)
            return "None";

        return FormatValue(value, nullForEmpty: false) ?? "None";
    }

    private static string? FormatValue(object? value, bool nullForEmpty)
    {
        if (value is null)
            return nullForEmpty ? null : "None";

        if (value is JsonValue jsonValue)
        {
            if (jsonValue.TryGetValue<string>(out var stringValue))
                return string.IsNullOrWhiteSpace(stringValue) && nullForEmpty ? null : EmptyAsNone(stringValue);

            if (jsonValue.TryGetValue<bool>(out var boolValue))
                return boolValue ? "True" : "False";

            if (jsonValue.TryGetValue<int>(out var intValue))
                return intValue.ToString(CultureInfo.InvariantCulture);

            if (jsonValue.TryGetValue<long>(out var longValue))
                return longValue.ToString(CultureInfo.InvariantCulture);

            if (jsonValue.TryGetValue<double>(out var doubleValue))
                return doubleValue.ToString(CultureInfo.InvariantCulture);

            if (jsonValue.TryGetValue<decimal>(out var decimalValue))
                return decimalValue.ToString(CultureInfo.InvariantCulture);

            return jsonValue.ToJsonString(new JsonSerializerOptions { WriteIndented = false });
        }

        if (value is JsonNode jsonNode)
            return jsonNode.ToJsonString(new JsonSerializerOptions { WriteIndented = false });

        var text = value.ToString();
        if (string.IsNullOrWhiteSpace(text))
            return nullForEmpty ? null : "None";
        return text;
    }

    private static string EmptyAsNone(string value)
    {
        return string.IsNullOrWhiteSpace(value) ? "None" : value;
    }
}

internal sealed record StartupRepairResult(IReadOnlyList<string> Actions, IReadOnlyList<Finding> Findings)
{
    public bool HasErrors => Findings.Any(finding => string.Equals(finding.Severity, "Error", StringComparison.OrdinalIgnoreCase));
    public bool HasWarnings => Findings.Any(finding => string.Equals(finding.Severity, "Warning", StringComparison.OrdinalIgnoreCase));
    public string Status => HasErrors ? "FAIL" : HasWarnings ? "WARN" : "PASS";
}

internal static class StartupSelfRepair
{
    private static readonly string[] RequiredAdjacentFiles =
    {
        "FoALoader.Tools.exe",
        "FoALoader.Tools.dll",
        "FoALoader.Tools.deps.json",
        "FoALoader.Tools.runtimeconfig.json"
    };

    private static readonly string[] RequiredMonoScripts =
    {
        "FoALoader.Vortex.cs",
        "Import-FoALoaderVortex.ps1",
        "Get-FoALoaderVortexState.ps1",
        "Invoke-FoAMonoLoaderDiagnostics.ps1",
        "Invoke-FoAMonoLoaderInstaller.ps1",
        "Manage-FoAMonoLoaderPluginQuarantine.ps1",
        "New-FoAMonoLoaderSupportBundle.ps1",
        "Resolve-FoAMonoLoaderDuplicatePlugins.ps1",
        "Test-FoALoaderSigningReadiness.ps1",
        "Test-FoAMonoLoaderDeployment.ps1",
        "Test-FoAMonoLoaderLogDiagnostics.ps1",
        "Test-FoAMonoLoaderPlugins.ps1",
        "Verify-FoAMonoLoaderPackage.ps1"
    };

    private static readonly string[] RequiredUniversalScripts =
    {
        "FoALoader.Vortex.cs",
        "Import-FoALoaderVortex.ps1",
        "Get-FoALoaderVortexState.ps1",
        "Invoke-FoALoaderMigration.ps1",
        "Invoke-FoALoaderRuntimeDetector.ps1",
        "Invoke-FoAUniversalLoaderInstaller.ps1",
        "Test-FoAUniversalLoaderPackageLayout.ps1",
        "Test-FoALoaderRuntimeDetectorFixtures.ps1"
    };

    public static StartupRepairResult Run(string root)
    {
        var actions = new List<string>();
        var findings = new List<Finding>();

        try
        {
            var fullRoot = Path.GetFullPath(root);
            var context = FoALoaderContextDetector.Detect(fullRoot);
            var guard = new FoALoader.Integration.DeploymentGuard(fullRoot);
            guard.AssertTree(Path.Combine(fullRoot, "FoALoader", "reports"));
            guard.AssertTree(Path.Combine(fullRoot, "FoALoader", "logs", "tools"));
            EnsureOwnedDirectories(fullRoot, actions, findings);
            VerifyPackageLayout(fullRoot, context, findings);
            if (context.RequiresConfirmedMigration)
                findings.Add(new Finding("Warning", "TOOLS-005", "runtime-context", fullRoot, context.Summary));
            QuarantineProblemReports(fullRoot, actions, findings);
        }
        catch (Exception ex)
        {
            CrashLogger.LogException("startup-self-repair", ex, root);
            findings.Add(new Finding("Error", "TOOLS-001", "startup-self-repair", root, ex.Message));
        }

        if (actions.Count > 0 || findings.Count > 0)
            CrashLogger.LogMessage("startup-self-repair", BuildLogSummary(actions, findings));

        return new StartupRepairResult(actions, findings);
    }

    private static void EnsureOwnedDirectories(string root, List<string> actions, List<Finding> findings)
    {
        foreach (var relativePath in new[] { "FoALoader", Path.Combine("FoALoader", "logs", "tools"), Path.Combine("FoALoader", "reports") })
        {
            var path = Path.Combine(root, relativePath);
            if (Directory.Exists(path))
                continue;

            try
            {
                Directory.CreateDirectory(path);
                if (Directory.Exists(path))
                {
                    actions.Add($"created {relativePath.Replace(Path.DirectorySeparatorChar, '/')}");
                    continue;
                }

                findings.Add(new Finding("Warning", "TOOLS-004", "startup-directories", relativePath.Replace(Path.DirectorySeparatorChar, '/'), "Directory creation returned without creating the expected FoALoader-owned directory."));
            }
            catch (Exception ex)
            {
                findings.Add(new Finding("Warning", "TOOLS-004", "startup-directories", relativePath.Replace(Path.DirectorySeparatorChar, '/'), $"Could not create FoALoader-owned directory; the tool will keep opening, but related logs or reports may not be written. {ex.Message}"));
            }
        }
    }

    private static void VerifyPackageLayout(string root, LoaderRuntimeContext context, List<Finding> findings)
    {
        foreach (var relativePath in RequiredAdjacentFiles)
        {
            var path = Path.Combine(root, relativePath);
            if (!File.Exists(path))
                findings.Add(new Finding("Error", "TOOLS-002", "startup-layout", relativePath, "Required desktop runtime file is missing beside FoALoader.Tools.exe."));
        }

        if (string.Equals(context.PackageKind, "UniversalPackage", StringComparison.OrdinalIgnoreCase))
        {
            if (!File.Exists(Path.Combine(root, "FoALoader.universal.manifest.json")))
                findings.Add(new Finding("Error", "TOOLS-002", "startup-layout", "FoALoader.universal.manifest.json", "Required universal package manifest is missing."));
            VerifyScripts(root, RequiredUniversalScripts, "Error", "Required universal helper script directory is missing.", "Required universal helper script is missing.", findings);
            return;
        }

        var hasMonoManifest = File.Exists(Path.Combine(root, "FoALoader.manifest.json"));
        if (hasMonoManifest)
        {
            VerifyScripts(root, RequiredMonoScripts, "Error", "Required Mono helper script directory is missing.", "Required Mono helper script is missing.", findings);
            return;
        }

        VerifyScripts(root, RequiredMonoScripts, "Warning", "No package helper script directory was found beside the executable; this looks like an active game root, not a package root.", "Package helper script is not present beside the executable; use a package root for deploy/repair actions.", findings);
    }

    private static void VerifyScripts(string root, IReadOnlyList<string> scripts, string severity, string missingDirectoryMessage, string missingScriptMessage, List<Finding> findings)
    {
        var scriptRoot = Path.Combine(root, "FoALoader", "scripts");
        if (!Directory.Exists(scriptRoot))
        {
            findings.Add(new Finding(severity, "TOOLS-002", "startup-layout", "FoALoader/scripts", missingDirectoryMessage));
            return;
        }

        foreach (var script in scripts)
        {
            var relativePath = Path.Combine("FoALoader", "scripts", script);
            if (!File.Exists(Path.Combine(root, relativePath)))
                findings.Add(new Finding(severity, "TOOLS-002", "startup-layout", relativePath.Replace(Path.DirectorySeparatorChar, '/'), missingScriptMessage));
        }
    }
    private static void QuarantineProblemReports(string root, List<string> actions, List<Finding> findings)
    {
        var reportRoot = Path.Combine(root, "FoALoader", "reports");
        if (!Directory.Exists(reportRoot))
            return;

        foreach (var path in Directory.EnumerateFiles(reportRoot, "*.json", SearchOption.AllDirectories).ToArray())
        {
            if (IsInsideQuarantine(reportRoot, path))
                continue;

            if (!ShouldQuarantineReport(path, reportRoot, out var reason))
                continue;

            TryQuarantineReport(reportRoot, path, reason, actions, findings);
        }
    }

    private static bool ShouldQuarantineReport(string path, string reportRoot, out string reason)
    {
        reason = string.Empty;
        JsonNode? node;
        try
        {
            node = JsonNode.Parse(File.ReadAllText(path));
        }
        catch (Exception ex)
        {
            reason = $"Malformed JSON: {ex.Message}";
            return true;
        }

        if (node is not JsonObject obj)
        {
            reason = "Report JSON root is not an object.";
            return true;
        }

        var relativePath = Path.GetRelativePath(reportRoot, path);
        if (relativePath.StartsWith("plugin-inventory", StringComparison.OrdinalIgnoreCase) &&
            !HasAnyProperty(obj, "status", "pluginState", "pluginCount", "plugins", "findings"))
        {
            reason = "Plugin inventory report is missing expected report fields.";
            return true;
        }

        if (relativePath.StartsWith("duplicate-resolver", StringComparison.OrdinalIgnoreCase) &&
            !HasAnyProperty(obj, "status", "duplicateResolverState", "duplicateGroups", "actions", "findings"))
        {
            reason = "Duplicate resolver report is missing expected report fields.";
            return true;
        }

        if (relativePath.StartsWith("quarantine-manager", StringComparison.OrdinalIgnoreCase) &&
            !HasAnyProperty(obj, "status", "quarantineManagerState", "quarantinedPlugins", "duplicateResolutionEvidence", "actions", "findings"))
        {
            reason = "Quarantine manager report is missing expected report fields.";
            return true;
        }

        if (relativePath.StartsWith("diagnostics", StringComparison.OrdinalIgnoreCase) &&
            !HasAnyProperty(obj, "status", "diagnosticsState", "healthState", "components", "findings"))
        {
            reason = "Diagnostics report is missing expected report fields.";
            return true;
        }

        if (relativePath.StartsWith("log-diagnostics", StringComparison.OrdinalIgnoreCase) &&
            !HasAnyProperty(obj, "status", "logDiagnosticsState", "logPresent", "checkpoints", "ruleMatches", "findings"))
        {
            reason = "Log diagnostics report is missing expected report fields.";
            return true;
        }

        return false;
    }

    private static void TryQuarantineReport(string reportRoot, string path, string reason, List<string> actions, List<Finding> findings)
    {
        var relativePath = Path.GetRelativePath(reportRoot, path);
        var stamp = DateTime.UtcNow.ToString("yyyyMMdd-HHmmssZ", CultureInfo.InvariantCulture);
        var destination = GetAvailablePath(Path.Combine(reportRoot, "quarantine", stamp, relativePath));

        try
        {
            var destinationDirectory = Path.GetDirectoryName(destination)!;
            Directory.CreateDirectory(destinationDirectory);
            if (!Directory.Exists(destinationDirectory))
                throw new DirectoryNotFoundException($"Directory creation returned without creating '{destinationDirectory}'.");

            File.Move(path, destination);
            var reasonPath = destination + ".quarantine-reason.txt";
            File.WriteAllText(reasonPath, reason + Environment.NewLine);
            actions.Add($"quarantined {relativePath.Replace(Path.DirectorySeparatorChar, '/')} -> {Path.GetRelativePath(reportRoot, destination).Replace(Path.DirectorySeparatorChar, '/')}");
            findings.Add(new Finding("Warning", "TOOLS-003", "report-quarantine", relativePath.Replace(Path.DirectorySeparatorChar, '/'), reason));
        }
        catch (Exception ex)
        {
            CrashLogger.LogException("report-quarantine", ex, path);
            findings.Add(new Finding("Warning", "TOOLS-003", "report-quarantine", relativePath.Replace(Path.DirectorySeparatorChar, '/'), $"Could not quarantine report; leaving it in place so the tool can keep opening. {ex.Message}"));
        }
    }

    private static string GetAvailablePath(string path)
    {
        if (!File.Exists(path))
            return path;

        var directory = Path.GetDirectoryName(path)!;
        var name = Path.GetFileNameWithoutExtension(path);
        var extension = Path.GetExtension(path);
        for (var index = 1; index < 1000; index++)
        {
            var candidate = Path.Combine(directory, $"{name}.{index}{extension}");
            if (!File.Exists(candidate))
                return candidate;
        }

        return Path.Combine(directory, $"{name}.{Guid.NewGuid():N}{extension}");
    }

    private static bool IsInsideQuarantine(string reportRoot, string path)
    {
        var relativePath = Path.GetRelativePath(reportRoot, path);
        return relativePath.StartsWith("quarantine" + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) ||
               relativePath.Equals("quarantine", StringComparison.OrdinalIgnoreCase);
    }

    private static bool HasAnyProperty(JsonObject obj, params string[] names)
    {
        return names.Any(name => obj.ContainsKey(name));
    }

    private static string BuildLogSummary(IReadOnlyList<string> actions, IReadOnlyList<Finding> findings)
    {
        var builder = new StringBuilder();
        if (actions.Count > 0)
        {
            builder.AppendLine("Actions:");
            foreach (var action in actions)
                builder.AppendLine($"- {action}");
        }

        if (findings.Count > 0)
        {
            builder.AppendLine("Findings:");
            foreach (var finding in findings)
                builder.AppendLine($"- [{finding.Severity}] {finding.Code} {finding.Stage} {finding.Path} - {finding.Message}");
        }

        return builder.ToString();
    }
}

internal sealed record LayoutMetrics(
    int HeaderHeight,
    int PathPanelHeight,
    int PathRowHeight,
    int ActionRowHeight,
    int StateRowHeight,
    int SummaryRowHeight,
    int DashboardRowHeight,
    int ReportLauncherHeight,
    int PathLabelWidth,
    int BrowseButtonWidth,
    int CommandRailWidth);

internal sealed record ReportSnapshot(string Title, string Text);

internal sealed record Finding(string Severity, string Code, string Stage, string Path, string Message);

internal sealed record PluginRisk(string Path, int Score, IReadOnlyList<string> Reasons);

internal sealed record SkipIntroPatchResult(string Status, string HealthState, string Summary, IReadOnlyList<Finding> Findings, string Output);

internal sealed record LoaderCheckResult(string Status, string HealthState, string Summary, IReadOnlyList<Finding> Findings, string Output);

internal sealed record LoaderRuntimeContext(
    string Runtime,
    string LoaderState,
    string? DeclaredBackend,
    string? DesiredBackendDefault,
    string DefaultAction,
    string? DoorstopTargetAssembly,
    bool BepInEx5Complete,
    bool BepInEx6Complete,
    string PackageKind,
    IReadOnlyList<Finding> Findings,
    FoALoader.Integration.DeploymentState? Vortex = null)
{
    public bool HasErrors => Findings.Any(finding => string.Equals(finding.Severity, "Error", StringComparison.OrdinalIgnoreCase));
    public bool HasWarnings => Findings.Any(finding => string.Equals(finding.Severity, "Warning", StringComparison.OrdinalIgnoreCase));
    public bool RequiresConfirmedMigration => DefaultAction.StartsWith("REQUIRE_CONFIRMED_", StringComparison.OrdinalIgnoreCase);

    public string DashboardStatus
    {
        get
        {
            if (HasErrors || string.Equals(LoaderState, "MIXED_BACKENDS", StringComparison.OrdinalIgnoreCase) || string.Equals(LoaderState, "PARTIAL_OR_CORRUPT", StringComparison.OrdinalIgnoreCase))
                return "FAIL";
            if (RequiresConfirmedMigration || HasWarnings || string.Equals(LoaderState, "NO_LOADER", StringComparison.OrdinalIgnoreCase) || string.Equals(LoaderState, "UNKNOWN_LOADER", StringComparison.OrdinalIgnoreCase))
                return "WARN";
            return "PASS";
        }
    }

    public string Summary => $"{Runtime} / {LoaderState}; declared {DeclaredBackend ?? "none"}; desired {DesiredBackendDefault ?? "unknown"}; action {DefaultAction}";
    public string DashboardDetail => LoaderState switch
    {
        "FOA_LOADER_IL2CPP" => "IL2CPP active; BepInEx 6 loader installed and healthy.",
        "FOA_LOADER_MONO" => "Mono active; BepInEx 5 loader installed and healthy.",
        "NO_LOADER" => $"{Runtime} game detected; no FoA Loader is installed.",
        "KNOWN_STOCK_BEPINEX5" => "Mono game detected with an unmanaged BepInEx 5 installation.",
        "KNOWN_STOCK_BEPINEX6" => "IL2CPP game detected with an unmanaged BepInEx 6 installation.",
        "MIXED_BACKENDS" => "Conflicting Mono and IL2CPP loader files detected.",
        "PARTIAL_OR_CORRUPT" => $"The {Runtime} loader installation is incomplete or damaged.",
        _ => $"{Runtime} runtime detected; loader state needs attention."
    };
}

internal static class FoALoaderContextDetector
{
    private static readonly string[] V5RequiredMarkers =
    {
        "BepInEx\\core\\BepInEx.dll",
        "BepInEx\\core\\BepInEx.Preloader.dll"
    };

    private static readonly string[] V6RequiredMarkers =
    {
        "BepInEx\\core\\BepInEx.Core.dll",
        "BepInEx\\core\\BepInEx.Preloader.Core.dll",
        "BepInEx\\core\\BepInEx.Unity.Common.dll",
        "BepInEx\\core\\BepInEx.Unity.IL2CPP.dll",
        "BepInEx\\core\\BepInEx.Unity.IL2CPP.dll.config",
        "BepInEx\\core\\Cpp2IL.Core.dll",
        "BepInEx\\core\\Il2CppInterop.Common.dll",
        "BepInEx\\core\\Il2CppInterop.Generator.dll",
        "BepInEx\\core\\Il2CppInterop.HarmonySupport.dll",
        "BepInEx\\core\\Il2CppInterop.Runtime.dll",
        "BepInEx\\core\\LibCpp2IL.dll",
        "BepInEx\\core\\dobby.dll",
        "dotnet\\.version",
        "dotnet\\coreclr.dll",
        "dotnet\\hostpolicy.dll"
    };

    public static LoaderRuntimeContext Detect(string root)
    {
        var findings = new List<Finding>();
        if (string.IsNullOrWhiteSpace(root) || !Directory.Exists(root))
        {
            findings.Add(new Finding("Error", "RT-000", "runtime-detection", root, "Game root does not exist."));
            return new LoaderRuntimeContext("Unknown", "UNKNOWN_LOADER", null, null, "REFUSE_MUTATION", null, false, false, "MissingRoot", findings);
        }

        var fullRoot = Path.GetFullPath(root);
        try
        {
            var dataDirectories = Directory.EnumerateDirectories(fullRoot, "*_Data", SearchOption.TopDirectoryOnly).ToArray();
            var hasMonoManagedEvidence = dataDirectories.Any(dataDirectory =>
                File.Exists(Path.Combine(dataDirectory, "Managed", "Assembly-CSharp.dll")) ||
                File.Exists(Path.Combine(dataDirectory, "Managed", "Assembly-CSharp-firstpass.dll")));
            var hasGlobalMetadata = dataDirectories.Any(dataDirectory =>
                File.Exists(Path.Combine(dataDirectory, "il2cpp_data", "Metadata", "global-metadata.dat")));
            var hasGameAssembly = File.Exists(Path.Combine(fullRoot, "GameAssembly.dll"));

            var runtime = "Unknown";
            if (hasGameAssembly && hasGlobalMetadata && !hasMonoManagedEvidence)
            {
                runtime = "IL2CPP";
            }
            else if (!hasGameAssembly && !hasGlobalMetadata && hasMonoManagedEvidence)
            {
                runtime = "Mono";
            }
            else if ((hasGameAssembly || hasGlobalMetadata) && hasMonoManagedEvidence)
            {
                runtime = "Ambiguous";
                findings.Add(new Finding("Error", "RT-003", "runtime-detection", fullRoot, "Mono managed assembly evidence and IL2CPP native/metadata evidence are both present."));
            }
            else if (hasGameAssembly && !hasGlobalMetadata)
            {
                findings.Add(new Finding("Warning", "RT-002", "runtime-detection", "GameAssembly.dll", "GameAssembly.dll is present without global-metadata.dat; IL2CPP runtime is not verified."));
            }
            else if (hasGlobalMetadata && !hasGameAssembly)
            {
                findings.Add(new Finding("Warning", "RT-002", "runtime-detection", "global-metadata.dat", "global-metadata.dat is present without GameAssembly.dll; IL2CPP runtime is not verified."));
            }
            else
            {
                findings.Add(new Finding("Warning", "RT-001", "runtime-detection", fullRoot, "No Mono managed assembly marker or IL2CPP GameAssembly/global-metadata pair was found."));
            }

            var doorstopTarget = GetDoorstopTargetAssembly(TryReadAllText(Path.Combine(fullRoot, "doorstop_config.ini")));
            var hasWinHttp = File.Exists(Path.Combine(fullRoot, "winhttp.dll"));
            var hasBepInExDirectory = Directory.Exists(Path.Combine(fullRoot, "BepInEx"));
            var hasBepInExCoreDirectory = Directory.Exists(Path.Combine(fullRoot, "BepInEx", "core"));
            var v5PresentMarkers = V5RequiredMarkers.Count(marker => File.Exists(Path.Combine(fullRoot, marker)));
            var v6PresentMarkers = V6RequiredMarkers.Count(marker => File.Exists(Path.Combine(fullRoot, marker)));
            var doorstopTargetsV5 = string.Equals(doorstopTarget, "BepInEx\\core\\BepInEx.Preloader.dll", StringComparison.OrdinalIgnoreCase);
            var doorstopTargetsV6 = string.Equals(doorstopTarget, "BepInEx\\core\\BepInEx.Unity.IL2CPP.dll", StringComparison.OrdinalIgnoreCase) ||
                string.Equals(doorstopTarget, "BepInEx\\core\\BepInEx.Preloader.Core.dll", StringComparison.OrdinalIgnoreCase);
            var v5Complete = v5PresentMarkers == V5RequiredMarkers.Length && hasWinHttp && doorstopTargetsV5;
            var v6Complete = v6PresentMarkers == V6RequiredMarkers.Length && hasWinHttp && doorstopTargetsV6;
            var hasV5Any = v5PresentMarkers > 0 || doorstopTargetsV5;
            var hasV6Any = v6PresentMarkers > 0 || doorstopTargetsV6;
            var vortex = FoALoader.Integration.VortexDeployment.Inspect(fullRoot);
            var pluginOnly = FoALoader.Integration.VortexDeployment.HasOnlyVortexPlugins(vortex);
            var hasAnyLoaderSignal = hasWinHttp || (hasBepInExDirectory && !pluginOnly) || hasBepInExCoreDirectory || !string.IsNullOrWhiteSpace(doorstopTarget) || hasV5Any || hasV6Any;

            var manifest = ReadRecord(fullRoot, "FoALoader.manifest.json", "foa-loader-manifest-v1", "OWN-001", findings);
            var installedState = ReadRecord(fullRoot, Path.Combine("FoALoader", "state", "FoALoader.installed-state.json"), "foa-loader-installed-state-v1", "OWN-002", findings);
            var hasFoALoaderRecord = manifest.Present || installedState.Present;
            var declaredBackend = installedState.Backend ?? manifest.Backend;

            var loaderState = "UNKNOWN_LOADER";
            if (hasV5Any && hasV6Any)
            {
                loaderState = "MIXED_BACKENDS";
                findings.Add(new Finding("Error", "LDR-004", "loader-detection", "BepInEx", "BepInEx 5/Mono and BepInEx 6/IL2CPP marker files are both present."));
            }
            else if (hasFoALoaderRecord)
            {
                if ((manifest.Present && !manifest.Valid) || (installedState.Present && !installedState.Valid))
                {
                    loaderState = "PARTIAL_OR_CORRUPT";
                }
                else if (string.Equals(declaredBackend, "Mono", StringComparison.OrdinalIgnoreCase))
                {
                    loaderState = v5Complete && !hasV6Any ? "FOA_LOADER_MONO" : "PARTIAL_OR_CORRUPT";
                    if (!v5Complete)
                        findings.Add(new Finding("Error", "LDR-002", "loader-detection", "FoALoader.manifest.json", "FoA Loader records declare Mono, but the required BepInEx 5 marker set is incomplete."));
                }
                else if (string.Equals(declaredBackend, "IL2CPP", StringComparison.OrdinalIgnoreCase))
                {
                    loaderState = v6Complete && !hasV5Any ? "FOA_LOADER_IL2CPP" : "PARTIAL_OR_CORRUPT";
                    if (!v6Complete)
                        findings.Add(new Finding("Error", "LDR-003", "loader-detection", "FoALoader.manifest.json", "FoA Loader records declare IL2CPP, but the required BepInEx 6 IL2CPP marker set is incomplete."));
                }
                else
                {
                    loaderState = "PARTIAL_OR_CORRUPT";
                    findings.Add(new Finding("Error", "LDR-001", "loader-detection", "FoALoader.manifest.json", "FoA Loader records are present, but no Mono or IL2CPP backend could be determined."));
                }
            }
            else if (!hasAnyLoaderSignal)
            {
                loaderState = runtime is "Mono" or "IL2CPP" ? "NO_LOADER" : "UNKNOWN_LOADER";
            }
            else if (v5Complete && !hasV6Any)
            {
                loaderState = "KNOWN_STOCK_BEPINEX5";
            }
            else if (v6Complete && !hasV5Any)
            {
                loaderState = "KNOWN_STOCK_BEPINEX6";
            }
            else if ((hasV5Any || hasV6Any) && !(v5Complete || v6Complete))
            {
                loaderState = "PARTIAL_OR_CORRUPT";
                findings.Add(new Finding("Error", "LDR-005", "loader-detection", "BepInEx", "Recognized BepInEx marker files are present, but no complete supported marker set was found."));
            }
            else
            {
                loaderState = "CUSTOM_BEPINEX";
                findings.Add(new Finding("Warning", "LDR-006", "loader-detection", "BepInEx", "A loader-like BepInEx layout exists without FoA Loader records or a recognized stock marker set."));
            }

            var desiredBackend = runtime switch
            {
                "Mono" => "Mono",
                "IL2CPP" => "IL2CPP",
                _ => null
            };
            var defaultAction = GetDefaultAction(loaderState, runtime);
            var packageKind = DeterminePackageKind(fullRoot, manifest.Present, installedState.Present, hasAnyLoaderSignal);
            return new LoaderRuntimeContext(runtime, loaderState, declaredBackend, desiredBackend, defaultAction, doorstopTarget, v5Complete, v6Complete, packageKind, findings,
                vortex);
        }
        catch (Exception ex)
        {
            findings.Add(new Finding("Error", "RT-999", "runtime-detection", fullRoot, ex.Message));
            return new LoaderRuntimeContext("Unknown", "UNKNOWN_LOADER", null, null, "REFUSE_MUTATION", null, false, false, "DetectionFailed", findings);
        }
    }

    private static string DeterminePackageKind(string root, bool manifestPresent, bool installedStatePresent, bool hasAnyLoaderSignal)
    {
        if (File.Exists(Path.Combine(root, "FoALoader.universal.manifest.json")) || Directory.Exists(Path.Combine(root, "FoALoader", "backends")))
            return "UniversalPackage";
        if (manifestPresent && Directory.Exists(Path.Combine(root, "FoALoader", "scripts")))
            return "MonoPackage";
        if (manifestPresent || installedStatePresent || hasAnyLoaderSignal)
            return "ActiveDeployment";
        return "UnpackagedOrUnknown";
    }

    private static LoaderRecordState ReadRecord(string root, string relativePath, string expectedSchema, string code, List<Finding> findings)
    {
        var path = Path.Combine(root, relativePath);
        if (!File.Exists(path))
            return new LoaderRecordState(false, false, null);

        try
        {
            var node = JsonNode.Parse(File.ReadAllText(path));
            if (node is not JsonObject obj)
            {
                findings.Add(new Finding("Error", code, "ownership-record", relativePath.Replace('\\', '/'), "Record JSON root is not an object."));
                return new LoaderRecordState(true, false, null);
            }

            var schema = ReadString(obj, "schemaVersion");
            var valid = string.Equals(schema, expectedSchema, StringComparison.OrdinalIgnoreCase);
            if (!valid)
                findings.Add(new Finding("Warning", code, "ownership-record", relativePath.Replace('\\', '/'), $"Record schema is '{schema}', expected '{expectedSchema}'."));

            var backend = NormalizeBackend(ReadString(obj, "backend")) ??
                NormalizeBackend(ReadString(obj, "loaderBackend")) ??
                NormalizeBackend(ReadString(obj, "targetRuntime"));
            return new LoaderRecordState(true, valid, backend);
        }
        catch (Exception ex)
        {
            findings.Add(new Finding("Error", code, "ownership-record", relativePath.Replace('\\', '/'), $"Record could not be parsed: {ex.Message}"));
            return new LoaderRecordState(true, false, null);
        }
    }

    private static string GetDefaultAction(string loaderState, string runtime)
    {
        return (loaderState, runtime) switch
        {
            ("NO_LOADER", "Mono") => "DEPLOY_MONO_CANDIDATE",
            ("NO_LOADER", "IL2CPP") => "DEPLOY_IL2CPP_CANDIDATE",
            ("FOA_LOADER_MONO", "Mono") => "VALIDATE_OR_REPAIR_MONO_ONLY",
            ("FOA_LOADER_IL2CPP", "IL2CPP") => "VALIDATE_OR_REPAIR_IL2CPP_ONLY",
            ("FOA_LOADER_MONO", "IL2CPP") => "REQUIRE_CONFIRMED_MONO_TO_IL2CPP_MIGRATION",
            ("FOA_LOADER_IL2CPP", "Mono") => "REQUIRE_CONFIRMED_IL2CPP_TO_MONO_MIGRATION",
            ("KNOWN_STOCK_BEPINEX5", "Mono") => "REQUIRE_CONFIRMED_STOCK_BEPINEX5_ADOPTION",
            ("KNOWN_STOCK_BEPINEX6", "IL2CPP") => "REQUIRE_CONFIRMED_STOCK_BEPINEX6_ADOPTION",
            ("PARTIAL_OR_CORRUPT", _) => "DIAGNOSE_AND_RECOVER_FROM_RECEIPT_OR_JOURNAL",
            ("MIXED_BACKENDS", _) => "REFUSE_ACTIVATION_REQUIRE_GUIDED_CLEANUP",
            ("CUSTOM_BEPINEX", _) => "REFUSE_BY_DEFAULT_EXPERT_WORKFLOW_ONLY",
            _ => "REFUSE_MUTATION"
        };
    }

    private static string? GetDoorstopTargetAssembly(string? text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return null;

        var match = System.Text.RegularExpressions.Regex.Match(text, @"(?im)^\s*target_assembly\s*=\s*(.+?)\s*$");
        return match.Success ? match.Groups[1].Value.Trim().Replace('/', '\\') : null;
    }

    private static string? TryReadAllText(string path)
    {
        try
        {
            return File.Exists(path) ? File.ReadAllText(path) : null;
        }
        catch
        {
            return null;
        }
    }

    private static string ReadString(JsonObject obj, string name)
    {
        return obj[name] is null ? string.Empty : obj[name]!.ToString();
    }

    private static string? NormalizeBackend(string? value)
    {
        if (string.IsNullOrWhiteSpace(value))
            return null;
        if (value.Contains("il2cpp", StringComparison.OrdinalIgnoreCase))
            return "IL2CPP";
        return System.Text.RegularExpressions.Regex.IsMatch(value, @"\bmono\b", System.Text.RegularExpressions.RegexOptions.IgnoreCase)
            ? "Mono"
            : null;
    }

    private sealed record LoaderRecordState(bool Present, bool Valid, string? Backend);
}
internal sealed record ToolRunView(int ExitCode, string Output, ToolJson? Parsed, JsonObject? Json);

internal sealed record GateEvidence(string EvidenceRoot, string ScreenshotRoot, string JsonSummary, DateTime LastWriteUtc);

internal sealed record ModuleEvidence(string? ModulePath, bool LocalProxyLoaded, bool AccessFailed);

internal sealed record LogEvidence(string Label, string? Path, DateTime LastWriteUtc, bool Current, bool Matched);

internal sealed record ToolJson(
    string? Status,
    string? HealthState,
    string? DiagnosticsState,
    string? PluginState,
    string? DuplicateResolverState,
    string? QuarantineManagerState,
    string? LogDiagnosticsState,
    string? BundleState,
    string? ReleaseState,
    string? Mode,
    string? BundlePath,
    string? SupportBundlePath,
    string? ReportPath,
    string? LatestReportPath,
    string? SummaryTextPath,
    string? LatestSummaryTextPath,
    string? JsonReportPath,
    string? CsvReportPath,
    string Summary,
    IReadOnlyList<Finding> Findings)
{
    public static ToolJson? TryParse(string text)
    {
        if (string.IsNullOrWhiteSpace(text))
            return null;

        JsonNode? root;
        try
        {
            root = JsonNode.Parse(text);
        }
        catch
        {
            return null;
        }

        if (root is not JsonObject obj)
            return null;

        var findings = new List<Finding>();
        if (obj["findings"] is JsonObject singleFinding)
        {
            findings.Add(ReadFinding(singleFinding));
        }
        else if (obj["findings"] is JsonArray array)
        {
            foreach (var item in array.OfType<JsonObject>())
                findings.Add(ReadFinding(item));
        }

        var status = ReadNullableString(obj, "status");
        var healthState = ReadNullableString(obj, "healthState");
        var diagnosticsState = ReadNullableString(obj, "diagnosticsState");
        var pluginState = ReadNullableString(obj, "pluginState");
        var duplicateResolverState = ReadNullableString(obj, "duplicateResolverState");
        var quarantineManagerState = ReadNullableString(obj, "quarantineManagerState");
        var logDiagnosticsState = ReadNullableString(obj, "logDiagnosticsState");
        var bundleState = ReadNullableString(obj, "bundleState");
        var releaseState = ReadNullableString(obj, "releaseState");
        var mode = ReadNullableString(obj, "mode");
        var bundlePath = ReadNullableString(obj, "bundlePath");
        var supportBundlePath = ReadNullableString(obj, "supportBundlePath");
        var reportPath = ReadNullableString(obj, "reportPath");
        var latestReportPath = ReadNullableString(obj, "latestReportPath");
        var summaryTextPath = ReadNullableString(obj, "summaryTextPath") ?? ReadNullableString(obj, "textReportPath");
        var latestSummaryTextPath = ReadNullableString(obj, "latestSummaryTextPath") ?? ReadNullableString(obj, "latestTextReportPath");
        var jsonReportPath = ReadNullableString(obj, "jsonReportPath") ?? ReadNullableString(obj, "pluginJsonReportPath") ?? ReadNullableString(obj, "logDiagnosticsJsonReportPath");
        var csvReportPath = ReadNullableString(obj, "csvReportPath") ?? ReadNullableString(obj, "pluginCsvReportPath");
        var actionCount = obj["actions"] is JsonArray actions ? actions.Count : 0;
        var summary = ReadNullableString(obj, "summary") ?? BuildSummary(status, healthState, diagnosticsState, pluginState, duplicateResolverState, quarantineManagerState, logDiagnosticsState, bundleState, releaseState, bundlePath ?? supportBundlePath, reportPath ?? latestReportPath, summaryTextPath ?? latestSummaryTextPath, jsonReportPath, csvReportPath, findings.Count, actionCount);

        return new ToolJson(status, healthState, diagnosticsState, pluginState, duplicateResolverState, quarantineManagerState, logDiagnosticsState, bundleState, releaseState, mode, bundlePath, supportBundlePath, reportPath, latestReportPath, summaryTextPath, latestSummaryTextPath, jsonReportPath, csvReportPath, summary, findings);
    }

    private static string BuildSummary(string? status, string? healthState, string? diagnosticsState, string? pluginState, string? duplicateResolverState, string? quarantineManagerState, string? logDiagnosticsState, string? bundleState, string? releaseState, string? bundlePath, string? reportPath, string? summaryTextPath, string? jsonReportPath, string? csvReportPath, int findingCount, int actionCount)
    {
        var builder = new StringBuilder();
        builder.Append(status ?? "UNKNOWN");
        if (!string.IsNullOrWhiteSpace(healthState))
            builder.Append(" / ").Append(healthState);
        if (!string.IsNullOrWhiteSpace(diagnosticsState))
            builder.Append(" / ").Append(diagnosticsState);
        if (!string.IsNullOrWhiteSpace(pluginState))
            builder.Append(" / ").Append(pluginState);
        if (!string.IsNullOrWhiteSpace(duplicateResolverState))
            builder.Append(" / ").Append(duplicateResolverState);
        if (!string.IsNullOrWhiteSpace(quarantineManagerState))
            builder.Append(" / ").Append(quarantineManagerState);
        if (!string.IsNullOrWhiteSpace(logDiagnosticsState))
            builder.Append(" / ").Append(logDiagnosticsState);
        if (!string.IsNullOrWhiteSpace(bundleState))
            builder.Append(" / ").Append(bundleState);
        if (!string.IsNullOrWhiteSpace(releaseState))
            builder.Append(" / ").Append(releaseState);
        builder.Append(" with ").Append(findingCount).Append(findingCount == 1 ? " finding" : " findings");
        if (actionCount > 0)
            builder.Append(" and ").Append(actionCount).Append(actionCount == 1 ? " action" : " actions");
        if (!string.IsNullOrWhiteSpace(reportPath))
            builder.Append(" Report: ").Append(reportPath);
        if (!string.IsNullOrWhiteSpace(summaryTextPath))
            builder.Append(" Summary: ").Append(summaryTextPath);
        if (!string.IsNullOrWhiteSpace(jsonReportPath))
            builder.Append(" JSON: ").Append(jsonReportPath);
        if (!string.IsNullOrWhiteSpace(csvReportPath))
            builder.Append(" CSV: ").Append(csvReportPath);
        if (!string.IsNullOrWhiteSpace(bundlePath))
            builder.Append(" Bundle: ").Append(bundlePath);
        builder.Append('.');
        return builder.ToString();
    }

    private static string ReadString(JsonObject obj, string name)
    {
        return ReadNullableString(obj, name) ?? string.Empty;
    }

    private static Finding ReadFinding(JsonObject item)
    {
        return new Finding(
            ReadString(item, "severity"),
            ReadString(item, "code"),
            ReadString(item, "stage"),
            ReadString(item, "path"),
            ReadString(item, "message"));
    }

    private static string? ReadNullableString(JsonObject obj, string name)
    {
        return JsonReportValue.ReadNullableString(obj, name);
    }
}

internal static class EmbeddedScriptIntegrity
{
    private const string ResourceName = "FoALoader.Tools.Security.TrustedScripts.json";
    private static readonly Lazy<IReadOnlyDictionary<string, string>> TrustedScripts = new(LoadTrustedScripts);

    public static void VerifyDirectory(string invokedScriptPath)
    {
        var fullScriptPath = Path.GetFullPath(invokedScriptPath);
        if (!File.Exists(fullScriptPath) || !string.Equals(Path.GetExtension(fullScriptPath), ".ps1", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"PowerShell helper is missing or is not a .ps1 file: {fullScriptPath}");

        var scriptDirectory = Path.GetDirectoryName(fullScriptPath)
            ?? throw new InvalidDataException($"PowerShell helper directory could not be resolved: {fullScriptPath}");
        var trusted = TrustedScripts.Value;

        var sharedSource = Path.Combine(scriptDirectory, "FoALoader.Vortex.cs");
        if (!File.Exists(sharedSource)) throw new InvalidDataException("Shared Vortex/link inspector is missing from the helper directory.");
        foreach (var scriptPath in Directory.EnumerateFiles(scriptDirectory, "*.ps1", SearchOption.TopDirectoryOnly).Append(sharedSource))
        {
            var fileName = Path.GetFileName(scriptPath);
            if (!trusted.TryGetValue(fileName, out var expectedSha256))
                throw new InvalidDataException($"Refusing to launch PowerShell because an unexpected helper script is present: {fileName}");

            using var stream = File.Open(scriptPath, FileMode.Open, FileAccess.Read, FileShare.Read);
            var actualSha256 = Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
            if (!string.Equals(actualSha256, expectedSha256, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Refusing to launch modified PowerShell helper: {fileName}. Expected SHA-256 {expectedSha256}, got {actualSha256}.");
        }

        if (!trusted.ContainsKey(Path.GetFileName(fullScriptPath)))
            throw new InvalidDataException($"Refusing to launch untrusted PowerShell helper: {Path.GetFileName(fullScriptPath)}");
    }

    private static IReadOnlyDictionary<string, string> LoadTrustedScripts()
    {
        using var stream = typeof(EmbeddedScriptIntegrity).Assembly.GetManifestResourceStream(ResourceName)
            ?? throw new InvalidDataException($"Embedded script trust manifest is missing: {ResourceName}");
        using var document = JsonDocument.Parse(stream);
        var root = document.RootElement;
        if (!root.TryGetProperty("schemaVersion", out var schemaVersion) ||
            !string.Equals(schemaVersion.GetString(), "foa-loader-trusted-scripts-v1", StringComparison.Ordinal))
        {
            throw new InvalidDataException("Embedded script trust manifest schema is invalid.");
        }

        var scripts = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var property in root.GetProperty("scripts").EnumerateObject())
        {
            var digest = property.Value.GetString();
            if (string.IsNullOrWhiteSpace(digest) || digest.Length != 64)
                throw new InvalidDataException($"Embedded script digest is invalid for {property.Name}.");
            scripts.Add(property.Name, digest.ToLowerInvariant());
        }

        return scripts;
    }
}

internal static class ToolProcess
{
    public static async Task<(int ExitCode, string Output, string Error)> RunAsync(string fileName, IEnumerable<string> arguments, string workingDirectory)
    {
        var argumentList = arguments.ToArray();
        var executable = fileName;
        var isWindowsPowerShell = string.Equals(fileName, "powershell.exe", StringComparison.OrdinalIgnoreCase);
        if (isWindowsPowerShell)
        {
            if (argumentList.Any(argument => string.Equals(argument, "-Command", StringComparison.OrdinalIgnoreCase) ||
                                             string.Equals(argument, "-EncodedCommand", StringComparison.OrdinalIgnoreCase)))
            {
                throw new InvalidOperationException("FoA Loader only permits file-based PowerShell helpers; command and encoded-command modes are refused.");
            }

            var fileIndex = Array.FindIndex(argumentList, argument => string.Equals(argument, "-File", StringComparison.OrdinalIgnoreCase));
            if (fileIndex < 0 || fileIndex + 1 >= argumentList.Length)
                throw new InvalidOperationException("FoA Loader PowerShell launches require an explicit -File helper path.");
            EmbeddedScriptIntegrity.VerifyDirectory(argumentList[fileIndex + 1]);

            var systemDirectory = Environment.GetFolderPath(Environment.SpecialFolder.System);
            var systemPowerShell = Path.Combine(systemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
            if (File.Exists(systemPowerShell))
                executable = systemPowerShell;
        }

        var startInfo = new ProcessStartInfo
        {
            FileName = executable,
            WorkingDirectory = workingDirectory,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true
        };

        if (isWindowsPowerShell)
        {
            var systemModules = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "WindowsPowerShell", "v1.0", "Modules");
            var existingModulePath = startInfo.Environment.TryGetValue("PSModulePath", out var modulePath) ? modulePath : null;
            if (Directory.Exists(systemModules) && (string.IsNullOrWhiteSpace(existingModulePath) || !existingModulePath.Split(Path.PathSeparator).Contains(systemModules, StringComparer.OrdinalIgnoreCase)))
                startInfo.Environment["PSModulePath"] = string.IsNullOrWhiteSpace(existingModulePath) ? systemModules : systemModules + Path.PathSeparator + existingModulePath;
        }

        if (isWindowsPowerShell && !argumentList.Contains("-NonInteractive", StringComparer.OrdinalIgnoreCase))
            startInfo.ArgumentList.Add("-NonInteractive");

        foreach (var argument in argumentList)
            startInfo.ArgumentList.Add(argument);

        using var process = new Process { StartInfo = startInfo };
        process.Start();
        var outputTask = process.StandardOutput.ReadToEndAsync();
        var errorTask = process.StandardError.ReadToEndAsync();
        await process.WaitForExitAsync().ConfigureAwait(false);
        return (process.ExitCode, await outputTask.ConfigureAwait(false), await errorTask.ConfigureAwait(false));
    }
}

internal sealed class QuarantineManagerForm : Form
{
    private readonly Image? _panel;
    private readonly Image? _button;
    private readonly Image? _buttonHover;
    private readonly Icon? _ownedIcon;
    private readonly Func<string, Task<JsonObject?>> _restoreSelected;
    private readonly FindingsListView _items = new();
    private readonly RichTextBox _details = new();
    private readonly Label _summary = new();
    private readonly FantasyButton _restoreButton;
    private JsonObject? _report;

    public QuarantineManagerForm(
        Image? panel,
        Image? button,
        Image? buttonHover,
        Icon? icon,
        JsonObject? report,
        Func<string, Task<JsonObject?>> restoreSelected)
    {
        _panel = panel;
        _button = button;
        _buttonHover = buttonHover;
        _restoreSelected = restoreSelected;
        _report = report;
        _ownedIcon = icon is null ? null : (Icon)icon.Clone();

        if (_ownedIcon is not null)
            Icon = _ownedIcon;

        Text = "FoA Loader Quarantine Manager";
        StartPosition = FormStartPosition.CenterParent;
        MinimumSize = new Size(980, 680);
        Size = GetInitialSize();
        BackColor = Theme.Window;
        ForeColor = Theme.Text;
        Font = new Font("Segoe UI", 9.5f, FontStyle.Regular);
        DoubleBuffered = true;

        _restoreButton = CreateButton("Restore Selected");
        _restoreButton.Enabled = false;
        _restoreButton.Click += async (_, _) => await RestoreSelectedAsync().ConfigureAwait(true);

        BuildLayout();
        PopulateFromReport();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
            _ownedIcon?.Dispose();

        base.Dispose(disposing);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        if (ClientSize.Width <= 0 || ClientSize.Height <= 0)
            return;

        using var brush = new LinearGradientBrush(ClientRectangle, Theme.Window, Theme.WindowBottom, 90f);
        e.Graphics.FillRectangle(brush, ClientRectangle);
    }

    private void BuildLayout()
    {
        var root = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 3,
            Padding = new Padding(16),
            BackColor = Color.Transparent
        };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 92));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 82));
        Controls.Add(root);

        var header = new FantasyPanel(_panel)
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(0, 0, 0, 12),
            Padding = new Padding(18, 12, 18, 12)
        };
        root.Controls.Add(header, 0, 0);

        var headerLayout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 2,
            BackColor = Color.Transparent
        };
        headerLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 58));
        headerLayout.RowStyles.Add(new RowStyle(SizeType.Percent, 42));
        header.Controls.Add(headerLayout);

        var title = new Label
        {
            Text = "Quarantine Manager",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Gold,
            Font = new Font("Segoe UI Semibold", 16f, FontStyle.Bold),
            TextAlign = ContentAlignment.BottomLeft
        };
        headerLayout.Controls.Add(title, 0, 0);

        _summary.Dock = DockStyle.Fill;
        _summary.ForeColor = Theme.MutedText;
        _summary.Font = new Font("Segoe UI", 9.2f, FontStyle.Regular);
        _summary.TextAlign = ContentAlignment.TopLeft;
        _summary.AutoEllipsis = true;
        headerLayout.Controls.Add(_summary, 0, 1);

        var body = new FantasyPanel(_panel)
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(12),
            Margin = Padding.Empty
        };
        root.Controls.Add(body, 0, 1);

        var split = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 2,
            BackColor = Color.Transparent
        };
        split.RowStyles.Add(new RowStyle(SizeType.Percent, 58));
        split.RowStyles.Add(new RowStyle(SizeType.Percent, 42));
        body.Controls.Add(split);

        _items.Dock = DockStyle.Fill;
        _items.Font = new Font("Segoe UI", 9.0f, FontStyle.Regular);
        _items.Columns.Add("Quarantined DLL", 420);
        _items.Columns.Add("Restore Target", 340);
        _items.Columns.Add("Status", 180);
        _items.Columns.Add("SHA256", 360);
        _items.SelectedIndexChanged += (_, _) => UpdateSelectionDetails();
        _items.Resize += (_, _) => ResizeColumns();
        split.Controls.Add(_items, 0, 0);

        _details.Dock = DockStyle.Fill;
        _details.Multiline = true;
        _details.ReadOnly = true;
        _details.WordWrap = false;
        _details.DetectUrls = false;
        _details.ScrollBars = RichTextBoxScrollBars.Both;
        _details.BorderStyle = BorderStyle.None;
        _details.BackColor = Theme.PanelInner;
        _details.ForeColor = Theme.Text;
        _details.Font = new Font("Consolas", 9.5f, FontStyle.Regular);
        _details.Margin = new Padding(0, 12, 0, 0);
        split.Controls.Add(_details, 0, 1);

        var footer = new FantasyPanel(_panel)
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(0, 12, 0, 0),
            Padding = new Padding(18, 14, 18, 14)
        };
        root.Controls.Add(footer, 0, 2);

        var footerLayout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 3,
            RowCount = 1,
            BackColor = Color.Transparent
        };
        footerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        footerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 230));
        footerLayout.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 180));
        footer.Controls.Add(footerLayout);

        var hint = new Label
        {
            Text = "Restore only moves a selected quarantined DLL back to its original BepInEx\\plugins path and refuses overwrites.",
            Dock = DockStyle.Fill,
            ForeColor = Theme.MutedText,
            Font = new Font("Segoe UI", 9.0f, FontStyle.Regular),
            TextAlign = ContentAlignment.MiddleLeft,
            AutoEllipsis = true
        };
        footerLayout.Controls.Add(hint, 0, 0);

        _restoreButton.Margin = new Padding(0, 4, 12, 4);
        footerLayout.Controls.Add(_restoreButton, 1, 0);

        var closeButton = CreateButton("Close");
        closeButton.Margin = new Padding(0, 4, 0, 4);
        closeButton.Click += (_, _) => Close();
        footerLayout.Controls.Add(closeButton, 2, 0);
    }

    private void PopulateFromReport()
    {
        _items.Items.Clear();
        var status = ReadString(_report, "status");
        var state = ReadString(_report, "quarantineManagerState");
        var count = ReadString(_report, "quarantineCount");
        _summary.Text = string.IsNullOrWhiteSpace(status)
            ? "No quarantine manager report is loaded."
            : $"{status} / {state}; {count} quarantined DLL(s).";

        if (_report?["quarantinedPlugins"] is JsonArray plugins)
        {
            foreach (var plugin in plugins.OfType<JsonObject>())
            {
                var path = ReadString(plugin, "relativeQuarantinePath");
                var target = ReadString(plugin, "restoreRelativePath");
                var canRestore = ReadBool(plugin, "canRestore");
                var blocked = ReadString(plugin, "restoreBlockedReason");
                var statusText = canRestore ? "Ready" : $"Blocked: {blocked}";
                var item = new ListViewItem(path);
                item.SubItems.Add(target);
                item.SubItems.Add(statusText);
                item.SubItems.Add(ReadString(plugin, "sha256"));
                item.Tag = path;
                item.ForeColor = canRestore ? Theme.Text : Theme.Warn;
                _items.Items.Add(item);
            }
        }

        ResizeColumns();
        UpdateSelectionDetails();
        if (_items.Items.Count > 0)
            _items.Items[0].Selected = true;
    }

    private void UpdateSelectionDetails()
    {
        if (_items.SelectedItems.Count == 0)
        {
            _restoreButton.Enabled = false;
            _details.Text = "Select a quarantined DLL to inspect restore safety evidence.";
            return;
        }

        var selectedPath = _items.SelectedItems[0].Tag as string ?? string.Empty;
        var plugin = FindPlugin(selectedPath);
        var canRestore = plugin is not null && ReadBool(plugin, "canRestore");
        _restoreButton.Enabled = canRestore;
        _details.Text = BuildPluginDetails(plugin);
    }

    private async Task RestoreSelectedAsync()
    {
        if (_items.SelectedItems.Count == 0)
            return;

        var selectedPath = _items.SelectedItems[0].Tag as string;
        if (string.IsNullOrWhiteSpace(selectedPath))
            return;

        var confirmation = MessageBox.Show(
            this,
            $"Restore this quarantined DLL back under BepInEx\\plugins?{Environment.NewLine}{Environment.NewLine}{selectedPath}",
            "Restore Quarantined Plugin",
            MessageBoxButtons.YesNo,
            MessageBoxIcon.Warning,
            MessageBoxDefaultButton.Button2);

        if (confirmation != DialogResult.Yes)
            return;

        _restoreButton.Enabled = false;
        _summary.Text = "Restoring selected quarantined DLL...";
        try
        {
            var updatedReport = await _restoreSelected(selectedPath).ConfigureAwait(true);
            if (updatedReport is not null)
                _report = updatedReport;

            PopulateFromReport();
            MessageBox.Show(
                this,
                $"Restore finished: {ReadString(_report, "status")} / {ReadString(_report, "quarantineManagerState")}",
                "Restore Quarantined Plugin",
                MessageBoxButtons.OK,
                string.Equals(ReadString(_report, "status"), "FAIL", StringComparison.OrdinalIgnoreCase) ? MessageBoxIcon.Warning : MessageBoxIcon.Information);
        }
        catch (Exception ex)
        {
            _summary.Text = "Restore failed.";
            _details.Text = ex.ToString();
            MessageBox.Show(this, ex.Message, "Restore Quarantined Plugin", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    private JsonObject? FindPlugin(string selectedPath)
    {
        if (_report?["quarantinedPlugins"] is not JsonArray plugins)
            return null;

        return plugins.OfType<JsonObject>().FirstOrDefault(plugin =>
            string.Equals(ReadString(plugin, "relativeQuarantinePath"), selectedPath, StringComparison.OrdinalIgnoreCase));
    }

    private static string BuildPluginDetails(JsonObject? plugin)
    {
        if (plugin is null)
            return "No selected quarantine entry was found in the current report.";

        var builder = new StringBuilder();
        builder.AppendLine("Quarantined plugin restore evidence");
        builder.AppendLine();
        builder.AppendLine($"Quarantine path: {ReadString(plugin, "relativeQuarantinePath")}");
        builder.AppendLine($"Restore target: {ReadString(plugin, "restoreRelativePath")}");
        builder.AppendLine($"Can restore: {ReadString(plugin, "canRestore")}");
        builder.AppendLine($"Blocked reason: {ReadString(plugin, "restoreBlockedReason")}");
        builder.AppendLine($"Size bytes: {ReadString(plugin, "sizeBytes")}");
        builder.AppendLine($"SHA256: {ReadString(plugin, "sha256")}");
        builder.AppendLine($"Last write UTC: {ReadString(plugin, "quarantinedLastWriteUtc")}");
        return builder.ToString();
    }

    private void ResizeColumns()
    {
        if (_items.Columns.Count != 4)
            return;

        var width = Math.Max(860, _items.ClientSize.Width - 12);
        _items.Columns[0].Width = Math.Max(320, width / 3);
        _items.Columns[1].Width = Math.Max(260, width / 4);
        _items.Columns[2].Width = Math.Max(180, width / 6);
        _items.Columns[3].Width = Math.Max(260, width - _items.Columns[0].Width - _items.Columns[1].Width - _items.Columns[2].Width);
    }

    private FantasyButton CreateButton(string text)
    {
        return new FantasyButton(_button, _buttonHover)
        {
            Text = text,
            Dock = DockStyle.Fill,
            Font = new Font("Segoe UI Semibold", 9.2f, FontStyle.Bold),
            MinimumSize = new Size(150, 40)
        };
    }

    private static string ReadString(JsonObject? obj, string name)
    {
        return obj is null ? string.Empty : JsonReportValue.ReadNullableString(obj, name) ?? string.Empty;
    }

    private static bool ReadBool(JsonObject obj, string name)
    {
        if (obj[name] is JsonValue value)
        {
            if (value.TryGetValue<bool>(out var boolValue))
                return boolValue;
            if (value.TryGetValue<string>(out var stringValue) && bool.TryParse(stringValue, out var parsed))
                return parsed;
        }

        return false;
    }

    private static Size GetInitialSize()
    {
        var area = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1280, 840);
        var width = Math.Min(area.Width - 96, Math.Max(1160, (int)Math.Round(area.Width * 0.72)));
        var height = Math.Min(area.Height - 96, Math.Max(760, (int)Math.Round(area.Height * 0.76)));
        return new Size(Math.Max(980, width), Math.Max(680, height));
    }
}

internal sealed class ReportViewerForm : Form
{
    private readonly Image? _panel;
    private readonly Image? _button;
    private readonly Image? _buttonHover;
    private readonly Icon? _ownedIcon;
    private readonly Func<IReadOnlyList<ReportSnapshot>> _refreshReports;
    private readonly Func<Task> _copyBundlePath;
    private readonly ReportTabControl _tabs = new();
    private readonly Dictionary<string, RichTextBox> _reportBoxes = new(StringComparer.OrdinalIgnoreCase);

    public ReportViewerForm(
        Image? panel,
        Image? button,
        Image? buttonHover,
        Icon? icon,
        IReadOnlyList<ReportSnapshot> reports,
        Func<IReadOnlyList<ReportSnapshot>> refreshReports,
        Func<Task> copyBundlePath)
    {
        _panel = panel;
        _button = button;
        _buttonHover = buttonHover;
        _refreshReports = refreshReports;
        _copyBundlePath = copyBundlePath;
        _ownedIcon = icon is null ? null : (Icon)icon.Clone();

        if (_ownedIcon is not null)
            Icon = _ownedIcon;

        Text = "FoA Loader Reports";
        StartPosition = FormStartPosition.CenterParent;
        MinimumSize = new Size(1120, 720);
        Size = GetInitialSize();
        BackColor = Theme.Window;
        ForeColor = Theme.Text;
        Font = new Font("Segoe UI", 9.5f, FontStyle.Regular);
        DoubleBuffered = true;

        BuildLayout();
        UpdateReports(reports);
    }

    public void UpdateReports(IReadOnlyList<ReportSnapshot> reports)
    {
        SuspendLayout();
        try
        {
            foreach (var report in reports)
            {
                if (!_reportBoxes.TryGetValue(report.Title, out var box))
                {
                    box = CreateReportBox();
                    _reportBoxes[report.Title] = box;
                    _tabs.AddPage(report.Title, box);
                }

                box.Text = report.Text;
            }
        }
        finally
        {
            ResumeLayout(true);
        }
    }

    public void SelectPage(string title)
    {
        _tabs.SelectPageByTitle(title);
    }

    public string? SelectedTitle => _tabs.SelectedTitle;

    public string? GetReportText(string title)
    {
        return _reportBoxes.TryGetValue(title, out var box) ? box.Text : null;
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
            _ownedIcon?.Dispose();

        base.Dispose(disposing);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        if (ClientSize.Width <= 0 || ClientSize.Height <= 0)
            return;

        using var brush = new LinearGradientBrush(ClientRectangle, Theme.Window, Theme.WindowBottom, 90f);
        e.Graphics.FillRectangle(brush, ClientRectangle);
    }

    private void BuildLayout()
    {
        var root = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 2,
            Padding = new Padding(16),
            BackColor = Color.Transparent
        };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 82));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        Controls.Add(root);

        var toolbarPanel = new FantasyPanel(_panel)
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(0, 0, 0, 12),
            Padding = new Padding(18, 12, 18, 12)
        };
        root.Controls.Add(toolbarPanel, 0, 0);

        var toolbar = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 3,
            RowCount = 1,
            BackColor = Color.Transparent
        };
        toolbar.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        toolbar.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 210));
        toolbar.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 230));
        toolbarPanel.Controls.Add(toolbar);

        var title = new Label
        {
            Text = "Reports",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Gold,
            Font = new Font("Segoe UI Semibold", 16f, FontStyle.Bold),
            TextAlign = ContentAlignment.MiddleLeft
        };
        toolbar.Controls.Add(title, 0, 0);

        var refreshButton = CreateButton("Refresh Reports");
        refreshButton.Margin = new Padding(0, 4, 12, 4);
        refreshButton.Click += (_, _) => UpdateReports(_refreshReports());
        toolbar.Controls.Add(refreshButton, 1, 0);

        var copyButton = CreateButton("Copy Bundle Path");
        copyButton.Margin = new Padding(0, 4, 0, 4);
        copyButton.Click += async (_, _) => await _copyBundlePath().ConfigureAwait(true);
        toolbar.Controls.Add(copyButton, 2, 0);

        var body = new FantasyPanel(_panel)
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(12),
            Margin = Padding.Empty
        };
        root.Controls.Add(body, 0, 1);

        _tabs.Dock = DockStyle.Fill;
        body.Controls.Add(_tabs);
    }

    private FantasyButton CreateButton(string text)
    {
        return new FantasyButton(_button, _buttonHover)
        {
            Text = text,
            Dock = DockStyle.Fill,
            Font = new Font("Segoe UI Semibold", 9.2f, FontStyle.Bold),
            MinimumSize = new Size(160, 40)
        };
    }

    private static RichTextBox CreateReportBox()
    {
        return new RichTextBox
        {
            Dock = DockStyle.Fill,
            Multiline = true,
            ReadOnly = true,
            WordWrap = false,
            DetectUrls = false,
            ScrollBars = RichTextBoxScrollBars.Both,
            BorderStyle = BorderStyle.None,
            BackColor = Theme.PanelInner,
            ForeColor = Theme.Text,
            Font = new Font("Consolas", 10.25f, FontStyle.Regular)
        };
    }

    private static Size GetInitialSize()
    {
        var area = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1440, 900);
        var width = Math.Min(area.Width - 80, Math.Max(1280, (int)Math.Round(area.Width * 0.82)));
        var height = Math.Min(area.Height - 80, Math.Max(840, (int)Math.Round(area.Height * 0.84)));
        return new Size(Math.Max(1120, width), Math.Max(720, height));
    }
}

internal sealed class HealthDashboardCard : Panel
{
    private readonly Label _status = new();
    private readonly Label _detail = new();
    private string _state = "WARN";

    public HealthDashboardCard(string title, FantasyButton actionButton, Action clickThrough)
    {
        DoubleBuffered = true;
        BackColor = Color.Transparent;
        Padding = new Padding(8, 8, 8, 8);
        Cursor = Cursors.Hand;

        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 3,
            BackColor = Color.Transparent,
            Margin = Padding.Empty,
            Padding = Padding.Empty
        };
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 36));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 44));
        Controls.Add(layout);

        var header = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            RowCount = 1,
            BackColor = Color.Transparent,
            Margin = Padding.Empty,
            Padding = Padding.Empty
        };
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 118));
        layout.Controls.Add(header, 0, 0);

        var titleLabel = new Label
        {
            Text = title,
            Dock = DockStyle.Fill,
            ForeColor = Theme.Text,
            Font = new Font("Segoe UI Semibold", 8.4f, FontStyle.Bold),
            TextAlign = ContentAlignment.MiddleLeft,
            AutoEllipsis = true
        };
        header.Controls.Add(titleLabel, 0, 0);

        _status.Dock = DockStyle.Fill;
        _status.ForeColor = Theme.Warn;
        _status.Font = new Font("Segoe UI Semibold", 7.0f, FontStyle.Bold);
        _status.TextAlign = ContentAlignment.MiddleRight;
        _status.AutoEllipsis = false;
        header.Controls.Add(_status, 1, 0);

        _detail.Dock = DockStyle.Fill;
        _detail.ForeColor = Theme.MutedText;
        _detail.Font = new Font("Segoe UI", 8.0f, FontStyle.Regular);
        _detail.TextAlign = ContentAlignment.TopLeft;
        _detail.AutoEllipsis = true;
        layout.Controls.Add(_detail, 0, 1);

        actionButton.Dock = DockStyle.Fill;
        layout.Controls.Add(actionButton, 0, 2);

        Click += (_, _) => clickThrough();
        titleLabel.Click += (_, _) => clickThrough();
        _status.Click += (_, _) => clickThrough();
        _detail.Click += (_, _) => clickThrough();
    }

    public void SetState(string state, string detail)
    {
        _state = string.IsNullOrWhiteSpace(state) ? "WARN" : state.ToUpperInvariant();
        _status.Text = _state;
        _status.ForeColor = StateColor(_state);
        _detail.Text = detail;
        Invalidate();
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        var bounds = ClientRectangle;
        if (bounds.Width <= 0 || bounds.Height <= 0)
            return;

        using var background = new LinearGradientBrush(bounds, Theme.Header, Theme.PanelInner, 90f);
        e.Graphics.FillRectangle(background, bounds);

        using var border = new Pen(StateColor(_state), 1f);
        e.Graphics.DrawRectangle(border, 0, 0, Width - 1, Height - 1);
    }

    private static Color StateColor(string state)
    {
        return state switch
        {
            "PASS" => Theme.Pass,
            "FAIL" => Theme.Fail,
            _ => Theme.Warn
        };
    }
}

internal sealed class FantasyPanel : Panel
{
    private readonly Image? _background;

    public FantasyPanel(Image? background)
    {
        _background = background;
        DoubleBuffered = true;
        BackColor = Color.Transparent;
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        var bounds = ClientRectangle;
        if (bounds.Width <= 0 || bounds.Height <= 0)
            return;

        using var path = RoundedRect(bounds, 8);
        using var brush = new LinearGradientBrush(bounds, Theme.Panel, Theme.PanelBottom, 90f);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        e.Graphics.FillPath(brush, path);

        if (_background is not null)
        {
            using var attributes = ImageTools.Fade(0.14f);
            e.Graphics.SetClip(path);
            ImageTools.DrawImageCover(e.Graphics, _background, bounds, attributes);
            e.Graphics.ResetClip();
        }

        using var pen = new Pen(Theme.Border, 1f);
        e.Graphics.DrawPath(pen, path);
    }

    private static GraphicsPath RoundedRect(Rectangle bounds, int radius)
    {
        var path = new GraphicsPath();
        if (bounds.Width < 4 || bounds.Height < 4)
        {
            path.AddRectangle(bounds);
            return path;
        }

        radius = Math.Min(radius, (Math.Min(bounds.Width, bounds.Height) - 1) / 2);
        var d = radius * 2;
        if (radius <= 0 || d < 2)
        {
            path.AddRectangle(bounds);
            return path;
        }

        var rect = new Rectangle(bounds.X, bounds.Y, d, d);
        path.AddArc(rect, 180, 90);
        rect.X = bounds.Right - d;
        path.AddArc(rect, 270, 90);
        rect.Y = bounds.Bottom - d;
        path.AddArc(rect, 0, 90);
        rect.X = bounds.X;
        path.AddArc(rect, 90, 90);
        path.CloseFigure();
        return path;
    }
}

internal sealed class FantasyButton : Button
{
    private readonly Image? _normal;
    private readonly Image? _hover;
    private bool _isHovering;

    public FantasyButton(Image? normal, Image? hover)
    {
        _normal = normal;
        _hover = hover;
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        ForeColor = Theme.Text;
        BackColor = Color.Transparent;
        Font = new Font("Segoe UI Semibold", 9.6f, FontStyle.Bold);
        Cursor = Cursors.Hand;
        DoubleBuffered = true;
    }

    protected override void OnMouseEnter(EventArgs e)
    {
        _isHovering = true;
        Invalidate();
        base.OnMouseEnter(e);
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        _isHovering = false;
        Invalidate();
        base.OnMouseLeave(e);
    }

    protected override void OnPaint(PaintEventArgs pevent)
    {
        if (ClientSize.Width <= 0 || ClientSize.Height <= 0)
            return;

        var image = _isHovering && Enabled ? _hover ?? _normal : _normal;
        if (image is not null)
        {
            using var attributes = Enabled ? null : ImageTools.Fade(0.45f);
            pevent.Graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
            if (attributes is null)
                pevent.Graphics.DrawImage(image, ClientRectangle);
            else
                pevent.Graphics.DrawImage(image, ClientRectangle, 0, 0, image.Width, image.Height, GraphicsUnit.Pixel, attributes);
        }
        else
        {
            using var brush = new LinearGradientBrush(ClientRectangle, Theme.Button, Theme.ButtonBottom, 90f);
            pevent.Graphics.FillRectangle(brush, ClientRectangle);
            using var pen = new Pen(_isHovering && Enabled ? Theme.Gold : Theme.Border);
            pevent.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
        }

        var textBounds = Rectangle.Inflate(ClientRectangle, -10, 0);
        using var fittedFont = CreateFittingFont(Text, Font, textBounds.Size);
        TextRenderer.DrawText(
            pevent.Graphics,
            Text,
            fittedFont,
            textBounds,
            Enabled ? ForeColor : Theme.MutedText,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
    }

    private static Font CreateFittingFont(string text, Font baseFont, Size bounds)
    {
        for (var size = baseFont.SizeInPoints; size >= 7f; size -= 0.5f)
        {
            var candidate = new Font(baseFont.FontFamily, size, baseFont.Style, GraphicsUnit.Point);
            var measured = TextRenderer.MeasureText(text, candidate, bounds, TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix);
            if (measured.Width <= bounds.Width && measured.Height <= bounds.Height)
                return candidate;

            candidate.Dispose();
        }

        return new Font(baseFont.FontFamily, 7f, baseFont.Style, GraphicsUnit.Point);
    }
}

internal sealed class FindingsListView : ListView
{
    public FindingsListView()
    {
        View = View.Details;
        FullRowSelect = true;
        GridLines = false;
        BorderStyle = BorderStyle.None;
        BackColor = Theme.PanelInner;
        ForeColor = Theme.Text;
        HeaderStyle = ColumnHeaderStyle.Nonclickable;
        OwnerDraw = true;
        UseCompatibleStateImageBehavior = false;
        DoubleBuffered = true;
    }

    protected override void OnDrawColumnHeader(DrawListViewColumnHeaderEventArgs e)
    {
        using var brush = new SolidBrush(Theme.Header);
        e.Graphics.FillRectangle(brush, e.Bounds);
        using var pen = new Pen(Theme.HeaderBorder);
        e.Graphics.DrawLine(pen, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);

        var textBounds = Rectangle.Inflate(e.Bounds, -8, 0);
        TextRenderer.DrawText(
            e.Graphics,
            e.Header?.Text ?? string.Empty,
            Font,
            textBounds,
            Theme.MutedText,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }

    protected override void OnDrawItem(DrawListViewItemEventArgs e)
    {
        if (View != View.Details)
            e.DrawDefault = true;
    }

    protected override void OnDrawSubItem(DrawListViewSubItemEventArgs e)
    {
        if (e.Item is null || e.SubItem is null)
            return;

        var selected = e.Item.Selected;
        using var backBrush = new SolidBrush(selected ? Theme.Selection : Theme.PanelInner);
        e.Graphics.FillRectangle(backBrush, e.Bounds);

        var textBounds = Rectangle.Inflate(e.Bounds, -8, 0);
        TextRenderer.DrawText(
            e.Graphics,
            e.SubItem.Text,
            Font,
            textBounds,
            selected ? Theme.Text : e.Item.ForeColor,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }
}

internal sealed class ReportTabControl : UserControl
{
    private const int MinimumTabWidth = 240;
    private const int TabHeight = 44;
    private const int TabGap = 4;
    private const int TabTextHorizontalPadding = 64;

    private readonly FlowLayoutPanel _tabStrip = new();
    private readonly Panel _pageHost = new();
    private readonly List<ReportPageEntry> _pages = new();

    public string? SelectedTitle { get; private set; }

    public ReportTabControl()
    {
        Dock = DockStyle.Fill;
        Font = new Font("Segoe UI Semibold", 9f, FontStyle.Bold);
        BackColor = Theme.PanelInner;
        DoubleBuffered = true;

        var layout = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 2,
            BackColor = Color.Transparent,
            Margin = Padding.Empty,
            Padding = Padding.Empty
        };
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, TabHeight + SystemInformation.HorizontalScrollBarHeight + 8));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));

        _tabStrip.Dock = DockStyle.Fill;
        _tabStrip.FlowDirection = FlowDirection.LeftToRight;
        _tabStrip.WrapContents = false;
        _tabStrip.AutoScroll = true;
        _tabStrip.BackColor = Color.Transparent;
        _tabStrip.Margin = Padding.Empty;
        _tabStrip.Padding = new Padding(0, 0, 0, 2);

        _pageHost.Dock = DockStyle.Fill;
        _pageHost.BackColor = Theme.PanelInner;
        _pageHost.Margin = Padding.Empty;
        _pageHost.Padding = new Padding(8);

        layout.Controls.Add(_tabStrip, 0, 0);
        layout.Controls.Add(_pageHost, 0, 1);
        Controls.Add(layout);
    }

    public void AddPage(string title, Control content)
    {
        content.Dock = DockStyle.Fill;

        var index = _pages.Count;
        var tab = new ReportTabButton(title)
        {
            Size = new Size(MeasureTabWidth(title, Font), TabHeight),
            Margin = new Padding(0, 0, TabGap, 0),
            Font = Font
        };
        tab.Click += (_, _) => SelectPage(index);

        _pages.Add(new ReportPageEntry(title, content, tab));
        _tabStrip.Controls.Add(tab);

        if (_pages.Count == 1)
            SelectPage(0);
    }

    public void SelectPageByTitle(string title)
    {
        var index = _pages.FindIndex(page => string.Equals(page.Title, title, StringComparison.OrdinalIgnoreCase));
        if (index >= 0)
            SelectPage(index);
    }

    private static int MeasureTabWidth(string title, Font font)
    {
        var textSize = TextRenderer.MeasureText(title, font, Size.Empty, TextFormatFlags.NoPrefix);
        return Math.Max(MinimumTabWidth, textSize.Width + TabTextHorizontalPadding);
    }

    private void SelectPage(int index)
    {
        if (index < 0 || index >= _pages.Count)
            return;

        _pageHost.Controls.Clear();
        _pageHost.Controls.Add(_pages[index].Content);
        SelectedTitle = _pages[index].Title;

        for (var i = 0; i < _pages.Count; i++)
            _pages[i].Tab.IsSelected = i == index;
    }
}

internal sealed class ReportPageEntry
{
    public ReportPageEntry(string title, Control content, ReportTabButton tab)
    {
        Title = title;
        Content = content;
        Tab = tab;
    }

    public string Title { get; }
    public Control Content { get; }
    public ReportTabButton Tab { get; }
}

internal sealed class ReportTabButton : Control
{
    private bool _hovered;
    private bool _isSelected;

    public ReportTabButton(string text)
    {
        Text = text;
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint, true);
    }

    public bool IsSelected
    {
        get => _isSelected;
        set
        {
            if (_isSelected == value)
                return;

            _isSelected = value;
            Invalidate();
        }
    }

    protected override void OnMouseEnter(EventArgs e)
    {
        base.OnMouseEnter(e);
        _hovered = true;
        Invalidate();
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e);
        _hovered = false;
        Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        var bounds = new Rectangle(0, 0, Width - 1, Height - 1);

        using var background = new SolidBrush(IsSelected ? Theme.PanelInner : (_hovered ? Theme.Button : Theme.Header));
        e.Graphics.FillRectangle(background, bounds);

        using var border = new Pen(IsSelected ? Theme.Gold : Theme.HeaderBorder);
        e.Graphics.DrawRectangle(border, bounds);

        var textBounds = Rectangle.Inflate(bounds, -10, -2);
        TextRenderer.DrawText(
            e.Graphics,
            Text,
            Font,
            textBounds,
            IsSelected ? Theme.Gold : Theme.MutedText,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }
}

internal sealed class UiAssets : IDisposable
{
    private readonly List<Image> _loaded = new();

    private UiAssets()
    {
    }

    public Image? Panel { get; private set; }
    public Image? Banner { get; private set; }
    public Image? Button { get; private set; }
    public Image? ButtonHover { get; private set; }
    public Image? Logo { get; private set; }

    public static UiAssets Load()
    {
        var assets = new UiAssets();
        assets.Panel = assets.TryLoad("FoALoader.Tools.Assets.DarkFantasy.Panel.png");
        assets.Banner = assets.TryLoad("FoALoader.Tools.Assets.DarkFantasy.Banner.png");
        assets.Button = assets.TryLoad("FoALoader.Tools.Assets.DarkFantasy.Button.png");
        assets.ButtonHover = assets.TryLoad("FoALoader.Tools.Assets.DarkFantasy.ButtonHover.png");
        assets.Logo = assets.TryLoad("FoALoader.Tools.Assets.Logo.TheB0yys.png");
        return assets;
    }

    public void Dispose()
    {
        foreach (var image in _loaded)
            image.Dispose();
    }

    private Image? TryLoad(string resourceName)
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(resourceName);
        if (stream is null)
            return null;

        using var source = Image.FromStream(stream);
        var image = new Bitmap(source);
        _loaded.Add(image);
        return image;
    }
}

internal static class ImageTools
{
    public static System.Drawing.Imaging.ImageAttributes Fade(float opacity)
    {
        var matrix = new System.Drawing.Imaging.ColorMatrix { Matrix33 = opacity };
        var attributes = new System.Drawing.Imaging.ImageAttributes();
        attributes.SetColorMatrix(matrix, System.Drawing.Imaging.ColorMatrixFlag.Default, System.Drawing.Imaging.ColorAdjustType.Bitmap);
        return attributes;
    }

    public static void DrawImageCover(Graphics graphics, Image image, Rectangle target, System.Drawing.Imaging.ImageAttributes? attributes = null)
    {
        if (target.Width <= 0 || target.Height <= 0)
            return;

        var scale = Math.Max(target.Width / (float)image.Width, target.Height / (float)image.Height);
        var width = image.Width * scale;
        var height = image.Height * scale;
        var x = target.X + (target.Width - width) / 2f;
        var y = target.Y + (target.Height - height) / 2f;
        var dest = Rectangle.Round(new RectangleF(x, y, width, height));

        graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
        if (attributes is null)
            graphics.DrawImage(image, dest);
        else
            graphics.DrawImage(image, dest, 0, 0, image.Width, image.Height, GraphicsUnit.Pixel, attributes);
    }

    public static void DrawImageContain(Graphics graphics, Image image, Rectangle target)
    {
        if (target.Width <= 0 || target.Height <= 0)
            return;

        var scale = Math.Min(target.Width / (float)image.Width, target.Height / (float)image.Height);
        var width = image.Width * scale;
        var height = image.Height * scale;
        var x = target.X + (target.Width - width) / 2f;
        var y = target.Y + (target.Height - height) / 2f;
        var dest = Rectangle.Round(new RectangleF(x, y, width, height));

        graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
        graphics.DrawImage(image, dest);
    }
}

internal static class IconTools
{
    public static Icon? TryCreateIcon(Image? image)
    {
        if (image is null)
            return null;

        using var bitmap = new Bitmap(64, 64);
        using (var graphics = Graphics.FromImage(bitmap))
        {
            graphics.Clear(Color.Transparent);
            ImageTools.DrawImageContain(graphics, image, new Rectangle(2, 2, 60, 60));
        }

        var handle = bitmap.GetHicon();
        try
        {
            using var icon = Icon.FromHandle(handle);
            return (Icon)icon.Clone();
        }
        finally
        {
            DestroyIcon(handle);
        }
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool DestroyIcon(IntPtr hIcon);
}

internal static class Theme
{
    public static readonly Color Window = Color.FromArgb(18, 14, 17);
    public static readonly Color WindowBottom = Color.FromArgb(35, 23, 22);
    public static readonly Color Panel = Color.FromArgb(43, 29, 30);
    public static readonly Color PanelBottom = Color.FromArgb(22, 18, 21);
    public static readonly Color PanelInner = Color.FromArgb(22, 20, 22);
    public static readonly Color Header = Color.FromArgb(35, 29, 30);
    public static readonly Color HeaderBorder = Color.FromArgb(78, 55, 40);
    public static readonly Color Border = Color.FromArgb(118, 79, 44);
    public static readonly Color Text = Color.FromArgb(236, 228, 210);
    public static readonly Color MutedText = Color.FromArgb(178, 160, 132);
    public static readonly Color Gold = Color.FromArgb(226, 180, 88);
    public static readonly Color Teal = Color.FromArgb(27, 190, 186);
    public static readonly Color Selection = Color.FromArgb(48, 62, 64);
    public static readonly Color Pass = Color.FromArgb(109, 209, 142);
    public static readonly Color Warn = Color.FromArgb(232, 179, 77);
    public static readonly Color Fail = Color.FromArgb(231, 96, 86);
    public static readonly Color Input = Color.FromArgb(23, 20, 22);
    public static readonly Color Button = Color.FromArgb(84, 49, 39);
    public static readonly Color ButtonBottom = Color.FromArgb(43, 29, 31);
}
