<#
.SYNOPSIS
    Attach the Realtek RTL8192EU Wi-Fi adapter to WSL2 via usbipd-win.

.DESCRIPTION
    The one-time sharing step ("usbipd bind --busid <ID>") requires an elevated
    PowerShell. Attaching is per WSL boot / replug and does not require admin.

    Installation: winget install usbipd
    First time (admin): usbipd bind --busid <BUSID>

.PARAMETER BusId
    usbipd bus id (for example "1-5"). If omitted, the adapter is detected by
    its USB hardware ID.

.PARAMETER HardwareId
    USB hardware ID to detect (default 2357:0109 = TP-Link TL-WN823N v2/v3).
#>
param(
    [string]$BusId = "",
    [string]$HardwareId = "2357:0109"
)

$ErrorActionPreference = "Stop"

$usbipd = "C:\Program Files\usbipd-win\usbipd.exe"
if (-not (Test-Path -LiteralPath $usbipd)) {
    $cmd = Get-Command usbipd.exe -ErrorAction SilentlyContinue
    if ($cmd) {
        $usbipd = $cmd.Source
    } else {
        throw "usbipd-win is not installed. Install it with: winget install usbipd"
    }
}

if (-not $BusId) {
    $match = & $usbipd list | Select-String -SimpleMatch $HardwareId | Select-Object -First 1
    if (-not $match) {
        throw "No USB device with ID $HardwareId found. Is the adapter plugged in?"
    }
    $BusId = ($match.Line.Trim() -split '\s+')[0]
    Write-Host "Found $HardwareId on busid $BusId"
}

& $usbipd attach --wsl --busid $BusId
if ($LASTEXITCODE -ne 0) {
    throw "usbipd attach failed (rc=$LASTEXITCODE). If the device is not shared yet, run in an elevated PowerShell: usbipd bind --busid $BusId"
}
