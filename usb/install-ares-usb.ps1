# install-ares-usb.ps1 — Windows entry point for the Ares live-USB installer.
#
# Windows itself cannot write the raw hybrid image the way the Linux writer
# does, so this script is a RELAY: it verifies WSL2 is present and then runs
# the real installer (usb/install-ares-usb.sh) inside WSL, passing through any
# arguments. The bash side self-elevates with sudo; this script does not need
# to run elevated.
#
# NOTE: no pwsh exists on the build host, so this file is STATIC-REVIEW ONLY
# (written for Windows PowerShell 5.1+ compatibility: approved verbs, no
# pwsh-7-only syntax such as ternaries or null-coalescing). It has not been
# executed here.
#
# Usage (from an ordinary PowerShell prompt):
#   iex (iwr -useb https://github.com/Thaeland/ares/releases/download/usb-live-5.5.7/install-ares-usb.ps1)
# or after saving the file:
#   .\install-ares-usb.ps1                       # interactive installer in WSL
#   .\install-ares-usb.ps1 -ExtraArgs @('--device','/dev/sdX','--flavor','iso')

[CmdletBinding()]
param(
    # Base URL that serves install-ares-usb.sh and the release assets.
    [string]$BaseUrl = 'https://github.com/Thaeland/ares/releases/download/usb-live-5.5.7',

    # Arguments forwarded verbatim to install-ares-usb.sh inside WSL,
    # e.g. @('--device','/dev/sdb','--flavor','iso','--tailscale-key','tskey-...').
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = 'Stop'

function Test-WslInstalled {
    # `wsl.exe --status` exits non-zero when WSL is not installed/enabled.
    # `wsl.exe -l -q` additionally proves at least one distro exists.
    $null = & wsl.exe --status 2>$null
    if ($LASTEXITCODE -ne 0) { return $false }
    $distros = & wsl.exe -l -q 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $distros) { return $false }
    return $true
}

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    Write-Host 'WSL (wsl.exe) was not found on this system.' -ForegroundColor Red
    Write-Host 'Install it with an elevated PowerShell:  wsl --install'
    Write-Host 'Then reboot, open the Start-menu "Ubuntu" (or your distro) once to'
    Write-Host 'finish setup, and re-run this script.'
    exit 1
}

if (-not (Test-WslInstalled)) {
    Write-Host 'WSL is present but not fully installed, or no distro exists yet.' -ForegroundColor Red
    Write-Host 'From an elevated PowerShell run:  wsl --install'
    Write-Host 'After it finishes, open your distro once, create the account, then'
    Write-Host 're-run this script.'
    exit 1
}

# Confirm bash exists in the default distro (all stock WSL distros have it).
$null = & wsl.exe -e bash -c 'command -v bash curl sha256sum sfdisk' 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host 'The default WSL distro is missing required tools (bash/curl/sha256sum/sfdisk).' -ForegroundColor Red
    Write-Host 'Inside the distro run:  sudo apt update && sudo apt install -y curl dosfstools e2fsprogs util-linux'
    exit 1
}

Write-Host "Relaying into WSL: fetching $BaseUrl/install-ares-usb.sh and running it."
Write-Host 'The installer will ask for sudo, pick the artifact flavor and the USB'
Write-Host 'device, and type-to-confirm the target. USB sticks passed through'
Write-Host 'WSL2 appear as /dev/sdX inside the distro.'

# Build the remote command. ExtraArgs are single-quoted for the inner bash so
# spaces survive; the installer reads all prompts from /dev/tty, which WSL maps
# to the current console, so `wsl bash -c` (not an interactive shell) is fine.
$quoted = @()
foreach ($a in $ExtraArgs) {
    $quoted += ("'" + ($a -replace "'", "'\''") + "'")
}
$argStr = ($quoted -join ' ')
$remote = "curl -fsSL $BaseUrl/install-ares-usb.sh | bash -s -- $argStr"

& wsl.exe -e bash -c $remote
$rc = $LASTEXITCODE
if ($rc -ne 0) {
    Write-Host "Installer exited with code $rc." -ForegroundColor Red
    exit $rc
}
Write-Host 'Done. Eject safely, then see docs/portable-ares.md section 3 for first-boot steps.'
exit 0
