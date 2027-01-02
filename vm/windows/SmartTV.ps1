# SmartTV OS in VirtualBox on Windows: opens the TV by itself on one screen, with its remote. Run through SmartTV.cmd.
#   setup    copy the TV's disk to a backup, give the TV more of this PC, choose screen and remote, start with Windows
#   start    open the TV on the chosen screen; waits while that screen is not connected. Stays running while the TV is on,
#            to keep the mouse and Windows' own windows off that screen. Its icon near the clock pauses or ends that.
#   choose   choose screen and remote again
#   auto-on, auto-off   start with Windows, or not
# Everything lives in %LOCALAPPDATA%\SmartTV. Needs no administrator rights, and changes nothing in Windows but one
# shortcut in the Startup folder, one in the Start menu and one on the desktop.
param([string]$Do = 'menu')
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:LOCALAPPDATA 'SmartTV'
$settings = Join-Path $base 'settings.json'
$log = Join-Path $base 'log.txt'
$report = Join-Path $base 'tv-report.txt'     # the TV writes here which graphics it draws with
New-Item -ItemType Directory -Force $base | Out-Null

function Say($text, $color = 'Gray') { Write-Host $text -ForegroundColor $color; Add-Content $log "$(Get-Date -Format s) $text" }
function Stop-Here($text) { Say "Stopped: $text" Red; throw 'stopped' }
# VBoxManage writes its progress to the error stream, which must not end the script.
function VBox {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $script:out = @(& $vbm @args 2>&1 | ForEach-Object { "$_" })
    $script:code = $LASTEXITCODE; $ErrorActionPreference = $old
}
function VBoxOrStop($what) { VBox @args; if ($code -ne 0) { Stop-Here "$what`n$($out -join "`n")" } }
function Get-Info($key) { VBox showvminfo $tv --machinereadable; foreach ($l in $out) { if ($l -match ('^"?' + [regex]::Escape($key) + '"?="?(.*?)"?$')) { return $Matches[1] } } }

# ---- Screens and remotes ----

function Initialize-Windows {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if ('TvWin' -as [type]) { return }
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing @'
using System; using System.Runtime.InteropServices; using System.Text; using System.Drawing; using System.Windows.Forms; using System.Diagnostics;
public static class TvWin {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct DD { public int cb; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Text; public int Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string dev, uint i, ref DD d, uint flags);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  // The screen plugged into \\.\DISPLAYn: \\?\DISPLAY#TSB2017#7&...
  // The model, TSB2017: the rest of the name changes when other screens are plugged in.
  public static string Model(string display) { var p = Monitor(display).Split('#'); return p.Length > 1 ? p[1] : display; }
  public static string Monitor(string display) { var d = new DD(); d.cb = Marshal.SizeOf(d); return EnumDisplayDevices(display, 0, ref d, 1) ? d.Id : ""; }
}

// Tells which USB device a key press or mouse movement came from.
public class TvListener : Form {
  [StructLayout(LayoutKind.Sequential)] struct RID { public ushort Page, Usage; public uint Flags; public IntPtr Target; }
  [DllImport("user32.dll")] static extern bool RegisterRawInputDevices(RID[] d, uint n, uint size);
  [DllImport("user32.dll")] static extern uint GetRawInputData(IntPtr h, uint what, byte[] data, ref uint size, uint header);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint GetRawInputDeviceInfo(IntPtr h, uint what, StringBuilder s, ref uint size);
  public event Action<string> Used;      // "1915:1025"
  protected override void OnHandleCreated(EventArgs e) {
    base.OnHandleCreated(e); ushort[,] k = { { 1, 2 }, { 1, 6 }, { 12, 1 }, { 1, 128 } }; var d = new RID[4];
    for (int i = 0; i < 4; i++) { d[i].Page = k[i, 0]; d[i].Usage = k[i, 1]; d[i].Flags = 0x100; d[i].Target = Handle; }
    RegisterRawInputDevices(d, 4, (uint)Marshal.SizeOf(typeof(RID)));
  }
  protected override void WndProc(ref Message m) {
    if (m.Msg == 0xFF && Used != null) {
      uint head = (uint)(8 + 2 * IntPtr.Size), size = head; var b = new byte[head];
      if (GetRawInputData(m.LParam, 0x10000005, b, ref size, head) == head) {
        IntPtr dev = (IntPtr)BitConverter.ToInt64(b, 8); uint n = 512; var name = new StringBuilder(512);
        GetRawInputDeviceInfo(dev, 0x20000007, name, ref n);
        var id = System.Text.RegularExpressions.Regex.Match(name.ToString(), "VID_([0-9A-F]{4})&PID_([0-9A-F]{4})", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
        if (id.Success) Used((id.Groups[1].Value + ":" + id.Groups[2].Value).ToLower());
      }
    }
    base.WndProc(ref m);
  }
}

// While the TV is on: the mouse is sent back from its screen, other windows that land there go back to the main screen, and the
// TV's own window stays out of the taskbar and Alt+Tab. All of it ends with this process.
public static class TvGuard {
  delegate bool Each(IntPtr h, IntPtr l);
  [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll")] static extern bool EnumWindows(Each f, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr h);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int ht, uint flags);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int how);
  [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetLong(IntPtr h, int i);
  [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetLong(IntPtr h, int i, IntPtr v);

  [DllImport("user32.dll")] static extern IntPtr GetShellWindow();
  [DllImport("user32.dll")] static extern void keybd_event(byte key, byte scan, uint flags, IntPtr extra);
  [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);

  // Typing stays with Windows: when the TV's window gets the keyboard, it goes back to the window that had it before.
  static IntPtr last;
  static void KeepFocus() {
    IntPtr now = TvWin.GetForegroundWindow(); if (now == IntPtr.Zero) return;
    uint pid; GetWindowThreadProcessId(now, out pid);
    if (pid != vm.Id) { last = now; return; }
    if (paused || now != tv) return;                  // VirtualBox's own questions may be answered
    keybd_event(0xFC, 0, 2, IntPtr.Zero);              // the release of a key that does nothing: Windows lets only the program with the last input move the keyboard
    TvWin.SetForegroundWindow(last != IntPtr.Zero && IsWindow(last) && IsWindowVisible(last) ? last : GetShellWindow());
  }
  static string model, title; static Rectangle screen; static bool present, paused; static IntPtr tv; static Process vm; static NotifyIcon icon;

  static Screen Find() { foreach (Screen s in Screen.AllScreens) if (TvWin.Model(s.DeviceName) == model) return s; return null; }
  // Nothing is ever blocked, so the mouse can't get stuck: a pointer that went onto the TV is put back at the nearest spot of
  // the main screen.
  static void KeepPointer() {
    if (!present || paused || Screen.PrimaryScreen.Bounds == screen) return;
    Point p = Cursor.Position; if (!screen.Contains(p)) return;
    Rectangle m = Screen.PrimaryScreen.Bounds;
    Cursor.Position = new Point(Math.Max(m.Left + 2, Math.Min(p.X, m.Right - 3)), Math.Max(m.Top + 2, Math.Min(p.Y, m.Bottom - 3)));
  }
  static string ClassOf(IntPtr h) { var b = new StringBuilder(128); GetClassName(h, b, 128); return b.ToString(); }
  static void Look() {
    Screen s = Find(); bool was = present; present = s != null; if (present) screen = s.Bounds;
    tv = IntPtr.Zero; Rectangle main = Screen.PrimaryScreen.WorkingArea;
    bool mainIsTv = present && Screen.PrimaryScreen.Bounds == screen;
    EnumWindows(delegate(IntPtr h, IntPtr l) {
      uint pid; GetWindowThreadProcessId(h, out pid); RECT r; GetWindowRect(h, out r);
      if (pid == vm.Id) {
        var t = new StringBuilder(256); GetWindowText(h, t, 256);
        if (t.ToString().StartsWith(title) && r.R - r.L > 300) tv = h;
        return true;
      }
      if (paused || !present || mainIsTv || !IsWindowVisible(h) || IsIconic(h) || r.R - r.L < 40 || r.B - r.T < 20) return true;
      if (!screen.Contains((r.L + r.R) / 2, (r.T + r.B) / 2)) return true;
      string c = ClassOf(h);
      if (c == "Progman" || c == "WorkerW" || c.StartsWith("Shell_") || c == "Windows.UI.Core.CoreWindow") return true;
      bool max = IsZoomed(h); if (max) ShowWindow(h, 4);
      GetWindowRect(h, out r);
      int x = main.X + Math.Max(0, Math.Min(r.L - screen.X, main.Width - (r.R - r.L))), y = main.Y + Math.Max(0, Math.Min(r.T - screen.Y, main.Height - (r.B - r.T)));
      SetWindowPos(h, IntPtr.Zero, x, y, 0, 0, 0x15);
      if (max) ShowWindow(h, 3);
      return true;
    }, IntPtr.Zero);
    if (tv == IntPtr.Zero) return;
    // With the TV unplugged or off, Windows would move its picture to the main screen: hide it until the screen is back.
    if (!present) { if (IsWindowVisible(tv)) ShowWindow(tv, 0); return; }
    long ex = (long)GetLong(tv, -20), want = paused ? (ex & ~0x8000080L) : (ex & ~0x40000L) | 0x8000080L;     // tool window, never active
    if (ex != want) { ShowWindow(tv, 0); SetLong(tv, -20, (IntPtr)want); ShowWindow(tv, 4); }
    else if (!IsWindowVisible(tv)) ShowWindow(tv, 4);
    RECT at; GetWindowRect(tv, out at);
    if (at.L != screen.X || at.T != screen.Y || at.R - at.L != screen.Width || at.B - at.T != screen.Height) SetWindowPos(tv, IntPtr.Zero, screen.X, screen.Y, screen.Width, screen.Height, 0x14);
  }
  public static void Run(string screenModel, string machine, int pid, string script) {
    model = screenModel; title = machine; vm = Process.GetProcessById(pid);
    icon = new NotifyIcon(); icon.Icon = SystemIcons.Application; icon.Text = machine; icon.Visible = true;
    var m = new ContextMenuStrip();
    var p = new ToolStripMenuItem("Let me use the TV screen in Windows"); p.CheckOnClick = true; p.Click += delegate { paused = p.Checked; }; m.Items.Add(p);
    m.Items.Add("Choose screen and remote").Click += delegate { Process.Start("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\" choose"); };
    m.Items.Add("Turn the TV off (confirm on the TV)").Click += delegate { Process.Start("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + script + "\" stop"); };
    icon.ContextMenuStrip = m;
    var t = new Timer(); t.Interval = 400; t.Tick += delegate { if (vm.HasExited) { t.Stop(); Application.Exit(); } else try { Look(); KeepFocus(); } catch { } }; t.Start();
    var q = new Timer(); q.Interval = 30; q.Tick += delegate { try { KeepPointer(); } catch { } }; q.Start();
    Application.Run();
    icon.Visible = false; icon.Dispose();
  }
}
'@
    [void][TvWin]::SetProcessDPIAware()
    try { [void][TvWin]::SetThreadDpiAwarenessContext([IntPtr]-4) } catch { }      # the real size of a screen that Windows enlarges, such as a 4K TV
}

function Get-Displays {
    $names = @{}
    try { foreach ($m in Get-CimInstance -Namespace root\wmi WmiMonitorID) { $names[($m.InstanceName -replace '_\d+$', '').ToUpper()] = -join ($m.UserFriendlyName | Where-Object { $_ } | ForEach-Object { [char]$_ }) } } catch { }
    $i = 1      # VirtualBox counts the main screen as 0 and then the others; Windows lists them in any order
    foreach ($s in [Windows.Forms.Screen]::AllScreens) {
        $id = [TvWin]::Monitor($s.DeviceName)
        $key = (($id -replace '^\\\\\?\\', '' -replace '#\{.*$', '') -replace '#', '\').ToUpper()
        $name = if ($names[$key]) { $names[$key] } else { $s.DeviceName.TrimStart('\', '.') }
        [pscustomobject]@{ Id = [TvWin]::Model($s.DeviceName); Index = $(if ($s.Primary) { 0 } else { ($i++) }); Bounds = $s.Bounds; Text = "$name, $($s.Bounds.Width) x $($s.Bounds.Height)$(if ($s.Primary) { ', main screen' })" }
    }
}

# One entry for each USB device that types or points. The PC's own are listed too, as only a person knows which is which.
function Get-Remotes {
    $seen = @{}
    foreach ($d in Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Keyboard' OR PNPClass='Mouse'") {
        if ($d.DeviceID -notmatch 'VID_([0-9A-F]{4})&PID_([0-9A-F]{4})') { continue }
        $v = $Matches[1]; $p = $Matches[2]; $id = "${v}:$p".ToLower()
        if ($seen[$id]) { continue }
        $usb = @(Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'USB\\VID[_]$v&PID[_]$p\\%'")[0]
        if (-not $usb) { continue }      # a program's virtual keyboard, which can't be given to the TV
        $name = (Get-PnpDeviceProperty -InstanceId $usb.DeviceID -KeyName DEVPKEY_Device_BusReportedDeviceDesc -ErrorAction SilentlyContinue).Data; if (-not $name) { $name = $usb.Name }
        $seen[$id] = [pscustomobject]@{ Id = $id; Text = "$(if ($name) { $name } else { 'USB device' })  ($id)" }
    }
    $seen.Values | Sort-Object Text
}

# A list to pick from. Returns the entry, or nothing when it was closed.
function Show-Picker($title, $text, $items, $again) {
    $f = New-Object Windows.Forms.Form -Property @{ Text = 'SmartTV OS'; ClientSize = '640,420'; StartPosition = 'CenterScreen'; TopMost = $true; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; Font = New-Object Drawing.Font('Segoe UI', 11) }
    $h = New-Object Windows.Forms.Label -Property @{ Text = $title; Location = '20,16'; Size = '600,34'; Font = New-Object Drawing.Font('Segoe UI Semibold', 15) }
    $l = New-Object Windows.Forms.Label -Property @{ Text = $text; Location = '20,54'; Size = '600,70' }
    $b = New-Object Windows.Forms.ListBox -Property @{ Location = '20,130'; Size = '600,220'; ItemHeight = 28 }
    $ok = New-Object Windows.Forms.Button -Property @{ Text = 'Use this'; Location = '490,366'; Size = '130,38'; DialogResult = 'OK' }
    $re = New-Object Windows.Forms.Button -Property @{ Text = 'Look again'; Location = '350,366'; Size = '130,38'; DialogResult = 'Retry' }
    $f.Controls.AddRange(@($h, $l, $b, $ok, $re)); $f.AcceptButton = $ok
    $b.add_DoubleClick({ $f.DialogResult = 'OK' }.GetNewClosure())
    while ($true) {
        $b.Items.Clear(); foreach ($i in $items) { [void]$b.Items.Add($i.Text) }
        if ($b.Items.Count) { $b.SelectedIndex = 0 }
        $r = $f.ShowDialog()
        if ($r -eq 'Retry') { $items = @(& $again); continue }
        if ($r -eq 'OK' -and $b.SelectedIndex -ge 0) { return $items[$b.SelectedIndex] }
        return
    }
}

function Get-Settings { if (Test-Path $settings) { Get-Content $settings -Raw | ConvertFrom-Json } else { [pscustomobject]@{ display = ''; displayName = ''; remote = ''; remoteName = '' } } }
function Save-Settings($s) { $s | ConvertTo-Json | Set-Content $settings -Encoding UTF8 }
function Select-Display($s) {
    $d = Show-Picker 'Where should the TV open?' 'Choose the screen. Turn it on first; if it is missing, press Look again. This is remembered.' @(Get-Displays) { Get-Displays }
    if ($d) { $s.display = $d.Id; $s.displayName = $d.Text; Save-Settings $s }
}
# Finds the remote by a press on it, after the PC's own mouse and keyboard have shown which ones they are. Those can't be chosen.
function Select-Remote($s) {
    $known = @{}; foreach ($d in Get-Remotes) { $known[$d.Id] = $d.Text }
    $st = @{ Step = 1; Own = @{}; Pick = '' }
    $f = New-Object TvListener -Property @{ Text = 'SmartTV OS'; ClientSize = '640,300'; StartPosition = 'CenterScreen'; TopMost = $true; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; KeyPreview = $true; Font = New-Object Drawing.Font('Segoe UI', 11) }
    $h = New-Object Windows.Forms.Label -Property @{ Text = "First, your PC's own mouse and keyboard"; Location = '20,16'; Size = '600,34'; Font = New-Object Drawing.Font('Segoe UI Semibold', 15) }
    $l = New-Object Windows.Forms.Label -Property @{ Text = "Move your PC's mouse and press a key on your PC's keyboard. Don't touch the remote yet. They will never be given to the TV. Then click Next."; Location = '20,60'; Size = '600,60' }
    $b = New-Object Windows.Forms.Label -Property @{ Location = '20,125'; Size = '600,100'; Font = New-Object Drawing.Font('Segoe UI Semibold', 11) }
    $ok = New-Object Windows.Forms.Button -Property @{ Text = 'Next'; Location = '490,246'; Size = '130,38'; TabStop = $false }
    $no = New-Object Windows.Forms.Button -Property @{ Text = 'No remote'; Location = '350,246'; Size = '130,38'; DialogResult = 'Cancel'; TabStop = $false }
    $f.Controls.AddRange(@($h, $l, $b, $ok, $no))
    $f.add_KeyDown({ param($o, $e) $e.Handled = $true; $e.SuppressKeyPress = $true })
    $f.add_Used({ param($id)
        if (-not $known[$id] -and -not $st.Own[$id]) { foreach ($d in Get-Remotes) { $known[$d.Id] = $d.Text } }      # plugged in just now
        $name = if ($known[$id]) { $known[$id] } else { $id }
        if ($st.Step -eq 1) { if (-not $st.Own[$id]) { $st.Own[$id] = $name; $b.Text = "Your PC's: " + ($st.Own.Values -join ', ') } }
        elseif (-not $st.Own[$id] -and $known[$id]) { $st.Pick = $id; $b.Text = "Your remote: $name"; $ok.Enabled = $true }
    }.GetNewClosure())
    $ok.add_Click({
        if ($st.Step -eq 2) { $f.DialogResult = 'OK'; return }
        if (-not $st.Own.Count) { $b.Text = "Move your PC's mouse first."; return }
        $st.Step = 2; $h.Text = 'Now the remote'; $l.Text = 'Press a few buttons on the remote. If nothing appears here, check that its dongle is plugged in.'; $b.Text = ''; $ok.Text = 'Use this'; $ok.Enabled = $false
    }.GetNewClosure())
    $r = $f.ShowDialog(); $f.Dispose()
    if ($r -eq 'OK' -and $st.Pick) { $s.remote = "try $($st.Pick)"; $s.remoteName = $known[$st.Pick] } else { $s.remote = 'none'; $s.remoteName = 'none' }
    Save-Settings $s
}

# ---- The machine ----

function Find-TV {
    VBox list vms
    $have = @($out | Where-Object { $_ -match '^"SmartTV OS( \d+)?" \{' } | ForEach-Object { $_.Split('"')[1] })
    if (-not $have) { Stop-Here 'there is no TV in VirtualBox yet. Run Install-TV.cmd first.' }
    $have[-1]
}

# The remote goes to the TV whenever both are there, also when the dongle is plugged in later.
function Set-Remote($id) {
    for ($i = 1; $i -le 9; $i++) { if ((Get-Info "USBFilterName$i") -eq 'TV remote') { VBox usbfilter remove ($i - 1) --target $tv; $i-- } }
    if ($id -match '^([0-9a-f]{4}):([0-9a-f]{4})$') { VBoxOrStop 'The remote could not be connected.' usbfilter add 0 --target $tv --name 'TV remote' --vendorid $Matches[1] --productid $Matches[2] --active yes }
}

# A new choice is given to the running TV on trial: it returns to Windows by itself unless someone says within 20 seconds that
# the PC's mouse and keyboard still work. Only then is it remembered.
function Confirm-Remote($s) {
    if ($s.remote -notmatch '^try ([0-9a-f]{4}):([0-9a-f]{4})$') { return }
    $v = $Matches[1]; $p = $Matches[2]; $uuid = ''; $one = ''
    Set-Remote 'none'
    VBox list usbhost
    foreach ($l in $out) { if ($l -match '^UUID:\s+(\S+)') { $one = $Matches[1]; $vendor = '' } elseif ($l -match '^VendorId:\s+0x([0-9a-f]{4})') { $vendor = $Matches[1] } elseif ($l -match '^ProductId:\s+0x([0-9a-f]{4})' -and $vendor -eq $v -and $Matches[1] -eq $p) { $uuid = $one } }
    if (-not $uuid) { Say 'The remote is not plugged in, so it was not connected.' Yellow; return }
    VBox controlvm $tv usbattach $uuid
    if ($code -ne 0) { Say "The remote could not be connected: $($out -join ' ')" Yellow; return }
    $st = @{ Left = 20 }
    $f = New-Object Windows.Forms.Form -Property @{ Text = 'SmartTV OS'; ClientSize = '560,210'; StartPosition = 'CenterScreen'; TopMost = $true; FormBorderStyle = 'FixedDialog'; MaximizeBox = $false; Font = New-Object Drawing.Font('Segoe UI', 11) }
    $l = New-Object Windows.Forms.Label -Property @{ Text = "Do your PC's mouse and keyboard still work?"; Location = '20,18'; Size = '520,34'; Font = New-Object Drawing.Font('Segoe UI Semibold', 15) }
    $c = New-Object Windows.Forms.Label -Property @{ Text = 'Try the remote on the TV too. It goes back to Windows in 20 seconds unless you keep it.'; Location = '20,62'; Size = '520,60' }
    $ok = New-Object Windows.Forms.Button -Property @{ Text = 'Yes, keep it'; Location = '400,150'; Size = '140,38'; DialogResult = 'OK' }
    $no = New-Object Windows.Forms.Button -Property @{ Text = 'Take it back'; Location = '250,150'; Size = '140,38'; DialogResult = 'Cancel' }
    $f.Controls.AddRange(@($l, $c, $ok, $no))
    $t = New-Object Windows.Forms.Timer -Property @{ Interval = 1000 }
    $t.add_Tick({ $st.Left--; $c.Text = "Try the remote on the TV too. It goes back to Windows in $($st.Left) seconds unless you keep it."; if ($st.Left -le 0) { $f.DialogResult = 'Cancel' } }.GetNewClosure())
    $t.Start(); $r = $f.ShowDialog(); $t.Stop(); $f.Dispose()
    if ($r -eq 'OK') { $s.remote = "${v}:$p"; Set-Remote $s.remote; Say "The remote is connected: $($s.remoteName)" }
    else { VBox controlvm $tv usbdetach $uuid; $s.remote = 'none'; $s.remoteName = 'none'; Say 'The remote was given back to Windows. Choose it again from the icon near the clock.' }
    Save-Settings $s
}

function Set-Power {
    $cpus = [Math]::Max(2, [Math]::Min(4, [int][Math]::Floor([Environment]::ProcessorCount / 2)))
    $total = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
    $mem = if ($total -ge 24GB) { 8192 } elseif ($total -ge 12GB) { 4096 } else { 2560 }
    # 256 MB of video memory is the most VirtualBox allows. Its 3D gives the TV a blank picture, so that stays off.
    VBoxOrStop 'VirtualBox did not accept the settings.' modifyvm $tv --cpus $cpus --memory $mem --graphicscontroller vmsvga --vram 256 --accelerate3d off --usbxhci on --uart1 0x3F8 4 --uartmode1 file $report --audio-controller ac97      # with VirtualBox's HD sound card, videos stop at the first frame
    Say "The TV has $cpus processors, $($mem / 1024) GB of memory."
}

function Start-TV {
    Initialize-Windows
    $s = Get-Settings
    if (-not $s.display) { Select-Display $s }
    if (-not $s.remote) { Select-Remote $s }
    if (-not $s.display) { Stop-Here 'no screen was chosen.' }
    $target = $null; $told = $false
    while (-not $target) {
        $target = Get-Displays | Where-Object { $_.Id -eq $s.display } | Select-Object -First 1
        if (-not $target) { if (-not $told) { Say "Waiting for $($s.displayName)"; $told = $true }; Start-Sleep -Seconds 5 }
    }
    if ((Get-Info 'VMState') -eq 'running') { Say 'The TV is on already.'; Watch-TV $s; return }
    if ((Get-Info 'VMState') -ne 'saved') {
        Set-Remote $s.remote
        # The TV draws in the screen's size. On a 4K screen it draws in half of it, and VirtualBox enlarges that.
        $b = $target.Bounds; $scale = if ($b.Width -ge 3200) { 2 } else { 1 }
        VBox setextradata $tv VBoxInternal/Devices/efi/0/Config/DmiSystemSKU "tvos-$([int]($b.Width / $scale))x$([int]($b.Height / $scale))"
        VBox setextradata $tv GUI/ScaleFactor $scale
    }
    VBox setextradata $tv GUI/Fullscreen true
    VBox setextradata $tv GUI/VirtualScreenToHostScreen0 $target.Index
    VBox setextradata $tv GUI/LastNormalWindowPosition "$($target.Bounds.X + 60),$($target.Bounds.Y + 60),1280,720"
    VBox setextradata $tv GUI/ShowMiniToolBar false
    VBox setextradata global GUI/Input/AutoCapture false      # a click on the TV must not catch the PC's mouse and keyboard
    # Without these two, VirtualBox asks a question on the TV before it fills the screen.
    VBox getextradata global GUI/SuppressMessages
    $quiet = @(if ("$out" -match 'Value:\s*(\S+)') { $Matches[1].Split(',') }) + 'confirmGoingFullscreen', 'remindAboutAutoCapture', 'remindAboutMouseIntegration' | Select-Object -Unique
    VBox setextradata global GUI/SuppressMessages ($quiet -join ',')
    Remove-Item $report -ErrorAction SilentlyContinue
    $before = [TvWin]::GetForegroundWindow()
    VBoxOrStop 'the TV did not start.' startvm $tv --type gui
    for ($i = 0; $i -lt 12; $i++) { Start-Sleep -Milliseconds 500; if ($before -ne [IntPtr]::Zero) { [void][TvWin]::SetForegroundWindow($before) } }    # typing stays with Windows
    Say "The TV is on, at $($target.Text). Remote: $($s.remoteName)"
    if ($s.remote -like 'try *') { Start-Sleep -Seconds 40; Confirm-Remote $s }      # the TV drops a device that comes while it starts
    Watch-TV $s
}

# Keeps Windows off the TV's screen until the TV is turned off. Only one at a time.
function Watch-TV($s) {
    $lock = New-Object Threading.Mutex($false, 'SmartTV-watch')
    try { if (-not $lock.WaitOne(0)) { return } } catch [Threading.AbandonedMutexException] { }
    # VirtualBox hides its command line, so look at the window's title. A machine is a chain of three processes; the last has
    # the window. With the window hidden there is no title: then the only machine that runs is the TV.
    $p = $null
    for ($i = 0; $i -lt 20 -and -not $p; $i++) {
        if ($i) { Start-Sleep -Milliseconds 500 }
        $all = @(Get-CimInstance Win32_Process -Filter "Name='VirtualBoxVM.exe'")
        $ends = @($all | Where-Object { $all.ParentProcessId -notcontains $_.ProcessId })
        $p = $ends | Where-Object { (Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue).MainWindowTitle -like "$tv ``[*" } | Select-Object -First 1
        if (-not $p -and $i -ge 10 -and $ends.Count -eq 1) { $p = $ends[0] }
    }
    if (-not $p) { Say 'The TV runs, but its window was not found.'; return }
    Write-Host 'The TV screen is kept free while the TV is on. Use the icon near the clock to change that. You can minimize this window.'
    [TvGuard]::Run($s.display, $tv, $p.ProcessId, (Join-Path $base 'SmartTV.ps1'))
    # A start from VirtualBox itself does not look at the screen, and would show the TV zoomed in if 4K was the last one.
    for ($i = 0; $i -lt 20 -and (Get-Info 'VMState') -notin 'poweroff', 'aborted', 'saved'; $i++) { Start-Sleep -Milliseconds 500 }
    if ((Get-Info 'VMState') -in 'poweroff', 'aborted') { VBox setextradata $tv GUI/ScaleFactor 1 }
    Say 'The TV is off. Everything is back to normal.'
}

# A shortcut that starts the TV straight away, without the menu.
function New-StartLink($lnk) {
    $l = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
    $l.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $l.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $base 'SmartTV.ps1')`" start"
    $l.WindowStyle = 7; $l.Save()
}

function Set-Autostart($on) {
    $lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'SmartTV OS.lnk'
    if (-not $on) { Remove-Item $lnk -ErrorAction SilentlyContinue; Say 'The TV no longer starts with Windows.'; return }
    New-StartLink $lnk
    Say 'The TV starts with Windows.'
}

function Backup-TV {
    $disk = Get-Info 'SATA-ImageUUID-0-0'
    if (-not $disk) { Stop-Here "the disk of '$tv' was not found." }
    if (Get-ChildItem (Join-Path $base 'backup') -Filter '*.vdi' -ErrorAction SilentlyContinue) { Say 'There is a backup of the TV already.'; return }
    VBox showmediuminfo disk $disk
    $size = 0; if ("$out" -match 'Size on disk:\s*(\d+) MBytes') { $size = [int64]$Matches[1] * 1MB }
    if ((Get-PSDrive $base.Substring(0, 1)).Free -lt $size + 8GB) { Stop-Here "there is not enough free space for a backup ($([int]($size / 1GB)) GB)." }
    $to = Join-Path $base "backup\SmartTV-$(Get-Date -Format yyyy-MM-dd).vdi"
    New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
    Say 'Copying the TV to a backup, with its settings and sign-ins'
    VBoxOrStop 'the backup failed.' clonemedium disk $disk $to --format VDI
    VBox closemedium disk $to      # VirtualBox forgets the copy, the file stays
    Say "Backup: $to"
}

function Invoke-Setup {
    Initialize-Windows
    if ((Get-Info 'VMState') -notin 'poweroff', 'aborted') { Stop-Here "turn '$tv' off first, with its own power menu." }
    Backup-TV
    Set-Power
    if ($PSScriptRoot -ne $base) { foreach ($f in 'SmartTV.ps1', 'SmartTV.cmd') { Copy-Item (Join-Path $PSScriptRoot $f) $base -Force } }
    $s = Get-Settings; Select-Display $s; Select-Remote $s
    Set-Autostart $true
    $l = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'SmartTV OS.lnk')); $l.TargetPath = Join-Path $base 'SmartTV.cmd'; $l.Save()
    New-StartLink (Join-Path ([Environment]::GetFolderPath('Desktop')) 'SmartTV OS.lnk')
    Start-TV
}

try {
    $vbm = @($env:VBOX_MSI_INSTALL_PATH, "$env:ProgramFiles\Oracle\VirtualBox") | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'VBoxManage.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $vbm) { Stop-Here 'VirtualBox is not installed.' }
    $tv = Find-TV
    if ($Do -eq 'menu') {
        Write-Host "SmartTV OS`n`n  1  Set up: backup, more power, screen, remote, start with Windows`n  2  Start the TV`n  3  Choose the screen and the remote again`n  4  Start with Windows: on`n  5  Start with Windows: off"
        $Do = switch ((Read-Host "`nType a number and press Enter").Trim()) { '1' { 'setup' } '2' { 'start' } '3' { 'choose' } '4' { 'auto-on' } '5' { 'auto-off' } default { '' } }
    }
    switch ($Do) {
        'setup' { Invoke-Setup }
        'start' { Start-TV }
        'choose' { Initialize-Windows; $s = Get-Settings; Select-Display $s; Select-Remote $s; if ((Get-Info 'VMState') -eq 'running') { Confirm-Remote $s; Say 'A new screen counts from the next start of the TV.' } }
        'stop' { VBox controlvm $tv acpipowerbutton }
        'auto-on' { Set-Autostart $true }
        'auto-off' { Set-Autostart $false }
    }
} catch { if ("$_" -ne 'stopped') { Say "Stopped: $_" Red }; exit 1 }
