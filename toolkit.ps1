# =====================================================================
#  boltkit  -  install apps, tweak windows, tune performance, fix problems
#  Run: iwr -useb https://raw.githubusercontent.com/Betches-jr/boltkit/main/toolkit.ps1 | iex
# =====================================================================

$AppVersion = 'v1.8'
$AppName    = 'boltkit'

# Where the script is downloaded from when it is run with "| iex".
$ScriptUrl = 'https://raw.githubusercontent.com/Betches-jr/boltkit/main/toolkit.ps1'
$ScriptFile = $PSCommandPath

# ---------- Run as admin + STA (needed for the window) ----------
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$isAdmin   = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$isSta     = [Threading.Thread]::CurrentThread.ApartmentState -eq 'STA'
if ((-not $isAdmin -and -not $env:TOOLKIT_NOELEVATE) -or -not $isSta) {
    $local = Join-Path $env:TEMP 'win-toolkit.ps1'
    if ($PSCommandPath) { if ($PSCommandPath -ne $local) { Copy-Item $PSCommandPath $local -Force } }
    else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        (New-Object Net.WebClient).DownloadFile($ScriptUrl, $local)
    }
    if ($PSCommandPath -and -not $env:TOOLKIT_TIPS -and (Test-Path (Join-Path (Split-Path $PSCommandPath) 'tips'))) { $env:TOOLKIT_TIPS = Join-Path (Split-Path $PSCommandPath) 'tips' }
    if ($PSCommandPath -and -not $env:TOOLKIT_LANGFILE -and (Test-Path (Join-Path (Split-Path $PSCommandPath) 'lang.txt'))) { $env:TOOLKIT_LANGFILE = Join-Path (Split-Path $PSCommandPath) 'lang.txt' }
    $launch = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$local`""
    $verb = @{}; if (-not $env:TOOLKIT_NOELEVATE) { $verb.Verb = 'RunAs' }
    Start-Process powershell.exe -ArgumentList $launch @verb
    return
}

# ---------- read the hardware and the installed store apps in the background ----------
# These windows queries are slow, so they run on another thread while the window is built.
$PcScan = [PowerShell]::Create()
[void]$PcScan.AddScript({
function Get-PcInfo {
    $i = @{ Laptop = $false; Hw = @(); Usb = @{}; Text = '' }
    try {
        $ct = @((Get-CimInstance Win32_SystemEnclosure -ErrorAction Stop).ChassisTypes)
        $laptopTypes = 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32
        $desktopTypes = 3, 4, 5, 6, 7, 13, 15, 16, 17, 23, 24, 35, 36
        if ($ct | Where-Object { $_ -in $laptopTypes }) { $i.Laptop = $true }
        elseif (-not ($ct | Where-Object { $_ -in $desktopTypes })) { $i.Laptop = [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) }
    } catch {}
    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cpu.Manufacturer -match 'AMD') { $i.Hw += 'amdcpu' } elseif ($cpu.Manufacturer -match 'Intel') { $i.Hw += 'intelcpu' }
    $gpus = @(Get-CimInstance Win32_VideoController -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
    if ($gpus -match 'nvidia') { $i.Hw += 'nvidia' }
    if ($gpus -match 'amd|radeon') { $i.Hw += 'amdgpu' }
    if ($gpus -match 'intel') { $i.Hw += 'intelgpu' }
    if ($i.Hw -contains 'intelcpu' -or $i.Hw -contains 'intelgpu') { $i.Hw += 'intel' }
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue; $bb = Get-CimInstance Win32_BaseBoard -ErrorAction SilentlyContinue
    $maker = "$($cs.Manufacturer) $($bb.Manufacturer)"
    $ramB = (Get-CimInstance Win32_PhysicalMemory -ErrorAction SilentlyContinue | Measure-Object Capacity -Sum).Sum; if (-not $ramB) { $ramB = $cs.TotalPhysicalMemory }
    if ($ramB) { $i.Ram = "$([math]::Round($ramB / 1GB)) gb" }
    $i.Model = "$($cs.Model)".Trim(); $i.BoardName = "$($bb.Product)".Trim()
    $brands = [ordered]@{ asus = 'asus'; msi = 'micro-star|\bmsi\b'; gigabyte = 'gigabyte|aorus'; hp = '\bhp\b|hewlett'; lenovo = 'lenovo'; dell = 'dell|alienware' }
    foreach ($b in $brands.Keys) { if ($maker -match $brands[$b]) { $i.Hw += $b } }
    $disks = @(Get-CimInstance Win32_DiskDrive -ErrorAction SilentlyContinue | ForEach-Object { $_.Model })
    if ($disks -match 'samsung') { $i.Hw += 'samsungssd' }
    if ($disks -match '^CT\d|crucial') { $i.Hw += 'crucialssd' }
    # usb devices by maker id
    try {
        foreach ($d in Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'USB%' OR DeviceID LIKE 'HID%'" -ErrorAction Stop) {
            if ($d.DeviceID -match 'VID_([0-9A-F]{4})') { $i.Usb[$Matches[1]] = $true }
        }
    } catch {}
    $bits = @(if ($i.Laptop) { 'laptop' } else { 'desktop' })
    if ($cpu) { $i.Cpu = ($cpu.Name -replace '\(R\)|\(TM\)|CPU|Processor|\d+-Core', '' -replace '\s+', ' ').Trim().ToLower(); $bits += $i.Cpu }
    if ($gpus) { $i.Gpu = (($gpus | ForEach-Object { ($_ -replace '\(R\)|\(TM\)|NVIDIA |GeForce ', '' -replace '\s+', ' ').Trim().ToLower() }) -join ' + '); $bits += $i.Gpu }
    $found = @($brands.Keys | Where-Object { $i.Hw -contains $_ }); if ($found) { $bits += ($found -join ', ') }
    $i.Board = ((@($found) + "$($bb.Product)".ToLower()) | Where-Object { $_ }) -join ' '
    if ($i.Laptop -and $cs.Model) { $i.Board = "$(@($found) -join ' ') $("$($cs.Model)".ToLower())".Trim() }
    $i.Text = $bits -join '  /  '
    $i
}
@{
    Pc   = Get-PcInfo
    Pkgs = @(try { Get-AppxPackage -ErrorAction Stop | ForEach-Object { $_.Name } } catch {})
    Acc  = $(try { Get-LocalUser -Name $env:USERNAME -ErrorAction Stop | Select-Object Name, FullName, @{ n = 'PrincipalSource'; e = { "$($_.PrincipalSource)" } } } catch {})
}
})
$PcScanJob = $PcScan.BeginInvoke()
# The performance page needs every power plan value and two slow windows queries. They are read
# here, once, next to the window being built (powercfg used to run once per switch).
$PerfScan = [PowerShell]::Create()
[void]$PerfScan.AddScript({
    $r = @{ Plan = "$(& powercfg /getactivescheme)"; Pwr = @{}; MemComp = $null; Hvci = $false }
    $sub = $set = $null
    foreach ($l in & powercfg /qh SCHEME_CURRENT) {
        if ($l -match 'Subgroup GUID:\s*([0-9a-fA-F-]{36})') { $sub = $Matches[1].ToLower(); $set = $null }
        elseif ($l -match 'Power Setting GUID:\s*([0-9a-fA-F-]{36})') { $set = $Matches[1].ToLower() }
        elseif ($sub -and $set -and $l -match 'Current AC Power Setting Index:\s*0x([0-9a-fA-F]+)') { $r.Pwr["$sub|$set"] = [Convert]::ToInt64($Matches[1], 16) }
    }
    try { $r.MemComp = [bool](Get-MMAgent -ErrorAction Stop).MemoryCompression } catch {}
    try { $r.Hvci = @((Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop).SecurityServicesRunning) -contains 2 } catch {}
    $r
})
$PerfScanJob = $PerfScan.BeginInvoke()

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

# Windows build: 22000 and up is windows 11. Settings that need a newer build are hidden on older ones.
$WinBuild = [int]"0$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).CurrentBuildNumber)"
if ($env:TOOLKIT_BUILD) { $WinBuild = [int]$env:TOOLKIT_BUILD }   # for testing
$IsWin11 = $WinBuild -ge 22000
# name -> lowest build it works on
$MinBuild = @{
    'explorer home - remove' = 22000; 'explorer gallery - remove' = 22621; 'start account badges - disable' = 22621; 'recall - disable' = 26100
    'classic right-click menu' = 22000; 'end task on right-click' = 22631; 'taskbar icons centered' = 22000; 'taskbar widgets button' = 22000
    'start recommendations' = 22000; 'explorer compact view' = 22000; 'snap suggestions' = 22000
    'optimizations for windowed games' = 22000; 'show desktop button' = 22621; 'more pins in start' = 22621; 'snap layouts on maximize button' = 22000; 'sudo command' = 26100; 'terminal as default console' = 22000; 'print screen opens snipping tool' = 22000; 'hardware gpu scheduling' = 19041; 'variable refresh rate' = 18362
}
# The new start menu (pinned, recent, all apps on one page; 2025 and later) ignores these settings, so they are hidden there.
# It is recognised by its phone panel settings (Start\Companions), which the old start menu does not have.
$NewStart = $WinBuild -ge 26100 -and (Test-Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Start\Companions')
if ($env:TOOLKIT_NEWSTART) { $NewStart = $env:TOOLKIT_NEWSTART -eq '1' }   # for testing
$OldStartOnly = @('start recommendations', 'more pins in start')
function Test-Os($x) { (-not $MinBuild[$x.N] -or $WinBuild -ge $MinBuild[$x.N]) -and -not ($NewStart -and $OldStartOnly -contains $x.N) }

# Windows settings that only take effect through the system API (visual effects), plus a
# "settings changed" broadcast so open windows pick up registry changes right away.
if (-not ('TkWin' -as [type])) {
$wpfRefs = @([System.Windows.Window].Assembly.Location, [System.Windows.UIElement].Assembly.Location, [System.Windows.DependencyObject].Assembly.Location, [System.Windows.Markup.IQueryAmbient].Assembly.Location)
Add-Type -ReferencedAssemblies $wpfRefs -TypeDefinition @'
using System; using System.Collections.Generic; using System.ComponentModel; using System.Runtime.CompilerServices;
using System.Runtime.InteropServices; using System.Text; using System.Text.RegularExpressions;
using System.Windows; using System.Windows.Controls; using System.Windows.Media;
public static class TkWin {
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint u, ref int pv, uint f);
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfo")] static extern bool SpiPtr(uint a, uint u, IntPtr pv, uint f);
    [StructLayout(LayoutKind.Sequential)] struct AnimInfo { public uint cb; public int min; }
    [DllImport("user32.dll", EntryPoint = "SystemParametersInfo")] static extern bool SpiAnim(uint a, uint u, ref AnimInfo pv, uint f);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr h, uint m, UIntPtr w, string l, uint f, uint t, out UIntPtr r);
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);
    public static bool Get(uint a) { int v = 0; SystemParametersInfo(a, 0, ref v, 0); return v != 0; }
    public static void SetPv(uint a, bool on) { SpiPtr(a, 0, on ? (IntPtr)1 : IntPtr.Zero, 3); }
    public static void SetUi(uint a, bool on) { SpiPtr(a, on ? 1u : 0u, IntPtr.Zero, 3); }
    public static bool GetAnim() { var x = new AnimInfo(); x.cb = 8; SpiAnim(0x48, 8, ref x, 0); return x.min != 0; }
    public static void SetAnim(bool on) { var x = new AnimInfo(); x.cb = 8; x.min = on ? 1 : 0; SpiAnim(0x49, 8, ref x, 3); }
    public static void Broadcast(string area) { UIntPtr r; SendMessageTimeout((IntPtr)0xffff, 0x1A, UIntPtr.Zero, area, 2, 1000, out r); }
    // dark or light title bar (windows 10 2004 and newer)
    public static void TitleDark(IntPtr h, bool dark) { int v = dark ? 1 : 0; try { DwmSetWindowAttribute(h, 20, ref v, 4); } catch { } }
    // rounded corners (windows 11) and the size of the frame that windows hides off the screen when maximized
    public static void Round(IntPtr h) { int v = 2; try { DwmSetWindowAttribute(h, 33, ref v, 4); } catch { } }
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    public static int Frame() { return GetSystemMetrics(32) + GetSystemMetrics(92); }
}
// colors: light mode swaps each dark color for its light one. One color always gives the same brush,
// so changing the look only recolors these brushes and the window's tk colors (no restart).
public class TkBrush {
    public object ConvertFromString(string c) { return TkLook.Brush(c); }
}
public static class TkLook {
    static readonly Dictionary<string, string> Map = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
    public static bool Light;
    public static void SetColors(string pairs) {
        foreach (var p in pairs.Split(new[] { ' ', '\n', '\r', '\t' }, StringSplitOptions.RemoveEmptyEntries)) { var kv = p.Split('='); Map[kv[0]] = kv[1]; }
    }
    public static string Color(string c) { string m; return Light && c != null && Map.TryGetValue(c.Trim(), out m) ? m : c; }
    static readonly Regex Hex = new Regex("^#[0-9A-Fa-f]{6}(?:[0-9A-Fa-f]{2})?$");
    static readonly BrushConverter Conv = new BrushConverter();
    static readonly Dictionary<string, SolidColorBrush> Shared = new Dictionary<string, SolidColorBrush>(StringComparer.OrdinalIgnoreCase);
    static System.Windows.Media.Color ToColor(string c) { return (System.Windows.Media.Color)ColorConverter.ConvertFromString(Color(c)); }
    public static object Brush(string c) {
        if (c == null) return null;
        var k = c.Trim();
        if (!Hex.IsMatch(k)) return Conv.ConvertFromString(k);
        SolidColorBrush b;
        if (!Shared.TryGetValue(k, out b)) { b = new SolidColorBrush(ToColor(k)); Shared[k] = b; }
        return b;
    }
    // xaml: every color becomes a window resource (tk + hex) that the elements use as a DynamicResource
    static readonly List<string> XamlColors = new List<string>();
    static readonly Dictionary<string, string> KeyColors = new Dictionary<string, string>();
    public static string MapXaml(string x) {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        // named brushes (PanelBg, TileBg...): replaced when the look changes
        foreach (Match k in Regex.Matches(x, "x:Key=\"(\\w+)\" Color=\"(#[0-9A-Fa-f]{6})\"")) KeyColors[k.Groups[1].Value] = k.Groups[2].Value;
        x = Regex.Replace(x, "(\\s)([\\w.]+)=\"(#[0-9A-Fa-f]{6}(?:[0-9A-Fa-f]{2})?)\"", m => {
            string name = m.Groups[2].Value, c = m.Groups[3].Value.ToUpperInvariant();
            if (name == "Color") return m.Groups[1].Value + name + "=\"" + Color(c) + "\"";
            if (seen.Add(c)) XamlColors.Add(c);
            return m.Groups[1].Value + name + "=\"{DynamicResource tk" + c.Substring(1) + "}\"";
        });
        var sb = new StringBuilder();
        foreach (var c in XamlColors) sb.Append("<SolidColorBrush x:Key=\"tk").Append(c.Substring(1)).Append("\" Color=\"").Append(Color(c)).Append("\"/>");
        const string res = "<Window.Resources>";
        int i = x.IndexOf(res);
        return i < 0 ? x : x.Insert(i + res.Length, sb.ToString());
    }
    public static void ApplyLook(FrameworkElement root, bool light) {
        Light = light;
        foreach (var kv in Shared) { if (!kv.Value.IsFrozen) kv.Value.Color = ToColor(kv.Key); }
        foreach (var c in XamlColors) {
            string key = "tk" + c.Substring(1);
            var b = root.Resources[key] as SolidColorBrush;
            if (b != null && !b.IsFrozen) b.Color = ToColor(c); else root.Resources[key] = new SolidColorBrush(ToColor(c));
        }
        foreach (var kv in KeyColors) root.Resources[kv.Key] = new SolidColorBrush(ToColor(kv.Value));
    }

    // language: exact lines, plus lines with {0} parts that are filled in
    static readonly Dictionary<string, string> Words = new Dictionary<string, string>(StringComparer.Ordinal);
    static readonly Dictionary<string, string> Cache = new Dictionary<string, string>(StringComparer.Ordinal);
    static readonly List<string> TplOut = new List<string>();
    public static bool Track; public static readonly HashSet<string> Missed = new HashSet<string>();
    static Regex Tpl;
    // loads one language from lang.txt (en or no text: english, nothing translated)
    public static int Load(string text, string lang) {
        Words.Clear(); Cache.Clear(); TplOut.Clear(); Tpl = null; Missed.Clear();
        if (text == null || lang == "en") return 0;
        string en = null; var tpls = new List<KeyValuePair<string, string>>();
        foreach (var raw in text.Split('\n')) {
            var line = raw.TrimEnd('\r');
            if (line.StartsWith("en: ")) en = line.Substring(4);
            else if (en != null && line.StartsWith(lang + ": ")) {
                var tr = line.Substring(lang.Length + 2);
                if (Regex.IsMatch(en, "\\{\\d\\}")) tpls.Add(new KeyValuePair<string, string>(en, tr)); else Words[en] = tr;
                en = null;
            }
        }
        tpls.Sort((a, b) => Lit(b.Key) - Lit(a.Key));
        var sb = new StringBuilder("^(?:");
        for (int i = 0; i < tpls.Count; i++) {
            if (i > 0) sb.Append('|');
            sb.Append("(?<t").Append(i).Append('>');
            int pos = 0; var k = tpls[i].Key;
            foreach (Match m in Regex.Matches(k, "\\{(\\d)\\}")) {
                sb.Append(Regex.Escape(k.Substring(pos, m.Index - pos)));
                sb.Append("(?<t").Append(i).Append('_').Append(m.Groups[1].Value).Append(">.*?)");
                pos = m.Index + m.Length;
            }
            sb.Append(Regex.Escape(k.Substring(pos))).Append(')');
            TplOut.Add(tpls[i].Value);
        }
        sb.Append(")$");
        if (tpls.Count > 0) Tpl = new Regex(sb.ToString(), RegexOptions.Singleline | RegexOptions.CultureInvariant);
        return Words.Count + tpls.Count;
    }
    static int Lit(string k) { return Regex.Replace(k, "\\{\\d\\}", "").Length; }
    public static string Tr(string s) {
        if (string.IsNullOrEmpty(s) || (Words.Count == 0 && Tpl == null)) return s;
        string r; if (Cache.TryGetValue(s, out r)) return r;
        r = TrCore(s); if (Cache.Count < 50000) Cache[s] = r;
        return r;
    }
    static string TrCore(string s) {
        int a = 0, b = s.Length;
        while (a < b && char.IsWhiteSpace(s[a])) a++;
        while (b > a && char.IsWhiteSpace(s[b - 1])) b--;
        if (a == b) return s;
        string core = s.Substring(a, b - a), w;
        if (Words.TryGetValue(core, out w)) return s.Substring(0, a) + w + s.Substring(b);
        if (Tpl != null) {
            var m = Tpl.Match(core);
            if (m.Success) {
                for (int i = 0; i < TplOut.Count; i++) {
                    if (!m.Groups["t" + i].Success) continue;
                    string o = TplOut[i];
                    for (int n = 0; n < 10; n++) {
                        var g = m.Groups["t" + i + "_" + n];
                        if (!g.Success) continue;
                        string v = g.Value, vw;
                        if (Words.TryGetValue(v.Trim(), out vw)) v = vw;
                        o = o.Replace("{" + n + "}", v);
                    }
                    return s.Substring(0, a) + o + s.Substring(b);
                }
            }
        }
        if (Track && core.IndexOf('\n') < 0 && Regex.IsMatch(core, "[a-z]{3}")) Missed.Add(core);
        if (core.IndexOf('\n') >= 0) {
            var parts = core.Split('\n'); bool changed = false;
            for (int i = 0; i < parts.Length; i++) { var p = TrCore(parts[i]); if (p != parts[i]) { parts[i] = p; changed = true; } }
            if (changed) return s.Substring(0, a) + string.Join("\n", parts) + s.Substring(b);
        }
        return s;
    }
    // every text on screen goes through Tr when it shows up and when it changes. Each one keeps its
    // english text, so Relang can translate everything again when the language changes.
    class Src { public string En; public bool Skip; }
    static readonly ConditionalWeakTable<TextBlock, Src> Seen = new ConditionalWeakTable<TextBlock, Src>();
    static readonly List<WeakReference> All = new List<WeakReference>();
    static DependencyPropertyDescriptor Dpd;
    static bool busy, hooked;
    public static void Hook() {
        if (hooked) return; hooked = true;
        Dpd = DependencyPropertyDescriptor.FromProperty(TextBlock.TextProperty, typeof(TextBlock));
        // Loaded is skipped for elements without their own handler; SizeChanged reaches every text when it is first laid out
        EventManager.RegisterClassHandler(typeof(TextBlock), FrameworkElement.SizeChangedEvent, new SizeChangedEventHandler(OnSized), true);
    }
    static Src Watch(TextBlock tb) {
        Src s; if (Seen.TryGetValue(tb, out s)) return s;
        s = new Src(); s.En = tb.Text; Seen.Add(tb, s); All.Add(new WeakReference(tb));
        Dpd.AddValueChanged(tb, OnChanged);
        return s;
    }
    static void OnSized(object o, SizeChangedEventArgs e) {
        var tb = o as TextBlock; if (tb == null) return;
        var s = Watch(tb); if (!s.Skip) Fix(tb, s);
    }
    static void OnChanged(object o, EventArgs e) {
        if (busy) return;
        var tb = o as TextBlock; Src s;
        if (tb == null || !Seen.TryGetValue(tb, out s) || s.Skip) return;
        s.En = tb.Text; Fix(tb, s);
    }
    static void Fix(TextBlock tb, Src s) {
        string r = Tr(s.En);
        if (r == null || r == tb.Text) return;
        busy = true; try { tb.SetCurrentValue(TextBlock.TextProperty, r); } finally { busy = false; }
    }
    // a text the hook leaves alone (its parts are translated by Label)
    public static void NoTr(TextBlock tb) { if (hooked) Watch(tb).Skip = true; }
    // a piece of text in the console
    static readonly List<KeyValuePair<WeakReference, string>> Runs = new List<KeyValuePair<WeakReference, string>>();
    public static System.Windows.Documents.Run Run(string en) {
        var r = new System.Windows.Documents.Run(Tr(en));
        Runs.Add(new KeyValuePair<WeakReference, string>(new WeakReference(r), en));
        return r;
    }
    // a name with something before it (a dot) and after it (the "i"). The last word and the "i" stay
    // on one line, so the "i" never ends up alone on a line when the name wraps.
    class LabelRef { public WeakReference Head, Word; public string En; }
    static readonly List<LabelRef> Labels = new List<LabelRef>();
    public static void Label(TextBlock tb, string en, UIElement before, UIElement after) {
        NoTr(tb); tb.Inlines.Clear();
        if (before != null) { var bc = new System.Windows.Documents.InlineUIContainer(before); bc.BaselineAlignment = BaselineAlignment.Center; tb.Inlines.Add(bc); }
        var head = new System.Windows.Documents.Run();
        var word = new TextBlock(); word.VerticalAlignment = VerticalAlignment.Center; NoTr(word);
        var sp = new StackPanel(); sp.Orientation = Orientation.Horizontal; sp.Children.Add(word);
        if (after != null) sp.Children.Add(after);
        var iu = new System.Windows.Documents.InlineUIContainer(sp); iu.BaselineAlignment = BaselineAlignment.Center;
        tb.Inlines.Add(head); tb.Inlines.Add(iu);
        var l = new LabelRef(); l.Head = new WeakReference(head); l.Word = new WeakReference(word); l.En = en;
        SetLabel(l, head, word); Labels.Add(l);
    }
    static void SetLabel(LabelRef l, System.Windows.Documents.Run head, TextBlock word) {
        string t = (Tr(l.En) ?? "").TrimEnd(); int i = t.LastIndexOf(' ');
        head.Text = i < 0 ? "" : t.Substring(0, i + 1);
        word.Text = i < 0 ? t : t.Substring(i + 1);
    }
    // the language changed: translate every text again from its english
    public static void Relang() {
        All.RemoveAll(w => !w.IsAlive);
        foreach (var w in All.ToArray()) {
            var tb = w.Target as TextBlock; Src s;
            if (tb != null && Seen.TryGetValue(tb, out s) && !s.Skip) Fix(tb, s);
        }
        Runs.RemoveAll(p => !p.Key.IsAlive);
        foreach (var p in Runs) { var r = p.Key.Target as System.Windows.Documents.Run; if (r != null) r.Text = Tr(p.Value); }
        Labels.RemoveAll(l => !l.Head.IsAlive || !l.Word.IsAlive);
        foreach (var l in Labels) {
            var h = l.Head.Target as System.Windows.Documents.Run; var w = l.Word.Target as TextBlock;
            if (h != null && w != null) SetLabel(l, h, w);
        }
    }
}
'@
}

# ---------- look (dark / light / windows) and language, saved per user. Both change while the app runs. ----------
$SetKey = 'HKCU:\Software\win-toolkit'
$saved0 = Get-ItemProperty $SetKey -ErrorAction SilentlyContinue
$Theme = if ($env:TOOLKIT_THEME) { $env:TOOLKIT_THEME } elseif ($saved0.Theme) { $saved0.Theme } else { 'dark' }   # TOOLKIT_THEME / TOOLKIT_LANG: for testing
$Lang  = if ($env:TOOLKIT_LANG) { $env:TOOLKIT_LANG } elseif ($saved0.Lang) { $saved0.Lang } else { 'en' }
if ('dark', 'light', 'windows' -notcontains $Theme) { $Theme = 'dark' }
if ('en', 'es', 'fr', 'ar' -notcontains $Lang) { $Lang = 'en' }
function Test-Light([string]$T) { $T -eq 'light' -or ($T -eq 'windows' -and (Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue).AppsUseLightTheme -eq 1) }
# dark color = light color. #010101 is text on the blue accent (white in light mode), #FEFEFE stays white in both.
[TkLook]::SetColors(@"
#000000=#EDEDED #0A0A0A=#F7F7F7 #0D0D0D=#FFFFFF #141414=#FFFFFF #151515=#FFFFFF #161616=#E4E4E4 #191919=#E6E6E6 #1A1A1A=#E6E6E6
#1E1E1E=#DADADA #222222=#DDDDDD #232323=#E4E4E4 #262626=#D6D6D6 #2A2A2A=#D2D2D2 #2E2E2E=#D0D0D0 #333333=#CCCCCC #383838=#C2C2C2
#3A3A3A=#BDBDBD #444444=#B4B4B4 #5A5A5A=#9A9A9A #6E6E6E=#7A7A7A #7A7A7A=#6E6E6E #8A8A8A=#626262 #9A9A9A=#575757 #A8A8A8=#5C5C5C
#C9C9C9=#3D3D3D #E1E1E1=#1F1F1F #FFFFFF=#111111 #FFFFFFFF=#FF111111 #010101=#FFFFFF
#5B8CFF=#2F6BEB #7FA6FF=#4F84F0 #8FB0FF=#2A5FD6 #A9C1FF=#2350B5 #AFC4FF=#2350B5 #5577A0FF=#552F6BEB
#1C2233=#E3EBFF #18203A=#DCE6FF #1A2B4D=#DCE6FF #2F4F8F=#9DB6F0 #1E3566=#DCE6FF #27447F=#C9D8FF
#2A1215=#FDE8EA #3B171C=#FAD3D7 #B8323E=#D94452 #FF5C69=#C42B3A #FF8A94=#C42B3A #FF9AA2=#C42B3A #FFB3BA=#C42B3A #55FF7A85=#55C42B3A #FF6B78=#C42B3A
#4ADE80=#15803D #9BE7B0=#15803D #12301E=#DCFCE7 #2E7A4A=#86C99A
#F5A524=#B45309 #F5C04A=#A16207 #2A2210=#FEF3C7 #6B5418=#E0B860
#181818=#FFFFFF #171717=#D9D9D9 #212121=#F4F7FF #202020=#AFC3F2 #252525=#EAF0FF
"@)
[TkLook]::Light = Test-Light $Theme
# lang.txt has every language: next to the script, or from the same place on github (kept in temp for when there is no internet).
# Read once, the first time a language other than english is needed.
$LangText = $null
function Get-LangText {
    if ($script:LangText) { return $script:LangText }
    $lt = $null
    $lf = if ($env:TOOLKIT_LANGFILE) { $env:TOOLKIT_LANGFILE } elseif ($PSScriptRoot) { Join-Path $PSScriptRoot 'lang.txt' }
    if ($lf -and (Test-Path $lf)) { $lt = [IO.File]::ReadAllText($lf, [Text.Encoding]::UTF8) }
    else {
        $lc = Join-Path $env:TEMP 'boltkit-lang.txt'
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $rq = [Net.WebRequest]::Create(($ScriptUrl -replace '[^/]+$', 'lang.txt')); $rq.Timeout = 6000
            $rd = New-Object IO.StreamReader($rq.GetResponse().GetResponseStream(), [Text.Encoding]::UTF8); $lt = $rd.ReadToEnd(); $rd.Close()
            [IO.File]::WriteAllText($lc, $lt, (New-Object Text.UTF8Encoding $false))
        } catch { if (Test-Path $lc) { $lt = [IO.File]::ReadAllText($lc, [Text.Encoding]::UTF8) } }
    }
    $script:LangText = $lt
    $lt
}
[TkLook]::Hook()
if ($env:TOOLKIT_LANGMISS) { [TkLook]::Track = $true }   # for testing
if ($Lang -ne 'en') { $lt = Get-LangText; if (-not ($lt -and [TkLook]::Load($lt, $Lang) -gt 0)) { $Lang = 'en' } }


# Registry helpers, used here and inside background tasks.
$RegHelpers = @'
function Get-Reg($Path, $Name, $Default) {
    if ("$Path" -match '^(HKCU|HKLM):\\?(.*)$') {
        try {
            $root = if ($Matches[1] -eq 'HKCU') { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine }
            $k = $root.OpenSubKey($Matches[2]); if (-not $k) { return $Default }
            try { $v = $k.GetValue($Name) } finally { $k.Close() }
            if ($null -eq $v) { $Default } else { $v }
        } catch { $Default }
        return
    }
    try { $v = (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name; if ($null -eq $v) { $Default } else { $v } } catch { $Default }
}
# Before the toolkit changes anything, it saves how it was (only the first time), so
# "undo all changes" can put it back. The list is kept in HKLM, where only admins can write.
$JournalKey = 'HKLM:\SOFTWARE\win-toolkit'
function Get-Journal {
    $j = [ordered]@{}
    try {
        $raw = (Get-ItemProperty -LiteralPath $JournalKey -Name Changes -ErrorAction Stop).Changes
        $o = $raw | ConvertFrom-Json
        foreach ($p in $o.PSObject.Properties) { $j[$p.Name] = $p.Value }
    } catch {}
    $j
}
function Save-Original([string]$Key, [hashtable]$Entry) {
    try {
        $m = New-Object Threading.Mutex($false, 'Local\win-toolkit-journal')
        [void]$m.WaitOne()
        try {
            $j = Get-Journal
            if (-not $j.Contains($Key)) {
                $Entry.Time = (Get-Date).ToString('yyyy-MM-dd HH:mm')
                if ($global:TkSrc -and -not $Entry.Src) { $Entry.Src = "$global:TkSrc" }
                $j[$Key] = $Entry
                if (-not (Test-Path -LiteralPath $JournalKey)) { New-Item -Path $JournalKey -Force | Out-Null }
                Set-ItemProperty -LiteralPath $JournalKey -Name Changes -Value (ConvertTo-Json $j -Depth 6 -Compress) -Type String
            }
        } finally { $m.ReleaseMutex(); $m.Dispose() }
    } catch {}
}
function Save-RegOriginal($Path, $Name) {
    $e = @{ Kind = 'reg'; Path = "$Path"; Name = "$Name"; Exists = $false }
    try {
        $k = Get-Item -LiteralPath $Path -ErrorAction Stop
        if (@($k.GetValueNames()) -contains $Name) {
            $e.Exists = $true; $e.Type = "$($k.GetValueKind($Name))"
            $e.Value = $k.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
        }
    } catch {}
    Save-Original "reg|$Path|$Name" $e
}
function Save-SvcOriginal([string]$Name) {
    $k = "HKLM:\SYSTEM\CurrentControlSet\Services\$Name"
    if (-not (Test-Path -LiteralPath $k)) { return }
    Save-Original "svc|$Name" @{ Kind = 'svc'; Name = $Name; Start = [int](Get-Reg $k Start 3); Delayed = [int](Get-Reg $k DelayedAutostart 0) }
}
# Op = one of the fixed undo steps in the restore code (never a command line).
function Save-OpOriginal([string]$Op, [string]$Label, $Value) { Save-Original "op|$Op" @{ Kind = 'op'; Op = $Op; N = $Label; Value = $Value } }
function Get-ActivePlan { ("$(& powercfg /getactivescheme)" -replace '.*GUID:\s*([0-9a-fA-F-]{36}).*', '$1').Trim() }

function Set-Reg($Path, $Name, $Value, $Type = 'DWord') {
    Save-RegOriginal $Path $Name
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    Set-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -Type $Type -ErrorAction Stop
}
function Remove-Reg($Path, $Name) { Save-RegOriginal $Path $Name; Remove-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue }
'@
. ([scriptblock]::Create($RegHelpers))

$AdvKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
$DeskIcons = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\HideDesktopIcons\NewStartPanel'
$Pers   = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'

# =====================================================================
#  DATA: APPS   N = name, Id = winget id, W = website (for the icon), D = tooltip
# =====================================================================
$AppGroups = [ordered]@{
    'browsers' = @(
        @{ N = 'brave';       Id = 'Brave.Brave';           W = 'brave.com' }
        @{ N = 'firefox';     Id = 'Mozilla.Firefox';       W = 'firefox.com' }
        @{ N = 'chrome';      Id = 'Google.Chrome';         W = 'google.com/chrome' }
        @{ N = 'edge';        Id = 'Microsoft.Edge';        W = 'microsoft.com/edge' }
        @{ N = 'vivaldi';     Id = 'Vivaldi.Vivaldi';       W = 'vivaldi.com' }
        @{ N = 'opera gx';    Id = 'Opera.OperaGX';         W = 'opera.com' }
        @{ N = 'librewolf';   Id = 'LibreWolf.LibreWolf';   W = 'librewolf.net' }
        @{ N = 'zen browser'; Id = 'Zen-Team.Zen-Browser';  W = 'zen-browser.app' }
        @{ N = 'tor browser'; Id = 'TorProject.TorBrowser'; W = 'torproject.org' }
        @{ N = 'waterfox';    Id = 'Waterfox.Waterfox';     W = 'waterfox.net' }
        @{ N = 'floorp';      Id = 'Ablaze.Floorp';         W = 'floorp.app' }
        @{ N = 'arc';         Id = 'TheBrowserCompany.Arc'; W = 'arc.net' }
    )
    'chat' = @(
        @{ N = 'discord';     Id = 'Discord.Discord';                  W = 'discord.com' }
        @{ N = 'vesktop';     Id = 'Vencord.Vesktop';                  W = 'vencord.dev'; D = 'discord with vencord mods built in.' }
        @{ N = 'telegram';    Id = 'Telegram.TelegramDesktop';         W = 'telegram.org' }
        @{ N = 'signal';      Id = 'OpenWhisperSystems.Signal';        W = 'signal.org' }
        @{ N = 'element';     Id = 'Element.Element';                  W = 'element.io' }
        @{ N = 'slack';       Id = 'SlackTechnologies.Slack';          W = 'slack.com' }
        @{ N = 'teams';       Id = 'Microsoft.Teams';                  W = 'teams.microsoft.com' }
        @{ N = 'zoom';        Id = 'Zoom.Zoom';                        W = 'zoom.us' }
        @{ N = 'teamspeak';   Id = 'TeamSpeakSystems.TeamSpeakClient'; W = 'teamspeak.com' }
        @{ N = 'thunderbird'; Id = 'Mozilla.Thunderbird';              W = 'thunderbird.net' }
        @{ N = 'viber';       Id = 'Rakuten.Viber';                    W = 'viber.com' }
    )
    'games' = @(
        @{ N = 'steam';              Id = 'Valve.Steam';                              W = 'store.steampowered.com' }
        @{ N = 'epic games';         Id = 'EpicGames.EpicGamesLauncher';              W = 'epicgames.com' }
        @{ N = 'gog galaxy';         Id = 'GOG.Galaxy';                               W = 'gog.com' }
        @{ N = 'ea app';             Id = 'ElectronicArts.EADesktop';                 W = 'ea.com' }
        @{ N = 'ubisoft connect';    Id = 'Ubisoft.Connect';                          W = 'ubisoft.com' }
        @{ N = 'battle.net';         Id = 'Blizzard.BattleNet';                       W = 'battle.net' }
        @{ N = 'minecraft launcher'; Id = 'Mojang.MinecraftLauncher';                 W = 'minecraft.net' }
        @{ N = 'prism launcher';     Id = 'PrismLauncher.PrismLauncher';              W = 'prismlauncher.org'; D = 'minecraft launcher for modpacks.' }
        @{ N = 'roblox';             Id = 'Roblox.Roblox';                            W = 'roblox.com' }
        @{ N = 'heroic';             Id = 'HeroicGamesLauncher.HeroicGamesLauncher';  W = 'heroicgameslauncher.com'; D = 'epic, gog and amazon games in one launcher.' }
        @{ N = 'playnite';           Id = 'Playnite.Playnite';                        W = 'playnite.link'; D = 'all your game libraries in one place.' }
        @{ N = 'itch.io';            Id = 'ItchIo.Itch';                              W = 'itch.io' }
        @{ N = 'geforce now';        Id = 'Nvidia.GeForceNow';                        W = 'nvidia.com/geforce-now'; D = 'play your games from nvidia''s cloud.' }
        @{ N = 'parsec';             Id = 'Parsec.Parsec';                            W = 'parsec.app'; D = 'play games on another pc over the internet.' }
        @{ N = 'moonlight';          Id = 'MoonlightGameStreamingProject.Moonlight';  W = 'moonlight-stream.org'; D = 'stream games from your pc to another device.' }
        @{ N = 'sunshine';           Id = 'LizardByte.Sunshine';                      W = 'lizardbyte.dev'; D = 'game stream host for moonlight.' }
    )
    'coding' = @(
        @{ N = 'vs code';            Id = 'Microsoft.VisualStudioCode';             W = 'code.visualstudio.com' }
        @{ N = 'cursor';             Id = 'Anysphere.Cursor';                       W = 'cursor.com' }
        @{ N = 'visual studio 2022'; Id = 'Microsoft.VisualStudio.2022.Community';  W = 'visualstudio.microsoft.com' }
        @{ N = 'sublime text';       Id = 'SublimeHQ.SublimeText.4';                W = 'sublimetext.com' }
        @{ N = 'notepad++';          Id = 'Notepad++.Notepad++';                    W = 'notepad-plus-plus.org' }
        @{ N = 'jetbrains toolbox';  Id = 'JetBrains.Toolbox';                      W = 'jetbrains.com' }
        @{ N = 'git';                Id = 'Git.Git';                                W = 'git-scm.com' }
        @{ N = 'github desktop';     Id = 'GitHub.GitHubDesktop';                   W = 'desktop.github.com' }
        @{ N = 'node.js lts';        Id = 'OpenJS.NodeJS.LTS';                      W = 'nodejs.org' }
        @{ N = 'python 3.13';        Id = 'Python.Python.3.13';                     W = 'python.org' }
        @{ N = 'java 21';            Id = 'EclipseAdoptium.Temurin.21.JDK';         W = 'adoptium.net' }
        @{ N = 'go';                 Id = 'GoLang.Go';                              W = 'go.dev' }
        @{ N = 'rust';               Id = 'Rustlang.Rustup';                        W = 'rust-lang.org' }
        @{ N = 'powershell 7';       Id = 'Microsoft.PowerShell' }
        @{ N = 'windows terminal';   Id = 'Microsoft.WindowsTerminal' }
        @{ N = 'docker desktop';     Id = 'Docker.DockerDesktop';                   W = 'docker.com' }
        @{ N = 'postman';            Id = 'Postman.Postman';                        W = 'postman.com' }
        @{ N = 'winscp';             Id = 'WinSCP.WinSCP';                          W = 'winscp.net' }
        @{ N = 'putty';              Id = 'PuTTY.PuTTY';                            W = 'putty.org' }
        @{ N = 'zed';                Id = 'ZedIndustries.Zed';                      W = 'zed.dev' }
        @{ N = 'neovim';             Id = 'Neovim.Neovim';                          W = 'neovim.io' }
        @{ N = 'android studio';     Id = 'Google.AndroidStudio';                   W = 'developer.android.com' }
        @{ N = '.net sdk 8';         Id = 'Microsoft.DotNet.SDK.8';                 W = 'dotnet.microsoft.com' }
        @{ N = 'bun';                Id = 'Oven-sh.Bun';                            W = 'bun.sh' }
        @{ N = 'wsl';                Id = 'Microsoft.WSL';                          W = 'learn.microsoft.com/windows/wsl'; D = 'linux inside windows. needs a restart.' }
        @{ N = 'bruno';              Id = 'Bruno.Bruno';                            W = 'usebruno.com'; D = 'api client, like postman, works offline.' }
        @{ N = 'heidisql';           Id = 'HeidiSQL.HeidiSQL';                      W = 'heidisql.com' }
        @{ N = 'dbeaver';            Id = 'DBeaver.DBeaver.Community';              W = 'dbeaver.io' }
    )
    'ai' = @(
        @{ N = 'chatgpt';            Id = 'OpenAI.ChatGPT';                         W = 'chatgpt.com';      D = 'the chatgpt app by openai.' }
        @{ N = 'claude';             Id = 'Anthropic.Claude';                       W = 'claude.ai';        D = 'the claude app by anthropic.' }
        @{ N = 'gemini';             Id = 'Google.GeminiDesktop';                   W = 'gemini.google.com'; D = 'the gemini app by google.' }
        @{ N = 'claude code';        Id = 'Anthropic.ClaudeCode';                   W = 'claude.ai';        D = 'claude in the terminal: writes and changes code for you.' }
        @{ N = 'codex cli';          Id = 'OpenAI.Codex';                           W = 'openai.com';       D = 'openai coding helper in the terminal.' }
        @{ N = 'ollama';             Id = 'Ollama.Ollama';                          W = 'ollama.com';       D = 'runs ai models on your own pc, no internet needed.' }
        @{ N = 'lm studio';          Id = 'ElementLabs.LMStudio';                   W = 'lmstudio.ai';      D = 'download ai models and chat with them offline.' }
        @{ N = 'jan';                Id = 'Jan.Jan';                                W = 'jan.ai';           D = 'a chatgpt-like app where the models run on your pc.' }
        @{ N = 'gpt4all';            Id = 'nomic.gpt4all';                          W = 'nomic.ai';         D = 'local ai chat that also runs without a strong graphics card.' }
        @{ N = 'msty';               Id = 'CloudStack.Msty';                        W = 'msty.app';         D = 'one app for local models and online ai services.' }
        @{ N = 'cherry studio';      Id = 'kangfenmao.CherryStudio';                W = 'cherry-ai.com';    D = 'one app for many ai services and local models.' }
        @{ N = 'chatbox';            Id = 'Bin-Huang.Chatbox';                      W = 'chatboxai.app';    D = 'a simple chat app for your own ai keys and local models.' }
        @{ N = 'comfyui';            Id = 'Comfy.ComfyUI-Desktop';                  W = 'comfy.org';        D = 'make images and videos with ai models on your pc. needs a strong graphics card.' }
        @{ N = 'pinokio';            Id = 'pinokiocomputer.pinokio';                W = 'pinokio.co';       D = 'installs local ai tools with one click.' }
        @{ N = 'upscayl';            Id = 'Upscayl.Upscayl';                        W = 'upscayl.org';      D = 'makes pictures bigger and sharper with ai.' }
        @{ N = 'kiro';               Id = 'Amazon.Kiro';                            W = 'kiro.dev';         D = 'code editor with an ai helper, by amazon.' }
        @{ N = 'trae';               Id = 'ByteDance.Trae';                         W = 'trae.ai';          D = 'code editor with an ai helper.' }
    )
    'media' = @(
        @{ N = 'vlc';         Id = 'VideoLAN.VLC';                         W = 'videolan.org' }
        @{ N = 'spotify';     Id = 'Spotify.Spotify';                      W = 'spotify.com' }
        @{ N = 'itunes';      Id = 'Apple.iTunes';                         W = 'apple.com/itunes' }
        @{ N = 'foobar2000';  Id = 'PeterPawlowski.foobar2000';            W = 'foobar2000.org' }
        @{ N = 'k-lite codecs'; Id = 'CodecGuide.K-LiteCodecPack.Standard'; W = 'codecguide.com'; D = 'plays almost any video file.' }
        @{ N = 'plex';        Id = 'Plex.Plex';                            W = 'plex.tv' }
        @{ N = 'stremio';     Id = 'Stremio.Stremio';                      W = 'stremio.com' }
        @{ N = 'obs studio';  Id = 'OBSProject.OBSStudio';                 W = 'obsproject.com' }
        @{ N = 'handbrake';   Id = 'HandBrake.HandBrake';                  W = 'handbrake.fr' }
        @{ N = 'audacity';    Id = 'Audacity.Audacity';                    W = 'audacityteam.org' }
        @{ N = 'kdenlive';    Id = 'KDE.Kdenlive';                         W = 'kdenlive.org' }
        @{ N = 'shotcut';     Id = 'Meltytech.Shotcut';                    W = 'shotcut.org' }
        @{ N = 'mpc-hc';      Id = 'clsid2.mpc-hc';                        W = 'github.com/clsid2/mpc-hc'; D = 'light video player.' }
        @{ N = 'jellyfin';    Id = 'Jellyfin.JellyfinMediaPlayer';         W = 'jellyfin.org' }
        @{ N = 'yt-dlp';      Id = 'yt-dlp.yt-dlp';                        W = 'github.com/yt-dlp'; D = 'download videos from the command line.' }
    )
    'design' = @(
        @{ N = 'blender';        Id = 'BlenderFoundation.Blender'; W = 'blender.org' }
        @{ N = 'krita';          Id = 'KDE.Krita';                 W = 'krita.org' }
        @{ N = 'gimp';           Id = 'GIMP.GIMP';                 W = 'gimp.org' }
        @{ N = 'inkscape';       Id = 'Inkscape.Inkscape';         W = 'inkscape.org' }
        @{ N = 'paint.net';      Id = 'dotPDN.PaintDotNet';        W = 'getpaint.net' }
        @{ N = 'figma';          Id = 'Figma.Figma';               W = 'figma.com' }
        @{ N = 'blockbench';     Id = 'JannisX11.Blockbench';      W = 'blockbench.net' }
        @{ N = 'ultimaker cura'; Id = 'Ultimaker.Cura';            W = 'ultimaker.com' }
        @{ N = 'darktable';      Id = 'darktable.darktable';       W = 'darktable.org'; D = 'photo editor for raw files.' }
    )
    'documents' = @(
        @{ N = 'libreoffice';  Id = 'TheDocumentFoundation.LibreOffice'; W = 'libreoffice.org' }
        @{ N = 'onlyoffice';   Id = 'ONLYOFFICE.DesktopEditors';         W = 'onlyoffice.com' }
        @{ N = 'obsidian';     Id = 'Obsidian.Obsidian';                 W = 'obsidian.md' }
        @{ N = 'notion';       Id = 'Notion.Notion';                     W = 'notion.so' }
        @{ N = 'adobe reader'; Id = 'Adobe.Acrobat.Reader.64-bit';       W = 'adobe.com/acrobat' }
        @{ N = 'sumatra pdf';  Id = 'SumatraPDF.SumatraPDF';             W = 'sumatrapdfreader.org' }
        @{ N = 'pdf24';        Id = 'geeksoftwareGmbH.PDF24Creator';     W = 'pdf24.org'; D = 'merge, split, compress and convert pdfs.' }
        @{ N = 'joplin';       Id = 'Joplin.Joplin';                     W = 'joplinapp.org' }
        @{ N = 'logseq';       Id = 'Logseq.Logseq';                     W = 'logseq.com' }
        @{ N = 'zotero';       Id = 'DigitalScholar.Zotero';             W = 'zotero.org' }
        @{ N = 'calibre';      Id = 'calibre.calibre';                   W = 'calibre-ebook.com'; D = 'e-book library and converter.' }
    )
    'utilities' = @(
        @{ N = '7-zip';            Id = '7zip.7zip';                       W = '7-zip.org' }
        @{ N = 'winrar';           Id = 'RARLab.WinRAR';                   W = 'rarlab.com' }
        @{ N = 'everything';       Id = 'voidtools.Everything';            W = 'voidtools.com'; D = 'finds any file on your pc instantly.' }
        @{ N = 'powertoys';        Id = 'Microsoft.PowerToys';             W = 'learn.microsoft.com/windows/powertoys' }
        @{ N = 'sharex';           Id = 'ShareX.ShareX';                   W = 'getsharex.com'; D = 'screenshots and screen recording.' }
        @{ N = 'bitwarden';        Id = 'Bitwarden.Bitwarden';             W = 'bitwarden.com'; D = 'password manager.' }
        @{ N = 'autohotkey';       Id = 'AutoHotkey.AutoHotkey';           W = 'autohotkey.com' }
        @{ N = 'rainmeter';        Id = 'Rainmeter.Rainmeter';             W = 'rainmeter.net'; D = 'desktop widgets and skins.' }
        @{ N = 'revo uninstaller'; Id = 'RevoUninstaller.RevoUninstaller'; W = 'revouninstaller.com' }
        @{ N = 'treesize free';    Id = 'JAMSoftware.TreeSize.Free';       W = 'jam-software.com'; D = 'shows what is filling your drive.' }
        @{ N = 'windirstat';       Id = 'WinDirStat.WinDirStat';           W = 'windirstat.net' }
        @{ N = 'rufus';            Id = 'Rufus.Rufus';                     W = 'rufus.ie'; D = 'makes bootable usb sticks.' }
        @{ N = 'ventoy';           Id = 'Ventoy.Ventoy';                   W = 'ventoy.net'; D = 'one usb stick that boots many iso files.' }
        @{ N = 'qbittorrent';      Id = 'qBittorrent.qBittorrent';         W = 'qbittorrent.org' }
        @{ N = 'google drive';     Id = 'Google.GoogleDrive';              W = 'google.com/drive' }
        @{ N = 'dropbox';          Id = 'Dropbox.Dropbox';                 W = 'dropbox.com' }
        @{ N = 'malwarebytes';     Id = 'Malwarebytes.Malwarebytes';       W = 'malwarebytes.com' }
        @{ N = 'tailscale';        Id = 'Tailscale.Tailscale';             W = 'tailscale.com' }
        @{ N = 'proton vpn';       Id = 'Proton.ProtonVPN';                W = 'protonvpn.com' }
        @{ N = 'wireshark';        Id = 'WiresharkFoundation.Wireshark';   W = 'wireshark.org' }
        @{ N = 'nanazip';          Id = 'M2Team.NanaZip';                  W = 'github.com/M2Team/NanaZip'; D = '7-zip with the windows 11 right-click menu.' }
        @{ N = 'flow launcher';    Id = 'Flow-Launcher.Flow-Launcher';     W = 'flowlauncher.com'; D = 'fast search bar for apps and files (alt+space).' }
        @{ N = 'ditto';            Id = 'Ditto.Ditto';                     W = 'ditto-cp.sourceforge.io'; D = 'clipboard history with search.' }
        @{ N = 'greenshot';        Id = 'Greenshot.Greenshot';             W = 'getgreenshot.org' }
        @{ N = 'localsend';        Id = 'LocalSend.LocalSend';             W = 'localsend.org'; D = 'send files to phones and pcs on your wifi.' }
        @{ N = 'keepassxc';        Id = 'KeePassXCTeam.KeePassXC';         W = 'keepassxc.org'; D = 'offline password manager.' }
        @{ N = 'anydesk';          Id = 'AnyDesk.AnyDesk';                 W = 'anydesk.com'; D = 'remote control another pc.' }
        @{ N = 'teracopy';         Id = 'CodeSector.TeraCopy';             W = 'codesector.com'; D = 'faster file copying with pause and resume.' }
        @{ N = 'bulk crap uninstaller'; Id = 'Klocman.BulkCrapUninstaller'; W = 'bcuninstaller.com'; D = 'removes many apps at once, plus their leftovers.' }
        @{ N = 'o&o shutup10';     Id = 'OO-Software.ShutUp10';            W = 'oo-software.com'; D = 'hundreds of privacy switches for windows.' }
        @{ N = 'process explorer'; Id = 'Microsoft.Sysinternals.ProcessExplorer'; W = 'learn.microsoft.com/sysinternals'; D = 'task manager with every detail.' }
        @{ N = 'autoruns';         Id = 'Microsoft.Sysinternals.Autoruns'; W = 'learn.microsoft.com/sysinternals'; D = 'everything that starts with windows.' }
        @{ N = 'wiztree';          Id = 'AntibodySoftware.WizTree';        W = 'diskanalyzer.com'; D = 'the fastest way to see what fills your drive.' }
        @{ N = 'quicklook';        Id = 'QL-Win.QuickLook';                W = 'github.com/QL-Win/QuickLook'; D = 'press space on a file to preview it.' }
        @{ N = 'eartrumpet';       Id = 'File-New-Project.EarTrumpet';     W = 'eartrumpet.app'; D = 'volume for each app from the taskbar.' }
        @{ N = 'twinkle tray';     Id = 'xanderfrangos.twinkletray';       W = 'twinkletray.com'; D = 'brightness for every monitor from the taskbar.' }
        @{ N = 'lively wallpaper'; Id = 'rocksdanister.LivelyWallpaper';   W = 'rocksdanister.com/lively'; D = 'animated wallpapers.' }
        @{ N = 'windhawk';         Id = 'RamenSoftware.Windhawk';          W = 'windhawk.net'; D = 'mods for the taskbar, start and explorer.' }
        @{ N = 'mullvad vpn';      Id = 'MullvadVPN.MullvadVPN';           W = 'mullvad.net' }
    )
    'hardware' = @(
        @{ N = 'cpu-z';           Id = 'CPUID.CPU-Z';                     W = 'cpuid.com' }
        @{ N = 'gpu-z';           Id = 'TechPowerUp.GPU-Z';               W = 'techpowerup.com' }
        @{ N = 'hwinfo';          Id = 'REALiX.HWiNFO';                   W = 'hwinfo.com'; D = 'temperatures and every sensor in your pc.' }
        @{ N = 'crystaldiskinfo'; Id = 'CrystalDewWorld.CrystalDiskInfo'; W = 'crystalmark.info' }
        @{ N = 'msi afterburner'; Id = 'msi-afterburner'; U = 'https://www.msi.com/Landing/afterburner/graphics-cards'; W = 'msi.com'; D = 'gpu overclock, fan curves and fps overlay. winget only has a mirror copy: opens msi''s official page.' }
        @{ N = 'hwmonitor';       Id = 'CPUID.HWMonitor';                 W = 'cpuid.com' }
        @{ N = 'libre hardware monitor'; Id = 'LibreHardwareMonitor.LibreHardwareMonitor'; W = 'github.com/LibreHardwareMonitor'; D = 'temperatures, fan speeds and clocks.' }
        @{ N = 'fan control';     Id = 'Rem0o.FanControl';                W = 'getfancontrol.com'; D = 'set fan curves from windows.' }
        @{ N = 'crystaldiskmark'; Id = 'CrystalDewWorld.CrystalDiskMark'; W = 'crystalmark.info'; D = 'tests how fast your drives are.' }
    )
    # S = 'msstore': comes from the microsoft store. U = no package anywhere: opens the official download page.
    'drivers' = @(
        @{ N = 'nvidia app';             Id = 'XP8CLZL93F5Z4P'; S = 'msstore'; W = 'nvidia.com'; D = 'nvidia drivers, game settings, recording and overlay. from the microsoft store.' }
        @{ N = 'nvidia control panel';   Id = '9NF8H0H7WMLT';   S = 'msstore'; W = 'nvidia.com'; D = 'the classic nvidia settings window. from the microsoft store.' }
        @{ N = 'nvidia profile inspector'; Id = 'Orbmu2k.nvidiaProfileInspector'; W = 'github.com/Orbmu2k'; D = 'every hidden nvidia driver setting, per game.' }
        @{ N = 'nvcleanstall';           Id = 'TechPowerUp.NVCleanstall';      W = 'techpowerup.com'; D = 'installs the nvidia driver without the extras.' }
        @{ N = 'dlss updater';           Id = 'Recol.DLSSUpdater';             W = 'github.com/Recol'; D = 'updates the dlss files inside your games.' }
        @{ N = 'amd adrenalin';          Id = 'amd-adrenalin'; U = 'https://www.amd.com/en/support/download/drivers.html'; W = 'amd.com'; D = 'amd graphics and chipset drivers. not in winget: opens amd''s download page (auto-detect tool).' }
        @{ N = 'amd ryzen master';       Id = 'amd-ryzen-master'; U = 'https://www.amd.com/en/products/software/ryzen-master.html'; W = 'amd.com'; D = 'tune and monitor ryzen cpus. not in winget: opens amd''s page.' }
        @{ N = 'intel driver assistant'; Id = 'intel-dsa'; U = 'https://www.intel.com/content/www/us/en/support/detect.html'; W = 'intel.com'; D = 'finds intel graphics, wifi and chipset drivers. not in winget: opens intel''s page.' }
        @{ N = 'intel xtu';              Id = 'Intel.IntelExtremeTuningUtility'; W = 'intel.com'; D = 'tune and stress test intel cpus.' }
        @{ N = 'presentmon';             Id = 'Intel.PresentMon';              W = 'game.intel.com'; D = 'fps and frame time overlay for any gpu.' }
        @{ N = 'asus gpu tweak iii';     Id = 'Asus.GpuTweak3.Stable';         W = 'asus.com'; D = 'overclock and fan curves for graphics cards.' }
        @{ N = 'ddu';                    Id = 'Wagnardsoft.DisplayDriverUninstaller'; W = 'wagnardsoft.com'; D = 'display driver uninstaller: fully removes a graphics driver.' }
    )
    'brands' = @(
        @{ N = 'armoury crate';          Id = 'Asus.ArmouryCrate';              W = 'asus.com'; D = 'asus motherboards, laptops and rgb.' }
        @{ N = 'myasus';                 Id = '9N7R5S6B0ZZH'; S = 'msstore';    W = 'asus.com'; D = 'asus laptop updates and settings. from the microsoft store.' }
        @{ N = 'g-helper';               Id = 'seerge.g-helper';                W = 'github.com/seerge'; D = 'light replacement for armoury crate on asus laptops.' }
        @{ N = 'msi center';             Id = 'MSI.MSICenter';                  W = 'msi.com'; D = 'msi motherboards, laptops and rgb.' }
        @{ N = 'gigabyte rgb fusion';    Id = 'GIGABYTE.RGBFusion';             W = 'gigabyte.com'; D = 'rgb for gigabyte and aorus boards.' }
        @{ N = 'omen gaming hub';        Id = '9NQDW009T0T5'; S = 'msstore';    W = 'hp.com'; D = 'hp omen pcs and laptops. from the microsoft store.' }
        @{ N = 'lenovo vantage';         Id = '9WZDNCRFJ4MV'; S = 'msstore';    W = 'lenovo.com'; D = 'lenovo updates and settings. from the microsoft store.' }
        @{ N = 'lenovo legion toolkit';  Id = 'LenovoLegionToolkitTeam.LenovoLegionToolkit'; W = 'github.com/LenovoLegionToolkitTeam'; D = 'light replacement for vantage on legion laptops.' }
        @{ N = 'dell command update';    Id = 'Dell.CommandUpdate';             W = 'dell.com'; D = 'drivers and bios updates for dell pcs.' }
        @{ N = 'samsung magician';       Id = 'XPDDT99J9GKB5C'; S = 'msstore';  W = 'samsung.com'; D = 'samsung ssd health and firmware. from the microsoft store.' }
        @{ N = 'crucial storage executive'; Id = 'Crucial.StorageExecutive';    W = 'crucial.com'; D = 'crucial ssd health and firmware.' }
        @{ N = 'nzxt cam';               Id = 'NZXT.CAM';                       W = 'nzxt.com'; D = 'nzxt coolers, fans and rgb.' }
    )
    'peripherals' = @(
        @{ N = 'logitech g hub';         Id = 'Logitech.GHUB';                  W = 'logitechg.com' }
        @{ N = 'logi options+';          Id = 'Logitech.OptionsPlus';           W = 'logitech.com'; D = 'logitech office mice and keyboards (mx series).' }
        @{ N = 'razer synapse';          Id = 'RazerInc.RazerInstaller.Synapse4'; W = 'razer.com' }
        @{ N = 'corsair icue';           Id = 'Corsair.iCUE.5';                 W = 'corsair.com' }
        @{ N = 'steelseries gg';         Id = 'SteelSeries.GG';                 W = 'steelseries.com' }
        @{ N = 'hyperx ngenuity';        Id = '9P1TBXR6QDCX'; S = 'msstore';    W = 'hyperx.com'; D = 'from the microsoft store.' }
        @{ N = 'roccat swarm';           Id = 'TurtleBeach.ROCCATSwarm';        W = 'roccat.com' }
        @{ N = 'turtle beach audio hub'; Id = 'TurtleBeach.AudioHub';           W = 'turtlebeach.com' }
        @{ N = 'wootility';              Id = 'wootility'; U = 'https://wooting.io/wootility'; W = 'wooting.io'; D = 'wooting keyboards. not in winget: opens the download page.' }
        @{ N = 'via';                    Id = 'Olivia.VIA';                     W = 'caniusevia.com'; D = 'remap keychron and other custom keyboards.' }
        @{ N = 'xbox accessories';       Id = '9NBLGGH30XJ3'; S = 'msstore';    W = 'xbox.com'; D = 'update and remap xbox controllers. from the microsoft store.' }
        @{ N = '8bitdo software';        Id = '8BitDo.UltimateSoftwareV2';      W = '8bitdo.com' }
        @{ N = 'elgato stream deck';     Id = 'Elgato.StreamDeck';              W = 'elgato.com' }
        @{ N = 'elgato wave link';       Id = 'Elgato.WaveLink';                W = 'elgato.com'; D = 'mixer for elgato wave microphones.' }
        @{ N = 'elgato camera hub';      Id = 'Elgato.CameraHub';               W = 'elgato.com' }
        @{ N = 'elgato control center';  Id = 'Elgato.ControlCenter';           W = 'elgato.com'; D = 'elgato key lights.' }
        @{ N = 'wacom tablet';           Id = 'Wacom.WacomTabletDriver';        W = 'wacom.com' }
        @{ N = 'voicemeeter banana';     Id = 'VB-Audio.Voicemeeter.Banana';    W = 'vb-audio.com'; D = 'virtual audio mixer for streaming and mics.' }
        @{ N = 'focusrite control 2';    Id = 'FocusriteAudioEngineeringLtd.FocusriteControl2'; W = 'focusrite.com'; D = 'scarlett audio interfaces.' }
        @{ N = 'rode central';           Id = 'RODE.RODECentral';               W = 'rode.com' }
        @{ N = 'signalrgb';              Id = 'WhirlwindFX.SignalRgb';          W = 'signalrgb.com'; D = 'one app for rgb lights of every brand.' }
        @{ N = 'openrgb';                Id = 'OpenRGB.OpenRGB';                W = 'openrgb.org'; D = 'one app for rgb lights of every brand, open source.' }
        @{ N = 'dell display manager';   Id = 'Dell.DisplayAndPeripheralManager'; W = 'dell.com'; D = 'dell monitors: brightness, layouts and settings.' }
    )
}

# Chocolatey package names, by app name. Apps not listed install with winget.
$ChocoIds = @{
    '7-zip' = '7zip'
    'adobe reader' = 'adobereader'
    'audacity' = 'audacity'
    'autohotkey' = 'autohotkey'
    'bitwarden' = 'bitwarden'
    'blender' = 'blender'
    'brave' = 'brave'
    'chrome' = 'googlechrome'
    'claude' = 'claude'
    'cpu-z' = 'cpu-z'
    'crystaldiskinfo' = 'crystaldiskinfo'
    'cursor' = 'cursoride'
    'discord' = 'discord'
    'docker desktop' = 'docker-desktop'
    'dropbox' = 'dropbox'
    'ea app' = 'ea-app'
    'edge' = 'microsoft-edge'
    'element' = 'element-desktop'
    'epic games' = 'epicgameslauncher'
    'everything' = 'everything'
    'figma' = 'figma'
    'firefox' = 'firefox'
    'foobar2000' = 'foobar2000'
    'gimp' = 'gimp'
    'git' = 'git'
    'github desktop' = 'github-desktop'
    'go' = 'golang'
    'gog galaxy' = 'goggalaxy'
    'google drive' = 'googledrive'
    'gpu-z' = 'gpu-z'
    'handbrake' = 'handbrake'
    'heroic' = 'heroic-games-launcher'
    'hwinfo' = 'hwinfo'
    'inkscape' = 'inkscape'
    'itch.io' = 'itch'
    'itunes' = 'itunes'
    'java 21' = 'temurin21'
    'jetbrains toolbox' = 'jetbrainstoolbox'
    'kdenlive' = 'kdenlive'
    'k-lite codecs' = 'k-litecodecpack-standard'
    'krita' = 'krita'
    'libreoffice' = 'libreoffice-fresh'
    'librewolf' = 'librewolf'
    'logitech g hub' = 'lghub'
    'malwarebytes' = 'malwarebytes'
    'minecraft launcher' = 'minecraft-launcher'
    'msi afterburner' = 'msiafterburner'
    'node.js lts' = 'nodejs-lts'
    'notepad++' = 'notepadplusplus'
    'notion' = 'notion'
    'obs studio' = 'obs-studio'
    'obsidian' = 'obsidian'
    'onlyoffice' = 'onlyoffice'
    'opera gx' = 'opera-gx'
    'paint.net' = 'paint.net'
    'playnite' = 'playnite'
    'plex' = 'plex'
    'postman' = 'postman'
    'powershell 7' = 'powershell-core'
    'powertoys' = 'powertoys'
    'prism launcher' = 'prismlauncher'
    'proton vpn' = 'protonvpn'
    'putty' = 'putty'
    'python 3.13' = 'python313'
    'qbittorrent' = 'qbittorrent'
    'rainmeter' = 'rainmeter'
    'revo uninstaller' = 'revo-uninstaller'
    'rufus' = 'rufus'
    'rust' = 'rustup.install'
    'sharex' = 'sharex'
    'shotcut' = 'shotcut'
    'signal' = 'signal'
    'slack' = 'slack'
    'spotify' = 'spotify'
    'steam' = 'steam'
    'stremio' = 'stremio'
    'sublime text' = 'sublimetext4'
    'sumatra pdf' = 'sumatrapdf'
    'tailscale' = 'tailscale'
    'teams' = 'microsoft-teams-new-bootstrapper'
    'teamspeak' = 'teamspeak'
    'telegram' = 'telegram'
    'thunderbird' = 'thunderbird'
    'tor browser' = 'tor-browser'
    'treesize free' = 'treesizefree'
    'ubisoft connect' = 'ubisoft-connect'
    'ventoy' = 'ventoy'
    'visual studio 2022' = 'visualstudio2022community'
    'vivaldi' = 'vivaldi'
    'vlc' = 'vlc'
    'vs code' = 'vscode'
    'windirstat' = 'windirstat'
    'windows terminal' = 'microsoft-windows-terminal'
    'winrar' = 'winrar'
    'winscp' = 'winscp'
    'wireshark' = 'wireshark'
    'zen browser' = 'zen-browser'
    'zoom' = 'zoom'
}

# =====================================================================
#  DATA: TWEAKS (checkboxes, run when you press the button)
#  C runs in the background; Log, Get-Reg, Set-Reg and Remove-Reg work there.
#  Rec = in "select recommended". X = restarts the taskbar after.
# =====================================================================
function New-RemoveCode([string[]]$Pkg) {
    $list = ($Pkg | ForEach-Object { "'$_'" }) -join ','
    @"
foreach (`$p in @($list)) {
  `$found = @(Get-AppxPackage -AllUsers -Name `$p)
  if (`$found.Count) { Save-Original "appx|`$p" @{ Kind = 'appx'; N = `$p } }
  `$found | Remove-AppxPackage -AllUsers -ErrorAction SilentlyContinue
  Get-AppxProvisionedPackage -Online | Where-Object DisplayName -like `$p | Remove-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Out-Null
  if (-not `$found.Count) { Log "      (`$p was not installed)" }
}
"@
}

# Wraps a clean-up body so it logs how much space it freed on the system drive.
function New-CleanCode([string]$Body) {
    @"
`$drive = `$env:SystemDrive.TrimEnd(':')
`$before = (Get-PSDrive `$drive).Free
$Body
Log ("freed {0:N2} gb" -f [Math]::Max(0, ((Get-PSDrive `$drive).Free - `$before) / 1GB))
"@
}
# Windows disk cleanup (cleanmgr) on every category except the downloads folder,
# the previous windows install and the files "reset this pc" uses.
$DiskCleanCode = New-CleanCode @'
$vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
$skip = 'DownloadsFolder', 'Previous Installations', 'Windows ESD installation files'
$keys = @(Get-ChildItem $vc -ErrorAction SilentlyContinue | Where-Object { $skip -notcontains $_.PSChildName })
foreach ($k in $keys) { Set-ItemProperty $k.PSPath StateFlags0777 2 -Type DWord -ErrorAction SilentlyContinue }
Log "running windows disk cleanup on $($keys.Count) categories... (a few minutes)"
Start-Process cleanmgr.exe '/sagerun:777' -Wait -WindowStyle Hidden
foreach ($k in $keys) { Remove-ItemProperty $k.PSPath StateFlags0777 -ErrorAction SilentlyContinue }
Log 'disk cleanup done. your downloads folder was not touched.'
'@

$Essential = [ordered]@{
    'essential tweaks' = @(
        @{ N = 'restore point - create'; Rec = $true; D = 'saves a point you can roll windows back to. runs first.'; C = @'
Enable-ComputerRestore -Drive "$env:SystemDrive\"
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' SystemRestorePointCreationFrequency 0
Checkpoint-Computer -Description "boltkit $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -RestorePointType MODIFY_SETTINGS
'@ }
        @{ N = 'telemetry - disable'; Rec = $true; D = 'sends the least data to microsoft that your windows edition allows.'; C = @'
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' AllowTelemetry 0
Save-SvcOriginal DiagTrack; Stop-Service DiagTrack -Force -ErrorAction SilentlyContinue; Set-Service DiagTrack -StartupType Disabled
'@ }
        @{ N = 'activity history - disable'; Rec = $true; D = 'stops windows keeping a timeline of the apps and files you open.'; C = @'
$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System'
Set-Reg $k PublishUserActivities 0; Set-Reg $k UploadUserActivities 0; Set-Reg $k EnableActivityFeed 0
'@ }
        @{ N = 'advertising id - disable'; Rec = $true; D = 'apps can no longer show you ads based on what you do.'; C = "Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' Enabled 0" }
        @{ N = 'tailored experiences - disable'; Rec = $true; D = 'microsoft stops using your diagnostic data for tips and ads.'; C = "Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Privacy' TailoredExperiencesWithDiagnosticDataEnabled 0" }
        @{ N = 'feedback requests - disable'; Rec = $true; D = 'no more "how likely are you to recommend windows" popups.'; C = "Set-Reg 'HKCU:\Software\Microsoft\Siuf\Rules' NumberOfSIUFInPeriod 0" }
        @{ N = 'ads and suggestions - disable'; Rec = $true; X = $true; D = 'no suggested apps in start, no tips, no apps installed without asking.'; C = @'
$k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
foreach ($n in 'SubscribedContent-338388Enabled','SubscribedContent-338389Enabled','SubscribedContent-353694Enabled','SubscribedContent-353696Enabled','SystemPaneSuggestionsEnabled','SilentInstalledAppsEnabled','SoftLandingEnabled','ContentDeliveryAllowed','OemPreInstalledAppsEnabled','PreInstalledAppsEnabled') { Set-Reg $k $n 0 }
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' DisableWindowsConsumerFeatures 1
'@ }
        @{ N = 'lock screen tips - disable'; Rec = $true; D = 'no fun facts, tips or ads on the lock screen.'; C = @'
$k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager'
Set-Reg $k RotatingLockScreenOverlayEnabled 0; Set-Reg $k SubscribedContent-338387Enabled 0
'@ }
        @{ N = 'copilot - disable'; Rec = $true; X = $true; D = 'turns off copilot and hides its button.'; C = @'
Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\WindowsCopilot' TurnOffWindowsCopilot 1
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' ShowCopilotButton 0
'@ }
        @{ N = 'recall - disable'; Rec = $true; D = 'stops recall taking snapshots of your screen.'; C = "Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI' DisableAIDataAnalysis 1" }
        @{ N = 'location tracking - disable'; D = 'apps and windows can no longer ask where you are. maps and weather stop knowing your city.'; C = "Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\location' Value 'Deny' String" }
        @{ N = 'delivery optimization - disable'; Rec = $true; D = 'stops your pc uploading windows updates to other pcs on the internet.'; C = "Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' DODownloadMode 0" }
        @{ N = 'edge in background - disable'; Rec = $true; D = 'edge stops running after you close it and stops preloading at startup.'; C = @'
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' BackgroundModeEnabled 0; Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Edge' StartupBoostEnabled 0
'@ }
        @{ N = 'update auto restart - disable'; Rec = $true; D = 'windows update will not restart the pc while you are signed in.'; C = "Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' NoAutoRebootWithLoggedOnUsers 1" }
        @{ N = 'driver updates - disable'; D = 'windows update stops replacing your drivers (like your graphics driver). you update them yourself.'; C = "Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' ExcludeWUDriversInQualityUpdate 1" }
        @{ N = 'fast startup - disable'; D = 'shutdown becomes a real shutdown. fixes some driver and dual boot problems.'; C = "Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' HiberbootEnabled 0" }
        @{ N = 'hibernation - disable'; Fit = @('desktop'); D = 'frees disk space the size of your ram. not for laptops.'; C = @'
if ((Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power' HibernateEnabled 0) -eq 1) { Save-OpOriginal 'hibernate' 'hibernation' 1 }
& powercfg /h off
'@ }
        @{ N = 'setup nags - disable'; Rec = $true; D = 'no more "finish setting up your device" and "get even more out of windows" screens.'; C = @'
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\UserProfileEngagement' ScoobeSystemSettingEnabled 0
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' SubscribedContent-310093Enabled 0
'@ }
        @{ N = 'dev tools telemetry - disable'; Rec = $true; D = 'powershell 7 and .net stop sending usage data. takes effect for new windows.'; C = @'
$k = 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment'
Set-Reg $k POWERSHELL_TELEMETRY_OPTOUT '1' String; Set-Reg $k DOTNET_CLI_TELEMETRY_OPTOUT '1' String
'@ }
        @{ N = 'explorer home - remove'; X = $true; D = 'removes "home" from the file explorer sidebar.'; C = "Set-Reg 'HKCU:\Software\Classes\CLSID\{f874310e-b6b7-47dc-bc84-b9e6b38f5903}' System.IsPinnedToNameSpaceTree 0" }
        @{ N = 'app launch tracking - disable'; D = 'windows stops keeping track of which apps you open. the "most used" list in start stays empty.'; C = "Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' Start_TrackProgs 0" }
        @{ N = 'error reporting - disable'; Rec = $true; D = 'crash reports are no longer sent to microsoft.'; C = @'
Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' Disabled 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Error Reporting' Disabled 1
'@ }
        @{ N = 'inking and typing data - disable'; Rec = $true; D = 'windows stops collecting what you type and write to "improve" suggestions.'; C = @'
$k = 'HKCU:\Software\Microsoft\InputPersonalization'
Set-Reg $k RestrictImplicitInkCollection 1; Set-Reg $k RestrictImplicitTextCollection 1
Set-Reg "$k\TrainedDataStore" HarvestContacts 0
Set-Reg 'HKCU:\Software\Microsoft\Personalization\Settings' AcceptedPrivacyPolicy 0
'@ }
        @{ N = 'online speech - disable'; D = 'your voice is no longer sent to microsoft. voice typing (win+h) and cortana voice stop working.'; C = "Set-Reg 'HKCU:\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy' HasAccepted 0" }
        @{ N = 'website language access - disable'; Rec = $true; D = 'websites can no longer read your language list to show local content.'; C = "Set-Reg 'HKCU:\Control Panel\International\User Profile' HttpAcceptLanguageOptOut 1" }
        @{ N = 'wi-fi sense - disable'; Rec = $true; D = 'windows stops sharing wi-fi hotspot info and joining suggested open hotspots by itself.'; C = @'
Set-Reg 'HKLM:\SOFTWARE\Microsoft\PolicyManager\default\WiFi\AllowWiFiHotSpotReporting' value 0
Set-Reg 'HKLM:\SOFTWARE\Microsoft\PolicyManager\default\WiFi\AllowAutoConnectToWiFiSenseHotspots' value 0
'@ }
        @{ N = 'edge - debloat'; Rec = $true; D = 'edge: no first-run screens, shopping popups, sidebar, rewards, follow buttons or suggestions, and no usage data. edge will say "managed by your organization".'; C = @'
$k = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
Set-Reg $k HideFirstRunExperience 1
foreach ($n in 'ShowRecommendationsEnabled','PersonalizationReportingEnabled','EdgeShoppingAssistantEnabled','HubsSidebarEnabled','SpotlightExperiencesAndRecommendationsEnabled','UserFeedbackAllowed','ShowMicrosoftRewards','EdgeFollowEnabled','DiagnosticData') { Set-Reg $k $n 0 }
'@ }
        @{ N = 'search highlights - disable'; Rec = $true; X = $true; D = 'no daily pictures, trending searches and news in the search box and search window.'; C = @'
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' IsDynamicSearchBoxEnabled 0
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' EnableDynamicContentInWSB 0
'@ }
        @{ N = 'start account badges - disable'; Rec = $true; X = $true; D = 'no "back up your pc" or "finish your microsoft account" badges on start.'; C = "Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' Start_AccountNotifications 0" }
        @{ N = 'device maker apps - block'; D = 'when you plug in a mouse, keyboard or headset, windows stops installing the maker''s app by itself (like razer or logitech). drivers still install.'; C = "Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Device Metadata' PreventDeviceMetadataFromNetwork 1" }
        @{ N = 'folder type detection - disable'; X = $true; D = 'file explorer stops guessing if a folder is music, pictures or videos, so big folders open faster.'; C = "Set-Reg 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell' FolderType 'NotSpecified' String" }
        @{ N = 'disk cleanup - run'; D = 'runs windows disk cleanup on everything safe: update files, logs, caches, thumbnails, recycle bin. keeps your downloads and the files "reset this pc" needs. takes a few minutes.'; C = $DiskCleanCode }
        @{ N = 'temporary files - remove'; Rec = $true; D = 'empties the temp folders.'; C = @'
foreach ($d in $env:TEMP, "$env:windir\Temp") { Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
'@ }
    )
}

$Debloat = [ordered]@{
    'advanced - caution' = @(
        @{ N = 'background apps - disable'; D = 'store apps can not run in the background. some notifications stop.'; C = @'
Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' GlobalUserDisabled 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AppPrivacy' LetAppsRunInBackground 2
'@ }
        @{ N = 'storage sense - disable'; D = 'windows stops deleting old downloads and recycle bin files by itself.'; C = "Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\StorageSense\Parameters\StoragePolicy' 01 0" }
        @{ N = 'reserved storage - disable'; D = 'gives back the ~7 gb windows keeps for updates. big updates may need free space.'; C = @'
if ((& DISM.exe /Online /Get-ReservedStorageState | Out-String) -match 'Enabled') { Save-OpOriginal 'reserved' 'reserved storage' 1 }
& DISM.exe /Online /Set-ReservedStorageState /State:Disabled | Out-Null
'@ }
        @{ N = 'ipv4 over ipv6 - prefer'; D = 'fixes some slow connections. needs a restart.'; C = "Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' DisabledComponents 32" }
        @{ N = 'ipv6 - disable'; D = 'turns ipv6 off completely (this also covers "prefer ipv4"). only if ipv6 causes problems on your network. needs a restart.'; C = "Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters' DisabledComponents 255" }
        @{ N = 'teredo - disable'; D = 'turns off an old ipv6 tunnel. can lower ping in some games, can break xbox party chat.'; C = @'
if ((& netsh interface teredo show state | Out-String) -notmatch ':\s*disabled') { Save-OpOriginal 'teredo' 'teredo' 1 }
& netsh interface teredo set state disabled | Out-Null
'@ }
        @{ N = 'services - set to manual'; D = 'about 20 services that run all the time (maps, xbox, fax, error reports, edge updates, phone link...) start only when something needs them. each one is saved for undo.'; C = @'
$n = 0
foreach ($s in 'MapsBroker','lfsvc','RetailDemo','Fax','XblAuthManager','XblGameSave','XboxNetApiSvc','XboxGipSvc','WMPNetworkSvc','TrkWks','PcaSvc','WerSvc','dmwappushservice','PhoneSvc','wisvc','WpcMonSvc','edgeupdate','edgeupdatem','MicrosoftEdgeElevationService','AJRouter','SharedAccess','diagsvc') {
    $svc = Get-Service $s -ErrorAction SilentlyContinue
    if (-not $svc -or $svc.StartType -ne 'Automatic') { continue }
    try { Save-SvcOriginal $s; Set-Service $s -StartupType Manual -ErrorAction Stop; $n++ } catch { Log "      could not change $s" }
}
Log "      $n services set to manual."
'@ }
        @{ N = 'intel lms (vpro) - disable'; Fit = @('intelcpu'); D = 'turns off intel management service. only used by company it remote management (vpro). intel pcs only.'; C = @'
if (Get-Service LMS -ErrorAction SilentlyContinue) { Save-SvcOriginal LMS; Stop-Service LMS -Force -ErrorAction SilentlyContinue; Set-Service LMS -StartupType Disabled; Log '      intel lms turned off.' }
else { Log '      intel lms is not on this pc.' }
'@ }
        @{ N = 'explorer gallery - remove'; X = $true; D = 'removes "gallery" from the file explorer sidebar.'; C = "Set-Reg 'HKCU:\Software\Classes\CLSID\{e88865ea-0e1c-4e20-9aa6-edcd0212c87c}' System.IsPinnedToNameSpaceTree 0" }
    )
}

# =====================================================================
#  DATA: DEBLOAT PAGE
#  P = store package name(s). Rec = in "recommended". D = tooltip.
# =====================================================================
$DebloatApps = [ordered]@{
    'microsoft apps' = @(
        @{ N = 'new outlook';         P = 'Microsoft.OutlookForWindows'; Rec = $true }
        @{ N = 'mail and calendar';   P = 'microsoft.windowscommunicationsapps'; Rec = $true }
        @{ N = 'teams (personal)';    P = 'MicrosoftTeams', 'MSTeams'; Rec = $true }
        @{ N = 'microsoft 365 app';   P = 'Microsoft.MicrosoftOfficeHub'; Rec = $true }
        @{ N = 'to do';               P = 'Microsoft.Todos' }
        @{ N = 'get help';            P = 'Microsoft.GetHelp'; Rec = $true }
        @{ N = 'tips';                P = 'Microsoft.Getstarted'; Rec = $true }
        @{ N = 'feedback hub';        P = 'Microsoft.WindowsFeedbackHub'; Rec = $true }
    )
    'ecosystem' = @(
        @{ N = 'phone link';          P = 'Microsoft.YourPhone' }
        @{ N = 'mobile devices';      P = 'MicrosoftWindows.CrossDevice'; D = 'uses your phone as a webcam or shows it in file explorer.' }
        @{ N = 'family';              P = 'MicrosoftCorporationII.MicrosoftFamily'; Rec = $true }
        @{ N = 'quick assist';        P = 'MicrosoftCorporationII.QuickAssist'; D = 'lets someone else control your pc to help you.' }
    )
    'developer' = @(
        @{ N = 'dev home';            P = 'Microsoft.Windows.DevHome'; Rec = $true }
        @{ N = 'power automate';      P = 'Microsoft.PowerAutomateDesktop'; Rec = $true }
    )
    'utilities' = @(
        @{ N = 'calculator';          P = 'Microsoft.WindowsCalculator' }
        @{ N = 'camera';              P = 'Microsoft.WindowsCamera' }
        @{ N = 'clipchamp';           P = 'Clipchamp.Clipchamp'; Rec = $true }
        @{ N = 'alarms and clock';    P = 'Microsoft.WindowsAlarms' }
        @{ N = 'media player';        P = 'Microsoft.ZuneMusic' }
        @{ N = 'movies and tv';       P = 'Microsoft.ZuneVideo'; Rec = $true }
        @{ N = 'notepad';             P = 'Microsoft.WindowsNotepad' }
        @{ N = 'paint';               P = 'Microsoft.Paint' }
        @{ N = 'paint 3d';            P = 'Microsoft.MSPaint'; Rec = $true }
        @{ N = '3d viewer';           P = 'Microsoft.Microsoft3DViewer'; Rec = $true }
        @{ N = 'photos';              P = 'Microsoft.Windows.Photos' }
        @{ N = 'snipping tool';       P = 'Microsoft.ScreenSketch'; D = 'win+shift+s stops working without it.' }
        @{ N = 'sound recorder';      P = 'Microsoft.WindowsSoundRecorder' }
        @{ N = 'sticky notes';        P = 'Microsoft.MicrosoftStickyNotes' }
        @{ N = 'maps';                P = 'Microsoft.WindowsMaps'; Rec = $true }
        @{ N = 'people';              P = 'Microsoft.People'; Rec = $true }
    )
    'bing and web' = @(
        @{ N = 'bing search';         P = 'Microsoft.BingSearch'; Rec = $true }
        @{ N = 'news';                P = 'Microsoft.BingNews'; Rec = $true }
        @{ N = 'weather';             P = 'Microsoft.BingWeather'; Rec = $true }
        @{ N = 'widgets';             P = 'MicrosoftWindows.Client.WebExperience'; D = 'removes the widgets board and the weather on the taskbar.' }
        @{ N = 'copilot';             P = 'Microsoft.Copilot' }
        @{ N = 'cortana';             P = 'Microsoft.549981C3F5F10'; Rec = $true }
        @{ N = 'start experiences';   P = 'Microsoft.StartExperiencesApp'; D = 'powers the web and "recommended" parts of start.' }
    )
    'xbox and gaming' = @(
        @{ N = 'solitaire';               P = 'Microsoft.MicrosoftSolitaireCollection'; Rec = $true }
        @{ N = 'xbox app';                P = 'Microsoft.GamingApp'; D = 'pc game pass games need this app.' }
        @{ N = 'xbox console companion';  P = 'Microsoft.XboxApp'; Rec = $true }
        @{ N = 'xbox game bar';           P = 'Microsoft.XboxGamingOverlay'; D = 'the win+g overlay: recording, fps counter, xbox chat.' }
        @{ N = 'xbox identity provider';  P = 'Microsoft.XboxIdentityProvider'; D = 'xbox sign-in. minecraft and game pass games need it.' }
        @{ N = 'xbox speech to text';     P = 'Microsoft.XboxSpeechToTextOverlay' }
        @{ N = 'xbox tcui';               P = 'Microsoft.Xbox.TCUI'; D = 'xbox friends and party popups inside games.' }
    )
    # Third-party apps windows installs by itself (ads). * = any name that matches.
    'sponsored' = @(
        @{ N = 'candy crush and king games'; P = 'king.com.*'; Rec = $true }
        @{ N = 'tiktok';             P = '*TikTok*'; Rec = $true }
        @{ N = 'instagram';          P = 'Facebook.Instagram*'; Rec = $true }
        @{ N = 'facebook';           P = 'Facebook.Facebook*'; Rec = $true }
        @{ N = 'disney+';            P = '*Disney*'; Rec = $true }
        @{ N = 'netflix';            P = '*Netflix*'; Rec = $true }
        @{ N = 'prime video';        P = 'AmazonVideo.PrimeVideo'; Rec = $true }
        @{ N = 'linkedin';           P = '*LinkedIn*'; Rec = $true }
        @{ N = 'spotify (store)';    P = 'SpotifyAB.SpotifyMusic'; D = 'the microsoft store copy of spotify. not in "recommended", in case you use it.' }
        @{ N = 'other ad games and apps'; P = '*BubbleWitch*', '*MarchofEmpires*', '*HiddenCity*', '*RoyalRevolt*', '*Asphalt*', '*FarmVille*', '*CaesarsSlots*', '*Twitter*', '*Hulu*', '*ESPN*'; Rec = $true; D = 'bubble witch, march of empires, asphalt, farmville, twitter, hulu, espn and similar.' }
    )
    'other' = @(
        @{ N = 'onedrive'; OneDrive = $true; D = 'uninstalls onedrive. files already in your onedrive folder stay on the pc.' }
    )
}
# Which groups go in which column.
$DbColumns = @( @('microsoft apps', 'ecosystem', 'developer', 'other'), @('utilities', 'sponsored'), @('bing and web', 'xbox and gaming') )
# Microsoft Store ids, for "install selected" (apps microsoft no longer offers are left out).
$DbStore = @{
    'new outlook' = '9NRX63209R7B'; 'mail and calendar' = '9WZDNCRFHVQM'; 'teams (personal)' = 'XP8BT8DW290MPQ'; 'microsoft 365 app' = '9WZDNCRD29V9'
    'to do' = '9NBLGGH5R558'; 'get help' = '9PKDZBMV1H3T'; 'feedback hub' = '9NBLGGH4R32N'; 'phone link' = '9NMPJ99VJBWV'; 'family' = '9PDJDJS743XF'
    'quick assist' = '9P7BP5VNWKX5'; 'dev home' = '9N8MHTPHNGVV'; 'power automate' = '9NFTCH6J7FHV'; 'calculator' = '9WZDNCRFHVN5'; 'camera' = '9WZDNCRFJBBG'
    'clipchamp' = '9P1J8S7CCWWT'; 'alarms and clock' = '9WZDNCRFJ3PR'; 'media player' = '9WZDNCRFJ3PT'; 'movies and tv' = '9WZDNCRFJ3P2'; 'notepad' = '9MSMLRH6LZF3'
    'paint' = '9PCFS5B6T72H'; 'photos' = '9WZDNCRFJBH4'; 'snipping tool' = '9MZ95KL8MR0L'; 'sound recorder' = '9WZDNCRFHWKN'; 'sticky notes' = '9NBLGGH4QGHW'
    'bing search' = '9NZBF4GT040C'; 'news' = '9WZDNCRFHVFW'; 'weather' = '9WZDNCRFJ3Q2'; 'widgets' = '9MSSGKG348SP'; 'copilot' = '9NHT9RB2F4HD'
    'start experiences' = '9PC1H9VN18CM'; 'xbox app' = '9MV0B5HZVK9Z'; 'xbox game bar' = '9NZKPSTSNW4P'; 'xbox identity provider' = '9WZDNCRD1HKW'
}
foreach ($g in $DebloatApps.Keys) { foreach ($a in $DebloatApps[$g]) { if ($DbStore[$a.N]) { $a.S = $DbStore[$a.N] } } }
$OneDriveCode = @'
Save-Original 'appx|OneDrive' @{ Kind = 'appx'; N = 'OneDrive' }
Stop-Process -Name OneDrive -Force -ErrorAction SilentlyContinue
$setup = "$env:SystemRoot\System32\OneDriveSetup.exe"
if (Test-Path $setup) { & $setup /uninstall | Out-Null } else { & winget uninstall --id Microsoft.OneDrive --silent --disable-interactivity 2>&1 | Out-Null }
'@

# =====================================================================
#  DATA: PREFERENCES (switches that show the current setting and change it right away)
#  Get = is it on now? On / Off = change it. X = shows after explorer restarts.
# =====================================================================
$CdmKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer'
# Windows search keeps its settings in memory: closing it makes the next search read them again.
function Restart-Search { foreach ($p in 'SearchHost', 'SearchApp', 'StartMenuExperienceHost') { Stop-Process -Name $p -Force -ErrorAction SilentlyContinue } }
$Prefs = @(
    @{ N = 'dark theme'; D = 'dark colors for windows and apps, instead of light.'; Get = { (Get-Reg $Pers AppsUseLightTheme 1) -eq 0 }
       On = { Set-Reg $Pers AppsUseLightTheme 0; Set-Reg $Pers SystemUsesLightTheme 0 }; Off = { Set-Reg $Pers AppsUseLightTheme 1; Set-Reg $Pers SystemUsesLightTheme 1 } }
    @{ N = 'accent color on title bars'; D = 'window title bars and borders use your accent color instead of white or black.'; Get = { (Get-Reg 'HKCU:\Software\Microsoft\Windows\DWM' ColorPrevalence 0) -eq 1 }
       On = { Set-Reg 'HKCU:\Software\Microsoft\Windows\DWM' ColorPrevalence 1 }; Off = { Set-Reg 'HKCU:\Software\Microsoft\Windows\DWM' ColorPrevalence 0 } }
    @{ N = 'file extensions'; D = 'see .txt .exe .zip on every file.'; X = $true; Get = { (Get-Reg $AdvKey HideFileExt 1) -eq 0 }
       On = { Set-Reg $AdvKey HideFileExt 0 }; Off = { Set-Reg $AdvKey HideFileExt 1 } }
    @{ N = 'hidden files'; D = 'see folders like AppData.'; X = $true; Get = { (Get-Reg $AdvKey Hidden 2) -eq 1 }
       On = { Set-Reg $AdvKey Hidden 1 }; Off = { Set-Reg $AdvKey Hidden 2 } }
    @{ N = 'explorer opens to this pc'; D = 'file explorer opens on your drives instead of home.'; Get = { (Get-Reg $AdvKey LaunchTo 2) -eq 1 }
       On = { Set-Reg $AdvKey LaunchTo 1 }; Off = { Set-Reg $AdvKey LaunchTo 2 } }
    @{ N = 'explorer compact view'; D = 'less space between files.'; X = $true; Get = { (Get-Reg $AdvKey UseCompactMode 0) -eq 1 }
       On = { Set-Reg $AdvKey UseCompactMode 1 }; Off = { Set-Reg $AdvKey UseCompactMode 0 } }
    @{ N = 'full path in title bar'; D = 'file explorer shows the whole folder path (like c:\users\you\documents) at the top.'; X = $true; Get = { (Get-Reg "$CdmKey\CabinetState" FullPath 0) -eq 1 }
       On = { Set-Reg "$CdmKey\CabinetState" FullPath 1 }; Off = { Set-Reg "$CdmKey\CabinetState" FullPath 0 } }
    @{ N = 'recent files in explorer'; D = 'recent and frequent files on the home page.'; X = $true; Get = { (Get-Reg $CdmKey ShowRecent 1) -eq 1 }
       On = { Set-Reg $CdmKey ShowRecent 1; Set-Reg $CdmKey ShowFrequent 1 }; Off = { Set-Reg $CdmKey ShowRecent 0; Set-Reg $CdmKey ShowFrequent 0 } }
    @{ N = 'classic right-click menu'; D = 'shows the full menu right away, without "show more options".'; X = $true
       Get = { Test-Path 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' }
       On = { Set-Reg 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' '(default)' '' String }
       Off = { Remove-Item 'HKCU:\Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}' -Recurse -Force -ErrorAction SilentlyContinue } }
    @{ N = 'end task on right-click'; D = 'adds "end task" when you right-click an app on the taskbar.'; Get = { (Get-Reg "$AdvKey\TaskbarDeveloperSettings" TaskbarEndTask 0) -eq 1 }
       On = { Set-Reg "$AdvKey\TaskbarDeveloperSettings" TaskbarEndTask 1 }; Off = { Set-Reg "$AdvKey\TaskbarDeveloperSettings" TaskbarEndTask 0 } }
    @{ N = 'taskbar icons centered'; D = 'on: icons in the middle (windows 11 style). off: on the left, like windows 10.'; Get = { (Get-Reg $AdvKey TaskbarAl 1) -eq 1 }
       On = { Set-Reg $AdvKey TaskbarAl 1 }; Off = { Set-Reg $AdvKey TaskbarAl 0 } }
    @{ N = 'taskbar search'; D = 'off hides it. on shows the search icon.'; Get = { (Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' SearchboxTaskbarMode 1) -ne 0 }
       On = { Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' SearchboxTaskbarMode 1 }; Off = { Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' SearchboxTaskbarMode 0 } }
    @{ N = 'taskbar task view button'; D = 'the button that shows all open windows and desktops (same as win+tab).'; Get = { (Get-Reg $AdvKey ShowTaskViewButton 1) -eq 1 }
       On = { Set-Reg $AdvKey ShowTaskViewButton 1 }; Off = { Set-Reg $AdvKey ShowTaskViewButton 0 } }
    @{ N = 'taskbar widgets button'; D = 'the weather / news button.'; X = $true
       Get = { (Get-Reg $AdvKey TaskbarDa 1) -eq 1 -and (Get-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' AllowNewsAndInterests 1) -ne 0 }
       On = { Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' AllowNewsAndInterests; try { Set-Reg $AdvKey TaskbarDa 1 } catch {} }
       Off = { try { Set-Reg $AdvKey TaskbarDa 0 } catch {}; Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh' AllowNewsAndInterests 0 } }
    @{ N = 'seconds on the clock'; D = 'the taskbar clock shows seconds too.'; Get = { (Get-Reg $AdvKey ShowSecondsInSystemClock 0) -eq 1 }
       On = { Set-Reg $AdvKey ShowSecondsInSystemClock 1 }; Off = { Set-Reg $AdvKey ShowSecondsInSystemClock 0 } }
    @{ N = 'never combine taskbar buttons'; D = 'every window gets its own button with its name.'; Get = { (Get-Reg $AdvKey TaskbarGlomLevel 0) -eq 2 }
       On = { Set-Reg $AdvKey TaskbarGlomLevel 2 }; Off = { Set-Reg $AdvKey TaskbarGlomLevel 0 } }
    @{ N = 'web results in start search'; D = 'off: start search only finds things on your pc. no bing results, no "search the web" box. windows search restarts so it works right away.'
       Get = { (Get-Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' DisableSearchBoxSuggestions 0) -eq 0 -and (Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' BingSearchEnabled 1) -ne 0 }
       On = {
           Remove-Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' DisableSearchBoxSuggestions
           Remove-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' BingSearchEnabled
           Remove-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' CortanaConsent
           foreach ($n in 'DisableWebSearch', 'ConnectedSearchUseWeb', 'AllowCloudSearch') { Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' $n }
           Restart-Search }
       Off = {
           Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' DisableSearchBoxSuggestions 1
           Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' BingSearchEnabled 0
           Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' CortanaConsent 0
           $k = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search'
           Set-Reg $k DisableWebSearch 1; Set-Reg $k ConnectedSearchUseWeb 0; Set-Reg $k AllowCloudSearch 0
           Restart-Search } }
    @{ N = 'start recommendations'; D = 'suggested apps and websites in start.'; Get = { (Get-Reg $AdvKey Start_IrisRecommendations 1) -eq 1 }
       On = { Set-Reg $AdvKey Start_IrisRecommendations 1 }; Off = { Set-Reg $AdvKey Start_IrisRecommendations 0 } }
    @{ N = 'recent files in start'; D = 'start shows the files you opened lately.'; Get = { (Get-Reg $AdvKey Start_TrackDocs 1) -eq 1 }
       On = { Set-Reg $AdvKey Start_TrackDocs 1 }; Off = { Set-Reg $AdvKey Start_TrackDocs 0 } }
    @{ N = 'clipboard history (win+v)'; D = 'press win+v to paste something you copied earlier, not just the last thing.'; Get = { (Get-Reg 'HKCU:\Software\Microsoft\Clipboard' EnableClipboardHistory 0) -eq 1 }
       On = { Set-Reg 'HKCU:\Software\Microsoft\Clipboard' EnableClipboardHistory 1 }; Off = { Set-Reg 'HKCU:\Software\Microsoft\Clipboard' EnableClipboardHistory 0 } }
    @{ N = 'num lock on at startup'; D = 'the number pad works right away when the pc starts.'; Get = { "$(Get-Reg 'HKCU:\Control Panel\Keyboard' InitialKeyboardIndicators '0')" -eq '2' }
       On = { Set-Reg 'HKCU:\Control Panel\Keyboard' InitialKeyboardIndicators '2' String; Set-Reg 'Registry::HKEY_USERS\.DEFAULT\Control Panel\Keyboard' InitialKeyboardIndicators '2' String }
       Off = { Set-Reg 'HKCU:\Control Panel\Keyboard' InitialKeyboardIndicators '0' String; Set-Reg 'Registry::HKEY_USERS\.DEFAULT\Control Panel\Keyboard' InitialKeyboardIndicators '0' String } }
    @{ N = 'sticky keys shortcut'; D = 'off: no popup when you press shift 5 times in a game.'; Get = { ([int](Get-Reg 'HKCU:\Control Panel\Accessibility\StickyKeys' Flags '510') -band 4) -ne 0 }
       On = { Set-Reg 'HKCU:\Control Panel\Accessibility\StickyKeys' Flags '510' String }; Off = { Set-Reg 'HKCU:\Control Panel\Accessibility\StickyKeys' Flags '506' String } }
    @{ N = 'mouse acceleration'; D = '"enhance pointer precision". most gamers turn it off. applies after you sign out.'; Get = { "$(Get-Reg 'HKCU:\Control Panel\Mouse' MouseSpeed '1')" -eq '1' }
       On = { $m = 'HKCU:\Control Panel\Mouse'; Set-Reg $m MouseSpeed '1' String; Set-Reg $m MouseThreshold1 '6' String; Set-Reg $m MouseThreshold2 '10' String }
       Off = { $m = 'HKCU:\Control Panel\Mouse'; Set-Reg $m MouseSpeed '0' String; Set-Reg $m MouseThreshold1 '0' String; Set-Reg $m MouseThreshold2 '0' String } }
    @{ N = 'window snapping'; D = 'drag a window to an edge or corner to fill half or a quarter of the screen.'; Get = { "$(Get-Reg 'HKCU:\Control Panel\Desktop' WindowArrangementActive '1')" -eq '1' }
       On = { Set-Reg 'HKCU:\Control Panel\Desktop' WindowArrangementActive '1' String }; Off = { Set-Reg 'HKCU:\Control Panel\Desktop' WindowArrangementActive '0' String } }
    @{ N = 'long file paths'; D = 'stops errors with deep folders like node_modules.'; Get = { (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' LongPathsEnabled 0) -eq 1 }
       On = { Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' LongPathsEnabled 1 }; Off = { Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' LongPathsEnabled 0 } }
    @{ N = 'developer mode'; D = 'lets you run apps and scripts you made.'; Get = { (Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' AllowDevelopmentWithoutDevLicense 0) -eq 1 }
       On = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' AllowDevelopmentWithoutDevLicense 1 }
       Off = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' AllowDevelopmentWithoutDevLicense 0 } }
    @{ N = 'this pc on desktop'; D = 'puts the "this pc" icon (your drives) on the desktop.'; X = $true; Get = { (Get-Reg $DeskIcons '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' 1) -eq 0 }
       On = { Set-Reg $DeskIcons '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' 0 }; Off = { Set-Reg $DeskIcons '{20D04FE0-3AEA-1069-A2D8-08002B30309D}' 1 } }
    @{ N = 'recycle bin on desktop'; D = 'shows the recycle bin icon on the desktop.'; X = $true; Get = { (Get-Reg $DeskIcons '{645FF040-5081-101B-9F08-00AA002F954E}' 0) -eq 0 }
       On = { Set-Reg $DeskIcons '{645FF040-5081-101B-9F08-00AA002F954E}' 0 }; Off = { Set-Reg $DeskIcons '{645FF040-5081-101B-9F08-00AA002F954E}' 1 } }
    @{ N = 'faster menus'; D = 'menus open after 100 ms instead of 400 ms. after you sign in again.'; Get = { [int](Get-Reg 'HKCU:\Control Panel\Desktop' MenuShowDelay '400') -lt 400 }
       On = { Set-Reg 'HKCU:\Control Panel\Desktop' MenuShowDelay '100' String }; Off = { Set-Reg 'HKCU:\Control Panel\Desktop' MenuShowDelay '400' String } }
    @{ N = 'snap suggestions'; D = 'shows other windows to fill the rest of the screen after you snap one.'; Get = { (Get-Reg $AdvKey SnapAssist 1) -eq 1 }
       On = { Set-Reg $AdvKey SnapAssist 1 }; Off = { Set-Reg $AdvKey SnapAssist 0 } }
    @{ N = 'detailed sign-in messages'; D = 'shows what windows is doing while it starts and shuts down.'; Get = { (Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' VerboseStatus 0) -eq 1 }
       On = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' VerboseStatus 1 }; Off = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' VerboseStatus 0 } }
    @{ N = 'email on sign-in screen'; D = 'off: the sign-in and lock screen show only your name, not your email address (microsoft accounts).'
       Get = { (Get-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' BlockUserFromShowingAccountDetailsOnSignin 0) -ne 1 }
       On = { Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' BlockUserFromShowingAccountDetailsOnSignin }
       Off = { Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' BlockUserFromShowingAccountDetailsOnSignin 1 } }
    @{ N = 'transparency effects'; D = 'see-through start menu, taskbar and windows. off is a little lighter on old pcs.'; Get = { (Get-Reg $Pers EnableTransparency 1) -eq 1 }
       On = { Set-Reg $Pers EnableTransparency 1 }; Off = { Set-Reg $Pers EnableTransparency 0 } }
    @{ N = 'dark taskbar and start'; D = 'only the taskbar, start and notifications are dark. apps can stay light.'; Get = { (Get-Reg $Pers SystemUsesLightTheme 1) -eq 0 }
       On = { Set-Reg $Pers SystemUsesLightTheme 0 }; Off = { Set-Reg $Pers SystemUsesLightTheme 1 } }
    @{ N = 'accent color on start and taskbar'; D = 'the taskbar and start use your accent color. needs "dark taskbar and start" on.'; Get = { (Get-Reg $Pers ColorPrevalence 0) -eq 1 }
       On = { Set-Reg $Pers ColorPrevalence 1 }; Off = { Set-Reg $Pers ColorPrevalence 0 } }
    @{ N = 'blur on sign-in screen'; D = 'off: the sign-in screen shows your lock screen picture sharp instead of blurred.'
       Get = { (Get-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' DisableAcrylicBackgroundOnLogon 0) -ne 1 }
       On = { Remove-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' DisableAcrylicBackgroundOnLogon }; Off = { Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' DisableAcrylicBackgroundOnLogon 1 } }
    @{ N = 'checkboxes on files'; D = 'a small checkbox on each file in file explorer, to pick several files without holding ctrl.'; X = $true; Get = { (Get-Reg $AdvKey AutoCheckSelect 0) -eq 1 }
       On = { Set-Reg $AdvKey AutoCheckSelect 1 }; Off = { Set-Reg $AdvKey AutoCheckSelect 0 } }
    @{ N = 'no "- shortcut" on new shortcuts'; D = 'new shortcuts are called "app" instead of "app - shortcut".'; X = $true
       Get = { [bool](Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\NamingTemplates' ShortcutNameTemplate '') }
       On = { Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\NamingTemplates' ShortcutNameTemplate '"%s.lnk"' String }
       Off = { Remove-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\NamingTemplates' ShortcutNameTemplate } }
    @{ N = 'show desktop button'; D = 'click the far right corner of the taskbar to show the desktop.'; Get = { (Get-Reg $AdvKey TaskbarSd 1) -eq 1 }
       On = { Set-Reg $AdvKey TaskbarSd 1 }; Off = { Set-Reg $AdvKey TaskbarSd 0 } }
    @{ N = 'taskbar on second screens'; X = $true; D = 'with more than one screen: off removes the taskbar from your other screens, only the main screen keeps one.'; Get = { (Get-Reg $AdvKey MMTaskbarEnabled 1) -eq 1 }
       On = { Set-Reg $AdvKey MMTaskbarEnabled 1 }; Off = { Set-Reg $AdvKey MMTaskbarEnabled 0 } }
    @{ N = 'more pins in start'; D = 'start shows more pinned apps and fewer recommendations.'; X = $true; Get = { (Get-Reg $AdvKey Start_Layout 0) -eq 1 }
       On = { Set-Reg $AdvKey Start_Layout 1 }; Off = { Set-Reg $AdvKey Start_Layout 0 } }
    @{ N = 'snap layouts on maximize button'; D = 'point at a window''s maximize button to pick a layout for it.'; Get = { (Get-Reg $AdvKey EnableSnapAssistFlyout 1) -eq 1 }
       On = { Set-Reg $AdvKey EnableSnapAssistFlyout 1 }; Off = { Set-Reg $AdvKey EnableSnapAssistFlyout 0 } }
    @{ N = 'print screen opens snipping tool'; D = 'the print screen key lets you pick an area to capture. off: it copies the whole screen.'; Get = { (Get-Reg 'HKCU:\Control Panel\Keyboard' PrintScreenKeyForSnippingEnabled 1) -eq 1 }
       On = { Set-Reg 'HKCU:\Control Panel\Keyboard' PrintScreenKeyForSnippingEnabled 1 }; Off = { Set-Reg 'HKCU:\Control Panel\Keyboard' PrintScreenKeyForSnippingEnabled 0 } }
    @{ N = 'hibernate in power menu'; D = 'adds "hibernate" next to sleep and shut down. needs hibernation on.'; Get = { (Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FlyoutMenuSettings' ShowHibernateOption 0) -eq 1 }
       On = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FlyoutMenuSettings' ShowHibernateOption 1 }; Off = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\FlyoutMenuSettings' ShowHibernateOption 0 } }
    @{ N = 'sudo command'; D = 'type "sudo" before a command in a terminal to run it as admin, like on linux and mac.'; Get = { (Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Sudo' Enabled 0) -ne 0 }
       On = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Sudo' Enabled 3 }; Off = { Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Sudo' Enabled 0 } }
    @{ N = 'terminal as default console'; D = 'command prompt and powershell open in windows terminal (tabs, better font). off: the old console window.'
       Get = { (Get-Reg 'HKCU:\Console\%%Startup' DelegationConsole '') -eq '{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69}' }
       On = { Set-Reg 'HKCU:\Console\%%Startup' DelegationConsole '{2EACA947-7F5F-4CFA-BA87-8F7FBEEFBE69}' String; Set-Reg 'HKCU:\Console\%%Startup' DelegationTerminal '{E12CFF52-A866-4C77-9A90-F570A7AA2C6B}' String }
       Off = { Set-Reg 'HKCU:\Console\%%Startup' DelegationConsole '{B23D10C0-E52E-411E-9D5B-C09FDF709C7D}' String; Set-Reg 'HKCU:\Console\%%Startup' DelegationTerminal '{B23D10C0-E52E-411E-9D5B-C09FDF709C7D}' String } }
)

# =====================================================================
#  DATA: PERFORMANCE
#  The visual effects list is the same as in SystemPropertiesPerformance.exe.
#  Spi = read code (Set = write code, Mode pv/ui), Anim = min/max animation,
#  Reg = path, name, value when on, value when off, value when missing.
# =====================================================================
$Vfx = @(
    @{ K = 'ctl';    N = 'animate controls inside windows'; D = 'small animations on buttons and other controls. off feels a bit snappier.';        Spi = 0x1042; Set = 0x1043; Mode = 'pv' }
    @{ K = 'minmax'; N = 'animate windows when min/maximizing'; D = 'windows zoom in and out when you minimize or maximize them. off makes it instant.';    Anim = $true }
    @{ K = 'tbanim'; N = 'animations in the taskbar'; D = 'the taskbar animates when apps open, close or flash.';              Reg = @($AdvKey, 'TaskbarAnimations', 1, 0, 1) }
    @{ K = 'peek';   N = 'enable peek'; D = 'point at the far right end of the taskbar to see the desktop through all windows.';                            Reg = @('HKCU:\Software\Microsoft\Windows\DWM', 'EnableAeroPeek', 1, 0, 1) }
    @{ K = 'menu';   N = 'fade or slide menus into view'; D = 'menus fade or slide in. off makes them appear at once.';          Spi = 0x1002; Set = 0x1003; Mode = 'pv' }
    @{ K = 'tip';    N = 'fade or slide tooltips into view'; D = 'tooltips like this one fade in.';       Spi = 0x1016; Set = 0x1017; Mode = 'pv' }
    @{ K = 'item';   N = 'fade out menu items after clicking'; D = 'the menu item you click fades out.';     Spi = 0x1014; Set = 0x1015; Mode = 'pv' }
    @{ K = 'thsave'; N = 'save taskbar thumbnail previews'; D = 'keeps taskbar previews in memory so they show faster. uses a little more memory.';        Reg = @('HKCU:\Software\Microsoft\Windows\DWM', 'AlwaysHibernateThumbnails', 1, 0, 0) }
    @{ K = 'cursh';  N = 'shadows under mouse pointer'; D = 'a small shadow under the mouse pointer.';            Spi = 0x101A; Set = 0x101B; Mode = 'pv' }
    @{ K = 'winsh';  N = 'shadows under windows'; D = 'shadows around windows. off looks flatter and is a little lighter on old graphics cards.';                  Spi = 0x1024; Set = 0x1025; Mode = 'pv' }
    @{ K = 'thumbs'; N = 'thumbnails instead of icons'; D = 'file explorer shows previews of pictures and videos. off shows only icons (faster in big folders).';            Reg = @($AdvKey, 'IconsOnly', 0, 1, 0) }
    @{ K = 'select'; N = 'translucent selection rectangle'; D = 'the see-through blue box when you drag to select files.';        Reg = @($AdvKey, 'ListviewAlphaSelect', 1, 0, 1) }
    @{ K = 'drag';   N = 'window contents while dragging'; D = 'shows the whole window while you move it. off shows only an outline.';         Spi = 0x0026; Set = 0x0025; Mode = 'ui' }
    @{ K = 'combo';  N = 'slide open combo boxes'; D = 'drop-down lists slide open.';                 Spi = 0x1004; Set = 0x1005; Mode = 'pv' }
    @{ K = 'font';   N = 'smooth edges of screen fonts'; D = 'smooths the edges of text (cleartype). keep this on: text looks rough without it.';           Spi = 0x004A; Set = 0x004B; Mode = 'ui' }
    @{ K = 'list';   N = 'smooth-scroll list boxes'; D = 'lists scroll smoothly instead of jumping.';               Spi = 0x1006; Set = 0x1007; Mode = 'pv' }
    @{ K = 'iconsh'; N = 'drop shadows for desktop icon labels'; D = 'shadows under desktop icon names, so they stay readable on any wallpaper.';   Reg = @($AdvKey, 'ListviewShadow', 1, 0, 1) }
)
function Get-VfxOn($v) {
    if ($v.Anim) { [TkWin]::GetAnim() }
    elseif ($v.Reg) { "$(Get-Reg $v.Reg[0] $v.Reg[1] $v.Reg[4])" -eq "$($v.Reg[2])" }
    else { [TkWin]::Get([uint32]$v.Spi) }
}
function Set-VfxOn($v, [bool]$On) {
    if (-not $v.Reg) { Save-Original "vfx|$($v.K)" @{ Kind = 'vfx'; N = $v.N; Anim = [bool]$v.Anim; Set = [int]$v.Set; Mode = "$($v.Mode)"; On = [bool](Get-VfxOn $v) } }
    if ($v.Anim) { [TkWin]::SetAnim($On) }
    elseif ($v.Reg) { Set-Reg $v.Reg[0] $v.Reg[1] $(if ($On) { $v.Reg[2] } else { $v.Reg[3] }) }
    elseif ($v.Mode -eq 'ui') { [TkWin]::SetUi([uint32]$v.Set, $On) }
    else { [TkWin]::SetPv([uint32]$v.Set, $On) }
}

$PowerPlans = @(
    @{ L = 'balanced';         G = '381b4222-f694-41f0-9685-ff5bb260df2e'; M = 'balanced' }
    @{ L = 'high performance'; G = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; M = 'high perf' }
    @{ L = 'ultimate';         G = 'e9a42b02-d5df-448d-aa00-03f14749eb61'; M = 'ultimate' }
)
$PrioKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'
$GameDvr = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\GameDVR'
$Serialize = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize'

# Picker rows: Get returns the index of the current option (-1 = none of them), Set takes an index.
$PerfSegs = @(
    @{ K = 'sched'; N = 'processor scheduling'; D = 'programs: what you are using gets more cpu time (best for games and apps).'; Opts = @('programs', 'background services')
       Get = { if ((Get-Reg $PrioKey Win32PrioritySeparation 2) -eq 24) { 1 } else { 0 } }
       Set = { param($i) Set-Reg $PrioKey Win32PrioritySeparation $(if ($i -eq 1) { 24 } else { 38 }) } }
    @{ K = 'power'; Fit = @('desktop'); N = 'power plan'; D = 'high performance and ultimate keep the cpu at full speed. not for laptops on battery.'; Opts = @($PowerPlans | ForEach-Object { $_.L })
       Get = {
           $a = if ($PerfCache) { $PerfCache.Plan } else { "$(& powercfg /getactivescheme)" }
           for ($i = 0; $i -lt $PowerPlans.Count; $i++) { if ($a -match $PowerPlans[$i].G -or $a -match $PowerPlans[$i].M) { return $i } }
           -1 }
       Set = { param($i)
           Save-OpOriginal 'plan' 'power plan' (Get-ActivePlan)
           $p = $PowerPlans[$i]
           & powercfg /setactive $p.G 2>$null | Out-Null
           if ($LASTEXITCODE -ne 0) {
               $line = & powercfg /list | Where-Object { $_ -match $p.M } | Select-Object -First 1
               if ($line -match '([0-9a-f-]{36})') { $g = $Matches[1] }
               else { $g = ((& powercfg -duplicatescheme $p.G) -replace '.*GUID: (\S+).*', '$1').Trim() }
               & powercfg /setactive $g | Out-Null
           } } }
)
# DirectX settings for games live in one text value: "Name=1;Name2=0;"
$DxKey = 'HKCU:\Software\Microsoft\DirectX\UserGpuPreferences'
function Get-DxFlag([string]$Name) { "$(Get-Reg $DxKey DirectXUserGlobalSettings '')" -match "(^|;)$Name=1" }
function Set-DxFlag([string]$Name, [bool]$On) {
    $parts = @("$(Get-Reg $DxKey DirectXUserGlobalSettings '')" -split ';' | Where-Object { $_ -and $_ -notmatch "^$Name=" })
    $parts += "$Name=$([int]$On)"
    Set-Reg $DxKey DirectXUserGlobalSettings (($parts -join ';') + ';') String
}
# Services: on = starts with windows, off = stopped and disabled.
function Get-SvcOn([string]$Name) { $s = Get-Service $Name -ErrorAction SilentlyContinue; $s -and $s.StartType -ne 'Disabled' }
function Set-SvcOn([string]$Name, [bool]$On) {
    Save-SvcOriginal $Name
    if ($On) { Set-Service $Name -StartupType Automatic; Start-Service $Name -ErrorAction SilentlyContinue }
    else { Stop-Service $Name -Force -ErrorAction SilentlyContinue; Set-Service $Name -StartupType Disabled }
}
# One setting of the active power plan (AC and battery).
$UsbSub = '2a737441-1930-4402-8d77-b2bebba308a3'; $UsbSet = '48e6b7a6-50f5-4782-a5d4-53bb8f07e226'
$MmKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'

# One setting of the active power plan, plugged in (AC) only. /qh also reads hidden settings.
$ProcSub = '54533251-82be-4824-96c1-47b60b740d00'
function Get-PwrAc([string]$Sub, [string]$Set) {
    if ($PerfCache -and $PerfCache.Pwr.ContainsKey("$Sub|$Set".ToLower())) { return $PerfCache.Pwr["$Sub|$Set".ToLower()] }   # while the page is built
    $q = "$(& powercfg /qh SCHEME_CURRENT $Sub $Set)"
    if ($q -match 'Current AC Power Setting Index:\s*0x([0-9a-fA-F]+)') { [Convert]::ToInt64($Matches[1], 16) } else { $null }
}
function Set-PwrAc([string]$Sub, [string]$Set, [int]$Value, [string]$Label) {
    $plan = Get-ActivePlan
    $old = Get-PwrAc $Sub $Set
    if ($null -ne $old) { Save-Original "pwr|$plan|$Set" @{ Kind = 'pwr'; N = $Label; Plan = $plan; Sub = $Sub; Set = $Set; AC = $old } }
    & powercfg /setacvalueindex SCHEME_CURRENT $Sub $Set $Value | Out-Null
    & powercfg /setactive SCHEME_CURRENT | Out-Null
}
# Network adapters that have an address (for nagle).
function Get-NetIfKeys {
    $root = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces'
    @(Get-ChildItem -LiteralPath $root -ErrorAction SilentlyContinue | Where-Object {
        $ip = "$($_.GetValue('DhcpIPAddress'))$(@($_.GetValue('IPAddress')) -join '')"
        $ip -and $ip -notmatch '^(0\.0\.0\.0)+$'
    } | ForEach-Object { "$root\$($_.PSChildName)" })
}
$HvciKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity'

# Startup apps: the same on/off that task manager > startup uses (StartupApproved), so nothing is deleted.
$SaRoot = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
$StartupNames = @{ SecurityHealth = 'windows security icon'; RtkAudUService = 'realtek audio service'; OneDrive = 'onedrive'; GoogleChromeAutoLaunch = 'google chrome'; 'BraveSoftware Update' = 'brave updater'; MicrosoftEdgeAutoLaunch = 'microsoft edge'; EpicGamesLauncher = 'epic games launcher' }
function Get-StartupItems {
    $list = @()
    foreach ($src in @(
            @{ Hive = 'HKCU:'; Run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'; Sa = 'Run'; Who = 'you' }
            @{ Hive = 'HKLM:'; Run = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run'; Sa = 'Run'; Who = 'all users' }
            @{ Hive = 'HKLM:'; Run = 'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; Sa = 'Run32'; Who = 'all users' })) {
        $k = Get-Item -LiteralPath $src.Run -ErrorAction SilentlyContinue; if (-not $k) { continue }
        foreach ($n in $k.GetValueNames()) {
            if (-not $n) { continue }
            $list += @{ Kind = 'reg'; Name = $n; Cmd = "$($k.GetValue($n))"; Sa = "$($src.Hive)\$SaRoot\$($src.Sa)"; Who = $src.Who }
        }
    }
    foreach ($src in @(@{ Dir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"; Hive = 'HKCU:'; Who = 'you' }
                       @{ Dir = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup"; Hive = 'HKLM:'; Who = 'all users' })) {
        foreach ($f in Get-ChildItem -LiteralPath $src.Dir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' }) {
            $list += @{ Kind = 'reg'; Name = $f.Name; Label = $f.BaseName; Cmd = $f.FullName; Sa = "$($src.Hive)\$SaRoot\StartupFolder"; Who = $src.Who }
        }
    }
    # store apps (terminal, spotify, teams...) keep their own startup switch
    $sa = 'HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData'
    foreach ($pkg in Get-ChildItem -LiteralPath $sa -ErrorAction SilentlyContinue) {
        foreach ($task in Get-ChildItem -LiteralPath $pkg.PSPath -ErrorAction SilentlyContinue | Where-Object { $null -ne $_.GetValue('State') }) {
            $fam = ($pkg.PSChildName -split '_')[0]; $short = ($fam -split '\.')[-1]
            $list += @{ Kind = 'store'; Name = $task.PSChildName; Label = (($short -creplace '([a-z])([A-Z])', '$1 $2').ToLower() + ' (store app)')
                        Cmd = $fam; Key = "$sa\$($pkg.PSChildName)\$($task.PSChildName)"; Who = 'you' }
        }
    }
    foreach ($s in $list) {
        $base = $s.Name -replace '_[0-9A-F]{16,}$', ''
        if ($StartupNames[$base]) { $s.Label = $StartupNames[$base] } elseif (-not $s.Label) { $s.Label = $base }
        $s.Label = $s.Label.ToLower()
    }
    $list
}
function Test-StartupOn($s) {
    if ($s.Kind -eq 'store') { return (Get-Reg $s.Key State 2) -in 2, 4 }
    $b = Get-Reg $s.Sa $s.Name $null
    -not $b -or ([int]@($b)[0] % 2 -eq 0)
}
function Set-StartupOn($s, [bool]$On) {
    if ($s.Kind -eq 'store') { Set-Reg $s.Key State $(if ($On) { 2 } else { 1 }); return }
    $bytes = if ($On) { [byte[]](2, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) } else { [byte[]](@(3, 0, 0, 0) + [BitConverter]::GetBytes([DateTime]::Now.ToFileTime())) }
    Set-Reg $s.Sa $s.Name $bytes Binary
}

# G = group (and panel) the switch shows under.
$PerfToggles = @(
    # left panel, under the visual effects
    @{ G = 'display and games'; K = 'winopt'; N = 'optimizations for windowed games'; D = 'lower latency for games in windowed and borderless mode.'
       Get = { Get-DxFlag 'SwapEffectUpgradeEnable' }; Set = { param($on) Set-DxFlag 'SwapEffectUpgradeEnable' $on } }
    @{ G = 'display and games'; K = 'vrr'; N = 'variable refresh rate'; D = 'g-sync / freesync for games that do not turn it on themselves.'
       Get = { Get-DxFlag 'VRROptimizeEnable' }; Set = { param($on) Set-DxFlag 'VRROptimizeEnable' $on } }
    @{ G = 'display and games'; K = 'fso'; N = 'fullscreen optimizations'; D = 'off can lower input lag in some older fullscreen games.'
       Get = { (Get-Reg 'HKCU:\System\GameConfigStore' GameDVR_FSEBehaviorMode 0) -ne 2 }
       Set = { param($on) $k = 'HKCU:\System\GameConfigStore'
               if ($on) { Set-Reg $k GameDVR_FSEBehaviorMode 0; Set-Reg $k GameDVR_HonorUserFSEBehaviorMode 0 }
               else { Set-Reg $k GameDVR_FSEBehaviorMode 2; Set-Reg $k GameDVR_HonorUserFSEBehaviorMode 1; Set-Reg $k GameDVR_FSEBehavior 2; Set-Reg $k GameDVR_DXGIHonorFSEWindowsCompatible 1 } } }
    @{ G = 'display and games'; K = 'transp'; N = 'transparency effects'; Get = { (Get-Reg $Pers EnableTransparency 1) -eq 1 }
       Set = { param($on) Set-Reg $Pers EnableTransparency ([int]$on) } }

    # right panel
    @{ G = 'cpu and power'; K = 'throttle'; Fit = @('desktop'); N = 'power throttling'; D = 'windows slows background apps to save power. off keeps them at full speed. not for laptops.'
       Get = { (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' PowerThrottlingOff 0) -ne 1 }
       Set = { param($on) if ($on) { Remove-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' PowerThrottlingOff } else { Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' PowerThrottlingOff 1 } } }
    @{ G = 'cpu and power'; K = 'usb'; Fit = @('desktop'); N = 'usb selective suspend'; D = 'off stops usb mice, headsets and controllers from going to sleep. set on the active power plan.'
       Get = { (Get-PwrAc $UsbSub $UsbSet) -eq 1 }
       Set = { param($on) $v = [int]$on
               $q = "$(& powercfg /q SCHEME_CURRENT $UsbSub $UsbSet)"
               $ac = if ($q -match 'Current AC Power Setting Index:\s*0x([0-9a-fA-F]+)') { [Convert]::ToInt32($Matches[1], 16) } else { 1 }
               $dc = if ($q -match 'Current DC Power Setting Index:\s*0x([0-9a-fA-F]+)') { [Convert]::ToInt32($Matches[1], 16) } else { 1 }
               $plan = Get-ActivePlan
               Save-Original "usb|$plan" @{ Kind = 'usb'; N = 'usb selective suspend'; Plan = $plan; AC = $ac; DC = $dc }
               & powercfg /setacvalueindex SCHEME_CURRENT $UsbSub $UsbSet $v | Out-Null; & powercfg /setdcvalueindex SCHEME_CURRENT $UsbSub $UsbSet $v | Out-Null
               & powercfg /setactive SCHEME_CURRENT | Out-Null } }
    @{ G = 'cpu and power'; K = 'cpumin'; N = 'full cpu speed when plugged in'; D = 'the cpu never drops below its full clock speed while plugged in (minimum processor state 100%). a bit more heat and power use. battery is not changed.'
       Get = { (Get-PwrAc $ProcSub '893dee8e-2bef-41e0-89c6-b55d0929964c') -ge 100 }
       Set = { param($on) Set-PwrAc $ProcSub '893dee8e-2bef-41e0-89c6-b55d0929964c' $(if ($on) { 100 } else { 5 }) 'minimum processor state' } }
    @{ G = 'cpu and power'; K = 'parking'; Fit = @('desktop'); N = 'cpu core parking'; D = 'windows puts cpu cores to sleep when it thinks they are not needed. off keeps every core awake, for steadier fps. not for laptops.'
       Get = { $v = Get-PwrAc $ProcSub '0cc5b647-c1df-4637-891a-dec35c318583'; $null -ne $v -and $v -lt 100 }
       Set = { param($on) Set-PwrAc $ProcSub '0cc5b647-c1df-4637-891a-dec35c318583' $(if ($on) { 10 } else { 100 }) 'cpu core parking' } }
    @{ G = 'cpu and power'; K = 'pcie'; Fit = @('desktop'); N = 'pci express power saving'; D = 'saves power on the link to the graphics card and nvme drives. off can stop small stutters. not for laptops.'
       Get = { $v = Get-PwrAc '501a4d13-42af-4429-9fd1-a8218c268e20' 'ee12f906-d277-404b-b6da-e5fa1a576df5'; $null -eq $v -or $v -ne 0 }
       Set = { param($on) Set-PwrAc '501a4d13-42af-4429-9fd1-a8218c268e20' 'ee12f906-d277-404b-b6da-e5fa1a576df5' $(if ($on) { 1 } else { 0 }) 'pci express power saving' } }
    @{ G = 'cpu and power'; K = 'sleep'; N = 'sleep when plugged in'; D = 'the pc goes to sleep when you leave it. off: it never sleeps while plugged in (the screen still turns off). good for downloads and game servers.'
       Get = { $v = Get-PwrAc '238c9fa8-0aad-41ed-83f4-97be242c8f20' '29f6c1db-86da-48c5-9fdb-f2b67b1f44da'; $null -eq $v -or $v -ne 0 }
       Set = { param($on) Set-PwrAc '238c9fa8-0aad-41ed-83f4-97be242c8f20' '29f6c1db-86da-48c5-9fdb-f2b67b1f44da' $(if ($on) { 1800 } else { 0 }) 'sleep when plugged in' } }
    @{ G = 'gaming'; K = 'game'; N = 'game mode'; D = 'windows gives the game priority and pauses updates while you play.'
       Get = { (Get-Reg 'HKCU:\Software\Microsoft\GameBar' AutoGameModeEnabled 1) -eq 1 }
       Set = { param($on) Set-Reg 'HKCU:\Software\Microsoft\GameBar' AutoGameModeEnabled ([int]$on) } }
    @{ G = 'gaming'; K = 'gpu'; N = 'hardware gpu scheduling'; D = 'lower latency on newer graphics cards. needs a restart.'; Restart = $true
       Get = { (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' HwSchMode 1) -eq 2 }
       Set = { param($on) Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' HwSchMode $(if ($on) { 2 } else { 1 }) } }
    @{ G = 'gaming'; K = 'prio'; N = 'game priority boost'; D = 'games get more cpu and gpu time than background tasks, and windows keeps less cpu in reserve.'
       Get = { (Get-Reg "$MmKey\Tasks\Games" Priority 2) -eq 6 -and (Get-Reg $MmKey SystemResponsiveness 20) -le 10 }
       Set = { param($on) $g = "$MmKey\Tasks\Games"
               if ($on) { Set-Reg $g 'GPU Priority' 8; Set-Reg $g Priority 6; Set-Reg $g 'Scheduling Category' 'High' String; Set-Reg $g 'SFIO Priority' 'High' String; Set-Reg $MmKey SystemResponsiveness 10 }
               else { Set-Reg $g 'GPU Priority' 8; Set-Reg $g Priority 2; Set-Reg $g 'Scheduling Category' 'Medium' String; Set-Reg $g 'SFIO Priority' 'Normal' String; Set-Reg $MmKey SystemResponsiveness 20 } } }
    @{ G = 'gaming'; K = 'dvr'; N = 'background game recording'; D = 'game bar records the last minutes of play all the time. costs some fps.'
       Get = { (Get-Reg 'HKCU:\System\GameConfigStore' GameDVR_Enabled 1) -eq 1 -and (Get-Reg $GameDvr AppCaptureEnabled 1) -eq 1 }
       Set = { param($on) Set-Reg 'HKCU:\System\GameConfigStore' GameDVR_Enabled ([int]$on); Set-Reg $GameDvr AppCaptureEnabled ([int]$on) } }
    @{ G = 'network'; K = 'netthrottle'; N = 'network throttling'; D = 'windows limits network traffic while media plays. off can help online games.'
       Get = { "$(Get-Reg $MmKey NetworkThrottlingIndex 10)" -notin '-1', '4294967295' }
       Set = { param($on) Set-Reg $MmKey NetworkThrottlingIndex $(if ($on) { 10 } else { -1 }) } }
    @{ G = 'network'; K = 'nagle'; N = 'nagle (packet bundling)'; D = 'windows bundles small network packets together. off sends them right away, which can lower ping in online games. downloads are not slower.'
       Get = { $k = Get-NetIfKeys; if (-not $k) { return $true }
               @($k | Where-Object { (Get-Reg $_ TcpAckFrequency 0) -eq 1 -and (Get-Reg $_ TCPNoDelay 0) -eq 1 }).Count -lt $k.Count }
       Set = { param($on) foreach ($k in Get-NetIfKeys) {
                   if ($on) { Remove-Reg $k TcpAckFrequency; Remove-Reg $k TCPNoDelay } else { Set-Reg $k TcpAckFrequency 1; Set-Reg $k TCPNoDelay 1 } } } }
    @{ G = 'memory'; K = 'memcomp'; N = 'memory compression'; D = 'windows squeezes ram that is not in use, so more fits. costs a little cpu. with 16 gb or more, off can feel a bit smoother. needs a restart.'; Restart = $true
       Get = { if ($PerfCache -and $null -ne $PerfCache.MemComp) { return $PerfCache.MemComp }; [bool](Get-MMAgent -ErrorAction Stop).MemoryCompression }
       Set = { param($on) Save-OpOriginal 'memcomp' 'memory compression' ([bool](Get-MMAgent).MemoryCompression)
               if ($on) { Enable-MMAgent -MemoryCompression } else { Disable-MMAgent -MemoryCompression } } }
    @{ G = 'caution'; K = 'hvci'; N = 'memory integrity'; D = 'a windows security feature (core isolation) that blocks bad drivers. off often gives 5-10% more fps in games, but your pc is less protected. needs a restart.'; Restart = $true
       Get = { $v = Get-Reg $HvciKey Enabled $null
               if ($null -ne $v) { return $v -eq 1 }
               if ($PerfCache) { return [bool]$PerfCache.Hvci }
               try { @((Get-CimInstance -Namespace root\Microsoft\Windows\DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop).SecurityServicesRunning) -contains 2 } catch { $false } }
       Set = { param($on) Set-Reg $HvciKey Enabled ([int]$on) } }
    @{ G = 'startup and services'; K = 'delay'; N = 'startup app delay'; D = 'windows waits a few seconds before starting your startup apps.'
       Get = { (Get-Reg $Serialize StartupDelayInMSec 1) -ne 0 }
       Set = { param($on) if ($on) { Remove-Reg $Serialize StartupDelayInMSec } else { Set-Reg $Serialize StartupDelayInMSec 0 } } }
    @{ G = 'startup and services'; K = 'sysmain'; N = 'sysmain (superfetch)'; D = 'preloads apps you use often into ram. off can help on old hard drives, makes no difference on an ssd.'
       Get = { Get-SvcOn 'SysMain' }; Set = { param($on) Set-SvcOn 'SysMain' $on } }
    @{ G = 'startup and services'; K = 'search'; N = 'search indexing'; D = 'off means less disk use in the background. searching files in start and explorer gets slower.'
       Get = { Get-SvcOn 'WSearch' }; Set = { param($on) Set-SvcOn 'WSearch' $on } }
    @{ G = 'startup and services'; K = 'spooler'; N = 'print spooler'; D = 'turn off if you never print. printing stops working while it is off.'
       Get = { Get-SvcOn 'Spooler' }; Set = { param($on) Set-SvcOn 'Spooler' $on } }
    @{ G = 'storage'; K = 'lastaccess'; N = 'last access time stamps'; D = 'ntfs writes down the time every file is opened. off means a little less disk writing.'
       Get = { "$(& fsutil behavior query disablelastaccess)" -match '=\s*[02]\b' }
       Set = { param($on)
               if ("$(& fsutil behavior query disablelastaccess)" -match '=\s*(\d)') { Save-OpOriginal 'lastaccess' 'last access time stamps' ([int]$Matches[1]) }
               & fsutil behavior set disablelastaccess $(if ($on) { 0 } else { 1 }) | Out-Null } }
)
# Presets: V = visual effects left on (all others off), then the other settings.
# A setting missing from a preset is left as it is.
$AllVfx = @($Vfx | ForEach-Object { $_.K })
$Presets = [ordered]@{
    'best looks'  = @{ D = 'every effect on, like a new windows install.'; V = $AllVfx
                       S = @{ sched = 0; power = 0 }; T = @{ transp = $true; game = $true } }
    'balanced'    = @{ D = 'no animations, keeps what makes windows look clean.'; V = @('peek', 'winsh', 'thumbs', 'select', 'drag', 'font', 'iconsh')
                       S = @{ sched = 0; power = 0 }; T = @{ transp = $true; game = $true } }
    'performance' = @{ D = 'effects off except smooth fonts and thumbnails. full cpu speed.'; V = @('thumbs', 'font')
                       S = @{ sched = 0; power = 1 }; T = @{ transp = $false; game = $true; delay = $false; throttle = $false; prio = $true; netthrottle = $false; cpumin = $true; parking = $false } }
    'gaming'      = @{ D = 'performance, plus game settings: gpu scheduling, no recording, no usb sleep.'; V = @('thumbs', 'font')
                       S = @{ sched = 0; power = 2 }; T = @{ transp = $false; game = $true; gpu = $true; dvr = $false; delay = $false; throttle = $false; usb = $false; prio = $true; netthrottle = $false; winopt = $true; cpumin = $true; parking = $false; pcie = $false; nagle = $false } }
}
# =====================================================================
#  DATA: FIXES
#  One button each. Ask = confirm first. C runs in the background, Log writes to the log.
# =====================================================================
$Fixes = [ordered]@{
    'info and safety' = @(
        @{ N = 'show pc info'; D = 'cpu, graphics, memory, drives and windows version, in the log.'; C = @'
$os = Get-CimInstance Win32_OperatingSystem; $cs = Get-CimInstance Win32_ComputerSystem
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Log "windows:  $($os.Caption) $($cv.DisplayVersion) (build $($cv.CurrentBuild).$($cv.UBR))"
Log "pc:       $($cs.Manufacturer) $($cs.Model)"
foreach ($c in Get-CimInstance Win32_Processor) { Log "cpu:      $($c.Name.Trim()) ($($c.NumberOfCores) cores, $($c.NumberOfLogicalProcessors) threads)" }
foreach ($g in Get-CimInstance Win32_VideoController) { Log "graphics: $($g.Name) (driver $($g.DriverVersion))" }
$ram = Get-CimInstance Win32_PhysicalMemory
Log ("memory:   {0:N0} gb, {1} sticks, {2} mhz" -f (($ram | Measure-Object Capacity -Sum).Sum / 1GB), @($ram).Count, ($ram | Select-Object -First 1).ConfiguredClockSpeed)
foreach ($d in Get-PhysicalDisk) { Log ("drive:    {0} ({1:N0} gb, {2}, {3})" -f $d.FriendlyName, ($d.Size / 1GB), $d.MediaType, $d.HealthStatus) }
foreach ($v in Get-Volume | Where-Object { $_.DriveLetter -and $_.Size }) { Log ("space:    {0}: {1:N0} of {2:N0} gb free" -f $v.DriveLetter, ($v.SizeRemaining / 1GB), ($v.Size / 1GB)) }
$up = (Get-Date) - $os.LastBootUpTime
Log ("uptime:   {0} days {1} hours" -f $up.Days, $up.Hours)
'@ }
        @{ N = 'battery report'; Fit = @('laptop'); D = 'laptops: battery wear and use over time. saved on the desktop and opened.'; C = @'
if (-not (Get-CimInstance Win32_Battery)) { Log 'this pc has no battery.'; return }
$f = Join-Path ([Environment]::GetFolderPath('Desktop')) 'battery-report.html'
& powercfg /batteryreport /output $f | Out-Null
Start-Process $f
Log "saved to $f"
'@ }
        @{ N = 'create restore point'; D = 'saves a point you can roll windows back to. do this before big changes.'; C = @'
Enable-ComputerRestore -Drive "$env:SystemDrive\"
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore' SystemRestorePointCreationFrequency 0 -Type DWord
Checkpoint-Computer -Description "boltkit $(Get-Date -Format 'yyyy-MM-dd HH:mm')" -RestorePointType MODIFY_SETTINGS
Log 'restore point created.'
'@ }
    )
    'clean up' = @(
        @{ N = 'disk cleanup'; D = 'runs windows disk cleanup on everything safe: update files, logs, caches, thumbnails, recycle bin. keeps your downloads. takes a few minutes.'; C = $DiskCleanCode }
        @{ N = 'clean temp files'; D = 'empties the temp folders and the recycle bin.'; C = (New-CleanCode @'
foreach ($d in $env:TEMP, "$env:windir\Temp") { Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
Clear-RecycleBin -Force -ErrorAction SilentlyContinue
'@) }
        @{ N = 'clean update leftovers'; D = 'removes old versions of windows files kept after updates (component store). takes a few minutes.'; C = (New-CleanCode @'
Log 'cleaning... (this can take 5 minutes)'
& DISM.exe /Online /Cleanup-Image /StartComponentCleanup | Out-Null
'@) }
        @{ N = 'clean update downloads'; D = 'deletes windows update files that were already downloaded. windows downloads them again if it still needs them.'; C = (New-CleanCode @'
Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
Get-ChildItem "$env:windir\SoftwareDistribution\Download" -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
Start-Service wuauserv -ErrorAction SilentlyContinue
'@) }
        @{ N = 'clean delivery optimization'; D = 'deletes update files kept to share with other pcs.'; C = (New-CleanCode @'
try { Delete-DeliveryOptimizationCache -Force -ErrorAction Stop }
catch { Get-ChildItem "$env:windir\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache" -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue }
'@) }
        @{ N = 'clean shader cache'; D = 'deletes directx, nvidia, amd and intel shader caches. fixes some game stutter or glitches after a driver update. games are a bit slower the first time after.'; C = (New-CleanCode @'
$la = $env:LOCALAPPDATA
foreach ($d in "$la\D3DSCache", "$la\NVIDIA\DXCache", "$la\NVIDIA\GLCache", "$la\AMD\DxCache", "$la\AMD\DxcCache", "$la\AMD\GLCache", "$la\AMD\VkCache", "$la\Intel\ShaderCache", "$env:USERPROFILE\AppData\LocalLow\NVIDIA\PerDriverVersion\DXCache") {
    if (Test-Path $d) { Get-ChildItem $d -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue; Log "    cleaned $d" }
}
'@) }
        @{ N = 'clean crash dumps'; D = 'deletes crash dumps and error reports. they can take several gb after a blue screen.'; C = (New-CleanCode @'
foreach ($d in "$env:windir\MEMORY.DMP", "$env:windir\Minidump", "$env:windir\LiveKernelReports", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$env:LOCALAPPDATA\CrashDumps") {
    if (Test-Path $d) { Remove-Item $d -Recurse -Force -ErrorAction SilentlyContinue }
}
'@) }
        @{ N = 'clean browser caches'; D = 'empties the cache of chrome, edge, brave and firefox. keeps passwords, history and sign-ins. close the browsers first: open ones are skipped.'; C = (New-CleanCode @'
$la = $env:LOCALAPPDATA
$list = @(
    @{ N = 'chrome'; P = 'chrome'; D = "$la\Google\Chrome\User Data" }
    @{ N = 'edge';   P = 'msedge'; D = "$la\Microsoft\Edge\User Data" }
    @{ N = 'brave';  P = 'brave';  D = "$la\BraveSoftware\Brave-Browser\User Data" }
)
foreach ($b in $list) {
    if (-not (Test-Path $b.D)) { continue }
    if (Get-Process $b.P -ErrorAction SilentlyContinue) { Log "    skipped $($b.N): it is open (close it, or it may run in the background)"; continue }
    foreach ($p in Get-ChildItem $b.D -Directory | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' }) {
        foreach ($c in 'Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage') { Remove-Item (Join-Path $p.FullName $c) -Recurse -Force -ErrorAction SilentlyContinue }
    }
    Log "    cleaned $($b.N)"
}
if (Test-Path "$la\Mozilla\Firefox\Profiles") {
    if (Get-Process firefox -ErrorAction SilentlyContinue) { Log '    skipped firefox: it is open' }
    else { Get-ChildItem "$la\Mozilla\Firefox\Profiles\*\cache2" -Directory -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue; Log '    cleaned firefox' }
}
'@) }
        @{ N = 'remove old windows'; Ask = 'deletes windows.old. you can no longer go back to your previous windows version. continue?'
           D = 'deletes windows.old, the copy of your previous windows kept after a big update. often 10+ gb. you can no longer roll back.'; C = (New-CleanCode @'
$old = "$env:SystemDrive\Windows.old"
if (-not (Test-Path $old)) { Log 'there is no windows.old on this pc.'; return }
$k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches\Previous Installations'
Set-ItemProperty $k StateFlags0778 2 -Type DWord -ErrorAction SilentlyContinue
Log 'removing windows.old... (a few minutes)'
Start-Process cleanmgr.exe '/sagerun:778' -Wait -WindowStyle Hidden
Remove-ItemProperty $k StateFlags0778 -ErrorAction SilentlyContinue
if (Test-Path $old) {
    & takeown.exe /F $old /R /A /D Y | Out-Null
    & icacls.exe $old /grant '*S-1-5-32-544:F' /T /C /Q | Out-Null
    Remove-Item $old -Recurse -Force -ErrorAction SilentlyContinue
}
if (Test-Path $old) { Log 'some files in windows.old could not be removed. restart and run this again.' } else { Log 'windows.old removed.' }
'@) }
    )
    'disk' = @(
        @{ N = 'show what uses space'; D = 'lists free space on each drive and the size of the usual space hogs (temp, updates, caches, windows.old, hibernation file, your folders). changes nothing.'; C = @'
foreach ($v in Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size }) { Log ("{0}:  {1:N1} of {2:N1} gb free" -f $v.DriveLetter, ($v.SizeRemaining / 1GB), ($v.Size / 1GB)) }
function Get-Gb($Paths) { $s = 0; foreach ($p in @($Paths)) { $i = Get-ChildItem -LiteralPath (Split-Path $p) -Force -Filter (Split-Path $p -Leaf) -ErrorAction SilentlyContinue | Select-Object -First 1; if (-not $i) { continue }; if ($i.PSIsContainer) { $s += (Get-ChildItem -LiteralPath $i.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum } else { $s += $i.Length } }; $s / 1GB }
$sd = $env:SystemDrive; $la = $env:LOCALAPPDATA
$list = [ordered]@{
    'temp files'               = @($env:TEMP, "$env:windir\Temp")
    'recycle bin'              = "$sd\`$Recycle.Bin"
    'update downloads'         = "$env:windir\SoftwareDistribution\Download"
    'delivery optimization'    = "$env:windir\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization"
    'crash dumps and reports'  = @("$env:windir\MEMORY.DMP", "$env:windir\Minidump", "$env:windir\LiveKernelReports", "$env:ProgramData\Microsoft\Windows\WER", "$la\CrashDumps")
    'shader caches'            = @("$la\D3DSCache", "$la\NVIDIA\DXCache", "$la\NVIDIA\GLCache", "$la\AMD\DxCache", "$la\AMD\DxcCache", "$la\AMD\GLCache", "$la\AMD\VkCache", "$la\Intel\ShaderCache")
    'old windows (windows.old)' = "$sd\Windows.old"
    'hibernation file'         = "$sd\hiberfil.sys"
    'page file'                = "$sd\pagefile.sys"
}
Log 'measuring... (can take a minute)'
foreach ($n in $list.Keys) { $g = Get-Gb $list[$n]; if ($g -ge 0.01) { Log ("  {0,-27} {1,7:N2} gb" -f $n, $g) } }
Log 'your folders:'
foreach ($n in 'Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music', 'AppData') { $g = Get-Gb (Join-Path $env:USERPROFILE $n); if ($g -ge 0.01) { Log ("  {0,-27} {1,7:N2} gb" -f $n.ToLower(), $g) } }
'@ }
        @{ N = 'optimize drives'; D = 'trims ssds and defragments hard drives, like windows does on its schedule. safe to run any time.'; C = @'
foreach ($v in Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.FileSystemType -in 'NTFS', 'ReFS' }) {
    Log "optimizing $($v.DriveLetter):..."
    try { Optimize-Volume -DriveLetter $v.DriveLetter -ErrorAction Stop; Log "    $($v.DriveLetter): done" } catch { Log "    $($v.DriveLetter): FAILED: $($_.Exception.Message)" }
}
'@ }
        @{ N = 'check disk health'; D = 'reads the drive health and scans c: for errors without changing anything.'; C = @'
Get-PhysicalDisk | ForEach-Object { Log ("{0,-34} {1}  ({2})" -f $_.FriendlyName, $_.HealthStatus, $_.MediaType) }
Log 'scanning c: (read only)...'
$o = & chkdsk.exe "$env:SystemDrive" /scan 2>&1 | Out-String
$r = $o -split "`r?`n" | Where-Object { $_ -match 'found no problems|found problems|errors' } | Select-Object -Last 1
if ($r) { Log "    $($r.Trim())" } else { Log '    done.' }
'@ }
        @{ N = 'fix disk errors at restart'; Ask = 'windows will check and repair c: the next time the pc starts. that start takes longer (sometimes 10+ minutes). continue?'
           D = 'use when "check disk health" finds problems. the repair runs when the pc restarts.'; C = @'
$o = & cmd.exe /c "echo Y| chkdsk $env:SystemDrive /f" 2>&1 | Out-String
if ($o -match 'next time the system restarts|will be checked') { Log 'disk repair scheduled. restart the pc to run it.' }
else { Log ($o.Trim() -split "`r?`n" | Select-Object -Last 1) }
'@ }
    )
    'drivers' = @(
        @{ N = 'install missing drivers'; Ask = 'searches windows update for missing and newer drivers and installs them. this can take a few minutes. continue?'
           D = 'finds missing and newer drivers on windows update (microsoft''s official source) and installs them.'; C = @'
$pol = Get-ItemProperty 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate' -ErrorAction SilentlyContinue
if ($pol.ExcludeWUDriversInQualityUpdate -eq 1) { Log 'note: the "driver updates - disable" tweak is on, so windows update may skip drivers.' }
$s = New-Object -ComObject Microsoft.Update.Session
$s.ClientApplicationID = 'boltkit'
$searcher = $s.CreateUpdateSearcher()
$searcher.ServerSelection = 2
Log 'searching windows update for drivers...'
$r = $searcher.Search("IsInstalled=0 and Type='Driver' and IsHidden=0")
if (-not $r.Updates.Count) { Log 'no missing or newer drivers found. all good.'; return }
$list = New-Object -ComObject Microsoft.Update.UpdateColl
foreach ($u in $r.Updates) { Log "  found: $($u.Title)"; if (-not $u.EulaAccepted) { $u.AcceptEula() }; [void]$list.Add($u) }
$n = $list.Count
for ($k = 0; $k -lt $n; $k++) {
    $one = New-Object -ComObject Microsoft.Update.UpdateColl; [void]$one.Add($list.Item($k))
    $title = $list.Item($k).Title
    Log "($($k + 1)/$n) $title..."
    try {
        $d = $s.CreateUpdateDownloader(); $d.Updates = $one; [void]$d.Download()
        $i = $s.CreateUpdateInstaller(); $i.Updates = $one; $res = $i.Install()
        $code = [int]$res.GetUpdateResult(0).ResultCode
        Log $(if ($code -eq 2) { '    installed' } elseif ($code -eq 3) { '    installed, with some errors' } else { "    FAILED (result $code)" })
        if ($res.RebootRequired) { $reboot = $true }
    } catch { Log "    FAILED: $($_.Exception.Message)" }
}
if ($reboot) { Log 'restart the pc to finish installing the drivers.' }
'@ }
        @{ N = 'fix problem devices'; D = 'finds devices with a problem (the yellow mark in device manager), rescans them and restarts them, then checks again.'; C = @'
$why = @{ 1 = 'not set up'; 3 = 'driver may be broken'; 10 = 'can not start'; 12 = 'not enough resources'; 14 = 'needs a restart'; 18 = 'needs its driver reinstalled'
          19 = 'settings broken'; 21 = 'being removed'; 22 = 'turned off'; 24 = 'not found or not working'; 28 = 'no driver installed'; 31 = 'driver did not load'
          32 = 'driver turned off'; 37 = 'driver failed'; 39 = 'driver missing or broken'; 40 = 'driver settings broken'; 41 = 'driver loaded but device not found'
          43 = 'stopped after reporting a problem'; 48 = 'driver blocked'; 52 = 'driver not signed' }
function Get-Bad { @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -ne 45 }) }
$bad = Get-Bad
if (-not $bad.Count) { Log 'no devices with problems. all good.'; return }
Log "$($bad.Count) devices with a problem:"
foreach ($d in $bad) { $c = [int]$d.ConfigManagerErrorCode; Log "  $(if ($d.Name) { $d.Name } else { $d.DeviceID }): $(if ($why[$c]) { $why[$c] } else { "code $c" })" }
Log 'rescanning for hardware...'
& pnputil.exe /scan-devices | Out-Null
foreach ($d in $bad) {
    if ([int]$d.ConfigManagerErrorCode -eq 22) { continue }   # turned off on purpose: leave it
    & pnputil.exe /restart-device "$($d.DeviceID)" | Out-Null
}
Start-Sleep 3
$left = Get-Bad
if (-not $left.Count) { Log 'fixed: no devices with problems now.'; return }
Log "$($left.Count) still have a problem:"
foreach ($d in $left) { $c = [int]$d.ConfigManagerErrorCode; Log "  $(if ($d.Name) { $d.Name } else { $d.DeviceID }): $(if ($why[$c]) { $why[$c] } else { "code $c" })" }
if (@($left | Where-Object { [int]$_.ConfigManagerErrorCode -in 1, 18, 28, 31, 39 }).Count) { Log 'tip: run "install missing drivers", or get the driver from the maker (drivers category on the install page).' }
if (@($left | Where-Object { [int]$_.ConfigManagerErrorCode -eq 14 }).Count) { Log 'tip: restart the pc.' }
'@ }
        @{ N = 'back up drivers'; D = 'copies all drivers you installed (graphics, sound, network, chipset...) to a folder on the desktop. keep it for after a windows reset.'; C = @'
$dest = Join-Path ([Environment]::GetFolderPath('Desktop')) "driver-backup-$(Get-Date -Format 'yyyy-MM-dd')"
New-Item -ItemType Directory -Force $dest | Out-Null
Log 'copying drivers...'
$o = & pnputil.exe /export-driver * "$dest" 2>&1 | Out-String
$n = @(Get-ChildItem $dest -Directory).Count
if ($n) { Log "$n driver packages saved to $dest"; Start-Process explorer.exe $dest }
else { Log 'FAILED: no drivers were copied.'; Log ($o.Trim() -split "`r?`n" | Select-Object -Last 2) }
'@ }
        @{ N = 'restore drivers'; Pick = 'pick the driver backup folder (made with "back up drivers")'; D = 'installs drivers back from a backup folder. pick the folder when asked.'; C = @'
if (-not $Data -or -not (Test-Path $Data)) { Log 'no folder picked.'; return }
if (-not @(Get-ChildItem $Data -Filter *.inf -Recurse -ErrorAction SilentlyContinue).Count) { Log 'no drivers (.inf files) in that folder.'; return }
Log "installing drivers from $Data ..."
$o = & pnputil.exe /add-driver "$(Join-Path $Data '*.inf')" /subdirs /install 2>&1 | Out-String
$sum = $o -split "`r?`n" | Where-Object { $_ -match 'total|added|installed|fail' } | ForEach-Object { $_.Trim() }
if ($sum) { foreach ($l in $sum) { Log "    $l" } } else { Log '    done.' }
Log 'restart the pc if a device does not work yet.'
'@ }
    )
    'repair' = @(
        @{ N = 'repair system files'; D = 'runs dism, then sfc, to find and fix broken windows files. takes 10 to 20 minutes.'; C = @'
Log 'dism: checking the windows image...'
$o = & DISM.exe /Online /Cleanup-Image /RestoreHealth 2>&1 | Out-String
Log ('    ' + (($o -split "`r?`n" | Where-Object { $_ -match 'operation|error|repaired|corrupt' } | Select-Object -Last 1) -replace '^\s+'))
Log 'sfc: scanning system files...'
$o = (& sfc.exe /scannow 2>&1 | Out-String) -replace "`0", ''
$r = $o -split "`r?`n" | Where-Object { $_ -match 'Windows Resource Protection' } | Select-Object -Last 1
if ($r) { Log "    $($r.Trim())" } else { Log '    done.' }
Log 'full details: C:\Windows\Logs\CBS\CBS.log'
'@ }
        @{ N = 'repair winget'; D = 'use this when installing apps fails. resets the app sources and re-registers app installer.'; C = @'
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
    Log 're-registering app installer...'
    Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe
}
if (Get-Command winget -ErrorAction SilentlyContinue) {
    & winget source reset --force --disable-interactivity 2>&1 | Out-Null
    & winget source update --disable-interactivity 2>&1 | Out-Null
    Log "winget $(& winget --version) works."
} else { Log 'winget is still missing. update "app installer" from the microsoft store.' }
'@ }
        @{ N = 'rebuild icon cache'; D = 'for blank, wrong or old icons. the taskbar restarts.'; C = @'
Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 800
Remove-Item "$env:LOCALAPPDATA\IconCache.db" -Force -ErrorAction SilentlyContinue
Get-ChildItem "$env:LOCALAPPDATA\Microsoft\Windows\Explorer" -Filter 'iconcache_*.db' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
Start-Sleep 2
if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer.exe }
Log 'icon cache cleared. if some icons still look wrong, restart the pc.'
'@ }
        @{ N = 'reset microsoft store'; D = 'clears the store cache. for downloads that hang or a store that will not open.'; C = @'
Start-Process wsreset.exe
Log 'store cache cleared. the store opens when it is done.'
'@ }
        @{ N = 'restart explorer'; D = 'fixes a frozen taskbar, start menu or file explorer.'; C = @'
Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
Log 'explorer restarted.'
'@ }
    )
    'network & updates' = @(
        @{ N = 'flush dns'; D = 'for a website that will not load or loads an old version. no restart needed.'; C = @'
& ipconfig /flushdns | Out-Null
Log 'dns cache cleared.'
'@ }
        @{ N = 'reset network'; Ask = 'resets dns, winsock and tcp/ip. you need to restart the pc after. continue?'; D = 'for no internet, slow dns or "can''t connect" errors. needs a restart.'; C = @'
& ipconfig /flushdns | Out-Null;  Log 'dns cache cleared'
& netsh winsock reset | Out-Null; Log 'winsock reset'
& netsh int ip reset | Out-Null;  Log 'tcp/ip reset'
Log 'restart the pc to finish.'
'@ }
        @{ N = 'reset windows update'; Ask = 'stops windows update and clears its download folder. continue?'; D = 'for updates stuck downloading or failing to install.'; C = @'
$svcs = 'wuauserv', 'bits', 'cryptsvc', 'msiserver'
foreach ($s in $svcs) { Stop-Service $s -Force -ErrorAction SilentlyContinue }
Log 'services stopped'
foreach ($d in "$env:windir\SoftwareDistribution", "$env:windir\System32\catroot2") {
    if (Test-Path "$d.old") { Remove-Item "$d.old" -Recurse -Force -ErrorAction SilentlyContinue }
    if (Test-Path $d) { Rename-Item $d "$(Split-Path $d -Leaf).old" -ErrorAction SilentlyContinue; Log "cleared $d" }
}
foreach ($s in $svcs) { Start-Service $s -ErrorAction SilentlyContinue }
Log 'services started. check for updates again.'
'@ }
    )
}
# =====================================================================
#  WINDOW
# =====================================================================
[xml]$Xaml = [TkLook]::MapXaml(@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="boltkit" Width="1400" Height="900" MinWidth="1200" MinHeight="600"
        WindowStartupLocation="CenterScreen" Background="#000000"
        FontFamily="IBM Plex Mono, Cascadia Mono, Consolas" FontSize="14" FontWeight="SemiBold" Foreground="#E1E1E1">
  <!-- the window draws its own title bar: an empty spot at the top drags the window -->
  <WindowChrome.WindowChrome>
    <WindowChrome CaptionHeight="54" ResizeBorderThickness="6" GlassFrameThickness="0,0,0,1" CornerRadius="0" UseAeroCaptionButtons="False"/>
  </WindowChrome.WindowChrome>
  <Window.Resources>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="6"/><Setter Property="MinWidth" Value="6"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ScrollBar">
          <Track x:Name="PART_Track" IsDirectionReversed="True">
            <Track.Thumb><Thumb><Thumb.Template><ControlTemplate TargetType="Thumb">
              <Border Background="#383838" CornerRadius="3"/>
            </ControlTemplate></Thumb.Template></Thumb></Track.Thumb>
          </Track>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <Style TargetType="ToolTip">
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="ToolTip">
          <Border Background="#191919" BorderBrush="#383838" BorderThickness="1" CornerRadius="8" Padding="10,7" MaxWidth="664">
            <ContentPresenter TextElement.Foreground="#E1E1E1" TextElement.FontSize="13">
              <ContentPresenter.Resources><Style TargetType="TextBlock"><Setter Property="TextWrapping" Value="Wrap"/><Setter Property="MaxWidth" Value="318"/><Setter Property="HorizontalAlignment" Value="Left"/></Style></ContentPresenter.Resources>
            </ContentPresenter>
          </Border>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- small checkbox row -->
    <Style x:Key="Check" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <Border Background="Transparent" Padding="2,3">
            <DockPanel>
              <Border x:Name="Box" DockPanel.Dock="Left" Width="18" Height="18" CornerRadius="5" Background="#141414" BorderBrush="#5A5A5A" BorderThickness="1.5" VerticalAlignment="Top">
                <Path x:Name="Tick" Data="M3.6,8.6 L6.7,11.6 L12.6,5.2" Stroke="#FEFEFE" StrokeThickness="2.2"
                      StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round" Visibility="Hidden"/>
              </Border>
              <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Top"/>
            </DockPanel>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="Box" Property="BorderBrush" Value="#8FB0FF"/>
              <Setter TargetName="Box" Property="Background" Value="#1C2233"/>
            </Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="Box" Property="Background" Value="#5B8CFF"/>
              <Setter TargetName="Box" Property="BorderBrush" Value="#5B8CFF"/>
              <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
            </Trigger>
            <MultiTrigger>
              <MultiTrigger.Conditions><Condition Property="IsChecked" Value="True"/><Condition Property="IsMouseOver" Value="True"/></MultiTrigger.Conditions>
              <Setter TargetName="Box" Property="Background" Value="#7FA6FF"/>
              <Setter TargetName="Box" Property="BorderBrush" Value="#7FA6FF"/>
            </MultiTrigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <!-- small switch row -->
    <Style x:Key="Mini" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <Border Background="Transparent" Padding="2,2">
            <DockPanel>
              <Border x:Name="Track" DockPanel.Dock="Left" Width="34" Height="18" CornerRadius="9" Background="#383838" VerticalAlignment="Top">
                <Border x:Name="Knob" Width="12" Height="12" CornerRadius="6" Background="#FEFEFE" HorizontalAlignment="Left" Margin="3,0,3,0"/>
              </Border>
              <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Top"/>
            </DockPanel>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="Track" Property="Background" Value="#5B8CFF"/>
              <Setter TargetName="Knob" Property="HorizontalAlignment" Value="Right"/>
            </Trigger>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Track" Property="Opacity" Value="0.85"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- small picker option -->
    <Style x:Key="MiniSeg" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="B" CornerRadius="6" Background="Transparent" Padding="8,5">
            <ContentPresenter x:Name="CP" HorizontalAlignment="Center" TextElement.Foreground="#E1E1E1"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#262626"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="B" Property="Background" Value="#5B8CFF"/>
              <Setter TargetName="CP" Property="TextElement.Foreground" Value="#010101"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- preset card -->
    <Style x:Key="Preset" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,10,0"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="B" CornerRadius="11" Background="#191919" BorderBrush="#191919" BorderThickness="1.5" Padding="14,10">
            <ContentPresenter/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#222222"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="B" Property="Background" Value="#262626"/>
              <Setter TargetName="B" Property="BorderBrush" Value="#5B8CFF"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- app tile: click to select -->
    <Style x:Key="Tile" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="CheckBox">
          <Border x:Name="B" Height="50" CornerRadius="11" Background="{DynamicResource TileBg}" BorderBrush="{DynamicResource TileEdge}" BorderThickness="1.5" Padding="12,0,10,0">
            <DockPanel>
              <Border x:Name="Tick" DockPanel.Dock="Right" Width="18" Height="18" CornerRadius="9" Background="#5B8CFF" Margin="8,0,0,0" Visibility="Hidden" VerticalAlignment="Center">
                <Path Data="M4,9 L7.5,12.5 L14,5.5" Stroke="#010101" StrokeThickness="2" StrokeStartLineCap="Round" StrokeEndLineCap="Round" StrokeLineJoin="Round"/>
              </Border>
              <ContentPresenter VerticalAlignment="Center"/>
            </DockPanel>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{DynamicResource TileHover}"/><Setter TargetName="B" Property="BorderBrush" Value="{DynamicResource TileHoverEdge}"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="B" Property="Background" Value="{DynamicResource TileSel}"/>
              <Setter TargetName="B" Property="BorderBrush" Value="#5B8CFF"/>
              <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- category filter button -->
    <Style x:Key="Chip" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,6,6"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="B" CornerRadius="8" Background="#191919" Padding="12,6">
            <ContentPresenter x:Name="CP" TextElement.Foreground="#E1E1E1"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#262626"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="B" Property="Background" Value="#5B8CFF"/>
              <Setter TargetName="CP" Property="TextElement.Foreground" Value="#010101"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- page tab -->
    <Style x:Key="Nav" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="Margin" Value="0,0,6,0"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Border x:Name="B" CornerRadius="11" Background="Transparent" Padding="14,9">
            <ContentPresenter x:Name="CP" TextElement.Foreground="#E1E1E1"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#191919"/></Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="B" Property="Background" Value="#5B8CFF"/>
              <Setter TargetName="CP" Property="TextElement.Foreground" Value="#010101"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <Style TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,8"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="#191919" CornerRadius="11" Padding="16,9">
            <ContentPresenter x:Name="CP" HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="#E1E1E1"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#262626"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Run" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="#2E2E2E" CornerRadius="8" Padding="18,7">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="#E1E1E1"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#444444"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,8"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="#5B8CFF" CornerRadius="11" Padding="16,9">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="#010101"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#7FA6FF"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>

    <!-- hold-to-confirm buttons: press and hold, a fill sweeps across, it runs when full. red = removes or undoes, blue = runs -->
    <Style x:Key="Hold" TargetType="Button">
      <Setter Property="Padding" Value="14,9,16,9"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,8"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="R" RenderTransformOrigin="0.5,0.5">
            <Grid.RenderTransform><ScaleTransform x:Name="Press" ScaleX="1" ScaleY="1"/></Grid.RenderTransform>
            <!-- the fill has straight edges and is clipped to the button's rounded shape -->
            <Grid>
              <Grid.OpacityMask><VisualBrush Visual="{Binding ElementName=B}"/></Grid.OpacityMask>
              <Border x:Name="B" Background="#2A1215" CornerRadius="11"/>
              <Border x:Name="Fill" Background="#DC3745" HorizontalAlignment="Left" Width="0"/>
            </Grid>
            <!-- a solid outline so it reads as a button -->
            <Border x:Name="Edge" CornerRadius="11" BorderBrush="#B8323E" BorderThickness="1.5"/>
            <StackPanel Orientation="Horizontal" Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center">
              <Path x:Name="Ico" Data="M9,11.24V7.5C9,6.12 10.12,5 11.5,5S14,6.12 14,7.5v3.74c1.21,-0.81 2,-2.18 2,-3.74C16,5.01 13.99,3 11.5,3S7,5.01 7,7.5C7,9.06 7.79,10.43 9,11.24z M18.84,15.87l-4.54,-2.26c-0.17,-0.07 -0.35,-0.11 -0.54,-0.11H13v-6C13,6.67 12.33,6 11.5,6S10,6.67 10,7.5v10.74l-3.43,-0.72c-0.08,-0.01 -0.15,-0.03 -0.24,-0.03c-0.31,0 -0.59,0.13 -0.79,0.33l-0.79,0.8l4.94,4.94C9.96,23.83 10.34,24 10.75,24h6.79c0.75,0 1.33,-0.55 1.44,-1.28l0.75,-5.27c0.01,-0.07 0.02,-0.14 0.02,-0.2C19.75,16.63 19.37,16.09 18.84,15.87z" Fill="#FF8A94" Width="15" Height="15" Stretch="Uniform" Margin="0,0,9,0" VerticalAlignment="Center"/>
              <ContentPresenter TextElement.FontWeight="Bold" VerticalAlignment="Center" TextElement.Foreground="#FFFFFF"/>
            </StackPanel>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="B" Property="Background" Value="#3B171C"/>
              <Setter TargetName="Edge" Property="BorderBrush" Value="#FF5C69"/>
              <Setter TargetName="Ico" Property="Fill" Value="#FFFFFF"/>
            </Trigger>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Edge" Property="BorderBrush" Value="#FF5C69"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="R" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>    <Style x:Key="HoldRun" TargetType="Button">
      <Setter Property="Padding" Value="14,9,16,9"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,8"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Grid x:Name="R" RenderTransformOrigin="0.5,0.5">
            <Grid.RenderTransform><ScaleTransform x:Name="Press" ScaleX="1" ScaleY="1"/></Grid.RenderTransform>
            <!-- the fill has straight edges and is clipped to the button's rounded shape -->
            <Grid>
              <Grid.OpacityMask><VisualBrush Visual="{Binding ElementName=B}"/></Grid.OpacityMask>
              <Border x:Name="B" Background="#1E3566" CornerRadius="11"/>
              <Border x:Name="Fill" Background="#5B8CFF" HorizontalAlignment="Left" Width="0"/>
            </Grid>
            <!-- a solid outline so it reads as a button -->
            <Border x:Name="Edge" CornerRadius="11" BorderBrush="#4F7DF3" BorderThickness="1.5"/>
            <StackPanel Orientation="Horizontal" Margin="{TemplateBinding Padding}" HorizontalAlignment="Center" VerticalAlignment="Center">
              <Path x:Name="Ico" Data="M9,11.24V7.5C9,6.12 10.12,5 11.5,5S14,6.12 14,7.5v3.74c1.21,-0.81 2,-2.18 2,-3.74C16,5.01 13.99,3 11.5,3S7,5.01 7,7.5C7,9.06 7.79,10.43 9,11.24z M18.84,15.87l-4.54,-2.26c-0.17,-0.07 -0.35,-0.11 -0.54,-0.11H13v-6C13,6.67 12.33,6 11.5,6S10,6.67 10,7.5v10.74l-3.43,-0.72c-0.08,-0.01 -0.15,-0.03 -0.24,-0.03c-0.31,0 -0.59,0.13 -0.79,0.33l-0.79,0.8l4.94,4.94C9.96,23.83 10.34,24 10.75,24h6.79c0.75,0 1.33,-0.55 1.44,-1.28l0.75,-5.27c0.01,-0.07 0.02,-0.14 0.02,-0.2C19.75,16.63 19.37,16.09 18.84,15.87z" Fill="#A9C1FF" Width="15" Height="15" Stretch="Uniform" Margin="0,0,9,0" VerticalAlignment="Center"/>
              <ContentPresenter TextElement.FontWeight="Bold" VerticalAlignment="Center" TextElement.Foreground="#FFFFFF"/>
            </StackPanel>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="B" Property="Background" Value="#27447F"/>
              <Setter TargetName="Edge" Property="BorderBrush" Value="#8FB0FF"/>
              <Setter TargetName="Ico" Property="Fill" Value="#FFFFFF"/>
            </Trigger>
            <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Edge" Property="BorderBrush" Value="#8FB0FF"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="R" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <!-- side menu page button: icon (Tag) + name -->
    <Style x:Key="Side" TargetType="RadioButton">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,0,4"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="RadioButton">
          <Grid>
            <Border x:Name="B" CornerRadius="10" Background="Transparent"/>
            <Border x:Name="Bar" Width="4" Height="22" CornerRadius="2" HorizontalAlignment="Left" Background="#5B8CFF" Visibility="Hidden"/>
            <StackPanel Orientation="Horizontal" Margin="16,11,14,11">
              <!-- the icon is a filled shape; Tag holds its path -->
              <Path x:Name="Ico" Width="19" Height="19" Stretch="Uniform" Fill="#A8A8A8" VerticalAlignment="Center"
                    Data="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}"/>
              <ContentPresenter x:Name="CP" Margin="14,0,0,0" VerticalAlignment="Center" TextElement.FontSize="15" TextElement.Foreground="#C9C9C9"/>
            </StackPanel>
          </Grid>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True">
              <Setter TargetName="B" Property="Background" Value="#161616"/>
              <Setter TargetName="Ico" Property="Fill" Value="#FFFFFF"/>
              <Setter TargetName="CP" Property="TextElement.Foreground" Value="#FFFFFF"/>
            </Trigger>
            <Trigger Property="IsChecked" Value="True">
              <Setter TargetName="B" Property="Background" Value="#18203A"/>
              <Setter TargetName="Bar" Property="Visibility" Value="Visible"/>
              <Setter TargetName="Ico" Property="Fill" Value="#5B8CFF"/>
              <Setter TargetName="CP" Property="TextElement.Foreground" Value="#FFFFFF"/>
              <Setter TargetName="CP" Property="TextElement.FontWeight" Value="Bold"/>
            </Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>    <!-- a button in the toolbar at the top of a page -->
    <Style x:Key="Tool" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0,0,8,8"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="#191919" BorderBrush="#2A2A2A" BorderThickness="1" CornerRadius="10" Padding="14,8">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="#E1E1E1"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#262626"/><Setter TargetName="B" Property="BorderBrush" Value="#3A3A3A"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ToolNote" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8A8A8A"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Margin" Value="0,0,10,8"/>
    </Style>

    <!-- a row in a "more" menu -->
    <Style x:Key="MenuItem" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Margin" Value="0"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="Transparent" CornerRadius="8" Padding="12,9">
            <ContentPresenter HorizontalAlignment="Left" VerticalAlignment="Center" TextElement.Foreground="#E1E1E1"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#262626"/></Trigger>
            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="MenuBox" TargetType="Border">
      <Setter Property="Background" Value="#151515"/>
      <Setter Property="BorderBrush" Value="#333333"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="12"/>
      <Setter Property="Padding" Value="8"/>
      <Setter Property="Width" Value="320"/>
      <Setter Property="Visibility" Value="Collapsed"/>
      <Setter Property="Panel.ZIndex" Value="50"/>
      <Setter Property="Effect"><Setter.Value><DropShadowEffect BlurRadius="26" ShadowDepth="4" Opacity="0.6"/></Setter.Value></Setter>
    </Style>
    <Style x:Key="MenuHead" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#7A7A7A"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Margin" Value="12,8,0,6"/>
    </Style>
    <Style x:Key="MenuNote" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8A8A8A"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="12,0,8,6"/>
    </Style>
    <Style x:Key="MenuLine" TargetType="Border">
      <Setter Property="Height" Value="1"/>
      <Setter Property="Background" Value="#2A2A2A"/>
      <Setter Property="Margin" Value="4,6"/>
    </Style>

    <!-- round icon buttons in the title bar -->
    <Style x:Key="IconBtn" TargetType="Button">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Width" Value="38"/><Setter Property="Height" Value="38"/>
      <Setter Property="Margin" Value="4,0,0,0"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border x:Name="B" Background="Transparent" CornerRadius="10">
            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center" TextElement.Foreground="#C9C9C9"/>
          </Border>
          <ControlTemplate.Triggers>
            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="#191919"/></Trigger>
            <Trigger Property="IsPressed" Value="True"><Setter TargetName="B" Property="Background" Value="#262626"/></Trigger>
          </ControlTemplate.Triggers>
        </ControlTemplate></Setter.Value></Setter>
    </Style>
    <!-- minimize, maximize, close -->
    <Style x:Key="Cap" TargetType="Button">
      <Setter Property="Width" Value="46"/><Setter Property="Height" Value="46"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="#C9C9C9"/>
      <Setter Property="WindowChrome.IsHitTestVisibleInChrome" Value="True"/>
      <Setter Property="Template"><Setter.Value>
        <ControlTemplate TargetType="Button">
          <Border Background="{TemplateBinding Background}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        </ControlTemplate></Setter.Value></Setter>
      <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#191919"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger></Style.Triggers>
    </Style>
    <Style x:Key="CapClose" TargetType="Button" BasedOn="{StaticResource Cap}">
      <Style.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter Property="Background" Value="#C42B1C"/><Setter Property="Foreground" Value="#FEFEFE"/></Trigger></Style.Triggers>
    </Style>

    <!-- panel color -->
    <SolidColorBrush x:Key="PanelBg" Color="#0D0D0D"/>
    <!-- app tile colors -->
    <!-- tiles have their own colors: same grays as before in dark mode, white cards with a thin edge in light mode -->
    <SolidColorBrush x:Key="TileBg" Color="#181818"/>
    <SolidColorBrush x:Key="TileEdge" Color="#171717"/>
    <SolidColorBrush x:Key="TileHover" Color="#212121"/>
    <SolidColorBrush x:Key="TileHoverEdge" Color="#202020"/>
    <SolidColorBrush x:Key="TileSel" Color="#252525"/>
    <!-- dark panel around a list -->
    <Style x:Key="SetHead" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#5B8CFF"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="FontSize" Value="15"/>
    </Style>
    <Style x:Key="SetNote" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8A8A8A"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,4,0,0"/>
    </Style>
    <Style x:Key="SetCard" TargetType="Border">
      <Setter Property="Background" Value="#151515"/>
      <Setter Property="BorderBrush" Value="#262626"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="11"/>
      <Setter Property="Padding" Value="16,12"/>
      <Setter Property="Margin" Value="0,12,0,0"/>
    </Style>
    <Style x:Key="Panel" TargetType="Border">
      <Setter Property="Background" Value="{DynamicResource PanelBg}"/>
      <Setter Property="BorderBrush" Value="#262626"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="CornerRadius" Value="11"/>
      <Setter Property="Padding" Value="16,6,8,10"/>
    </Style>
  </Window.Resources>

  <Grid x:Name="RootGrid" Background="#000000">
    <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

    <Grid.ColumnDefinitions><ColumnDefinition Width="240"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>

    <!-- Side menu: the pages -->
    <Border Grid.Column="0" Grid.RowSpan="3" Background="#0A0A0A" BorderBrush="#1E1E1E" BorderThickness="0,0,1,0">
      <DockPanel>
        <StackPanel DockPanel.Dock="Top" Margin="24,24,16,30">
          <TextBlock x:Name="NameText" FontSize="26" FontWeight="ExtraBold" Foreground="#FFFFFF"/>
          <TextBlock x:Name="VersionText" Visibility="Collapsed"/>
        </StackPanel>
        <StackPanel DockPanel.Dock="Top" Margin="12,0,12,0">
          <RadioButton x:Name="NavSettings" GroupName="nav" Visibility="Collapsed"/>
          <RadioButton x:Name="NavInstall" Style="{StaticResource Side}" GroupName="nav" IsChecked="True" Tag="M5,20h14v-2H5V20z M19,9h-4V3H9v6H5l7,7L19,9z" Content="install"/>
          <RadioButton x:Name="NavTweaks"  Style="{StaticResource Side}" GroupName="nav" Tag="M3,17v2h6v-2H3z M3,5v2h10V5H3z M13,21v-2h8v-2h-8v-2h-2v6H13z M7,9v2H3v2h4v2h2V9H7z M21,13v-2H11v2H21z M15,9h2V7h4V5h-4V3h-2V9z" Content="tweaks"/>
          <RadioButton x:Name="NavCustom"  Style="{StaticResource Side}" GroupName="nav" Tag="M12,3c-4.97,0 -9,4.03 -9,9s4.03,9 9,9c0.83,0 1.5,-0.67 1.5,-1.5c0,-0.39 -0.15,-0.74 -0.39,-1.01c-0.23,-0.26 -0.38,-0.61 -0.38,-0.99c0,-0.83 0.67,-1.5 1.5,-1.5H16c2.76,0 5,-2.24 5,-5C21,6.58 16.97,3 12,3z M6.5,12C5.67,12 5,11.33 5,10.5S5.67,9 6.5,9S8,9.67 8,10.5S7.33,12 6.5,12z M9.5,8C8.67,8 8,7.33 8,6.5S8.67,5 9.5,5S11,5.67 11,6.5S10.33,8 9.5,8z M14.5,8C13.67,8 13,7.33 13,6.5S13.67,5 14.5,5S16,5.67 16,6.5S15.33,8 14.5,8z M17.5,12c-0.83,0 -1.5,-0.67 -1.5,-1.5S16.67,9 17.5,9S19,9.67 19,10.5S18.33,12 17.5,12z" Content="customize"/>
          <RadioButton x:Name="NavDebloat" Style="{StaticResource Side}" GroupName="nav" Tag="M6,19c0,1.1 0.9,2 2,2h8c1.1,0 2,-0.9 2,-2V7H6V19z M19,4h-3.5l-1,-1h-5l-1,1H5v2h14V4z" Content="debloat"/>
          <RadioButton x:Name="NavPerf"    Style="{StaticResource Side}" GroupName="nav" Tag="M7,2v11h3v9l7,-12h-4l4,-8H7z" Content="performance"/>
          <RadioButton x:Name="NavFixes"   Style="{StaticResource Side}" GroupName="nav" Tag="M22.7,19l-9.1,-9.1c0.9,-2.3 0.4,-5 -1.5,-6.9c-2,-2 -5,-2.4 -7.4,-1.3L9,6L6,9L1.6,4.7C0.4,7.1 0.9,10.1 2.9,12.1c1.9,1.9 4.6,2.4 6.9,1.5l9.1,9.1c0.4,0.4 1,0.4 1.4,0l2.3,-2.3C23.1,20 23.1,19.3 22.7,19z" Content="fixes"/>
          <RadioButton x:Name="NavEnt"     Style="{StaticResource Side}" GroupName="nav" Tag="M12,7V3H2v18h20V7H12z M6,19H4v-2h2V19z M6,15H4v-2h2V15z M6,11H4V9h2V11z M6,7H4V5h2V7z M10,19H8v-2h2V19z M10,15H8v-2h2V15z M10,11H8V9h2V11z M10,7H8V5h2V7z M20,19h-8v-2h2v-2h-2v-2h2v-2h-2V9h8V19z M18,11h-2v2h2V11z M18,15h-2v2h2V15z" Content="enterprise"/>
        </StackPanel>
        
      </DockPanel>
    </Border>

    <!-- Title bar: page title on the left; search, look, language, settings and the window buttons on the right -->
    <Grid Grid.Row="0" Grid.Column="1">
      <Grid.RowDefinitions><RowDefinition Height="54"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top">
          <Button x:Name="MinBtn" Style="{StaticResource Cap}" ToolTip="minimize"><Path Data="M0,5.5 H10" Width="10" Height="10" StrokeThickness="1" SnapsToDevicePixels="True" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"/></Button>
          <Button x:Name="MaxBtn" Style="{StaticResource Cap}" ToolTip="maximize"><Path x:Name="MaxIco" Data="M0.5,0.5 H9.5 V9.5 H0.5 Z" Width="10" Height="10" StrokeThickness="1" SnapsToDevicePixels="True" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"/></Button>
          <Button x:Name="CloseBtn" Style="{StaticResource CapClose}" ToolTip="close"><Path Data="M0,0 L10,10 M10,0 L0,10" Width="10" Height="10" StrokeThickness="1.1" Stroke="{Binding Foreground, RelativeSource={RelativeSource AncestorType=Button}}"/></Button>
        </StackPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top" Margin="0,4,10,0">
          <Grid x:Name="SearchWrap" Width="300" Height="38" WindowChrome.IsHitTestVisibleInChrome="True">
            <Border Background="#191919" BorderBrush="#2A2A2A" BorderThickness="1" CornerRadius="10"/>
            <TextBlock x:Name="SearchHint" Text="search..." Foreground="#6E6E6E" Margin="14,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
            <TextBox x:Name="Search" Background="Transparent" BorderThickness="0" Foreground="#E1E1E1" CaretBrush="#E1E1E1" Padding="10,0" VerticalContentAlignment="Center"/>
          </Grid>
          <Button x:Name="ThemeBtn" Style="{StaticResource IconBtn}" Margin="10,0,0,0" ToolTip="light mode">
            <Path x:Name="ThemeIco" Width="19" Height="19" Stretch="Uniform" Stroke="#C9C9C9" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
          </Button>
          <Button x:Name="LangBtn" Style="{StaticResource IconBtn}" ToolTip="language">
            <TextBlock Text="A" FontFamily="Segoe UI" FontSize="19" FontWeight="Normal" TextDecorations="Underline" Foreground="#C9C9C9" Margin="0,0,0,2"/>
          </Button>
          <Button x:Name="SettingsBtn" Style="{StaticResource IconBtn}" ToolTip="settings: this pc, what to show, installer">
            <Path Width="18" Height="18" Stretch="Uniform" Fill="#C9C9C9" Data="M19.14,12.94c0.04,-0.3 0.06,-0.61 0.06,-0.94c0,-0.32 -0.02,-0.64 -0.07,-0.94l2.03,-1.58c0.18,-0.14 0.23,-0.41 0.12,-0.61l-1.92,-3.32c-0.12,-0.22 -0.37,-0.29 -0.59,-0.22l-2.39,0.96c-0.5,-0.38 -1.03,-0.7 -1.62,-0.94L14.4,2.81c-0.04,-0.24 -0.24,-0.41 -0.48,-0.41h-3.84c-0.24,0 -0.43,0.17 -0.47,0.41L9.25,5.35C8.66,5.59 8.12,5.92 7.63,6.29L5.24,5.33c-0.22,-0.08 -0.47,0 -0.59,0.22L2.74,8.87C2.62,9.08 2.66,9.34 2.86,9.48l2.03,1.58C4.84,11.36 4.8,11.69 4.8,12s0.02,0.64 0.07,0.94l-2.03,1.58c-0.18,0.14 -0.23,0.41 -0.12,0.61l1.92,3.32c0.12,0.22 0.37,0.29 0.59,0.22l2.39,-0.96c0.5,0.38 1.03,0.7 1.62,0.94l0.36,2.54c0.05,0.24 0.24,0.41 0.48,0.41h3.84c0.24,0 0.44,-0.17 0.47,-0.41l0.36,-2.54c0.59,-0.24 1.13,-0.56 1.62,-0.94l2.39,0.96c0.22,0.08 0.47,0 0.59,-0.22l1.92,-3.32c0.12,-0.22 0.07,-0.47 -0.12,-0.61L19.14,12.94z M12,15.6c-1.98,0 -3.6,-1.62 -3.6,-3.6s1.62,-3.6 3.6,-3.6s3.6,1.62 3.6,3.6S13.98,15.6 12,15.6z"/>
          </Button>
        </StackPanel>
        <TextBlock x:Name="PageTitle" Text="install apps" FontSize="22" FontWeight="Bold" Foreground="#FFFFFF" VerticalAlignment="Bottom" Margin="24,0,20,4" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
      <TextBlock x:Name="PageSub" Grid.Row="1" Foreground="#8A8A8A" FontSize="14" Margin="25,4,18,14" TextTrimming="CharacterEllipsis"/>
    </Grid>

    <Grid Grid.Row="1" Grid.Column="1">
      <!-- the pages, with each page's toolbar on top -->
      <DockPanel Margin="24,0,18,14">
        <Grid DockPanel.Dock="Top" Margin="0,0,0,6">
          <DockPanel x:Name="ToolInstall">
            <StackPanel x:Name="RightInstall" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top"/>

            <WrapPanel>
              <Button x:Name="CatBtn" Style="{StaticResource Tool}" ToolTip="show one category of apps">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="category:" Foreground="#9A9A9A" Margin="0,0,8,0"/>
                  <TextBlock x:Name="CatBtnText" Text="all" Foreground="#E1E1E1"/>
                  <Path Data="M0,0 L4.5,4.5 L9,0" Stroke="#9A9A9A" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" VerticalAlignment="Center" Margin="10,1,0,0"/>
                </StackPanel>
              </Button>
              <Button x:Name="PickBtn" Style="{StaticResource Tool}" ToolTip="select a ready-made set of apps">
                <StackPanel Orientation="Horizontal">
                  <TextBlock Text="quick picks" Foreground="#E1E1E1"/>
                  <Path Data="M0,0 L4.5,4.5 L9,0" Stroke="#9A9A9A" StrokeThickness="1.8" StrokeStartLineCap="Round" StrokeEndLineCap="Round" VerticalAlignment="Center" Margin="10,1,0,0"/>
                </StackPanel>
              </Button>
              <Border Width="1" Background="#2A2A2A" Margin="4,4,12,12"/>
              <Button x:Name="AppsShowInst" Style="{StaticResource Tool}" Content="show installed"/>
              <Button x:Name="AppsNone" Style="{StaticResource Tool}" Content="clear selection"/>

            </WrapPanel>
          </DockPanel>
          <DockPanel x:Name="ToolTweaks" Visibility="Collapsed">
            <StackPanel x:Name="RightTweaks" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top"/>
            <StackPanel x:Name="LegendTweaks" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,10,8"/>
            <WrapPanel>
              <Button x:Name="TweaksRec" Style="{StaticResource Tool}" Content="select recommended"/>
              <Button x:Name="TweaksNone" Style="{StaticResource Tool}" Content="clear selection"/>

            </WrapPanel>
          </DockPanel>
          <DockPanel x:Name="ToolCustom" Visibility="Collapsed">
            <StackPanel x:Name="LegendCustom" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,0,8"/>
            <WrapPanel>
              <Button x:Name="ExplorerRestart" Style="{StaticResource Tool}" Content="restart explorer" ToolTip="for orange-dot switches: restarts the taskbar and file explorer so the change shows."/>
            </WrapPanel>
          </DockPanel>
          <DockPanel x:Name="ToolDebloat" Visibility="Collapsed">
            <StackPanel x:Name="RightDebloat" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top"/>
            <TextBlock x:Name="DbCount" DockPanel.Dock="Right" Foreground="#9A9A9A" VerticalAlignment="Center" Margin="0,0,14,8"/>

            <WrapPanel>
              <TextBlock x:Name="DbSelLabel" Text="select:" Style="{StaticResource ToolNote}"/>
              <Button x:Name="DbAll" Style="{StaticResource Tool}" Content="minimal"/>
              <Button x:Name="DbRec" Style="{StaticResource Tool}" Content="recommended"/>
              <Button x:Name="DbInstalled" Style="{StaticResource Tool}" Content="full"/>
              <Button x:Name="DbNone" Style="{StaticResource Tool}" Content="clear"/>
            </WrapPanel>
          </DockPanel>
          <DockPanel x:Name="ToolPerf" Visibility="Collapsed">
            <StackPanel x:Name="RightPerf" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Top"/>
            <StackPanel x:Name="LegendPerf" DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center" Margin="0,0,10,8"/>
            <WrapPanel>
              <Button x:Name="PerfUndo" Style="{StaticResource Tool}" Content="reset switches" ToolTip="puts the switches on screen back to how your pc is set now. nothing changes on the pc."/>
            </WrapPanel>
          </DockPanel>
          <DockPanel x:Name="ToolFixes" Visibility="Collapsed">

            <WrapPanel/>
          </DockPanel>
          <DockPanel x:Name="ToolEnt" Visibility="Collapsed"/>
          <DockPanel x:Name="ToolSettings" Visibility="Collapsed"/>
        </Grid>
      <Grid>

        <DockPanel x:Name="PageInstall">

          <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="AppsPanel" Margin="0,0,12,8"/></ScrollViewer>
        </DockPanel>

        <Grid x:Name="PageTweaks" Visibility="Collapsed" Margin="0,4,0,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Grid.Column="0" Style="{StaticResource Panel}" Margin="0,0,10,0">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="TwEssential" Margin="0,0,8,0"/></ScrollViewer>
          </Border>
          <Border Grid.Column="1" Style="{StaticResource Panel}" Margin="0,0,10,0">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="TwPrefs" Margin="0,0,8,0"/></ScrollViewer>
          </Border>
          <Border Grid.Column="2" Style="{StaticResource Panel}">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="TwPrefs2" Margin="0,0,8,0"/></ScrollViewer>
          </Border>
        </Grid>

        <Grid x:Name="PageCustom" Visibility="Collapsed" Margin="0,4,0,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Grid.Column="0" Style="{StaticResource Panel}" Margin="0,0,10,0">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="CuCol0" Margin="0,0,8,0"/></ScrollViewer>
          </Border>
          <Border Grid.Column="1" Style="{StaticResource Panel}" Margin="0,0,10,0">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="CuCol1" Margin="0,0,8,0"/></ScrollViewer>
          </Border>
          <Border Grid.Column="2" Style="{StaticResource Panel}">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="CuCol2" Margin="0,0,8,0"/></ScrollViewer>
          </Border>
        </Grid>

        <DockPanel x:Name="PagePerf" Visibility="Collapsed" Margin="0,4,0,0">
          <UniformGrid x:Name="PresetBar" DockPanel.Dock="Top" Rows="1" Margin="0,0,-10,10"/>
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Border Grid.Column="0" Style="{StaticResource Panel}" Margin="0,0,10,0">
              <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="VfxPanel" Margin="0,0,8,0"/></ScrollViewer>
            </Border>
            <Border Grid.Column="1" Style="{StaticResource Panel}">
              <DockPanel>
                <Border DockPanel.Dock="Top" Background="#1A1A1A" CornerRadius="9" Padding="3" HorizontalAlignment="Left" Margin="0,0,0,6">
                  <StackPanel Orientation="Horizontal">
                    <RadioButton x:Name="PerfTabSys" Style="{StaticResource MiniSeg}" GroupName="perftab" IsChecked="True" Content="system"/>
                    <RadioButton x:Name="PerfTabStart" Style="{StaticResource MiniSeg}" GroupName="perftab" Content="startup apps"/>
                  </StackPanel>
                </Border>
                <Grid>
                  <ScrollViewer x:Name="PerfSysView" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="PerfPanel" Margin="0,0,8,0"/></ScrollViewer>
                  <ScrollViewer x:Name="PerfStartView" VerticalScrollBarVisibility="Auto" Visibility="Collapsed"><StackPanel x:Name="StartPanel" Margin="0,0,8,0"/></ScrollViewer>
                </Grid>
              </DockPanel>
            </Border>
          </Grid>
        </DockPanel>

        <DockPanel x:Name="PageDebloat" Visibility="Collapsed" Margin="0,4,0,0">
          <Grid>
            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
            <Border Grid.Column="0" Style="{StaticResource Panel}" Margin="0,0,10,0">
              <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="DbCol0" Margin="0,0,8,0"/></ScrollViewer>
            </Border>
            <Border Grid.Column="1" Style="{StaticResource Panel}" Margin="0,0,10,0">
              <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="DbCol1" Margin="0,0,8,0"/></ScrollViewer>
            </Border>
            <Border Grid.Column="2" Style="{StaticResource Panel}">
              <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="DbCol2" Margin="0,0,8,0"/></ScrollViewer>
            </Border>
          </Grid>
        </DockPanel>

        <DockPanel x:Name="PageFixes" Visibility="Collapsed">
          <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="FixesPanel" HorizontalAlignment="Stretch" Margin="0,-18,12,8"/></ScrollViewer>
        </DockPanel>
        <DockPanel x:Name="PageEnt" Visibility="Collapsed">
          <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="EntPanel" HorizontalAlignment="Stretch" Margin="0,-18,12,8"/></ScrollViewer>
        </DockPanel>

        <Grid x:Name="PageSettings" Visibility="Collapsed" Margin="0,4,0,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
          <Border Grid.Column="0" Style="{StaticResource Panel}" Margin="0,0,10,0" Padding="22,18,12,18">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel Margin="0,0,12,0">
              <TextBlock Style="{StaticResource SetHead}" Text="this pc"/>
              <TextBlock Style="{StaticResource SetNote}" Text="what the toolkit found. it uses this to show the apps and settings that fit."/>
              <Border Style="{StaticResource SetCard}" Padding="16,4"><StackPanel x:Name="PcSpecs"/></Border>
              <TextBlock Style="{StaticResource SetHead}" Text="pc type" Margin="0,28,0,0"/>
              <TextBlock Style="{StaticResource SetNote}" Text="auto is right for most pcs. pick one only if it was found wrong."/>
              <UniformGrid Columns="3" Margin="0,12,0,0">
                <RadioButton x:Name="PcAuto" Style="{StaticResource Preset}" GroupName="pc" IsChecked="True">
                  <StackPanel><TextBlock Text="auto" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock x:Name="PcAutoNote" Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="PcDesktop" Style="{StaticResource Preset}" GroupName="pc">
                  <StackPanel><TextBlock Text="desktop" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock Text="no battery settings" Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="PcLaptop" Style="{StaticResource Preset}" GroupName="pc" Margin="0">
                  <StackPanel><TextBlock Text="laptop" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock Text="shows battery settings" Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
              </UniformGrid>

              <TextBlock Style="{StaticResource SetHead}" Text="your changes" Margin="0,28,0,0"/>
              <TextBlock Style="{StaticResource SetNote}" Text="everything the toolkit changed is saved first, so you can put it all back, even after closing the toolkit."/>
              <Border Style="{StaticResource SetCard}">
                <DockPanel>
                  <Button x:Name="UndoAll" DockPanel.Dock="Right" Style="{StaticResource Hold}" MinWidth="220" Margin="12,0,0,0" FontSize="13" Content="hold to undo all"/>
                  <Button x:Name="UndoList" DockPanel.Dock="Right" Style="{StaticResource Tool}" Margin="0" Content="show" VerticalAlignment="Center" ToolTip="show what was changed"/>
                  <StackPanel VerticalAlignment="Center">
                    <TextBlock x:Name="UndoCount" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <Border x:Name="ChangesBox" Style="{StaticResource SetCard}" Margin="0,8,0,0" Padding="16,8,10,10" Visibility="Collapsed">
                <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="320"><StackPanel x:Name="ChangesList" Margin="0,0,8,0"/></ScrollViewer>
              </Border>
            </StackPanel></ScrollViewer>
          </Border>
          <Border Grid.Column="1" Style="{StaticResource Panel}" Padding="22,18,12,18">
            <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel Margin="0,0,12,0">
              <TextBlock Style="{StaticResource SetHead}" Text="look"/>
              <TextBlock Style="{StaticResource SetNote}" Text="colors of the toolkit. it restarts to change them."/>
              <UniformGrid Columns="3" Margin="0,12,0,0">
                <RadioButton x:Name="ThemeDark" Style="{StaticResource Preset}" GroupName="theme">
                  <StackPanel><TextBlock Text="dark" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock Text="black background" Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="ThemeLight" Style="{StaticResource Preset}" GroupName="theme">
                  <StackPanel><TextBlock Text="light" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock Text="white background" Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="ThemeWin" Style="{StaticResource Preset}" GroupName="theme" Margin="0">
                  <StackPanel><TextBlock Text="windows" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock Text="same as windows" Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
              </UniformGrid>

              <TextBlock Style="{StaticResource SetHead}" Text="language" Margin="0,28,0,0"/>
              <TextBlock Style="{StaticResource SetNote}" Text="the toolkit restarts in the new language."/>
              <UniformGrid Columns="4" Margin="0,12,0,0">
                <RadioButton x:Name="LangEn" Style="{StaticResource Preset}" GroupName="lang"><TextBlock Text="english" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/></RadioButton>
                <RadioButton x:Name="LangEs" Style="{StaticResource Preset}" GroupName="lang"><TextBlock Text="espa&#241;ol" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/></RadioButton>
                <RadioButton x:Name="LangFr" Style="{StaticResource Preset}" GroupName="lang"><TextBlock Text="fran&#231;ais" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/></RadioButton>
                <RadioButton x:Name="LangAr" Style="{StaticResource Preset}" GroupName="lang" Margin="0"><TextBlock Text="&#1575;&#1604;&#1593;&#1585;&#1576;&#1610;&#1577;" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF" FontFamily="Segoe UI"/></RadioButton>
              </UniformGrid>

              <TextBlock Style="{StaticResource SetHead}" Text="what to show" Margin="0,28,0,0"/>
              <Border Style="{StaticResource SetCard}">
                <DockPanel>
                  <CheckBox x:Name="FitOnly" Style="{StaticResource Mini}" DockPanel.Dock="Right" IsChecked="True" VerticalAlignment="Center" Margin="14,0,0,0"/>
                  <StackPanel>
                    <TextBlock Text="only what fits this pc" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/>
                    <TextBlock Style="{StaticResource SetNote}" Text="hides apps and settings for hardware you do not have, like nvidia apps on an amd pc. turn off to see everything."/>
                  </StackPanel>
                </DockPanel>
              </Border>
              <TextBlock x:Name="WinNote" Style="{StaticResource SetNote}" Margin="2,8,0,0"/>

              <TextBlock Style="{StaticResource SetHead}" Text="installer" Margin="0,28,0,0"/>
              <TextBlock Style="{StaticResource SetNote}" Text="what the install page uses to install, update and uninstall apps."/>
              <UniformGrid Columns="2" Margin="0,12,0,0">
                <RadioButton x:Name="PmWinget" Style="{StaticResource Preset}" GroupName="pm" IsChecked="True">
                  <StackPanel><TextBlock Text="winget" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock Text="built into windows. recommended." Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="PmChoco" Style="{StaticResource Preset}" GroupName="pm" Margin="0">
                  <StackPanel><TextBlock Text="chocolatey" FontWeight="Bold" FontSize="14" Foreground="#FFFFFF"/><TextBlock Text="offers to install it first. apps it does not have use winget." Foreground="#8A8A8A" FontSize="12" Margin="0,4,0,0" TextWrapping="Wrap"/></StackPanel>
                </RadioButton>
              </UniformGrid>

              <TextBlock Style="{StaticResource SetHead}" Text="about" Margin="0,28,0,0"/>
              <TextBlock x:Name="AboutText" Style="{StaticResource SetNote}"/>
              <Border Style="{StaticResource SetCard}" Padding="6,6,6,6">
                <DockPanel>
                  <Button x:Name="CopyCmd" DockPanel.Dock="Right" Style="{StaticResource Tool}" Margin="8,0,0,0" Content="copy" ToolTip="copy the command that starts the toolkit"/>
                  <TextBox x:Name="RunCmd" IsReadOnly="True" Background="Transparent" BorderThickness="0" Foreground="#C9C9C9" FontSize="12" VerticalAlignment="Center" Padding="8,0"/>
                </DockPanel>
              </Border>
              <TextBlock Style="{StaticResource SetNote}" Margin="2,6,0,0" Text="paste it in powershell (as admin) to start the toolkit on any pc."/>
            </StackPanel></ScrollViewer>
          </Border>
        </Grid>

      </Grid>
      </DockPanel>

      <!-- Console: hidden until the console button in the status bar opens it -->
      <Border x:Name="LogBox" Panel.ZIndex="10" VerticalAlignment="Bottom" HorizontalAlignment="Left"
              Width="560" Height="320" Visibility="Collapsed"
              Margin="16,0,16,8" Background="#0D0D0D" BorderBrush="#333333" BorderThickness="1" CornerRadius="11">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="14,10,8,4">
            <Button x:Name="LogHide" DockPanel.Dock="Right" Content="hide" Margin="0" FontSize="12"/>
            <Button x:Name="LogSize" DockPanel.Dock="Right" Content="bigger" Margin="0,0,6,0" FontSize="12"/>
            <TextBlock Text="console" FontWeight="Bold" FontSize="14" VerticalAlignment="Center"/>
          </DockPanel>
          <RichTextBox x:Name="Log" IsReadOnly="True" Foreground="#C9C9C9" FontSize="12" Padding="14,4,10,10"
                       VerticalScrollBarVisibility="Auto" Background="Transparent" BorderThickness="0">
            <RichTextBox.Template>
              <ControlTemplate TargetType="RichTextBox">
                <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}"/>
              </ControlTemplate>
            </RichTextBox.Template>
            <FlowDocument PagePadding="0"/>
          </RichTextBox>
        </DockPanel>
      </Border>
    </Grid>

    <!-- Bottom bar: console, what is running, progress, cancel, and the open page's main buttons -->
    <Border Grid.Row="2" Grid.Column="1" Background="{DynamicResource PanelBg}" BorderBrush="#262626" BorderThickness="0,1,0,0" Padding="16,9">
      <DockPanel>
        <Button x:Name="ConsoleBtn" DockPanel.Dock="Left" Margin="0,0,14,0" ToolTip="show what the toolkit is doing">
          <StackPanel Orientation="Horizontal">
            <TextBlock Text="&gt;_" Foreground="#5B8CFF" FontWeight="Bold"/>
            <TextBlock Text="console" Margin="8,0,0,0" FontWeight="Bold" Foreground="#E1E1E1"/>
            <Ellipse x:Name="ConsoleDot" Width="7" Height="7" Fill="#5B8CFF" Margin="8,0,0,0" VerticalAlignment="Center" Visibility="Collapsed"/>
          </StackPanel>
        </Button>

        <StackPanel x:Name="ActInstall" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0">
          <Button x:Name="AppsShowSel" Content="selected apps: 0" Margin="0,0,10,0" ToolTip="show only the apps you picked"/>
          <Button x:Name="AppsRemove" Visibility="Collapsed" Style="{StaticResource Hold}" Margin="0,0,10,0" Content="hold to uninstall" ToolTip="uninstalls the selected apps. press and hold for 2 seconds."/>
          <Button x:Name="AppsUpgrade" Visibility="Collapsed" Style="{StaticResource HoldRun}" Margin="0,0,10,0" Content="hold to update" ToolTip="updates the selected apps to their newest version. apps that are not installed are skipped. press and hold for 2 seconds."/>
          <Button x:Name="AppsPortable" Visibility="Collapsed" Content="portable"/>
          <Button x:Name="AppsGo" Visibility="Collapsed" Style="{StaticResource HoldRun}" MinWidth="210" Margin="0" Content="hold to install" ToolTip="installs the selected apps. press and hold for 2 seconds."/>
        </StackPanel>
        <StackPanel x:Name="ActTweaks" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0" Visibility="Collapsed">
          <Button x:Name="TweaksGo" Visibility="Collapsed" Style="{StaticResource HoldRun}" MinWidth="210" Margin="0" Content="hold to run tweaks" ToolTip="runs the ticked tweaks. press and hold for 2 seconds."/>
        </StackPanel>
        <StackPanel x:Name="ActCustom" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0" Visibility="Collapsed">
          <TextBlock Text="switches change right away. undo puts them back." Foreground="#9A9A9A" VerticalAlignment="Center"/>
        </StackPanel>
        <StackPanel x:Name="ActDebloat" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0" Visibility="Collapsed">
          <CheckBox x:Name="DbRestore" Style="{StaticResource Check}" IsChecked="True" VerticalAlignment="Center" Margin="0,0,14,0">
            <TextBlock Text="restore point" Foreground="#E1E1E1"/>
          </CheckBox>
          <Button x:Name="DbInstall" Visibility="Collapsed" Style="{StaticResource HoldRun}" Margin="0,0,10,0" Content="hold to reinstall" ToolTip="puts the selected apps back from the microsoft store. press and hold for 2 seconds."/>
          <Button x:Name="DbJunk" Visibility="Collapsed" Style="{StaticResource Hold}" Margin="0,0,10,0" Content="hold to remove all junk" ToolTip="no need to select: removes the recommended and sponsored apps, and stops windows installing them again. calculator, photos, notepad and the store stay. press and hold for 2 seconds."/>
          <Button x:Name="DbGo" Visibility="Collapsed" Style="{StaticResource Hold}" MinWidth="210" Margin="0" Content="hold to remove" ToolTip="removes the selected apps for every user. press and hold for 2 seconds."/>
        </StackPanel>
        <StackPanel x:Name="ActPerf" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0" Visibility="Collapsed">
          <TextBlock x:Name="PerfCount" Foreground="#9A9A9A" VerticalAlignment="Center" Margin="0,0,14,0"/>
          <Button x:Name="PerfGo" Visibility="Collapsed" Style="{StaticResource HoldRun}" MinWidth="210" Margin="0" Content="hold to apply" ToolTip="applies the changed switches. press and hold for 2 seconds."/>
        </StackPanel>
        <StackPanel x:Name="ActFixes" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0" Visibility="Collapsed">
        </StackPanel>
        <StackPanel x:Name="ActSettings" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0" Visibility="Collapsed">
          <TextBlock Text="settings are saved for next time." Foreground="#9A9A9A" VerticalAlignment="Center"/>
        </StackPanel>
        <StackPanel x:Name="ActEnt" DockPanel.Dock="Right" Orientation="Horizontal" Margin="14,0,0,0" Visibility="Collapsed">
          <TextBlock x:Name="EntEdition" Foreground="#9A9A9A" VerticalAlignment="Center"/>
        </StackPanel>

        <Button x:Name="TaskCancel" DockPanel.Dock="Right" Margin="14,0,0,0" Visibility="Collapsed">
          <TextBlock Text="cancel" Foreground="#F5A524" FontWeight="Bold"/>
        </Button>
        <TextBlock x:Name="ProgText" DockPanel.Dock="Right" Foreground="#9A9A9A" VerticalAlignment="Center" Margin="12,0,0,0"/>
        <Grid x:Name="ProgBox" DockPanel.Dock="Right" Width="180" Height="8" VerticalAlignment="Center" Visibility="Collapsed" ClipToBounds="True">
          <Border Background="#262626" CornerRadius="4"/>
          <Border x:Name="ProgFill" Background="#5B8CFF" CornerRadius="4" Width="0" HorizontalAlignment="Left"/>
        </Grid>
        <TextBlock x:Name="StatusText" Text="ready" Foreground="#C9C9C9" VerticalAlignment="Center" TextTrimming="CharacterEllipsis"/>
      </DockPanel>
    </Border>

    <!-- "more" menus, one per page. They open above the bottom bar. -->
    <Grid x:Name="Menus" Grid.Row="0" Grid.RowSpan="3" Grid.Column="0" Grid.ColumnSpan="2" Panel.ZIndex="50">
      <!-- install page dropdowns (placed under their button when opened) -->
      <Border x:Name="MenuSearch" Style="{StaticResource MenuBox}" Width="460" Padding="6" HorizontalAlignment="Left" VerticalAlignment="Top">
        <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="520"><StackPanel x:Name="SearchList"/></ScrollViewer>
      </Border>
      <Border x:Name="MenuLang" Style="{StaticResource MenuBox}" Width="200" Padding="6" HorizontalAlignment="Left" VerticalAlignment="Top">
        <StackPanel>
          <Button x:Name="LangMenuEn" Style="{StaticResource MenuItem}"><TextBlock Text="english"/></Button>
          <Button x:Name="LangMenuEs" Style="{StaticResource MenuItem}"><TextBlock Text="espa&#241;ol"/></Button>
          <Button x:Name="LangMenuFr" Style="{StaticResource MenuItem}"><TextBlock Text="fran&#231;ais"/></Button>
          <Button x:Name="LangMenuAr" Style="{StaticResource MenuItem}"><TextBlock Text="&#1575;&#1604;&#1593;&#1585;&#1576;&#1610;&#1577;" FontFamily="Segoe UI"/></Button>
        </StackPanel>
      </Border>
      <Border x:Name="MenuVer" Style="{StaticResource MenuBox}" Width="240" Padding="6" HorizontalAlignment="Left" VerticalAlignment="Top"><StackPanel x:Name="MenuVerList"/></Border>
      <Border x:Name="MenuSplit" Style="{StaticResource MenuBox}" Width="260" Padding="6" HorizontalAlignment="Left" VerticalAlignment="Top"><StackPanel x:Name="MenuSplitList"/></Border>
      <Border x:Name="MenuCat" Style="{StaticResource MenuBox}" Width="250" HorizontalAlignment="Left" VerticalAlignment="Top">
        <StackPanel>
          <ScrollViewer VerticalScrollBarVisibility="Auto" MaxHeight="480"><StackPanel x:Name="CatList"/></ScrollViewer>
          <Border Style="{StaticResource MenuLine}"/>
          <Button x:Name="AppsCollapse" Style="{StaticResource MenuItem}" Content="collapse all groups"/>
          <Button x:Name="AppsExpand" Style="{StaticResource MenuItem}" Content="expand all groups"/>
        </StackPanel>
      </Border>
      <Border x:Name="MenuPick" Style="{StaticResource MenuBox}" Width="340" HorizontalAlignment="Left" VerticalAlignment="Top">
        <StackPanel>
          <TextBlock Style="{StaticResource MenuHead}" Text="adds a set of apps to your selection"/>
          <StackPanel x:Name="PickList"/>
        </StackPanel>
      </Border>

    </Grid>
  </Grid>
</Window>
'@)

$Window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $Xaml))
if (-not $Window) { Write-Host 'the window could not be built.'; return }
$UI = @{}
$Xaml.SelectNodes('//*[@*[local-name()="Name"]]') | ForEach-Object { $UI[$_.Name] = $Window.FindName($_.Name) }
$UI.VersionText.Text = $AppVersion
$UI.NameText.Text = $AppName.ToUpper()
if ($Lang -eq 'ar') { $Window.FlowDirection = 'RightToLeft' }
$Window.Add_SourceInitialized({
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $Window).Handle
    [TkWin]::TitleDark($h, -not [TkLook]::Light); [TkWin]::Round($h)
})

# ---------- title bar: the window buttons ----------
$SunIco  = 'M8.5,12 A3.5,3.5 0 1,1 15.5,12 A3.5,3.5 0 1,1 8.5,12 Z M12,2 V4 M12,20 V22 M2,12 H4 M20,12 H22 M4.9,4.9 L6.3,6.3 M17.7,17.7 L19.1,19.1 M4.9,19.1 L6.3,17.7 M17.7,6.3 L19.1,4.9'
$MoonIco = 'M20,14.5 A8,8 0 1,1 9.5,4 A6.5,6.5 0 0,0 20,14.5 Z'
$MaxIco = 'M0.5,0.5 H9.5 V9.5 H0.5 Z'; $RestoreIco = 'M0.5,2.5 H7.5 V9.5 H0.5 Z M2.5,2.5 V0.5 H9.5 V7.5 H7.5'
$UI.ThemeIco.Data = [System.Windows.Media.Geometry]::Parse($(if ([TkLook]::Light) { $MoonIco } else { $SunIco }))
$UI.MinBtn.Add_Click({ $Window.WindowState = 'Minimized' })
$UI.MaxBtn.Add_Click({ $Window.WindowState = if ($Window.WindowState -eq 'Maximized') { 'Normal' } else { 'Maximized' } })
$UI.CloseBtn.Add_Click({ $Window.Close() })
# maximized, windows puts the edges of the window off the screen: keep everything inside it
$Window.Add_StateChanged({
    $max = $Window.WindowState -eq 'Maximized'
    $UI.MaxIco.Data = [System.Windows.Media.Geometry]::Parse($(if ($max) { $RestoreIco } else { $MaxIco }))
    $UI.MaxBtn.ToolTip = if ($max) { 'restore' } else { 'maximize' }
    $fr = 0; if ($max) { $fr = 8; try { $fr = [TkWin]::Frame() / [System.Windows.Media.VisualTreeHelper]::GetDpi($Window).DpiScaleX } catch {} }
    $UI.RootGrid.Margin = "$fr"
})

# The window shows now and the pages fill in while it is on screen (it opens much sooner).
# Until everything is built, clicks only reach the window buttons.
$script:Loading = $true
$UI.StatusText.Text = 'loading...'
$Window.Cursor = [System.Windows.Input.Cursors]::AppStarting
$Window.Add_PreviewMouseDown({ param($s, $e) if ($script:Loading -and -not ($UI.MinBtn.IsMouseOver -or $UI.MaxBtn.IsMouseOver -or $UI.CloseBtn.IsMouseOver)) { $e.Handled = $true } })
$Frame = New-Object System.Windows.Threading.DispatcherFrame
$Window.Add_Closed({ $Frame.Continue = $false })
function Update-Window { $Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Background) }
# open as big as the screen comfortably allows (more room, so long names wrap less)
$wa = [System.Windows.SystemParameters]::WorkArea
$Window.Width  = [Math]::Max($Window.MinWidth,  [Math]::Min(1560, [int]($wa.Width * 0.85)))
$Window.Height = [Math]::Max($Window.MinHeight, [Math]::Min(940, [int]($wa.Height * 0.9)))
$Window.Show()
Update-Window

# =====================================================================
#  UI BUILDERS
# =====================================================================
$Brush = New-Object TkBrush   # BrushConverter that swaps colors in light mode
$Accent  = '#5B8CFF'     # main color: buttons, selected items, headings
$Caution = '#F5A524'     # warnings
$Style = @{}
foreach ($s in 'Check', 'Mini', 'MiniSeg', 'Preset', 'Tile', 'Chip', 'Run') { $Style[$s] = $Window.FindResource($s) }

function New-Text([string]$Text, [double]$Size = 14, [string]$Color = '#E1E1E1', [string]$Weight = 'SemiBold') {
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $Text; $t.FontSize = $Size; $t.Foreground = $Brush.ConvertFromString($Color)
    $t.FontWeight = $Weight; $t.TextWrapping = 'Wrap'
    $t
}
function New-Box {
    $b = New-Object System.Windows.Controls.Border
    $b.Background = $Brush.ConvertFromString('#191919'); $b.CornerRadius = 11
    $b
}
function Add-Section($Panel, [string]$Title) {
    $t = New-Text $Title 15 $Accent 'Bold'; $t.Margin = '0,22,0,10'
    [void]$Panel.Children.Add($t)
}
function Add-Desc($Panel, [string]$Text) {
    if (-not $Text) { return }
    $d = New-Text $Text 13 '#9A9A9A'; $d.Margin = '12,7,12,2'
    [void]$Panel.Children.Add($d)
}
# Heading inside a dark panel
function Add-Head($Panel, [string]$Title, [string]$Color = $Accent) {
    $t = New-Text $Title 13.5 $Color 'Bold'; $t.Margin = '0,12,0,3'
    [void]$Panel.Children.Add($t)
}
# A compact checkbox or switch row. The description shows when you hover.
# When a change works. Shown as a dot before the name, and in the tooltip.
$SpeedLook = [ordered]@{
    now      = @('#4ADE80', 'instant',          'works right away.')
    explorer = @('#F5A524', 'explorer restart', 'shows after explorer restarts (tweaks do it for you; for switches press "restart explorer").')
    restart  = @('#FF6B78', 'pc restart',       'works after you restart the pc or sign out.')
}
# Settings that only work after a restart or sign-in, by name (the data has no flag for them).
$RestartNames = @('ipv4 over ipv6 - prefer', 'ipv6 - disable', 'num lock on at startup', 'sticky keys shortcut', 'mouse acceleration', 'faster menus', 'detailed sign-in messages', 'blur on sign-in screen', 'email on sign-in screen')
function Get-Speed($x) {
    if ($x.R -or $x.Restart -or $x.S -or $RestartNames -contains $x.N) { 'restart' } elseif ($x.X) { 'explorer' } else { 'now' }
}
function New-SpeedDot([string]$Speed) {
    $d = New-Object System.Windows.Shapes.Ellipse
    $d.Width = 8; $d.Height = 8; $d.Margin = '0,0,9,0'; $d.VerticalAlignment = 'Center'
    $d.Fill = $Brush.ConvertFromString($SpeedLook[$Speed][0])
    $d
}
function New-Legend($Panel) {
    $n = New-Text 'takes effect:' 12.5 '#7A7A7A'; $n.VerticalAlignment = 'Center'; $n.Margin = '0,0,12,0'
    [void]$Panel.Children.Add($n)
    foreach ($k in $SpeedLook.Keys) {
        $d = New-SpeedDot $k; $d.Margin = '0,0,7,0'; [void]$Panel.Children.Add($d)
        $x = New-Text $SpeedLook[$k][1] 12.5 '#C9C9C9'; $x.VerticalAlignment = 'Center'; $x.Margin = '0,0,16,0'
        [void]$Panel.Children.Add($x)
    }
}
function New-Row([string]$StyleName, [string]$Label, [string]$Tip, $Tag, [string]$When = '', [string]$Speed = '') {
    $c = New-Object System.Windows.Controls.CheckBox
    $c.Style = $Style[$StyleName]; $c.Tag = $Tag
    $t = New-Text $Label 13 '#E1E1E1'
    if ($Tip -or $Speed) {
        $row = New-Object System.Windows.Controls.DockPanel
        if ($Speed) { $dot = New-SpeedDot $Speed; $dot.VerticalAlignment = 'Top'; $dot.Margin = '0,5,9,0'; [void]$row.Children.Add($dot); $When = "$($SpeedLook[$Speed][2]) $When" }
        # the "i" sits inside the text and stays with the last word when the name wraps
        if ($Tip) { [TkLook]::Label($t, $Label, $null, (New-InfoMark)) }
        [void]$row.Children.Add($t)
        $c.Content = $row
        if ($Tip) { Set-Tip $c $Label $Tip $When }
    } else { $c.Content = $t }
    $c
}
# a small round "i" after a name: there is an explanation when you point at it
function New-InfoMark {
    $b = New-Object System.Windows.Controls.Border
    $b.Width = 17; $b.Height = 17; $b.CornerRadius = 8.5; $b.Margin = '7,0,0,0'; $b.VerticalAlignment = 'Center'
    $b.Background = $Brush.ConvertFromString('#3A3A3A')
    $i = New-Text 'i' 10.5 '#FFFFFF' 'Bold'; $i.HorizontalAlignment = 'Center'; $i.VerticalAlignment = 'Center'
    $b.Child = $i
    $b
}
# tooltip: the name in bold, what it does, and when it takes effect. shows almost at once and stays.
# Built the first time it opens (building them all at start made the app open slower).
$TipInfo = @{}
# (the opening event does not bubble, so every row gets this same handler)
# Tooltip pictures: a gif (or png) named after the switch (taskbar on second screens -> taskbar-on-second-screens.gif).
# A gif plays its frames over and over (on, off, on...) while the tooltip is open.
# Looked for in a "tips" folder next to the script, then on github next to toolkit.ps1. No picture: text only.
$TipBase = $ScriptUrl -replace '[^/]+$', 'tips/'
$TipDir  = if ($env:TOOLKIT_TIPS) { $env:TOOLKIT_TIPS } elseif ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot 'tips'))) { Join-Path $PSScriptRoot 'tips' } else { $null }
$TipMiss = @{}
function Get-TipSlug([string]$Name) { ($Name.ToLower() -replace '[^a-z0-9]+', '-').Trim('-') }
function New-TipPicture([string]$Name) {
    $slug = Get-TipSlug $Name
    if (-not $slug -or $TipMiss[$slug]) { return $null }
    if ($TipDir) { $cands = @('gif', 'png' | ForEach-Object { Join-Path $TipDir "$slug.$_" } | Where-Object { Test-Path $_ }) }
    else { $cands = @("$TipBase$slug.gif", "$TipBase$slug.png") }
    if (-not $cands.Count) { $TipMiss[$slug] = $true; return $null }
    $img = New-Object System.Windows.Controls.Image
    $img.Stretch = 'Uniform'; $img.StretchDirection = 'DownOnly'; $img.MaxWidth = 640; $img.MaxHeight = 240; $img.HorizontalAlignment = 'Left'
    $fr = New-Object System.Windows.Controls.Border
    $fr.Child = $img; $fr.CornerRadius = 6; $fr.Margin = '0,8,0,2'; $fr.HorizontalAlignment = 'Left'
    $fr.BorderBrush = $Brush.ConvertFromString('#383838'); $fr.BorderThickness = 1
    $fr.Background = $Brush.ConvertFromString('#000000')
    $tm = New-Object System.Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds(1300)
    $st = @{ I = 0; F = @(); C = $cands; K = 0; Img = $img; Fr = $fr; Tm = $tm; Miss = $TipMiss; Slug = $slug; Cache = (Join-Path $env:LOCALAPPDATA 'boltkit\tips') }
    $st.Play = {
        $st.Tm.Stop(); $st.I = 0
        if ($st.F.Count) { $st.Img.Source = $st.F[0] }
        if ($st.F.Count -gt 1 -and $st.Img.IsVisible) { $st.Tm.Start() }
    }.GetNewClosure()
    $st.Show = { param($d) $st.F = @($d.Frames); & $st.Play }.GetNewClosure()
    # try the gif, then the png; when neither is there (or there is no internet) the picture space goes away
    $st.Next = {
        if ($st.K -ge $st.C.Count) { $st.Fr.Visibility = 'Collapsed'; $st.Miss[$st.Slug] = $true; return }
        $u = $st.C[$st.K]; $st.K++
        # (a closure made inside a closure only keeps local variables, so $st goes in a local first)
        $s = $st
        if ($u -match '^https?:') {
            # from github: windows' own web loader never finishes for gifs, so the bytes are downloaded here
            # and kept in %LOCALAPPDATA%\boltkit\tips, so the next time the picture shows at once
            $cache = Join-Path $s.Cache ([IO.Path]::GetFileName($u))
            if (Test-Path $cache) { $u = $cache }
            else {
                $wc = New-Object Net.WebClient
                $wc.Add_DownloadDataCompleted({
                    param($x, $e)
                    if ($e.Error -or -not $e.Result) { & $s.Next; return }
                    try { [void][IO.Directory]::CreateDirectory($s.Cache); [IO.File]::WriteAllBytes($cache, $e.Result) } catch {}
                    $dd = $null; try { $dd = [System.Windows.Media.Imaging.BitmapDecoder]::Create((New-Object IO.MemoryStream (, $e.Result)), 'None', 'OnLoad') } catch {}
                    if ($dd) { & $s.Show $dd } else { & $s.Next }
                }.GetNewClosure())
                $wc.DownloadDataAsync([Uri]$u)
                return
            }
        }
        $d = $null
        try { $d = [System.Windows.Media.Imaging.BitmapDecoder]::Create([Uri]$u, 'None', 'OnLoad') } catch { }
        if ($d) { & $s.Show $d } else { & $s.Next }
    }.GetNewClosure()
    $tm.Add_Tick({ if (-not $st.Img.IsVisible) { $st.Tm.Stop(); return }; $st.I = ($st.I + 1) % $st.F.Count; $st.Img.Source = $st.F[$st.I] }.GetNewClosure())
    $img.Add_IsVisibleChanged({ & $st.Play }.GetNewClosure())
    & $st.Next
    $fr
}function New-TipPanel($i) {
    $p = New-Object System.Windows.Controls.StackPanel
    $h = New-Text $i[0] 12.5 '#FFFFFF' 'Bold'; $h.TextWrapping = 'Wrap'; [void]$p.Children.Add($h)
    $d = New-Text $i[1] 12 '#C9C9C9'; $d.TextWrapping = 'Wrap'; $d.Margin = '0,4,0,0'; [void]$p.Children.Add($d)
    $pic = New-TipPicture $i[0]; if ($pic) { [void]$p.Children.Add($pic) }
    if ($i[2]) { $w = New-Text $i[2] 11 '#8FB0FF'; $w.TextWrapping = 'Wrap'; $w.Margin = '0,6,0,0'; [void]$p.Children.Add($w) }
    foreach ($t in $p.Children) { if ($t -is [System.Windows.Controls.TextBlock]) { $t.MaxWidth = 318; $t.HorizontalAlignment = 'Left' } }
    $p
}
$OnTipOpen = [System.Windows.Controls.ToolTipEventHandler]{
    param($s, $e)
    $el = $e.Source; $i = $TipInfo[$el]; if (-not $i) { return }
    $TipInfo.Remove($el)
    $el.ToolTip = New-TipPanel $i
}
function Set-Tip($El, [string]$Title, [string]$Text, [string]$When = '') {
    $El.ToolTip = $Text
    $TipInfo[$El] = @($Title, $Text, $When)
    $El.Add_ToolTipOpening($OnTipOpen)
    [System.Windows.Controls.ToolTipService]::SetInitialShowDelay($El, 150)
    [System.Windows.Controls.ToolTipService]::SetShowDuration($El, 60000)
}


# App icons that the website icon gets wrong (48 px png). Taken from each app's official installer, repo or package.
$IconData = @{
    'cpu-z' = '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'
    'hwmonitor' = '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'
    'msi afterburner' = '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'
    'ubisoft connect' = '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'
    'ea app' = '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'
    'corsair icue' = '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'
    'steelseries gg' = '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'
    'k-lite codecs' = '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'
    'putty' = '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'
    'revo uninstaller' = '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'
    'ditto' = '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'
    'bulk crap uninstaller' = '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'
    'eartrumpet' = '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'
    'sunshine' = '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'
    'mpc-hc' = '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'
    'nanazip' = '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'
    'libre hardware monitor' = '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'
    'lively wallpaper' = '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'
    'process explorer' = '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'
    'autoruns' = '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'
    'powertoys' = 'iVBORw0KGgoAAAANSUhEUgAAADAAAAAwCAYAAABXAvmHAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAguSURBVGhD7ZqLT1RXHsfH/g9tUhITdmtsa9euSVfra6nM89553Jk7w1PcXeoTRFFru1i2u25BrLWuwIKNzWplRR5FUHnM8BxeqYJ15S0wMKKgMPWBLYhtN238bn5nGGBmwKwyTWjCTT65E+Z7fr/f98y5v3NgkEimXD2t5l23e6zH7W2W9LkK1dfTatk9te6Jq7e9tOH74SbcuVE3Z6H6ettKL3vWzq6eVnPlkL0G3c0lcxaqz9ZmsU4U3ddRtnOwp7bG1lJSdTBx3/Cundvwzu7tcxaq70BC3IOeNnPVYK+1UmJvLz35w/BVDNlrsSs2Cr9/SwYVp56zUH07d2yFo68Oo45GSOjBoLVFHw85JJHBYPBCMBigE0V3DITBG0GcFoNg8ECEKOhhFHReiAa9Vw0E1bdnVxRsLWbcslX9fwZEgwEaUQRnNIKfimgEpxe90RjB8SZwaie82gS12giDRvTCqNHBpOUQNA69Nmk4iHodDAbRq5anNkAzrxVFHJHKYVm+EufeXO3kd6txTr4OFyJ5XPgjN0kED8tHK1GW8TrKTvyWUX5yKbL/tQLBqTw0yTz045hSA7HqcBz8D1jgn1QE/6RC+B8shv/BEgRGxsKk42dvQCca2MyXrloL/PoVfLv4NYwQ/kswuvYNjMXIMBYldbJNirFNMjw+/zLQ8zzQ9qKT9ucx1PISwmsUUFUqIFTJGcHVK/BqSTokXwCSvO8hyXsESf5/ISn4EStiEhGilvvGAC2X82sCWPEDr76OW8SipbgdsBxD0XIMbZU52SLD0EY5vsldgrEmPzxsWIjRhoV43OgH+8XFCLMowRUrIZQoGMElK/Gb/GRITo9gQeYdPJfpwIKsu5Bk38fK6P0IUSt8a4Bmnoq/TSxaisGA5XBEy+HYKnOyRQbHRjm+zV2CR81+GGtciIeNC/H4sh/sl6YxYHYZGMWCzLt4LvNrLMi6B0n28LyBeQPzBuYNzBuYNzBvYN7AL9rAd81+eDRuAJf9cP2JBh5CMm5A8nMYoOO0edVa/PTSKxhe/BoeEL9agm/WvoGRGBlGoqROtkkxskmGH8+9DHS/gMctLzLQ+gIGmhYh3KqAqkIBoVLOCLa+iSXFaZDk/ARJ7hgkuaOQnP0OkvwfsCImwTfHaT0zIWKfikN6QCCOrpM6CZAimVcgOUKD5HD1JGEapL23DscOrkZ64hocS1yDTxNX4XDCWwj6ixbaeC308RqGMV6JwLjtWLY3Hcv2pmLZ3hQsezcVy977J5QRm2EUNLM3QNCvlCpRRKAoQjoFmUGEXPBAL0LGmxAoNyFQMYlMYYReJcLATcUIE69BECcdR+a8q6QQdVS8D36ldKHX6yEIAgTBdXe+9tS5mNTR3flar/fWuWsn41M+Tx3x1AYomFarQ8onf4PVfArF+cdRUnAcZYUn8EVmKsLCQtj7Lr1ao0X0tk0wn/sMlvOfMS1RUXwS8XGx4PnJ+DQuNDQEuadTWDzSUfwq8ymkHNkPrVbL8s/KgE4QoFZrcTYrDfdu1qGvoxQ3rpVh0F6F5ksFiIgIZ0VPTbB3z3b0d5Wjv6uCaYmv+2pw5NAHUCo5N7Pr14eh6VI+i0c6ik958rPToFZroNP5yEBWxlEMdFfg2n+K0Hm1CPZ2CxpqchCxPszLACXobi5mMUlLUHGHkt73MhAeHopLNTksHukofn93BXL+nexbA2cyjrJZ7bhCSQrR22bGpersGQ10NRWhq6mYaQma2ZkMXKzOYfFIR/FvdpX70IBOAM9rcDY7Dff769FHS6KzHEN2K5obCrBhmiX0Li2h7gr0d1cyLXGHltDHH0ChULkZYEuooYDFIx3Fv9dfj4KcdPBq9ewNUFfQaLRIT0nARWsWKks+Z9SWn8aFvE8RFh4KzZSHmFdrEBO1CVZLBqyWUxP6+opM/DV+Dzhu8o9VNI6awPncY6grPz2h/dKahWOpiSyvZ6d7agMuRFGEyWR0YnTejUajl45apSga3LVGp5ZieOoJem9qXEI0Tq99JgOUmH4eKFVAKlNOIJervPo1Fa/V6dx0RKBMwZaMpwkaL1eo3LVSBVQc76V9JgOUgHg7cgN2xmxBTPRmxo7tmxG1dSOMRtHNBH3kIaHBTt12p5agsRERYW5LgsZRkRRnp4f27cg/TOSelQH2EKs1OPP5P3CzsxztX11Ax5VC9LSWTNuFOF6N3bFR6LxaiK6rRUxL9LWX4tCBfdN3IWs2elvNTEfx6WHOyvBVFxpvo7RbOuxWNrCn1cxa3ZX6PC8DNP6d3dGsr9vbS5mWuGWrxOGP4qc18FV9HotHOoo/aLci70yqbw384jcyMnDLVsGS0CZ1vcOCxtqZDdhaimFrKRnf0Ipws3NmAzQRFI90FH/A9jMYoLPJ8EA9blwrZ8+C47oVLY3eG5lS5TwLUREDtkqmJe7emGkjC2UbIsUjHcW/P+DcyHxigLoABXn/z7Fsc0n+ZD87KaYd/RAfJ8UjOCjILQmdMCP/tAGpR/Yj9cjfmZZIT05gHYY2p4nJ0QkICjLhUFI8i0c6in8sJZGdXHU63ey7kAuNWgulimP9WUmoeHCc2isBK0wQoFLxDKYd1089drug8RSH3icdi6/k2Ox7aolnNuDqyZ546p6k99Q8STuT3stAX1vZCfqeeNBey/p3wBz/npjqix3/nnhkqBGSvnbzLkdvTZ2t1VydlBD3IHbHNuZwrkL1Hfgw7oGt1Vwz1Fs9+S8HdNnazFWOvlr28cxVWH1tlmq3wl2XvaO0bsRxma2tuQrV19tR+qWr5v8BdRXR5hl21YQAAAAASUVORK5CYII='
    'windows terminal' = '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'
    'powershell 7' = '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'
    'g-helper' = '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'
    'amd ryzen master' = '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'
    'amd adrenalin' = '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'
    'nvidia profile inspector' = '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'
    'ddu' = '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'
    'dlss updater' = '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'
    'wacom tablet' = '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'
    'voicemeeter banana' = 'iVBORw0KGgoAAAANSUhEUgAAADAAAAAwCAYAAABXAvmHAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAABY7SURBVGhD1ZdneNTXlfD1+f2w9j67m7xexzYCdWlm1Os0TdVoRjMadZAoL9hxHDcc3CAB3DCxjR2KKKIa2wQw3SCKJCTUkBjRi4ZiO4m9NupCWKAy85/fPvc/AhNvsp9ffzjPvff0c9s5J2TcovzUb0+8MGZN8PycwGdPPOfPTdwdMmZNuEZBBjiSfx6QNzEWpDGem/hdyJhF5cGRiM+qxGeNnwDV/79giWfcEo/w2Z8b7w0JmKI8OBRgiUUyqwhYlUGwKCYgLghWxY9wH/8A7u9o/4D+oK5/KvdPaDIIn5QETPH4zfGQqyJgi/WGBCyRHuxCOB7JFAvqSZD5OOjDwRwLFkVw1IVD1uOgCQXBZ4kDY1RwnfF4ENShkB0xIRcHppggLvOJv8cbo4Nywo6Qy5o0YS/uR1v3aGKU549BRigBQxx+oSNHbHi0NyRgFScQh2SKRspRIk3V4Z9qCN41SwxYoglYY/G7kpHKsgkUawjkCCfCwByD5M7EV27GV2FEKsggYFUFAzNFEchRIBWrkabqkZxCXywBU6RMw5WOb5oJ/3QzgRI1AZsS9BM689PwlWXjKzfin27CX2HGP8OKv9yAlJOEZIqA3Gj8OQpvSMCs8OBQyTslFWZw6/hBBq9dxffh25AbT0DzKKPOeIaq3uOHK53c3bcj6IwmlPHXfsvQ8eP0fnWd3i8vM9hcy933FxNwZEL6rxgrUjN0dD+D3rMML3kFvzEWv34y/hcqGKmupv/Gdfq/9nLrbDsjlUsJ5MQTMCsZXrWEwYsX6bl2hYErZxm8eJmBr76lv70W3wwLaJ4AWxxSjsobIlkUHuwq0Ewm4Erl1pG9dI+Ncqd6H+SlQsK/4ctLo7elnu5xiaFdWwlYVEhzKrh17hK9vf30ddQzKOh9A/R+e5U7S14lkPo4fmc6PZfO8v3YXe6s/COSPgb/9DyGTjbS33+LwbMt9DccovtmH/1d/dxZ8Q7jzgzubKqkb3iYnm/+wq0je/hh316Gjh3n1o5N+Ep1oBUBKAnY5ADiPNiVYIiU7+bYorl81/stPZdOIRVng/IX+Kba+P7GVbq6vmPk+RIkWxKjR4/SOzTM7Z2bkPLTkZyZ3N24ku7hIfrOtePLS0HKVdHnaaOrp4+RpW+CI407m9fz/dAwA401jIprkpvI3coV9A0O0t/RKF/FkdXL6O7tZbD2EP7CTCR9KJJFgZSbhN+qImAUV0iJlBP/QADi8ahD8ZcauXnlPDe7vsH3bAUBXQTjb8yl92YXA2dPITmTCEx30vdf3/Ft99+4O28mpDxCIPnf8ZfqGLpyg77+IUZenY7kTmKgtZnumwOMvb0Af4mW3lP19A30M7bsLSTNFKS0x/GV2bj72WpG1y5DKtYwUrWcnpt9DB2uRnJp8GWH4rdEgi4MySQeevREAA+egHjZmlACtmR+OLiXvq5uRlctw+9KYXTTSgZudnH7zxtAPMwXZ9LVc5Nvv/YyVuyAtClImsmMudP4ob2Nvp5B7rz7KlJxFreaGunvHmRk6TzGphoYuHCG29/3M7rgJSTDFALaUCRzLJIrUf6F/PYk7mwSAdyk58oVbu3fxeDBzxne+2f8r/0WKScBDGHyFZKsyp+cgCGSgDWBkRWLZQcHa2sYnW6j/+g+em5+y+ibz4M+ivHXn6a35ya9nZ34842QLr7CKfgLsrjV1kB3XzdD7/8BX7GeH5qaGegdZPCPLzBeamTowkV6u/q4O/9ZAqZJSKYpSIYopNRJkPKfSPZ4hjevpO9mH73f36S/8yI9X11m8PIF7q76AL89BXSTJwJ48ATMsXIi8WeFMz7dRs/XnfReOcfoay/Rf+6c/BtIZSYC6WGM/P45unp6Gbz6lXzlJPVjoJ6M5Eyj33OS7t4ufnjvVcaL9NxubKKnt4/hpS/jLzPQd/kM3d03GVvwLBiiZef9wnZuxv17fvvjKrq6+7nVWIfvmVJ8ZVr595HEe7BOvNe/D0DcqxiwxhHICsXnTOV2/RH6v7vOUNMxBv72HcPVewjkJkPSo/h+XUBP99/o6+pl9IWpSBm/IJD8H4yXmei6/hX9PX3455bjd2Vwq7WZvu7vGV26gPFiLf0n6+kZHGS08o+gjcaf+gT+abmMfLKWkdVvEyjUcmftKm729zFweCeSyA3R/weSH4H0UAJGRTBB2hT45StkjvFgiwk+DGssAf0U8boZWfM+A99+T9/tIbr/6y8Mf/AGAUssZD6C35XFwIlqeoeGGN7xMf7CDKS8JIY3rKBraJyhMx343fGiVuF2eysDPd9x5/0F+PLSubulkp7hfm411eIrteC3JjJcuYyu27cZ6mhFmmbkbuWH9Pb0MXj8IGMlZqRsJb78dPx5yQTEIzbGyYnMZxWZ2BznITcBzAqZOG6Oxp8dw+iL0+n56zd0AX2dFxivsBPQRBAwR+HXRzLy4iwGLrUx0NvDnZZTDDU209PbxcA3XzPy7nz5WvmdmfSfvUDfsJ87YncNcUjlBQycaqGrv5+hky3cqd5Pd9dfudn3HSPrPmK8KJPbW1YxOHCH/r98Q//BfdzZtY3h6oPc3raesZJ00EQiyh8pmImVHpxKJEsYARGEOZ6AOgpfQRYD1Tvp/esNhvZuIpCXBFmiRFAg6cMJGFSMzn+GvpYa+m/8jcEb3zDU3MjY+68xnp+IP/1xJJeOW0f303e1kzvvvU5Ar4KsCEZffJpb1Uf44fp1+q93MnDBw+i6ZQRsafjNSQyvWsrQhQv0XrvOzRsXGbx6jqEvv2agvZWx2U7IiAWrCr9dXCFTtEeUDD6x83IBFgumcPzmSPyizikz4Bc1jqAZYsEYi88Sjd8YhmSOYLQonfEyG/4yC/6iNLluCoh6RtYTL//rvml6OSv7jQp8hjD54foKU/GXa/DNMCCVGcEmfpcIAsYo+Ur6p+YwXmZhZKaBkdlaxv+fCV+5CUm8w+w4uZQYt4tq1BDpIUclXyHJEknAMgXJOgWMopKMxK/+FT51GH5TDIGcyWCKxif+bXMUkijMMkMhTVSLj+DXPkpAHyefopQTCdYoUAvao6CJwGeNYMwmggsDzaOQ9n/lSlNSTyagjpA/EckajU8fij/rsWAVm/YYpD8iV6OBrEmMm0MJiC8/V4WUE+UN8VvCPdjFbsXJb0AyKRiTs5xSfvF+cww+ayI+Uf9YooJJZ4LPL3bYLPCx+G2RSNYgfVwkO1HX62MZt8QynqvEb4hnzKKUgx8TesSHYFQgmeIZt6qQrEKfkBfXWGxCLAGrKPFFgSdwMfIGSzni+orEK2+SN8QnOrI80eUoZCd9lgS5Kxu3KRkXXdoEzi+PoisSfIpg52a5170JnOAVa9HZTcxNEzI5E3wW0YwE9Y7lqBiXddzTK2REgErZVtBesPvyWROCtAk743JDkzTRkdnSPBQlgTMWHAkyAZGuXSpwinVycG1XICc8hzi+OHCmgENAInIescaDLQNEphRX0pY4QUsEWzw44yBPCbYEcCQFbTnFKOhKEAnKniTXOHJ1nCvwCUE9wgexFjL2BMhLhPx0As40b0hnZqTnmj4Sr3oKnVnhdGZG0JkZTqc6DG9W2I/rLEGfgMywIG9WxMQ4gcuMDOLkucBPgMwfJuuU5+pwWbdXPaFD5p/QeY9XyN+Hez4EwZsVzlVdFJ3qSG/IlIcf8kQ+/DBhDz1M2MP/8iM89FAQ7uPEXIDgE/wP8Mq4n/I+SBe6hMyEDln23niP/579n+r6xxDxr7K8N+QXCdmeXyab+Y8E/c8Kfplk4hcJBm+IylDoSbJORZVd8LOCRHMZCcZib4hC5/LEGwqJ0+T9rEAEodS6JgIwFqLQOmV4kEkh4Cf4e+ufwv9Ge1DP/wCZ9o/p/9TmgwHEaZyeaI2T0EQToclmorPs94Uj022EJpkITTITlZFLTJadKclmJgneJBOTJiAiLYeYLAdhqdb7/AIEbUqyhYh0G5OTBS4oF6QLeybZRkR6jmxb8Mt6E01MTrYQnZkr2xWy92wJ2fDUnOBV0ud7Q5Q6lyfTXoHOWYHaMY14vYsYdR6xmjySTAVo88plSDIVosrOR22fRrazAkP+DEwFszAWzCTDVopK7yI9pxS9s4Ls/OkyXdB0rulk5JSSnT8Dg3umTNflTZPnApduLSHNUoJWlpuBMX8G5oKZZLumk2wqJNlUIPuld03H4J6B3lUh44I+urwhqZZizxvvV1LX0MyBg4com/U0k9NzidG7+d38RdTW1nLsWA1zXngda9lTbNt9gKamExw+coTaunpq6xt5c1klloIKlq/ZQH1DA0ePHuXIkaPUHa9n6/ZdLFi8hJ27D3CsvpnamiPUHDvEsfomdu8/xEuvL+aNd5dx6HANNXUnOHrkKE0N9Xy+5wDlT7/I0y+9xt6Dh6mrb+BYbZ08frhyNTrnNMKz8rwh6bZSz6r1W/nqxpd0Xr7IwjeXEJ6Ri9JYyJqqjXz95XWuXLrI7+a/gbP8KZpOnuTL61f4+LPtrKzaStWmbby0YAlWdwW7d+3n66teqg8cZO2GT1izaRtvLVvBnGdf4t0PVvLpzn1cuniWC+c72LJjN0uWrWT603NZtWYDF8+do+Z4Pes2baVq86e8t6IKx9SneGXhu1w4fwHPKQ/rt+7gi2MNnO7o4KNV60gxF3tD0i1Fng8rN3DmzGkuXbrE2o0fE5tlI9lcwK79B7l6/QbNza28OO/35JfNpqGxkda2ZlzlcwhPtaLSOojOsqHOLWPn3i/weDy8uvAtlNkuItRO4o1OVNpcVFk5uGc8Q9PJU9Q1NmEpmUV4cjbJ5iI+XFVFx6l2Plq1lhSzm4hMG9FqB0pdPi8vXEpHewd79nxBurUU94znOOM5TWvzScz5s4IB/Gn1es50nKbzipfP932BxlaAc9qTHD/RJAfQ2trGc/N+j6v8SZpaWmhrbyGvdBbRaRYUWhu/StCRnlvK9v2H6DhzmtcWvY1S5yA800aUxk5UZi6hCdmYCmfR2NZBzYkmUnOK+GVMJkmmIsQGdnhOsXzVOtLMbiIzc4hIt8ofycsL35Ud3rV7L5lmN+5pT8qncbL9NKbC2d6QdGuRZ3llFafbPXR0nKX6SA0Vc57hlUXv0NzSSkeHh6bmJl54bTH2ab/mWP0Jzp8/zcYtn7B2w2e8v3wDyQY3KQY3O3Yf5PzZc+zdvY/1mz7lw1Xrcc9+gVidk7BUC/Zpv6G5rZ3jJxrQOMt5TKUn1VLA+yvX0X6qg4PVNazZ9Bkrq7bw7CuL5WDmvv4H2j3t1NcfZ2VlJdt3bKel9STLN20j1V7uDUm1FntWrtlEa1MLB48c48ixWhYseosVazfKD+bI4WoaGhqYO/9tHBXPcLiugcuXzssPtKGxlZ17j6LLKyfZmM+2z/fL97WpsYmGhkYOHqnhN6+9gUKXx+REA3nlT9N68iT19XXo8yv4lUpHssHJB8vX0HHmHC1tHvlxH6lpYNGSZWSZXbz46nyaT7Zw6dJ5rnZe5MsbnRyoPkzpr+cSrnGKAMo8q6s+prGxiU2f7mDvwWrWrt/IZzt2s3PvPvbs20/jiSZeev1N+VqJ+3vK086c387F6CrHUDCdKHUuabkl/HnPfvktLXn/Q2wl4pucRlpOkZyoItNzsJU9RUtLM00NtWid03hEmU2SsZA/rariTIeHqk0f45o6h2x3BalmNwlaO/MWvElbWxtnzpzheGMLJ0910N7Wxgcrq0ixlogASj2VVVvkACrXb2XLZ9uD32BNHcvXbuCznXtpbGxl7quLyZ82m8bmZlra2uRv7F8jMnhUqeUxlQ61rZQ9+w5x9nQHL748X8b9e4yGsFQjcRqH/ODtU39Na2srjQ3H5QD+M95MomWq/KOcaW9l2fJV8lV7KFrLI/FGYjUO+Rc6faqD/QcOYZ/6FL95eTFnT5+hsekktuI54g0UeirXbaSluYWPVm/kvT9VcrbjFI2Nzby04C02b91GS2sbz8sn8BSNTS20nvJQMPMZlBobqUaX/GupbSXs2Fst79TCRW+SYXaizM4nxegmXuMgItmIq3Q2rSc91DU0oXdM5VFVNinmQjkAz6l2KtdWobEXE6dzoTCIos3FvD+8Q4eng117viAm00a8wU1dUwvtp8/hnv4bkQeKPVUf/5mz5y+ydEUVz7+yiHPiT647gWvak2zZuo1LFy8xb+E7FFU8SfvJk1y7dpV1H29jZdVm1m7+jOdeXYw5fyo79h3i+rVrfHFgH6vXb2LVlh0s+qCSNIub0AQ1+eWz6Th/iVbPGbJdJTyqzCLNnM/KdRu5fPkitTU1rFm/mdWbt7NkeRWu0lm8vvAtOq9c5ujRGlL0DpIMeTS2tnH5ipc5z87zhqRYijxvf7RWThC/W/we1sIZfLpzN6s2foLeWc57f1rD4Zp6npn3e/JKZ7Jz1x5aWlpl/uq6Zo6daOWdDyvlRLZi3VbqG5qpPV7P4doT1LacZtPnX5BpL+aJBA05ZbPZdeQ4Ow4cRucs5vEkLYmmAhYuXc6xugZq6xo4UneC2uYOtu+rZvbTz/H8vPkcralj86fbSTaIABx8smM3xxvbxOl4Q2L0Lo86byr6vBJSLYXE6xxobQWobYUo9U4yc0rk+iPRXCQfqd5RgtlVhrlQ1EIzsRROR51bSrw+n3RbGQZXhVxWWApnYCmchcE1nXidi+gsJ6rsQnTOGWgcZcTrnMSoHUTp8knNKcXgnIbVXS7rzXZPx5hfQbrZRYrJTXZeGRp7CXF6N7F6N2p7CcaCGWTap3lDonWiGnUwJTmb8HQrMWo7EalGItNMRKvtTE7P4YnUHMKy8ojSOJmcYmJSgp6wFFExmpicpCc8zUJklpNJqTmEplqZlGRgSrKJ0EQD4ckGufyN0biJzHIxOcVCWLKZ2Cw7cVon0dp8IjLsTE7KJjRRR2iykUkpFiYlm4nIshMukmCKkSmpZqK0bqK0BUxJyyEsw0Z4ltMbEqdzeuKy3cTpnPchVpsXnItR7yRKm0+MXIs7iNXlo9C5UGqEA/dq+TzZmRit40c5jUM+QaVe8NmCeL2LWKFDyOgcKLSidHegFCDWGruMl/l0LmJ0+TJvjLCly0MhKmWxGWo7KkMRyuxC0dA4PSpjoVw+iyON1Tpl4Vitizht0Ei03NzYUWltshKR4uOFcY2DWI1ddkChyf3RITkI4bgISBgXkCvjlHpRBtuJlfmDjsepbbK8qKuUQk5jQyHrEM2L0CMCc8q88sZpHMQbRT8gd2TOU6KlFAHEqR33uyB5rRFr4WRwHnTYKa+VMu1BvqDiB+XvQRAX1HWfrv6x8xP//d/zPajrp7QgXu7IdK7OEKXO2ZlonSqOIxiVoQCFoTC4NriJNxSgNBWRYHSTaHATl12M0lgsNzcKQ3CuzC4gfgLEQ1UailCI0ViMwlAir4WeBKFXL3iKURlK5FG2ZSpCIXQaRdPklvnijW6Uwna28KdAnidkC3/yUWQXkGCZilLv/iZEqXXtVxmLvlRo871KvUsGhT7f+9O1GMWRKbRur1Lv9op+VOabmP8Igjcof58+IS/DfR4h557QHeSV+QRd5p2Qke08ICv74PKqDMXXlfr8mv8G3skv0VFEkEMAAAAASUVORK5CYII='
    'darktable' = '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'
    'joplin' = 'iVBORw0KGgoAAAANSUhEUgAAADAAAAAwCAYAAABXAvmHAAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAA9gSURBVGhD7Zl5VFPnusa3hiTMYcaBKpqqrVZxqNXTU4/HWj2orXIqiIAgCIiIEAUcGBTBecChVqtXj2i9ONSi1qt1FgcERQaBgMxjkDEhcxgCz117J5GQgnhc596/+q71LIY/yO/59rPf7/0+COLP+rP+/yt5JqH3Pop5x8+a78mv2r/X/az/WO34rWzC+mtVqzjXWw4FX+cnBJG61kQp8EpTQmBSY8KqpMaElUn1Kl2uT/C/9CbBl9TF2gTf8zUJPqQSqxO8z1UmeJ0tp+R5pizB4zSpkgS30yUJHqeKfvT+KYMTeDp9qi7DB1XUz89HhN9sOuzze2vlvF+Av14ApiUC0/4b+ILUOWDqz8DUs8DnpBK6KE053Ykpp5SYdKodk062Y+KJNkw8rsDEnxSYcFSGCUelmPCjBON/EOOzwyKMOyTEuAMCfHZQgC8O1cPxOK/O/UT+Ge/4u+N1md67Ii9lfxF8W57peA1gn+jCoAMyWO8TwnpvC2z2CGC9m0/JamczrHY2wWpHIyy3N8ByWz0s4+phEfsGFltrYR5TC/MtNTDbXA2z6CqYRVWCFVkBVkQ5TDeVwXRjKUw3lMAkvAjGYcUwDi+BVVQ1HOIbsehYWbH7vjvzdNn6rdCEZ58E3ZTk/+USYB0vxeB4Iey0NHSfQKW9fAzZ04whu5soDd7ZQGnQjnoM2vaGkm1cLWy21sAmppqS9eZKWEVXqBRZBsuIUlhuKoHFxmKYbyiCWfhrmK7LhyGnAPZxtXA89JrnEpX4lS5jnzVz+HD94Ku1SV9fASz3SWB3QISPDohU8PtbusG14AfvauwG3173Ftw2ltcNv6VKBR9VTsmShCfBNfDrC2Ee/hpmYQUwD82H2Tou9NfkYmRsDebuepY61SnIUpe111pz6tkC1yuyVrsj7RhKguvC7xNgyJ4/wg/WgqcUy4NtbA1stlbDNqYKNlsqYb25AtZR5bCOKoNVZM+V14ZnreOCtTYPppwcGIbkY3IcF46Rv6zUZe2tBvj/nH/ybxcB23hpN/y/GRub2FoYR1XDYFMlJf0N5dBfXwb98DIwQ0vACC0GY20RjMKKYEHCry/ssfIkPIuTC9OQHBgGvcKwyFL8LeLmjbFjxzJ0gXvUggXu5l7nqlLHnwEG7f+w2NiQK7+1BuP31+Lzg7WYfICHSfurMWl/FSbuq8LE3RWYuKcCk3aXgx1TArMw1cqbaa98SA5Mg19RMl6dBcvwIkyPelzwlXvgSF3mHrWcE2Pvcb4u95NTpIF/Lza25OrH8WAcXYPhcZV4UChCg6QDdaJW1AkVqBPKKb1pkaFWIEODWI74uzwwgvNgvDYfZqFaK0/Cr8mmZBSYCbO1rzFp05OaWX5xU3SZe5Srfzjb7RyPO+YkMHhfN3yvsSHhdboNmXnDiGrYx5bj9RspqOpqBzrbASWpNnR2KNDZ0QpAiTNPa6G3OgdGa/N7xEYDbxKUBaNVGWBxCjBxfTJvhlfkF7rMPcrJP5y95GwNdwzZ9/e+f2w03cY2phrGEVUYFlOGjNIGoEuGTmUb5ApSrZDJFZDKFeholQEdQhy/VwZaYA6MQvLA0sRGDW6yOhMmgRkwDEiHaTAX48Pu8aa7bejHgFcw2yWhmjv6RCcGkZHpBV43Nrqt0jK6CjbRZfjr9nQs3PMU91/VoLNLScHL5HJ0tClw5H/y8E3MfUyITIMxh+w26thoDKjhjVe9hOHKdJisycNYzh3eFOd+DYSzXf5VwR19vBO2u98dGwq+l03KmtqkysEIKwcRUIjIKxUA2qiVV7QqIJNKMGN3HgifXDDX9B4bDbxxQDoM/V/AJCgXnwTf4k1xWtefgWD296fKuKOOdcB2lxq8n9hob1IUvHqTMt9YAhqnEDG/1QBohUQmg1whh0QqxpwDrzEgMLfP2JDgRitJvYChXxpMVr/C6KCbPAenNf0YcA1m//NEKffjo+2Ugd5iQxnoBZ4aDchdVj0emG0oxsDgAsT8VgV0KSCWyiCXyyEWizE3Ph8DArojoxsbI8rACxj5P4eBbxqMA7Px8arrPIcF/Rhw9ApmLzpeRBmw2fn+sdHMNpYR5Hig2mEpA2sKEHOt8q0BmVwGsViEOfu5IFZm91x9rdho4I380qC/IhXGAVkY6X+VN7ZfA67+7IXHCrnsI62w2d5PbGJUK09OlYywUtDWloC2toiKzcCQQhiHFWLgGi62kO9ApxwiiQRSmRRCkRDf7M0D4Z8F0z5iQ4Ib+qbCwDcV+j7PYLQyE/a+SbyxcwP6N7DgSAF35A8KlYE+ug0521htrgQ9rAzmkeWYc6wGG35rwKHkJhx62IigSzwMiSgEEZCnMqCUQSiWQCKTokUkxOw9uSD8MnvGRgPv/1wFv+IZJaZ3Cgz9MzDM5zJv1PsYmHcojzvysBw22/seiS2jK0ELLcXsH2twI18ERVubasNCG4AO8MUSTN1RAMI7B5uvlHcbkErQIhRi9u4cEL4ZfcaGXHnKgE8KmN5PYeD3EkM9L/FGfe37bgOznPzZc+NzuCMOSmEd10ts1C8sLawMS8/WoklC7qgd6Ghvg1yugEQmR1eHAvUCESZvywexPBvRv5YBHVIIRGKIJGLwW1owa9crED7pvcdGDW7g/RT63k/B9HoCwxUvMMTjAm/EDK/+DHix5+zP4tofUBtQw1ur4cmRmIzNXw5Wo14kp+DJHVYiU6CNfApQAuhEk0hKjcCEVxaify0F2qUQCDUGBJi1MxuE94s+Y6OB11/+BEzPx9Bf8RyD3BPfz8DsvRlc+3gxrGN7xsZmcyWVd4PwUiS+FFDwCkUrpDIFOjraoJCJkVVUgdySapTX1GPadi4Iz0xEXS5FV7sEfKEIQrEIzQIB/r4jC8Ry0oBWbDTwPilv4fW9HoNBGvB+DlvXczy7/gx86ejF/vuudO7w/UJYxehuUuVghpdi3I5yVDRJqcyT8O3tbWho4sP3SCrsApNhH/IIs7c+wrDwLBArshF5qRidbWI0twipF7iJz8fMbZkgvNL+EBsKnJTXYzA9H1FieCSDuTwV1s5neXbT3foz4MqeuSONO2xvCyy36GxS0RWgrSuB44/lkMrlULaTq0/GqA2HbxaB8E4HPagAeqvzqB5vsPoVCL8MRFwqhrJVjCZBi8pAMx8z4zJBeKbCqI/Y6KvhmcuSwXB/CKbXM1gtPs2znfIeBmbEPuMO2yOA1RadA3hUOWicYnx3tBQKhQztbWT25UBXKzZdLgfhlwOzdZrZJhfGQdkgVrxExMUiKFtFlAGBUIjG5mbMjHsJYpkavJfYaOCZHg9BpwykwPyfp3i2U5zfbWDyLFf2lzEp3I928alWqX0At4ooBY1ThOm7C9DYIoayoxUiiQxQKnAjuwGMwFdgrs4BK+QVWMHZMA7KojrN+sTX6FCI0MgXUB2osakZM2NfgnB/2qPbaMeGBGe4P6BEX3of9GVPwVr0XzwLB6f+DUzf/Ihrt7MJFlFqA+rZxmpTMQxCi2EdnovUwjpqQCMNyGRStCpkCE4sB7E8EzS/TBgEZoHunwHCLQ3br5RQT6C+mY9mQQsamprwVcwLEG5PdbqNdmxU8Ay3+9Bbeh8Mjycw/e4Ez8Kh3yfgxJ4W+ZBrt6MRFlEVqquPHvc2xSBW5WFDIhfokkMqk6FFJEGrXAqxRIwtVyrBDssBzS8DA73TMSMuB9yKRkjELahr5EMkFqK4qhajOE9AeKgN9BIbDTx96T1KDPfHMPn2OM+0/yfgxP580z3ukG0NMKcGsxJYbix+e29jsb4Q+pxC2HDSkZJXSb3AAhHZIsWQSsVQtkqQW9mMxBQeLqTwUP6mWQXfxMebRj4628U4/zAfTPcHoHmS8H3F5h70XO+B7noXeq53QXd7BKN5R3mmYxe828C4L53Yk9ff4Q6Jq4MFOVVq4LXvbcIKqBln+uYUVPJ4lAm+SIxGgZB6SVvlIigVIrQrRBCr4Wsb+NQYwW+uw9dRD0C4POonNip4+pI70CPllgxDxyP9Gxg7fe7HDqG38gfHvqEOJG/hyVsz9dWH5vqD8M3EV9HJyC4oBSCnDitkp2ngt6CR30JlnoSvbxZAoZBCJmpEyJFkEM73wPDSeml7i402vMsd6C1Nhv7cw7UGo+ZP02XuUWMcZtpPCLmeOyiGB7ONJT2u+7TvbVicHJiG5IFYkYnhgfdx4Jc0VFVXoaNVhI42GRRyCeQKCdoUEiikLcjmvobbjtsgFt+GnmcK9L36iQ0FfpsSzfk2aEsegjnnYJUhe9a7r1UIFst8nG/CI7stlTDbUNLrdZ/m3oalPoQP9MvCgGWPMTbkFtb88BAnrr5A0oMsSj8lpcJn713Y+VwHsfg+6F4kfPfK94iNGp4yoIbXc74FGmna5R6YM7bmMlm29rrIujXwU+ft8SM3vQJrYznMwlSR0b3u6z6Aq+Z5g1UZIHxegnB7ggFL70LP/TZobr+DcL4NYkkyCI8UMJeTsenO/Ltjo4H/HTSXe6A7XQVjcsAFgiD0dYH/UEMdvp41KuAy3yqiAqahBW/h31739XYA14zF5BnW7wUYvulg+DwH04c8UWmtei+x0cCT4DRNbEhwSrcoA4xZB1rp9t8s0WXtq4xGzNt4eMS6Z2CtL4MpeWumc933Picpssdr+nyf3UYTG63Mq1b+JgU/0OU+6N9egN54v4sEQbzf9TpZDAZj1IhF224MW5sGVlgRjDn5MA1WReddB3Dtk1Rfs80fYqP90lLwt0BzvgOa833oLfwF9CmcNMLQarIuY3810MjIZvxHjpHnh/okdVhzssHi5MMkJB8mwVwYB+XCiLzTJK8FV2XDMCALhiszYeCfAQO/dOj7plOHEH2fNDC908Bc/oyaKBmeKWAsewo9jyegezymNiiyx5Ntkub6EAOXPKAio/f9DdC/OQa6w8rfCZMhXxLEh/0Hk0YQxHCrCQtDBs+PS7ZxOSWw9kxqs/K8prRcdlVp4ZGkNHf/VWnmdlnJcr2kZLleVJo6X1CaLj6vNFmcqDR2OkfJyOlnpeHCM0qD70glKPUXnFYyF/xLyZx/SsmYd1LJcFSJ/o+TSvqcn9rpM3eJ6J+HPtcbMS+SIIjRHwqvqQHkO0FuEcY2oxeZjVvAsXBYEm02wWWz2fjvo021Nc4p2vhTlQw/XRhtOEajb6P1R3WLQWm+SiP/oaX50QOHzw6lWYxxJgjiM4IgTMgk6AJ9aJFGyCfCJAjC8P9Q5N8nP+c/Bv5n/VnvqP8F7nUXut7K55IAAAAASUVORK5CYII='
    'winrar' = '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'
    'quicklook' = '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'
    'lenovo legion toolkit' = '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'
}


# App icon: the built-in icon above if there is one, else the website's icon. Website icons are kept in
# %LOCALAPPDATA%\boltkit\icons and shown right after the window appears (Start-IconLoad); the first time
# they are downloaded together in the background. If one can't be had (offline), the app's first letter shows.
$IconDir = Join-Path $env:LOCALAPPDATA 'boltkit\icons'
$IconJobs = New-Object System.Collections.ArrayList
function New-Icon($Entry, [double]$Size = 26) {
    if ($IconData[$Entry.N]) {
        try {
            $bi = New-Object System.Windows.Media.Imaging.BitmapImage
            $bi.BeginInit(); $bi.CacheOption = 'OnLoad'
            $bi.StreamSource = New-Object IO.MemoryStream (, [Convert]::FromBase64String($IconData[$Entry.N]))
            $bi.EndInit()
            $img = New-Object System.Windows.Controls.Image
            $img.Source = $bi; $img.Width = $Size; $img.Height = $Size
            $img.Margin = "0,0,$([int]($Size / 2)),0"; $img.VerticalAlignment = 'Center'
            [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
            return $img
        } catch {}
    }
    $g = New-Object System.Windows.Controls.Grid
    $g.Width = $Size; $g.Height = $Size; $g.Margin = "0,0,$([int]($Size / 2)),0"; $g.VerticalAlignment = 'Center'
    $tile = New-Object System.Windows.Controls.Border
    $tile.Background = $Brush.ConvertFromString('#2E2E2E'); $tile.CornerRadius = [Math]::Round($Size / 4)
    $letter = New-Text ($Entry.N.Substring(0, 1).ToUpper()) ($Size * 0.5) '#E1E1E1' 'Bold'
    $letter.HorizontalAlignment = 'Center'; $letter.VerticalAlignment = 'Center'
    $tile.Child = $letter
    [void]$g.Children.Add($tile)
    if ($Entry.W) {
        $img = New-Object System.Windows.Controls.Image
        $img.Width = $Size; $img.Height = $Size
        [System.Windows.Media.RenderOptions]::SetBitmapScalingMode($img, 'HighQuality')
        $tile.Visibility = 'Hidden'
        [void]$g.Children.Add($img)
        [void]$IconJobs.Add(@{ Img = $img; Tile = $tile; Px = [int]($Size * 2); Url = "https://www.google.com/s2/favicons?sz=64&domain_url=https://$($Entry.W)"
                               File = Join-Path $IconDir "$($Entry.W -replace '[^a-zA-Z0-9.-]', '_').png" })
    }
    $g
}
function Set-IconFromFile($j) {
    try {
        $bytes = [IO.File]::ReadAllBytes($j.File); if ($bytes.Length -lt 100) { return $false }
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit(); $bi.CacheOption = 'OnLoad'; $bi.DecodePixelWidth = $j.Px; $bi.StreamSource = New-Object IO.MemoryStream (, $bytes); $bi.EndInit(); $bi.Freeze()
        $j.Img.Source = $bi; $true
    } catch { $false }
}
function Start-IconLoad {
    # icons already in the folder: a few at a time, so the window answers clicks right away
    $script:IconQueue = New-Object System.Collections.Queue
    $need = New-Object System.Collections.ArrayList
    foreach ($j in $IconJobs) { if ([IO.File]::Exists($j.File)) { $IconQueue.Enqueue($j) } else { [void]$need.Add($j) } }
    $qt = New-Object System.Windows.Threading.DispatcherTimer; $qt.Interval = [TimeSpan]::FromMilliseconds(10)
    $qt.Add_Tick({
        for ($n = 0; $n -lt 30 -and $script:IconQueue.Count; $n++) { $j = $script:IconQueue.Dequeue(); if (-not (Set-IconFromFile $j)) { $j.Tile.Visibility = 'Visible' } }
        if (-not $script:IconQueue.Count) { $this.Stop() }
    })
    $qt.Start()
    if (-not $need.Count) { return }
    # the rest: downloaded all at once on another thread, then shown
    $list = @($need | ForEach-Object { @{ Url = $_.Url; File = $_.File } } | Group-Object { $_.File } | ForEach-Object { $_.Group[0] })
    $script:IconNeed = $need
    $script:IconDl = [PowerShell]::Create()
    [void]$IconDl.AddScript({
        param($List, $Dir)
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        [Net.ServicePointManager]::DefaultConnectionLimit = 16
        [void](New-Item -ItemType Directory -Force -Path $Dir)
        $tasks = @(foreach ($j in $List) { (New-Object Net.WebClient).DownloadDataTaskAsync($j.Url) })
        try { [void][Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]$tasks, 20000) } catch {}
        for ($i = 0; $i -lt $List.Count; $i++) {
            $tk = $tasks[$i]
            if ($tk.Status -eq 'RanToCompletion' -and $tk.Result.Length -gt 100) { try { [IO.File]::WriteAllBytes($List[$i].File, $tk.Result) } catch {} }
        }
    }).AddArgument($list).AddArgument($IconDir)
    $script:IconDlJob = $IconDl.BeginInvoke()
    $dt = New-Object System.Windows.Threading.DispatcherTimer; $dt.Interval = [TimeSpan]::FromMilliseconds(300)
    $dt.Add_Tick({
        if (-not $script:IconDlJob.IsCompleted) { return }
        $this.Stop()
        try { [void]$script:IconDl.EndInvoke($script:IconDlJob) } catch {}
        $script:IconDl.Dispose()
        foreach ($j in $script:IconNeed) { if (-not ([IO.File]::Exists($j.File) -and (Set-IconFromFile $j))) { $j.Tile.Visibility = 'Visible' } }
    })
    $dt.Start()
}

# =====================================================================
#  THIS PC: desktop or laptop, cpu and gpu maker, brand, ssd, usb devices
# =====================================================================
# The background read started at the top: wait for it here (it is usually done by now).
$scan = $null
try { $scan = @($PcScan.EndInvoke($PcScanJob))[0]; if ($scan -isnot [hashtable]) { $scan = $scan.psobject.BaseObject } } catch {}
$PcScan.Dispose()
if (-not $scan -or -not $scan.Pc) { $scan = @{ Pc = @{ Laptop = $false; Hw = @(); Usb = @{}; Text = 'desktop' }; Pkgs = $null } }
$PcInfo = $scan.Pc
$OnlyFit = $true
$PcTags = @($PcInfo.Hw) + $(if ($PcInfo.Laptop) { 'laptop' } else { 'desktop' }) + $(if ($IsWin11) { 'win11' } else { 'win10' })
function Test-Fit($Need) {
    if (-not $OnlyFit -or -not $Need) { return $true }
    foreach ($n in @($Need)) { if ($PcTags -notcontains $n) { return $false } }
    $true
}
# Apps that only make sense with some hardware.
$AppNeeds = @{
    'nvidia app' = 'nvidia'; 'nvidia control panel' = 'nvidia'; 'nvidia profile inspector' = 'nvidia'; 'nvcleanstall' = 'nvidia'; 'dlss updater' = 'nvidia'
    'amd adrenalin' = 'amdgpu'; 'amd ryzen master' = @('amdcpu', 'desktop'); 'intel driver assistant' = 'intel'; 'intel xtu' = 'intelcpu'
    'armoury crate' = 'asus'; 'myasus' = @('asus', 'laptop'); 'g-helper' = @('asus', 'laptop'); 'msi center' = 'msi'; 'gigabyte rgb fusion' = @('gigabyte', 'desktop')
    'omen gaming hub' = 'hp'; 'lenovo vantage' = 'lenovo'; 'lenovo legion toolkit' = @('lenovo', 'laptop'); 'dell command update' = 'dell'
    'samsung magician' = 'samsungssd'; 'crucial storage executive' = 'crucialssd'; 'nzxt cam' = 'desktop'; 'fan control' = 'desktop'; 'asus gpu tweak iii' = 'desktop'
}
# Peripheral apps: never hidden, marked "connected" when their maker's device is plugged in (usb maker id).
$UsbMakers = @{
    '046D' = @('logitech g hub', 'logi options+'); '1532' = @('razer synapse'); '1B1C' = @('corsair icue'); '1038' = @('steelseries gg')
    '0951' = @('hyperx ngenuity'); '1E7D' = @('roccat swarm'); '31E3' = @('wootility'); '2DC8' = @('8bitdo software'); '056A' = @('wacom tablet')
    '1235' = @('focusrite control 2'); '19F7' = @('rode central'); '1E71' = @('nzxt cam')
    '0FD9' = @('elgato stream deck', 'elgato wave link', 'elgato camera hub', 'elgato control center')
}
$Connected = @{}
foreach ($v in $UsbMakers.Keys) { if ($PcInfo.Usb[$v]) { foreach ($n in $UsbMakers[$v]) { $Connected[$n] = $true } } }
# =====================================================================
#  PAGE: INSTALL
# =====================================================================
# Apps are tiles in a grid: click one to select it. Click a category name to fold it.
$AppLeaves = New-Object System.Collections.ArrayList
$AppSections = New-Object System.Collections.ArrayList
$AppView = 'all'          # all / selected / installed
$Installed = $null        # filled by "show installed apps"
# Category list (the "category" dropdown). The open one is blue.
function Set-AppCat([string]$Cat) {
    $script:AppCat = $Cat
    $UI.CatBtnText.Text = if ($Cat) { $Cat } else { 'all' }
    foreach ($b in $UI.CatList.Children) { $b.Content.Foreground = $Brush.ConvertFromString($(if ($b.Tag -eq $Cat) { $Accent } else { '#E1E1E1' })) }
    Update-AppFilter
}
function Add-Chip([string]$Label, [string]$Cat) {
    $c = New-Object System.Windows.Controls.Button
    $c.Style = $Window.FindResource('MenuItem'); $c.Content = (New-Text $Label 14); $c.Tag = $Cat
    $c.Add_Click({ Set-AppCat $this.Tag })
    [void]$UI.CatList.Children.Add($c)
    $c
}
# Quick picks: one click selects a set of apps (adds to what is already selected).
$QuickPicks = [ordered]@{
    'basics'    = @('firefox', '7-zip', 'vlc', 'everything', 'sumatra pdf', 'powertoys')
    'gaming'    = @('steam', 'discord', 'epic games', 'msi afterburner', 'hwinfo', 'twinkle tray')
    'developer' = @('vs code', 'git', 'windows terminal', 'powershell 7', 'node.js lts', 'python 3.13')
    'creator'   = @('obs studio', 'blender', 'krita', 'gimp', 'audacity', 'handbrake')
    'privacy'   = @('librewolf', 'signal', 'bitwarden', 'proton vpn', 'o&o shutup10')
}
foreach ($q in $QuickPicks.Keys) {
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $Window.FindResource('MenuItem'); $b.Tag = $QuickPicks[$q]
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text $q 14 '#FFFFFF' 'Bold'))
    $d = New-Text ($QuickPicks[$q] -join ', ') 12.5 '#8A8A8A'; $d.TextWrapping = 'Wrap'; $d.Margin = '0,3,0,0'; [void]$sp.Children.Add($d)
    $b.Content = $sp; $b.HorizontalContentAlignment = 'Stretch'
    $b.Add_Click({
        $names = $this.Tag; $n = 0
        foreach ($s in $AppLeaves) { if ($names -contains $s.Tag.Job.N -and -not $s.IsChecked) { $s.IsChecked = $true; $n++ } }
        Update-AppCount
        Write-Log "quick pick: selected $(($names) -join ', '). hold the blue button to install."
    })
    [void]$UI.PickList.Children.Add($b)
}

$AppCat = ''
$AllChip = Add-Chip 'all' ''
foreach ($g in $AppGroups.Keys) {
    [void](Add-Chip $g $g)
    $title = New-Text "- $g" 15 $Accent 'Bold'; $title.Margin = '2,18,0,10'; $title.Cursor = 'Hand'
    [void]$UI.AppsPanel.Children.Add($title)
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid
    $grid.Columns = 4; $grid.Margin = '0,0,-8,0'
    $sec = @{ Cat = $g; Title = $title; Grid = $grid; Collapsed = $false }
    $title.Tag = $sec
    $title.Add_MouseLeftButtonUp({ $this.Tag.Collapsed = -not $this.Tag.Collapsed; Update-AppFilter })
    [void]$AppSections.Add($sec)
    foreach ($a in $AppGroups[$g]) {
        $a.L = $a.N
        $a.C = $ChocoIds[$a.N]
        $tile = New-Object System.Windows.Controls.CheckBox
        $tile.Style = $Style.Tile
        $content = New-Object System.Windows.Controls.DockPanel
        $ic = New-Icon $a; [System.Windows.Controls.DockPanel]::SetDock($ic, 'Left'); [void]$content.Children.Add($ic)
        # "installed" badge (after "show installed apps")
        $dot = New-Object System.Windows.Controls.Border
        $dot.CornerRadius = 5; $dot.Padding = '7,2'; $dot.Margin = '8,0,0,0'; $dot.VerticalAlignment = 'Center'
        $dot.Background = $Brush.ConvertFromString('#1A2B4D'); $dot.BorderBrush = $Brush.ConvertFromString('#2F4F8F'); $dot.BorderThickness = 1
        $dot.Child = (New-Text 'installed' 11.5 '#A9C1FF' 'Bold')
        $dot.Visibility = 'Collapsed'; $dot.ToolTip = 'this app is on this pc.'
        [System.Windows.Controls.DockPanel]::SetDock($dot, 'Right'); [void]$content.Children.Add($dot)
        $name = New-Text $a.N 14 '#E1E1E1' 'Bold'
        $name.TextWrapping = 'NoWrap'; $name.TextTrimming = 'CharacterEllipsis'
        $verLine = New-Text '' 11.5 '#8A8A8A'; $verLine.TextTrimming = 'CharacterEllipsis'; $verLine.Margin = '0,1,0,0'; $verLine.Visibility = 'Collapsed'
        $nameBox = New-Object System.Windows.Controls.StackPanel; $nameBox.VerticalAlignment = 'Center'
        [void]$nameBox.Children.Add($name); [void]$nameBox.Children.Add($verLine)
        [void]$content.Children.Add($nameBox)
        $tile.Content = $content
        if ($a.U) {
            $dot.Child = (New-Text 'website' 11.5 '#C9C9C9' 'Bold')
            $dot.Background = $Brush.ConvertFromString('#262626'); $dot.BorderBrush = $Brush.ConvertFromString('#3A3A3A')
            $dot.Visibility = 'Visible'; $dot.ToolTip = 'no package for this one: install opens the official download page.'
        }
        if ($Connected[$a.N]) {
            $con = New-Object System.Windows.Controls.Border
            $con.CornerRadius = 5; $con.Padding = '7,2'; $con.Margin = '8,0,0,0'; $con.VerticalAlignment = 'Center'
            $con.Background = $Brush.ConvertFromString('#2A2210'); $con.BorderBrush = $Brush.ConvertFromString('#6B5418'); $con.BorderThickness = 1
            $con.Child = (New-Text 'connected' 11.5 '#F5C04A' 'Bold'); $con.ToolTip = 'a device from this maker is plugged in.'
            [System.Windows.Controls.DockPanel]::SetDock($con, 'Right')
            $content.Children.Insert(1, $con)
        }
        $tile.Tag = @{ Job = $a; Dot = $dot; Ver = $verLine; Tip0 = $a.D }
        if ($a.D) { $tile.ToolTip = $a.D }
        [void]$grid.Children.Add($tile); [void]$AppLeaves.Add($tile)
    }
    [void]$UI.AppsPanel.Children.Add($grid)
}

# Shows only the tiles that match the category, the search box and the view
# (all / only selected / only installed). Folded categories keep just their name.
function Update-AppFilter {
    $q = $UI.Search.Text.Trim()
    $UI.SearchHint.Visibility = if ($q) { 'Collapsed' } else { 'Visible' }
    foreach ($s in $AppSections) {
        $any = 0
        foreach ($t in $s.Grid.Children) {
            $j = $t.Tag.Job
            $show = (-not $AppCat -or $AppCat -eq $s.Cat) -and (-not $q -or $j.N -like "*$q*") -and (Test-Fit $AppNeeds[$j.N])
            if ($AppView -eq 'selected') { $show = $show -and $t.IsChecked }
            if ($AppView -eq 'installed') { $show = $show -and $j.Installed }
            $t.Visibility = if ($show) { 'Visible' } else { 'Collapsed' }
            if ($show) { $any++ }
        }
        $s.Title.Text = "$(if ($s.Collapsed) { '+' } else { '-' }) $($s.Cat)$(if ($s.Collapsed) { "  ($any)" })"
        $s.Title.Visibility = if ($any) { 'Visible' } else { 'Collapsed' }
        $s.Grid.Visibility = if ($any -and -not $s.Collapsed) { 'Visible' } else { 'Collapsed' }
    }
}
Set-AppCat ''
# ---------- search: finds things on every page ----------
# Results open under the box; a click goes to the page, scrolls to the item and blinks it.
$SearchList = $UI.SearchList
$PageWord = @{ NavInstall = 'install'; NavTweaks = 'tweaks'; NavCustom = 'customize'; NavDebloat = 'debloat'; NavPerf = 'performance'; NavFixes = 'fixes' }
function Get-SearchItems {
    $all = New-Object System.Collections.ArrayList
    foreach ($c in $AppLeaves)   { if (Test-Fit $AppNeeds[$c.Tag.Job.N]) { [void]$all.Add(@{ N = $c.Tag.Job.N; D = $c.Tag.Job.D; Nav = 'NavInstall'; El = $c }) } }
    foreach ($c in $TweakChecks) { if ($c.Visibility -eq 'Visible') { [void]$all.Add(@{ N = $c.Tag.Job.N; D = $c.Tag.Job.D; Nav = 'NavTweaks'; El = $c }) } }
    foreach ($c in $PrefChecks)  { [void]$all.Add(@{ N = $c.Tag.N; D = $c.Tag.D; Nav = 'NavCustom'; El = $c }) }
    foreach ($c in $DbChecks)    { [void]$all.Add(@{ N = $c.Tag.Job.N; D = ''; Nav = 'NavDebloat'; El = $c }) }
    foreach ($p in $PerfItems)   { if (-not $p.Hidden) { [void]$all.Add(@{ N = $p.Item.N; D = $p.Item.D; Nav = 'NavPerf'; El = $p.Els[0]; Start = [bool]$p.Item.S }) } }
    foreach ($w in $FixWraps)    { if ($w.Visibility -eq 'Visible' -and $w.Parent.Parent -eq $UI.FixesPanel) { [void]$all.Add(@{ N = $w.Tag.N; D = $w.Tag.D; Nav = 'NavFixes'; El = $w }) } }
    , $all
}
function Open-SearchItem($It) {
    $UI.MenuSearch.Visibility = 'Collapsed'
    $UI[$It.Nav].IsChecked = $true
    if ($It.Nav -eq 'NavPerf') { if ($It.Start) { $UI.PerfTabStart.IsChecked = $true } else { $UI.PerfTabSys.IsChecked = $true } }
    if ($It.Nav -ne 'NavInstall') { $UI.Search.Text = '' }   # apps stay filtered by the search; other pages show everything
    $el = $It.El
    $Window.Dispatcher.BeginInvoke([Action]{
        $el.BringIntoView()
        $an = New-Object System.Windows.Media.Animation.DoubleAnimation 1, 0.25, ([TimeSpan]::FromMilliseconds(220))
        $an.AutoReverse = $true; $an.RepeatBehavior = New-Object System.Windows.Media.Animation.RepeatBehavior 3
        $el.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $an)
    }.GetNewClosure(), [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null
}
function Update-SearchPop {
    $q = $UI.Search.Text.Trim()
    $SearchList.Children.Clear()
    if ($q.Length -lt 2) { $UI.MenuSearch.Visibility = 'Collapsed'; return }
    $items = Get-SearchItems
    foreach ($it in $items) { $it.S = "$($it.N)`n$([TkLook]::Tr($it.N))"; $it.SD = if ($it.D) { "$($it.D)`n$([TkLook]::Tr($it.D))" } }
    $hits = @($items | Where-Object { $_.S -like "*$q*" } | Sort-Object { if ($_.N -like "$q*" -or [TkLook]::Tr($_.N) -like "$q*") { 0 } else { 1 } }, { $_.N })
    $more = @($items | Where-Object { $_.S -notlike "*$q*" -and $_.SD -and $_.SD -like "*$q*" })
    $show = @($hits + $more | Select-Object -First 14)
    if (-not $show.Count) {
        $e = New-Text "nothing found for `"$q`"" 13 '#7A7A7A'; $e.Margin = '12,8'
        [void]$SearchList.Children.Add($e)
    }
    foreach ($it in $show) {
        $row = New-Object System.Windows.Controls.Button
        $row.Style = $Window.FindResource('MenuItem'); $row.HorizontalContentAlignment = 'Stretch'
        $dp = New-Object System.Windows.Controls.DockPanel; $dp.Width = 416
        $pg = New-Text $PageWord[$it.Nav] 12 '#8FB0FF' 'Bold'; [System.Windows.Controls.DockPanel]::SetDock($pg, 'Right'); $pg.Margin = '12,0,0,0'; $pg.VerticalAlignment = 'Center'
        $st = New-Object System.Windows.Controls.StackPanel
        $nm = New-Text $it.N 13 '#FFFFFF' 'Bold'; $nm.TextTrimming = 'CharacterEllipsis'
        [void]$st.Children.Add($nm)
        if ($it.D) { $ds = New-Text $it.D 11.5 '#8A8A8A'; $ds.TextTrimming = 'CharacterEllipsis'; $ds.Margin = '0,2,0,0'; [void]$st.Children.Add($ds) }
        [void]$dp.Children.Add($pg); [void]$dp.Children.Add($st)
        $row.Content = $dp; $row.Tag = $it
        $row.Add_Click({ Open-SearchItem $this.Tag })
        [void]$SearchList.Children.Add($row)
    }
    # opens under the search box, lined up with its right end
    $pt = $UI.SearchWrap.TranslatePoint((New-Object System.Windows.Point 0, ($UI.SearchWrap.ActualHeight + 6)), $UI.Menus)
    $UI.MenuSearch.Margin = "$([int][Math]::Max(8, $pt.X + $UI.SearchWrap.ActualWidth - $UI.MenuSearch.Width)),$([int]$pt.Y),0,0"
    $UI.MenuSearch.Visibility = 'Visible'
}
$UI.Search.Add_TextChanged({ Update-AppFilter; Update-SearchPop })
$UI.Search.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq 'Return') {
        $first = $SearchList.Children | Where-Object { $_.Tag } | Select-Object -First 1
        if ($first) { $e.Handled = $true; Open-SearchItem $first.Tag }
    } elseif ($e.Key -eq 'Escape') { $e.Handled = $true; $UI.Search.Text = ''; $UI.MenuSearch.Visibility = 'Collapsed' }
})
$UI.Search.Add_GotKeyboardFocus({ if ($UI.Search.Text.Trim().Length -ge 2) { Update-SearchPop } })

# "install 2 Â· update 3" above the button (once the toolkit knows what is installed)
function Update-AppsCaption {
    if (-not $UI.AppsCaption) { return }
    $sel = @($AppLeaves | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag.Job })
    $cap = $UI.AppsCaption
    $script:AppsBreak = $null
    if (-not $sel.Count) { return }
    $dot = " $([char]0x00B7) "
    if ($Split.apps.Mode -eq 'uninstall') { $cap.Text = "uninstall $($sel.Count)" }
    elseif ($Split.apps.Mode -eq 'portable') { $cap.Text = "portable $($sel.Count)" }
    elseif ($null -eq $Installed) { $cap.Text = "$($sel.Count) selected" }
    else {
        $pt = @($sel | Where-Object { $_.Portable -and $Portable[$_.N] }).Count
        $rest = @($sel | Where-Object { -not ($_.Portable -and $Portable[$_.N]) })
        $up = @($rest | Where-Object { $_.Installed -and -not $_.U }).Count; $new = $rest.Count - $up
        $cap.Text = (@($(if ($new) { "install $new" }), $(if ($up) { "update $up" }), $(if ($pt) { "portable $pt" })) | Where-Object { $_ }) -join $dot
    }
    $script:AppsBreak = $cap.Text
}
function Update-AppCount {
    $n = @($AppLeaves | Where-Object { $_.IsChecked }).Count
    Update-AppsCaption
    $UI.AppsShowSel.Content = if ($AppView -eq 'selected') { "show all  ($n selected)" } elseif ($script:AppsBreak) { "$n selected:  $script:AppsBreak" } else { "selected apps: $n" }
}
$UI.AppsPanel.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{ Update-AppCount })
Update-AppCount

$Portable = @{
    'telegram'                  = @{ U = 'https://telegram.org/dl/desktop/win64_portable'; Exe = 'Telegram.exe' }
    'vs code'                   = @{ U = 'https://update.code.visualstudio.com/latest/win32-x64-archive/stable'; Exe = 'Code.exe'; Dir = 'data' }
    'process explorer'          = @{ U = 'https://download.sysinternals.com/files/ProcessExplorer.zip'; Exe = 'procexp64.exe' }
    'autoruns'                  = @{ U = 'https://download.sysinternals.com/files/Autoruns.zip'; Exe = 'Autoruns64.exe' }
    'keepassxc'                 = @{ Gh = 'keepassxreboot/keepassxc'; A = '-x64\.zip$'; Exe = 'KeePassXC.exe' }
    'sharex'                    = @{ Gh = 'ShareX/ShareX'; A = 'portable-x64\.zip$'; Exe = 'ShareX.exe' }
    'notepad++'                 = @{ Gh = 'notepad-plus-plus/notepad-plus-plus'; A = 'portable\.x64\.zip$'; Exe = 'notepad++.exe' }
    'obs studio'                = @{ Gh = 'obsproject/obs-studio'; A = 'Windows-x64\.zip$'; Exe = 'obs64.exe'; Mark = 'portable_mode.txt' }
    'yt-dlp'                    = @{ Gh = 'yt-dlp/yt-dlp'; A = '^yt-dlp\.exe$'; Exe = 'yt-dlp.exe'; Cli = $true }
    'flow launcher'             = @{ Gh = 'Flow-Launcher/Flow.Launcher'; A = 'Portable\.zip$'; Exe = 'Flow.Launcher.exe' }
    'localsend'                 = @{ Gh = 'localsend/localsend'; A = 'windows-x86-64\.zip$' }
    'ditto'                     = @{ Gh = 'sabrogden/Ditto'; A = '^DittoPortable_.*\.zip$'; Exe = 'Ditto.exe' }
    'fan control'               = @{ Gh = 'Rem0o/FanControl.Releases'; A = 'net_4_8\.zip$'; Exe = 'FanControl.exe' }
    'libre hardware monitor'    = @{ Gh = 'LibreHardwareMonitor/LibreHardwareMonitor'; A = '^LibreHardwareMonitor\.zip$'; Exe = 'LibreHardwareMonitor.exe' }
    'rufus'                     = @{ Gh = 'pbatard/rufus'; A = '^rufus-[\d.]+p\.exe$' }
    'ventoy'                    = @{ Gh = 'ventoy/Ventoy'; A = 'windows\.zip$'; Exe = 'Ventoy2Disk.exe' }
    'g-helper'                  = @{ Gh = 'seerge/g-helper'; A = '^GHelper\.zip$'; Exe = 'GHelper.exe' }
    'nvidia profile inspector'  = @{ Gh = 'Orbmu2k/nvidiaProfileInspector'; A = 'nvidiaProfileInspector\.zip$'; Exe = 'nvidiaProfileInspector.exe' }
    'neovim'                    = @{ Gh = 'neovim/neovim'; A = '^nvim-win64\.zip$'; Exe = 'nvim.exe'; Cli = $true }
    'dbeaver'                   = @{ Gh = 'dbeaver/dbeaver'; A = 'windows-x86_64\.zip$'; Exe = 'dbeaver.exe' }
    'handbrake'                 = @{ Gh = 'HandBrake/HandBrake'; A = 'x86_64-Win_GUI\.zip$'; Exe = 'HandBrake.exe' }
    'mpc-hc'                    = @{ Gh = 'clsid2/mpc-hc'; A = '\.x64\.zip$'; Exe = 'mpc-hc64.exe' }
    'prism launcher'            = @{ Gh = 'PrismLauncher/PrismLauncher'; A = 'Windows-(MSVC|MinGW-w64)-Portable-[\d.]+\.zip$'; Exe = 'prismlauncher.exe' }
    'moonlight'                 = @{ Gh = 'moonlight-stream/moonlight-qt'; A = '^MoonlightPortable-x64-.*\.zip$'; Exe = 'Moonlight.exe' }
    'heroic'                    = @{ Gh = 'Heroic-Games-Launcher/HeroicGamesLauncher'; A = 'Portable-x64\.exe$' }
    'vesktop'                   = @{ Gh = 'Vencord/Vesktop'; A = '^Vesktop-[\d.]+-win\.zip$'; Exe = 'Vesktop.exe' }
}
$PortableRoot = Join-Path $env:USERPROFILE 'Portable'
$PortableCode = @'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
$root = $Data.Root; $menu = Join-Path ([Environment]::GetFolderPath('Programs')) 'Portable'
New-Item -ItemType Directory -Force $root, $menu | Out-Null
$i = 0
foreach ($a in $Data.Apps) {
    $i++; Progress $i $Data.Apps.Count
    Log "($i/$($Data.Apps.Count)) $($a.N)..."
    $p = $a.P
    try {
        $url = $p.U; $file = $null
        if ($p.Gh) {
            $rel = Invoke-RestMethod "https://api.github.com/repos/$($p.Gh)/releases/latest" -Headers @{ 'User-Agent' = 'boltkit' }
            $as = @($rel.assets | Where-Object { $_.name -match $p.A }) | Select-Object -First 1
            if (-not $as) { Log '    FAILED: the newest release has no portable file'; continue }
            $url = $as.browser_download_url; $file = $as.name
            Log "    $($rel.tag_name)"
        }
        $dir = Join-Path $root $a.N
        $tmp = Join-Path $env:TEMP "boltkit-portable-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Force $tmp, $dir | Out-Null
        $dl = Join-Path $tmp $(if ($file) { $file } else { 'download' })
        Invoke-WebRequest $url -OutFile $dl -UseBasicParsing -Headers @{ 'User-Agent' = 'boltkit' }
        $zip = $false
        try { $fs = [IO.File]::OpenRead($dl); $b1 = $fs.ReadByte(); $b2 = $fs.ReadByte(); $fs.Close(); $zip = $b1 -eq 0x50 -and $b2 -eq 0x4B } catch {}
        if ($zip) {
            $x = Join-Path $tmp 'x'
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::ExtractToDirectory($dl, $x)
            # a zip with one folder inside: use what is in that folder
            $top = @(Get-ChildItem $x)
            $src = if ($top.Count -eq 1 -and $top[0].PSIsContainer) { $top[0].FullName } else { $x }
            # copied over the old version: settings and data the app keeps in its folder stay
            Copy-Item (Join-Path $src '*') $dir -Recurse -Force
        } else {
            $name = if ($p.Exe) { $p.Exe } elseif ($file) { $file } else { "$($a.N).exe" }
            Copy-Item $dl (Join-Path $dir $name) -Force
        }
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
        if ($p.Dir) { New-Item -ItemType Directory -Force (Join-Path $dir $p.Dir) | Out-Null }
        if ($p.Mark) { New-Item -ItemType File -Force (Join-Path $dir $p.Mark) | Out-Null }
        $exe = if ($p.Exe) { Get-ChildItem $dir -Recurse -Filter $p.Exe -ErrorAction SilentlyContinue | Select-Object -First 1 }
        if (-not $exe) { $exe = Get-ChildItem $dir -Filter *.exe | Where-Object { $_.Name -notmatch 'unins|update|crash|helper' } | Sort-Object Length -Descending | Select-Object -First 1 }
        if ($exe -and -not $p.Cli) {
            $sh = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $menu "$($a.N).lnk"))
            $sh.TargetPath = $exe.FullName; $sh.WorkingDirectory = $exe.DirectoryName; $sh.Save()
            Log "    done: $dir (start menu > portable > $($a.N))"
        } else { Log "    done: $dir" }
    } catch { Log "    FAILED: $($_.Exception.Message)" }
}
Log "portable apps are in $root. to remove one, delete its folder."
'@
# Apps that come in more than one version or channel: a small arrow on the tile opens the list.
# Each choice: label in the list, winget id, name on the tile. The first one marked * is the default.
$AppVersions = @{
    'python 3.13'        = @(@('3.14', 'Python.Python.3.14', 'python 3.14'), @('3.13 *', 'Python.Python.3.13', 'python 3.13'), @('3.12', 'Python.Python.3.12', 'python 3.12'), @('3.11', 'Python.Python.3.11', 'python 3.11'), @('3.10', 'Python.Python.3.10', 'python 3.10'))
    'java 21'            = @(@('25', 'EclipseAdoptium.Temurin.25.JDK', 'java 25'), @('21 lts *', 'EclipseAdoptium.Temurin.21.JDK', 'java 21'), @('17 lts', 'EclipseAdoptium.Temurin.17.JDK', 'java 17'), @('11 lts', 'EclipseAdoptium.Temurin.11.JDK', 'java 11'), @('8 lts', 'EclipseAdoptium.Temurin.8.JDK', 'java 8'))
    'node.js lts'        = @(@('lts *', 'OpenJS.NodeJS.LTS', 'node.js lts'), @('current', 'OpenJS.NodeJS', 'node.js current'))
    '.net sdk 8'         = @(@('10', 'Microsoft.DotNet.SDK.10', '.net sdk 10'), @('9', 'Microsoft.DotNet.SDK.9', '.net sdk 9'), @('8 lts *', 'Microsoft.DotNet.SDK.8', '.net sdk 8'))
    'powershell 7'       = @(@('stable *', 'Microsoft.PowerShell', 'powershell 7'), @('preview', 'Microsoft.PowerShell.Preview', 'powershell preview'))
    'firefox'            = @(@('stable *', 'Mozilla.Firefox', 'firefox'), @('esr', 'Mozilla.Firefox.ESR', 'firefox esr'), @('developer edition', 'Mozilla.Firefox.DeveloperEdition', 'firefox developer'))
    'chrome'             = @(@('stable *', 'Google.Chrome', 'chrome'), @('beta', 'Google.Chrome.Beta', 'chrome beta'), @('dev', 'Google.Chrome.Dev', 'chrome dev'), @('canary', 'Google.Chrome.Canary', 'chrome canary'))
    'brave'              = @(@('stable *', 'Brave.Brave', 'brave'), @('beta', 'Brave.Brave.Beta', 'brave beta'), @('nightly', 'Brave.Brave.Nightly', 'brave nightly'))
    'edge'               = @(@('stable *', 'Microsoft.Edge', 'edge'), @('beta', 'Microsoft.Edge.Beta', 'edge beta'), @('dev', 'Microsoft.Edge.Dev', 'edge dev'))
    'vs code'            = @(@('stable *', 'Microsoft.VisualStudioCode', 'vs code'), @('insiders', 'Microsoft.VisualStudioCode.Insiders', 'vs code insiders'))
    'discord'            = @(@('stable *', 'Discord.Discord', 'discord'), @('ptb', 'Discord.Discord.PTB', 'discord ptb'), @('canary', 'Discord.Discord.Canary', 'discord canary'))
    'visual studio 2022' = @(@('2026 community', 'Microsoft.VisualStudio.Community', 'visual studio 2026'), @('2022 community *', 'Microsoft.VisualStudio.2022.Community', 'visual studio 2022'), @('2022 professional', 'Microsoft.VisualStudio.2022.Professional', 'vs 2022 professional'), @('2022 enterprise', 'Microsoft.VisualStudio.2022.Enterprise', 'vs 2022 enterprise'))
    'thunderbird'        = @(@('stable *', 'Mozilla.Thunderbird', 'thunderbird'), @('esr', 'Mozilla.Thunderbird.ESR', 'thunderbird esr'))
    'blender'            = @(@('newest *', 'BlenderFoundation.Blender', 'blender'), @('4.5 lts', 'BlenderFoundation.Blender.LTS.4.5', 'blender 4.5 lts'), @('4.2 lts', 'BlenderFoundation.Blender.LTS.4.2', 'blender 4.2 lts'))
}
# apps with a portable version get it as one more choice (4th item 'P' = portable)
foreach ($grp in $AppGroups.Values) {
    foreach ($app in $grp) {
        if (-not $Portable[$app.N]) { continue }
        if (-not $AppVersions[$app.N]) { $AppVersions[$app.N] = @(, @('installer *', $app.Id, $app.N)) }
        $def = @($AppVersions[$app.N] | Where-Object { $_[0].EndsWith(' *') })[0]
        $AppVersions[$app.N] = @($AppVersions[$app.N]) + , @('portable', $def[1], "$($def[2]) portable", 'P')
    }
}
function Get-TileName($T) {
    $first = ($T.Content.Children | Where-Object { $_ -is [System.Windows.Controls.StackPanel] } | Select-Object -First 1).Children[0]
    if ($first -is [System.Windows.Controls.StackPanel]) { $first.Children[0] } else { $first }   # name + arrow on one line
}
function Set-AppVersion($T, [int]$I, [switch]$NoSave) {
    $a = $T.Tag.Job; $o = $AppVersions[$a.N][$I]
    if (-not $a.Id0) { $a.Id0 = $a.Id; $a.C0 = $a.C }
    $a.VerI = $I; $a.Id = $o[1]; $a.Portable = $o[3] -eq 'P'
    $a.C = if ($o[1] -eq $a.Id0) { $a.C0 } else { $null }   # chocolatey only knows the default one
    (Get-TileName $T).Text = $o[2]
    if ($null -ne $Installed) { Set-InstalledMarks -Quiet }
    if (-not $NoSave) { Save-AppVersions }
    Update-AppCount
}
function Save-AppVersions {
    $m = @{}; foreach ($x in $AppLeaves) { if ($null -ne $x.Tag.Job.VerI) { $m[$x.Tag.Job.N] = $x.Tag.Job.VerI } }
    try {
        if (-not (Test-Path 'HKCU:\Software\win-toolkit')) { New-Item 'HKCU:\Software\win-toolkit' -Force | Out-Null }
        Set-ItemProperty 'HKCU:\Software\win-toolkit' AppVersions (ConvertTo-Json $m -Compress) -ErrorAction Stop
    } catch {}
}
function Show-VerMenu($T, $Opener) {
    if ($UI.MenuVer.Visibility -eq 'Visible' -and $script:VerTile -eq $T) { Close-Menus; return }
    Close-Menus
    $script:VerTile = $T; $UI['VerOpener'] = $Opener
    $a = $T.Tag.Job; $opts = $AppVersions[$a.N]
    $cur = if ($null -ne $a.VerI) { $a.VerI } else { [array]::IndexOf(@($opts | ForEach-Object { $_[1] }), $a.Id) }
    $l = $UI.MenuVerList; $l.Children.Clear()
    $h = New-Text 'version' 12 '#7A7A7A'; $h.Margin = '12,6,0,6'; [void]$l.Children.Add($h)
    for ($i = 0; $i -lt $opts.Count; $i++) {
        $on = $i -eq $cur
        $row = New-Object System.Windows.Controls.Button
        $row.Style = $Window.FindResource('MenuItem'); $row.HorizontalContentAlignment = 'Stretch'
        $dp = New-Object System.Windows.Controls.DockPanel; $dp.Width = 194
        $lab = $opts[$i][0]; $def = $lab.EndsWith(' *'); $lab = $lab.TrimEnd(' ', '*')
        if ($on) { $nw = New-Text 'now' 11.5 '#8FB0FF' 'Bold'; [System.Windows.Controls.DockPanel]::SetDock($nw, 'Right'); [void]$dp.Children.Add($nw) }
        elseif ($def) { $nw = New-Text 'default' 11.5 '#6E6E6E'; [System.Windows.Controls.DockPanel]::SetDock($nw, 'Right'); [void]$dp.Children.Add($nw) }
        [void]$dp.Children.Add((New-Text $lab 13 $(if ($on) { '#FFFFFF' } else { '#C9C9C9' }) $(if ($on) { 'Bold' } else { 'SemiBold' })))
        $row.Content = $dp; $row.Tag = $i
        $row.Add_Click({ Close-Menus; Set-AppVersion $script:VerTile ([int]$this.Tag) })
        [void]$l.Children.Add($row)
    }
    $pt = $Opener.TranslatePoint((New-Object System.Windows.Point 0, ($Opener.ActualHeight + 4)), $UI.Menus)
    $UI.MenuVer.Margin = "$([int][Math]::Max(8, $pt.X - 14)),$([int]$pt.Y),0,0"   # opens under the arrow
    $UI.MenuVer.Visibility = 'Visible'
}
# the arrow on the tiles (just an icon, no frame)
foreach ($tile in $AppLeaves) {
    $a = $tile.Tag.Job
    if (-not $AppVersions[$a.N]) { continue }
    $ar = New-Object System.Windows.Controls.Border
    $ar.Background = $Brush.ConvertFromString('#00000000'); $ar.Padding = '6,6,6,4'; $ar.Margin = '2,0,0,0'
    $ar.Cursor = [System.Windows.Input.Cursors]::Hand; $ar.VerticalAlignment = 'Center'
    $ar.ToolTip = 'pick the version'
    $chev = New-Object System.Windows.Shapes.Path
    $chev.Data = [System.Windows.Media.Geometry]::Parse('M0,0 L4,4 L8,0'); $chev.StrokeThickness = 1.8
    $chev.StrokeStartLineCap = 'Round'; $chev.StrokeEndLineCap = 'Round'; $chev.Stroke = $Brush.ConvertFromString('#8A8A8A')
    $ar.Child = $chev
    $ar.Tag = $tile
    $ar.Add_MouseEnter({ $this.Child.Stroke = $Brush.ConvertFromString('#FFFFFF') })
    $ar.Add_MouseLeave({ $this.Child.Stroke = $Brush.ConvertFromString('#8A8A8A') })
    $ar.Add_PreviewMouseLeftButtonDown({ param($s, $e) $e.Handled = $true; if ($this.Tag.IsEnabled) { Show-VerMenu $this.Tag $this } })
    # right after the name, on the same line
    $nb = $tile.Content.Children | Where-Object { $_ -is [System.Windows.Controls.StackPanel] } | Select-Object -First 1
    $nm = $nb.Children[0]; $nb.Children.RemoveAt(0)
    $line = New-Object System.Windows.Controls.StackPanel; $line.Orientation = 'Horizontal'
    [void]$line.Children.Add($nm); [void]$line.Children.Add($ar)
    $nb.Children.Insert(0, $line)
    $tile.Tag.VerArrow = $ar
}
# versions picked last time
try {
    $sv = (Get-ItemProperty 'HKCU:\Software\win-toolkit' -Name AppVersions -ErrorAction Stop).AppVersions | ConvertFrom-Json
    foreach ($p in $sv.PSObject.Properties) {
        $tl = $AppLeaves | Where-Object { $_.Tag.Job.N -eq $p.Name } | Select-Object -First 1
        if ($tl -and $AppVersions[$p.Name] -and [int]$p.Value -lt $AppVersions[$p.Name].Count) { Set-AppVersion $tl ([int]$p.Value) -NoSave }
    }
} catch {}
# Marks installed apps with a green dot, from the lists "show installed apps" collected.
function Set-InstalledMarks([switch]$Quiet) {
    $w = @{}; foreach ($i in $Installed.W) { $w[$i.ToLower()] = $true }
    $c = @{}; foreach ($i in $Installed.C) { $c[$i.ToLower()] = $true }
    $n = 0
    foreach ($t in $AppLeaves) {
        $j = $t.Tag.Job
        $byName = if ($Installed.Names) { $Installed.Names[$j.N.ToLower()] } else { $null }
        $j.Installed = $w[$j.Id.ToLower()] -or ($j.C -and $c[$j.C.ToLower()]) -or [bool]$byName
        $j.Ver = $null
        if ($Installed.V) { $j.Ver = $Installed.V[$j.Id.ToLower()]; if (-not $j.Ver -and $j.C) { $j.Ver = $Installed.V["c:$($j.C.ToLower())"] } }
        if (-not $j.Ver -and $byName) { $j.Ver = $byName }
        $j.LocalId = if ($byName -and -not $w[$j.Id.ToLower()]) { $byName[2] } else { $null }
        if ($j.Installed) { $n++ }
    }
    $up = @($AppLeaves | Where-Object { $_.Tag.Job.Installed -and $_.Tag.Job.Ver -and $_.Tag.Job.Ver[1] }).Count
    if (-not $Quiet) { Write-Log "$n of the apps in this list are installed$(if ($up) { ", $up with a newer version (green tag)" })." }
    Update-AppModeLook
}
# The installed tag: "installed 1.2.3", or "1.2.3 -> 1.3.0" (accent) when winget has a newer version.
function Set-VersionTag($T) {
    $j = $T.Tag.Job; $d = $T.Tag.Dot; $tx = $d.Child
    $cut = { param($v) if ("$v".Length -gt 16) { "$v".Substring(0, 15) + [char]0x2026 } else { "$v" } }
    $now = if ($j.Ver -and $j.Ver[0] -and $j.Ver[0] -notmatch '^unknown$') { & $cut $j.Ver[0] } else { '' }
    $new = if ($j.Ver -and $j.Ver[1]) { & $cut $j.Ver[1] } else { '' }
    $vl = $T.Tag.Ver
    $vl.Visibility = if ($d.Visibility -eq 'Visible' -and $now) { 'Visible' } else { 'Collapsed' }
    $vl.Text = if ($new) { "$now $([char]0x2192) $new" } else { $now }
    $vl.Foreground = $Brush.ConvertFromString($(if ($new) { '#9BE7B0' } else { '#8A8A8A' }))
    if ($new) {
        $tx.Text = 'update'; $tx.Foreground = $Brush.ConvertFromString('#9BE7B0')
        $d.Background = $Brush.ConvertFromString('#12301E'); $d.BorderBrush = $Brush.ConvertFromString('#2E7A4A')
        $d.ToolTip = "installed: $($j.Ver[0]). newer version: $($j.Ver[1]). pick update to get it."
    } else {
        $tx.Text = 'installed'; $tx.Foreground = $Brush.ConvertFromString('#A9C1FF')
        $d.Background = $Brush.ConvertFromString('#1A2B4D'); $d.BorderBrush = $Brush.ConvertFromString('#2F4F8F')
        $d.ToolTip = if ($now) { "installed: $($j.Ver[0]). no newer version found." } else { 'this app is on this pc.' }
    }
}
# Runs the check in the background without a task: the buttons stay usable. When it is done,
# the tags, the dimming and the "install 2 / update 3" line under the install button update.
$QuietSync = [hashtable]::Synchronized(@{ Queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'; Installed = $null })
$QuietJob = $null
function Start-QuietScan {
    if ($script:QuietJob) { return }
    $QuietSync.Installed = $null
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('Sync', $QuietSync)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    [void]$ps.AddScript($Helpers + "`ntry {`n" + $ScanCode + "`n} catch {}")
    $script:QuietJob = @{ PS = $ps; RS = $rs; H = $ps.BeginInvoke() }
    $QuietTimer.Start()
}
$QuietTimer = New-Object System.Windows.Threading.DispatcherTimer
$QuietTimer.Interval = [TimeSpan]::FromMilliseconds(400)
$QuietTimer.Add_Tick({
    $q = $script:QuietJob
    if (-not $q -or -not $q.H.IsCompleted) { return }
    $QuietTimer.Stop()
    try { $q.PS.Dispose(); $q.RS.Dispose() } catch {}
    $script:QuietJob = $null
    $line = $null; while ($QuietSync.Queue.TryDequeue([ref]$line)) {}
    if ($QuietSync.Installed) { $script:Installed = $QuietSync.Installed; Set-InstalledMarks }
})
# "installed" tags only show when the button updates or uninstalls; then apps that are not
# installed can not be picked (there is nothing to update or remove).
function Update-AppModeLook {
    if (-not $Split -or -not $Split.apps.Btn) { return }
    $own = $Split.apps.Mode -eq 'uninstall'
    $port = $Split.apps.Mode -eq 'portable'
    $known = $null -ne $Installed
    if (-not $known) { Start-QuietScan }   # this runs again when the check is done
    foreach ($t in $AppLeaves) {
        $j = $t.Tag.Job
        if (-not $j.U) {
            $t.Tag.Dot.Visibility = if ($own -and $j.Installed) { 'Visible' } else { 'Collapsed' }
            Set-VersionTag $t
        }
        # update / uninstall: apps you do not have are dimmed. install: every app can be picked
        # (an app you already have gets updated instead).
        $off = if ($port) { -not $Portable[$j.N] } else { $own -and $known -and ($j.U -or -not $j.Installed) }
        if ($off -and $t.IsChecked) { $t.IsChecked = $false }
        $t.IsEnabled = -not $off
        $t.Opacity = if ($off) { 0.35 } else { 1 }
        [System.Windows.Controls.ToolTipService]::SetShowOnDisabled($t, $true)
        if ($off) { $t.ToolTip = if ($port) { 'no official portable version.' } else { 'not on this pc.' } }
        elseif ($t.Tag.Tip0) { $t.ToolTip = $t.Tag.Tip0 }
    }
    Update-AppCount
}
Update-Window   # draw what is built so far
# =====================================================================
#  PAGE: TWEAKS (three panels, each split into groups)
# =====================================================================
# Which group each item shows under. Names must match the N of an item above.
$TwLayout = [ordered]@{
    'safety'     = @('restore point - create')
    'privacy'    = @('telemetry - disable', 'activity history - disable', 'advertising id - disable', 'tailored experiences - disable', 'feedback requests - disable', 'error reporting - disable', 'inking and typing data - disable', 'website language access - disable', 'wi-fi sense - disable', 'app launch tracking - disable', 'online speech - disable', 'location tracking - disable', 'dev tools telemetry - disable')
    'ads and ai' = @('ads and suggestions - disable', 'setup nags - disable', 'lock screen tips - disable', 'search highlights - disable', 'start account badges - disable', 'copilot - disable', 'recall - disable', 'edge - debloat', 'edge in background - disable')
    'updates'    = @('update auto restart - disable', 'driver updates - disable', 'delivery optimization - disable')
    'system'     = @('fast startup - disable', 'hibernation - disable', 'device maker apps - block', 'folder type detection - disable', 'explorer home - remove', 'temporary files - remove', 'disk cleanup - run')
}

# tweaks page: which tweak groups go in which column
$TwCols = @(@('safety', 'privacy'), @('ads and ai', 'updates'), @('system'))
# customize page: three columns of switches
$CuLayout = @(
    [ordered]@{
        'taskbar'    = @('taskbar icons centered', 'taskbar search', 'taskbar task view button', 'taskbar widgets button', 'seconds on the clock', 'never combine taskbar buttons', 'end task on right-click', 'show desktop button', 'taskbar on second screens')
        'start menu' = @('web results in start search', 'start recommendations', 'recent files in start', 'more pins in start')
    }
    [ordered]@{
        'appearance'    = @('dark theme', 'dark taskbar and start', 'transparency effects', 'accent color on title bars', 'accent color on start and taskbar', 'this pc on desktop', 'recycle bin on desktop', 'blur on sign-in screen')
        'file explorer' = @('file extensions', 'hidden files', 'checkboxes on files', 'explorer opens to this pc', 'explorer compact view', 'full path in title bar', 'recent files in explorer', 'classic right-click menu', 'no "- shortcut" on new shortcuts')
    }
    [ordered]@{
        'windows and keyboard' = @('window snapping', 'snap suggestions', 'snap layouts on maximize button', 'clipboard history (win+v)', 'print screen opens snipping tool', 'num lock on at startup', 'sticky keys shortcut', 'mouse acceleration', 'faster menus')
        'system'               = @('hibernate in power menu', 'long file paths', 'developer mode', 'sudo command', 'terminal as default console', 'detailed sign-in messages')
    }
)

$ById = @{}
foreach ($g in $Essential.Keys) { foreach ($x in $Essential[$g]) { $ById["t:$($x.N)"] = $x } }
foreach ($g in $Debloat.Keys)   { foreach ($x in $Debloat[$g])   { $ById["d:$($x.N)"] = $x } }
foreach ($x in $Prefs) { $ById["p:$($x.N)"] = $x }
$Placed = @{}

$TweakChecks = New-Object System.Collections.ArrayList
function Add-Title($Panel, [string]$Title, [string]$Note) {
    $t = New-Text $Title 15 '#FFFFFF' 'Bold'; $t.Margin = '0,10,0,2'
    [void]$Panel.Children.Add($t)
    if ($Note) { $n = New-Text $Note 12.5 '#9A9A9A'; $n.Margin = '0,2,0,2'; [void]$Panel.Children.Add($n) }
}
function Add-CheckItem($Panel, [string]$Key, [string]$Suffix = '') {
    $x = $ById[$Key]; if (-not $x) { Write-Host "layout: no item $Key"; return }
    $Placed[$Key] = $true
    if (-not (Test-Os $x)) { return }
    $x.L = "$($x.N)$Suffix"
    $c = New-Row 'Check' $x.L $x.D @{ Job = $x } 'runs when you hold the blue button. undo puts it back.' (Get-Speed $x)
    [void]$Panel.Children.Add($c); [void]$TweakChecks.Add($c)
}
function Add-PrefSwitch($Panel, [string]$Name) {
    $p = $ById["p:$Name"]; if (-not $p) { Write-Host "layout: no pref $Name"; return }
    $Placed["p:$Name"] = $true
    if (-not (Test-Os $p)) { return }
    $c = New-Row 'Mini' $p.N $p.D $p 'undo puts it back.' (Get-Speed $p)
    try { $c.IsChecked = [bool](& $p.Get) } catch { $c.IsChecked = $false }
    [void]$PrefChecks.Add($c)
    $c.Add_Click({
        $p = $this.Tag; $on = [bool]$this.IsChecked
        try {
            $global:TkSrc = $p.N
            if ($on) { & $p.On } else { & $p.Off }
            $global:TkSrc = $null
            [TkWin]::Broadcast('ImmersiveColorSet'); [TkWin]::Broadcast('TraySettings'); [TkWin]::Broadcast($null)
            $msg = "$($p.N): $(if ($on) { 'on' } else { 'off' })"
            if ($p.X) { $msg += '  (press "restart explorer" to see it)' }
            Write-Log $msg
        } catch {
            Write-Log "FAIL  $($p.N): $($_.Exception.Message)"
            $this.IsChecked = -not $on
        }
    })
    [void]$Panel.Children.Add($c)
}

$PrefChecks = New-Object System.Collections.ArrayList
# tweaks page: three columns of checkboxes, the caution group last
$twPanels = @($UI.TwEssential, $UI.TwPrefs, $UI.TwPrefs2)
for ($i = 0; $i -lt 3; $i++) {
    foreach ($g in $TwCols[$i]) { Add-Head $twPanels[$i] $g; foreach ($n in $TwLayout[$g]) { Add-CheckItem $twPanels[$i] "t:$n" } }
}
# customize page
$cuPanels = @($UI.CuCol0, $UI.CuCol1, $UI.CuCol2)
for ($i = 0; $i -lt 3; $i++) {
    foreach ($g in $CuLayout[$i].Keys) { Add-Head $cuPanels[$i] $g; foreach ($n in $CuLayout[$i][$g]) { Add-PrefSwitch $cuPanels[$i] $n } }
}
# account: the name windows shows, the email on the sign-in screen, the picture
$Acc = $scan.Acc; if (-not $Acc) { try { $Acc = Get-LocalUser -Name $env:USERNAME -ErrorAction Stop } catch {} }
$AccKind = if (-not $Acc) { 'work' } elseif ("$($Acc.PrincipalSource)" -eq 'MicrosoftAccount') { 'microsoft' } else { 'local' }
Add-Head $UI.CuCol0 'account'
$AccText = New-Text '' 12.5 '#9A9A9A'; $AccText.TextWrapping = 'Wrap'; $AccText.Margin = '2,2,0,8'
[void]$UI.CuCol0.Children.Add($AccText)
function Update-AccText {
    $AccText.Text = switch ($AccKind) {
        'local'     { $shown = if ($Acc.FullName) { $Acc.FullName } else { $Acc.Name }; "local account. windows shows you as `"$shown`"." }
        'microsoft' { 'microsoft account. windows shows the name of your microsoft account; change it online. you can hide the email on the sign-in screen below.' }
        default     { 'work or school account: your organization sets the name.' }
    }
}
Update-AccText
$accRow = New-Object System.Windows.Controls.WrapPanel; $accRow.Margin = '0,0,0,4'
function Add-AccButton([string]$Text, [string]$Tip, [scriptblock]$Do) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $Text; $b.ToolTip = $Tip; $b.Style = $Window.FindResource('Tool'); $b.Add_Click($Do)
    [void]$accRow.Children.Add($b)
}
if ($AccKind -eq 'local') {
    # name box + set button, on one line
    $nameRow = New-Object System.Windows.Controls.DockPanel; $nameRow.Margin = '0,0,0,8'
    $set = New-Object System.Windows.Controls.Button
    $set.Content = 'set'; $set.Style = $Window.FindResource('Tool'); $set.Margin = '8,0,0,0'; $set.MinWidth = 64
    $set.ToolTip = 'saves the name. your user folder and sign-in stay the same.'
    [System.Windows.Controls.DockPanel]::SetDock($set, 'Right')
    $boxWrap = New-Object System.Windows.Controls.Border
    $boxWrap.Background = $Brush.ConvertFromString('#191919'); $boxWrap.BorderBrush = $Brush.ConvertFromString('#2E2E2E')
    $boxWrap.BorderThickness = '1'; $boxWrap.CornerRadius = '9'; $boxWrap.Height = 36
    $NameBox = New-Object System.Windows.Controls.TextBox
    $NameBox.Text = if ($Acc.FullName) { $Acc.FullName } else { $Acc.Name }
    $NameBox.Background = $Brush.ConvertFromString('#00000000'); $NameBox.BorderThickness = '0'
    $NameBox.Foreground = $Brush.ConvertFromString('#E1E1E1'); $NameBox.CaretBrush = $Brush.ConvertFromString('#E1E1E1')
    $NameBox.FontSize = 13; $NameBox.Padding = '10,0'; $NameBox.VerticalContentAlignment = 'Center'; $NameBox.MaxLength = 64
    $NameBox.ToolTip = 'the name windows shows on the sign-in screen, start and settings'
    $NameBox.Add_GotKeyboardFocus({ $boxWrap.BorderBrush = $Brush.ConvertFromString('#5B8CFF') })
    $NameBox.Add_LostKeyboardFocus({ $boxWrap.BorderBrush = $Brush.ConvertFromString('#2E2E2E') })
    $boxWrap.Child = $NameBox
    [void]$nameRow.Children.Add($set); [void]$nameRow.Children.Add($boxWrap)
    $SetName = {
        $old = if ($Acc.FullName) { $Acc.FullName } else { $Acc.Name }
        $new = $NameBox.Text.Trim()
        if (-not $new) { Write-Log 'FAIL  name: type a name first.'; $NameBox.Text = $old; return }
        if ($new -eq $old) { Write-Log "name is already `"$old`"."; return }
        try {
            Set-LocalUser -Name $env:USERNAME -FullName $new -ErrorAction Stop
            $script:Acc = Get-LocalUser -Name $env:USERNAME
            Update-AccText
            Write-Log "ok    name: `"$old`" is now `"$new`". it shows after you sign out and back in."
            $UI.StatusText.Text = "name set to `"$new`""
        } catch { Write-Log "FAIL  name: $($_.Exception.Message)"; $UI.StatusText.Text = 'could not set the name (see console)' }
    }
    $set.Add_Click($SetName)
    $NameBox.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; & $SetName } })
    $nl = New-Text 'name' 12.5 '#C9C9C9' 'Bold'; $nl.Margin = '2,0,0,4'
    [void]$UI.CuCol0.Children.Add($nl)
    [void]$UI.CuCol0.Children.Add($nameRow)
}if ($AccKind -eq 'microsoft') {
    Add-AccButton 'change name online' 'opens your microsoft account page, where the name is set.' { Start-Process 'https://account.microsoft.com/profile/edit-name' }
}
Add-AccButton 'change picture' 'opens settings > accounts > your info, where you pick a photo or take one.' { Start-Process 'ms-settings:yourinfo' }
[void]$UI.CuCol0.Children.Add($accRow)
Add-PrefSwitch $UI.CuCol0 'email on sign-in screen'


Add-Head $UI.TwPrefs2 'advanced - caution' $Caution
$cn = New-Text 'only if you know you need them. hover to read what each one does.' 12.5 '#9A9A9A'; $cn.Margin = '0,0,0,2'
[void]$UI.TwPrefs2.Children.Add($cn)
foreach ($x in $Debloat['advanced - caution']) { Add-CheckItem $UI.TwPrefs2 "d:$($x.N)" }


# Anything in the data that the layout forgot still shows, at the end of the tweaks panel.
$left = @($ById.Keys | Where-Object { -not $Placed[$_] })
if ($left.Count) {
    Add-Head $UI.TwEssential 'other'
    foreach ($k in $left) { if ($k -like 'p:*') { Add-PrefSwitch $UI.TwEssential $k.Substring(2) } else { Add-CheckItem $UI.TwEssential $k } }
}
Update-Window   # draw what is built so far
# =====================================================================
#  PAGE: DEBLOAT
# =====================================================================
# What is installed for this user right now (fast), so missing apps can show gray.
$HavePkgs = @{}
function Update-HavePkgs($Names) {
    $script:HavePkgs = @{}
    if ($Names) { foreach ($n in $Names) { $HavePkgs[$n] = $true } }
    else { try { foreach ($p in Get-AppxPackage -ErrorAction Stop) { $HavePkgs[$p.Name] = $true } } catch {} }
    $script:HaveNames = @($HavePkgs.Keys)
    $script:HaveOneDrive = (Test-Path "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe") -or (Test-Path "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe")
}
function Test-DbInstalled($a) {
    if ($a.OneDrive) { return [bool]$HaveOneDrive }
    foreach ($p in @($a.P)) {
        if ($p -like '*`**') { if (@($HaveNames -like $p).Count) { return $true } }
        elseif ($HavePkgs[$p]) { return $true }
    }
    $false
}
function Set-DbLook($c) {
    $a = $c.Tag.Job
    $c.ToolTip = if ($a.Installed) { $a.D } else { (@('not installed on this pc.', $a.D) | Where-Object { $_ }) -join ' ' }
    $c.Content.Foreground = $Brush.ConvertFromString($(if ($a.Installed) { '#E1E1E1' } else { '#6E6E6E' }))
}
Update-HavePkgs $scan.Pkgs
$DbChecks = New-Object System.Collections.ArrayList
for ($col = 0; $col -lt $DbColumns.Count; $col++) {
    $panel = $UI["DbCol$col"]
    $first = $true
    foreach ($g in $DbColumns[$col]) {
        if ($first) { Add-Title $panel $g ''; $panel.Children[$panel.Children.Count - 1].Foreground = $Brush.ConvertFromString($Accent); $first = $false }
        else { Add-Head $panel $g }
        foreach ($a in $DebloatApps[$g]) {
            $a.Installed = Test-DbInstalled $a
            $c = New-Row 'Check' $a.N '' @{ Job = $a }
            Set-DbLook $c
            [void]$panel.Children.Add($c); [void]$DbChecks.Add($c)
        }
    }
}
function Update-DbCount {
    $n = @($DbChecks | Where-Object { $_.IsChecked }).Count
    $UI.DbCount.Text = "$n of $($DbChecks.Count) selected."
}
$UI.PageDebloat.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{ Update-DbCount })
# presets: each ticks only apps that are installed
$DbMinimal = @('tips', 'get help', 'feedback hub', 'cortana', 'solitaire', 'xbox console companion')
$DbKeep = @('calculator', 'camera', 'notepad', 'paint', 'photos', 'snipping tool', 'media player', 'xbox identity provider', 'quick assist')
function Select-DbPreset([string]$Kind) {
    foreach ($c in $DbChecks) {
        $j = $c.Tag.Job
        $pick = switch ($Kind) {
            'minimal'     { $j.Rec -and ($DbMinimal -contains $j.N -or @($DebloatApps['sponsored'] | ForEach-Object { $_.N }) -contains $j.N) }
            'recommended' { [bool]$j.Rec }
            'full'        { $DbKeep -notcontains $j.N }
        }
        $c.IsChecked = [bool]$pick -and $j.Installed
    }
    Update-DbCount
}
$UI.DbAll.Add_Click({ Select-DbPreset 'minimal' })
$UI.DbRec.Add_Click({ Select-DbPreset 'recommended' })
$UI.DbInstalled.Add_Click({ Select-DbPreset 'full' })
$UI.DbAll.ToolTip = 'only ads and nags: sponsored apps (candy crush, tiktok...), tips, get help, feedback hub, cortana, solitaire.'
$UI.DbRec.ToolTip = 'minimal plus apps most people never use: outlook, teams, bing news and weather, clipchamp, maps... calculator, photos, notepad and the store stay.'
$UI.DbInstalled.ToolTip = 'everything that is installed except the basics: calculator, camera, notepad, paint, photos, snipping tool, media player, quick assist and xbox sign-in.'
$UI.DbNone.Add_Click({ foreach ($c in $DbChecks) { $c.IsChecked = $false }; Update-DbCount })
Update-DbCount

Update-Window   # draw what is built so far
# =====================================================================
#  PAGE: PERFORMANCE
# =====================================================================
# Every control remembers the value it had when the app opened (Cur), so "apply"
# only changes what is different and "undo" puts the controls back.
$PerfItems = New-Object System.Collections.ArrayList

function Add-PerfSwitch($Panel, $Item, [string]$Kind) {
    if (-not (Test-Os $Item)) { return }
    $c = New-Row 'Mini' $Item.N $Item.D $null 'changes when you hold the apply button. undo puts it back.' (Get-Speed $Item)
    $cur = try { if ($Kind -eq 'vfx') { [bool](Get-VfxOn $Item) } else { [bool](& $Item.Get $Item) } } catch { $false }
    $c.IsChecked = $cur
    [void]$Panel.Children.Add($c)
    [void]$PerfItems.Add(@{ Kind = $Kind; Item = $Item; Ctl = $c; Cur = $cur; Els = @($c) })
}
function Add-PerfSeg($Panel, $Item) {
    if (-not (Test-Os $Item)) { return }
    $label = New-Text '' 13 '#E1E1E1' 'Bold'; $label.Margin = '2,8,0,6'
    [TkLook]::Label($label, $Item.N, (New-SpeedDot (Get-Speed $Item)), $(if ($Item.D) { New-InfoMark }))
    if ($Item.D) {
        Set-Tip $label $Item.N $Item.D 'changes when you hold the apply button. undo puts it back.'
    }
    [void]$Panel.Children.Add($label)
    $box = New-Box; $box.Padding = '3'; $box.CornerRadius = 8; $box.HorizontalAlignment = 'Left'
    $row = New-Object System.Windows.Controls.StackPanel; $row.Orientation = 'Horizontal'
    $buttons = @()
    foreach ($o in $Item.Opts) {
        $rb = New-Object System.Windows.Controls.RadioButton
        $rb.Style = $Style.MiniSeg; $rb.Content = $o; $rb.GroupName = "perf$($Item.K)"
        [void]$row.Children.Add($rb); $buttons += $rb
    }
    $box.Child = $row
    [void]$Panel.Children.Add($box)
    $cur = try { [int](& $Item.Get) } catch { -1 }
    if ($cur -ge 0) { $buttons[$cur].IsChecked = $true }
    [void]$PerfItems.Add(@{ Kind = 'seg'; Item = $Item; Buttons = $buttons; Cur = $cur; Els = @($label, $box) })
}
function Get-PerfValue($p) {
    if ($p.Kind -eq 'seg') { for ($i = 0; $i -lt $p.Buttons.Count; $i++) { if ($p.Buttons[$i].IsChecked) { return $i } }; return -1 }
    [bool]$p.Ctl.IsChecked
}
function Set-PerfValue($p, $v) {
    if ($p.Kind -eq 'seg') { if ($v -ge 0) { $p.Buttons[$v].IsChecked = $true } else { foreach ($b in $p.Buttons) { $b.IsChecked = $false } } }
    else { $p.Ctl.IsChecked = [bool]$v }
}
function Get-PerfChanges { @($PerfItems | Where-Object { (Get-PerfValue $_) -ne $_.Cur }) }
function Update-PerfCount {
    $n = (Get-PerfChanges).Count
    $UI.PerfCount.Text = if ($n) { "$n change$(if ($n -ne 1) { 's' }) waiting." } else { 'no changes.' }
}

# what the background read found (used only while the switches below are built; later reads ask windows again)
$PerfCache = try { $PerfScan.EndInvoke($PerfScanJob)[0] } catch { $null }
$PerfScan.Dispose()

# Preset cards
foreach ($name in $Presets.Keys) {
    $p = $Presets[$name]
    $rb = New-Object System.Windows.Controls.RadioButton
    $rb.Style = $Style.Preset; $rb.GroupName = 'preset'; $rb.Tag = $p
    $sp = New-Object System.Windows.Controls.StackPanel
    [void]$sp.Children.Add((New-Text $name 14 $Accent 'Bold'))
    $d = New-Text $p.D 12.5 '#9A9A9A'; $d.Margin = '0,4,0,0'; [void]$sp.Children.Add($d)
    $rb.Content = $sp
    $rb.Add_Click({
        $pr = $this.Tag
        foreach ($it in $PerfItems) {
            if ($it.Hidden) { continue }
            $k = $it.Item.K
            switch ($it.Kind) {
                'vfx'    { Set-PerfValue $it ($pr.V -contains $k) }
                'seg'    { if ($pr.S.ContainsKey($k)) { Set-PerfValue $it $pr.S[$k] } }
                'toggle' { if ($pr.T.ContainsKey($k)) { Set-PerfValue $it $pr.T[$k] } }
            }
        }
        Update-PerfCount
    })
    [void]$UI.PresetBar.Children.Add($rb)
}

Add-Title $UI.VfxPanel 'visual effects' 'the same list as "adjust the appearance and performance of windows".'
Add-Head $UI.VfxPanel 'effects'
foreach ($v in $Vfx) { Add-PerfSwitch $UI.VfxPanel $v 'vfx' }
Add-Head $UI.VfxPanel 'display and games'
foreach ($t in $PerfToggles | Where-Object { $_.G -eq 'display and games' }) { Add-PerfSwitch $UI.VfxPanel $t 'toggle' }

Add-Title $UI.PerfPanel 'system' 'cpu, power, games, network and background services.'
Add-Head $UI.PerfPanel 'cpu and power'
foreach ($s in $PerfSegs) { Add-PerfSeg $UI.PerfPanel $s }
foreach ($g in 'cpu and power', 'gaming', 'network', 'memory', 'startup and services', 'storage', 'caution') {
    if ($g -eq 'caution') {
        Add-Head $UI.PerfPanel 'caution - less security' $Caution
        $n = New-Text 'more speed, but it turns off protection. read the i first.' 13 '#9A9A9A'; $n.TextWrapping = 'Wrap'; $n.Margin = '2,0,0,6'; [void]$UI.PerfPanel.Children.Add($n)
    } elseif ($g -ne 'cpu and power') { Add-Head $UI.PerfPanel $g }
    foreach ($t in $PerfToggles | Where-Object { $_.G -eq $g }) { Add-PerfSwitch $UI.PerfPanel $t 'toggle' }
}

# startup apps (second tab of the right panel)
$StartGet = { param($it) Test-StartupOn $it.S }
$StartSet = { param($on, $it) Set-StartupOn $it.S $on }
Add-Title $UI.StartPanel 'startup apps' 'apps that start when you sign in. off = they no longer start by themselves (same as task manager > startup). hold apply to save.'
$startItems = @(Get-StartupItems)
if (-not $startItems.Count) { [void]$UI.StartPanel.Children.Add((New-Text 'no startup apps found.' 14 '#9A9A9A')) }
foreach ($who in 'you', 'all users') {
    $grp = @($startItems | Where-Object { $_.Who -eq $who } | Sort-Object { $_.Label })
    if (-not $grp.Count) { continue }
    Add-Head $UI.StartPanel $(if ($who -eq 'you') { 'for you' } else { 'for every user' })
    foreach ($s in $grp) {
        $d = if ($s.Kind -eq 'store') { "a microsoft store app ($($s.Cmd))." } else { "starts: $($s.Cmd)" }
        if ($s.Name -eq 'SecurityHealth') { $d = 'the windows security icon in the taskbar corner. best left on.' }
        Add-PerfSwitch $UI.StartPanel @{ K = "st:$($s.Name)"; N = $s.Label; D = $d; S = $s; Get = $StartGet; Set = $StartSet } 'toggle'
    }
}
$UI.PerfTabSys.Add_Checked({ $UI.PerfSysView.Visibility = 'Visible'; $UI.PerfStartView.Visibility = 'Collapsed' })
$UI.PerfTabStart.Add_Checked({ $UI.PerfSysView.Visibility = 'Collapsed'; $UI.PerfStartView.Visibility = 'Visible' })
$UI.PagePerf.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{ Update-PerfCount })
Update-PerfCount
$PerfCache = $null

Update-Window   # draw what is built so far
# =====================================================================
#  PAGE: FIXES
# =====================================================================
# Windows tools: buttons that open the classic settings windows.
$Tools = [ordered]@{
    'control panel' = 'control.exe'; 'device manager' = 'devmgmt.msc'; 'services' = 'services.msc'; 'task manager' = 'taskmgr.exe'
    'startup apps' = 'ms-settings:startupapps'; 'programs' = 'appwiz.cpl'; 'performance options' = 'SystemPropertiesPerformance.exe'
    'system properties' = 'sysdm.cpl'; 'network' = 'ncpa.cpl'; 'sound' = 'mmsys.cpl'; 'power options' = 'powercfg.cpl'
    'disk management' = 'diskmgmt.msc'; 'disk cleanup' = 'cleanmgr.exe'; 'optimize drives' = 'dfrgui.exe'; 'storage' = 'ms-settings:storagesense'; 'event viewer' = 'eventvwr.msc'; 'registry editor' = 'regedit.exe'; 'windows update' = 'ms-settings:windowsupdate'
}
Add-Section $UI.FixesPanel 'windows tools'
$toolWrap = New-Object System.Windows.Controls.WrapPanel
foreach ($n in $Tools.Keys) {
    $b = New-Object System.Windows.Controls.Button
    $b.Content = $n; $b.Tag = $Tools[$n]; $b.Style = $Style.Run; $b.Margin = '0,0,8,8'
    $b.Add_Click({ try { Start-Process $this.Tag } catch { Write-Log "could not open $($this.Content): $($_.Exception.Message)" } })
    [void]$toolWrap.Children.Add($b)
}
[void]$UI.FixesPanel.Children.Add($toolWrap)

# Enterprise page: same cards as fixes. Fit 'enterprise' = only enterprise, education and ltsc follow it.
$Enterprise = [ordered]@{
    'edition' = @(
        @{ N = 'show edition and activation'; D = 'which windows you have, and whether it is activated.'; C = @'
$os = Get-CimInstance Win32_OperatingSystem
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
Log "windows:    $($os.Caption) ($($cv.EditionID)) $($cv.DisplayVersion), build $($cv.CurrentBuild).$($cv.UBR)"
$lic = Get-CimInstance SoftwareLicensingProduct -Filter "PartialProductKey IS NOT NULL AND ApplicationID='55c92734-d682-4d71-983e-d6ec3f16059f'" | Select-Object -First 1
$st = @{ 0 = 'not activated'; 1 = 'activated'; 2 = 'grace period'; 3 = 'grace period'; 4 = 'grace period'; 5 = 'not activated (notification mode)'; 6 = 'grace period' }[[int]$lic.LicenseStatus]
Log "activation: $st$(if ($lic.Description) { " - $($lic.Description)" })"
if ($cv.EditionID -match 'EnterpriseS') { Log 'this is ltsc: it has no microsoft store or store apps. use "install microsoft store" and "install basic apps".' }
'@ }
        @{ N = 'open group policy editor'; D = 'the full policy editor (gpedit). comes with pro, enterprise and education.'; C = @'
if (Test-Path "$env:WINDIR\System32\gpedit.msc") { Start-Process mmc.exe "$env:WINDIR\System32\gpedit.msc"; Log 'opened the group policy editor.' }
else { Log 'this edition of windows has no group policy editor.' }
'@ }
    )
    'store and apps' = @(
        @{ N = 'install microsoft store'; Ask = 'installs the microsoft store from microsoft (wsreset -i) and removes policies that block it. continue?'
           D = 'puts the microsoft store (the app shop) on ltsc, or brings it back if it was removed or blocked.'; C = @'
$pk = 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore'
foreach ($n in 'RemoveWindowsStore', 'DisableStoreApps') {
    if ($null -ne (Get-Reg $pk $n $null)) { Remove-Reg $pk $n; Log "removed a policy that blocked the store ($n)." }
}
if (Get-AppxPackage -AllUsers Microsoft.WindowsStore -ErrorAction SilentlyContinue) { Log 'the microsoft store is installed. if it does not open, use "reset microsoft store" on the fixes page.'; return }
Log 'installing the microsoft store (wsreset -i)...'
Start-Process wsreset.exe -ArgumentList '-i' -WindowStyle Hidden
for ($k = 1; $k -le 60; $k++) {
    Start-Sleep 5
    if (Get-AppxPackage -AllUsers Microsoft.WindowsStore -ErrorAction SilentlyContinue) { Log 'the microsoft store is installed.'; return }
}
Log 'still installing in the background. windows shows a notification when it is ready.'
'@ }
        @{ N = 'install winget'; Ask = 'downloads app installer (winget) from microsoft''s github and installs it. continue?'
           D = 'adds winget, the app installer the install page uses. ltsc does not have it.'; C = @'
if (Get-Command winget -ErrorAction SilentlyContinue) { Log "winget $(& winget --version) is already installed."; return }
$tmp = Join-Path ([IO.Path]::GetTempPath()) "win-toolkit-winget-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Force $tmp | Out-Null
try {
    $base = 'https://github.com/microsoft/winget-cli/releases/latest/download'
    Log 'downloading app installer from github.com/microsoft/winget-cli...'
    Invoke-WebRequest -UseBasicParsing "$base/DesktopAppInstaller_Dependencies.zip" -OutFile "$tmp\deps.zip"
    Invoke-WebRequest -UseBasicParsing "$base/Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle" -OutFile "$tmp\appinstaller.msixbundle"
    Expand-Archive "$tmp\deps.zip" "$tmp\deps" -Force
    $arch = switch ($env:PROCESSOR_ARCHITECTURE) { 'ARM64' { 'arm64' } 'x86' { 'x86' } default { 'x64' } }
    $deps = @(Get-ChildItem "$tmp\deps" -Recurse -Include *.appx, *.msix | Where-Object { $_.FullName -match "\\$arch\\" } | ForEach-Object FullName)
    Log 'installing...'
    Add-AppxPackage -Path "$tmp\appinstaller.msixbundle" -DependencyPath $deps -ForceApplicationShutdown
    $env:Path += ";$env:LOCALAPPDATA\Microsoft\WindowsApps"
    if (Get-Command winget -ErrorAction SilentlyContinue) { Log "winget $(& winget --version) installed." } else { Log 'installed. restart the toolkit to use it.' }
} finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
'@ }
        @{ N = 'install basic apps'; Ask = 'installs the missing basic apps (calculator, photos, notepad, terminal, media player, snipping tool, camera, sticky notes, paint) from the microsoft store. continue?'
           D = 'calculator, photos, notepad, terminal, media player, snipping tool, camera, sticky notes and paint. ltsc has none of them. skips the ones you have.'; C = @'
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Log 'winget is missing: run "install winget" first.'; return }
$apps = [ordered]@{
    'calculator' = @('9WZDNCRFHVN5', 'Microsoft.WindowsCalculator'); 'photos' = @('9WZDNCRFJBH4', 'Microsoft.Windows.Photos')
    'notepad' = @('9MSMLRH6LZF3', 'Microsoft.WindowsNotepad'); 'terminal' = @('9N0DX20HK701', 'Microsoft.WindowsTerminal')
    'media player' = @('9WZDNCRFJ3PT', 'Microsoft.ZuneMusic'); 'snipping tool' = @('9MZ95KL8MR0L', 'Microsoft.ScreenSketch')
    'camera' = @('9WZDNCRFJBBG', 'Microsoft.WindowsCamera'); 'sticky notes' = @('9NBLGGH4QGHW', 'Microsoft.MicrosoftStickyNotes')
    'paint' = @('9PCFS5B6T72H', 'Microsoft.Paint')
}
$have = @{}; foreach ($p in Get-AppxPackage -AllUsers -ErrorAction SilentlyContinue) { $have[$p.Name] = $true }
$todo = @($apps.Keys | Where-Object { -not $have[$apps[$_][1]] })
if (-not $todo.Count) { Log 'all basic apps are installed.'; return }
$i = 0
foreach ($n in $todo) {
    $i++; Log "($i/$($todo.Count)) $n..."
    & winget install --id $apps[$n][0] --exact --source msstore --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Out-Null
    Log $(if ($LASTEXITCODE -eq 0) { '    installed' } else { "    FAILED (code $LASTEXITCODE)" })
}
'@ }
    )
    'windows features' = @(
        @{ N = 'windows sandbox - turn on'; Ask = 'turns on windows sandbox. you need to restart the pc after. continue?'
           D = 'a throwaway windows in a window, to try programs safely. turn it off again in "turn windows features on or off".'; C = '$name = ''Containers-DisposableClientVM''' + "`n" + @'
$f = Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction SilentlyContinue
if (-not $f) { Log 'not available on this edition of windows.'; return }
if ($f.State -eq 'Enabled') { Log 'already on.'; return }
Log 'turning it on (this can take a few minutes)...'
$r = Enable-WindowsOptionalFeature -Online -FeatureName $name -All -NoRestart
Log $(if ($r.RestartNeeded) { 'done. restart the pc to finish.' } else { 'done.' })
'@ }
        @{ N = 'hyper-v - turn on'; Ask = 'turns on hyper-v. you need to restart the pc after. continue?'
           D = 'run virtual machines. turn it off again in "turn windows features on or off".'; C = '$name = ''Microsoft-Hyper-V-All''' + "`n" + @'
$f = Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction SilentlyContinue
if (-not $f) { Log 'not available on this edition of windows.'; return }
if ($f.State -eq 'Enabled') { Log 'already on.'; return }
Log 'turning it on (this can take a few minutes)...'
$r = Enable-WindowsOptionalFeature -Online -FeatureName $name -All -NoRestart
Log $(if ($r.RestartNeeded) { 'done. restart the pc to finish.' } else { 'done.' })
'@ }
        @{ N = 'linux (wsl) - turn on'; Ask = 'turns on the windows subsystem for linux. you need to restart the pc after. continue?'
           D = 'run linux next to windows. after the restart, install a linux from the microsoft store or with "wsl --install".'; C = @'
foreach ($name in 'Microsoft-Windows-Subsystem-Linux', 'VirtualMachinePlatform') {
    Log "$name :"
$f = Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction SilentlyContinue
if (-not $f) { Log 'not available on this edition of windows.'; return }
if ($f.State -eq 'Enabled') { Log 'already on.'; return }
Log 'turning it on (this can take a few minutes)...'
$r = Enable-WindowsOptionalFeature -Online -FeatureName $name -All -NoRestart
Log $(if ($r.RestartNeeded) { 'done. restart the pc to finish.' } else { 'done.' })
}
'@ }
        @{ N = '.net framework 3.5 - turn on'; Ask = 'downloads and turns on .net framework 3.5 from windows update. continue?'
           D = 'older programs and games need it. downloads from windows update.'; C = '$name = ''NetFx3''' + "`n" + @'
$f = Get-WindowsOptionalFeature -Online -FeatureName $name -ErrorAction SilentlyContinue
if (-not $f) { Log 'not available on this edition of windows.'; return }
if ($f.State -eq 'Enabled') { Log 'already on.'; return }
Log 'turning it on (this can take a few minutes)...'
$r = Enable-WindowsOptionalFeature -Online -FeatureName $name -All -NoRestart
Log $(if ($r.RestartNeeded) { 'done. restart the pc to finish.' } else { 'done.' })
'@ }
    )
    'enterprise policies' = @(
        @{ N = 'telemetry - off completely'; Fit = @('enterprise'); D = 'sets diagnostic data to "security" (off). only enterprise, education and ltsc follow it; pro treats it as basic. undo puts it back.'; C = @'
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 0
Log 'diagnostic data set to security (off).'
'@ }
        @{ N = 'spotlight and tips - off'; Fit = @('enterprise'); D = 'no windows spotlight, no "welcome" tips and no suggestions. these policies only work on enterprise, education and ltsc. undo puts them back.'; C = @'
Set-Reg 'HKCU:\Software\Policies\Microsoft\Windows\CloudContent' 'DisableWindowsSpotlightFeatures' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableSoftLanding' 1
Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent' 'DisableCloudOptimizedContent' 1
Log 'spotlight, tips and suggestions turned off. sign out and in to see it.'
'@ }
    )
}
# Fix cards (fixes and enterprise pages): name, run button and what it does
$FixButtons = New-Object System.Collections.ArrayList; $FixWraps = New-Object System.Collections.ArrayList; $FixSections = New-Object System.Collections.ArrayList
function Add-FixCards($Panel, $Groups) {
foreach ($g in $Groups.Keys) {
    Add-Section $Panel $g
    $grid = New-Object System.Windows.Controls.Primitives.UniformGrid; $grid.Columns = 2; $grid.Margin = '0,0,-12,0'
    [void]$Panel.Children.Add($grid)
    [void]$FixSections.Add(@{ Head = $Panel.Children[$Panel.Children.Count - 2]; Grid = $grid })
    foreach ($f in $Groups[$g]) {
        $wrap = New-Object System.Windows.Controls.StackPanel; $wrap.Margin = '0,0,12,10'
        $box = New-Box
        $head = New-Object System.Windows.Controls.DockPanel; $head.Margin = '16,7,7,7'
        $run = New-Object System.Windows.Controls.Button
        $run.Content = 'run'; $run.Tag = $f; $run.Style = $Style.Run; $run.Margin = '0'
        [System.Windows.Controls.DockPanel]::SetDock($run, 'Right')
        $name = New-Text $f.N 14 '#E1E1E1' 'Bold'; $name.VerticalAlignment = 'Center'
        [void]$head.Children.Add($run); [void]$head.Children.Add($name)
        $box.Child = $head
        [void]$wrap.Children.Add($box)
        Add-Desc $wrap $f.D
        $wrap.Children[$wrap.Children.Count - 1].TextWrapping = 'Wrap'
        [void]$grid.Children.Add($wrap)
        [void]$FixButtons.Add($run); $wrap.Tag = $f; [void]$FixWraps.Add($wrap)
        $run.Add_Click({
            $fx = $this.Tag
            if ($fx.Ask) {
                $ok = [System.Windows.MessageBox]::Show($fx.Ask, $fx.N, 'YesNo', 'Question')
                if ($ok -ne 'Yes') { return }
            }
            $data = $null
            if ($fx.Pick) {
                Add-Type -AssemblyName System.Windows.Forms
                $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
                $dlg.Description = $fx.Pick; $dlg.SelectedPath = [Environment]::GetFolderPath('Desktop')
                if ($dlg.ShowDialog() -ne 'OK') { return }
                $data = $dlg.SelectedPath
            }
            Start-Task $fx.N $fx.C $data
        })
    }
}
}
Add-FixCards $UI.FixesPanel $Fixes
Add-FixCards $UI.EntPanel $Enterprise

# ---------- Navigation ----------
$PageText = @{
    NavInstall = @('install apps', 'pick apps, then hold run: installs what you do not have, updates what you have. the arrow next to a name picks its version.')
    NavTweaks  = @('tweaks', 'tick what you want, then hold the blue button at the top right. point at a name to read what it does.')
    NavCustom  = @('customize', 'the switches show how your pc is set now and change it right away.')
    NavDebloat = @('debloat', 'pick a preset or tick apps, then hold remove. gray apps are not installed.')
    NavPerf    = @('performance', 'the switches show how your pc is set now. pick a preset or change them, then hold apply at the top right.')
    NavFixes   = @('fixes', 'each button runs one fix. open the console to see what happened.')
    NavEnt     = @('enterprise', 'store, winget, basic apps, windows features and policies for enterprise, education and ltsc.')
    NavSettings = @('settings', 'what the toolkit found on this pc, what it shows, and how it installs apps.')
}
$UI.PageSub.Text = $PageText.NavInstall[1]

# ---------- "more" menus and settings: one open at a time, a click outside closes them ----------
$MenuNames = @('MenuCat', 'MenuPick', 'MenuSplit', 'MenuSearch', 'MenuVer', 'MenuLang')
$MenuOpener = @{ MenuCat = 'CatBtn'; MenuPick = 'PickBtn'; MenuSplit = 'SplitOpener'; MenuSearch = 'SearchWrap'; MenuVer = 'VerOpener'; MenuLang = 'LangBtn' }
function Close-Menus { foreach ($m in $MenuNames) { $UI[$m].Visibility = 'Collapsed' } }
function Show-Menu([string]$Name) {
    $open = $UI[$Name].Visibility -eq 'Visible'
    Close-Menus
    if ($open) { return }
    if ($Name -ne 'MenuSettings') {
        $btn = $UI[$MenuOpener[$Name]]
        $pt = $btn.TranslatePoint((New-Object System.Windows.Point 0, ($btn.ActualHeight + 4)), $UI.Menus)
        $x = $pt.X; $mw = $UI[$Name].Width
        if ($x + $mw -gt $UI.Menus.ActualWidth - 8) { $x = $pt.X + $btn.ActualWidth - $mw }
        $UI[$Name].Margin = "$([int]$x),$([int]$pt.Y),0,0"
    }
    $UI[$Name].Visibility = 'Visible'
}
# the gear opens the settings page; pressing it again goes back to the page you were on
$UI.SettingsBtn.Add_Click({
    if ($UI.NavSettings.IsChecked) { $UI[$script:LastNav].IsChecked = $true } else { $UI.NavSettings.IsChecked = $true }
})
$script:LastNav = 'NavInstall'
$UI.CatBtn.Add_Click({ Show-Menu 'MenuCat' })
$UI.PickBtn.Add_Click({ Show-Menu 'MenuPick' })
$Window.Add_PreviewMouseLeftButtonDown({
    foreach ($m in $MenuNames) {
        $box = $UI[$m]
        if ($box.Visibility -ne 'Visible' -or $box.IsMouseOver) { continue }
        $btn = $UI[$MenuOpener[$m]]
        if (-not $btn.IsMouseOver) { $box.Visibility = 'Collapsed' }
    }
})
$Window.Add_PreviewKeyDown({ if ($_.Key -eq 'Escape' -and ($MenuNames | Where-Object { $UI[$_].Visibility -eq 'Visible' })) { Close-Menus } })
# a plain menu row closes the menu after it runs (hold buttons and switches keep it open)
foreach ($m in $MenuNames) {
    $UI[$m].AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{
        param($s, $e)
        if ($e.OriginalSource -is [System.Windows.Controls.Button] -and $e.OriginalSource.Style -eq $Window.FindResource('MenuItem')) { Close-Menus }
    })
}
$Pages = [ordered]@{ NavInstall = 'Install'; NavTweaks = 'Tweaks'; NavCustom = 'Custom'; NavDebloat = 'Debloat'; NavPerf = 'Perf'; NavFixes = 'Fixes'; NavEnt = 'Ent'; NavSettings = 'Settings' }
foreach ($nav in $Pages.Keys) {
    $UI[$nav].Add_Checked({
        foreach ($n in $Pages.Keys) {
            $v = if ($UI[$n].IsChecked) { 'Visible' } else { 'Collapsed' }
            $UI["Page$($Pages[$n])"].Visibility = $v; $UI["Act$($Pages[$n])"].Visibility = $v; $UI["Tool$($Pages[$n])"].Visibility = $v
            if ($UI[$n].IsChecked) { $UI.PageTitle.Text = $PageText[$n][0]; $UI.PageSub.Text = $PageText[$n][1]; if ($n -ne 'NavSettings') { $script:LastNav = $n } }
        }
        Close-Menus
    })
}

# =====================================================================
#  BACKGROUND TASKS (window stays responsive)
# =====================================================================
$OldTasks = New-Object System.Collections.ArrayList
$Sync = [hashtable]::Synchronized(@{ Busy = $false; Cancelled = $false; PS = $null; RS = $null; OnDone = $null; Installed = $null; Queue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]' })
$SideHolds = @()
$ActionButtons = @($UI.DbInstall, $UI.DbJunk, $UI.UndoAll, $UI.AppsGo, $UI.AppsRemove, $UI.AppsUpgrade, $UI.AppsShowInst, $UI.TweaksGo, $UI.DbGo, $UI.PerfGo) + @($FixButtons)

# ---------- console (hidden until opened) ----------
function Show-Console([bool]$On = $true) {
    $UI.LogBox.Visibility = if ($On) { 'Visible' } else { 'Collapsed' }
    if ($On) { $UI.ConsoleDot.Visibility = 'Collapsed'; $UI.Log.ScrollToEnd() }
}
$UI.ConsoleBtn.Add_Click({ Show-Console ($UI.LogBox.Visibility -ne 'Visible') })
$UI.LogHide.Add_Click({ Show-Console $false })
$UI.LogSize.Add_Click({
    if ($UI.LogSize.Content -eq 'bigger') {
        $UI.LogBox.Width = [double]::NaN; $UI.LogBox.HorizontalAlignment = 'Stretch'; $UI.LogBox.Height = [Math]::Max(320, $UI.LogBox.Parent.ActualHeight * 0.75)   # fills the page area, buttons stay in view
        $UI.Log.FontSize = 13.5; $UI.LogSize.Content = 'smaller'
    } else {
        $UI.LogBox.Width = 560; $UI.LogBox.HorizontalAlignment = 'Left'; $UI.LogBox.Height = 320; $UI.Log.FontSize = 12; $UI.LogSize.Content = 'bigger'
    }
    $UI.Log.ScrollToEnd()
})

# ---------- progress in the status bar ----------
$ProgWidth = 300
$ProgMode = 'off'      # off / moving (no count yet) / count
function Set-Progress([int]$I, [int]$N) {
    if ($N -le 0) { return }
    $script:ProgMode = 'count'
    $UI.ProgFill.Margin = '0'; $UI.ProgFill.Width = $ProgWidth * [Math]::Min(1.0, [Math]::Max(0.0, [double]($I - 1) / $N))
    $UI.ProgText.Text = "$I / $N"
}

function Write-Log([string]$Text) {
    # color by what the line says: red = failed, green = done, orange = needs attention, blue = a step or a heading
    $c = switch -Regex ($Text) {
        '(?i)\bfail|error|could not|can not|cannot|not allowed|denied|missing' { '#FF6B78'; break }
        '(?i)^\s*-{3}|^\s*\(\d+/\d+\)|^undo:|^this pc:' { '#8FB0FF'; break }
        '(?i)warn|caution|restart|reboot|wait for|skipp|cancel|hold the|press and hold|nothing (changed|selected|to)' { '#F5A524'; break }
        '(?i)^\s*ok\b|\bdone\b|installed|removed|uninstalled|upgraded|finished|put back|cleared|created|works\b|restarted|applied|undone' { '#4ADE80'; break }
        default { '#C9C9C9' }
    }
    $p = New-Object System.Windows.Documents.Paragraph; $p.Margin = '0,0,0,2'
    $time = New-Object System.Windows.Documents.Run "$(Get-Date -Format 'HH:mm:ss')  "; $time.Foreground = $Brush.ConvertFromString('#5A5A5A')
    $msg = [TkLook]::Run($Text); $msg.Foreground = $Brush.ConvertFromString($c)
    if ($Text -match '^\s*-{3}') { $msg.FontWeight = 'Bold' }
    $p.Inlines.Add($time); $p.Inlines.Add($msg)
    $blocks = $UI.Log.Document.Blocks
    $blocks.Add($p)
    while ($blocks.Count -gt 3000) { [void]$blocks.Remove($blocks.FirstBlock) }
    $UI.Log.ScrollToEnd()
    if ($UI.LogBox.Visibility -ne 'Visible') { $UI.ConsoleDot.Visibility = 'Visible' }
    # "(3/8) name..." lines move the progress bar and show in the status bar
    if ($Sync.Busy -and $Text -match '^\((\d+)/(\d+)\)\s*(.*)$') {
        Set-Progress ([int]$Matches[1]) ([int]$Matches[2])
        $UI.StatusText.Text = "$($Sync.Title): $($Matches[3])"
    }
}

$Helpers = $RegHelpers + "`n" + @'
function Log($m) { $Sync.Queue.Enqueue([string]$m) }
function Progress($i, $n) { $Sync.Queue.Enqueue("__P__ $i $n") }
'@
function Start-Task([string]$Title, [string]$Code, $Data) {
    if ($Sync.Busy) { Write-Log 'wait for the current task to finish.'; return }
    $Sync.Busy = $true
    $ActionButtons | ForEach-Object { $_.IsEnabled = $false }; foreach ($x in $SideHolds) { $x.Visibility = 'Collapsed' }
    $UI.StatusText.Text = "working: $Title"
    $Sync.Title = $Title
    $script:ProgMode = 'moving'; $UI.ProgBox.Visibility = 'Visible'; $UI.ProgText.Text = ''
    $UI.ProgFill.Width = 70; $UI.ProgFill.Margin = '0'
    Write-Log "--- $Title ---"
    $rs = [runspacefactory]::CreateRunspace(); $rs.ApartmentState = 'STA'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('Sync', $Sync)
    $rs.SessionStateProxy.SetVariable('Data', $Data)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $full = $Helpers + "`ntry {`n" + $Code + "`n} catch { Log ('ERROR: ' + `$_.Exception.Message) } finally { Log '__DONE__' }"
    [void]$ps.AddScript($full)
    $Sync.PS = $ps; $Sync.RS = $rs; $Sync.Cancelled = $false
    $UI.TaskCancel.Visibility = 'Visible'; $UI.TaskCancel.IsEnabled = $true
    [void]$ps.BeginInvoke()
}

# Cancel: stops the programs the task started (winget, dism, ...), then the task itself.
# Steps that already finished stay done.
$UI.TaskCancel.Add_Click({
    if (-not $Sync.Busy) { return }
    $ok = [System.Windows.MessageBox]::Show("stop the running task?`n`nsteps that already finished stay done. an app that is half installed may need to be installed again.", 'cancel', 'YesNo', 'Question')
    if ($ok -ne 'Yes' -or -not $Sync.Busy) { return }
    $UI.TaskCancel.IsEnabled = $false
    $Sync.Cancelled = $true
    Write-Log 'cancelling...'
    # stop the task first (so it does not go on to its next step), then end the programs it is waiting on
    $kids = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $PID" -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'conhost.exe' })
    [void]$Sync.PS.BeginStop($null, $null)
    Start-Sleep -Milliseconds 300
    foreach ($k in $kids) { & taskkill.exe /T /F /PID $k.ProcessId 2>&1 | Out-Null }
})

function Complete-Task {
    $Sync.Busy = $false
    $ActionButtons | ForEach-Object { $_.IsEnabled = $true }; foreach ($x in $SideHolds) { $x.Visibility = 'Visible' }
    $UI.TaskCancel.Visibility = 'Collapsed'
    $script:ProgMode = 'off'; $UI.ProgBox.Visibility = 'Collapsed'; $UI.ProgText.Text = ''
    $UI.StatusText.Text = if ($Sync.Cancelled) { "cancelled: $($Sync.Title)" } else { "done: $($Sync.Title)" }
    Write-Log $(if ($Sync.Cancelled) { 'cancelled.' } else { 'finished.' })
    if (-not $Sync.Cancelled -and $Sync.OnDone -eq 'installed' -and $Sync.Installed) {
        $script:Installed = $Sync.Installed; Set-InstalledMarks
        if (-not $script:QuietScan) { $script:AppView = 'installed'; $UI.AppsShowInst.Content = 'show all apps'; Update-AppCount; Update-AppFilter }
    }
    $script:QuietScan = $false
    # apps were installed or removed: check again what is installed when update / uninstall is picked
    if ($script:AppsDirty -and $Sync.OnDone -ne 'installed') { $script:AppsDirty = $false; $script:Installed = $null; Start-QuietScan }
    if ($Sync.OnDone -eq 'undo') { Update-Switches }
    if ($Sync.OnDone -eq 'debloat') {
        Update-HavePkgs
        foreach ($c in $DbChecks) { $c.Tag.Job.Installed = Test-DbInstalled $c.Tag.Job; Set-DbLook $c }
    }
    $Sync.OnDone = $null
    Update-UndoCount
    $ps = $Sync.PS; $rs = $Sync.RS; $Sync.PS = $null; $Sync.RS = $null
    # cleaned up by the timer once it has really ended (the last message can come a moment before that)
    if ($ps) { [void]$OldTasks.Add(@{ PS = $ps; RS = $rs }) }
    if ($Sync.Cancelled) { if ($RunQueue.Count) { Write-Log 'the rest of "run all" was skipped.' }; $RunQueue.Clear() } else { Invoke-RunNext }
}

$Timer = New-Object System.Windows.Threading.DispatcherTimer
$Timer.Interval = [TimeSpan]::FromMilliseconds(200)
$Timer.Add_Tick({
    $line = $null
    while ($Sync.Queue.TryDequeue([ref]$line)) {
        if ($line -eq '__DONE__') { if ($Sync.Busy) { Complete-Task } }
        elseif ($line -like '__P__ *') { $p = $line.Split(' '); Set-Progress ([int]$p[1]) ([int]$p[2]) }
        else { Write-Log $line }
    }
    # no count yet: a block slides along the bar
    if ($ProgMode -eq 'moving') {
        $x = $UI.ProgFill.Margin.Left + 14; if ($x -gt $ProgWidth) { $x = -70 }
        $UI.ProgFill.Margin = "$x,0,0,0"
    }
    # a stopped task may end without its last message
    if ($Sync.Busy -and $Sync.PS -and "$($Sync.PS.InvocationStateInfo.State)" -in 'Stopped', 'Failed', 'Completed') { Complete-Task }
    foreach ($o in @($OldTasks)) {
        if ("$($o.PS.InvocationStateInfo.State)" -ne 'Running' -and "$($o.PS.InvocationStateInfo.State)" -ne 'Stopping') {
            try { $o.PS.Dispose(); $o.RS.Dispose() } catch {}; $OldTasks.Remove($o)
        }
    }
})
$Timer.Start()

# =====================================================================
#  ACTIONS
# =====================================================================
$UI.AppsNone.Add_Click({ foreach ($s in $AppLeaves) { $s.IsChecked = $false }; Update-AppCount; Update-AppFilter })
$UI.AppsCollapse.Add_Click({ foreach ($s in $AppSections) { $s.Collapsed = $true }; Update-AppFilter })
$UI.AppsExpand.Add_Click({ foreach ($s in $AppSections) { $s.Collapsed = $false }; Update-AppFilter })
$UI.AppsShowSel.Add_Click({
    $script:AppView = if ($AppView -eq 'selected') { 'all' } else { 'selected' }
    $UI.AppsShowInst.Content = 'show installed apps'
    Update-AppCount; Update-AppFilter
})
# What is installed: winget (package ids, versions, newer versions) and chocolatey.
$ScanCode = @'
$w = @()
# versions (and newer versions) from "winget list". The table is read by where each column
# starts in its header, so it works in any windows language.
$ver = @{}; $names = @{}
if (Get-Command winget -ErrorAction SilentlyContinue) {
    $lines = @(& winget list --accept-source-agreements --disable-interactivity 2>$null | ForEach-Object { ("$_" -split "`r")[-1] })
    $dash = -1; for ($k = 0; $k -lt $lines.Count; $k++) { if ($lines[$k] -match '^-{10,}\s*$') { $dash = $k; break } }
    if ($dash -gt 0) {
        $st = @([regex]::Matches($lines[$dash - 1], '\S+') | ForEach-Object { $_.Index })
        function Get-Col([string]$L, [int]$I) {
            if ($I -ge $st.Count -or $L.Length -le $st[$I]) { return '' }
            $end = if ($I + 1 -lt $st.Count) { [Math]::Min($st[$I + 1], $L.Length) } else { $L.Length }
            $L.Substring($st[$I], $end - $st[$I]).Trim()
        }
        $hasAvail = $st.Count -ge 5
        foreach ($l in $lines[($dash + 1)..($lines.Count - 1)]) {
            if (-not $l.Trim() -or $st.Count -lt 3) { continue }
            $id = Get-Col $l 1; if (-not $id) { continue }
            $v = @((Get-Col $l 2), $(if ($hasAvail) { Get-Col $l 3 } else { '' }))
            if ($id -match '^(ARP|MSIX)\\') { $names[((Get-Col $l 0) -replace '^microsoft ', '').ToLower()] = @($v[0], $v[1], $id) }
            else { $ver[$id.ToLower()] = $v; $w += $id }
        }
    }
}
$c = @()
if (Get-Command choco -ErrorAction SilentlyContinue) {
    foreach ($r in @(& choco list -r 2>$null)) { $p = "$r" -split '\|'; if ($p[0]) { $c += $p[0]; $ver["c:$($p[0].ToLower())"] = @($p[1], '') } }
}
$Sync.Installed = @{ W = $w; C = $c; V = $ver; Names = $names }
Log "winget knows $($w.Count) installed apps$(if ($c.Count) { ", chocolatey $($c.Count)" })."
'@
$UI.AppsShowInst.Add_Click({
    if ($AppView -eq 'installed') {
        $script:AppView = 'all'; $UI.AppsShowInst.Content = 'show installed apps'; Update-AppCount; Update-AppFilter; return
    }
    # The list comes from winget (and chocolatey if it is there). It takes a few seconds.
    if ($Sync.Busy) { Write-Log 'wait for the current task to finish.'; return }
    $Sync.OnDone = 'installed'
    Start-Task 'finding installed apps' $ScanCode $null
})

# Install / uninstall / upgrade, with winget or chocolatey.
function Get-PmData([string]$Mode, $Apps) {
    $pm = if ($UI.PmChoco.IsChecked) { 'choco' } else { 'winget' }
    $getChoco = $false
    if ($pm -eq 'choco' -and -not (Get-Command choco -ErrorAction SilentlyContinue)) {
        $ok = [System.Windows.MessageBox]::Show("chocolatey is not installed.`n`ninstall it now from community.chocolatey.org?", 'chocolatey', 'YesNo', 'Question')
        if ($ok -ne 'Yes') { return $null }
        $getChoco = $true
    }
    @{ Mode = $Mode; PM = $pm; Apps = @($Apps); GetChoco = $getChoco }
}
$PmCode = @'
function Invoke-Winget([string[]]$A) { $o = & winget @A --accept-source-agreements --disable-interactivity 2>&1 | Out-String; @{ Code = $LASTEXITCODE; Out = $o } }
function Get-LastLine($o) { ($o -split "`r?`n" | Where-Object { $_ -match '\w' -and $_ -notmatch '[\u2580-\u259F]' } | Select-Object -Last 1) }
if ($Data.GetChoco) {
    Log 'installing chocolatey...'
    Set-ExecutionPolicy Bypass -Scope Process -Force
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072
    Invoke-Expression ((New-Object Net.WebClient).DownloadString('https://community.chocolatey.org/install.ps1')) | Out-Null
    $env:Path += ";$env:ProgramData\chocolatey\bin"
}
$hasChoco = [bool](Get-Command choco -ErrorAction SilentlyContinue)
$hasWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
if ($Data.PM -eq 'choco' -and -not $hasChoco) { Log 'chocolatey is missing.'; return }
if ($Data.PM -eq 'winget' -and -not $hasWinget) { Log 'winget is missing. run "repair winget" on the fixes page.'; return }

$i = 0
foreach ($a in $Data.Apps) {
    $i++
    Log "($i/$($Data.Apps.Count)) $($a.N)..."
    if ($a.U) {
        if ($Data.Mode -eq 'remove') { Log '    not installed by the toolkit: remove it in settings > apps.' }
        elseif ($Data.Mode -eq 'upgrade') { Log '    no package for this one: it updates itself, or get the new version from its website.' }
        else { Start-Process $a.U; Log "    no package for this one. opened the official download page: $($a.U)" }
        continue
    }
    $src = if ($a.S) { @('--source', $a.S) } else { @() }
    $useChoco = $Data.PM -eq 'choco' -and $a.C
    if ($Data.PM -eq 'choco' -and -not $a.C) { Log '    not on chocolatey, using winget' }
    if ($useChoco) {
        $verb = if ($Data.Mode -eq 'remove') { 'uninstall' } else { 'upgrade' }   # choco upgrade installs it if it is missing
        $extra = if ($Data.Mode -eq 'upgrade') { @('--fail-on-not-installed') } else { @() }
        $o = & choco $verb $a.C -y --no-progress @extra 2>&1 | Out-String
        if ($LASTEXITCODE -eq 0) { Log "    done" }
        elseif ($Data.Mode -eq 'upgrade' -and $o -match 'not installed') { Log '    not installed: use "hold to install" for it.' }
        else { Log "    FAILED (code $LASTEXITCODE) $(Get-LastLine $o)" }
        continue
    }
    if ($Data.Mode -eq 'remove') {
        $r = Invoke-Winget (@('uninstall', '--id', $a.Id, '--exact', '--silent') + $src)
        if ($r.Code -ne 0 -and $r.Out -match 'No installed package' -and $a.LocalId) {
            # installed another way (not from the winget source): use the id windows lists it under
            $r = Invoke-Winget @('uninstall', '--id', $a.LocalId, '--exact', '--silent')
        }
        if ($r.Code -eq 0) { Log '    uninstalled' }
        elseif ($r.Out -match 'No installed package') { Log '    not installed' }
        else { Log "    FAILED (code $($r.Code)) $(Get-LastLine $r.Out)" }
        continue
    }
    if ($Data.Mode -eq 'upgrade') {
        $u = Invoke-Winget (@('upgrade', '--id', $a.Id, '--exact', '--silent', '--accept-package-agreements', '--include-unknown') + $src)
        if ($u.Out -match 'No installed package') { Log '    not installed: use "hold to install" for it.' }
        elseif ($u.Out -match 'No available upgrade|No applicable upgrade|No newer package') { Log '    already up to date' }
        elseif ($u.Code -eq 0) { Log '    updated' }
        else { Log "    FAILED (code $($u.Code)) $(Get-LastLine $u.Out)" }
        continue
    }
    $r = Invoke-Winget (@('install', '--id', $a.Id, '--exact', '--silent', '--accept-package-agreements') + $src)
    if ($r.Code -eq 0) { Log '    installed'; continue }
    if ($r.Out -match 'already installed|No available upgrade|No newer package') {
        $u = Invoke-Winget (@('upgrade', '--id', $a.Id, '--exact', '--silent', '--accept-package-agreements') + $src)
        if ($u.Code -eq 0) { Log '    already installed: updated to the newest version' } else { Log '    already installed and up to date' }
        continue
    }
    Log "    FAILED (code $($r.Code)) $(Get-LastLine $r.Out)"
}
'@

$UI.AppsGo.Add_Click({
    $sel = @($AppLeaves | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag.Job })
    if (-not $sel.Count) { Write-Log 'no apps selected.'; return }
    $port = @($sel | Where-Object { $_.Portable -and $Portable[$_.N] })
    $pm = @($sel | Where-Object { -not ($_.Portable -and $Portable[$_.N]) })
    $d = $null
    if ($pm.Count) { $d = Get-PmData 'install' $pm; if (-not $d) { return } }
    if ($script:AppsBreak) { Write-Log "$($script:AppsBreak): $(($sel | ForEach-Object { $_.N }) -join ', ')" }
    $script:AppsDirty = $true; $Sync.OnDone = $null
    $code = ''
    if ($pm.Count) { $code += "& {`n`$Data = `$All.Pm`n" + $PmCode + "`n}`n" }
    if ($port.Count) { $code += "& {`n`$Data = `$All.Port`n" + $PortableCode + "`n}`n" }
    $all = @{ Pm = $d; Port = @{ Apps = @($port | ForEach-Object { @{ N = $_.N; P = $Portable[$_.N] } }); Root = $PortableRoot } }
    $title = (@($(if ($pm.Count) { "installing / updating $($pm.Count) apps with $($d.PM)" }), $(if ($port.Count) { "getting $($port.Count) portable" })) | Where-Object { $_ }) -join ', '
    Start-Task $title ("`$All = `$Data`n" + $code) $all
})
$UI.AppsPortable.Add_Click({
    $sel = @($AppLeaves | Where-Object { $_.IsChecked -and $Portable[$_.Tag.Job.N] } | ForEach-Object { @{ N = $_.Tag.Job.N; P = $Portable[$_.Tag.Job.N] } })
    if (-not $sel.Count) { Write-Log 'no apps with a portable version selected.'; return }
    Start-Task "getting $($sel.Count) portable apps" $PortableCode @{ Apps = $sel; Root = $PortableRoot }
})
$UI.AppsRemove.Add_Click({
    $sel = @($AppLeaves | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag.Job })
    if (-not $sel.Count) { Write-Log 'no apps selected.'; return }
    Write-Log "uninstalling: $(($sel | ForEach-Object { $_.N }) -join ', ')"
    $d = Get-PmData 'remove' $sel; if ($d) { $script:AppsDirty = $true; $Sync.OnDone = $null; Start-Task "uninstalling $($sel.Count) apps with $($d.PM)" $PmCode $d }
})
$UI.AppsUpgrade.Add_Click({
    $sel = @($AppLeaves | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag.Job })
    if (-not $sel.Count) { Write-Log 'no apps selected.'; return }
    $d = Get-PmData 'upgrade' $sel; if ($d) { $script:AppsDirty = $true; $Sync.OnDone = $null; Start-Task "updating $($sel.Count) apps with $($d.PM)" $PmCode $d }
})
$UI.TweaksNone.Add_Click({ foreach ($c in $TweakChecks) { $c.IsChecked = $false } })
$UI.TweaksRec.Add_Click({ foreach ($c in $TweakChecks) { $c.IsChecked = [bool]$c.Tag.Job.Rec -and $c.Visibility -eq 'Visible' } })
$UI.ExplorerRestart.Add_Click({ Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue; Write-Log 'explorer restarted.' })

$UI.TweaksGo.Add_Click({
    $sel = @($TweakChecks | Where-Object { $_.IsChecked } | ForEach-Object { @{ N = $_.Tag.Job.L; C = $_.Tag.Job.C; X = [bool]$_.Tag.Job.X } })
    if (-not $sel.Count) { Write-Log 'nothing selected.'; return }
    Start-Task "running $($sel.Count) tweaks" @'
$explorer = $false; $i = 0
foreach ($t in $Data) {
    $i++; Progress $i $Data.Count
    try { $global:TkSrc = $t.N; & ([scriptblock]::Create($t.C)); Log "ok    $($t.N)"; if ($t.X) { $explorer = $true } }
    catch { Log "FAIL  $($t.N): $($_.Exception.Message)" }
}
if ($explorer) { Log 'restarting the taskbar...'; Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue }
'@ $sel
})

# Removes apps (and with -Junk also stops windows installing them again).
function Invoke-Debloat($Sel, [bool]$Junk) {
    if ($Sync.Busy) { Write-Log 'wait for the current task to finish.'; return }
    $jobs = New-Object System.Collections.ArrayList
    $tw = $Essential['essential tweaks']
    if ($UI.DbRestore.IsChecked) { [void]$jobs.Add(@{ N = 'restore point'; C = ($tw | Where-Object { $_.N -eq 'restore point - create' }).C }) }
    foreach ($a in $Sel) { [void]$jobs.Add(@{ N = "$($a.N) - remove"; C = $(if ($a.OneDrive) { $OneDriveCode } else { New-RemoveCode @($a.P) }) }) }
    if ($Junk) { foreach ($n in 'ads and suggestions - disable', 'setup nags - disable') { [void]$jobs.Add(@{ N = $n; C = ($tw | Where-Object { $_.N -eq $n }).C }) } }
    $Sync.OnDone = 'debloat'
    Start-Task $(if ($Junk) { 'removing windows junk' } else { "removing $(@($Sel).Count) apps" }) @'
$i = 0
foreach ($t in $Data) {
    $i++; Progress $i $Data.Count
    try { $global:TkSrc = $t.N; & ([scriptblock]::Create($t.C)); Log "ok    $($t.N)" }
    catch { Log "FAIL  $($t.N): $($_.Exception.Message)" }
}
'@ @($jobs)
}
$UI.DbGo.Add_Click({
    $sel = @($DbChecks | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag.Job })
    if (-not $sel.Count) { Write-Log 'no apps selected.'; return }
    Write-Log "removing: $(($sel | ForEach-Object { $_.N }) -join ', ')"
    $junk = [bool]@($sel | Where-Object { $_.Rec }).Count
    if ($junk) { Write-Log 'junk apps selected: also stopping windows from installing them again.' }
    Invoke-Debloat $sel $junk
})
$UI.DbJunk.Add_Click({
    $checks = @($DbChecks | Where-Object { $_.Tag.Job.Rec -and $_.Tag.Job.Installed })
    foreach ($c in $DbChecks) { $c.IsChecked = $checks -contains $c }
    Update-DbCount
    $names = ($checks | ForEach-Object { $_.Tag.Job.N }) -join ', '
    Write-Log $(if ($checks.Count) { "removing windows junk: $names" } else { 'no junk apps installed. stopping windows from installing them again.' })
    Invoke-Debloat @($checks | ForEach-Object { $_.Tag.Job }) $true
})
$UI.DbInstall.Add_Click({
    $sel = @($DbChecks | Where-Object { $_.IsChecked } | ForEach-Object { $_.Tag.Job })
    if (-not $sel.Count) { Write-Log 'no apps selected.'; return }
    if ($Sync.Busy) { Write-Log 'wait for the current task to finish.'; return }
    $data = @($sel | ForEach-Object {
        if ($_.OneDrive) { @{ N = $_.N; Id = 'Microsoft.OneDrive'; Src = 'winget' } }
        elseif ($_.S) { @{ N = $_.N; Id = $_.S; Src = 'msstore' } }
        else { @{ N = $_.N } }
    })
    $Sync.OnDone = 'debloat'
    Start-Task "installing $($data.Count) apps from the microsoft store" @'
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { Log 'winget is missing. run "repair winget" on the fixes page.'; return }
$i = 0
foreach ($a in $Data) {
    $i++; Log "($i/$($Data.Count)) $($a.N)..."
    if (-not $a.Id) { Log '    microsoft no longer offers this app in the store.'; continue }
    $o = & winget install --id $a.Id --exact --source $a.Src --silent --accept-package-agreements --accept-source-agreements --disable-interactivity 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { Log '    installed' }
    elseif ($o -match 'already installed|No available upgrade|No newer') { Log '    already installed' }
    else { Log "    FAILED (code $LASTEXITCODE)" }
}
'@ $data
})# Performance: quick registry and system calls, so it runs here instead of in the background.
$UI.PerfUndo.Add_Click({
    foreach ($p in $PerfItems) { Set-PerfValue $p $p.Cur }
    foreach ($b in $UI.PresetBar.Children) { $b.IsChecked = $false }
    Update-PerfCount
})
$UI.PerfGo.Add_Click({
    $changes = Get-PerfChanges
    if (-not $changes.Count) { Write-Log 'nothing changed.'; return }
    Write-Log "--- applying $($changes.Count) performance changes ---"
    $explorer = $false; $restart = @()
    foreach ($p in $changes) {
        $v = Get-PerfValue $p
        $global:TkSrc = $p.Item.N
        try {
            switch ($p.Kind) {
                'vfx'    { Set-VfxOn $p.Item $v; if ($p.Item.Reg) { $explorer = $true }; $txt = if ($v) { 'on' } else { 'off' } }
                'seg'    { if ($v -lt 0) { continue }; & $p.Item.Set $v; $txt = $p.Item.Opts[$v] }
                'toggle' { & $p.Item.Set $v $p.Item; if ($p.Item.Restart) { $restart += $p.Item.N }; $txt = if ($v) { 'on' } else { 'off' } }
            }
            $p.Cur = $v
            Write-Log "ok    $($p.Item.N): $txt"
        } catch { Write-Log "FAIL  $($p.Item.N): $($_.Exception.Message)" }
    }
    # Tell windows the effects were set by hand, like "custom" in the old window.
    if (@($changes | Where-Object { $_.Kind -eq 'vfx' }).Count) { Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' VisualFXSetting 3 }
    [TkWin]::Broadcast($null); [TkWin]::Broadcast('ImmersiveColorSet')
    if ($explorer) { Write-Log 'restarting the taskbar...'; Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue }
    if ($restart) { Write-Log "restart the pc for these to change: $($restart -join ', ')." }
    $global:TkSrc = $null
    Update-PerfCount
})

# ---------- undo ----------
function Update-UndoCount {
    $n = (Get-Journal).Count
    $txt = if ($n) { "$n saved" } else { 'nothing to undo' }
    $tip = if ($n) { "puts back $n settings (tweaks, switches, performance) to how they were before the toolkit. all pages, not just this one. press and hold for 2 seconds." } else { 'nothing changed by the toolkit yet.' }
    $UI.UndoCount.Text = if ($n) { "$n changes saved" } else { 'no changes yet' }
    if ($UI.ChangesBox.Visibility -eq 'Visible') { Update-ChangesList }
    $UI.UndoAll.ToolTip = $tip
}
# Reads every switch again, so the pages show the pc as it is now.
function Update-Switches {
    foreach ($c in $PrefChecks) { try { $c.IsChecked = [bool](& $c.Tag.Get) } catch {} }
    foreach ($p in $PerfItems) {
        $v = try { switch ($p.Kind) { 'vfx' { [bool](Get-VfxOn $p.Item) } 'seg' { [int](& $p.Item.Get) } default { [bool](& $p.Item.Get $p.Item) } } } catch { $p.Cur }
        $p.Cur = $v; Set-PerfValue $p $v
    }
    Update-PerfCount
}
function Get-JournalLabel($e) {
    switch ($e.Kind) {
        'reg'  { "$($e.Path -replace '^HK(LM|CU):\\(SOFTWARE|Software|SYSTEM)\\', '')\$($e.Name)" }
        'svc'  { "service $($e.Name)" }
        'appx' { "app $($e.N)" }
        default { "$($e.N)" }
    }
}
# The list of changes, grouped by the tweak / switch / setting that made them. Changes saved
# before the toolkit kept names are listed by what they touched.
function Get-JournalWhat($e) {
    switch ($e.Kind) {
        'reg'  { "$($e.Name)  ($(($e.Path -split '\\')[-1]))" }
        'svc'  { "service: $($e.Name)" }
        'appx' { "removed app: $($e.N)" }
        'vfx'  { "visual effect: $($e.N)" }
        'pwr'  { "power: $($e.N)" }
        'usb'  { "usb: $($e.N)" }
        default { "$($e.N)" }
    }
}
# For changes saved before names were kept: find the tweak, switch or setting whose code
# mentions the same registry value (only when exactly one does).
function Find-ChangeSource($e) {
    if ($e.Kind -ne 'reg' -or "$($e.Name)".Length -lt 6) { return $null }
    if (-not $script:SrcIndex) {
        $script:SrcIndex = New-Object System.Collections.ArrayList
        foreach ($c in $TweakChecks) { [void]$script:SrcIndex.Add(@($c.Tag.Job.N, "$($c.Tag.Job.C)")) }
        foreach ($c in $PrefChecks) { [void]$script:SrcIndex.Add(@($c.Tag.N, "$($c.Tag.On) $($c.Tag.Off)")) }
        foreach ($p in $PerfItems) { [void]$script:SrcIndex.Add(@($p.Item.N, "$($p.Item.Set) $($p.Item.On) $($p.Item.Off)")) }
    }
    $rx = "\b$([regex]::Escape($e.Name))\b"
    $hits = @($script:SrcIndex | Where-Object { $_[1] -match $rx })
    if ($hits.Count -eq 1) { return $hits[0][0] }
    $leaf = ($e.Path -split '\\')[-1]
    $hits = @($hits | Where-Object { $_[1] -match [regex]::Escape($leaf) })
    if ($hits.Count -eq 1) { return $hits[0][0] }
    $null
}
function Update-ChangesList {
    $l = $UI.ChangesList; $l.Children.Clear()
    $j = Get-Journal
    if (-not $j.Count) { $e = New-Text 'nothing changed yet.' 13 '#8A8A8A'; $e.Margin = '0,6'; [void]$l.Children.Add($e); return }
    $groups = [ordered]@{}
    foreach ($k in $j.Keys) {
        $e = $j[$k]
        $src = if ($e.Src) { "$($e.Src)" } else { Find-ChangeSource $e }
        $g = if ($src) { $src } elseif ($e.Kind -eq 'appx') { 'removed apps' } else { 'other changes' }
        if (-not $groups.Contains($g)) { $groups[$g] = New-Object System.Collections.ArrayList }
        [void]$groups[$g].Add($e)
    }
    # named groups first (newest first), the unnamed ones at the end
    $names = @($groups.Keys | Where-Object { $_ -notin 'removed apps', 'other changes' } | Sort-Object { @($groups[$_])[-1].Time } -Descending) + @($groups.Keys | Where-Object { $_ -in 'removed apps', 'other changes' })
    foreach ($g in $names) {
        $items = @($groups[$g])
        $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = '0,8,0,2'
        $tm = New-Text "$(($items[-1].Time -split ' ')[0])" 12 '#6E6E6E'; [System.Windows.Controls.DockPanel]::SetDock($tm, 'Right')
        $nm = New-Text $g 13.5 '#FFFFFF' 'Bold'; $nm.TextTrimming = 'CharacterEllipsis'
        [void]$row.Children.Add($tm); [void]$row.Children.Add($nm)
        [void]$l.Children.Add($row)
        $what = @($items | ForEach-Object { Get-JournalWhat $_ })
        $show = @($what | Select-Object -First 6)
        $d = New-Text (($show -join "`n") + $(if ($what.Count -gt 6) { "`n+ $($what.Count - 6) more" } else { '' })) 12 '#8A8A8A'
        $d.Margin = '0,2,0,4'; $d.TextWrapping = 'Wrap'
        [void]$l.Children.Add($d)
    }
    $note = New-Text 'hold "undo all" to put everything back. removed apps come back from debloat > reinstall.' 12 '#6E6E6E'
    $note.TextWrapping = 'Wrap'; $note.Margin = '0,10,0,2'; [void]$l.Children.Add($note)
}
$UI.UndoList.Add_Click({
    $open = $UI.ChangesBox.Visibility -ne 'Visible'
    if ($open) { Update-ChangesList }
    $UI.ChangesBox.Visibility = if ($open) { 'Visible' } else { 'Collapsed' }
    if ($open) { $UI.ChangesBox.Dispatcher.BeginInvoke([Action]{ $UI.ChangesBox.BringIntoView() }, [System.Windows.Threading.DispatcherPriority]::Background) | Out-Null }
    $UI.UndoList.Content = if ($open) { 'hide' } else { 'show' }
})
function Invoke-UndoAll {
    if ($Sync.Busy) { Write-Log 'wait for the current task to finish.'; return }
    $j = Get-Journal
    if (-not $j.Count) { Write-Log 'nothing to undo.'; return }
    $apps = @($j.Values | Where-Object { $_.Kind -eq 'appx' }).Count
    Write-Log "undo: putting back $($j.Count - $apps) settings."
    if ($apps) { Write-Log "$apps removed apps can not come back this way: use debloat > install selected." }
    $Sync.OnDone = 'undo'
    Start-Task 'undo all toolkit changes' @'
$j = Get-Journal
$done = 0; $fail = 0; $apps = @(); $keep = [ordered]@{}
foreach ($kind in 'reg', 'svc', 'vfx', 'usb', 'pwr', 'op', 'appx') {
    foreach ($key in @($j.Keys)) {
        $e = $j[$key]; if ($e.Kind -ne $kind) { continue }
        try {
            if ($kind -eq 'reg') {
                if ($e.Exists) {
                    if (-not (Test-Path -LiteralPath $e.Path)) { New-Item -Path $e.Path -Force | Out-Null }
                    $v = $e.Value
                    if ($e.Type -eq 'Binary') { $v = [byte[]]@($e.Value) } elseif ($e.Type -eq 'MultiString') { $v = [string[]]@($e.Value) }
                    Set-ItemProperty -LiteralPath $e.Path -Name $e.Name -Value $v -Type $e.Type
                } else { Remove-ItemProperty -LiteralPath $e.Path -Name $e.Name -ErrorAction SilentlyContinue }
            }
            elseif ($kind -eq 'svc') {
                $type = @{ 2 = 'Automatic'; 3 = 'Manual'; 4 = 'Disabled' }[[int]$e.Start]
                if ($type) {
                    Set-Service $e.Name -StartupType $type
                    if ([int]$e.Start -eq 2 -and [int]$e.Delayed -eq 1) { & sc.exe config $e.Name start= delayed-auto | Out-Null }
                    if ([int]$e.Start -eq 2) { Start-Service $e.Name -ErrorAction SilentlyContinue }
                }
            }
            elseif ($kind -eq 'vfx') {
                if ($e.Anim) { [TkWin]::SetAnim([bool]$e.On) }
                elseif ($e.Mode -eq 'ui') { [TkWin]::SetUi([uint32]$e.Set, [bool]$e.On) }
                else { [TkWin]::SetPv([uint32]$e.Set, [bool]$e.On) }
            }
            elseif ($kind -eq 'usb') {
                & powercfg /setacvalueindex $e.Plan '2a737441-1930-4402-8d77-b2bebba308a3' '48e6b7a6-50f5-4782-a5d4-53bb8f07e226' ([int]$e.AC) | Out-Null
                & powercfg /setdcvalueindex $e.Plan '2a737441-1930-4402-8d77-b2bebba308a3' '48e6b7a6-50f5-4782-a5d4-53bb8f07e226' ([int]$e.DC) | Out-Null
                & powercfg /setactive SCHEME_CURRENT | Out-Null
            }
            elseif ($kind -eq 'pwr') {
                if ("$($e.Plan)$($e.Sub)$($e.Set)" -match '^[0-9a-fA-F-]+$') {
                    & powercfg /setacvalueindex $e.Plan $e.Sub $e.Set ([int64]$e.AC) | Out-Null
                    & powercfg /setactive SCHEME_CURRENT | Out-Null
                }
            }
            elseif ($kind -eq 'op') {
                switch ($e.Op) {
                    'plan'       { if ("$($e.Value)" -match '^[0-9a-fA-F-]{36}$') { & powercfg /setactive $e.Value | Out-Null } }
                    'hibernate'  { & powercfg /h on | Out-Null }
                    'reserved'   { & DISM.exe /Online /Set-ReservedStorageState /State:Enabled | Out-Null }
                    'teredo'     { & netsh interface teredo set state default | Out-Null }
                    'lastaccess' { & fsutil behavior set disablelastaccess ([int]$e.Value) | Out-Null }
                    'memcomp'    { if ($e.Value) { Enable-MMAgent -MemoryCompression } else { Disable-MMAgent -MemoryCompression } }
                }
            }
            elseif ($kind -eq 'appx') { $apps += $e.N; continue }
            $done++
        } catch { $fail++; $keep[$key] = $e; Log "  FAIL  $key : $($_.Exception.Message)" }
    }
}
[TkWin]::Broadcast($null); [TkWin]::Broadcast('ImmersiveColorSet'); [TkWin]::Broadcast('TraySettings')
# keep only what failed, so it can be tried again
if ($keep.Count) { Set-ItemProperty -LiteralPath $JournalKey -Name Changes -Value (ConvertTo-Json $keep -Depth 6 -Compress) -Type String }
else { Remove-ItemProperty -LiteralPath $JournalKey -Name Changes -ErrorAction SilentlyContinue }
Log "$done settings put back$(if ($fail) { ", $fail failed (kept for next time)" })."
if ($apps.Count) { Log "removed apps, get them from the microsoft store if you want them: $(($apps | ForEach-Object { $_ -replace '^Microsoft(CorporationII|Windows)?\.', '' }) -join ', ')" }
Log 'restarting the taskbar...'; Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
Log 'some settings (gpu scheduling, services, network) need a restart of the pc.'
'@ $null
}

# ---------- hold-to-confirm buttons ----------
# Press and hold (mouse, space or enter): a fill sweeps across in 2 seconds, then the action runs.
# Letting go early, moving off the button or switching windows snaps it back. One timer drives every hold button.
$HoldTime = 2000; $HoldBack = 200; $HoldDone = 1200
$HoldButtons = New-Object System.Collections.ArrayList
$HoldTimer = New-Object System.Windows.Threading.DispatcherTimer
$HoldTimer.Interval = [TimeSpan]::FromMilliseconds(15)
function Get-HoldPart($b, [string]$Name) { $b.Template.FindName($Name, $b) }
function Set-HoldLook($b, [double]$P) {
    $fill = Get-HoldPart $b 'Fill'; if ($fill) { $fill.Width = [Math]::Max(0.0, $b.ActualWidth * $P) }
}
function Set-HoldPress($b, [double]$Scale) {
    $press = Get-HoldPart $b 'Press'; if ($press) { $press.ScaleX = $Scale; $press.ScaleY = $Scale }
}
# Pressed when it can not run, or let go too early: the button shakes and says why for a moment.
function Show-HoldHint($b, [string]$Text) {
    $s = $b.Tag
    $s.Mode = 'hint'; $s.T0 = [DateTime]::Now; $s.P = 0.0
    $b.Content = $Text; $b.Opacity = 1.0
    Set-HoldPress $b 1; Set-HoldLook $b 0
    $UI.StatusText.Text = $Text
    $HoldTimer.Start()
}
function Start-Hold($b) {
    $s = $b.Tag
    if (-not $b.IsEnabled -or $s.Mode -eq 'hold' -or $s.Mode -eq 'done') { return }
    if ($s.Check -and -not (& $s.Check)) { Write-Log $s.Need; Show-HoldHint $b $s.Short; return }
    if ($s.Mode -eq 'hint') { $b.Content = $s.Label; $s.Shift.X = 0 }
    $s.Mode = 'hold'; $s.T0 = [DateTime]::Now; $s.Down = $s.T0; $s.P0 = $s.P
    Set-HoldPress $b 0.94
    $UI.StatusText.Text = 'keep holding...'
    $HoldTimer.Start()
}
function Stop-Hold($b) {
    $s = $b.Tag
    if ($s.Mode -ne 'hold') { return }
    $s.Mode = 'back'; $s.T0 = [DateTime]::Now; $s.P0 = $s.P
    Set-HoldPress $b 1
    $UI.StatusText.Text = 'ready'
    if (([DateTime]::Now - $s.Down).TotalMilliseconds -lt 600) { Write-Log 'press and hold the button for 2 seconds.'; Show-HoldHint $b 'keep holding 2 sec' }
}
$HoldTimer.Add_Tick({
    $now = [DateTime]::Now; $active = $false
    foreach ($b in $HoldButtons) {
        $s = $b.Tag; $ms = ($now - $s.T0).TotalMilliseconds
        if ($s.Mode -eq 'hold') {
            $active = $true
            $s.P = [Math]::Min(1.0, $s.P0 + $ms / $HoldTime)
            if ($s.P -ge 1) {
                $s.Mode = 'done'; $s.T0 = $now
                Set-HoldPress $b 1
                $b.Content = $s.DoneLabel
                if ($b.IsMouseCaptured) { $b.ReleaseMouseCapture() }
                & $s.Action
            }
        } elseif ($s.Mode -eq 'done') {
            $active = $true
            if ($ms -ge $HoldDone) { $s.Mode = 'back'; $s.T0 = $now; $s.P0 = $s.P; $b.Content = $s.Label }
        } elseif ($s.Mode -eq 'hint') {
            $active = $true
            $s.Shift.X = if ($ms -lt 360) { 5 * [Math]::Sin($ms / 22) * (1 - $ms / 360) } else { 0 }
            if ($ms -ge 1600) { $s.Mode = 'idle'; $s.Shift.X = 0; $b.Content = $s.Label; $UI.StatusText.Text = 'ready'; Update-HoldReady }
            continue
        } elseif ($s.Mode -eq 'back') {
            $k = [Math]::Min(1.0, $ms / $HoldBack)
            $s.P = $s.P0 * [Math]::Pow(1 - $k, 3)
            if ($k -ge 1) { $s.Mode = 'idle'; $s.P = 0.0 } else { $active = $true }
        }
        Set-HoldLook $b $s.P
    }
    if (-not $active) { $this.Stop() }
})
function Add-HoldButton($b, [scriptblock]$Action, [string]$DoneLabel, [scriptblock]$Check = $null, [string]$Short = '', [string]$Need = '') {
    $shift = New-Object System.Windows.Media.TranslateTransform
    $b.RenderTransform = $shift
    $b.Tag = @{ Mode = 'idle'; P = 0.0; P0 = 0.0; T0 = [DateTime]::Now; Down = [DateTime]::Now; Action = $Action; Label = $b.Content; DoneLabel = $DoneLabel; Check = $Check; Short = $Short; Need = $Need; Shift = $shift; Tip = $b.ToolTip }
    [void]$HoldButtons.Add($b)
    $b.Add_PreviewMouseLeftButtonDown({
        param($s, $e)
        if ($this.Tag.FreeRight -and $e.GetPosition($this).X -gt $this.ActualWidth - $this.Tag.FreeRight) { return }   # not a hold: the arrow handles it
        $e.Handled = $true; if ($this.IsEnabled) { [void]$this.Focus(); [void]$this.CaptureMouse(); Start-Hold $this }
    })
    $b.Add_PreviewMouseLeftButtonUp({ param($s, $e) $e.Handled = $true; if ($this.IsMouseCaptured) { $this.ReleaseMouseCapture() }; Stop-Hold $this })
    $b.Add_LostMouseCapture({ Stop-Hold $this })
    $b.Add_PreviewMouseMove({
        param($s, $e)
        if (-not $this.IsMouseCaptured) { return }
        $pt = $e.GetPosition($this)
        if ($pt.X -lt -10 -or $pt.Y -lt -10 -or $pt.X -gt $this.ActualWidth + 10 -or $pt.Y -gt $this.ActualHeight + 10) { $this.ReleaseMouseCapture() }
    })
    $b.Add_PreviewKeyDown({
        param($s, $e)
        if ($e.Key -eq 'Space' -or $e.Key -eq 'Return') { $e.Handled = $true; if (-not $e.IsRepeat) { Start-Hold $this } }
        elseif ($e.Key -eq 'Escape') { Stop-Hold $this }
    })
    $b.Add_PreviewKeyUp({ param($s, $e) if ($e.Key -eq 'Space' -or $e.Key -eq 'Return') { $e.Handled = $true; Stop-Hold $this } })
    $b.Add_LostKeyboardFocus({ Stop-Hold $this })
    $b.Add_IsEnabledChanged({ if (-not $this.IsEnabled) { Stop-Hold $this } })
}
New-Legend $UI.LegendTweaks; New-Legend $UI.LegendPerf; New-Legend $UI.LegendCustom
# One hold button per page, top right. With more than one action, a small arrow on its right end
# opens a list that switches what it does. The hidden page buttons do the work.
$SplitW = 34
$Split = [ordered]@{
    apps = @{ Slot = 'RightInstall'; Mode = 'install'; Modes = [ordered]@{
        install   = @('install or update',  'hold to run',       $false, 'AppsGo',      'select apps first', 'no apps selected: click the apps you want first.')

        uninstall = @('uninstall selected', 'hold to uninstall', $true,  'AppsRemove',  'select apps first', 'no apps selected: click the apps you want to uninstall.') } }
    db   = @{ Slot = 'RightDebloat'; Mode = 'remove'; Modes = [ordered]@{
        remove    = @('remove selected',    'hold to remove',          $true,  'DbGo',      'tick apps first', 'no apps selected: tick the apps first.')
        reinstall = @('reinstall selected', 'hold to reinstall',       $false, 'DbInstall', 'tick apps first', 'no apps selected: tick the apps to put back.') } }
    tweaks = @{ Slot = 'RightTweaks'; Mode = 'run'; Modes = [ordered]@{
        run = @('run selected tweaks', 'hold to run tweaks', $false, 'TweaksGo', 'tick tweaks first', 'nothing selected: tick the tweaks you want first.') } }
    perf = @{ Slot = 'RightPerf'; Mode = 'apply'; Modes = [ordered]@{
        apply = @('apply changes', 'hold to apply', $false, 'PerfGo', 'change something first', 'nothing changed: pick a preset or change a switch first.') } }
}
function Test-SplitReady([string]$G) {
    switch ($Split[$G].Mode) {
        'run'   { return [bool]@($TweakChecks | Where-Object { $_.IsChecked }).Count }
        'apply' { return [bool](Get-PerfChanges).Count }
        default { if ($G -eq 'apps') { return [bool]@($AppLeaves | Where-Object { $_.IsChecked }).Count } else { return [bool]@($DbChecks | Where-Object { $_.IsChecked }).Count } }
    }
}
function Set-SplitPad($B) {
    [void]$B.ApplyTemplate()
    $ico = $B.Template.FindName('Ico', $B)
    if ($ico -and $B.Tag.Group -and $Split[$B.Tag.Group].Modes.Count -gt 1) { $ico.Parent.Margin = "10,9,$($SplitW + 6),9" }
}
function Set-SplitArrow([string]$G, [bool]$Hot) {
    $s = $Split[$G]; if (-not $s.Arrow) { return }
    $red = $s.Modes[$s.Mode][2]
    $s.Arrow.Children[0].Background = $Brush.ConvertFromString($(if ($Hot) { '#FFFFFFFF' } elseif ($red) { '#55FF7A85' } else { '#5577A0FF' }))
    $s.Arrow.Children[1].Stroke = $Brush.ConvertFromString($(if ($Hot) { '#FFFFFF' } elseif ($red) { '#FFB3BA' } else { '#AFC4FF' }))
    $s.Arrow.Children[1].StrokeThickness = if ($Hot) { 2.2 } else { 1.8 }
}
function Set-SplitMode([string]$G, [string]$M) {
    $s = $Split[$G]; $s.Mode = $M; $i = $s.Modes[$M]; $b = $s.Btn
    $b.Style = $Window.FindResource($(if ($i[2]) { 'Hold' } else { 'HoldRun' }))
    $b.Content = $i[1]; $b.Tag.Label = $i[1]; $b.Tag.Short = $i[4]; $b.Tag.Need = $i[5]
    $b.Tag.Tip = "$($i[0]). press and hold for 2 seconds." + $(if ($s.Modes.Count -gt 1) { ' the arrow on the right switches what it does.' } else { '' })
    Set-SplitArrow $G $false
    Set-SplitPad $b
    if ($G -eq 'apps') { Update-AppModeLook; Update-AppsCaption }
    Update-HoldReady
}
# the arrow's list is an in-window menu like category and quick picks: a plain click picks a row
function Show-SplitMenu([string]$G) {
    $s = $Split[$G]; $b = $s.Btn
    if ($UI.MenuSplit.Visibility -eq 'Visible' -and $script:SplitMenuG -eq $G) { Close-Menus; return }
    Close-Menus
    $script:SplitMenuG = $G; $UI['SplitOpener'] = $b
    $l = $UI.MenuSplitList; $l.Children.Clear()
    $h = New-Text 'the button does:' 12 '#7A7A7A'; $h.Margin = '12,6,0,6'; [void]$l.Children.Add($h)
    foreach ($m in $s.Modes.Keys) {
        $on = $m -eq $s.Mode
        $row = New-Object System.Windows.Controls.Button
        $row.Style = $Window.FindResource('MenuItem'); $row.HorizontalAlignment = 'Stretch'; $row.HorizontalContentAlignment = 'Stretch'
        $dp = New-Object System.Windows.Controls.DockPanel; $dp.Width = 214
        if ($on) { $now = New-Text 'now' 11.5 '#8FB0FF' 'Bold'; [System.Windows.Controls.DockPanel]::SetDock($now, 'Right'); [void]$dp.Children.Add($now) }
        [void]$dp.Children.Add((New-Text $s.Modes[$m][0] 13 $(if ($on) { '#FFFFFF' } elseif ($s.Modes[$m][2]) { '#FF9AA2' } else { '#C9C9C9' }) $(if ($on) { 'Bold' } else { 'SemiBold' })))
        $row.Content = $dp
        $row.Tag = @{ G = $G; M = $m }
        $row.Add_Click({ Close-Menus; Set-SplitMode $this.Tag.G $this.Tag.M })
        [void]$l.Children.Add($row)
    }
    $pt = $b.TranslatePoint((New-Object System.Windows.Point 0, ($b.ActualHeight + 6)), $UI.Menus)
    $UI.MenuSplit.Margin = "$([int]($pt.X + $b.ActualWidth - $UI.MenuSplit.Width)),$([int]$pt.Y),0,0"
    $UI.MenuSplit.Visibility = 'Visible'
}
foreach ($g in $Split.Keys) {
    $s = $Split[$g]
    $b = New-Object System.Windows.Controls.Button
    $b.Style = $Window.FindResource('HoldRun'); $b.MinWidth = 240; $b.Margin = '0,0,0,8'
    $grid = New-Object System.Windows.Controls.Grid
    [void]$grid.Children.Add($b)
    if ($s.Modes.Count -gt 1) {
        $ar = New-Object System.Windows.Controls.Grid
        $b.Padding = "14,9,$(16 + $SplitW),9"
        $ar.Width = $SplitW; $ar.HorizontalAlignment = 'Right'; $ar.Margin = '0,0,0,8'; $ar.IsHitTestVisible = $false
        $line = New-Object System.Windows.Controls.Border; $line.Width = 1; $line.HorizontalAlignment = 'Left'; $line.Margin = '0,9'
        $chev = New-Object System.Windows.Shapes.Path
        $chev.Data = [System.Windows.Media.Geometry]::Parse('M0,0 L4.5,4.5 L9,0'); $chev.StrokeThickness = 1.8
        $chev.StrokeStartLineCap = 'Round'; $chev.StrokeEndLineCap = 'Round'; $chev.HorizontalAlignment = 'Center'; $chev.VerticalAlignment = 'Center'
        [void]$ar.Children.Add($line); [void]$ar.Children.Add($chev)
        [void]$grid.Children.Add($ar)
        $s.Arrow = $ar
    }
    if ($g -eq 'apps') {
        $wrap = New-Object System.Windows.Controls.StackPanel; $wrap.Orientation = 'Horizontal'
        $cap = New-Text '' 13 '#C9C9C9' 'Bold'; $cap.VerticalAlignment = 'Center'; $cap.Margin = '0,0,14,8'; $cap.Visibility = 'Collapsed'
        $UI['AppsCaption'] = $cap
        [void]$wrap.Children.Add($cap); [void]$wrap.Children.Add($grid)
        [void]$UI[$s.Slot].Children.Add($wrap)
    } else { [void]$UI[$s.Slot].Children.Add($grid) }
    $s.Btn = $b
    $first = @($s.Modes.Keys)[0]; $b.Content = $s.Modes[$first][1]
    Add-HoldButton $b ([scriptblock]::Create("Invoke-Click `$UI[`$Split['$g'].Modes[`$Split['$g'].Mode][3]]")) 'working' ([scriptblock]::Create("Test-SplitReady '$g'"))
    $b.Tag.Group = $g
    if ($s.Modes.Count -gt 1) {
        $b.Tag.FreeRight = $SplitW
        $b.Add_PreviewMouseLeftButtonDown({
            param($sender, $e)
            if ($this.IsEnabled -and $e.GetPosition($this).X -gt $this.ActualWidth - $SplitW) {
                $e.Handled = $true; Show-SplitMenu $this.Tag.Group   # a second click closes it
            }
        })
        $b.Add_MouseMove({ param($sender, $e) Set-SplitArrow $this.Tag.Group ($e.GetPosition($this).X -gt $this.ActualWidth - $SplitW) })
        $b.Add_MouseLeave({ Set-SplitArrow $this.Tag.Group $false })
    }
    $b.Add_Loaded({ Set-SplitPad $this })
    $ActionButtons += $b
}
Add-HoldButton $UI.UndoAll { Invoke-UndoAll } 'undone'
# run selected tweaks: hold to run (the click handler below does the work)
Add-HoldButton $UI.TweaksGo {
    $UI.TweaksGo.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
} 'tweaks running' { [bool]@($TweakChecks | Where-Object { $_.IsChecked }).Count } 'tick tweaks first' 'nothing selected: tick the tweaks you want first.'
# every main action: hold to run. The action presses the button's own click handler.
function Invoke-Click($b) { $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
$NeedApps = { [bool]@($AppLeaves | Where-Object { $_.IsChecked }).Count }
$NeedDb   = { [bool]@($DbChecks | Where-Object { $_.IsChecked }).Count }
$AppsMsg  = 'no apps selected: click the apps you want first.'
$DbMsg    = 'no apps selected: tick the apps first.'
Add-HoldButton $UI.AppsGo      { Invoke-Click $UI.AppsGo }      'installing'   $NeedApps 'select apps first' $AppsMsg
Add-HoldButton $UI.AppsRemove  { Invoke-Click $UI.AppsRemove }  'uninstalling' $NeedApps 'select apps first' $AppsMsg
Add-HoldButton $UI.AppsUpgrade { Invoke-Click $UI.AppsUpgrade } 'updating'     $NeedApps 'select apps first' $AppsMsg
Add-HoldButton $UI.DbGo        { Invoke-Click $UI.DbGo }        'removing'     $NeedDb 'tick apps first' $DbMsg
Add-HoldButton $UI.DbInstall   { Invoke-Click $UI.DbInstall }   'installing'   $NeedDb 'tick apps first' $DbMsg
Add-HoldButton $UI.DbJunk      { Invoke-Click $UI.DbJunk }      'removing junk'
Add-HoldButton $UI.PerfGo      { Invoke-Click $UI.PerfGo }      'applying' { [bool](Get-PerfChanges).Count } 'change something first' 'nothing changed: pick a preset or change a switch first.'

# ---------- "selected" box in the side menu: everything picked on every page ----------
# In the order "run all" runs them. Btn = the page's own run button.
$AppAction = 'install'   # install / update / uninstall
$DbAction  = 'remove'    # remove / reinstall
$ActBtn = @{ install = 'AppsGo'; update = 'AppsUpgrade'; uninstall = 'AppsRemove'; remove = 'DbGo'; reinstall = 'DbInstall' }
function Get-Selection {
    $out = New-Object System.Collections.ArrayList
    $db = @($DbChecks | Where-Object { $_.IsChecked })
    if ($db.Count) { [void]$out.Add(@{ Name = 'windows apps'; Act = 'db'; Btn = $UI[$ActBtn[$DbAction]]; Items = @($db | ForEach-Object { @{ T = $_.Tag.Job.N; Kind = 'db'; Ref = $_ } }) }) }
    $ap = @($AppLeaves | Where-Object { $_.IsChecked })
    if ($ap.Count) { [void]$out.Add(@{ Name = 'apps'; Act = 'app'; Btn = $UI[$ActBtn[$AppAction]]; Items = @($ap | ForEach-Object { @{ T = $_.Tag.Job.N; Kind = 'app'; Ref = $_ } }) }) }
    $tw = @($TweakChecks | Where-Object { $_.IsChecked })
    if ($tw.Count) { [void]$out.Add(@{ Name = 'tweaks'; Btn = $UI.TweaksGo; Items = @($tw | ForEach-Object { @{ T = $_.Tag.Job.N; Kind = 'tw'; Ref = $_ } }) }) }
    $pf = @(Get-PerfChanges)
    if ($pf.Count) {
        [void]$out.Add(@{ Name = 'performance'; Btn = $UI.PerfGo; Items = @($pf | ForEach-Object {
            $v = Get-PerfValue $_
            $txt = if ($_.Kind -eq 'seg') { "$($_.Item.N): $($_.Item.Opts[$v])" } else { "$($_.Item.N): $(if ($v) { 'on' } else { 'off' })" }
            @{ T = $txt; Kind = 'perf'; Ref = $_ } }) })
    }
    , $out
}
# Run all: one page after the other. A page that runs at once (performance) goes straight on;
# the others start a task, and Complete-Task calls Invoke-RunNext when it ends.
$RunQueue = New-Object System.Collections.ArrayList
function Invoke-RunAll {
    $sel = Get-Selection
    if (-not $sel.Count) { Write-Log 'nothing selected.'; return }
    $RunQueue.Clear(); foreach ($s in $sel) { [void]$RunQueue.Add($s.Btn) }
    $parts = $sel | ForEach-Object { if ($_.Act -eq 'app') { "$AppAction apps" } elseif ($_.Act -eq 'db') { "$DbAction windows apps" } else { $_.Name } }
    Write-Log "--- run all: $($parts -join ', then ') ---"
    Invoke-RunNext
}
function Invoke-RunNext {
    while ($RunQueue.Count -and -not $Sync.Busy) {
        $b = $RunQueue[0]; $RunQueue.RemoveAt(0)
        Invoke-Click $b
    }
}

# Buttons that can not run yet (nothing selected) look dimmed, with a "no" cursor and a tooltip that says why.
function Update-HoldReady {
    foreach ($b in $HoldButtons) {
        $s = $b.Tag
        if (-not $s.Check -or $s.Mode -ne 'idle') { continue }
        $ok = $false; try { $ok = [bool](& $s.Check) } catch {}
        $b.Opacity = if ($ok) { 1.0 } else { 0.45 }
        $b.Cursor = if ($ok) { [System.Windows.Input.Cursors]::Hand } else { [System.Windows.Input.Cursors]::No }
        $b.ToolTip = if ($ok) { $s.Tip } else { $s.Need }
    }
}
$Window.AddHandler([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent, [System.Windows.RoutedEventHandler]{ Update-HoldReady }, $true)
$ReadyTimer = New-Object System.Windows.Threading.DispatcherTimer
$ReadyTimer.Interval = [TimeSpan]::FromMilliseconds(1200)
$ReadyTimer.Add_Tick({ if ($Window.IsActive) { Update-HoldReady } })
$ReadyTimer.Start()
foreach ($g in $Split.Keys) { Set-SplitMode $g $Split[$g].Mode }
Start-QuietScan
Update-HoldReady
Update-UndoCount

# ---------- pc type ----------
function Update-Fit {
    $script:OnlyFit = [bool]$UI.FitOnly.IsChecked
    $laptop = if ($UI.PcLaptop.IsChecked) { $true } elseif ($UI.PcDesktop.IsChecked) { $false } else { $PcInfo.Laptop }
    $script:PcTags = @($PcInfo.Hw) + $(if ($laptop) { 'laptop' } else { 'desktop' }) + $(if ($IsWin11) { 'win11' } else { 'win10' }) + $(if ($IsEnterprise) { 'enterprise' })
    Update-AppFilter
    foreach ($c in $TweakChecks) {
        $ok = Test-Fit $c.Tag.Job.Fit
        $c.Visibility = if ($ok) { 'Visible' } else { 'Collapsed' }
        if (-not $ok) { $c.IsChecked = $false }
    }
    foreach ($p in $PerfItems) {
        $ok = Test-Fit $p.Item.Fit
        foreach ($e in $p.Els) { $e.Visibility = if ($ok) { 'Visible' } else { 'Collapsed' } }
        if (-not $ok -and -not $p.Hidden) { Set-PerfValue $p $p.Cur }
        $p.Hidden = -not $ok
    }
    Update-PerfCount
    foreach ($w in $FixWraps) { $w.Visibility = if (Test-Fit $w.Tag.Fit) { 'Visible' } else { 'Collapsed' } }
    foreach ($sec in $FixSections) {
        $any = @($sec.Grid.Children | Where-Object { $_.Visibility -eq 'Visible' }).Count
        $sec.Head.Visibility = $sec.Grid.Visibility = $(if ($any) { 'Visible' } else { 'Collapsed' })
    }
}
$UI.PcAuto.ToolTip = "found: $($PcInfo.Text)"
$UI.PcAutoNote.Text = "found: $(if ($PcInfo.Laptop) { 'laptop' } else { 'desktop' })"
$UI.WinNote.Text = "settings that need a newer windows than this pc has are always hidden."
$EditionId = "$((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue).EditionID)"
if ($env:TOOLKIT_EDITION) { $EditionId = $env:TOOLKIT_EDITION }   # for testing
$IsEnterprise = $EditionId -match 'Enterprise|Education|ServerRdsh'
$cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction SilentlyContinue
$winName = "$($cv.ProductName)"; if ([int]"0$($cv.CurrentBuildNumber)" -ge 22000) { $winName = $winName -replace 'Windows 10', 'Windows 11' }
if ($env:TOOLKIT_EDITION) { $winName = "Windows 11 $env:TOOLKIT_EDITION (test)" }
$UI.EntEdition.Text = "this pc: $winName$(if ($EditionId -match 'EnterpriseS') { ' (ltsc)' })."
# settings page: what was found
$specs = [ordered]@{
    'type'      = if ($PcInfo.Laptop) { 'laptop' } else { 'desktop' }
    'processor' = $PcInfo.Cpu
    'graphics'  = $PcInfo.Gpu
    'memory'    = $PcInfo.Ram
    'board'     = $PcInfo.Board
    'windows'   = "$($winName.ToLower() -replace '^windows ', '')  /  build $WinBuild"
}
$last = @($specs.Keys | Where-Object { $specs[$_] })[-1]
foreach ($k in $specs.Keys) {
    if (-not $specs[$k]) { continue }
    $row = New-Object System.Windows.Controls.DockPanel; $row.Margin = '0,10'
    $l = New-Text $k 13 '#7A7A7A'; $l.Width = 100; [System.Windows.Controls.DockPanel]::SetDock($l, 'Left')
    $v = New-Text $specs[$k] 13.5 '#FFFFFF' 'Bold'; $v.TextWrapping = 'Wrap'
    [void]$row.Children.Add($l); [void]$row.Children.Add($v)
    [void]$UI.PcSpecs.Children.Add($row)
    if ($k -ne $last) { $ln = New-Object System.Windows.Controls.Border; $ln.Height = 1; $ln.Background = $Brush.ConvertFromString('#232323'); [void]$UI.PcSpecs.Children.Add($ln) }
}
$UI.AboutText.Text = "boltkit $AppVersion."
$UI.RunCmd.Text = 'iwr -useb https://raw.githubusercontent.com/Betches-jr/boltkit/main/toolkit.ps1 | iex'
$UI.CopyCmd.Add_Click({ [System.Windows.Clipboard]::SetText($UI.RunCmd.Text); $UI.CopyCmd.Content = 'copied'; Write-Log 'copied the start command.' })
# settings are kept for next time (per user)
$SetKey = 'HKCU:\Software\win-toolkit'
$saved = Get-ItemProperty $SetKey -ErrorAction SilentlyContinue
if ($saved) {
    if ($saved.PcType -eq 'desktop') { $UI.PcDesktop.IsChecked = $true } elseif ($saved.PcType -eq 'laptop') { $UI.PcLaptop.IsChecked = $true }
    if ($null -ne $saved.FitOnly) { $UI.FitOnly.IsChecked = [bool]$saved.FitOnly }
    if ($saved.Installer -eq 'choco') { $UI.PmChoco.IsChecked = $true }
}
function Save-Settings {
    try {
        if (-not (Test-Path $SetKey)) { New-Item $SetKey -Force -ErrorAction Stop | Out-Null }
        $pt = if ($UI.PcDesktop.IsChecked) { 'desktop' } elseif ($UI.PcLaptop.IsChecked) { 'laptop' } else { 'auto' }
        Set-ItemProperty $SetKey PcType $pt -ErrorAction Stop
        Set-ItemProperty $SetKey FitOnly ([int][bool]$UI.FitOnly.IsChecked) -Type DWord -ErrorAction Stop
        Set-ItemProperty $SetKey Installer $(if ($UI.PmChoco.IsChecked) { 'choco' } else { 'winget' }) -ErrorAction Stop
    } catch {}
}
foreach ($n in 'PmWinget', 'PmChoco') { $UI[$n].Add_Checked({ Save-Settings }) }
# look and language: they change right away and are saved for next time
function Save-Pref([string]$Name, [string]$Value) {
    if ($env:TOOLKIT_SNAPSHOT) { return }
    try { if (-not (Test-Path $SetKey)) { New-Item $SetKey -Force -ErrorAction Stop | Out-Null }; Set-ItemProperty $SetKey $Name $Value -ErrorAction Stop } catch {}
}
$script:SyncingPrefs = $false
function Update-PrefButtons {
    $script:SyncingPrefs = $true
    $UI[@{ dark = 'ThemeDark'; light = 'ThemeLight'; windows = 'ThemeWin' }[$Theme]].IsChecked = $true
    $UI['Lang' + $Lang.Substring(0, 1).ToUpper() + $Lang.Substring(1)].IsChecked = $true
    $UI.ThemeIco.Data = [System.Windows.Media.Geometry]::Parse($(if ([TkLook]::Light) { $MoonIco } else { $SunIco }))
    $UI.ThemeBtn.ToolTip = if ([TkLook]::Light) { 'dark mode' } else { 'light mode' }
    foreach ($n in 'En', 'Es', 'Fr', 'Ar') { $UI["LangMenu$n"].Content.Foreground = [TkLook]::Brush($(if ($Lang -eq $n.ToLower()) { $Accent } else { '#E1E1E1' })) }
    $script:SyncingPrefs = $false
}
function Set-Look([string]$Value) {
    $script:Theme = $Value; Save-Pref Theme $Value
    $light = Test-Light $Value
    if ($light -ne [TkLook]::Light) {
        [TkLook]::ApplyLook($Window, $light)
        [TkWin]::TitleDark((New-Object System.Windows.Interop.WindowInteropHelper $Window).Handle, -not $light)
    }
    Update-PrefButtons
}
function Set-Lang([string]$Value) {
    if ($Value -eq $Lang) { Update-PrefButtons; return }
    $n = 0; if ($Value -ne 'en') { $lt = Get-LangText; if ($lt) { $n = [TkLook]::Load($lt, $Value) } }
    if ($Value -ne 'en' -and $n -eq 0) {
        [void][TkLook]::Load($(if ($Lang -ne 'en') { Get-LangText }), $Lang)
        Write-Log 'FAILED: could not load the language file (lang.txt).'; Update-PrefButtons; return
    }
    if ($Value -eq 'en') { [void][TkLook]::Load($null, 'en') }
    $script:Lang = $Value; Save-Pref Lang $Value
    $Window.FlowDirection = if ($Value -eq 'ar') { 'RightToLeft' } else { 'LeftToRight' }
    [TkLook]::Relang()
    Update-PrefButtons
}
foreach ($p in @('ThemeDark', 'Theme', 'dark'), @('ThemeLight', 'Theme', 'light'), @('ThemeWin', 'Theme', 'windows'),
               @('LangEn', 'Lang', 'en'), @('LangEs', 'Lang', 'es'), @('LangFr', 'Lang', 'fr'), @('LangAr', 'Lang', 'ar')) {
    $UI[$p[0]].Tag = $p
    $UI[$p[0]].Add_Checked({ if (-not $script:SyncingPrefs) { if ($this.Tag[1] -eq 'Theme') { Set-Look $this.Tag[2] } else { Set-Lang $this.Tag[2] } } })
}
foreach ($n in 'En', 'Es', 'Fr', 'Ar') { $UI["LangMenu$n"].Tag = $n.ToLower(); $UI["LangMenu$n"].Add_Click({ Set-Lang $this.Tag }) }
$UI.ThemeBtn.Add_Click({ Set-Look $(if ([TkLook]::Light) { 'dark' } else { 'light' }) })
$UI.LangBtn.Add_Click({ Show-Menu 'MenuLang' })
Update-PrefButtons
# the enterprise tab is only there on enterprise, education and ltsc windows
if (-not $IsEnterprise) { $UI.NavEnt.Visibility = 'Collapsed' }
foreach ($n in 'PcAuto', 'PcDesktop', 'PcLaptop') { $UI[$n].Add_Checked({ Update-Fit; Save-Settings }) }
$UI.FitOnly.Add_Click({ Update-Fit; Save-Settings })
Update-Fit
Write-Log "this pc: $($PcInfo.Text). showing what fits (change it in settings, the gear at the bottom left)."
if ($Connected.Count) { Write-Log "connected devices with an app: $(($Connected.Keys | Sort-Object) -join ', ')." }
Write-Log 'pick what you want, then hold the blue button.'

# Screenshot mode (for previews): TOOLKIT_SNAPSHOT = png path, TOOLKIT_PAGE = NavInstall / NavTweaks / NavPerf / NavFixes,
# TOOLKIT_PICK = app names to select, TOOLKIT_SEARCH = search text, TOOLKIT_PRESET = preset name to click, TOOLKIT_CLICK = buttons to press
if ($env:TOOLKIT_SNAPSHOT) {
    [void]$Window.Dispatcher.BeginInvoke([Action]{
        if ($env:TOOLKIT_PAGE) { $UI[$env:TOOLKIT_PAGE].IsChecked = $true }
        if ($env:TOOLKIT_PICK) { foreach ($s in $AppLeaves) { if ($env:TOOLKIT_PICK -split ',' -contains $s.Tag.Job.N) { $s.IsChecked = $true } }; Update-AppCount }
        if ($env:TOOLKIT_SEARCH) { $UI.Search.Text = $env:TOOLKIT_SEARCH }
        if ($env:TOOLKIT_SEARCHSHOT) {   # for testing: save the search results as a picture
            $sbox = $UI.MenuSearch; $sbox.UpdateLayout()
            $rb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]$sbox.ActualWidth), ([int]$sbox.ActualHeight), 96, 96, 'Pbgra32'; $rb.Render($sbox)
            $en = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $en.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rb))
            $fs2 = [IO.File]::Create($env:TOOLKIT_SEARCHSHOT); $en.Save($fs2); $fs2.Close()
        }
        if ($env:TOOLKIT_SEARCHOPEN) { $first = $SearchList.Children | Where-Object { $_.Tag } | Select-Object -First 1; if ($first) { Open-SearchItem $first.Tag } }
        if ($env:TOOLKIT_TIPSHOT) {   # for testing: "name|file.png" saves that tooltip as a picture
            $tn, $tf = $env:TOOLKIT_TIPSHOT -split '\|'
            if ($tn -eq '*') { $TipInfo.Values | ForEach-Object { "$(Get-TipSlug $_[0]).gif  =  $($_[0])" } | Sort-Object -Unique | Set-Content $tf -Encoding utf8; $tn = $null }
            if ($tn) {
            $te = $TipInfo.Keys | Where-Object { $TipInfo[$_][0] -eq $tn } | Select-Object -First 1
            $tt = New-Object System.Windows.Controls.ToolTip
            $tt.Content = New-TipPanel $TipInfo[$te]; $te.ToolTip = $tt; $tt.PlacementTarget = $te; $tt.IsOpen = $true
            foreach ($ms in 500, 1800) {
                $tw = New-Object System.Windows.Threading.DispatcherTimer; $tw.Interval = [TimeSpan]::FromMilliseconds($ms)
                $file = if ($ms -eq 500) { $tf } else { $tf -replace '\.png$', '-2.png' }
                $tw.Add_Tick({
                    $this.Stop(); $tt.UpdateLayout()
                    $rb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ([int]$tt.ActualWidth), ([int]$tt.ActualHeight), 96, 96, 'Pbgra32'; $rb.Render($tt)
                    $en = New-Object System.Windows.Media.Imaging.PngBitmapEncoder; $en.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rb))
                    $fs3 = [IO.File]::Create($file); $en.Save($fs3); $fs3.Close()
                }.GetNewClosure())
                $tw.Start()
            }
            }
        }
        if ($env:TOOLKIT_VER) {   # for testing: "app:index" picks a version, "app" opens its list
            $vn, $vi = $env:TOOLKIT_VER -split ':'
            $tl = $AppLeaves | Where-Object { $_.Tag.Job.N -eq $vn } | Select-Object -First 1
            if ($vi) { Set-AppVersion $tl ([int]$vi) -NoSave } else { $tl.BringIntoView(); $tl.UpdateLayout(); Show-VerMenu $tl $tl.Tag.VerArrow }
        }
        if ($env:TOOLKIT_SPLIT) { $g, $m = $env:TOOLKIT_SPLIT -split ':'; Show-SplitMenu $g; Set-SplitMode $g $m }   # for testing
        if ($env:TOOLKIT_DEMO) { Start-Task 'demo task' 'Start-Sleep 1; for ($i = 1; $i -le 8; $i++) { Log "($i/8) step $i..."; Start-Sleep 1 }' $null }
        if ($env:TOOLKIT_CHECK) { foreach ($c in $env:TOOLKIT_CHECK -split ',') { if ($c -like '!*') { $UI[$c.Substring(1)].IsChecked = $false } else { $UI[$c].IsChecked = $true } }; Update-Fit }
        if ($env:TOOLKIT_CLICK) { foreach ($b in $env:TOOLKIT_CLICK -split ',') { $UI[$b].RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) } }
        if ($env:TOOLKIT_HOLDTEST) {
            foreach ($b in $HoldButtons) { $b.Tag.Action = { Write-Log 'hold test: action ran (nothing runs in test mode).' } }
            $hb = $UI[$env:TOOLKIT_HOLDTEST]; [void]$hb.Focus(); Start-Hold $hb
        }
        if ($env:TOOLKIT_PRESET) {
            $i = [array]::IndexOf(@($Presets.Keys), $env:TOOLKIT_PRESET)
            if ($i -ge 0) { $b = $UI.PresetBar.Children[$i]; $b.IsChecked = $true; $b.RaiseEvent((New-Object System.Windows.RoutedEventArgs([System.Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
        }
        # TOOLKIT_WAIT = 1: wait until the running task ends. TOOLKIT_WAIT = 2: wait 2 seconds (task still running).
        $script:ShotStart = Get-Date
        $shot = New-Object System.Windows.Threading.DispatcherTimer
        $shot.Interval = [TimeSpan]::FromMilliseconds(300)
        $shot.Add_Tick({
            $age = ((Get-Date) - $ShotStart).TotalSeconds
            if ($env:TOOLKIT_WAIT -eq '1' -and $Sync.Busy -and $age -lt 180) { return }
            if ($env:TOOLKIT_WAIT -eq '2' -and $age -lt 2) { return }
            if ($env:TOOLKIT_WAITMS -and $age * 1000 -lt [int]$env:TOOLKIT_WAITMS) { return }
            $this.Stop()
            $Window.UpdateLayout()
            $bmp = New-Object System.Windows.Media.Imaging.RenderTargetBitmap([int]$Window.ActualWidth, [int]$Window.ActualHeight, 96, 96, 'Pbgra32')
            $bmp.Render($Window.Content)
            $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
            $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($bmp))
            $fs = [IO.File]::Create($env:TOOLKIT_SNAPSHOT); $enc.Save($fs); $fs.Close()
            if ($env:TOOLKIT_LANGMISS) { [TkLook]::Missed | Sort-Object | Set-Content $env:TOOLKIT_LANGMISS -Encoding utf8 }
            if ($Sync.Busy -and $Sync.PS) { [void]$Sync.PS.BeginStop($null, $null) }
            $Window.Close()
        })
        $shot.Start()
    })
}
# everything is built: icons load, clicks work, and the window runs until it is closed
Start-IconLoad
$script:Loading = $false; $Window.Cursor = $null
if ($UI.StatusText.Text -in 'loading...', [TkLook]::Tr('loading...')) { $UI.StatusText.Text = 'ready' }
[System.Windows.Threading.Dispatcher]::PushFrame($Frame)
$Timer.Stop()
