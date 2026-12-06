param([switch]$BuildExe)

if ($BuildExe) {
    $code = @'
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

public static class Program {
    [STAThread]
    public static void Main() {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string ps1 = Path.Combine(dir, "launcher.ps1");
        if (!File.Exists(ps1)) {
            MessageBox.Show("Missing launcher.ps1 in:\n" + dir, "ComfyUI Launcher", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return;
        }
        var psi = new ProcessStartInfo {
            FileName = "powershell.exe",
            Arguments = "-NoProfile -ExecutionPolicy Bypass -File \"" + ps1 + "\"",
            WorkingDirectory = dir,
            UseShellExecute = false,
            CreateNoWindow = true
        };
        Process.Start(psi);
    }
}
'@
    $outExe = (Join-Path $PSScriptRoot "ComfyUI Launcher.exe")
    $icoCandidate = Join-Path $PSScriptRoot "assets\icon_yellow.ico"
    $fullIco = if (Test-Path $icoCandidate) { (Resolve-Path $icoCandidate).Path } else { $null }

    $provider = New-Object Microsoft.CSharp.CSharpCodeProvider
    $cp = New-Object System.CodeDom.Compiler.CompilerParameters
    $cp.GenerateExecutable = $true
    $cp.OutputAssembly = $outExe
    $cp.CompilerOptions = "/target:winexe /optimize+"
    if ($fullIco) {
        $cp.CompilerOptions += " /win32icon:`"$fullIco`""
    }
    [void]$cp.ReferencedAssemblies.Add("System.dll")
    [void]$cp.ReferencedAssemblies.Add("System.Windows.Forms.dll")

    $results = $provider.CompileAssemblyFromSource($cp, $code)
    if ($results.Errors.HasErrors) {
        foreach ($err in $results.Errors) { Write-Error $err.ToString() }
        exit 1
    }
    exit 0
}

# Enable sharp Per-Monitor DPI scaling + dark titlebar/scrollbar + rounded/themed controls
Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class WinUiHelper {
    [DllImport("user32.dll")]
    private static extern bool SetProcessDPIAware();

    [DllImport("user32.dll")]
    private static extern bool SetProcessDpiAwarenessContext(IntPtr value);

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

    [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)]
    private static extern int SetWindowTheme(IntPtr hwnd, string pszSubAppName, string pszSubIdList);

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SetCurrentProcessExplicitAppUserModelID(string AppID);

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr LoadImage(IntPtr hInst, string lpszName, uint uType, int cxDesired, int cyDesired, uint fuLoad);

    [DllImport("user32.dll")]
    private static extern IntPtr SendMessage(IntPtr hWnd, uint Msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int nIndex);

    public static void EnableDpiAwareness() {
        try {
            if (!SetProcessDpiAwarenessContext(new IntPtr(-4))) {
                SetProcessDPIAware();
            }
        } catch {
            try { SetProcessDPIAware(); } catch {}
        }
    }

    public static void SetAppId(string appId) {
        try { SetCurrentProcessExplicitAppUserModelID(appId); } catch {}
    }

    public static void SetDarkTitleBar(IntPtr hwnd, bool dark) {
        int val = dark ? 1 : 0;
        try {
            if (DwmSetWindowAttribute(hwnd, 20, ref val, sizeof(int)) != 0) {
                DwmSetWindowAttribute(hwnd, 19, ref val, sizeof(int));
            }
        } catch {}
    }

    public static void SetDarkScrollbars(IntPtr hwnd, bool dark) {
        try {
            SetWindowTheme(hwnd, dark ? "DarkMode_Explorer" : "Explorer", null);
        } catch {}
    }

    public static void ApplyWindowIcon(IntPtr hwnd, string icoPath) {
        try {
            if (!System.IO.File.Exists(icoPath)) return;
            int smW = GetSystemMetrics(49);
            int smH = GetSystemMetrics(50);
            int lgW = GetSystemMetrics(11);
            int lgH = GetSystemMetrics(12);
            IntPtr hSmall = LoadImage(IntPtr.Zero, icoPath, 1, smW, smH, 0x0010);
            IntPtr hBig   = LoadImage(IntPtr.Zero, icoPath, 1, lgW, lgH, 0x0010);
            if (hSmall != IntPtr.Zero) SendMessage(hwnd, 0x0080, new IntPtr(0), hSmall);
            if (hBig   != IntPtr.Zero) SendMessage(hwnd, 0x0080, new IntPtr(1), hBig);
        } catch {}
    }

    public static GraphicsPath CreateRoundRect(RectangleF rect, float radius) {
        var gp = new GraphicsPath();
        float d = Math.Min(radius * 2f, Math.Min(rect.Width, rect.Height));
        if (d <= 0.5f) {
            gp.AddRectangle(rect);
            return gp;
        }
        gp.StartFigure();
        gp.AddArc(rect.X, rect.Y, d, d, 180, 90);
        gp.AddArc(rect.Right - d, rect.Y, d, d, 270, 90);
        gp.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
        gp.AddArc(rect.X, rect.Bottom - d, d, d, 90, 90);
        gp.CloseFigure();
        return gp;
    }
}

public class RoundedButton : Button {
    private bool _hover;
    private bool _pressed;

    public int CornerRadius { get; set; }
    public Color BorderColor { get; set; }
    public Color HoverBackColor { get; set; }
    public Color PressBackColor { get; set; }

    public RoundedButton() {
        CornerRadius = 8;
        BorderColor = Color.Gray;
        HoverBackColor = Color.Empty;
        PressBackColor = Color.Empty;
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    }

    protected override void OnMouseEnter(EventArgs e) { _hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { _hover = false; _pressed = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { if (e.Button == MouseButtons.Left) { _pressed = true; Invalidate(); } base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { _pressed = false; Invalidate(); base.OnMouseUp(e); }

    protected override void OnPaint(PaintEventArgs e) {
        Color parentBg = (Parent != null) ? Parent.BackColor : SystemColors.Control;
        e.Graphics.Clear(parentBg);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;

        Color bg = BackColor;
        if (!Enabled) {
            bg = Color.FromArgb(140, BackColor);
        } else if (_pressed && PressBackColor != Color.Empty) {
            bg = PressBackColor;
        } else if (_hover && HoverBackColor != Color.Empty) {
            bg = HoverBackColor;
        }

        var rect = new RectangleF(0.5f, 0.5f, Math.Max(1f, Width - 1.5f), Math.Max(1f, Height - 1.5f));
        using (var path = WinUiHelper.CreateRoundRect(rect, CornerRadius))
        using (var br = new SolidBrush(bg))
        using (var pen = new Pen(BorderColor, 1f)) {
            e.Graphics.FillPath(br, path);
            if (BorderColor.A > 0) e.Graphics.DrawPath(pen, path);
        }

        Color fg = Enabled ? ForeColor : Color.Gray;
        TextRenderer.DrawText(e.Graphics, Text, Font, ClientRectangle, fg,
            TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
    }
}

public class ThemedCheckBox : CheckBox {
    private bool _hover;

    public int BoxSize { get; set; }
    public int CornerRadius { get; set; }
    public int Gap { get; set; }
    public Color BoxBackColor { get; set; }
    public Color BoxBorderColor { get; set; }
    public Color BoxHoverBorderColor { get; set; }
    public Color CheckedBoxColor { get; set; }
    public Color CheckMarkColor { get; set; }

    public ThemedCheckBox() {
        BoxSize = 16;
        CornerRadius = 4;
        Gap = 8;
        BoxBackColor = Color.FromArgb(25, 19, 30);
        BoxBorderColor = Color.FromArgb(95, 72, 120);
        BoxHoverBorderColor = Color.FromArgb(242, 255, 89);
        CheckedBoxColor = Color.FromArgb(242, 255, 89);
        CheckMarkColor = Color.FromArgb(33, 25, 39);
        SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    }

    public override Size GetPreferredSize(Size proposedSize) {
        Size textSz = TextRenderer.MeasureText(Text, Font);
        int w = BoxSize + Gap + textSz.Width + 6;
        int h = Math.Max(BoxSize + 6, textSz.Height + 6);
        return new Size(w, h);
    }

    protected override void OnMouseEnter(EventArgs e) { _hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { _hover = false; Invalidate(); base.OnMouseLeave(e); }

    protected override void OnPaint(PaintEventArgs e) {
        Color parentBg = (Parent != null) ? Parent.BackColor : BackColor;
        e.Graphics.Clear(parentBg);
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;

        float boxY = (Height - BoxSize) / 2f;
        var boxRect = new RectangleF(1f, boxY, BoxSize, BoxSize);

        Color fill = Checked ? CheckedBoxColor : BoxBackColor;
        Color border = Checked ? CheckedBoxColor : (_hover ? BoxHoverBorderColor : BoxBorderColor);

        using (var path = WinUiHelper.CreateRoundRect(boxRect, CornerRadius))
        using (var br = new SolidBrush(fill))
        using (var pen = new Pen(border, 1.3f)) {
            e.Graphics.FillPath(br, path);
            e.Graphics.DrawPath(pen, path);
        }

        if (Checked) {
            float penW = Math.Max(1.8f, BoxSize * 0.14f);
            using (var checkPen = new Pen(CheckMarkColor, penW)) {
                checkPen.StartCap = LineCap.Round;
                checkPen.EndCap = LineCap.Round;
                checkPen.LineJoin = LineJoin.Round;
                var p1 = new PointF(1f + BoxSize * 0.22f, boxY + BoxSize * 0.53f);
                var p2 = new PointF(1f + BoxSize * 0.43f, boxY + BoxSize * 0.74f);
                var p3 = new PointF(1f + BoxSize * 0.78f, boxY + BoxSize * 0.27f);
                e.Graphics.DrawLines(checkPen, new[] { p1, p2, p3 });
            }
        }

        int textX = (int)Math.Ceiling(1f + BoxSize + Gap);
        var textRect = new Rectangle(textX, 0, Math.Max(1, Width - textX), Height);
        Color fg = Enabled ? ForeColor : Color.Gray;
        TextRenderer.DrawText(e.Graphics, Text, Font, textRect, fg,
            TextFormatFlags.Left | TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis);
    }
}
"@

[WinUiHelper]::EnableDpiAwareness()
[WinUiHelper]::SetAppId("ComfyUI.Launcher")
[System.Windows.Forms.Application]::EnableVisualStyles()

# Measure actual screen DPI scale after enabling DPI awareness
$g = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$script:DpiScale = $g.DpiX / 96.0
$g.Dispose()
function S([int]$px) { return [int][Math]::Round($px * $script:DpiScale) }

# Detect Windows Light/Dark mode
function Test-WindowsDarkMode {
    try {
        $val = Get-ItemPropertyValue -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize" -Name "AppsUseLightTheme" -ErrorAction Stop
        return ($val -eq 0)
    } catch {
        return $true
    }
}

$script:IsDark = Test-WindowsDarkMode
if ($script:IsDark) {
    $script:Theme = @{
        Bg          = [System.Drawing.Color]::FromArgb(33, 25, 39)    # Comfy Ink #211927
        PanelBg     = [System.Drawing.Color]::FromArgb(44, 34, 52)    # Lifted Ink
        InputBg     = [System.Drawing.Color]::FromArgb(25, 19, 30)    # Deep Ink
        BtnBg       = [System.Drawing.Color]::FromArgb(77, 55, 98)    # Mauve #4D3762
        BtnHover    = [System.Drawing.Color]::FromArgb(94, 69, 120)
        BtnPress    = [System.Drawing.Color]::FromArgb(60, 42, 76)
        Accent      = [System.Drawing.Color]::FromArgb(242, 255, 89)  # Comfy Yellow #F2FF59
        AccentHover = [System.Drawing.Color]::FromArgb(247, 255, 140)
        AccentPress = [System.Drawing.Color]::FromArgb(212, 224, 62)
        AccentText  = [System.Drawing.Color]::FromArgb(33, 25, 39)    # Comfy Ink on Yellow
        Border      = [System.Drawing.Color]::FromArgb(107, 80, 133)
        Text        = [System.Drawing.Color]::FromArgb(240, 239, 237) # Warm White #F0EFED
        MutedText   = [System.Drawing.Color]::FromArgb(194, 191, 185) # Comfy Canvas #C2BFB9
        ActiveText  = [System.Drawing.Color]::FromArgb(242, 255, 89)  # Comfy Yellow #F2FF59
        ChkBg       = [System.Drawing.Color]::FromArgb(25, 19, 30)
        ChkBorder   = [System.Drawing.Color]::FromArgb(126, 99, 153)
        ChkChecked  = [System.Drawing.Color]::FromArgb(242, 255, 89)  # Comfy Yellow
        ChkMark     = [System.Drawing.Color]::FromArgb(33, 25, 39)    # Comfy Ink
    }
} else {
    $script:Theme = @{
        Bg          = [System.Drawing.Color]::FromArgb(240, 239, 237) # Warm White #F0EFED
        PanelBg     = [System.Drawing.Color]::FromArgb(255, 255, 255)
        InputBg     = [System.Drawing.Color]::FromArgb(255, 255, 255)
        BtnBg       = [System.Drawing.Color]::FromArgb(227, 224, 218)
        BtnHover    = [System.Drawing.Color]::FromArgb(213, 209, 201)
        BtnPress    = [System.Drawing.Color]::FromArgb(194, 191, 185)
        Accent      = [System.Drawing.Color]::FromArgb(73, 55, 139)   # Comfy Plum #49378B
        AccentHover = [System.Drawing.Color]::FromArgb(90, 69, 166)
        AccentPress = [System.Drawing.Color]::FromArgb(58, 43, 112)
        AccentText  = [System.Drawing.Color]::FromArgb(240, 239, 237) # Warm White on Plum
        Border      = [System.Drawing.Color]::FromArgb(194, 191, 185) # Comfy Canvas #C2BFB9
        Text        = [System.Drawing.Color]::FromArgb(33, 25, 39)    # Comfy Ink #211927
        MutedText   = [System.Drawing.Color]::FromArgb(126, 124, 120) # Warm Gray #7E7C78
        ActiveText  = [System.Drawing.Color]::FromArgb(73, 55, 139)   # Comfy Plum #49378B
        ChkBg       = [System.Drawing.Color]::FromArgb(255, 255, 255)
        ChkBorder   = [System.Drawing.Color]::FromArgb(154, 150, 143)
        ChkChecked  = [System.Drawing.Color]::FromArgb(73, 55, 139)   # Comfy Plum
        ChkMark     = [System.Drawing.Color]::FromArgb(240, 239, 237) # Warm White
    }
}

function Style-Button($btn, [bool]$primary = $false) {
    $btn.CornerRadius = S 8
    if ($primary) {
        $btn.BackColor = $script:Theme.Accent
        $btn.ForeColor = $script:Theme.AccentText
        $btn.BorderColor = $script:Theme.Accent
        $btn.HoverBackColor = $script:Theme.AccentHover
        $btn.PressBackColor = $script:Theme.AccentPress
    } else {
        $btn.BackColor = $script:Theme.BtnBg
        $btn.ForeColor = $script:Theme.Text
        $btn.BorderColor = $script:Theme.Border
        $btn.HoverBackColor = $script:Theme.BtnHover
        $btn.PressBackColor = $script:Theme.BtnPress
    }
}

function Style-CheckBox($chk) {
    $chk.BoxSize = S 16
    $chk.CornerRadius = S 4
    $chk.Gap = S 8
    $chk.BoxBackColor = $script:Theme.ChkBg
    $chk.BoxBorderColor = $script:Theme.ChkBorder
    $chk.BoxHoverBorderColor = $script:Theme.ChkChecked
    $chk.CheckedBoxColor = $script:Theme.ChkChecked
    $chk.CheckMarkColor = $script:Theme.ChkMark
    $chk.ForeColor = $script:Theme.Text
}

function Style-Input($ctrl) {
    $ctrl.BackColor = $script:Theme.InputBg
    $ctrl.ForeColor = $script:Theme.Text
    if ($ctrl -is [System.Windows.Forms.TextBox]) {
        $ctrl.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    } elseif ($ctrl -is [System.Windows.Forms.ComboBox]) {
        $ctrl.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    }
}

$LauncherDir = $PSScriptRoot
$ComfyRoot   = Split-Path -Parent $LauncherDir
$PythonExe   = Join-Path $ComfyRoot "python_embeded\python.exe"
$ComfyDir    = Join-Path $ComfyRoot "ComfyUI"
$HelperPy    = Join-Path $LauncherDir "launcher_helper.py"
$ConfigPath  = Join-Path $LauncherDir "launcher_config.json"
$CachePath   = Join-Path $LauncherDir "flags_cache.json"
$AssetsDir   = Join-Path $LauncherDir "assets"

$script:AppIcon = $null
$icoFile = Join-Path $AssetsDir "icon_yellow.ico"
$pngIconFile = Join-Path $AssetsDir "icon_yellow.png"
if (Test-Path $icoFile) {
    $script:AppIcon = New-Object System.Drawing.Icon($icoFile)
} elseif (Test-Path $pngIconFile) {
    $bmp = New-Object System.Drawing.Bitmap($pngIconFile)
    $script:AppIcon = [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}

function Start-ComfyConsole([string]$title, [string]$cmdLine) {
    Start-Process -FilePath "cmd.exe" -WindowStyle Normal -ArgumentList "/c", $cmdLine -WorkingDirectory $ComfyRoot
}

function Load-Config {
    $cfg = @{
        clean_before_launch = $true
        update_custom_nodes = $true
        update_python_deps  = $true
        cuda_version        = "Auto"
        enabled_flags       = @{
            "--windows-standalone-build" = ""
            "--fast"                     = ""
            "--enable-manager"           = ""
        }
    }
    if (Test-Path $ConfigPath) {
        try {
            $raw = Get-Content -Path $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($null -ne $raw.clean_before_launch) { $cfg.clean_before_launch = [bool]$raw.clean_before_launch }
            if ($null -ne $raw.update_custom_nodes) {
                $cfg.update_custom_nodes = [bool]$raw.update_custom_nodes
            } elseif ($null -ne $raw.skip_custom_nodes) {
                $cfg.update_custom_nodes = -not [bool]$raw.skip_custom_nodes
            }
            if ($null -ne $raw.update_python_deps) { $cfg.update_python_deps = [bool]$raw.update_python_deps }
            if ($null -ne $raw.cuda_version)        { $cfg.cuda_version        = [string]$raw.cuda_version }
            if ($null -ne $raw.enabled_flags) {
                $map = @{}
                foreach ($prop in $raw.enabled_flags.PSObject.Properties) {
                    $map[$prop.Name] = [string]$prop.Value
                }
                $cfg.enabled_flags = $map
            }
        } catch {}
    }
    return $cfg
}

function Save-Config($cfg) {
    $json = $cfg | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($ConfigPath, $json, (New-Object System.Text.UTF8Encoding $false))
}

function Load-FlagsCache([bool]$forceRefresh = $false) {
    if ($forceRefresh -or -not (Test-Path $CachePath)) {
        & $PythonExe -s $HelperPy extract-flags $ComfyDir $CachePath | Out-Null
    }
    if (Test-Path $CachePath) {
        try {
            $items = Get-Content -Path $CachePath -Raw -Encoding UTF8 | ConvertFrom-Json
            return @($items)
        } catch {}
    }
    return @()
}

function Format-FlagSummary($enabledFlags) {
    if ($enabledFlags.Count -eq 0) { return "(no extra flags)" }
    $parts = foreach ($k in ($enabledFlags.Keys | Sort-Object)) {
        $v = [string]$enabledFlags[$k]
        if ([string]::IsNullOrWhiteSpace($v)) { $k } else { "$k $v" }
    }
    return ($parts -join " ")
}

function Show-FlagManager($cfg) {
    $flags = Load-FlagsCache $false

    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = "ComfyUI Flag Manager"
    if ($null -ne $script:AppIcon) { $dlg.Icon = $script:AppIcon }
    $dlg.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
    $dlg.Size = New-Object System.Drawing.Size((S 690), (S 600))
    $dlg.MinimumSize = New-Object System.Drawing.Size((S 560), (S 420))
    $dlg.StartPosition = "CenterParent"
    $dlg.BackColor = $script:Theme.Bg
    $dlg.ForeColor = $script:Theme.Text
    $dlg.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
    $dlg.Add_HandleCreated({
        [WinUiHelper]::SetDarkTitleBar($this.Handle, $script:IsDark)
        [WinUiHelper]::ApplyWindowIcon($this.Handle, $icoFile)
    })

    # Top bar: search, selected-only toggle, refresh, and live active flags preview
    $topPanel = New-Object System.Windows.Forms.Panel
    $topPanel.Dock = "Top"
    $topPanel.Height = S 92
    $topPanel.BackColor = $script:Theme.PanelBg

    $lblSearch = New-Object System.Windows.Forms.Label
    $lblSearch.Text = "Search:"
    $lblSearch.AutoSize = $true
    $lblSearch.Location = New-Object System.Drawing.Point((S 12), (S 13))
    $lblSearch.ForeColor = $script:Theme.Text

    $txtSearch = New-Object System.Windows.Forms.TextBox
    $txtSearch.Location = New-Object System.Drawing.Point((S 72), (S 10))
    $txtSearch.Size = New-Object System.Drawing.Size((S 295), (S 24))
    $txtSearch.Anchor = "Top,Left,Right"
    Style-Input $txtSearch

    $chkSelectedOnly = New-Object ThemedCheckBox
    $chkSelectedOnly.Text = "Selected only"
    $chkSelectedOnly.AutoSize = $true
    $chkSelectedOnly.Location = New-Object System.Drawing.Point((S 374), (S 12))
    $chkSelectedOnly.Anchor = "Top,Right"
    Style-CheckBox $chkSelectedOnly

    $btnRefresh = New-Object RoundedButton
    $btnRefresh.Text = "Refresh from ComfyUI"
    $btnRefresh.Location = New-Object System.Drawing.Point((S 495), (S 9))
    $btnRefresh.Size = New-Object System.Drawing.Size((S 165), (S 27))
    $btnRefresh.Anchor = "Top,Right"
    Style-Button $btnRefresh $false

    $lblActive = New-Object System.Windows.Forms.Label
    $lblActive.Location = New-Object System.Drawing.Point((S 12), (S 44))
    $lblActive.Size = New-Object System.Drawing.Size((S 648), (S 40))
    $lblActive.Anchor = "Top,Left,Right"
    $lblActive.ForeColor = $script:Theme.ActiveText
    $lblActive.Font = New-Object System.Drawing.Font("Consolas", 8.8)

    $topPanel.Controls.AddRange(@($lblSearch, $txtSearch, $chkSelectedOnly, $btnRefresh, $lblActive))

    # Bottom bar
    $botPanel = New-Object System.Windows.Forms.Panel
    $botPanel.Dock = "Bottom"
    $botPanel.Height = S 52
    $botPanel.BackColor = $script:Theme.PanelBg

    $btnReset = New-Object RoundedButton
    $btnReset.Text = "Reset Flags"
    $btnReset.Location = New-Object System.Drawing.Point((S 12), (S 11))
    $btnReset.Size = New-Object System.Drawing.Size((S 110), (S 30))
    Style-Button $btnReset $false

    $lblCuda = New-Object System.Windows.Forms.Label
    $lblCuda.Text = "CUDA:"
    $lblCuda.AutoSize = $true
    $lblCuda.Location = New-Object System.Drawing.Point((S 132), (S 17))
    $lblCuda.ForeColor = $script:Theme.MutedText

    $cmbCuda = New-Object System.Windows.Forms.ComboBox
    $cmbCuda.DropDownStyle = "DropDownList"
    $cmbCuda.Location = New-Object System.Drawing.Point((S 180), (S 13))
    $cmbCuda.Width = S 120
    Style-Input $cmbCuda
    foreach ($opt in @("Auto", "cu130", "cu128", "cu126", "cu124", "cu121", "cpu")) {
        [void]$cmbCuda.Items.Add($opt)
    }
    if ($cfg.cuda_version -and $cmbCuda.Items.Contains($cfg.cuda_version)) {
        $cmbCuda.SelectedItem = $cfg.cuda_version
    } else {
        $cmbCuda.SelectedItem = "Auto"
    }

    $btnClose = New-Object RoundedButton
    $btnClose.Text = "Close"
    $btnClose.Location = New-Object System.Drawing.Point((S 560), (S 11))
    $btnClose.Size = New-Object System.Drawing.Size((S 100), (S 30))
    $btnClose.Anchor = "Top,Right"
    $btnClose.DialogResult = [System.Windows.Forms.DialogResult]::OK
    Style-Button $btnClose $true

    $botPanel.Controls.AddRange(@($btnReset, $lblCuda, $cmbCuda, $btnClose))

    # Scrollable flag list
    $scroll = New-Object System.Windows.Forms.FlowLayoutPanel
    $scroll.Dock = "Fill"
    $scroll.FlowDirection = "TopDown"
    $scroll.WrapContents = $false
    $scroll.AutoScroll = $true
    $scroll.BackColor = $script:Theme.Bg
    $scroll.Padding = New-Object System.Windows.Forms.Padding((S 10), (S 8), (S 10), (S 8))
    $scroll.Add_HandleCreated({ [WinUiHelper]::SetDarkScrollbars($this.Handle, $script:IsDark) })

    $script:rowItems = @()
    $script:suppressAutoSave = $false
    $flagFont = New-Object System.Drawing.Font("Consolas", 9.5, [System.Drawing.FontStyle]::Bold)
    $helpFont = New-Object System.Drawing.Font("Segoe UI", 8.8)

    function Save-FlagManagerState {
        if ($script:suppressAutoSave) { return }
        $temp = @{}
        foreach ($item in $script:rowItems) {
            if ($item.CheckBox.Checked) {
                $v = if ($null -ne $item.InputCtrl) { $item.InputCtrl.Text.Trim() } else { "" }
                $temp[$item.Flag] = $v
            }
        }
        $cfg.enabled_flags = $temp
        $cfg.cuda_version  = [string]$cmbCuda.SelectedItem
        Save-Config $cfg
        $lblActive.Text = "Enabled ($($temp.Count)): " + (Format-FlagSummary $temp)
    }

    function Apply-Filter {
        $q = $txtSearch.Text.Trim().ToLower()
        $onlySel = $chkSelectedOnly.Checked
        $scroll.SuspendLayout()
        foreach ($item in $script:rowItems) {
            $matchText = ($q -eq "") -or ($item.Flag.ToLower().Contains($q)) -or ($item.Help.ToLower().Contains($q))
            $matchSel = (-not $onlySel) -or $item.CheckBox.Checked
            $item.Row.Visible = ($matchText -and $matchSel)
        }
        $scroll.ResumeLayout()
    }

    function Populate-Rows($flagList, $currentEnabled) {
        $script:suppressAutoSave = $true
        $scroll.SuspendLayout()
        $scroll.Controls.Clear()
        $script:rowItems = @()

        # Sort currently enabled flags to the top, then alphabetically
        $sortedFlags = $flagList | Sort-Object @{Expression = { -not $currentEnabled.ContainsKey($_.flag) }}, flag

        $rowW = S 625
        $helpMaxW = S 585

        foreach ($f in $sortedFlags) {
            $row = New-Object System.Windows.Forms.Panel
            $row.Width = $rowW
            $row.BackColor = $script:Theme.PanelBg
            $row.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, (S 6))

            $chk = New-Object ThemedCheckBox
            $chk.Text = $f.flag
            $chk.AutoSize = $true
            $chk.Location = New-Object System.Drawing.Point((S 8), (S 7))
            $chk.Font = $flagFont
            Style-CheckBox $chk
            $chk.Checked = $currentEnabled.ContainsKey($f.flag)
            $row.Controls.Add($chk)

            $topBottom = $chk.Location.Y + $chk.PreferredSize.Height

            $inputCtrl = $null
            if ($f.takes_value) {
                $existingVal = if ($currentEnabled.ContainsKey($f.flag)) { $currentEnabled[$f.flag] } else { "" }
                if ($f.choices -and $f.choices.Count -gt 0 -and -not $f.multi_value) {
                    $cmb = New-Object System.Windows.Forms.ComboBox
                    $cmb.DropDownStyle = "DropDownList"
                    $cmb.Location = New-Object System.Drawing.Point((S 280), (S 6))
                    $cmb.Width = S 330
                    Style-Input $cmb
                    if ($f.value_optional) { [void]$cmb.Items.Add("") }
                    foreach ($c in $f.choices) { [void]$cmb.Items.Add($c) }
                    if ($existingVal -and $cmb.Items.Contains($existingVal)) {
                        $cmb.SelectedItem = $existingVal
                    } elseif ($f.default -and $cmb.Items.Contains($f.default)) {
                        $cmb.SelectedItem = $f.default
                    } elseif ($cmb.Items.Count -gt 0) {
                        $cmb.SelectedIndex = 0
                    }
                    $cmb.Add_SelectedIndexChanged({ Save-FlagManagerState })
                    $inputCtrl = $cmb
                } else {
                    $tb = New-Object System.Windows.Forms.TextBox
                    $tb.Location = New-Object System.Drawing.Point((S 280), (S 6))
                    $tb.Width = S 330
                    Style-Input $tb
                    if ($existingVal) {
                        $tb.Text = $existingVal
                    } elseif (-not $f.value_optional -and $f.default) {
                        $tb.Text = $f.default
                    }
                    $tb.Add_TextChanged({ Save-FlagManagerState })
                    $inputCtrl = $tb
                }
                $inputCtrl.Enabled = $chk.Checked
                $chk.Tag = $inputCtrl
                $row.Controls.Add($inputCtrl)
                $ctrlBottom = $inputCtrl.Location.Y + $inputCtrl.PreferredSize.Height
                if ($ctrlBottom -gt $topBottom) { $topBottom = $ctrlBottom }
            }

            $chk.Add_CheckedChanged({
                param($s, $e)
                if ($null -ne $s.Tag) { $s.Tag.Enabled = $s.Checked }
                Save-FlagManagerState
                if ($chkSelectedOnly.Checked) { Apply-Filter }
            })

            if (-not [string]::IsNullOrWhiteSpace($f.help)) {
                $lblHelp = New-Object System.Windows.Forms.Label
                $lblHelp.Text = $f.help
                $lblHelp.Font = $helpFont
                $lblHelp.ForeColor = $script:Theme.MutedText
                $lblHelp.AutoSize = $true
                $lblHelp.MaximumSize = New-Object System.Drawing.Size($helpMaxW, 0)
                $lblHelp.Location = New-Object System.Drawing.Point((S 26), ($topBottom + (S 5)))
                $row.Controls.Add($lblHelp)
                $row.Height = $lblHelp.Location.Y + $lblHelp.PreferredHeight + (S 8)
            } else {
                $row.Height = $topBottom + (S 8)
            }

            $scroll.Controls.Add($row)
            $script:rowItems += [PSCustomObject]@{
                Flag      = $f.flag
                Help      = $f.help
                Row       = $row
                CheckBox  = $chk
                InputCtrl = $inputCtrl
            }
        }
        $scroll.ResumeLayout()
        $script:suppressAutoSave = $false
        Save-FlagManagerState
    }

    Populate-Rows $flags $cfg.enabled_flags

    $txtSearch.Add_TextChanged({ Apply-Filter })
    $chkSelectedOnly.Add_CheckedChanged({ Apply-Filter })
    $cmbCuda.Add_SelectedIndexChanged({ Save-FlagManagerState })

    $btnRefresh.Add_Click({
        $btnRefresh.Enabled = $false
        $btnRefresh.Text = "Refreshing..."
        [System.Windows.Forms.Application]::DoEvents()
        $freshFlags = Load-FlagsCache $true
        $tempMap = @{}
        foreach ($item in $script:rowItems) {
            if ($item.CheckBox.Checked) {
                $v = if ($null -ne $item.InputCtrl) { $item.InputCtrl.Text.Trim() } else { "" }
                $tempMap[$item.Flag] = $v
            }
        }
        Populate-Rows $freshFlags $tempMap
        $txtSearch.Text = ""
        $chkSelectedOnly.Checked = $false
        $btnRefresh.Text = "Refresh from ComfyUI"
        $btnRefresh.Enabled = $true
    })

    $btnReset.Add_Click({
        $defaults = @{
            "--windows-standalone-build" = ""
            "--fast"                     = ""
            "--enable-manager"           = ""
        }
        $script:suppressAutoSave = $true
        foreach ($item in $script:rowItems) {
            $item.CheckBox.Checked = $defaults.ContainsKey($item.Flag)
            if ($null -ne $item.InputCtrl -and $defaults.ContainsKey($item.Flag)) {
                $item.InputCtrl.Text = $defaults[$item.Flag]
            }
        }
        $script:suppressAutoSave = $false
        Save-FlagManagerState
    })

    $dlg.Add_FormClosing({ Save-FlagManagerState })
    $dlg.Controls.AddRange(@($scroll, $topPanel, $botPanel))
    $dlg.AcceptButton = $btnClose

    [void]$dlg.ShowDialog()
}

# =====================================================================
# Main Launcher Form
# =====================================================================
$config = Load-Config

$form = New-Object System.Windows.Forms.Form
$form.Text = "ComfyUI Launcher"
if ($null -ne $script:AppIcon) { $form.Icon = $script:AppIcon }
$form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None
$form.Size = New-Object System.Drawing.Size((S 400), (S 395))
$form.StartPosition = "CenterScreen"
$form.FormBorderStyle = "FixedDialog"
$form.MaximizeBox = $false
$form.BackColor = $script:Theme.Bg
$form.ForeColor = $script:Theme.Text
$form.Font = New-Object System.Drawing.Font("Segoe UI", 9.5)
$form.Add_HandleCreated({
    [WinUiHelper]::SetDarkTitleBar($this.Handle, $script:IsDark)
    [WinUiHelper]::ApplyWindowIcon($this.Handle, $icoFile)
})

# Branded header bar
$header = New-Object System.Windows.Forms.Panel
$header.Location = New-Object System.Drawing.Point(0, 0)
$header.Size = New-Object System.Drawing.Size((S 400), (S 54))
$header.BackColor = $script:Theme.PanelBg

$accentLine = New-Object System.Windows.Forms.Panel
$accentLine.Dock = "Bottom"
$accentLine.Height = S 2
$accentLine.BackColor = $script:Theme.Accent
$header.Controls.Add($accentLine)

$headerX = S 20
if ((Test-Path $pngIconFile) -or ($null -ne $script:AppIcon)) {
    $picIcon = New-Object System.Windows.Forms.PictureBox
    if (Test-Path $pngIconFile) {
        $picIcon.ImageLocation = $pngIconFile
    } else {
        $picIcon.Image = $script:AppIcon.ToBitmap()
    }
    $picIcon.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $picIcon.Location = New-Object System.Drawing.Point($headerX, (S 11))
    $picIcon.Size = New-Object System.Drawing.Size((S 30), (S 30))
    $picIcon.BackColor = [System.Drawing.Color]::Transparent
    $header.Controls.Add($picIcon)
    $headerX += S 38
}

$wordmarkFile = if ($script:IsDark) { Join-Path $AssetsDir "wordmark_yellow.png" } else { Join-Path $AssetsDir "wordmark_ink.png" }
if (Test-Path $wordmarkFile) {
    $picWord = New-Object System.Windows.Forms.PictureBox
    $picWord.ImageLocation = $wordmarkFile
    $picWord.SizeMode = [System.Windows.Forms.PictureBoxSizeMode]::Zoom
    $picWord.Location = New-Object System.Drawing.Point($headerX, (S 12))
    $picWord.Size = New-Object System.Drawing.Size((S 108), (S 30))
    $picWord.BackColor = [System.Drawing.Color]::Transparent
    $header.Controls.Add($picWord)
} else {
    $lblTitle = New-Object System.Windows.Forms.Label
    $lblTitle.Text = "ComfyUI Launcher"
    $lblTitle.AutoSize = $true
    $lblTitle.Location = New-Object System.Drawing.Point($headerX, (S 15))
    $lblTitle.Font = New-Object System.Drawing.Font("Segoe UI", 11.5, [System.Drawing.FontStyle]::Bold)
    $lblTitle.ForeColor = $script:Theme.Text
    $header.Controls.Add($lblTitle)
}

$btnLaunch = New-Object RoundedButton
$btnLaunch.Text = "Launch ComfyUI"
$btnLaunch.Location = New-Object System.Drawing.Point((S 24), (S 70))
$btnLaunch.Size = New-Object System.Drawing.Size((S 336), (S 42))
$btnLaunch.Font = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
Style-Button $btnLaunch $true

$btnUpdate = New-Object RoundedButton
$btnUpdate.Text = "Update && Launch"
$btnUpdate.Location = New-Object System.Drawing.Point((S 24), (S 120))
$btnUpdate.Size = New-Object System.Drawing.Size((S 336), (S 40))
Style-Button $btnUpdate $false

$btnFlags = New-Object RoundedButton
$btnFlags.Text = "Configure Flags..."
$btnFlags.Location = New-Object System.Drawing.Point((S 24), (S 168))
$btnFlags.Size = New-Object System.Drawing.Size((S 336), (S 32))
Style-Button $btnFlags $false

$lblFlags = New-Object System.Windows.Forms.Label
$lblFlags.Text = "Flags: " + (Format-FlagSummary $config.enabled_flags)
$lblFlags.Location = New-Object System.Drawing.Point((S 24), (S 208))
$lblFlags.Size = New-Object System.Drawing.Size((S 336), (S 42))
$lblFlags.ForeColor = $script:Theme.MutedText
$lblFlags.Font = New-Object System.Drawing.Font("Consolas", 8.5)

$chkClean = New-Object ThemedCheckBox
$chkClean.Text = "Clean temp && cache files before launch"
$chkClean.AutoSize = $true
$chkClean.Location = New-Object System.Drawing.Point((S 26), (S 260))
Style-CheckBox $chkClean
$chkClean.Checked = $config.clean_before_launch

$chkUpdateNodes = New-Object ThemedCheckBox
$chkUpdateNodes.Text = "Update custom nodes"
$chkUpdateNodes.AutoSize = $true
$chkUpdateNodes.Location = New-Object System.Drawing.Point((S 26), (S 288))
Style-CheckBox $chkUpdateNodes
$chkUpdateNodes.Checked = $config.update_custom_nodes

$chkUpdateDeps = New-Object ThemedCheckBox
$chkUpdateDeps.Text = "Update Python dependencies"
$chkUpdateDeps.AutoSize = $true
$chkUpdateDeps.Location = New-Object System.Drawing.Point((S 26), (S 316))
Style-CheckBox $chkUpdateDeps
$chkUpdateDeps.Checked = $config.update_python_deps

function Save-CurrentCheckboxes {
    $config.clean_before_launch = $chkClean.Checked
    $config.update_custom_nodes = $chkUpdateNodes.Checked
    $config.update_python_deps  = $chkUpdateDeps.Checked
    Save-Config $config
}

$chkClean.Add_CheckedChanged({ Save-CurrentCheckboxes })
$chkUpdateNodes.Add_CheckedChanged({ Save-CurrentCheckboxes })
$chkUpdateDeps.Add_CheckedChanged({ Save-CurrentCheckboxes })
$form.Add_FormClosing({ Save-CurrentCheckboxes })

$btnFlags.Add_Click({
    Save-CurrentCheckboxes
    Show-FlagManager $config
    $lblFlags.Text = "Flags: " + (Format-FlagSummary $config.enabled_flags)
})

$btnLaunch.Add_Click({
    Save-CurrentCheckboxes
    $form.Close()
    Start-ComfyConsole "ComfyUI" "python_embeded\python.exe -s ComfyUI_Launcher\launcher_helper.py launch . ComfyUI_Launcher\launcher_config.json ComfyUI_Launcher\flags_cache.json & pause"
})

$btnUpdate.Add_Click({
    Save-CurrentCheckboxes
    $argsList = @()
    if (-not $chkUpdateNodes.Checked) { $argsList += "--no-nodes" }
    if (-not $chkUpdateDeps.Checked)  { $argsList += "--no-deps" }
    $argsList += "--no-pause"
    $argStr = $argsList -join " "

    $form.Close()
    Start-ComfyConsole "ComfyUI - Updating..." "python_embeded\python.exe -s ComfyUI_Launcher\launcher_helper.py update-and-launch . ComfyUI_Launcher\launcher_config.json ComfyUI_Launcher\flags_cache.json ComfyUI_Launcher\update_everything.bat $argStr & pause"
})

$form.Controls.AddRange(@($header, $btnLaunch, $btnUpdate, $btnFlags, $lblFlags, $chkClean, $chkUpdateNodes, $chkUpdateDeps))
$form.AcceptButton = $btnLaunch
[void]$form.ShowDialog()