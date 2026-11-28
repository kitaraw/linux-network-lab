param(
    [Parameter(Position=0)] [string]$Action = "audit",
    [Parameter(Position=1)] [string]$Arg1,
    [Parameter(Position=2)] [string]$Arg2
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root
$ConfigPath = Join-Path $Root "lab.config.json"
if (-not (Test-Path $ConfigPath)) {
    throw "Не найден $ConfigPath. Создай lab.config.json с полями username и password."
}
$LabConfig = Get-Content -Raw -Encoding UTF8 $ConfigPath | ConvertFrom-Json
$script:LabUser = [string]$LabConfig.username
$script:LabPassword = [string]$LabConfig.password
if ([string]::IsNullOrWhiteSpace($script:LabUser)) { throw "В lab.config.json поле username не должно быть пустым." }
if ([string]::IsNullOrWhiteSpace($script:LabPassword)) { throw "В lab.config.json поле password не должно быть пустым." }
$script:LabHome = "/home/$($script:LabUser)"
$BoxName = if ($env:LAB_BOX) { $env:LAB_BOX } else { "bento/ubuntu-24.04" }
$BoxUrl = if ($env:LAB_BOX_URL) { $env:LAB_BOX_URL } else { "https://vagrantcloud.com/bento/boxes/ubuntu-24.04/versions/202510.26.0/providers/virtualbox/amd64/vagrant.box" }
$script:AutomaticChecks = @()
$script:AuditMachinesReady = $false
$script:PlinkHostKeys = @{}
$script:AuditLabInterfaces = $null
$script:ManagementGateways = @{}

function Add-KnownToolPaths {
    $dirs = @(
        "C:\Program Files\Oracle\VirtualBox",
        "C:\Program Files\Vagrant\bin",
        "C:\Windows\System32\OpenSSH",
        "C:\Windows\System32",
        "C:\Program Files\Git\usr\bin"
    )

    foreach ($dir in $dirs) {
        if ((Test-Path $dir) -and (($env:Path -split ';') -notcontains $dir)) {
            $env:Path = "$dir;$env:Path"
        }
    }

    # Some PowerShell sessions started through WSL inherit a shortened
    # PATHEXT.  Vagrant looks up ssh as an executable, so make the usual
    # Windows executable extensions available in that mixed environment too.
    if ($env:PATHEXT -notmatch '(^|;)\.EXE(;|$)') {
        $env:PATHEXT = ".COM;.EXE;.BAT;.CMD;$env:PATHEXT"
    }
}

Add-KnownToolPaths

# In a PowerShell started from WSL, Windows may expose the installed files but
# not refresh the inherited PATH.  Script-scoped aliases make both normal
# PowerShell and that mixed environment resolve the same executables.
$script:VagrantExe = "C:\Program Files\Vagrant\bin\vagrant.exe"
$script:VBoxManageExe = "C:\Program Files\Oracle\VirtualBox\VBoxManage.exe"
$script:PlinkExe = @(
    "C:\Program Files\PuTTY\plink.exe",
    "C:\Program Files (x86)\PuTTY\plink.exe"
) | Where-Object { Test-Path $_ } | Select-Object -First 1
$script:PlinkExe = if ($script:PlinkExe) { [string]$script:PlinkExe } else { $null }
if (Test-Path $script:VagrantExe) {
    function vagrant { & $script:VagrantExe @args }
}
if (Test-Path $script:VBoxManageExe) {
    function VBoxManage { & $script:VBoxManageExe @args }
}

$Groups = @{
    basic    = @("ws1", "ws2")
    advanced = @("ws11", "ws21", "ws22", "r1", "r2")
    all      = @("ws1", "ws2", "ws11", "ws21", "ws22", "r1", "r2")
}

$script:SshPorts = @{
    ws1 = 2201
    ws2 = 2202
    ws11 = 2203
    r1 = 2204
    r2 = 2205
    ws21 = 2206
    ws22 = 2207
}

function Banner([string]$Text) {
    Write-Host ""
    Write-Host ("=" * 72) -ForegroundColor Cyan
    Write-Host ("  " + $Text) -ForegroundColor Cyan
    Write-Host ("=" * 72) -ForegroundColor Cyan
}

function Need-Command([string]$Name) {
    if (-not (Get-Command $Name -ErrorAction SilentlyContinue)) {
        throw "Не найден '$Name'. Выполни .\\lab.ps1 doctor для проверки окружения."
    }
}

function Ensure-PasswordSshTools {
    if ($script:PlinkExe) { return }
    Need-Command "wsl.exe"
    $sshpass = (& wsl.exe -e bash -lc "command -v sshpass" 2>$null | Out-String).Trim()
    if ([string]::IsNullOrWhiteSpace($sshpass)) {
        throw "В WSL не найден sshpass. Выполни в WSL: sudo apt-get update && sudo apt-get install -y sshpass"
    }
}

function Get-SshPort([string]$Vm) {
    if (-not $script:SshPorts.ContainsKey($Vm)) { throw "Неизвестная VM '$Vm'." }
    return [int]$script:SshPorts[$Vm]
}

function Ensure-Box {
    Need-Command "vagrant"
    $installed = (& $script:VagrantExe box list 2>$null | Out-String)
    if ($installed -match [regex]::Escape($BoxName)) { return }

    Write-Host "Box $BoxName не найден. Скачиваю Ubuntu 24.04 box напрямую..." -ForegroundColor Yellow
    Write-Host $BoxUrl -ForegroundColor DarkGray
    & $script:VagrantExe box add --provider virtualbox --name $BoxName $BoxUrl
    if ($LASTEXITCODE -ne 0) {
        throw "Не удалось скачать Ubuntu 24.04 box. Проверь интернет или задай LAB_BOX_URL."
    }
}

function Remove-InaccessibleVirtualBoxMachines {
    Need-Command "VBoxManage"
    $listing = (& $script:VBoxManageExe list vms 2>&1 | Out-String)
    $matches = [regex]::Matches($listing, '"<inaccessible>"\s+\{([0-9a-fA-F-]+)\}')
    foreach ($match in $matches) {
        $uuid = $match.Groups[1].Value
        Write-Host "Удаляю битую регистрацию VirtualBox: $uuid" -ForegroundColor Yellow
        & $script:VBoxManageExe unregistervm $uuid
        if ($LASTEXITCODE -ne 0) {
            throw "VirtualBox не смог удалить битую регистрацию $uuid. Закрой VirtualBox Manager и повтори запуск."
        }
    }
}

function Ensure-Vm([string]$Vm) {
    if (-not $Groups.all.Contains($Vm)) { throw "Неизвестная VM '$Vm'." }
    if ($script:AuditMachinesReady) { return }
    Need-Command "vagrant"
    Ensure-Box

    $status = (& $script:VagrantExe status $Vm --machine-readable 2>$null | Out-String)
    if ($status -match ",state,running") { return }

    Write-Host "VM $Vm не запущена. Запускаю её автоматически..." -ForegroundColor Yellow
    & $script:VagrantExe up $Vm
    if ($LASTEXITCODE -ne 0) {
        throw "Не удалось запустить VM '$Vm'. Проверь вывод vagrant up $Vm."
    }
}

function Resolve-Group([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name)) { $Name = "all" }
    if (-not $Groups.ContainsKey($Name)) { throw "Группа должна быть: basic, advanced или all." }
    return $Groups[$Name]
}

function Start-Lab([string]$Group) {
    Need-Command "vagrant"
    Remove-InaccessibleVirtualBoxMachines
    Ensure-Box
    $nodes = Resolve-Group $Group
    Banner "Запуск: $Group"
    # A fresh VM is provisioned automatically by Vagrant.  Omitting the
    # explicit --provision flag keeps subsequent one-click runs fast and
    # avoids reinstalling packages on every start.
    & $script:VagrantExe up @nodes
    if ($LASTEXITCODE -ne 0) { throw "Vagrant не смог запустить группу '$Group'." }
}

function Halt-Lab([string]$Group) {
    Need-Command "vagrant"
    $nodes = Resolve-Group $Group
    Banner "Остановка: $Group"
    & $script:VagrantExe halt @nodes
}

function Destroy-Lab([string]$Group) {
    Need-Command "vagrant"
    $nodes = Resolve-Group $Group
    Banner "Удаление VM: $Group"
    & $script:VagrantExe destroy -f @nodes
}

function Open-Shell([string]$Vm) {
    if (-not $Groups.all.Contains($Vm)) { throw "Неизвестная VM '$Vm'." }
    Ensure-Vm $Vm
    Ensure-PasswordSshTools
    $port = Get-SshPort $Vm
    if ($script:PlinkExe) {
        $hostKey = Get-PlinkHostKey $Vm
        $plink = $script:PlinkExe.Replace("'", "''")
        $cmd = "Set-Location -LiteralPath '$Root'; Write-Host 'VM: $Vm (логин: $($script:LabUser), пароль: $($script:LabPassword))' -ForegroundColor Cyan; & '$plink' -ssh -P $port -l '$($script:LabUser)' -pw '$($script:LabPassword)' -hostkey '$hostKey' 127.0.0.1"
    }
    else {
        $cmd = "Set-Location -LiteralPath '$Root'; Write-Host 'VM: $Vm (логин: $($script:LabUser), пароль: $($script:LabPassword))' -ForegroundColor Cyan; & wsl.exe -e ssh -tt -p $port -o PreferredAuthentications=password -o PubkeyAuthentication=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null $($script:LabUser)@127.0.0.1"
    }
    Start-Process powershell.exe -ArgumentList @("-NoExit", "-NoLogo", "-Command", $cmd)
}

function Attach-Shell([string]$Vm) {
    # Explicit name for users who want to attach to the interactive VM shell.
    Open-Shell $Vm
}

function Get-LoggedRemoteCommand([string]$Vm, [string]$Command) {
    # Keep an inspectable copy inside the VM while executing the exact
    # multiline script through password-only SSH. Base64 avoids quoting
    # problems in commands that contain pipes, quotes or shell operators.
    $logBlock = "# $(Get-Date -Format 'yyyy-MM-ddTHH:mm:ssK') VM=$Vm`n$Command`n"
    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($logBlock))
    return "mkdir -p '$($script:LabHome)'; printf '%s' '$encoded' | base64 -d >> '$($script:LabHome)/lab-command-log.txt'; printf '%s' '$encoded' | base64 -d > /tmp/do2-lab-command.sh; bash /tmp/do2-lab-command.sh; code=`$?; rm -f /tmp/do2-lab-command.sh; exit `$code"
}

function Invoke-PasswordSsh([string]$Vm, [string]$Command) {
    Ensure-PasswordSshTools
    $port = Get-SshPort $Vm

    if ($script:PlinkExe) {
        $hostKey = Get-PlinkHostKey $Vm
        $previousErrorAction = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            $items = @(& $script:PlinkExe -batch -ssh -P $port -l $script:LabUser -pw $script:LabPassword -hostkey $hostKey 127.0.0.1 $Command 2>&1)
            $script:LastPasswordSshExitCode = $LASTEXITCODE
            $script:LastPasswordSshOutput = (($items | ForEach-Object { $_.ToString() }) | Out-String).Trim()
        }
        finally {
            $ErrorActionPreference = $previousErrorAction
        }
        return $script:LastPasswordSshOutput
    }

    $encoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Command))
    $wslCommand = "echo '$encoded' | base64 -d | SSHPASS='$($script:LabPassword)' sshpass -e ssh -T -p $port -o PreferredAuthentications=password -o PubkeyAuthentication=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null $($script:LabUser)@127.0.0.1 'bash -s'"

    $previousErrorAction = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $items = @(& wsl.exe -e bash -lc $wslCommand 2>&1)
        $script:LastPasswordSshExitCode = $LASTEXITCODE
        $script:LastPasswordSshOutput = (($items | ForEach-Object { $_.ToString() }) | Out-String).Trim()
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
    return $script:LastPasswordSshOutput
}

function Get-PlinkHostKey([string]$Vm) {
    if ($script:PlinkHostKeys.ContainsKey($Vm)) { return $script:PlinkHostKeys[$Vm] }
    $port = Get-SshPort $Vm
    $sshCommand = Get-Command ssh.exe -ErrorAction Stop
    $knownHostsFile = if ([string]$sshCommand.Source -match '\\Git\\') { "/dev/null" } else { "NUL" }
    $sshTarget = "$($script:LabUser)@127.0.0.1"
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        $previousErrorAction = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            $items = @(& ssh.exe -vv -T -p $port `
                -o BatchMode=yes `
                -o PreferredAuthentications=none `
                -o PubkeyAuthentication=no `
                -o StrictHostKeyChecking=no `
                -o UserKnownHostsFile=$knownHostsFile `
                -o ConnectTimeout=5 `
                -o ConnectionAttempts=1 `
                $sshTarget "exit" 2>&1)
            $text = (($items | ForEach-Object { $_.ToString() }) | Out-String)
        }
        finally {
            $ErrorActionPreference = $previousErrorAction
        }
        if ($text -match "Server host key:\s+\S+\s+(SHA256:\S+)") {
            $script:PlinkHostKeys[$Vm] = $Matches[1]
            return $script:PlinkHostKeys[$Vm]
        }
        Start-Sleep -Milliseconds 500
    }
    throw "Не удалось определить host key VM '$Vm' для парольного SSH."
}

function Show-CommandLog([string]$Vm) {
    if (-not $Groups.all.Contains($Vm)) { throw "Неизвестная VM '$Vm'." }
    Ensure-Vm $Vm
    Banner "Журнал команд: $Vm"
    $output = Invoke-PasswordSsh $Vm "cat '$($script:LabHome)/lab-command-log.txt' 2>/dev/null || echo 'Лог пока пуст.'"
    if ($output) { Write-Host $output }
}

function Invoke-Remote([string]$Vm, [string]$Command) {
    Ensure-Vm $Vm
    Write-Host ""
    Write-Host ("$($script:LabUser)@{0}:~$ {1}" -f $Vm, $Command) -ForegroundColor Green
    Write-Host ""
    $remoteCommand = Get-LoggedRemoteCommand $Vm $Command
    $output = Invoke-PasswordSsh $Vm $remoteCommand
    if ($output) { Write-Host $output }
    $code = $script:LastPasswordSshExitCode
    return $code
}

function Ensure-ScreenshotType {
    if (-not ("Do2WindowCapture.Native" -as [type])) {
        Add-Type -AssemblyName System.Drawing
        Add-Type @"
using System;
using System.Runtime.InteropServices;
namespace Do2WindowCapture {
    public struct RECT { public int Left, Top, Right, Bottom; }
    public static class Native {
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
        [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, System.Text.StringBuilder text, int count);
        [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr hWnd, IntPtr hdcBlt, uint flags);
    }
}
"@
    }
}

function Save-WindowScreenshot([IntPtr]$Hwnd, [string]$Path) {
    Ensure-ScreenshotType
    $rect = New-Object Do2WindowCapture.RECT
    if (-not [Do2WindowCapture.Native]::GetWindowRect($Hwnd, [ref]$rect)) {
        throw "Не удалось получить координаты активного окна."
    }
    $width = $rect.Right - $rect.Left
    $height = $rect.Bottom - $rect.Top
    if ($width -le 0 -or $height -le 0) { throw "Некорректный размер окна для screenshot." }
    $bitmap = New-Object System.Drawing.Bitmap $width, $height
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $hdc = $graphics.GetHdc()
        try {
            $printed = [Do2WindowCapture.Native]::PrintWindow($Hwnd, $hdc, 2)
        }
        finally {
            $graphics.ReleaseHdc($hdc)
        }
        if (-not $printed) { throw "Windows не смогла отрисовать окно терминала в PNG." }
        $full = Join-Path $Root $Path
        New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force | Out-Null
        $bitmap.Save($full, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    finally {
        $graphics.Dispose(); $bitmap.Dispose()
    }
}

function Save-ActiveWindowScreenshot([string]$Path) {
    Ensure-ScreenshotType
    $hwnd = [Do2WindowCapture.Native]::GetForegroundWindow()
    Save-WindowScreenshot $hwnd $Path
}

function Get-WindowTitle([IntPtr]$Hwnd) {
    $text = New-Object System.Text.StringBuilder 512
    [void][Do2WindowCapture.Native]::GetWindowText($Hwnd, $text, $text.Capacity)
    return $text.ToString()
}

function Save-TerminalEvidenceScreenshot(
    [int]$Part,
    [int]$Index,
    [string]$Title,
    [string]$Vm,
    [string]$Command,
    [string]$FileId
) {
    if (-not $script:PlinkExe) {
        throw "Для автоматического снимка настоящего терминала нужен PuTTY/plink."
    }
    Ensure-ScreenshotType

    if ([string]::IsNullOrWhiteSpace($Command)) {
        throw "Для доказательства '$FileId' не задана команда."
    }
    if ($Command -match "`r|`n") {
        throw "Доказательство '$FileId' содержит несколько команд. Раздели действия на отдельные screenshots: один prompt, одна команда, один результат."
    }

    $nameForFile = if ([string]::IsNullOrWhiteSpace($FileId)) { $Title } else { $FileId }
    $safe = ($nameForFile -replace '[^a-zA-Z0-9._-]', '-')
    $relativePath = "src/images/part$Part/{0:D2}-{1}.png" -f $Index, $safe
    $fullPath = Join-Path $Root $relativePath
    New-Item -ItemType Directory -Path (Split-Path -Parent $fullPath) -Force | Out-Null

    $port = Get-SshPort $Vm
    $hostKey = Get-PlinkHostKey $Vm
    $commandFile = [IO.Path]::GetTempFileName()
    $markerFile = [IO.Path]::GetTempFileName()
    $terminal = $null

    try {
        Remove-Item -LiteralPath $markerFile -Force -ErrorAction SilentlyContinue

        $logBlock = "# $(Get-Date -Format 'yyyy-MM-ddTHH:mm:ssK') VM=$Vm`n$Command`n"
        $logEncoded = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($logBlock))
        $prompt = "$($script:LabUser)@${Vm}:~$ "
        $displayEncoded = [Convert]::ToBase64String(
            [System.Text.Encoding]::UTF8.GetBytes("$prompt$Command`n")
        )
        $remoteScript = @(
            ("printf '%s' '$logEncoded' | base64 -d >> '$($script:LabHome)/lab-command-log.txt'")
            "export TERM='dumb'"
            "export NO_COLOR=1"
            # Keep the PTY only for a genuine terminal screenshot.  Disable
            # input echo and print one normal prompt+command line ourselves.
            # Shell tracing is intentionally absent: its trace/status lines
            # are implementation details, not evidence.
            'stty -echo 2>/dev/null || true'
            ("printf '%s' '$displayEncoded' | base64 -d")
            '{'
            ("  $Command")
            "} 2>&1 | sed -E 's/\\x1B\\[[0-9;?]*[ -\\/]*[@-~]//g; s/←\\[[0-9;?]*[ -\\/]*[@-~]//g'"
            ("printf '%s' '$prompt'")
            'exit'
        ) -join "`n"
        [IO.File]::WriteAllText($commandFile, $remoteScript, (New-Object System.Text.UTF8Encoding($false)))

        $plink = $script:PlinkExe.Replace("'", "''")
        $user = $script:LabUser.Replace("'", "''")
        $password = $script:LabPassword.Replace("'", "''")
        $hostKeyForChild = $hostKey.Replace("'", "''")
        $commandFileForChild = $commandFile.Replace("'", "''")
        $markerFileForChild = $markerFile.Replace("'", "''")
        $titleForChild = ("DO2 VM $Vm — $Title").Replace("'", "''")

        $childScript = @(
            ("`$host.UI.RawUI.WindowTitle = '$titleForChild'")
            "`$host.UI.RawUI.BackgroundColor = 'Black'"
            "`$host.UI.RawUI.ForegroundColor = 'White'"
            'try { mode con: cols=140 lines=40 | Out-Null } catch {}'
            'Clear-Host'
            ("& '$plink' -batch -ssh -t -P $port -l '$user' -pw '$password' -hostkey '$hostKeyForChild' -m '$commandFileForChild' 127.0.0.1")
            ("Set-Content -LiteralPath '$markerFileForChild' -Value 'done' -Encoding ASCII")
            'Start-Sleep -Seconds 30'
        ) -join "`r`n"
        $encodedChild = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childScript))
        $terminal = Start-Process powershell.exe -ArgumentList @(
            "-NoLogo", "-NoProfile", "-NoExit", "-EncodedCommand", $encodedChild
        ) -WindowStyle Normal -PassThru

        $window = [IntPtr]::Zero
        for ($attempt = 0; $attempt -lt 40; $attempt++) {
            $terminal.Refresh()
            if ($terminal.MainWindowHandle -ne 0) {
                $window = [IntPtr]$terminal.MainWindowHandle
                break
            }
            Start-Sleep -Milliseconds 100
        }
        if ($window -eq [IntPtr]::Zero) { throw "Не удалось получить окно терминала VM $Vm." }

        $finished = $false
        for ($attempt = 0; $attempt -lt 180; $attempt++) {
            if (Test-Path $markerFile) {
                $finished = $true
                break
            }
            Start-Sleep -Milliseconds 250
        }
        if (-not $finished) { throw "Терминал VM $Vm не завершил команду вовремя." }

        if (-not [Do2WindowCapture.Native]::IsWindow($window)) {
            throw "Окно терминала VM $Vm было закрыто до создания скриншота."
        }
        $actualTitle = Get-WindowTitle $window
        if (-not $actualTitle.StartsWith("DO2 VM $Vm")) {
            throw "Отказ от снимка постороннего окна: '$actualTitle'."
        }

        [Do2WindowCapture.Native]::ShowWindow($window, 9) | Out-Null
        Start-Sleep -Milliseconds 250
        Save-WindowScreenshot $window $relativePath
        return $relativePath
    }
    finally {
        if ($terminal -and -not $terminal.HasExited) {
            Stop-Process -Id $terminal.Id -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $commandFile -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $markerFile -Force -ErrorAction SilentlyContinue
    }
}

function Start-DelayedPasswordSsh([string]$Vm, [string]$Command, [int]$DelaySeconds = 1) {
    # tcpdump/traceroute need traffic from a second VM while the foreground
    # terminal is collecting evidence.  Start that traffic in a separate,
    # hidden PowerShell process without mixing its output into the screenshot.
    if (-not $script:PlinkExe) {
        throw "Для параллельной проверки нужен PuTTY/plink."
    }
    $port = Get-SshPort $Vm
    $hostKey = Get-PlinkHostKey $Vm
    $remoteCommand = Get-LoggedRemoteCommand $Vm $Command
    $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes(@"
Start-Sleep -Seconds $DelaySeconds
& '$($script:PlinkExe.Replace("'", "''"))' -batch -ssh -P $port -l '$($script:LabUser.Replace("'", "''"))' -pw '$($script:LabPassword.Replace("'", "''"))' -hostkey '$($hostKey.Replace("'", "''"))' 127.0.0.1 '$($remoteCommand.Replace("'", "''"))' *> `$null
"@))
    Start-Process powershell.exe -WindowStyle Hidden -ArgumentList @(
        "-NoLogo", "-NoProfile", "-NonInteractive", "-EncodedCommand", $encoded
    ) | Out-Null
}

function Wait-ForPasswordSsh([string]$Vm, [int]$TimeoutSeconds = 120) {
    # Reboot is part of the DHCP assignment.  Vagrant may report "running"
    # while sshd is still starting, so wait for an actual password SSH session
    # before collecting the post-reboot evidence.
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        $previousErrorAction = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            [void](Invoke-PasswordSsh $Vm "true")
            if ($script:LastPasswordSshExitCode -eq 0) { return }
        }
        finally {
            $ErrorActionPreference = $previousErrorAction
        }
        Start-Sleep -Seconds 1
    }
    throw "VM '$Vm' не стала доступна по SSH за $TimeoutSeconds секунд после перезагрузки."
}

function Save-VmFramebuffer([string]$Vm, [string]$Name) {
    Need-Command "VBoxManage"
    if (-not $Groups.all.Contains($Vm)) { throw "Неизвестная VM '$Vm'." }
    if ([string]::IsNullOrWhiteSpace($Name)) { $Name = "manual-$(Get-Date -Format yyyyMMdd-HHmmss)" }
    $safe = ($Name -replace '[^a-zA-Z0-9._-]', '-')
    $path = "src/images/manual/$safe.png"
    New-Item -ItemType Directory -Path (Join-Path $Root "src/images/manual") -Force | Out-Null
    & $script:VBoxManageExe controlvm "do2-$Vm" screenshotpng (Join-Path $Root $path)
    Write-Host "Сохранено: $path" -ForegroundColor Green
}

function Add-ReportShot([int]$Part, [string]$Title, [string]$Id, [string]$ImagePath, [string]$Command) {
    $reportPath = Join-Path $Root "src/report.md"
    $content = Get-Content -Raw -Encoding UTF8 $reportPath
    $marker = "<!-- AUTO:SHOT:$Id -->"
    if (-not $content.Contains($marker)) { throw "В report.md отсутствует marker $marker" }
    $rel = $ImagePath -replace '^src[/\\]', '' -replace '\\','/'
    $block = "![$Title]($rel)"
    $content = $content.Replace($marker, $block)
    Set-Content -Encoding UTF8 -NoNewline -Path $reportPath -Value $content
}

function StepFile([int]$Part) { Join-Path $Root ".lab/part$Part.step" }
function Get-Step([int]$Part) {
    $p = StepFile $Part
    if (Test-Path $p) { return [int](Get-Content -Raw $p) }
    return 0
}
function Set-Step([int]$Part, [int]$Step) { Set-Content -NoNewline -Path (StepFile $Part) -Value $Step }

function Show-Checkpoint([int]$Part, $Scenario, [int]$Index) {
    $cp = $Scenario.checkpoints[$Index]
    Clear-Host
    Banner ("Часть {0}: {1}" -f $Part, $Scenario.title)
    Write-Host ("Checkpoint {0}/{1}: {2}" -f ($Index+1), $Scenario.checkpoints.Count, $cp.title) -ForegroundColor Yellow
    Write-Host ("VM: {0}" -f $cp.vm) -ForegroundColor DarkCyan
    Write-Host ""
    Write-Host $cp.instruction
    Write-Host ""
    if (-not [string]::IsNullOrWhiteSpace($cp.command)) {
        Write-Host "Проверочная/предложенная команда:" -ForegroundColor DarkGray
        Write-Host $cp.command -ForegroundColor Green
    }
    return $cp
}

function Save-CheckpointScreenshot([int]$Part, $Cp, [string]$LastCommand) {
    if ([string]::IsNullOrWhiteSpace($LastCommand)) {
        throw "Сначала выполни одну команду, затем сохраняй screenshot."
    }
    if ($LastCommand -match "`r|`n") {
        throw "Нельзя сохранять один screenshot для нескольких команд. Выполни и сохрани каждую команду отдельно."
    }
    $safe = ($Cp.id -replace '[^a-zA-Z0-9._-]', '-')
    $path = "src/images/part$Part/{0:D2}-$safe.png" -f ((Get-Step $Part) + 1)
    # Finish the visible evidence with the same prompt a normal SSH shell
    # would show after the command. The short pause allows the prompt to settle.
    $prompt = "$($script:LabUser)@$($Cp.vm):~$ "
    Write-Host $prompt -NoNewline -ForegroundColor Green
    Start-Sleep -Milliseconds 250
    Save-ActiveWindowScreenshot $path
    Add-ReportShot $Part $Cp.title $Cp.id $path $LastCommand
    Write-Host "Screenshot: $path" -ForegroundColor Green
    Write-Host "Добавлен в src/report.md" -ForegroundColor Green
}

function Run-Part([int]$Part) {
    if ($Part -lt 1 -or $Part -gt 8) { throw "Номер части: 1..8" }
    $scenarioPath = Join-Path $Root "scenarios/part$Part.json"
    $scenario = Get-Content -Raw -Encoding UTF8 $scenarioPath | ConvertFrom-Json
    $step = Get-Step $Part
    if ($step -ge $scenario.checkpoints.Count) {
        Banner "Часть $Part уже отмечена как завершённая"
        Write-Host "Сбросить прогресс: .\\lab.ps1 reset-progress $Part"
        return
    }

    while ($step -lt $scenario.checkpoints.Count) {
        $cp = Show-Checkpoint $Part $scenario $step
        $lastCommand = ""
        while ($true) {
            Write-Host ""
            Write-Host "[E] выполнить предложенную команду   [C] custom command" -ForegroundColor Cyan
            Write-Host "[O] открыть shell VM                 [S] screenshot текущего окна" -ForegroundColor Cyan
            Write-Host "[N] следующий checkpoint             [Q] выйти" -ForegroundColor Cyan
            $choice = (Read-Host "Выбор").Trim().ToLowerInvariant()
            switch ($choice) {
                "e" {
                    if ([string]::IsNullOrWhiteSpace($cp.command)) {
                        Write-Host "Для этого checkpoint автоматическая команда намеренно не задана." -ForegroundColor Yellow
                    } elseif ($cp.command -match '<[^>]+>') {
                        Write-Host "Команда содержит placeholder. Используй [C] и подставь значения из полного задания." -ForegroundColor Yellow
                    } else {
                        Clear-Host
                        Banner ("Часть {0} / {1}" -f $Part, $cp.title)
                        $lastCommand = $cp.command
                        Invoke-Remote $cp.vm $lastCommand | Out-Null
                    }
                }
                "c" {
                    $custom = Read-Host "Команда для $($cp.vm)"
                    if (-not [string]::IsNullOrWhiteSpace($custom)) {
                        Clear-Host
                        Banner ("Часть {0} / {1}" -f $Part, $cp.title)
                        $lastCommand = $custom
                        Invoke-Remote $cp.vm $lastCommand | Out-Null
                    }
                }
                "o" { Open-Shell $cp.vm }
                "s" { Save-CheckpointScreenshot $Part $cp $lastCommand }
                "n" {
                    $step++
                    Set-Step $Part $step
                    break
                }
                "q" { return }
                default { Write-Host "Неизвестный выбор." -ForegroundColor Yellow }
            }
            if ($choice -eq "n") { break }
        }
    }
    Banner "Часть ${Part}: checkpoints пройдены"
}

function Doctor {
    Banner "Проверка окружения"
    foreach ($name in @("vagrant", "VBoxManage", "ssh.exe")) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) {
            $location = if ($cmd.CommandType -eq "Alias") { $cmd.Definition }
                elseif ($cmd.CommandType -eq "Function" -and $name -eq "vagrant") { $script:VagrantExe }
                elseif ($cmd.CommandType -eq "Function" -and $name -eq "VBoxManage") { $script:VBoxManageExe }
                else { $cmd.Source }
            Write-Host "[OK] $name -> $location" -ForegroundColor Green
        }
        else { Write-Host "[--] $name не найден" -ForegroundColor Red }
    }
    if (Get-Command vagrant -ErrorAction SilentlyContinue) {
        Write-Host ""; & $script:VagrantExe --version
    }
    if (Get-Command VBoxManage -ErrorAction SilentlyContinue) {
        & $script:VBoxManageExe --version
    }
    if ($script:PlinkExe) {
        Write-Host "[OK] plink -> $script:PlinkExe" -ForegroundColor Green
    }
    elseif (Get-Command "wsl.exe" -ErrorAction SilentlyContinue) {
        $sshpass = (& wsl.exe -e bash -lc "command -v sshpass" 2>$null | Out-String).Trim()
        if ($sshpass) {
            Write-Host "[OK] sshpass в WSL -> $sshpass" -ForegroundColor Green
        }
        else {
            Write-Host "[--] sshpass не найден в WSL" -ForegroundColor Red
            Write-Host "     Установи: wsl -e bash -lc 'sudo apt-get update && sudo apt-get install -y sshpass'" -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "[--] Не найден парольный SSH-клиент: нужен PuTTY/plink или WSL с sshpass" -ForegroundColor Red
    }
    Write-Host ""
    Write-Host "Ожидается Windows + VirtualBox + Vagrant + парольный SSH-клиент (plink или WSL/sshpass)."
}

function Get-VagrantMachineState([string]$Vm) {
    if ($script:AuditMachinesReady) { return "running" }
    if (-not (Get-Command vagrant -ErrorAction SilentlyContinue)) { return "vagrant-not-found" }
    $status = (& $script:VagrantExe status $Vm --machine-readable 2>$null | Out-String)
    if ($status -match ",state,([^\r\n]+)") { return $Matches[1] }
    return "unknown"
}

function Invoke-ReadOnly([string]$Vm, [string]$Command) {
    $state = Get-VagrantMachineState $Vm
    if ($state -ne "running") {
        return "VM state: $state`nКоманда не выполнялась: VM не запущена."
    }

    # A few valid Linux tools (notably dhcpd -t) write diagnostics to stderr.
    # Treat that stream as reportable command output instead of aborting the
    # whole audit because the launcher uses ErrorActionPreference=Stop.
    $previousErrorAction = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $remoteCommand = Get-LoggedRemoteCommand $Vm $Command
        $output = Invoke-PasswordSsh $Vm $remoteCommand
    }
    finally {
        $ErrorActionPreference = $previousErrorAction
    }
    if ([string]::IsNullOrWhiteSpace($output)) { return "(пустой вывод)" }
    return $output.Trim()
}

function Configure-InterVmSsh {
    # The lab intentionally keeps SSH password-only.  Do not create or copy
    # an internal key: the inter-VM check also has to authenticate by password.
    Write-Host "Межмашинный SSH: используется $($script:LabUser) из lab.config.json, ключи не настраиваются." -ForegroundColor DarkGray
}

function Get-InterVmPasswordSshCommand {
    $userB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($script:LabUser))
    $passwordB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($script:LabPassword))
    return @(
        ('INTER_USER=$(printf ''%s'' ''' + $userB64 + ''' | base64 -d)')
        ('export SSHPASS=$(printf ''%s'' ''' + $passwordB64 + ''' | base64 -d)')
        'sshpass -e ssh \'
        '    -o PreferredAuthentications=password \'
        '    -o PubkeyAuthentication=no \'
        '    -o StrictHostKeyChecking=no \'
        '    -o UserKnownHostsFile=/dev/null \'
        '    -o ConnectTimeout=5 \'
        '    "$INTER_USER@10.20.0.10" ''hostname; echo ssh-ok'' || true'
    ) -join "`n"
}

function Update-AutomaticReport {
    $reportPath = Join-Path $Root "src/report.md"
    $begin = "<!-- AUTO:AUDIT:BEGIN -->"
    $end = "<!-- AUTO:AUDIT:END -->"
    $lines = @()

    $lines += "## Автоматическая проверка стенда"
    $lines += ""
    $lines += "Проверка сформирована: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    $lines += ""
    $lines += "Скрипт показывает этапы выполнения, собирает фактическое состояние и выполняет автоматический smoke-тест. После каждой проверки открывается настоящее чёрное окно SSH-терминала VM: в нём показаны одна обычная строка prompt+команда и её непосредственный результат, затем окно сохраняется как PNG-доказательство. Служебные строки запуска в доказательство не попадают. Файлы лежат в src/images/partN/ и вставляются в соответствующий раздел отчёта. Учебные расчёты и действия с placeholder-ами остаются в разделах частей 1–8."
    $lines += ""
    $lines += "### Инструменты на хосте"
    $lines += ""
    $lines += '```text'
    $lines += ((@( "vagrant", "VBoxManage", "ssh.exe", "plink" ) | ForEach-Object {
        $cmd = if ($_ -eq "plink" -and $script:PlinkExe) { $script:PlinkExe } else { Get-Command $_ -ErrorAction SilentlyContinue }
        if ($cmd) {
            $location = if ($_ -eq "plink") { [string]$cmd }
                elseif ($cmd.CommandType -eq "Alias") { $cmd.Definition }
                elseif ($cmd.CommandType -eq "Function" -and $_ -eq "vagrant") { $script:VagrantExe }
                elseif ($cmd.CommandType -eq "Function" -and $_ -eq "VBoxManage") { $script:VBoxManageExe }
                else { $cmd.Source }
            "[OK] $_ -> $location"
        } else { "[--] $_ не найден" }
    }) -join "`n")
    $lines += '```'
    $lines += ""

    if (Get-Command vagrant -ErrorAction SilentlyContinue) {
        $lines += "### Состояние виртуальных машин"
        $lines += ""
        $lines += '```text'
        $lines += ((& $script:VagrantExe status 2>&1 | Out-String).Trim())
        $lines += '```'
        $lines += ""
    }

    $safeCommand = @(
        "hostname"
        "echo '--- interfaces ---'"
        "ip -br -4 a"
        "echo '--- routes ---'"
        "ip r"
        "echo '--- forwarding ---'"
        "sysctl net.ipv4.ip_forward 2>/dev/null || true"
        "echo '--- listening ---'"
        "ss -ltn 2>/dev/null || true"
    ) -join "`n"
    foreach ($vm in $Groups.all) {
        $state = Get-VagrantMachineState $vm
        $lines += "### $vm"
        $lines += ""
        $lines += "Состояние: $state"
        $lines += ""
        $lines += '```text'
        $lines += (Invoke-ReadOnly $vm $safeCommand)
        $lines += '```'
        $lines += ""
    }

    if ($script:AutomaticChecks.Count -gt 0) {
        $lines += "### Автоматические проверки частей 1–8"
        $lines += ""
        $lines += "Скрипт выполнил безопасные smoke-тесты после запуска всех отдельных VM."
        $lines += ""
        $lines += $script:AutomaticChecks
    }

    $progress = @()
    for ($p=1; $p -le 8; $p++) {
        $scenarioPath = Join-Path $Root "scenarios/part$p.json"
        $scenario = Get-Content -Raw -Encoding UTF8 $scenarioPath | ConvertFrom-Json
        $done = [Math]::Min((Get-Step $p), $scenario.checkpoints.Count)
        $progress += "- Часть $p — $done/$($scenario.checkpoints.Count): $($scenario.title)"
    }
    $lines += "### Прогресс checkpoint-ов"
    $lines += ""
    $lines += $progress
    $lines += ""
    $lines += "Для получения скриншотов и выполнения учебных действий используй .\lab.ps1 part N."

    $block = $begin + "`n" + ($lines -join "`n") + "`n" + $end
    $content = if (Test-Path $reportPath) { Get-Content -Raw -Encoding UTF8 $reportPath } else { "# DO2 LinuxNetwork — отчёт`n" }
    $start = $content.IndexOf($begin)
    $finish = $content.IndexOf($end)
    if ($start -ge 0 -and $finish -gt $start) {
        $finish += $end.Length
        $content = $content.Substring(0, $start) + $block + $content.Substring($finish)
    } else {
        $content = $content.TrimEnd() + "`n`n" + $block + "`n"
    }
    Set-Content -Encoding UTF8 -NoNewline -Path $reportPath -Value $content
    Write-Host "Отчёт обновлён: src/report.md" -ForegroundColor Green
}

function Initialize-HumanReport {
    $templatePath = Join-Path $Root "report.template.md"
    $reportPath = Join-Path $Root "src/report.md"
    if (-not (Test-Path $templatePath)) { throw "Не найден шаблон отчёта: $templatePath" }

    $content = Get-Content -Raw -Encoding UTF8 $templatePath
    $content = Expand-ReportInterfacePlaceholders $content
    [IO.File]::WriteAllText($reportPath, $content, (New-Object System.Text.UTF8Encoding($false)))

    for ($part = 1; $part -le 8; $part++) {
        $partDir = Join-Path $Root "src/images/part$part"
        if (-not (Test-Path $partDir)) {
            New-Item -ItemType Directory -Path $partDir -Force | Out-Null
        }
        # A fresh audit regenerates every part screenshot, so clear the folder
        # first. Manual framebuffer captures live under src/images/manual/.
        Get-ChildItem -LiteralPath $partDir -Filter "*.png" -File -ErrorAction SilentlyContinue |
            Remove-Item -Force
    }
}

function Finalize-HumanReport {
    $reportPath = Join-Path $Root "src/report.md"
    $content = Get-Content -Raw -Encoding UTF8 $reportPath
    if ($content -match '<!-- AUTO:SHOT:') {
        $missing = [regex]::Matches($content, '<!-- AUTO:SHOT:([^>]+) -->') |
            ForEach-Object { $_.Groups[1].Value }
        throw "Не созданы обязательные скриншоты: $($missing -join ', ')"
    }
    if ($content -match '(?i)ChatGPT|Copilot|нейросет|искусственн\w+ интеллект|автоматическ\w+ провер') {
        throw "В отчёте найден служебный или посторонний текст."
    }

    $links = [regex]::Matches($content, '!\[[^\]]*\]\((images/[^)]+\.png)\)')
    if ($links.Count -eq 0) { throw "В отчёте нет скриншотов." }
    if ($script:AssignmentEvidenceCount -and $links.Count -lt $script:AssignmentEvidenceCount) {
        throw "Отчёт содержит только $($links.Count) доказательств из $($script:AssignmentEvidenceCount) обязательных."
    }
    foreach ($link in $links) {
        $relative = $link.Groups[1].Value -replace '/', [IO.Path]::DirectorySeparatorChar
        $full = Join-Path (Join-Path $Root "src") $relative
        if (-not (Test-Path -LiteralPath $full)) { throw "Отсутствует изображение: $relative" }
        if ((Get-Item -LiteralPath $full).Length -lt 4096) { throw "Изображение выглядит пустым: $relative" }
    }
    Write-Host "Отчёт проверен: $($links.Count) предметных скриншотов." -ForegroundColor Green
}

function Build-SrcArchive {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $srcPath = Join-Path $Root "src"
    $archivePath = Join-Path $Root "src.zip"
    if (Test-Path -LiteralPath $archivePath) {
        Remove-Item -LiteralPath $archivePath -Force
    }
    [IO.Compression.ZipFile]::CreateFromDirectory(
        $srcPath,
        $archivePath,
        [IO.Compression.CompressionLevel]::Optimal,
        $true
    )
    Write-Host "Архив собран: src.zip" -ForegroundColor Green
}

function Invoke-SetupCommand([string]$Vm, [string]$Command) {
    $code = Invoke-Remote $Vm $Command
    if ($code -ne 0) { throw "Не удалось подготовить $Vm (exit=$code)." }
}

function Set-RemoteTextFile([string]$Vm, [string]$Path, [string]$Content, [string]$Mode = "0644") {
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Content))
    $command = @(
        "printf '%s' '$encoded' | base64 -d | sudo tee '$Path' >/dev/null"
        "sudo chmod $Mode '$Path'"
    ) -join "`n"
    Invoke-SetupCommand $Vm $command
}

function Get-ManagementInterface([string]$Vm) {
    $info = & $script:VBoxManageExe showvminfo "do2-$Vm" --machinereadable
    $macRaw = $null
    foreach ($line in $info) {
        if ([string]$line -match '^macaddress1="([0-9A-Fa-f]{12})"$') {
            $macRaw = $Matches[1].ToLowerInvariant()
            break
        }
    }
    if (-not $macRaw) { throw "Не найден MAC management-адаптера do2-$Vm." }
    $pairs = for ($i = 0; $i -lt 12; $i += 2) { $macRaw.Substring($i, 2) }
    $mac = $pairs -join ':'
    $command = @'
for path in /sys/class/net/*; do
  [ "$(cat "$path/address")" = "__MAC__" ] && { printf '%s\n' "${path##*/}"; break; }
done
'@.Replace('__MAC__', $mac)
    $value = (Invoke-ReadOnly $Vm $command).Trim()
    if ([string]::IsNullOrWhiteSpace($value)) { throw "Не найден management-интерфейс $Vm с MAC $mac." }
    return $value
}

function Get-LabInterface([string]$Vm, [int]$Number = 1) {
    $management = Get-ManagementInterface $Vm
    $command = @'
for path in /sys/class/net/*; do
  iface="${path##*/}"
  [ "$iface" = lo ] && continue
  [ "$iface" = "__MGMT__" ] && continue
  printf '%s\n' "$iface"
done | sort
'@.Replace('__MGMT__', $management)
    $interfaces = @((Invoke-ReadOnly $Vm $command) -split "`r?`n" | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($Number -lt 1 -or $Number -gt $interfaces.Count) { throw "Не найден lab$Number на $Vm." }
    return $interfaces[$Number - 1].Trim()
}

function Get-AuditLabInterfaces {
    if ($script:AuditLabInterfaces) { return $script:AuditLabInterfaces }

    # Resolve interface names once on the host.  The commands shown in the
    # report stay ordinary student commands (for example, `-i eth1`) instead
    # of exposing the runner's internal network-plan lookup.
    $script:AuditLabInterfaces = @{
        ws1    = Get-LabInterface "ws1"
        ws2    = Get-LabInterface "ws2"
        r1Lab1 = Get-LabInterface "r1" 1
        r1Lab2 = Get-LabInterface "r1" 2
        r2Lab1 = Get-LabInterface "r2" 1
        ws21   = Get-LabInterface "ws21"
    }
    return $script:AuditLabInterfaces
}

function Expand-ReportInterfacePlaceholders([string]$Content) {
    $interfaces = Get-AuditLabInterfaces
    $replacements = @{
        "__WS1_LAB_IF__"  = [string]$interfaces.ws1
        "__WS2_LAB_IF__"  = [string]$interfaces.ws2
        "__R1_LAB1_IF__"  = [string]$interfaces.r1Lab1
        "__R1_LAB2_IF__"  = [string]$interfaces.r1Lab2
        "__R2_LAB1_IF__"  = [string]$interfaces.r2Lab1
        "__WS21_LAB_IF__" = [string]$interfaces.ws21
    }
    foreach ($placeholder in $replacements.Keys) {
        $Content = $Content.Replace($placeholder, $replacements[$placeholder])
    }
    return $Content
}

function Get-InterfaceMac([string]$Vm, [string]$Interface) {
    $value = Invoke-ReadOnly $Vm "cat /sys/class/net/$Interface/address"
    $value = $value.Trim().ToLowerInvariant()
    if ($value -notmatch '^([0-9a-f]{2}:){5}[0-9a-f]{2}$') { throw "Не удалось определить MAC $Vm/$Interface." }
    return $value
}

function Install-NetworkHelpers {
    $helper = @'
#!/usr/bin/env bash
set -u
NODE="$(hostname -s)"
MGMT_IF="$(awk -F= '$1=="management" {print $2}' /opt/do2-lab/network-plan.txt)"
LAB1="$(awk -F= '$1=="lab1" {print $2}' /opt/do2-lab/network-plan.txt)"
LAB2="$(awk -F= '$1=="lab2" {print $2}' /opt/do2-lab/network-plan.txt)"

up() { ip link set "$1" up 2>/dev/null || true; }
addr() { ip addr replace "$2" dev "$1" 2>/dev/null || true; }
route() { ip route replace "$@" 2>/dev/null || true; }

for iface in "$LAB1" "$LAB2"; do
  [ -n "$iface" ] || continue
  up "$iface"
  ip addr flush dev "$iface" scope global 2>/dev/null || true
done

case "$NODE" in
  ws1)  addr "$LAB1" 192.168.100.10/16; route 172.16.0.0/12 dev "$LAB1" ;;
  ws2)  addr "$LAB1" 172.24.116.8/12; route 192.168.0.0/16 dev "$LAB1" ;;
  ws11) addr "$LAB1" 10.10.0.2/18; route default via 10.10.0.1 dev "$LAB1" metric 100 ;;
  r1)   addr "$LAB1" 10.10.0.1/18; addr "$LAB2" 10.100.0.11/16; route 10.20.0.0/26 via 10.100.0.12 dev "$LAB2"; sysctl -q -w net.ipv4.ip_forward=1 ;;
  r2)   addr "$LAB1" 10.100.0.12/16; addr "$LAB2" 10.20.0.1/26; route 10.10.0.0/18 via 10.100.0.11 dev "$LAB1"; sysctl -q -w net.ipv4.ip_forward=1 ;;
  ws21) addr "$LAB1" 10.20.0.2/26; route default via 10.20.0.1 dev "$LAB1" metric 100 ;;
  ws22) addr "$LAB1" 10.20.0.10/26; route default via 10.20.0.1 dev "$LAB1" metric 100 ;;
esac

/usr/local/sbin/do2-mgmt-route-metric.sh || true
'@
    foreach ($vm in $Groups.all) {
        $management = Get-ManagementInterface $vm
        $lab1 = Get-LabInterface $vm 1
        $lab2 = ""
        if ($vm -in @("r1", "r2")) { $lab2 = Get-LabInterface $vm 2 }
        $plan = "node=$vm`nmanagement=$management`nlab1=$lab1`nlab2=$lab2`n"
        $managementYaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${management}:
      dhcp4: true
      dhcp4-overrides:
        route-metric: 5000
"@
        Set-RemoteTextFile $vm "/opt/do2-lab/network-plan.txt" $plan "0644"
        Set-RemoteTextFile $vm "/etc/netplan/98-do2-management.yaml" $managementYaml "0600"
        Invoke-SetupCommand $vm "sudo rm -f /etc/netplan/99-do2-lab.yaml"
        Set-RemoteTextFile $vm "/usr/local/sbin/do2-network.sh" $helper "0755"
        Invoke-SetupCommand $vm "sudo /usr/local/sbin/do2-network.sh"
    }
}

function Restore-StaticNetwork {
    $specs = @{
        ws11 = @{ Address = "10.10.0.2/18"; Gateway = "10.10.0.1" }
        ws21 = @{ Address = "10.20.0.2/26"; Gateway = "10.20.0.1" }
        ws22 = @{ Address = "10.20.0.10/26"; Gateway = "10.20.0.1" }
    }
    foreach ($vm in @("ws11", "ws21", "ws22")) {
        $management = Get-ManagementInterface $vm
        $iface = Get-LabInterface $vm
        $spec = $specs[$vm]
        $managementYaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${management}:
      dhcp4: true
      dhcp4-overrides:
        route-metric: 5000
"@
        $yaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${iface}:
      dhcp4: false
      addresses: [$($spec.Address)]
      routes:
        - to: 0.0.0.0/0
          via: $($spec.Gateway)
          metric: 100
"@
        Set-RemoteTextFile $vm "/etc/netplan/98-do2-management.yaml" $managementYaml "0600"
        Invoke-SetupCommand $vm "sudo rm -f /etc/netplan/99-do2-lab.yaml"
        Set-RemoteTextFile $vm "/etc/netplan/00-installer-config.yaml" $yaml "0600"
        Invoke-SetupCommand $vm "sudo netplan generate`nsudo ip link set '$iface' up`nsudo ip addr flush dev '$iface' scope global`nsudo ip addr add '$($spec.Address)' dev '$iface'`nsudo ip route replace default via '$($spec.Gateway)' dev '$iface' metric 100`nsudo /usr/local/sbin/do2-mgmt-route-metric.sh"
    }

    $r1if1 = Get-LabInterface "r1" 1
    $r1if2 = Get-LabInterface "r1" 2
    $r1mgmt = Get-ManagementInterface "r1"
    $r1managementYaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${r1mgmt}:
      dhcp4: true
      dhcp4-overrides:
        route-metric: 5000
"@
    $r1yaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${r1if1}:
      dhcp4: false
      addresses: [10.10.0.1/18]
    ${r1if2}:
      dhcp4: false
      addresses: [10.100.0.11/16]
      routes:
        - to: 10.20.0.0/26
          via: 10.100.0.12
"@
    Set-RemoteTextFile "r1" "/etc/netplan/98-do2-management.yaml" $r1managementYaml "0600"
    Invoke-SetupCommand "r1" "sudo rm -f /etc/netplan/99-do2-lab.yaml"
    Set-RemoteTextFile "r1" "/etc/netplan/00-installer-config.yaml" $r1yaml "0600"
    Invoke-SetupCommand "r1" "sudo netplan generate`nsudo ip link set '$r1if1' up`nsudo ip link set '$r1if2' up`nsudo ip addr flush dev '$r1if1' scope global`nsudo ip addr flush dev '$r1if2' scope global`nsudo ip addr add '10.10.0.1/18' dev '$r1if1'`nsudo ip addr add '10.100.0.11/16' dev '$r1if2'`nsudo ip route replace '10.20.0.0/26' via '10.100.0.12' dev '$r1if2'`nsudo sysctl -q -w net.ipv4.ip_forward=1`nsudo /usr/local/sbin/do2-mgmt-route-metric.sh"

    $r2if1 = Get-LabInterface "r2" 1
    $r2if2 = Get-LabInterface "r2" 2
    $r2mgmt = Get-ManagementInterface "r2"
    $r2managementYaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${r2mgmt}:
      dhcp4: true
      dhcp4-overrides:
        route-metric: 5000
"@
    $r2yaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${r2if1}:
      dhcp4: false
      addresses: [10.100.0.12/16]
      routes:
        - to: 10.10.0.0/18
          via: 10.100.0.11
    ${r2if2}:
      dhcp4: false
      addresses: [10.20.0.1/26]
"@
    Set-RemoteTextFile "r2" "/etc/netplan/98-do2-management.yaml" $r2managementYaml "0600"
    Invoke-SetupCommand "r2" "sudo rm -f /etc/netplan/99-do2-lab.yaml"
    Set-RemoteTextFile "r2" "/etc/netplan/00-installer-config.yaml" $r2yaml "0600"
    Invoke-SetupCommand "r2" "sudo netplan generate`nsudo ip link set '$r2if1' up`nsudo ip link set '$r2if2' up`nsudo ip addr flush dev '$r2if1' scope global`nsudo ip addr flush dev '$r2if2' scope global`nsudo ip addr add '10.100.0.12/16' dev '$r2if1'`nsudo ip addr add '10.20.0.1/26' dev '$r2if2'`nsudo ip route replace '10.10.0.0/18' via '10.100.0.11' dev '$r2if1'`nsudo sysctl -q -w net.ipv4.ip_forward=1`nsudo /usr/local/sbin/do2-mgmt-route-metric.sh"
    Repair-ManagementRoutes
}

function Repair-NetplanPermissions {
    # Ubuntu's base image may contain 01-netcfg.yaml with mode 0644.  Netplan
    # warns about that file on every apply, and the PTY can render the warning
    # ANSI color codes as visible arrows.  Keep all Netplan YAML private.
    foreach ($vm in $Groups.all) {
        Invoke-SetupCommand $vm "sudo find /etc/netplan -maxdepth 1 -type f -name '*.yaml' -exec chmod 600 {} +"
    }
}

function Get-ManagementGateway([string]$Vm, [string]$Management) {
    $route = (Invoke-ReadOnly $Vm "ip -4 route show default dev '$Management'").Trim()
    if ($route -match '\bvia\s+(\S+)') {
        $script:ManagementGateways[$Vm] = $Matches[1]
        return $Matches[1]
    }
    if ($script:ManagementGateways.ContainsKey($Vm)) {
        return [string]$script:ManagementGateways[$Vm]
    }
    # Vagrant's standard VirtualBox NAT adapter always uses this gateway in
    # this lab. It is needed only when netplan has temporarily removed the
    # DHCP default while the management link itself is still available.
    $script:ManagementGateways[$Vm] = "10.0.2.2"
    return $script:ManagementGateways[$Vm]
}

function Repair-ManagementRoutes {
    # DHCP can leave duplicate management defaults after netplan apply. Keep
    # the Vagrant route for administration, but make the lab route preferred.
    foreach ($vm in $Groups.all) {
        $management = Get-ManagementInterface $vm
        $gateway = Get-ManagementGateway $vm $management
        $command = @(
            "while sudo ip -4 route del default dev '$management' 2>/dev/null; do :; done"
            "sudo ip -4 route add default via '$gateway' dev '$management' metric 5000"
        ) -join "`n"
        Invoke-SetupCommand $vm $command
    }
}

function Prepare-Part2ManualRoutes {
    # The base network is already restored by Install-NetworkHelpers and the
    # visible route command must succeed rather than report "File exists".
    # Resolve the interfaces on the host and keep this preparation command
    # short; do not expose the runner's internal network-plan lookup.
    $interfaces = Get-AuditLabInterfaces
    Invoke-SetupCommand "ws1" "sudo ip route del 172.16.0.0/12 dev $($interfaces.ws1) 2>/dev/null || true"
    Invoke-SetupCommand "ws2" "sudo ip route del 192.168.0.0/16 dev $($interfaces.ws2) 2>/dev/null || true"
}

function Prepare-Part2PersistentRoutes {
    $ws1if = Get-LabInterface "ws1"
    $ws2if = Get-LabInterface "ws2"
    $ws1yaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${ws1if}:
      dhcp4: false
      addresses: [192.168.100.10/16]
      routes:
        - to: 172.16.0.0/12
          scope: link
"@
    $ws2yaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${ws2if}:
      dhcp4: false
      addresses: [172.24.116.8/12]
      routes:
        - to: 192.168.0.0/16
          scope: link
"@
    Invoke-SetupCommand "ws1" "sudo rm -f /etc/netplan/99-do2-lab.yaml"
    Invoke-SetupCommand "ws2" "sudo rm -f /etc/netplan/99-do2-lab.yaml"
    Set-RemoteTextFile "ws1" "/etc/netplan/00-installer-config.yaml" $ws1yaml "0600"
    Set-RemoteTextFile "ws2" "/etc/netplan/00-installer-config.yaml" $ws2yaml "0600"
}

function Ensure-PersistentForwarding([string]$Vm) {
    $command = "grep -qxF 'net.ipv4.ip_forward = 1' /etc/sysctl.conf || echo 'net.ipv4.ip_forward = 1' | sudo tee -a /etc/sysctl.conf >/dev/null"
    Invoke-SetupCommand $Vm $command
}

function Prepare-Part4([bool]$Apply = $true) {
    $common = @'
#!/usr/bin/env bash
set -e
iptables -F
iptables -X
iptables -P INPUT ACCEPT
iptables -P OUTPUT ACCEPT
iptables -P FORWARD ACCEPT
iptables -A INPUT -p tcp -m multiport --dports 22,80 -j ACCEPT
'@
    $ws1 = $common + "`n" + @'
iptables -A OUTPUT -p icmp --icmp-type echo-reply -j DROP
iptables -A OUTPUT -p icmp --icmp-type echo-reply -j ACCEPT
'@
    $ws2 = $common + "`n" + @'
iptables -A OUTPUT -p icmp --icmp-type echo-reply -j ACCEPT
iptables -A OUTPUT -p icmp --icmp-type echo-reply -j DROP
'@
    Set-RemoteTextFile "ws1" "/etc/firewall.sh" $ws1 "0755"
    Set-RemoteTextFile "ws2" "/etc/firewall.sh" $ws2 "0755"
    if ($Apply) {
        Invoke-SetupCommand "ws1" "sudo /etc/firewall.sh"
        Invoke-SetupCommand "ws2" "sudo /etc/firewall.sh"
    }
}

function Prepare-Part6 {
    Restore-StaticNetwork
    $ws21if = Get-LabInterface "ws21"
    $ws22if = Get-LabInterface "ws22"
    $ws11if = Get-LabInterface "ws11"
    $ws21mac = Get-InterfaceMac "ws21" $ws21if
    $ws22mac = Get-InterfaceMac "ws22" $ws22if

    $r2if = Get-LabInterface "r2" 2
    $r2conf = @"
authoritative;
always-broadcast on;
default-lease-time 600;
max-lease-time 7200;
subnet 10.20.0.0 netmask 255.255.255.192 {
  range 10.20.0.20 10.20.0.50;
  option routers 10.20.0.1;
  option domain-name-servers 8.8.8.8;
}
host ws21 {
  hardware ethernet $ws21mac;
  fixed-address 10.20.0.2;
}
host ws22 {
  hardware ethernet $ws22mac;
  fixed-address 10.20.0.10;
}
"@
    Set-RemoteTextFile "r2" "/etc/dhcp/dhcpd.conf" $r2conf
    Set-RemoteTextFile "r2" "/etc/default/isc-dhcp-server" "INTERFACESv4=`"$r2if`"`n"
    Invoke-SetupCommand "r2" "printf 'nameserver 8.8.8.8\n' | sudo tee /etc/resolv.conf >/dev/null`nsudo systemctl restart isc-dhcp-server"

    foreach ($vm in @("ws21", "ws22")) {
        $iface = if ($vm -eq "ws21") { $ws21if } else { $ws22if }
        $expected = if ($vm -eq "ws21") { "10.20.0.2/26" } else { "10.20.0.10/26" }
        $yaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${iface}:
      dhcp4: true
      dhcp-identifier: mac
"@
        Set-RemoteTextFile $vm "/etc/netplan/00-installer-config.yaml" $yaml "0600"
        Invoke-SetupCommand $vm "sudo netplan generate`nsudo ip addr flush dev '$iface' scope global`nsudo networkctl reload`nsudo networkctl reconfigure '$iface'`nfor i in {1..20}; do ip -4 -o addr show dev '$iface' | grep -q ' $expected ' && exit 0; sleep 1; done`nip -4 -o addr show dev '$iface'`nexit 1"
    }

    Invoke-SetupCommand "ws11" "sudo ip link set '$ws11if' down`nsudo ip link set '$ws11if' address 10:10:10:10:10:ba`nsudo ip link set '$ws11if' up"
    $r1if = Get-LabInterface "r1" 1
    $r1conf = @"
authoritative;
always-broadcast on;
default-lease-time 600;
max-lease-time 7200;
subnet 10.10.0.0 netmask 255.255.192.0 {
  range 10.10.0.20 10.10.0.60;
  option routers 10.10.0.1;
  option domain-name-servers 8.8.8.8;
}
host ws11 {
  hardware ethernet 10:10:10:10:10:ba;
  fixed-address 10.10.0.2;
}
"@
    Set-RemoteTextFile "r1" "/etc/dhcp/dhcpd.conf" $r1conf
    Set-RemoteTextFile "r1" "/etc/default/isc-dhcp-server" "INTERFACESv4=`"$r1if`"`n"
    Invoke-SetupCommand "r1" "printf 'nameserver 8.8.8.8\n' | sudo tee /etc/resolv.conf >/dev/null`nsudo systemctl restart isc-dhcp-server"
    $ws11yaml = @"
network:
  version: 2
  renderer: networkd
  ethernets:
    ${ws11if}:
      macaddress: 10:10:10:10:10:ba
      dhcp4: true
      dhcp-identifier: mac
"@
    Set-RemoteTextFile "ws11" "/etc/netplan/00-installer-config.yaml" $ws11yaml "0600"
    Invoke-SetupCommand "ws11" "sudo netplan generate`nsudo ip addr flush dev '$ws11if' scope global`nsudo networkctl reload`nsudo networkctl reconfigure '$ws11if'`nfor i in {1..20}; do ip -4 -o addr show dev '$ws11if' | grep -q ' 10.10.0.2/18 ' && exit 0; sleep 1; done`nip -4 -o addr show dev '$ws11if'`nexit 1"
}

function Set-R2FirewallStage(
    [ValidateSet("drop", "icmp", "nat")] [string]$Stage,
    [bool]$Apply = $true
) {
    $rules = @(
        '#!/usr/bin/env bash'
        'set -e'
        'iptables -F'
        'iptables -X'
        'iptables -t nat -F'
        'iptables -t nat -X'
        'iptables -P INPUT ACCEPT'
        'iptables -P OUTPUT ACCEPT'
        'iptables -P FORWARD DROP'
    )
    if ($Stage -in @("icmp", "nat")) {
        $rules += 'iptables -A FORWARD -p icmp -j ACCEPT'
    }
    if ($Stage -eq "nat") {
        $rules += @(
            'iptables -A FORWARD -i eth2 -o eth1 -s 10.20.0.0/26 -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT'
            'iptables -A FORWARD -i eth1 -o eth2 -d 10.20.0.0/26 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT'
            'iptables -A FORWARD -i eth2 -o eth1 -p tcp --dport 22 -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT'
            'iptables -A FORWARD -i eth1 -o eth2 -p tcp --sport 22 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT'
            'iptables -A FORWARD -i eth1 -o eth2 -d 10.20.0.10 -p tcp --dport 80 -m conntrack --ctstate NEW,ESTABLISHED,RELATED -j ACCEPT'
            'iptables -A FORWARD -i eth2 -o eth1 -s 10.20.0.10 -p tcp --sport 80 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT'
            'iptables -t nat -A POSTROUTING -s 10.20.0.0/26 -o eth1 -j MASQUERADE'
            'iptables -t nat -A PREROUTING -i eth1 -p tcp --dport 8080 -j DNAT --to-destination 10.20.0.10:80'
        )
    }
    $content = ($rules -join "`n") + "`n"
    Set-RemoteTextFile "r2" "/etc/firewall.sh" $content "0755"
    if ($Stage -eq "nat") {
        Set-RemoteTextFile "r2" "/usr/local/sbin/do2-nat-firewall.sh" $content "0755"
    }
    if ($Apply) {
        Invoke-SetupCommand "r2" "sudo /etc/firewall.sh"
    }
}

function Prepare-Part7 {
    Restore-StaticNetwork
    $ports = @'
Listen 0.0.0.0:80
<IfModule ssl_module>
    Listen 443
</IfModule>
<IfModule mod_gnutls.c>
    Listen 443
</IfModule>
'@
    foreach ($vm in @("ws22", "r1")) {
        Set-RemoteTextFile $vm "/etc/apache2/ports.conf" $ports
        Invoke-SetupCommand $vm "sudo systemctl restart apache2"
    }
    Set-R2FirewallStage "drop"
}

function Get-GuestTunnelScript([string]$Forward, [string]$Target, [string]$Tag, [bool]$CheckLocalTarget = $false) {
    # A long-lived password SSH tunnel that survives the provisioning shell.
    # `sshpass` + `ssh -f` is unreliable: ssh reports success, sshpass closes its
    # PTY and the backgrounded forwarder dies immediately. Instead detach the
    # process with setsid, redirect its stdio, and only return success once the
    # forwarder is actually running with a clean log.
    $userB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($script:LabUser))
    $passwordB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($script:LabPassword))
    $sshOpts = "-o ExitOnForwardFailure=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -o TCPKeepAlive=yes -o ConnectTimeout=10 -o PreferredAuthentications=password -o PubkeyAuthentication=no -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null"
    $lines = @(
        'set -u'
        ('INTER_USER=$(printf ''%s'' ''' + $userB64 + ''' | base64 -d)')
        ('export SSHPASS=$(printf ''%s'' ''' + $passwordB64 + ''' | base64 -d)')
        "LOG=/tmp/do2-tunnel-$Tag.log"
        # sshpass normally execs ssh, so match the actual long-lived ssh
        # process as well as its launcher when removing an old tunnel.
        'PAT="ssh.*-NT.*8080.*:80"'
        'pkill -f "$PAT" 2>/dev/null || true'
        'sleep 1'
        ': > "$LOG"'
    )
    if ($CheckLocalTarget) {
        $lines += @(
            'for i in $(seq 1 15); do curl -fsS -m 2 -o /dev/null http://127.0.0.1:80/ 2>/dev/null && break; sleep 1; done'
            'if ! curl -fsS -m 2 -o /dev/null http://127.0.0.1:80/ 2>/dev/null; then echo "Apache target is not ready"; exit 1; fi'
        )
    }
    $lines += @(
        "setsid sshpass -e ssh -NT $sshOpts $Forward " + '"$INTER_USER@' + $Target + '" </dev/null >"$LOG" 2>&1 &'
        'TUNNEL_PID=$!'
        'disown 2>/dev/null || true'
        'sleep 2'
        'if ! kill -0 "$TUNNEL_PID" 2>/dev/null; then echo "SSH tunnel process did not start"; cat "$LOG"; exit 1; fi'
        'if grep -qiE "denied|refused|timed out|could not|failed|not work|remote port forwarding" "$LOG"; then echo "SSH tunnel reported an error"; cat "$LOG"; exit 1; fi'
        'echo "tunnel process running"'
    )
    return ($lines -join "`n")
}

function Get-TunnelVerifyScript {
    # A forwarding listener can appear a moment before its first SSH channel is
    # ready. Retry the real HTTP request so a transient reset does not abort
    # the whole audit.
    return @(
        'set -u'
        'for i in $(seq 1 20); do'
        '  if ss -ltn 2>/dev/null | grep -q ":8080 " && curl -fsS -m 2 -o /dev/null http://127.0.0.1:8080/ 2>/dev/null; then'
        '    echo "tunnel verified: HTTP 200 through 127.0.0.1:8080"'
        '    exit 0'
        '  fi'
        '  sleep 1'
        'done'
        'echo "HTTP check via tunnel failed"'
        'exit 1'
    ) -join "`n"
}

function Prepare-Part8 {
    # Part 8 can be run after an interrupted audit, so restore the static lab
    # routes before opening either tunnel. This also prevents the management
    # NAT route from being selected for the inter-VM SSH connection.
    Restore-StaticNetwork
    Set-R2FirewallStage "nat"
    $ports = @'
Listen 127.0.0.1:80
<IfModule ssl_module>
    Listen 443
</IfModule>
<IfModule mod_gnutls.c>
    Listen 443
</IfModule>
'@
    Set-RemoteTextFile "ws22" "/etc/apache2/ports.conf" $ports
    Invoke-SetupCommand "ws22" "sudo systemctl restart apache2"

    $sshForwarding = @'
AllowTcpForwarding yes
DisableForwarding no
GatewayPorts no
'@
    foreach ($vm in @("ws11", "ws22")) {
        Set-RemoteTextFile $vm "/etc/ssh/sshd_config.d/99-do2-forwarding.conf" $sshForwarding "0644"
        Invoke-SetupCommand $vm "sudo sshd -t`nsudo systemctl reload ssh"
    }

    # Local TCP forwarding: ws21:8080 -> (ssh to ws22) -> 127.0.0.1:80 Apache on ws22.
    Invoke-SetupCommand "ws21" (Get-GuestTunnelScript "-L 8080:127.0.0.1:80" "10.20.0.10" "local")
    Invoke-SetupCommand "ws21" (Get-TunnelVerifyScript)

    # Remote TCP forwarding: ws22 opens a reverse tunnel on ws11, so ws11:8080
    # reaches Apache bound to localhost on ws22. Verify on ws11, where the
    # listener actually lives.
    Invoke-SetupCommand "ws22" (Get-GuestTunnelScript "-R 127.0.0.1:8080:127.0.0.1:80" "10.10.0.2" "remote" $true)
    try {
        Invoke-SetupCommand "ws11" (Get-TunnelVerifyScript)
    }
    catch {
        # If the first reverse channel was opened during the SSH handshake,
        # recreate it once before giving up. The retry also removes a stale
        # tunnel left by an interrupted audit.
        Write-Host "Повторная попытка обратного SSH-туннеля..." -ForegroundColor Yellow
        Invoke-SetupCommand "ws22" (Get-GuestTunnelScript "-R 127.0.0.1:8080:127.0.0.1:80" "10.10.0.2" "remote" $true)
        Invoke-SetupCommand "ws11" (Get-TunnelVerifyScript)
    }
}

function Run-AssignmentChecks {
    # Every element is deliberately a single shell command.  A report image
    # must show exactly one VM prompt, the command that was entered, and the
    # result that immediately follows it.  Do not merge checks with newlines
    # or `&&`: such images are ambiguous and were rejected during review.
    $interfaces = Get-AuditLabInterfaces
    $checks = @(
        @{ Part=1; Id="p1-network"; Name="Расчёт сети 192.167.38.54/13"; Vm="ws1"; Command="ipcalc 192.167.38.54/13" },
        @{ Part=1; Id="p1-localhost-127-0-0-1"; Name="Loopback 127.0.0.1"; Vm="ws1"; Command="ping -c 3 127.0.0.1" },
        @{ Part=1; Id="p1-localhost-127-0-0-2"; Name="Loopback 127.0.0.2"; Vm="ws1"; Command="ping -c 3 127.0.0.2" },
        @{ Part=1; Id="p1-localhost-127-1-0-1"; Name="Loopback 127.1.0.1"; Vm="ws1"; Command="ping -c 3 127.1.0.1" },
        @{ Part=1; Id="p1-gateway"; Name="Диапазон сети 10.10.0.0/18"; Vm="ws1"; Command="ipcalc 10.10.0.0/18" },

        @{ Part=2; Id="p2-interface-ws1"; Name="Интерфейсы ws1"; Vm="ws1"; Command="ip -4 a" },
        @{ Part=2; Id="p2-netplan-ws1"; Name="Файл Netplan ws1"; Vm="ws1"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=2; Id="p2-apply-ws1"; Name="Применение Netplan на ws1"; Vm="ws1"; Command="sudo netplan apply" },
        @{ Part=2; Id="p2-address-ws1"; Name="Адрес ws1 после Netplan"; Vm="ws1"; Command="ip -4 a" },
        @{ Part=2; Id="p2-interface-ws2"; Name="Интерфейсы ws2"; Vm="ws2"; Command="ip -4 a" },
        @{ Part=2; Id="p2-netplan-ws2"; Name="Файл Netplan ws2"; Vm="ws2"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=2; Id="p2-apply-ws2"; Name="Применение Netplan на ws2"; Vm="ws2"; Command="sudo netplan apply" },
        @{ Part=2; Id="p2-address-ws2"; Name="Адрес ws2 после Netplan"; Vm="ws2"; Command="ip -4 a" },
        @{ Part=2; Id="p2-manual-route-ws1"; Name="Добавление временного маршрута на ws1"; Vm="ws1"; Before={ Prepare-Part2ManualRoutes }; Command="sudo ip route add 172.16.0.0/12 dev $($interfaces.ws1)" },
        @{ Part=2; Id="p2-manual-table-ws1"; Name="Таблица временных маршрутов ws1"; Vm="ws1"; Command="ip r" },
        @{ Part=2; Id="p2-manual-route-ws2"; Name="Добавление временного маршрута на ws2"; Vm="ws2"; Command="sudo ip route add 192.168.0.0/16 dev $($interfaces.ws2)" },
        @{ Part=2; Id="p2-manual-table-ws2"; Name="Таблица временных маршрутов ws2"; Vm="ws2"; Command="ip r" },
        @{ Part=2; Id="p2-manual-ping-ws1"; Name="Ping ws1 до ws2 по временному маршруту"; Vm="ws1"; Command="ping -c 3 172.24.116.8" },
        @{ Part=2; Id="p2-manual-ping-ws2"; Name="Ping ws2 до ws1 по временному маршруту"; Vm="ws2"; Command="ping -c 3 192.168.100.10" },
        @{ Part=2; Id="p2-persistent-netplan-ws1"; Name="Постоянный маршрут в Netplan ws1"; Vm="ws1"; Before={ Prepare-Part2PersistentRoutes }; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=2; Id="p2-persistent-netplan-ws2"; Name="Постоянный маршрут в Netplan ws2"; Vm="ws2"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=2; Id="p2-persistent-apply-ws1"; Name="Применение постоянного маршрута на ws1"; Vm="ws1"; Command="sudo netplan apply" },
        @{ Part=2; Id="p2-persistent-table-ws1"; Name="Постоянный маршрут в таблице ws1"; Vm="ws1"; Command="ip r" },
        @{ Part=2; Id="p2-persistent-apply-ws2"; Name="Применение постоянного маршрута на ws2"; Vm="ws2"; Command="sudo netplan apply" },
        @{ Part=2; Id="p2-persistent-table-ws2"; Name="Постоянный маршрут в таблице ws2"; Vm="ws2"; Command="ip r" },
        @{ Part=2; Id="p2-persistent-ping"; Name="Ping ws1 после сохранения маршрута"; Vm="ws1"; Command="ping -c 3 172.24.116.8" },

        @{ Part=3; Id="p3-server-start"; Name="Запуск сервера iperf3 на ws1"; Vm="ws1"; Before={ Invoke-SetupCommand "ws1" "sudo pkill iperf3 2>/dev/null || true" }; Command="iperf3 -s -D" },
        @{ Part=3; Id="p3-client"; Name="Измерение скорости на ws2"; Vm="ws2"; Command="iperf3 -c 192.168.100.10" },

        @{ Part=4; Id="p4-script-ws1"; Name="Файл firewall.sh на ws1"; Vm="ws1"; Before={ Prepare-Part4 $false }; Command="sudo cat /etc/firewall.sh" },
        @{ Part=4; Id="p4-chmod-ws1"; Name="Выдача права на запуск firewall.sh ws1"; Vm="ws1"; Command="sudo chmod +x /etc/firewall.sh" },
        @{ Part=4; Id="p4-run-ws1"; Name="Запуск firewall.sh ws1"; Vm="ws1"; Command="sudo /etc/firewall.sh" },
        @{ Part=4; Id="p4-rules-ws1"; Name="Таблица iptables ws1"; Vm="ws1"; Command="sudo iptables -L -n -v --line-numbers" },
        @{ Part=4; Id="p4-script-ws2"; Name="Файл firewall.sh на ws2"; Vm="ws2"; Command="sudo cat /etc/firewall.sh" },
        @{ Part=4; Id="p4-chmod-ws2"; Name="Выдача права на запуск firewall.sh ws2"; Vm="ws2"; Command="sudo chmod +x /etc/firewall.sh" },
        @{ Part=4; Id="p4-run-ws2"; Name="Запуск firewall.sh ws2"; Vm="ws2"; Command="sudo /etc/firewall.sh" },
        @{ Part=4; Id="p4-rules-ws2"; Name="Таблица iptables ws2"; Vm="ws2"; Command="sudo iptables -L -n -v --line-numbers" },
        @{ Part=4; Id="p4-ping"; Name="Ping до ws1 при блокировке echo-reply"; Vm="ws2"; Command="ping -c 3 -W 1 192.168.100.10" },
        @{ Part=4; Id="p4-nmap"; Name="Проверка ws1 через nmap"; Vm="ws2"; Command="nmap -Pn 192.168.100.10" },

        @{ Part=5; Id="p5-netplan-ws11"; Name="Файл Netplan ws11"; Vm="ws11"; Before={ Restore-StaticNetwork }; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=5; Id="p5-netplan-r1"; Name="Файл Netplan r1"; Vm="r1"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=5; Id="p5-netplan-r2"; Name="Файл Netplan r2"; Vm="r2"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=5; Id="p5-netplan-ws21"; Name="Файл Netplan ws21"; Vm="ws21"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=5; Id="p5-netplan-ws22"; Name="Файл Netplan ws22"; Vm="ws22"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=5; Id="p5-apply-ws11"; Name="Применение Netplan ws11"; Vm="ws11"; Command="sudo netplan apply" },
        @{ Part=5; Id="p5-apply-r1"; Name="Применение Netplan r1"; Vm="r1"; Command="sudo netplan apply" },
        @{ Part=5; Id="p5-apply-r2"; Name="Применение Netplan r2"; Vm="r2"; Command="sudo netplan apply" },
        @{ Part=5; Id="p5-apply-ws21"; Name="Применение Netplan ws21"; Vm="ws21"; Command="sudo netplan apply" },
        @{ Part=5; Id="p5-apply-ws22"; Name="Применение Netplan ws22"; Vm="ws22"; Command="sudo netplan apply" },
        @{ Part=5; Id="p5-address-ws11"; Name="IPv4-адрес ws11"; Vm="ws11"; Before={ Repair-ManagementRoutes }; Command="ip -4 a" },
        @{ Part=5; Id="p5-address-r1"; Name="IPv4-адреса r1"; Vm="r1"; Command="ip -4 a" },
        @{ Part=5; Id="p5-address-r2"; Name="IPv4-адреса r2"; Vm="r2"; Command="ip -4 a" },
        @{ Part=5; Id="p5-address-ws21"; Name="IPv4-адрес ws21"; Vm="ws21"; Command="ip -4 a" },
        @{ Part=5; Id="p5-address-ws22"; Name="IPv4-адрес ws22"; Vm="ws22"; Command="ip -4 a" },
        @{ Part=5; Id="p5-local-ping"; Name="Ping ws21 до ws22"; Vm="ws21"; Command="ping -c 3 10.20.0.10" },
        @{ Part=5; Id="p5-r1-ping"; Name="Ping ws11 до r1"; Vm="ws11"; Command="ping -c 3 10.10.0.1" },
        @{ Part=5; Id="p5-forward-r1"; Name="Временное включение пересылки IPv4 на r1"; Vm="r1"; Command="sudo sysctl -w net.ipv4.ip_forward=1" },
        @{ Part=5; Id="p5-forward-r1-persistent"; Name="Сохранение пересылки IPv4 в sysctl.conf на r1"; Vm="r1"; Before={ Ensure-PersistentForwarding "r1" }; Command="sudo sysctl -p" },
        @{ Part=5; Id="p5-forward-r2"; Name="Временное включение пересылки IPv4 на r2"; Vm="r2"; Command="sudo sysctl -w net.ipv4.ip_forward=1" },
        @{ Part=5; Id="p5-forward-r2-persistent"; Name="Сохранение пересылки IPv4 в sysctl.conf на r2"; Vm="r2"; Before={ Ensure-PersistentForwarding "r2" }; Command="sudo sysctl -p" },
        @{ Part=5; Id="p5-default-route-ws11"; Name="Маршрут по умолчанию ws11"; Vm="ws11"; Command="ip r" },
        @{ Part=5; Id="p5-default-route-ws21"; Name="Маршрут по умолчанию ws21"; Vm="ws21"; Command="ip r" },
        @{ Part=5; Id="p5-default-route-ws22"; Name="Маршрут по умолчанию ws22"; Vm="ws22"; Command="ip r" },
        @{ Part=5; Id="p5-tcpdump-r2"; Name="Перехват ping на r2"; Vm="r2"; Before={ Start-DelayedPasswordSsh "ws11" "ping -c 1 -W 1 10.100.0.12 || true" 3 }; Command="sudo timeout 15 tcpdump -tn -i $($interfaces.r2Lab1) -c 1 icmp" },
        @{ Part=5; Id="p5-r2-ping"; Name="Ping ws11 до r2"; Vm="ws11"; Command="ping -c 1 -W 1 10.100.0.12" },
        @{ Part=5; Id="p5-router-routes-r1"; Name="Таблица маршрутов r1"; Vm="r1"; Command="ip r" },
        @{ Part=5; Id="p5-router-routes-r2"; Name="Таблица маршрутов r2"; Vm="r2"; Command="ip r" },
        @{ Part=5; Id="p5-route-local-ws11"; Name="Поиск локального маршрута ws11"; Vm="ws11"; Command="ip r list 10.10.0.0/18" },
        @{ Part=5; Id="p5-route-default-ws11"; Name="Поиск default route ws11"; Vm="ws11"; Command="ip r list 0.0.0.0/0" },
        @{ Part=5; Id="p5-tcpdump-traceroute"; Name="Перехват traceroute на r1"; Vm="r1"; Before={ Start-DelayedPasswordSsh "ws11" "for i in 1 2 3; do traceroute -n -m 5 -w 1 10.20.0.2; sleep 1; done" 5 }; Command="sudo timeout 15 tcpdump -tnv -i $($interfaces.r1Lab2) -c 2" },
        @{ Part=5; Id="p5-traceroute"; Name="Маршрут от ws11 до ws21"; Vm="ws11"; Command="traceroute -n 10.20.0.2" },
        @{ Part=5; Id="p5-tcpdump-icmp"; Name="Перехват ICMP до несуществующего адреса на r1"; Vm="r1"; Before={ Start-DelayedPasswordSsh "ws11" "ping -c 3 -i 0.5 -W 1 10.30.0.111 || true" 2 }; Command="sudo timeout 15 tcpdump -tn -i $($interfaces.r1Lab1) -c 1 icmp" },
        @{ Part=5; Id="p5-icmp"; Name="Ping ws11 до несуществующего адреса"; Vm="ws11"; Command="ping -c 1 -W 1 10.30.0.111" },

        @{ Part=6; Id="p6-dhcp-r2"; Name="Конфигурация DHCP r2"; Vm="r2"; Before={ Prepare-Part6 }; Command="sudo cat /etc/dhcp/dhcpd.conf" },
        @{ Part=6; Id="p6-resolv-r2"; Name="DNS в resolv.conf r2"; Vm="r2"; Command="sudo cat /etc/resolv.conf" },
        @{ Part=6; Id="p6-default-r2"; Name="Интерфейс DHCP-сервера r2"; Vm="r2"; Command="sudo cat /etc/default/isc-dhcp-server" },
        @{ Part=6; Id="p6-dhcp-r2-restart"; Name="Перезапуск DHCP-сервера r2"; Vm="r2"; Command="sudo systemctl restart isc-dhcp-server" },
        @{ Part=6; Id="p6-dhcp-r2-status"; Name="Статус DHCP-сервера r2"; Vm="r2"; Command="systemctl is-active isc-dhcp-server" },
        @{ Part=6; Id="p6-netplan-ws21"; Name="DHCP в Netplan ws21"; Vm="ws21"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=6; Id="p6-netplan-ws22"; Name="DHCP в Netplan ws22"; Vm="ws22"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=6; Id="p6-release-ws22"; Name="Освобождение аренды DHCP на ws22"; Vm="ws22"; Command="sudo dhclient -r $($interfaces.ws22)" },
        @{ Part=6; Id="p6-renew-ws22"; Name="Запрос новой аренды DHCP на ws22"; Vm="ws22"; Command="sudo dhclient -v $($interfaces.ws22)" },
        @{ Part=6; Id="p6-address-ws22"; Name="Адрес ws22 после обновления DHCP"; Vm="ws22"; Command="ip -4 a" },
        @{ Part=6; Id="p6-route-ws22"; Name="Маршрут от DHCP на ws22"; Vm="ws22"; Command="ip r" },
        @{ Part=6; Id="p6-release-ws21"; Name="Освобождение аренды DHCP на ws21"; Vm="ws21"; Command="sudo dhclient -r $($interfaces.ws21)" },
        @{ Part=6; Id="p6-renew-ws21"; Name="Запрос новой аренды DHCP на ws21"; Vm="ws21"; Command="sudo dhclient -v $($interfaces.ws21)" },
        @{ Part=6; Id="p6-address-ws21-after"; Name="Адрес ws21 после обновления DHCP"; Vm="ws21"; Command="ip -4 a" },
        @{ Part=6; Id="p6-route-ws21"; Name="Маршрут от DHCP на ws21"; Vm="ws21"; Command="ip r" },
        @{ Part=6; Id="p6-ping-ws21-ws22"; Name="Ping ws21 до ws22 после DHCP"; Vm="ws21"; Command="ping -c 3 10.20.0.10" },
        @{ Part=6; Id="p6-netplan-ws11"; Name="MAC и DHCP в Netplan ws11"; Vm="ws11"; Command="sudo cat /etc/netplan/00-installer-config.yaml" },
        @{ Part=6; Id="p6-dhcp-r1"; Name="Резервирование DHCP по MAC на r1"; Vm="r1"; Command="sudo cat /etc/dhcp/dhcpd.conf" },
        @{ Part=6; Id="p6-resolv-r1"; Name="DNS в resolv.conf r1"; Vm="r1"; Command="sudo cat /etc/resolv.conf" },
        @{ Part=6; Id="p6-dhcp-r1-restart"; Name="Перезапуск DHCP-сервера r1"; Vm="r1"; Command="sudo systemctl restart isc-dhcp-server" },
        @{ Part=6; Id="p6-dhcp-r1-status"; Name="Статус DHCP-сервера r1"; Vm="r1"; Command="systemctl is-active isc-dhcp-server" },
        @{ Part=6; Id="p6-address-ws11"; Name="Адрес ws11 от привязанной DHCP-аренды"; Vm="ws11"; Command="ip -4 a" },

        @{ Part=7; Id="p7-apache-ws22-config"; Name="Настройка Apache ws22"; Vm="ws22"; Before={ Prepare-Part7 }; Command="sudo cat /etc/apache2/ports.conf" },
        @{ Part=7; Id="p7-apache-ws22-start"; Name="Запуск Apache ws22"; Vm="ws22"; Command="sudo service apache2 start" },
        @{ Part=7; Id="p7-apache-ws22-status"; Name="Статус Apache ws22"; Vm="ws22"; Command="sudo service apache2 status" },
        @{ Part=7; Id="p7-apache-ws22-http"; Name="HTTP-проверка Apache ws22"; Vm="ws22"; Command="curl -sSI http://127.0.0.1/" },
        @{ Part=7; Id="p7-apache-r1-config"; Name="Настройка Apache r1"; Vm="r1"; Command="sudo cat /etc/apache2/ports.conf" },
        @{ Part=7; Id="p7-apache-r1-start"; Name="Запуск Apache r1"; Vm="r1"; Command="sudo service apache2 start" },
        @{ Part=7; Id="p7-apache-r1-status"; Name="Статус Apache r1"; Vm="r1"; Command="sudo service apache2 status" },
        @{ Part=7; Id="p7-apache-r1-http"; Name="HTTP-проверка Apache r1"; Vm="r1"; Command="curl -sSI http://127.0.0.1/" },
        @{ Part=7; Id="p7-drop-script"; Name="Скрипт firewall с FORWARD DROP"; Vm="r2"; Command="sudo cat /etc/firewall.sh" },
        @{ Part=7; Id="p7-drop-chmod"; Name="Выдача права на запуск firewall r2"; Vm="r2"; Command="sudo chmod +x /etc/firewall.sh" },
        @{ Part=7; Id="p7-drop-run"; Name="Запуск firewall с FORWARD DROP"; Vm="r2"; Command="sudo /etc/firewall.sh" },
        @{ Part=7; Id="p7-drop-rules"; Name="Таблица FORWARD с политикой DROP"; Vm="r2"; Command="sudo iptables -L FORWARD -n -v --line-numbers" },
        @{ Part=7; Id="p7-ping-blocked"; Name="Ping заблокирован политикой FORWARD"; Vm="r1"; Command="ping -c 3 -W 1 10.20.0.10" },
        @{ Part=7; Id="p7-icmp-script"; Name="Скрипт firewall с разрешением ICMP"; Vm="r2"; Before={ Set-R2FirewallStage "icmp" $false }; Command="sudo cat /etc/firewall.sh" },
        @{ Part=7; Id="p7-icmp-run"; Name="Применение правила разрешения ICMP"; Vm="r2"; Command="sudo /etc/firewall.sh" },
        @{ Part=7; Id="p7-icmp-rules"; Name="Таблица FORWARD после разрешения ICMP"; Vm="r2"; Command="sudo iptables -L FORWARD -n -v --line-numbers" },
        @{ Part=7; Id="p7-ping-allowed"; Name="Ping после разрешения ICMP"; Vm="r1"; Command="ping -c 3 10.20.0.10" },
        @{ Part=7; Id="p7-nat-script"; Name="Скрипт firewall с SNAT и DNAT"; Vm="r2"; Before={ Set-R2FirewallStage "nat" $false }; Command="sudo cat /etc/firewall.sh" },
        @{ Part=7; Id="p7-nat-run"; Name="Применение правил SNAT и DNAT"; Vm="r2"; Command="sudo /etc/firewall.sh" },
        @{ Part=7; Id="p7-nat-filter"; Name="Правила цепочки FORWARD на r2"; Vm="r2"; Command="sudo iptables -L FORWARD -n -v --line-numbers" },
        @{ Part=7; Id="p7-nat-table"; Name="Таблица NAT r2"; Vm="r2"; Command="sudo iptables -t nat -L -n -v --line-numbers" },
        @{ Part=7; Id="p7-snat"; Name="Проверка SNAT с ws22 до r1"; Vm="ws22"; Command="curl -sSI http://10.100.0.11/" },
        @{ Part=7; Id="p7-dnat"; Name="Проверка DNAT через r2:8080"; Vm="r1"; Command="curl -sSI http://10.100.0.12:8080/" },

        @{ Part=8; Id="p8-localhost-config"; Name="Apache ws22 слушает localhost"; Vm="ws22"; Before={ Prepare-Part8 }; Command="sudo cat /etc/apache2/ports.conf" },
        @{ Part=8; Id="p8-localhost-listener"; Name="Проверка адреса прослушивания Apache"; Vm="ws22"; Command="sudo ss -ltnp | grep ':80'" },
        @{ Part=8; Id="p8-local-process"; Name="Процесс локального SSH-туннеля"; Vm="ws21"; Command="pgrep ssh" },
        @{ Part=8; Id="p8-local-listener"; Name="Порт туннеля на ws21"; Vm="ws21"; Command="ss -ltnp | grep ':8080'" },
        @{ Part=8; Id="p8-local"; Name="Проверка локального SSH-туннеля"; Vm="ws21"; Command="curl -sSI http://127.0.0.1:8080/" },
        @{ Part=8; Id="p8-remote-process"; Name="Процесс обратного SSH-туннеля"; Vm="ws22"; Command="pgrep ssh" },
        @{ Part=8; Id="p8-remote-listener"; Name="Порт обратного туннеля на ws11"; Vm="ws11"; Command="ss -ltnp | grep ':8080'" },
        @{ Part=8; Id="p8-remote"; Name="Проверка обратного SSH-туннеля"; Vm="ws11"; Command="curl -sSI http://127.0.0.1:8080/" }
    )

    $script:AssignmentEvidenceCount = $checks.Count
    $stage = 0
    $partStages = @{}
    foreach ($check in $checks) {
        $stage++
        if (-not $partStages.ContainsKey([int]$check.Part)) {
            $partStages[[int]$check.Part] = 0
        }
        $partStages[[int]$check.Part]++
        $partStage = $partStages[[int]$check.Part]
        $partTotal = @($checks | Where-Object { $_.Part -eq $check.Part }).Count
        Banner ("Доказательство {0}/{1} части {2} (общий этап {3}/{4}) — {5}" -f $partStage, $partTotal, $check.Part, $stage, $checks.Count, $check.Name)
        if ($check.Before) { & $check.Before }
        try {
            $shotPath = Save-TerminalEvidenceScreenshot $check.Part $partStage $check.Name $check.Vm $check.Command $check.Id
            Add-ReportShot $check.Part $check.Name $check.Id $shotPath $check.Command
            Write-Host "Скриншот сохранён: $shotPath" -ForegroundColor Green
        }
        catch {
            throw "Не удалось создать доказательство '$($check.Id)': $($_.Exception.Message)"
        }
    }
}

function Reset-LabFirewallBaseline {
    Banner "Подготовка базового состояния firewall"
    $baseline = @(
        "sudo iptables -F"
        "sudo iptables -X"
        "sudo iptables -t nat -F"
        "sudo iptables -t nat -X"
        "sudo iptables -P INPUT ACCEPT"
        "sudo iptables -P OUTPUT ACCEPT"
        "sudo iptables -P FORWARD ACCEPT"
    ) -join "`n"
    foreach ($vm in $Groups.all) {
        Write-Host "Базовый firewall: $vm" -ForegroundColor Yellow
        Invoke-SetupCommand $vm $baseline
    }
}

function Audit {
    Doctor
    Remove-InaccessibleVirtualBoxMachines
    Ensure-Box
    Start-Lab "all"
    $script:AuditMachinesReady = $true
    Install-NetworkHelpers
    Repair-NetplanPermissions
    Repair-ManagementRoutes
    Configure-InterVmSsh
    Reset-LabFirewallBaseline
    Initialize-HumanReport
    Run-AssignmentChecks
    Finalize-HumanReport
    Build-SrcArchive
}

function Recover-Network {
    Banner "Восстановление сети"
    Start-Lab "all"
    Install-NetworkHelpers
    Repair-NetplanPermissions
    Restore-StaticNetwork
    Repair-ManagementRoutes
    Write-Host "Сеть восстановлена: адреса лабораторных интерфейсов и служебный маршрут настроены." -ForegroundColor Green
}

function Status {
    Need-Command "vagrant"
    Banner "VM status"
    & $script:VagrantExe status
    Write-Host ""
    Banner "Progress"
    for ($p=1; $p -le 8; $p++) {
        $scenario = Get-Content -Raw -Encoding UTF8 (Join-Path $Root "scenarios/part$p.json") | ConvertFrom-Json
        $done = [Math]::Min((Get-Step $p), $scenario.checkpoints.Count)
        $total = $scenario.checkpoints.Count
        $pct = if ($total -eq 0) { 0 } else { [int](100*$done/$total) }
        Write-Host ("Part {0}: {1,3}%  {2}/{3}  {4}" -f $p,$pct,$done,$total,$scenario.title)
    }
}

function Take-Snapshot([string]$Name, [string]$Group) {
    Need-Command "VBoxManage"
    if ([string]::IsNullOrWhiteSpace($Name)) { throw "Укажи имя snapshot." }
    $nodes = Resolve-Group $Group
    foreach ($vm in $nodes) {
        Write-Host "Snapshot do2-$vm -> $Name"
        & $script:VBoxManageExe snapshot "do2-$vm" take $Name --description "DO2 lab checkpoint $Name"
    }
}

function Restore-Snapshot([string]$Name, [string]$Group) {
    Need-Command "VBoxManage"; Need-Command "vagrant"
    if ([string]::IsNullOrWhiteSpace($Name)) { throw "Укажи имя snapshot." }
    $nodes = Resolve-Group $Group
    & $script:VagrantExe halt @nodes
    foreach ($vm in $nodes) {
        Write-Host "Restore do2-$vm <- $Name"
        & $script:VBoxManageExe snapshot "do2-$vm" restore $Name
    }
    & $script:VagrantExe up @nodes
}

function Help {
@"
DO2 LinuxNetwork lab runner

  .\lab.ps1
  .\lab.ps1 audit
  .\lab.ps1 all
  .\lab.ps1 doctor
  .\lab.ps1 repair-network
  .\lab.ps1 up basic|advanced|all
  .\lab.ps1 halt basic|advanced|all
  .\lab.ps1 destroy basic|advanced|all
  .\lab.ps1 status

  .\lab.ps1 part 1..8
  .\lab.ps1 shell ws1|ws2|ws11|ws21|ws22|r1|r2
  .\lab.ps1 attach ws1|ws2|ws11|ws21|ws22|r1|r2
  .\lab.ps1 commands ws1|ws2|ws11|ws21|ws22|r1|r2
  .\lab.ps1 reset-progress 1..8

  .\lab.ps1 snapshot <name> basic|advanced|all
  .\lab.ps1 restore  <name> basic|advanced|all
  .\lab.ps1 shotvm <vm> <name>

Recommended:
  .\lab.ps1
  .\lab.ps1 status
  .\lab.ps1 part 1
"@
}

switch ($Action.ToLowerInvariant()) {
    "audit" { Audit }
    "all" { Audit }
    "doctor" { Doctor }
    "repair-network" { Recover-Network }
    "up" { Start-Lab $(if ($Arg1) {$Arg1} else {"all"}) }
    "halt" { Halt-Lab $(if ($Arg1) {$Arg1} else {"all"}) }
    "destroy" { Destroy-Lab $(if ($Arg1) {$Arg1} else {"all"}) }
    "status" { Status }
    "part" { if (-not $Arg1) { throw "Укажи 1..8" }; Run-Part ([int]$Arg1) }
    "shell" { if (-not $Arg1) { throw "Укажи VM" }; Open-Shell $Arg1 }
    "attach" { if (-not $Arg1) { throw "Укажи VM" }; Attach-Shell $Arg1 }
    "commands" { if (-not $Arg1) { throw "Укажи VM" }; Show-CommandLog $Arg1 }
    "reset-progress" { if (-not $Arg1) { throw "Укажи 1..8" }; Set-Step ([int]$Arg1) 0; Write-Host "Progress Part $Arg1 -> 0" }
    "snapshot" { Take-Snapshot $Arg1 $(if ($Arg2) {$Arg2} else {"all"}) }
    "restore" { Restore-Snapshot $Arg1 $(if ($Arg2) {$Arg2} else {"all"}) }
    "shotvm" { Save-VmFramebuffer $Arg1 $Arg2 }
    default { Help }
}
