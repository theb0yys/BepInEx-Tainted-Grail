using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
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
    private readonly FindingsListView _findings = new();
    private readonly RichTextBox _output = new();
    private readonly List<FantasyButton> _actionButtons = new();
    private readonly UiAssets _assets;
    private readonly string _appRoot;
    private readonly Icon? _windowIcon;

    public MainForm()
    {
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96f, 96f);

        _appRoot = AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        _assets = UiAssets.Load();
        _windowIcon = IconTools.TryCreateIcon(_assets.Logo);

        if (_windowIcon is not null)
            Icon = _windowIcon;

        Text = "FoA Mono Loader Tools";
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(960, 700);
        Size = new Size(1220, 780);
        BackColor = Theme.Window;
        ForeColor = Theme.Text;
        Font = new Font("Segoe UI", 9.5f, FontStyle.Regular);
        DoubleBuffered = true;

        BuildLayout();
        Shown += (_, _) => ResizeFindingsColumns();
        SetDefaultRoots();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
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
            var target = new Rectangle(0, 0, ClientSize.Width, 190);
            ImageTools.DrawImageCover(e.Graphics, _assets.Banner, target, attributes);
        }
    }

    private void BuildLayout()
    {
        var root = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 4,
            Padding = new Padding(18, 16, 18, 18),
            BackColor = Color.Transparent
        };
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 116));
        root.RowStyles.Add(new RowStyle(SizeType.Absolute, 124));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 56));
        root.RowStyles.Add(new RowStyle(SizeType.Percent, 44));
        Controls.Add(root);

        root.Controls.Add(BuildHeader(), 0, 0);
        root.Controls.Add(BuildPathPanel(), 0, 1);
        root.Controls.Add(BuildMainPanel(), 0, 2);
        root.Controls.Add(BuildOutputPanel(), 0, 3);
    }

    private Control BuildHeader()
    {
        var header = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            RowCount = 1,
            Margin = new Padding(0, 0, 0, 12),
            BackColor = Color.Transparent
        };
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 112));
        header.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

        var logo = new PictureBox
        {
            Dock = DockStyle.Fill,
            Image = _assets.Logo,
            SizeMode = PictureBoxSizeMode.Zoom,
            Padding = new Padding(2),
            BackColor = Color.Transparent
        };
        header.Controls.Add(logo, 0, 0);

        var text = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 1,
            RowCount = 2,
            Margin = new Padding(12, 0, 0, 0),
            BackColor = Color.Transparent
        };
        text.RowStyles.Add(new RowStyle(SizeType.Percent, 68));
        text.RowStyles.Add(new RowStyle(SizeType.Percent, 32));
        header.Controls.Add(text, 1, 0);

        var title = new Label
        {
            Text = "FoA Mono Loader",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Gold,
            Font = new Font("Segoe UI Semibold", 26f, FontStyle.Bold),
            TextAlign = ContentAlignment.BottomLeft,
            AutoEllipsis = true
        };
        text.Controls.Add(title, 0, 0);

        var subtitle = new Label
        {
            Text = "theB0yys",
            Dock = DockStyle.Fill,
            ForeColor = Theme.Teal,
            Font = new Font("Segoe UI Semibold", 10.5f, FontStyle.Bold),
            TextAlign = ContentAlignment.TopLeft,
            AutoEllipsis = true
        };
        text.Controls.Add(subtitle, 0, 1);

        return header;
    }

    private Control BuildPathPanel()
    {
        var inputs = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(0, 0, 0, 12),
            Padding = new Padding(18, 14, 18, 14)
        };

        var inputGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 3,
            RowCount = 2,
            BackColor = Color.Transparent
        };
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 134));
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        inputGrid.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 126));
        inputGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, 46));
        inputGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, 46));
        inputs.Controls.Add(inputGrid);

        AddPathRow(inputGrid, 0, "Game root", _deploymentRoot, () => BrowseFolder(_deploymentRoot));
        AddPathRow(inputGrid, 1, "Package", _packageRoot, () => BrowseFolder(_packageRoot));

        return inputs;
    }

    private Control BuildMainPanel()
    {
        var main = new TableLayoutPanel
        {
            Dock = DockStyle.Fill,
            ColumnCount = 2,
            RowCount = 1,
            Margin = new Padding(0),
            BackColor = Color.Transparent
        };
        main.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 232));
        main.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

        var actions = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Margin = new Padding(0, 0, 10, 0),
            Padding = new Padding(14)
        };
        main.Controls.Add(actions, 0, 0);

        var actionGrid = new TableLayoutPanel
        {
            Dock = DockStyle.Top,
            AutoSize = true,
            ColumnCount = 1,
            RowCount = 6,
            BackColor = Color.Transparent
        };
        for (var i = 0; i < 6; i++)
            actionGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, 48));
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
            Margin = new Padding(0),
            Padding = new Padding(16, 14, 16, 16)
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
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Absolute, 34));
        statusGrid.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        status.Controls.Add(statusGrid);

        _state.Text = "Ready";
        _state.Dock = DockStyle.Fill;
        _state.ForeColor = Theme.Gold;
        _state.Font = new Font("Segoe UI Semibold", 16f, FontStyle.Bold);
        _state.TextAlign = ContentAlignment.MiddleLeft;
        _state.AutoEllipsis = true;
        statusGrid.Controls.Add(_state, 0, 0);

        _summary.Text = "No check has run in this session.";
        _summary.Dock = DockStyle.Fill;
        _summary.ForeColor = Theme.MutedText;
        _summary.TextAlign = ContentAlignment.MiddleLeft;
        _summary.AutoEllipsis = true;
        statusGrid.Controls.Add(_summary, 0, 1);

        _findings.Dock = DockStyle.Fill;
        _findings.Columns.Add("Severity", 92);
        _findings.Columns.Add("Code", 88);
        _findings.Columns.Add("Stage", 132);
        _findings.Columns.Add("Path", 230);
        _findings.Columns.Add("Message", 440);
        _findings.Resize += (_, _) => ResizeFindingsColumns();
        statusGrid.Controls.Add(_findings, 0, 2);

        return main;
    }

    private Control BuildOutputPanel()
    {
        var outputPanel = new FantasyPanel(_assets.Panel)
        {
            Dock = DockStyle.Fill,
            Padding = new Padding(16),
            Margin = new Padding(0, 12, 0, 0)
        };

        _output.Dock = DockStyle.Fill;
        _output.Multiline = true;
        _output.ReadOnly = true;
        _output.WordWrap = false;
        _output.DetectUrls = false;
        _output.ScrollBars = RichTextBoxScrollBars.Vertical;
        _output.BorderStyle = BorderStyle.None;
        _output.BackColor = Theme.PanelInner;
        _output.ForeColor = Theme.Text;
        _output.Font = new Font("Consolas", 9.25f, FontStyle.Regular);
        outputPanel.Controls.Add(_output);

        return outputPanel;
    }

    private void AddPathRow(TableLayoutPanel grid, int row, string labelText, TextBox textBox, Action browse)
    {
        var label = new Label
        {
            Text = labelText,
            Dock = DockStyle.Fill,
            ForeColor = Theme.MutedText,
            Font = new Font("Segoe UI Semibold", 9.6f, FontStyle.Bold),
            TextAlign = ContentAlignment.MiddleLeft,
            AutoEllipsis = true,
            Margin = new Padding(0, 4, 12, 4)
        };
        grid.Controls.Add(label, 0, row);

        textBox.Dock = DockStyle.Fill;
        textBox.BorderStyle = BorderStyle.FixedSingle;
        textBox.BackColor = Theme.Input;
        textBox.ForeColor = Theme.Text;
        textBox.Font = new Font("Segoe UI", 9.6f, FontStyle.Regular);
        textBox.Margin = new Padding(0, 6, 12, 6);
        textBox.MinimumSize = new Size(80, 28);
        grid.Controls.Add(textBox, 1, row);

        var browseButton = ActionButton("Browse", () =>
        {
            browse();
            return Task.CompletedTask;
        }, compact: true);
        browseButton.Margin = new Padding(0, 5, 0, 5);
        grid.Controls.Add(browseButton, 2, row);
    }

    private FantasyButton ActionButton(string text, Func<Task> action, bool compact = false)
    {
        var button = new FantasyButton(_assets.Button, _assets.ButtonHover)
        {
            Text = text,
            Dock = DockStyle.Fill,
            Margin = compact ? new Padding(0, 5, 0, 5) : new Padding(0, 0, 0, 8),
            Font = compact
                ? new Font("Segoe UI Semibold", 9.2f, FontStyle.Bold)
                : new Font("Segoe UI Semibold", 9.6f, FontStyle.Bold)
        };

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

        try
        {
            Process.Start(new ProcessStartInfo
            {
                FileName = "explorer.exe",
                Arguments = Quote(root),
                UseShellExecute = true
            });
        }
        catch (Exception ex)
        {
            SetResult("FAIL", "OPEN_LOGS", ex.Message, Array.Empty<Finding>(), ex.ToString());
        }

        return Task.CompletedTask;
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

    private void ResizeFindingsColumns()
    {
        if (_findings.Columns.Count != 5)
            return;

        var width = Math.Max(420, _findings.ClientSize.Width - 8);
        var severity = 86;
        var code = 80;
        var stage = 126;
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
                findings.Add(ReadFinding(item));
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
        radius = Math.Min(radius, Math.Min(bounds.Width, bounds.Height) / 2);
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

        TextRenderer.DrawText(
            pevent.Graphics,
            Text,
            Font,
            ClientRectangle,
            Enabled ? ForeColor : Theme.MutedText,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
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
