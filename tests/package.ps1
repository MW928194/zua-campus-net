# 离线测试。使用临时目录、模拟账号和计划任务替身，不注册、不启动计划任务。
$ErrorActionPreference = 'Stop'
# 先载入模块，避免 New-ScheduledTaskAction 自动导入时覆盖测试替身。
Import-Module ScheduledTasks -ErrorAction Stop
$script:RuntimeSource = Join-Path $PSScriptRoot '../src/runtime'
. (Join-Path $script:RuntimeSource 'install-lib.ps1')
. (Join-Path $script:RuntimeSource 'portal-lib.ps1')
. (Join-Path $PSScriptRoot '../src/app/report.ps1')
$script:cfg = Get-DefaultCfg
$script:CampusTargetDir = Join-Path $env:TEMP ("ZUA offline " + [guid]::NewGuid())
$script:CampusTaskName = 'ZUA-offline-dummy'
function New-CampusAcl([string]$Dir) { Assert-CampusDirectory $Dir }
function Stop-CampusWatcher {}
function Unregister-ScheduledTask {}
function Get-ScheduledTask {}
function Register-ScheduledTask {
    param($TaskName,$Action,$Trigger,$Settings,$Principal,$Description,[switch]$Force)
    if ($TaskName -ne 'ZUA-offline-dummy' -or $Trigger.Count -ne 2 -or
        $Action.Arguments -notlike '*login.ps1*' -or $Principal.UserId -notin 'SYSTEM','S-1-5-18','NT AUTHORITY\SYSTEM') { throw 'task definitions' }
    $script:registered=$true
}
function Start-ScheduledTask { if (-not $script:registered) {throw 'task missing'} }
function Get-CampusInstallInfo { @{TaskState='Running'} }
function Start-Sleep {}
foreach ($cmd in 'Register-ScheduledTask','Start-ScheduledTask','Unregister-ScheduledTask','Get-ScheduledTask') {
    if ((Get-Command $cmd).ModuleName -or (Get-Command $cmd).CommandType -ne 'Function') { throw "Missing mock: $cmd" }
}
$dir = $script:CampusTargetDir
try {
    $result = Install-CampusNet -UserId 'PRIVATE' -Password 'dummy-password'
    if (-not $script:registered) {throw 'mock registration not invoked'}
    foreach ($f in 'config.json','cred.dat','login.ps1','test.ps1','portal-lib.ps1') {
        if (!(Test-Path -LiteralPath (Join-Path $dir $f))) { throw "missing $f" }
    }
    if ((Get-Content -Raw -LiteralPath "$dir\cred.dat") -match 'dummy-password') { throw 'plaintext' }
    $log = Join-Path $dir 'login.log'
    @('2025-01-01 01:01:01  登录成功','2026-01-01 07:00:01  watcher started v1.3.0','2026-01-01 07:00:05  登录成功（POST HTTP 200）') | Set-Content -LiteralPath "$log.1" -Encoding UTF8
    @('2026-01-02 07:00:00  认证服务器不可达（Wi-Fi=PRIVATE，IP=192.0.2.4）','2026-01-02 07:00:01  第 1 次失败: 账号或密码被拒绝','2026-01-02 07:00:02  异常: PRIVATE','2026-01-02 07:00:03  重新认证成功: 登录成功','2026-01-02 07:00:04  urlParameter = PRIVATE') | Set-Content -LiteralPath $log -Encoding UTF8
    $h = Get-CampusHistory $log ([datetime]'2026-01-01') -SkipWindows
    $json = $h | ConvertTo-Json -Depth 6
    if (($h.events.event -join ',') -ne 'watcher_start,login_ok,portal_unreachable,credential_rejected,exception,reauth_ok' -or $json -match 'PRIVATE|192\.0\.2\.4|urlParameter') {throw 'invalid report'}
    $sentinel=Join-Path $dir 'personal.txt'
    Set-Content -LiteralPath $sentinel -Value 'test'
    $refused=$false
    try { Uninstall-CampusNet } catch { $refused=$true }
    if (!$refused -or !(Test-Path -LiteralPath $sentinel)) {throw 'unrelated file'}
    Remove-Item -LiteralPath $sentinel
    if (!(Uninstall-CampusNet)) {throw 'uninstall'}
    'PASS installation simulation, timeline and privacy'
} finally {
    if (Test-Path -LiteralPath $dir) {
        foreach ($name in ($script:CampusFiles + 'personal.txt')) {
            $file = Join-Path $dir $name
            if (Test-Path -LiteralPath $file -PathType Leaf) { Remove-Item -LiteralPath $file }
        }
        [IO.Directory]::Delete($dir,$false)
    }
}
