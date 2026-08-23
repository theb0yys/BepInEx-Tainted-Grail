using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Windows.Forms;

namespace FoALoader.Tools;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();
        Application.Run(new MainForm());
    }
}

internal sealed class MainForm : Form
{
    private readonly TextBox _deploymentRoot = new();
    private readonly TextBox _packageRoot = new();
    private readonly Label _state = new();
    private readonly Label _summary = new();
    private readonly ListView _findings = new();
    private readonly TextBox _output = new();
    private readonly UiAssets _assets;
    private readonly string _appRoot;

    public MainForm()
    {
        _appRoot = AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        _assets = UiAssets.Load(_appRoot);

        Text = "FoA Mono Loader Tools";
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(980, 680);
        Size = new Size(1120, 760);
        BackColor = Theme.Window;
        ForeColor = Theme.Text;
        Font = new Font("Segoe UI", 9.5f, FontStyle.Regular);
        DoubleBuffered = true;

        BuildLayout();
        SetDefaultRoots();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
            _assets.Dispose();

        base.Dispose(disposing);
    }

    protected override void OnPaintBackground(PaintEventArgs e)
    {
        using var brush = new LinearGradientBrush(ClientRectangle, Theme.Window, Theme.WindowBottom, 90f);
        e.Graphics.FillRectangle(brush, ClientRectangle);

        if (_assets.Banner is not null)
        {
            using var attributes = ImageTools.Fade(0.18f);
            var target = new Rectangle(0, 0, ClientSize.Width, 170);
            e.Graphics.DrawImage(_assets.Banner, target, 0, 0, _assets.Banner.Width, _assets.Banner.Height, GraphicsUnit.Pixel, attributes);
        }
    }

    private void BuildLayout()
    {
        var root = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 4,
            Padding = new Padding(20),
            BackColor = Color.Transparent
        };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 88));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 126));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 58));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 42));
        Controls.Add(root);

        var title = new Label
        {
            Text = "FoA Mono Loader",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Gold,
            Font = new Font("Segoe UI Semibold", 24f, FontStyle.Bold),
            TextAlign = ContentAlignment.MiddleLeft
        };
        root.Controls.Add(title, 0, 0);

        var inputs = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(18, 16, 18, 16)
        };
        root.Controls.Add(inputs, 0, 1);

        var inputGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 3,
            RowCount = 2,
            BackColor = Color.Transparent
        };
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 128));
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 112));
        inputGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
        inputGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 50));
        inputs.Controls.Add(inputGrid);

        AddPathRow(inputGrid, 0, "Deployment", _deploymentRoot, () => BrowseFolder(_deploymentRoot));
        AddPathRow(inputGrid, 1, "Package", _packageRoot, () => BrowseFolder(_packageRoot));

        var main = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            RowCount = 1,
            Margin = new Padding(0, 14, 0, 0),
            BackColor = Color.Transparent
        };
        main.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 280));
        main.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        root.Controls.Add(main, 0, 2);

        var actions = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(18)
        };
        main.Controls.Add(actions, 0, 0);

        var actionGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 7,
            BackColor = Color.Transparent
        };
        for (var i = 0; i < 6; i++)
            actionGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, 48));
        actionGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        actions.Controls.Add(actionGrid);

        actionGrid.Controls.Add(ActionButton("Validate", () => RunInstallerModeAsync("Check")), 0, 0);
        actionGrid.Controls.Add(ActionButton("Repair", () => RunInstallerModeAsync("Repair")), 0, 1);
        actionGrid.Controls.Add(ActionButton("Deploy", () => RunInstallerModeAsync("Deploy")), 0, 2);
        actionGrid.Controls.Add(ActionButton("Unblock", () => RunInstallerModeAsync("Unblock")), 0, 3);
        actionGrid.Controls.Add(ActionButton("Verify Package", RunPackageVerifyAsync), 0, 4);
        actionGrid.Controls.Add(ActionButton("Open Logs", OpenLogFolder), 0, 5);

        var status = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(18)
        };
        main.Controls.Add(status, 1, 0);

        var statusGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 3,
            BackColor = Color.Transparent
        };
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, 42));
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, 46));
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        status.Controls.Add(statusGrid);

        _state.Text = "Ready";
        _state.Dock = DockStyle.Fill;
        _state.ForeColor = Theme.Gold;
        _state.Font = new Font("Segoe UI Semibold", 16f, FontStyle.Bold);
        _state.TextAlign = ContentAlignment.MiddleLeft;
        statusGrid.Controls.Add(_state, 0, 0);

        _summary.Text = "No check has run in this session.";
        _summary.Dock = DockStyle.Fill;
        _summary.ForeColor = Theme.MutedText;
        _summary.TextAlign = ContentAlignment.MiddleLeft;
        statusGrid.Controls.Add(_summary, 0, 1);

        _findings.Dock = DockStyle.Fill;
        _findings.View = View.Details;
        _findings.FullRowSelect = true;
        _findings.GridLines = false;
        _findings.BorderStyle = BorderStyle.None;
        _findings.BackColor = Theme.PanelInner;
        _findings.ForeColor = Theme.Text;
        _findings.Columns.Add("Severity", 92);
        _findings.Columns.Add("Code", 86);
        _findings.Columns.Add("Stage", 142);
        _findings.Columns.Add("Path", 220);
        _findings.Columns.Add("Message", 520);
        statusGrid.Controls.Add(_findings, 0, 2);

        var outputPanel = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(18),
            Margin = new Padding(0, 14, 0, 0)
        };
        root.Controls.Add(outputPanel, 0, 3);

        _output.Dock = DockStyle.Fill;
        _output.Multiline = true;
        _output.ReadOnly = true;
        _output.ScrollBars = ScrollBars.Vertical;
        _output.BorderStyle = BorderStyle.None;
        _output.BackColor = Theme.PanelInner;
        _output.ForeColor = Theme.Text;
        _output.Font = new Font("Consolas", 9.5f, FontStyle.Regular);
        outputPanel.Controls.Add(_output);
    }

    private void AddPathRow(TableLayoutPanel grid, int row, string labelText, TextBox textBox, Action browse)
    {
        var label = new Label
        {
            Text = labelText,
            Dock = DockStyle.Fill,
            ForeColor = Theme.MutedText,
            TextAlign = ContentAlignment.MiddleLeft
        };
        grid.Controls.Add(label, 0, row);

        textBox.Dock = DockStyle.Fill;
        textBox.BorderStyle = BorderStyle.FixedSingle;
        textBox.BackColor = Theme.Input;
        textBox.ForeColor = Theme.Text;
        textBox.Margin = new Padding(0, 8, 10, 8);
        grid.Controls.Add(textBox, 1, row);

        var browseButton = ActionButton("Browse", () =>
        {
            browse();
            return Task.CompletedTask;
        });
        browseButton.Margin = new Padding(0, 7, 0, 7);
        grid.Controls.Add(browseButton, 2, row);
    }

    private FantasyButton ActionButton(string text, Func<Task> action)
    {
        var button = new FantasyButton(_assets.Button, _assets.ButtonHover)
        {
            Text = text,
            Dock = DockStyle.Fill,
            Margin = new Padding(0, 0, 0, 10)
        };

        button.Click += async (_, _) =>
        {
            if (!Enabled)
                return;

            await action().ConfigureAwait(true);
        };

        return button;
    }

    private void SetDefaultRoots()
    {
        _deploymentRoot.Text = _appRoot;
        _packageRoot.Text = _appRoot;

        var manifest = Path.Combine(_appRoot, "FoALoader.manifest.json");
        if (!File.Exists(manifest))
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
        var script = Path.Combine(packageRoot, "Invoke-FoAMonoLoaderInstaller.ps1");
        if (!File.Exists(script))
            script = Path.Combine(_appRoot, "Invoke-FoAMonoLoaderInstaller.ps1");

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
            "-AsJson",
            "-NoThrow"
        };

        if (!string.Equals(mode, "Check", StringComparison.OrdinalIgnoreCase))
        {
            args.Add("-PackageRoot");
            args.Add(packageRoot);
        }

        await RunToolAsync(mode, "powershell.exe", args).ConfigureAwait(true);
    }

    private Task RunPackageVerifyAsync()
    {
        var packageRoot = _packageRoot.Text.Trim();
        var script = Path.Combine(packageRoot, "Verify-FoAMonoLoaderPackage.ps1");
        if (!File.Exists(script))
            script = Path.Combine(_appRoot, "Verify-FoAMonoLoaderPackage.ps1");

        return RunToolAsync("Verify Package", "powershell.exe", new[]
        {
            "-NoProfile",
            "-ExecutionPolicy",
            "Bypass",
            "-File",
            script,
            "-PackageRoot",
            packageRoot,
            "-AsJson",
            "-NoThrow"
        });
    }

    private Task OpenLogFolder()
    {
        var root = _deploymentRoot.Text.Trim();
        if (!Directory.Exists(root))
        {
            SetResult("FAIL", "DEPLOYMENT_INVALID", $"Folder not found: {root}", Array.Empty<Finding>(), string.Empty);
            return Task.CompletedTask;
        }

        Process.Start(new ProcessStartInfo
        {
            FileName = "explorer.exe",
            Arguments = Quote(root),
            UseShellExecute = true
        });

        return Task.CompletedTask;
    }

    private async Task RunToolAsync(string action, string fileName, IEnumerable<string> arguments)
    {
        Enabled = false;
        UseWaitCursor = true;
        _state.Text = $"{action} running";
        _summary.Text = "Working...";
        _findings.Items.Clear();
        _output.Clear();

        try
        {
            var result = await ToolProcess.RunAsync(fileName, arguments, _appRoot).ConfigureAwait(true);
            var parsed = ToolJson.TryParse(result.Output);
            var status = parsed?.Status ?? (result.ExitCode == 0 ? "PASS" : "FAIL");
            var health = parsed?.HealthState ?? parsed?.ReleaseState ?? parsed?.Mode ?? action;
            var summary = parsed?.Summary ?? $"Exit code {result.ExitCode}";
            var output = string.IsNullOrWhiteSpace(result.Error)
                ? result.Output
                : result.Output + Environment.NewLine + result.Error;

            SetResult(status, health, summary, parsed?.Findings ?? Array.Empty<Finding>(), output);
        }
        catch (Exception ex)
        {
            SetResult("FAIL", action, ex.Message, Array.Empty<Finding>(), ex.ToString());
        }
        finally
        {
            Enabled = true;
            UseWaitCursor = false;
        }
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

    private static string Quote(string value)
    {
        return "\"" + value.Replace("\"", "\\\"") + "\"";
    }
}

internal sealed record Finding(string Severity, string Code, string Stage, string Path, string Message);

internal sealed record ToolJson(
    string? Status,
    string? HealthState,
    string? ReleaseState,
    string? Mode,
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
            {
                findings.Add(ReadFinding(item));
            }
        }

        var status = ReadNullableString(obj, "status");
        var healthState = ReadNullableString(obj, "healthState");
        var releaseState = ReadNullableString(obj, "releaseState");
        var mode = ReadNullableString(obj, "mode");
        var actionCount = obj["actions"] is JsonArray actions ? actions.Count : 0;
        var summary = BuildSummary(status, healthState, releaseState, findings.Count, actionCount);

        return new ToolJson(status, healthState, releaseState, mode, summary, findings);
    }

    private static string BuildSummary(string? status, string? healthState, string? releaseState, int findingCount, int actionCount)
    {
        var builder = new StringBuilder();
        builder.Append(status ?? "UNKNOWN");
        if (!string.IsNullOrWhiteSpace(healthState))
            builder.Append(" / ").Append(healthState);
        if (!string.IsNullOrWhiteSpace(releaseState))
            builder.Append(" / ").Append(releaseState);
        builder.Append(" with ").Append(findingCount).Append(findingCount == 1 ? " finding" : " findings");
        if (actionCount > 0)
            builder.Append(" and ").Append(actionCount).Append(actionCount == 1 ? " action" : " actions");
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
        return obj[name]?.GetValue<string>();
    }
}

internal static class ToolProcess
{
    public static async Task<(int ExitCode, string Output, string Error)> RunAsync(string fileName, IEnumerable<string> arguments, string workingDirectory)
    {
        var startInfo = new ProcessStartInfo
        {
            FileName = fileName,
            WorkingDirectory = workingDirectory,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            CreateNoWindow = true
        };

        foreach (var argument in arguments)
            startInfo.ArgumentList.Add(argument);

        using var process = new Process { StartInfo = startInfo };
        process.Start();
        var outputTask = process.StandardOutput.ReadToEndAsync();
        var errorTask = process.StandardError.ReadToEndAsync();
        await process.WaitForExitAsync().ConfigureAwait(false);
        return (process.ExitCode, await outputTask.ConfigureAwait(false), await errorTask.ConfigureAwait(false));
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
            using var attributes = ImageTools.Fade(0.16f);
            e.Graphics.SetClip(path);
            e.Graphics.DrawImage(_background, bounds, 0, 0, _background.Width, _background.Height, GraphicsUnit.Pixel, attributes);
            e.Graphics.ResetClip();
        }

        using var pen = new Pen(Theme.Border, 1f);
        e.Graphics.DrawPath(pen, path);
    }

    private static GraphicsPath RoundedRect(Rectangle bounds, int radius)
    {
        var path = new GraphicsPath();
        var d = radius * 2;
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
        Font = new Font("Segoe UI Semibold", 10f, FontStyle.Bold);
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
        var image = _isHovering ? _hover ?? _normal : _normal;
        if (image is not null)
        {
            pevent.Graphics.DrawImage(image, ClientRectangle);
        }
        else
        {
            using var brush = new LinearGradientBrush(ClientRectangle, Theme.Button, Theme.ButtonBottom, 90f);
            pevent.Graphics.FillRectangle(brush, ClientRectangle);
            using var pen = new Pen(_isHovering ? Theme.Gold : Theme.Border);
            pevent.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
        }

        TextRenderer.DrawText(
            pevent.Graphics,
            Text,
            Font,
            ClientRectangle,
            ForeColor,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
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

    public static UiAssets Load(string appRoot)
    {
        var assets = new UiAssets();
        var root = Path.Combine(appRoot, "FoALoader.Tools.assets", "DarkFantasy");
        assets.Panel = assets.TryLoad(Path.Combine(root, "panel.png"));
        assets.Banner = assets.TryLoad(Path.Combine(root, "banner.png"));
        assets.Button = assets.TryLoad(Path.Combine(root, "Btn.png"));
        assets.ButtonHover = assets.TryLoad(Path.Combine(root, "Btn - Hovered.png"));
        return assets;
    }

    public void Dispose()
    {
        foreach (var image in _loaded)
            image.Dispose();
    }

    private Image? TryLoad(string path)
    {
        if (!File.Exists(path))
            return null;

        using var stream = File.OpenRead(path);
        var image = Image.FromStream(stream);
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
}

internal static class Theme
{
    public static readonly Color Window = Color.FromArgb(20, 15, 18);
    public static readonly Color WindowBottom = Color.FromArgb(39, 25, 23);
    public static readonly Color Panel = Color.FromArgb(44, 30, 30);
    public static readonly Color PanelBottom = Color.FromArgb(24, 19, 22);
    public static readonly Color PanelInner = Color.FromArgb(25, 22, 24);
    public static readonly Color Border = Color.FromArgb(121, 82, 45);
    public static readonly Color Text = Color.FromArgb(236, 228, 210);
    public static readonly Color MutedText = Color.FromArgb(176, 160, 132);
    public static readonly Color Gold = Color.FromArgb(225, 177, 86);
    public static readonly Color Pass = Color.FromArgb(109, 209, 142);
    public static readonly Color Warn = Color.FromArgb(232, 179, 77);
    public static readonly Color Fail = Color.FromArgb(231, 96, 86);
    public static readonly Color Input = Color.FromArgb(23, 20, 22);
    public static readonly Color Button = Color.FromArgb(84, 49, 39);
    public static readonly Color ButtonBottom = Color.FromArgb(43, 29, 31);
}
