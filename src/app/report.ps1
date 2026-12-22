# 仅输出固定事件代码和本机时间，忽略原始消息中的网络名、地址和认证参数。
function Get-CampusEventCode([string]$Message) {
    switch -Regex ($Message) {
        '^watcher started ' { return 'watcher_start' }
        '^等待识别' { return 'identifying' }
        '^非校园网|^当前 Wi-Fi「.*」不是校园网' { return 'off_campus' }
        '^网络未认证' { return 'auth_needed' }
        '^正在获取登录页|^登录页:' { return 'login_page' }
        '^登录成功' { return 'login_ok' }
        '^网络已在线|^已在线|^网关显示已在线' { return 'already_online' }
        '^认证服务器不可达' { return 'portal_unreachable' }
        '^门户显示在线' { return 'internet_check_failed' }
        '^重新认证成功' { return 'reauth_ok' }
        '账号或密码被拒绝' { return 'credential_rejected' }
        '^重新认证失败' { return 'reauth_failed' }
        '^第 \d+ 次失败|^登录失败' { return 'login_failed' }
        '^心跳：.*状态=online）$' { return 'heartbeat_online' }
        '^心跳' { return 'heartbeat' }
        '^异常' { return 'exception' }
        '^网络变化监听不可用' { return 'listener_unavailable' }
        '^检测到 pause' { return 'paused' }
        '^Wi-Fi 未连接' { return 'no_ip' }
        '^已有守护' { return 'duplicate' }
        '^等待 \d+ 秒' { return 'backoff' }
        '^读取凭据失败|^缺少凭据' { return 'credential_unavailable' }
        '^FORCE 结果|^manual once' { return 'manual_test' }
    }
}

function Get-CampusHistory([string]$LogFile, [datetime]$Since, [switch]$SkipWindows) {
    $rows = [Collections.Generic.List[object]]::new()
    foreach ($path in @("$LogFile.1",$LogFile)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        foreach ($line in Get-Content -LiteralPath $path -Encoding UTF8 -ErrorAction Stop) {
            if ($line -notmatch '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\s+(.+)$') { continue }
            $stamp = $Matches[1]
            $message = $Matches[2]
            $when = [datetime]::MinValue
            if (-not [datetime]::TryParseExact($stamp,'yyyy-MM-dd HH:mm:ss',[cultureinfo]::InvariantCulture,'None',[ref]$when) -or $when -lt $Since) { continue }
            $code = Get-CampusEventCode $message
            if ($code) { $rows.Add([pscustomobject]@{time=$stamp; event=$code}) }
        }
    }
    # 从首条记录前 3 分钟开始匹配开机事件。系统日志缺失时仍保留守护进程事件。
    $sources = [ordered]@{systemBootEvents=$false; wifiEvents=$false}
    if ($rows.Count -and -not $SkipWindows) {
        $from = [datetime]::ParseExact($rows[0].time,'yyyy-MM-dd HH:mm:ss',[cultureinfo]::InvariantCulture).AddMinutes(-3)
        if ($from -lt $Since) { $from = $Since }
        foreach ($key in @('systemBootEvents','wifiEvents')) {
            $q = if ($key -eq 'systemBootEvents') {
                @{LogName='System'; ProviderName='Microsoft-Windows-Kernel-General'; Id=12; StartTime=$from}
            } else {
                @{LogName='Microsoft-Windows-WLAN-AutoConfig/Operational'; Id=8001,8003; StartTime=$from}
            }
            try {
                foreach ($ev in Get-WinEvent -FilterHashtable $q -ErrorAction Stop) {
                    $code = switch ($ev.Id) {
                        12 {'boot'}
                        8001 {if ($ev.ToXml() -cmatch '>ZUA-Student<') {'campus_wifi'} else {'other_wifi'}}
                        8003 {'disconnect'}
                    }
                    $rows.Add([pscustomobject]@{time=$ev.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss');event=$code})
                }
                $sources[$key] = $true
            } catch { $sources[$key] = $false }
        }
    }
    [ordered]@{since=$Since.ToString('yyyy-MM-dd HH:mm:ss');sources=$sources;events=@($rows | Sort-Object time)}
}
