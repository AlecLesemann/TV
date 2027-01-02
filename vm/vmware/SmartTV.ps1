# SmartTV OS in VMware Workstation on Windows. Run through SmartTV.cmd.
#   setup    copy the VirtualBox TV (or make a new one), update the copy, choose display and remote, start with Windows
#   start    open the TV on the chosen display; waits while that display is not connected
#   choose   choose display and remote again
#   auto-on, auto-off   start with Windows, or not
# Everything lives in %LOCALAPPDATA%\SmartTV. Needs no administrator rights, and changes nothing in Windows but one
# shortcut in the Startup folder and one in the Start menu. The VirtualBox TV is only read.
param([string]$Do = 'menu')
$ErrorActionPreference = 'Stop'
$home_ = Join-Path $env:LOCALAPPDATA 'SmartTV'
$vmx = Join-Path $home_ 'TV\SmartTV.vmx'
$disk = Join-Path $home_ 'TV\SmartTV.vmdk'
$settings = Join-Path $home_ 'settings.json'
$log = Join-Path $home_ 'log.txt'
$graphicsMB = 1024          # Alec's limit

function Say($text, $color = 'Gray') { Write-Host $text -ForegroundColor $color; if (Test-Path $home_) { Add-Content $log "$(Get-Date -Format s) $text" } }
function Stop-Here($text) { Say "Stopped: $text" Red; throw 'stopped' }

# ---- VMware ----

function Get-VMware {
    $dirs = @()
    foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node\VMware, Inc.\VMware Workstation', 'HKLM:\SOFTWARE\VMware, Inc.\VMware Workstation') {
        $p = (Get-ItemProperty $k -ErrorAction SilentlyContinue).InstallPath; if ($p) { $dirs += $p }
    }
    $dirs += "${env:ProgramFiles(x86)}\VMware\VMware Workstation", "$env:ProgramFiles\VMware\VMware Workstation"
    $dirs | Where-Object { Test-Path (Join-Path $_ 'vmrun.exe') } | Select-Object -First 1
}
function Test-Running($file) { (& $vmrun -T ws list) -contains $file }

function Write-Vmx($file, $extra) {
    $cpus = [Math]::Max(2, [Math]::Min(8, [int][Math]::Floor([Environment]::ProcessorCount / 2)))
    $total = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
    $mem = if ($total -ge 24GB) { 8192 } elseif ($total -ge 12GB) { 4096 } else { 2560 }
    $v = [ordered]@{
        '.encoding' = 'UTF-8'; 'config.version' = '8'; 'virtualHW.version' = '19'; 'displayName' = 'SmartTV OS'; 'guestOS' = 'ubuntu-64'
        'firmware' = 'efi'; 'uefi.secureBoot.enabled' = 'FALSE'; 'memsize' = "$mem"; 'numvcpus' = "$cpus"; 'cpuid.coresPerSocket' = "$cpus"
        'pciBridge0.present' = 'TRUE'
        'pciBridge4.present' = 'TRUE'; 'pciBridge4.virtualDev' = 'pcieRootPort'; 'pciBridge4.functions' = '8'
        'pciBridge5.present' = 'TRUE'; 'pciBridge5.virtualDev' = 'pcieRootPort'; 'pciBridge5.functions' = '8'
        'vmci0.present' = 'TRUE'; 'hpet0.present' = 'TRUE'; 'floppy0.present' = 'FALSE'
        'mks.enable3d' = 'TRUE'; 'svga.autodetect' = 'TRUE'; 'svga.graphicsMemoryKB' = "$($graphicsMB * 1024)"
        'sata0.present' = 'TRUE'
        'sound.present' = 'TRUE'; 'sound.virtualDev' = 'hdaudio'; 'sound.autoDetect' = 'TRUE'; 'sound.fileName' = '-1'
        # Bridged: the TV has its own address on the home network, as on a real PC.
        'ethernet0.present' = 'TRUE'; 'ethernet0.connectionType' = 'bridged'; 'ethernet0.virtualDev' = 'e1000e'; 'ethernet0.addressType' = 'generated'
        'usb.present' = 'TRUE'; 'ehci.present' = 'TRUE'; 'usb_xhci.present' = 'TRUE'
        'usb.generic.allowHID' = 'TRUE'; 'usb.generic.allowLastHID' = 'TRUE'; 'usb.generic.autoconnect' = 'FALSE'
        'gui.exitAtPowerOff' = 'TRUE'; 'msg.autoAnswer' = 'TRUE'; 'tools.syncTime' = 'TRUE'
    }
    foreach ($k in $extra.Keys) { $v[$k] = $extra[$k] }
    # VMware adds lines of its own, such as the network address: keep those.
    $old = [ordered]@{}
    if (Test-Path $file) { foreach ($l in Get-Content $file) { if ($l -match '^\s*([^#=\s]+)\s*=\s*"(.*)"') { $old[$Matches[1]] = $Matches[2] } } }
    foreach ($k in @($old.Keys)) { if ($k -like 'usb.autoConnect.*') { $old.Remove($k) } }
    foreach ($k in $v.Keys) { $old[$k] = $v[$k] }
    [IO.File]::WriteAllLines($file, [string[]]($old.Keys | ForEach-Object { "$_ = `"$($old[$_])`"" }))
}

# ---- Displays and remotes ----

function Initialize-Windows {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    if ('TvWin' -as [type]) { return }
    Add-Type @'
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class TvWin {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] public struct DD { public int cb; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Text; public int Flags; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key; }
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplayDevices(string dev, uint i, ref DD d, uint flags);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int how);
  [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int ht, uint flags);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  // The screen plugged into \\.\DISPLAYn, as a name that stays the same: \\?\DISPLAY#ACI27F3#5&...
  public static string Monitor(string display) { var d = new DD(); d.cb = Marshal.SizeOf(d); return EnumDisplayDevices(display, 0, ref d, 1) ? d.Id : ""; }
}
'@
    [void][TvWin]::SetProcessDPIAware()
}

function Get-Displays {
    $names = @{}
    try { foreach ($m in Get-CimInstance -Namespace root\wmi WmiMonitorID) { $names[($m.InstanceName -replace '_\d+$', '').ToUpper()] = -join ($m.UserFriendlyName | Where-Object { $_ } | ForEach-Object { [char]$_ }) } } catch { }
    foreach ($s in [Windows.Forms.Screen]::AllScreens) {
        $id = [TvWin]::Monitor($s.DeviceName)
        $key = (($id -replace '^\\\\\?\\', '' -replace '#\{.*$', '') -replace '#', '\').ToUpper()
        $name = if ($names[$key]) { $names[$key] } else { $s.DeviceName.TrimStart('\', '.') }
        [pscustomobject]@{ Id = $id; Bounds = $s.Bounds; Text = "$name, $($s.Bounds.Width) x $($s.Bounds.Height)$(if ($s.Primary) { ', main screen' })" }
    }
}

# One entry for each USB device that types or points. The PC's own are listed too, as only a person knows which is which.
function Get-Remotes {
    $inputs = Get-CimInstance Win32_PnPEntity -Filter "PNPClass='Keyboard' OR PNPClass='Mouse'" | Where-Object { $_.DeviceID -match 'VID_([0-9A-F]{4})&PID_([0-9A-F]{4})' }
    $seen = @{}
    foreach ($d in $inputs) {
        $null = $d.DeviceID -match 'VID_([0-9A-F]{4})&PID_([0-9A-F]{4})'; $id = "$($Matches[1]):$($Matches[2])".ToLower()
        if ($seen[$id]) { continue }
        $usb = @(Get-CimInstance Win32_PnPEntity -Filter "DeviceID LIKE 'USB\\VID_$($Matches[1])&PID_$($Matches[2])\\%'")[0]
        $name = ''
        if ($usb) { $name = (Get-PnpDeviceProperty -InstanceId $usb.DeviceID -KeyName DEVPKEY_Device_BusReportedDeviceDesc -ErrorAction SilentlyContinue).Data; if (-not $name) { $name = $usb.Name } }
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
    $d = Show-Picker 'Where should the TV open?' 'Choose the screen. Turn the TV on first; if it is missing, press Look again. This is remembered.' @(Get-Displays) { Get-Displays }
    if ($d) { $s.display = $d.Id; $s.displayName = $d.Text; Save-Settings $s }
}
function Select-Remote($s) {
    $list = { @(Get-Remotes) + [pscustomobject]@{ Id = 'none'; Text = 'No remote for now' } }
    $d = Show-Picker 'Which one is the remote?' "Plug in the remote's USB dongle. While the TV is on, the device you choose works only there. Do not choose your PC's own keyboard or mouse." @(& $list) $list
    if ($d) { $s.remote = $d.Id; $s.remoteName = $d.Text; Save-Settings $s }
}

# ---- Start ----

function Get-TvWindow { Get-Process vmware -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1 }

function Start-TV {
    Initialize-Windows
    if (-not (Test-Path $vmx)) { Stop-Here 'the TV is not set up yet. Run SmartTV.cmd and choose 1.' }
    if (Test-Running $vmx) { Say 'The TV is already on.'; return }
    $s = Get-Settings
    if (-not $s.display) { Select-Display $s }
    if (-not $s.remote) { Select-Remote $s }
    if (-not $s.display) { Stop-Here 'no display was chosen.' }
    $target = $null; $told = $false
    while (-not $target) {
        $target = Get-Displays | Where-Object { $_.Id -eq $s.display } | Select-Object -First 1
        if (-not $target) { if (-not $told) { Say "Waiting for $($s.displayName)"; $told = $true }; Start-Sleep -Seconds 5 }
    }
    $extra = @{ 'gui.fullScreenAtPowerOn' = 'TRUE'; 'gui.viewModeAtPowerOn' = 'fullscreen' }
    if ($s.remote -match '^([0-9a-f]{4}):([0-9a-f]{4})$') { $extra['usb.autoConnect.device0'] = "0x$($Matches[1]):0x$($Matches[2])" }
    Write-Vmx $vmx $extra
    # The window goes to the TV before the machine starts, since it fills the screen it is on.
    $before = [TvWin]::GetForegroundWindow()
    Start-Process (Join-Path $vmware 'vmware.exe') "`"$vmx`""
    $w = $null; for ($i = 0; $i -lt 60 -and -not $w; $i++) { Start-Sleep -Milliseconds 500; $w = Get-TvWindow }
    if (-not $w) { Stop-Here 'VMware did not open.' }
    Start-Sleep -Seconds 1
    $b = $target.Bounds
    [void][TvWin]::ShowWindow($w.MainWindowHandle, 9)
    [void][TvWin]::SetWindowPos($w.MainWindowHandle, [IntPtr]::Zero, $b.X + 40, $b.Y + 40, $b.Width - 80, $b.Height - 80, 0x14)
    $r = & $vmrun -T ws start $vmx gui 2>&1
    if ($LASTEXITCODE -ne 0) { Stop-Here "VMware could not start the TV. $r" }
    Start-Sleep -Seconds 4
    if ($before -ne [IntPtr]::Zero) { [void][TvWin]::SetForegroundWindow($before) }    # typing stays with Windows
    Say "The TV is on, at $($target.Text). Remote: $($s.remoteName)"
}

# ---- Set up ----

function Get-VBoxTv {
    $script:vbm = @($env:VBOX_MSI_INSTALL_PATH, "$env:ProgramFiles\Oracle\VirtualBox") | Where-Object { $_ } | ForEach-Object { Join-Path $_ 'VBoxManage.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $vbm) { return }
    foreach ($l in & $vbm list vms) {
        if ($l -match '^"(SmartTV OS(?: \d+)?)" \{') {
            $name = $Matches[1]; $info = & $vbm showvminfo $name --machinereadable
            $uuid = ($info | Where-Object { $_ -match '^"SATA-ImageUUID-0-0"="(.+)"' } | ForEach-Object { $Matches[1] })
            $state = ($info | Where-Object { $_ -match '^VMState="(.+)"' } | ForEach-Object { $Matches[1] })
            if ($uuid) { [pscustomobject]@{ Name = $name; Disk = $uuid; State = $state } }
        }
    }
}

function Copy-VBoxTv($tv) {
    if ($tv.State -notin 'poweroff', 'aborted') { Stop-Here "turn off '$($tv.Name)' in VirtualBox first, with the TV's own power menu." }
    Say "Copying '$($tv.Name)' from VirtualBox, with its settings and sign-ins. The original is not changed."
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    & $vbm clonemedium disk $tv.Disk $disk --format VMDK 2>&1 | ForEach-Object { "$_" } | Add-Content $log
    $code = $LASTEXITCODE
    if (Test-Path $disk) { & $vbm closemedium disk $disk 2>&1 | Out-Null }    # VirtualBox forgets the copy, the file stays
    $ErrorActionPreference = $old
    if ($code -ne 0) { Stop-Here "the copy failed. See $log" }
}

# Starts the machine from the disc image; the person presses Enter on "Update your TV" or "Erase and install".
function Invoke-Medium($iso, $what) {
    $file = Join-Path $home_ 'TV\SmartTV-setup.vmx'; $report = Join-Path $home_ 'TV\report.txt'
    Remove-Item $file, $report, (Join-Path $home_ 'TV\SmartTV-setup.nvram') -ErrorAction SilentlyContinue
    Write-Vmx $file @{ 'displayName' = 'SmartTV OS setup'; 'sata0:1.present' = 'TRUE'; 'sata0:1.fileName' = $disk; 'sata0:0.present' = 'TRUE'; 'sata0:0.deviceType' = 'cdrom-image'; 'sata0:0.fileName' = $iso
        'bios.bootDeviceClasses' = 'allow:cd'; 'bios.bootOrder' = 'cdrom'; 'serial0.present' = 'TRUE'; 'serial0.fileType' = 'file'; 'serial0.fileName' = $report; 'nvram' = 'SmartTV-setup.nvram' }
    & $vmrun -T ws start $file gui | Out-Null
    Say $what Cyan
    Start-Sleep -Seconds 10
    while (Test-Running $file) { Start-Sleep -Seconds 2 }
    (Test-Path $report) -and ((Get-Content $report -Raw) -match 'tvos-updated')
}

function Set-Autostart($on) {
    $shell = New-Object -ComObject WScript.Shell
    $lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'SmartTV OS.lnk'
    if (-not $on) { Remove-Item $lnk -ErrorAction SilentlyContinue; Say 'The TV no longer starts with Windows.'; return }
    $l = $shell.CreateShortcut($lnk)
    $l.TargetPath = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $l.Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$(Join-Path $home_ 'SmartTV.ps1')`" start"
    $l.WindowStyle = 7; $l.Save()
    Say 'The TV starts with Windows.'
}

function Invoke-Setup($iso) {
    Initialize-Windows
    New-Item -ItemType Directory -Force (Join-Path $home_ 'TV') | Out-Null
    if (Test-Path $disk) { Say 'The TV is already in VMware, so only its settings are chosen again.' }
    else {
        $free = (Get-PSDrive $env:LOCALAPPDATA.Substring(0, 1)).Free
        if ($free -lt 15GB) { Stop-Here 'there is less than 15 GB free on this drive.' }
        $tv = @(Get-VBoxTv)[-1]
        if ($tv) { Copy-VBoxTv $tv; $ok = Invoke-Medium $iso 'In the VMware window, wait for "Update your TV", press Enter, and press Enter again when it is done.'
            if (-not $ok) { Say 'The copy was not updated, so it keeps its old version for now.' Yellow } }
        else {
            & (Join-Path $vmware 'vmware-vdiskmanager.exe') -c -s 40GB -a lsilogic -t 0 $disk | Out-Null
            [void](Invoke-Medium $iso 'In the VMware window, choose Continue, the disk, and Erase and install. Only the virtual disk is erased. Turn the TV off afterwards.')
        }
    }
    Write-Vmx $vmx @{ 'sata0:0.present' = 'TRUE'; 'sata0:0.fileName' = 'SmartTV.vmdk' }
    foreach ($f in 'SmartTV.ps1', 'SmartTV.cmd') { $from = Join-Path $PSScriptRoot $f; if ((Test-Path $from) -and $PSScriptRoot -ne $home_) { Copy-Item $from $home_ -Force } }
    $s = Get-Settings; Select-Display $s; Select-Remote $s
    Set-Autostart $true
    $l = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path ([Environment]::GetFolderPath('Programs')) 'SmartTV OS.lnk')); $l.TargetPath = Join-Path $home_ 'SmartTV.cmd'; $l.Save()
    Start-TV
}

try {
    $vmware = Get-VMware
    if (-not $vmware) { Stop-Here 'VMware Workstation is not installed.' }
    $vmrun = Join-Path $vmware 'vmrun.exe'
    if ($Do -eq 'menu') {
        Write-Host "SmartTV OS`n`n  1  Set up the TV in VMware`n  2  Start the TV`n  3  Choose the screen and the remote again`n  4  Start with Windows: on`n  5  Start with Windows: off"
        $Do = switch ((Read-Host "`nType a number and press Enter").Trim()) { '1' { 'setup' } '2' { 'start' } '3' { 'choose' } '4' { 'auto-on' } '5' { 'auto-off' } default { '' } }
    }
    switch ($Do) {
        'setup' {
            $iso = Get-ChildItem $PSScriptRoot, (Join-Path $env:USERPROFILE 'Downloads') -Filter 'SmartTV-OS-*.iso' -ErrorAction SilentlyContinue | Sort-Object Name | Select-Object -Last 1
            if (-not $iso) { Stop-Here 'the file SmartTV-OS-...iso is not next to this script or in Downloads.' }
            Invoke-Setup $iso.FullName
        }
        'start' { Start-TV }
        'choose' { Initialize-Windows; $s = Get-Settings; Select-Display $s; Select-Remote $s; Say 'This counts from the next start of the TV.' }
        'auto-on' { Set-Autostart $true }
        'auto-off' { Set-Autostart $false }
    }
} catch { if ("$_" -ne 'stopped') { Say "Stopped: $_" Red }; exit 1 }
