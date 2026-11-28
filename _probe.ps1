$ErrorActionPreference = 'Stop'
Set-Location 'C:\GNS_LABS\new_tasks\do2-linuxnetwork-lab\do2-linuxnetwork-lab'
. .\lab.ps1 help | Out-Null
Write-Output ("interactive-session-detected: " + [Environment]::UserInteractive)
try {
    $rel = Save-TerminalEvidenceScreenshot 1 99 "probe" "ws1" "ipcalc 192.167.38.54/13" "probe"
    $fi = Get-Item (Join-Path (Get-Location) $rel)
    Write-Output ("OK rel={0} bytes={1}" -f $rel, $fi.Length)
}
catch {
    Write-Output ("FAIL: " + $_.Exception.Message)
}
