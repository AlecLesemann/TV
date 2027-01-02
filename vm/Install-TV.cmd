@echo off
title SmartTV OS
set "TVSELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText($env:TVSELF); & ([ScriptBlock]::Create($t.Substring($t.LastIndexOf('#POWERSHELL#')+12)))"
echo.
pause
exit /b
#POWERSHELL#
# Joins the parts of the TV's disc image, then either sets up or updates the TV in VirtualBox, or leaves the image
# ready for a USB stick. Needs no administrator rights, and never opens a real disk.
$ErrorActionPreference = 'Stop'
$version = '@VERSION@'
$hash = '@SHA256@'
$parts = @PARTS@
$file = "SmartTV-OS-$version.iso"
$name = 'SmartTV OS'
$helper = 'SmartTV OS update'
$work = Join-Path $env:TEMP 'smarttv-update'

function Stop-Here($text) { Write-Host "`nStopped: $text" -ForegroundColor Red; throw 'stopped' }
# VBoxManage writes its progress to the error stream, which must not end the script.
function VBox {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $script:out = @(& $vbm @args 2>&1 | ForEach-Object { "$_" })
    $script:code = $LASTEXITCODE; $ErrorActionPreference = $old
}
function VBoxOrStop($what) { VBox @args; if ($code -ne 0) { Stop-Here "$what`n$($out -join "`n")" } }
function Get-State($vm) { VBox showvminfo $vm --machinereadable; foreach ($l in $out) { if ($l -match '^VMState="(.+)"') { return $Matches[1] } } }

function Get-Image {
    $dirs = @((Split-Path $env:TVSELF), (Join-Path $env:USERPROFILE 'Downloads')) | Select-Object -Unique
    $good = { param($f) (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash -eq $hash }
    foreach ($d in $dirs) {
        $iso = Join-Path $d $file
        if (Test-Path -LiteralPath $iso) { Write-Host "Checking $file"; if (& $good $iso) { return $iso } }
    }
    $dir = $dirs | Where-Object { $d = $_; -not (1..$parts | Where-Object { -not (Test-Path -LiteralPath (Join-Path $d "$file.part$_")) }) } | Select-Object -First 1
    if (-not $dir) { Stop-Here "Put all $parts parts ($file.part1 to .part$parts) in the same folder as this script, and run it again." }
    $iso = Join-Path $dir $file
    Write-Host "Joining the $parts parts"
    $to = [IO.File]::Create($iso)
    try { foreach ($i in 1..$parts) { $from = [IO.File]::OpenRead((Join-Path $dir "$file.part$i")); try { $from.CopyTo($to) } finally { $from.Dispose() } } } finally { $to.Dispose() }
    Write-Host "Checking $file"
    if (-not (& $good $iso)) { Remove-Item -LiteralPath $iso; Stop-Here "One of the parts is incomplete. Download the $parts parts again." }
    return $iso
}

function New-Machine($vm, $folder) {
    $pc = Get-CimInstance Win32_ComputerSystem
    $cpus = [Math]::Max(1, [Math]::Min(4, [int][Math]::Floor($pc.NumberOfLogicalProcessors / 2)))
    $mem = if ($pc.TotalPhysicalMemory -lt 7GB) { 2560 } else { 4096 }
    VBoxOrStop 'VirtualBox could not make the machine.' createvm --name $vm --ostype Ubuntu_64 --basefolder $folder --register
    # Keep this the same as vm/pack-virtualbox.
    VBoxOrStop 'VirtualBox did not accept the settings.' modifyvm $vm --firmware efi64 --chipset ich9 --memory $mem --cpus $cpus --ioapic on --rtcuseutc on `
        --graphicscontroller vmsvga --vram 128 --accelerate3d off --mouse usbtablet --usbxhci on --audio-driver default --audio-enabled on --audio-out on --audio-controller ac97
    VBoxOrStop 'The disk controller could not be added.' storagectl $vm --name SATA --add sata --controller IntelAhci --portcount 4 --hostiocache on
    VBoxOrStop 'The picture size could not be set.' setextradata $vm VBoxInternal2/EfiGraphicsResolution 1280x720
}

# Adapter 1 puts the TV on the home network with an address of its own. Some Wi-Fi adapters refuse that, so adapter 2
# goes through this PC, and the TV has internet either way.
function Set-Network($vm) {
    $want = ''
    try {
        $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Sort-Object { $_.RouteMetric + $_.InterfaceMetric } | Select-Object -First 1
        $want = (Get-NetAdapter -InterfaceIndex $route.InterfaceIndex).InterfaceDescription
    } catch { }
    VBox list bridgedifs
    $all = @(); $one = $null
    foreach ($l in $out) {
        if ($l -match '^Name:\s+(.+?)\s*$') { $one = @{ Name = $Matches[1]; Up = $false; Ip = '' }; $all += $one }
        elseif ($one -and $l -match '^Status:\s+Up') { $one.Up = $true }
        elseif ($one -and $l -match '^IPAddress:\s+(\S+)') { $one.Ip = $Matches[1] }
    }
    $pick = $all | Where-Object { $_.Name -eq $want } | Select-Object -First 1
    if (-not $pick) { $pick = $all | Where-Object { $_.Up -and $_.Ip -notmatch '^(0\.|169\.254\.|192\.168\.56\.)' } | Select-Object -First 1 }
    foreach ($i in 1, 2) { VBox modifyvm $vm "--natpf$i" delete youtube-setup }
    $nat = 1
    if ($pick) {
        VBoxOrStop 'The network could not be set.' modifyvm $vm --nic1 bridged --nictype1 82540EM --bridgeadapter1 $pick.Name
        Write-Host "The TV uses your network through: $($pick.Name)"
        $nat = 2
    } else { Write-Host 'No network connection was found to share, so the TV goes online through this PC.' }
    VBoxOrStop 'The network could not be set.' modifyvm $vm "--nic$nat" nat "--nictype$nat" 82540EM "--natnet$nat" 10.0.2.0/24
    VBoxOrStop 'The port for YouTube could not be set.' modifyvm $vm "--natpf$nat" 'youtube-setup,tcp,127.0.0.1,47801,,47801'
}

function Remove-Helper {
    VBox list vms
    if ($out -match ('^"' + $helper + '" ')) {
        foreach ($port in 0, 1) { VBox storageattach $helper --storagectl SATA --port $port --device 0 --medium none }
        VBox showvminfo $helper --machinereadable
        if ($out -match '^"SATA-ImageUUID-') { Stop-Here "The machine '$helper' still holds the TV's disk. Close it in VirtualBox and run this again." }
        VBoxOrStop 'The update machine could not be removed.' unregistervm $helper      # never with --delete: that could take the TV's disk too
    }
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}

# A second machine starts from the disc image and writes the new version into the TV's unused system slot. The disk is
# connected only once it runs, as it would otherwise start from that disk.
function Update-TV($vm, $iso) {
    VBox showvminfo $vm --machinereadable
    $disk = $null
    foreach ($l in $out) { if ($l -match '^"SATA-ImageUUID-0-0"="(.+)"') { $disk = $Matches[1] } }
    if (-not $disk) { Stop-Here "The disk of '$vm' was not found." }
    Remove-Helper
    New-Item -ItemType Directory -Force $work | Out-Null
    $report = Join-Path $work 'report.txt'
    New-Machine $helper $work
    VBoxOrStop 'The update machine could not be set up.' modifyvm $helper --nic1 none --uart1 0x3F8 4 --uartmode1 file $report
    VBoxOrStop 'The disc image could not be opened.' storageattach $helper --storagectl SATA --port 0 --device 0 --type dvddrive --medium $iso
    VBoxOrStop 'The update did not start.' startvm $helper --type gui
    Write-Host "`nA window opens with the update. Keep this window open too." -ForegroundColor Cyan
    Start-Sleep -Seconds 30
    VBox storageattach $helper --storagectl SATA --port 1 --device 0 --type hdd --medium $disk --hotpluggable on
    if ($code -ne 0) { $why = $out -join "`n"; VBox controlvm $helper poweroff; Start-Sleep -Seconds 4; Remove-Helper; Stop-Here "The TV's disk could not be connected. Your TV is unchanged.`n$why" }
    Write-Host 'In the TV window, wait for "Update your TV", press Enter, and when it is done press Enter again to turn it off.' -ForegroundColor Cyan
    while ((Get-State $helper) -notin 'poweroff', 'aborted') { Start-Sleep -Seconds 2 }
    Start-Sleep -Seconds 3
    $done = (Test-Path -LiteralPath $report) -and ((Get-Content -LiteralPath $report -Raw) -match ('tvos-updated ' + [regex]::Escape($version)))
    Remove-Helper
    if (-not $done) { Stop-Here 'The update was not finished. Your TV still has its old version. Run this again to repeat it.' }
    VBox setextradata $vm TV/Version $version
    Write-Host 'The TV is updated. Your settings and sign-ins are kept.' -ForegroundColor Green
}

try {
    Write-Host "SmartTV OS $version`n"
    Write-Host '  1  The TV in VirtualBox on this PC: set it up, or update it and keep your sign-ins'
    Write-Host '  2  A USB stick for a real PC, such as the OptiPlex'
    do { $choice = (Read-Host "`nType 1 or 2 and press Enter").Trim() } until ($choice -in '1', '2')
    if ($choice -eq '1') {
        $vbm = @($env:VBOX_MSI_INSTALL_PATH, "$env:ProgramFiles\Oracle\VirtualBox") | Where-Object { $_ } |
            ForEach-Object { Join-Path $_ 'VBoxManage.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
        if (-not $vbm) { Stop-Here 'VirtualBox is not installed. Install it from https://www.virtualbox.org/wiki/Downloads and run this again.' }
    }
    $iso = Get-Image
    if ($choice -eq '2') {
        Write-Host "`nReady: $iso" -ForegroundColor Green
        Write-Host 'Now write this file to the USB stick with balenaEtcher (https://etcher.balena.io). Everything on the stick is erased.'
        Write-Host 'Copying the file onto the stick does not work.'
        return
    }

    VBox list vms
    $have = @($out | Where-Object { $_ -match ('^"(' + [regex]::Escape($name) + '( \d+)?)" \{') } | ForEach-Object { $_.Split('"')[1] })
    if ($have) {
        $name = $have[-1]
        $state = Get-State $name
        VBox getextradata $name TV/Version
        $has = if ("$out" -match 'Value:\s*(\S+)') { $Matches[1] } else { '' }
        if ($has -ne $version) {
            if ($state -notin 'poweroff', 'aborted') { Stop-Here "Turn '$name' off first with its own power menu, then run this again." }
            Update-TV $name $iso
            Set-Network $name
        } else { Write-Host "'$name' already has version $version." }
        if ((Get-State $name) -ne 'running') { VBoxOrStop 'The TV did not start.' startvm $name --type gui }
    } else {
        # A folder can be left from a TV that is no longer in VirtualBox. It is not touched: this TV gets the next free name.
        VBox list systemproperties
        $folder = @($out | Where-Object { $_ -match '^Default machine folder:' } | ForEach-Object { ($_ -split ':', 2)[1].Trim() })[0]
        if (-not $folder) { $folder = Join-Path $env:USERPROFILE 'VirtualBox VMs' }
        $first = $name; $n = 1
        while (Test-Path -LiteralPath (Join-Path $folder $name)) { $n++; $name = "$first $n" }
        if ($n -gt 1) { Write-Host "There is an older '$first' folder in $folder. It is kept, and this TV is called '$name'." }
        New-Machine $name $folder
        $vdi = Join-Path (Join-Path $folder $name) 'SmartTV-OS.vdi'
        VBoxOrStop 'The disk could not be made.' createmedium disk --filename $vdi --size 40960 --format VDI
        VBoxOrStop 'The disk could not be added.' storageattach $name --storagectl SATA --port 0 --device 0 --type hdd --medium $vdi
        VBoxOrStop 'The disc image could not be opened.' storageattach $name --storagectl SATA --port 1 --device 0 --type dvddrive --medium $iso
        Set-Network $name
        VBox setextradata $name TV/Version $version
        VBoxOrStop 'The TV did not start. If the message mentions VT-x or AMD-V, turn on virtualization in the BIOS setup of this PC.' startvm $name --type gui
        Write-Host "`nIn the TV window, choose Continue, the disk, and Erase and install. Only the TV's own virtual disk is erased. Then choose Restart." -ForegroundColor Cyan
        Read-Host 'When the TV says "Welcome to your TV", press Enter here' | Out-Null
        VBox storageattach $name --storagectl SATA --port 1 --device 0 --type dvddrive --medium emptydrive --forceunmount
    }
    Write-Host "`nDone. Use the arrow keys, Enter and Esc. Turn the TV off with its own power menu." -ForegroundColor Green
} catch { if ("$_" -ne 'stopped') { Write-Host "`nStopped: $_" -ForegroundColor Red } }
