# Windows PowerShell 5.1，完全离线，不加载真实配置、凭据或计划任务。
$ErrorActionPreference = 'Stop'
$runtime = Join-Path $PSScriptRoot '../src/runtime'
. (Join-Path $runtime 'portal-lib.ps1')
$script:cfg = Get-DefaultCfg
function Assert-Result($ok, $label) { if (-not $ok) { throw $label } }
foreach ($ssid in @('', '正在识别...', 'ZUA-Guest', 'ZUA-Student 2', '手机热点')) {
    Assert-Result (-not (Test-CampusSsid $ssid)) "SSID $ssid"
}
$script:cfg.campusSsids = @('ZUA-*')
Assert-Result (Test-CampusSsid 'ZUA-Student') 'legacy student'
Assert-Result (-not (Test-CampusSsid 'ZUA-Guest')) 'legacy guest'
Assert-Result (-not (Test-CredentialError '服务器错误')) 'transient'
function netsh { return 'SSID : ZUA-Student' }
Assert-Result ((Get-CurrentSsid) -ceq 'ZUA-Student') 'netsh'
function netsh { return '' }
function Get-NetConnectionProfile { return @{ InterfaceAlias='WLAN'; Name='正在识别...' } }
Assert-Result (-not (Get-CurrentSsid)) 'profile'
function Get-CurrentSsid { return '手机热点' }
foreach ($hostName in @('example.invalid','202.196.169.166')) {
    $reason = ''
    try { Invoke-Http -Url "http://$hostName/webauth.do" -Method POST }
    catch { $reason = $_.Exception.Message }
    Assert-Result ($reason -match '拒绝向非指定门户|未确认校园网') 'POST guard'
}
# 从源码提取认证函数和主循环，跳过凭据解密和单实例锁。
$source = Get-Content (Join-Path $runtime 'login.ps1') -Raw
$start = $source.IndexOf('function Try-Login')
. ([scriptblock]::Create($source.Substring($start, $source.IndexOf('# ---------- Force') - $start)))
$loop = $source.Substring($source.IndexOf('$fail = 0'))
$loop = $loop.Replace('while ($true) {','foreach ($round in 1..2) {')
function Write-Log($Message) { $script:messages += $Message }
function Start-Sleep($Seconds) { $script:waits += $Seconds }
function Get-CurrentSsid { return $script:network }
function Get-PortalState { return @{ State = 'Online' } }
function Get-WlanLocal { return @{ IP = '192.0.2.1' } }
function Build-LoginUrl { return 'http://example.invalid/' }
function Complete-LoginUrl { return 'http://example.invalid/' }
function Get-HtmlInputs { return @{a=1;b=2;c=3} }
function Get-InputValue { return 'a=b' }
function Test-InternetReachable { return $false }
function Invoke-Http {
    param($Method)
    if ($Method -eq 'POST') { $script:posts++ }
    return @{ Status=200; Content=$script:html }
}
$script:PauseFile = Join-Path $env:TEMP ([guid]::NewGuid().ToString())
$script:LogFile = $script:PauseFile + '.log'
try {
    foreach ($case in 'unknown','stale','password') {
        $script:messages = @()
        $script:waits = @()
        $script:posts = 0
        $script:network = if ($case -eq 'unknown') { '' } else { 'ZUA-Student' }
        $script:html = if ($case -eq 'password') { "var s = '密码错误';" } else { '<html></html>' }
        $Once = $false
        $run = $loop
        if ($case -ne 'unknown') { $run = $loop.Replace('if (-not $Once) {','if ($false) {') }
        . ([scriptblock]::Create($run))
        Assert-Result (-not ($messages -match '异常|网络已在线')) "$case $messages"
        switch ($case) {
            unknown {
                Assert-Result ($posts -eq 0 -and $unknownCount -eq 2) 'unknown'
                Assert-Result ($null -ne $script:networkSignal) 'registration'
                $script:ssidCheckedAt = Get-Date
                [void]$script:networkSignal.Set()
                Wait-NetworkChange 1
                Assert-Result ($script:ssidCheckedAt -eq [datetime]::MinValue) 'network signal'
            }
            stale { Assert-Result ($posts -eq 2 -and ($waits -join ',') -eq '1,1,10,1,1,30') "stale $waits $messages" }
            password { Assert-Result ($posts -eq 1 -and (Test-Path $PauseFile)) "pause $messages" }
        }
    }
} finally {
    Remove-Item -LiteralPath $script:PauseFile -ErrorAction SilentlyContinue
}
'PASS offline'
