@echo off
title SmartTV OS
set "TVSELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "$t=[IO.File]::ReadAllText($env:TVSELF); & ([ScriptBlock]::Create($t.Substring($t.LastIndexOf('#POWERSHELL#')+12)))"
echo.
pause
exit /b
#POWERSHELL#
# Joins the 3 parts of the TV, adds it to VirtualBox and starts it.
# Needs no administrator rights. An existing TV is only started, never replaced.
$ErrorActionPreference = 'Stop'
$name = 'SmartTV OS'
$file = 'SmartTV-OS-0.2.0.ova'
$hash = 'F515023A6F00E4F8D88382545A8D86ED184D5B896EB2408A7D63954EBBA407C2'

function Stop-Here($text) { Write-Host "`nStopped: $text" -ForegroundColor Red; throw 'stopped' }
# VBoxManage writes its progress to the error stream, which must not end the script.
function VBox {
    $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    $script:out = & $vbm @args 2>&1 | ForEach-Object { "$_" }
    $script:code = $LASTEXITCODE; $ErrorActionPreference = $old
}
function VBoxOrStop($what) { VBox @args; if ($code -ne 0) { Stop-Here "$what`n$($out -join "`n")" } }

try {
    $vbm = @($env:VBOX_MSI_INSTALL_PATH, "$env:ProgramFiles\Oracle\VirtualBox") | Where-Object { $_ } |
        ForEach-Object { Join-Path $_ 'VBoxManage.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
    if (-not $vbm) { Stop-Here 'VirtualBox is not installed. Install it from https://www.virtualbox.org/wiki/Downloads and run this again.' }

    VBox list vms
    $have = @($out | Where-Object { $_ -match ('^"(' + [regex]::Escape($name) + '( \d+)?)" \{') } | ForEach-Object { $_.Split('"')[1] })
    if ($have) {
        $name = $have[-1]
        Write-Host "The TV is already in VirtualBox, so it is only started."
    } else {
        $here = Split-Path $env:TVSELF
        $dirs = @($here, "$env:USERPROFILE\Downloads") | Select-Object -Unique
        $dir = $dirs | Where-Object { (Test-Path "$_\$file.part1") -and (Test-Path "$_\$file.part2") -and (Test-Path "$_\$file.part3") } | Select-Object -First 1
        if (-not $dir) { Stop-Here "Put $file.part1, .part2 and .part3 in the same folder as this script, and run it again." }
        $ova = Join-Path $env:TEMP $file
        Write-Host 'Joining the 3 parts'
        $to = [IO.File]::Create($ova)
        try { foreach ($i in 1..3) { $from = [IO.File]::OpenRead((Join-Path $dir "$file.part$i")); try { $from.CopyTo($to) } finally { $from.Dispose() } } } finally { $to.Dispose() }
        Write-Host 'Checking the file'
        if ((Get-FileHash $ova -Algorithm SHA256).Hash -ne $hash) { Remove-Item $ova; Stop-Here 'One of the parts is incomplete. Download the 3 parts again.' }

        $pc = Get-CimInstance Win32_ComputerSystem
        $cpus = [Math]::Max(1, [Math]::Min(4, [int][Math]::Floor($pc.NumberOfLogicalProcessors / 2)))
        $mem = if ($pc.TotalPhysicalMemory -lt 7GB) { 2560 } else { 4096 }
        # A folder can be left from a TV that is no longer in VirtualBox. It is not touched: this TV gets the next free name.
        VBox list systemproperties
        $folder = @($out | Where-Object { $_ -match '^Default machine folder:' } | ForEach-Object { ($_ -split ':', 2)[1].Trim() })[0]
        if (-not $folder) { $folder = Join-Path $env:USERPROFILE 'VirtualBox VMs' }
        $first = $name; $n = 1
        while (Test-Path -LiteralPath (Join-Path $folder $name)) { $n++; $name = "$first $n" }
        if ($n -gt 1) { Write-Host "There is an older '$first' folder in $folder. It is kept, and this TV is called '$name'." }
        Write-Host 'Adding the TV to VirtualBox. This takes a few minutes.'
        try { VBoxOrStop 'VirtualBox could not import the TV.' import $ova --vsys 0 --vmname $name --cpus $cpus --memory $mem }
        finally { Remove-Item $ova -ErrorAction SilentlyContinue }
        VBox showvminfo $name --machinereadable
        if (-not ($out -match 'youtube-setup')) { VBoxOrStop 'The port for YouTube could not be set.' modifyvm $name --natpf1 'youtube-setup,tcp,127.0.0.1,47801,,47801' }
        VBoxOrStop 'The picture size could not be set.' setextradata $name VBoxInternal2/EfiGraphicsResolution 1280x720
    }
    VBox showvminfo $name --machinereadable
    if ($out -match '^VMState="running"') { Write-Host 'The TV is already running.' }
    else { VBoxOrStop 'The TV did not start. If the message mentions VT-x or AMD-V, turn on virtualization in the BIOS setup of this PC.' startvm $name --type gui }
    Write-Host "`nDone. Use the arrow keys, Enter and Esc. Turn the TV off with its own power menu." -ForegroundColor Green
} catch { if ("$_" -ne 'stopped') { Write-Host "`nStopped: $_" -ForegroundColor Red } }
