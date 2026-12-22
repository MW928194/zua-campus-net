# install-lib.ps1 —— 安装 / 卸载 / 暂停 / 状态查询（GUI 与命令行共用）
# 使用前需由调用方设置：
#   $script:CampusTargetDir  安装目录（默认 C:\CampusNet）
#   $script:CampusTaskName   计划任务名
#   $script:RuntimeSource    运行时脚本来源目录（login.ps1 / portal-lib.ps1 / test.ps1）
#   $script:cfg              配置（Get-DefaultCfg 的结果，可含已安装的 config.json 覆盖项）

# 安装和卸载都只处理本项目已知的文件，避免误改同名目录中的其他内容。
$script:CampusFiles = @(
    'login.ps1','portal-lib.ps1','test.ps1','cred.dat','config.json','pause.flag',
    'login.log','login.log.1','测试报告.txt','login.ps1.v1.2.5.bak','portal-lib.ps1.v1.2.5.bak',
    '测试.bat','恢复自动登录.bat','卸载.bat','暂停自动登录.bat','诊断.bat','uninstall.ps1'
)

function Assert-CampusDirectory([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir)) { return }
    $root = Get-Item -LiteralPath $Dir -Force -ErrorAction Stop
    if (-not $root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw '安装路径必须为本地目录，不能是链接。'
    }
    foreach ($item in Get-ChildItem -LiteralPath $Dir -Force -ErrorAction Stop) {
        if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $item.LinkType -eq 'HardLink' -or $item.Name -notin $script:CampusFiles) {
            throw "请先移出安装目录中的非程序文件或链接：$($item.Name)"
        }
    }
}

function New-CampusAcl {
    param([string]$Dir)
    $ErrorActionPreference = 'Stop'
    # 先保护目录，再重置旧版文件的显式权限和所有者。
    $root = Get-Item -LiteralPath $Dir -Force
    if ($root.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '安装目录不能是链接' }
    foreach ($item in @($root) + @(Get-ChildItem -LiteralPath $Dir -Force)) {
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '安装目录内存在链接' }
        if ($item.PSIsContainer -and $item.FullName -ne $root.FullName) { throw '请先移出安装目录内的子目录' }
        $flags = if ($item.PSIsContainer) { 'OICI' } else { '' }
        $acl = Get-Acl -LiteralPath $item.FullName
        $acl.SetSecurityDescriptorSddlForm("O:BAD:P(A;$flags;FA;;;SY)(A;$flags;FA;;;BA)")
        Set-Acl -LiteralPath $item.FullName -AclObject $acl
        $actual = Get-Acl -LiteralPath $item.FullName
        $sidType = [Security.Principal.SecurityIdentifier]
        $rules = @($actual.GetAccessRules($true, $true, $sidType))
        $expectedInheritance = if ($item.PSIsContainer) { 3 } else { 0 }
        $invalid = @($rules | Where-Object {
            $_.AccessControlType -ne 'Allow' -or $_.FileSystemRights -ne 'FullControl' -or
            [int]$_.InheritanceFlags -ne $expectedInheritance -or [int]$_.PropagationFlags -ne 0
        })
        if (-not $actual.AreAccessRulesProtected -or $actual.GetOwner($sidType).Value -ne 'S-1-5-32-544' -or
            $rules.Count -ne 2 -or $invalid.Count -or
            'S-1-5-18' -notin $rules.IdentityReference.Value -or 'S-1-5-32-544' -notin $rules.IdentityReference.Value) {
            throw "权限验证失败：$($item.Name)"
        }
    }
}

function Get-CampusWatcherPids {
    try {
        $procs = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -and ($_.CommandLine -match '(?i)\s-File\s+"?C:\\CampusNet\\login\.ps1"?(?:\s|$)') }
        return @($procs | Select-Object -ExpandProperty ProcessId)
    } catch { return @() }
}

function Stop-CampusWatcher {
    try { Stop-ScheduledTask -TaskName $script:CampusTaskName -ErrorAction SilentlyContinue } catch {}
    foreach ($procId in (Get-CampusWatcherPids)) {
        try { Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue } catch {}
    }
    Start-Sleep -Milliseconds 500
}

function Get-CampusInstallInfo {
    $dir = $script:CampusTargetDir
    $taskName = $script:CampusTaskName
    $logFile = Join-Path $dir 'login.log'
    $info = [ordered]@{
        Installed   = (Test-Path (Join-Path $dir 'cred.dat'))
        Paused      = (Test-Path (Join-Path $dir 'pause.flag'))
        TaskName    = $taskName
        TaskState   = '未注册'
        TaskLastRun = ''
        TaskResult  = ''
        WatcherPids = @()
        LogFile     = $logFile
        LogTail     = @()
        AccountId   = ''
    }
    try {
        $t = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
        $info.TaskState = [string]$t.State
        $ti = Get-ScheduledTaskInfo -TaskName $taskName -ErrorAction SilentlyContinue
        if ($ti) {
            if ($ti.LastRunTime) { $info.TaskLastRun = $ti.LastRunTime.ToString('MM-dd HH:mm:ss') }
            $info.TaskResult = [string]$ti.LastTaskResult
        }
    } catch {}
    $info.WatcherPids = @(Get-CampusWatcherPids)
    if (Test-Path $logFile) {
        try { $info.LogTail = @(Get-Content -LiteralPath $logFile -Encoding UTF8 -Tail 40) } catch {}
    }
    if ($info.Installed) {
        try {
            $c = Get-Content -LiteralPath (Join-Path $dir 'cred.dat') -Raw | ConvertFrom-Json
            $id = [string]$c.userId
            if ($id.Length -gt 5) { $info.AccountId = $id.Substring(0, 4) + '****' + $id.Substring($id.Length - 2) } else { $info.AccountId = $id }
        } catch {}
    }
    return $info
}

function Set-CampusPaused {
    param([bool]$Paused)
    $dir = $script:CampusTargetDir
    $flag = Join-Path $dir 'pause.flag'
    if ($Paused) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Set-Content -LiteralPath $flag -Value 'paused by GUI' -Encoding ASCII
    } else {
        Remove-Item -LiteralPath $flag -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 400
}

function Install-CampusNet {
    param(
        [Parameter(Mandatory = $true)][string]$UserId,
        [Parameter(Mandatory = $true)][string]$Password
    )
    $ErrorActionPreference = 'Stop'
    $dir = $script:CampusTargetDir
    $runtime = $script:RuntimeSource
    $taskName = $script:CampusTaskName

    Assert-CampusDirectory $dir
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    New-CampusAcl -Dir $dir

    foreach ($f in @('portal-lib.ps1', 'login.ps1', 'test.ps1')) {
        $srcFile = Join-Path $runtime $f
        if (-not (Test-Path $srcFile)) { throw "缺少运行文件：$srcFile" }
        Copy-Item -LiteralPath $srcFile -Destination (Join-Path $dir $f) -Force
    }

    ConvertTo-Json -InputObject $script:cfg -Depth 4 | Set-Content -LiteralPath (Join-Path $dir 'config.json') -Encoding UTF8

    Add-Type -AssemblyName System.Security
    $enc = [System.Security.Cryptography.ProtectedData]::Protect([System.Text.Encoding]::UTF8.GetBytes($Password), $null, 'LocalMachine')
    $credObj = [ordered]@{
        userId    = $UserId
        pass      = [Convert]::ToBase64String($enc)
        createdAt = (Get-Date).ToString('s')
    }
    ConvertTo-Json -InputObject $credObj | Set-Content -LiteralPath (Join-Path $dir 'cred.dat') -Encoding UTF8

    Remove-Item -LiteralPath (Join-Path $dir 'pause.flag') -Force -ErrorAction SilentlyContinue


    $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $action = New-ScheduledTaskAction -Execute $psExe `
        -Argument ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $dir 'login.ps1') + '"') `
        -WorkingDirectory $dir
    $triggers = @(
        (New-ScheduledTaskTrigger -AtStartup),
        (New-ScheduledTaskTrigger -AtLogOn)
    )
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) `
        -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
    $principalTask = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    Stop-CampusWatcher
    Register-ScheduledTask -Force -TaskName $taskName -Action $action -Trigger $triggers -Settings $settings `
        -Principal $principalTask -Description '郑航校园网自动登录 / 掉线重连（SYSTEM，开机启动）' | Out-Null

    Start-ScheduledTask -TaskName $taskName
    Start-Sleep -Seconds 2
    return (Get-CampusInstallInfo)
}

function Uninstall-CampusNet {
    $dir = $script:CampusTargetDir
    Assert-CampusDirectory $dir
    Stop-CampusWatcher
    $task = Get-ScheduledTask -TaskPath '\' -TaskName $script:CampusTaskName -ErrorAction SilentlyContinue
    if ($task) { Unregister-ScheduledTask -InputObject $task -Confirm:$false -ErrorAction Stop }
    if (Test-Path -LiteralPath $dir) {
        foreach ($name in $script:CampusFiles) {
            $file = Join-Path $dir $name
            if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file -Force -ErrorAction Stop }
        }
        [IO.Directory]::Delete($dir,$false)
    }
    return (-not (Test-Path -LiteralPath $dir))
}
