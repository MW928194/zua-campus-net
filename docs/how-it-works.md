# 工作原理与协议细节

> 本文档给想了解实现、或想适配其他学校的同学看。

## 一、校园网门户是怎么认证的

郑航的校园网（`ZUA-Student`）使用 `bossWebV1.0.1` 网页认证系统，门户地址
`http://202.196.169.166`。流程如下：

### 1. 网关重定向

连上 `ZUA-Student`（开放 Wi-Fi，无密码）后，设备会通过 DHCP 拿到 `10.x.x.x` 的地址；
此时任何 HTTP 访问都会被网关 302 重定向到认证页：

```
http://202.196.169.166/webauth.do?wlanacip=10.0.1.10&wlanacname=ZZHK-ZAX-BRAS
    &wlanuserip=<本机IP>&mac=<本机MAC>&vlan=0&url=<原访问地址>
```

### 2. 登录表单

认证页里有表单 `#goLoginForm`（method=post），关键字段：

| 字段 | 说明 |
|---|---|
| `userId` | 学号 |
| `passwd` | 密码（**明文提交**，无加密、无验证码） |
| `isRemind` / `remInfo` | “记住密码”复选框 |
| `desc_lb` | 用户协议复选框 |
| 其它 hidden 字段 | `scheme / serverIp / hostIp / pageid / templatetype / url / distoken ...` 照抄页面即可 |

提交地址为 `/webauth.do?<urlParameter>`，其中 `urlParameter` 就是页面里
`#urlParameter` 隐藏输入框的值（即上面那串查询参数）。

### 3. 认证状态查询

```
GET /webdisconnweb.do?wlanacname=ZZHK-ZAX-BRAS
```

- 已在线 → `302` 到 `index_auth.jsp...act=LOGINSUCC`
- 未在线 → 重定向回登录页（或 `index_auth.jsp`，其内联 JS 再跳到 `/webauth.do?...`）

### 4. 主动下线（仅测试用）

`POST /webdisconn.do?<urlParameter>`（页面上“下线”按钮的行为）。

## 二、本工具的实现

```
开机
 └─ 计划任务 CampusNet-AutoLogin（SYSTEM，AtStartup / AtLogOn）
      └─ powershell.exe -File C:\CampusNet\login.ps1
           ├─ 等 Wi-Fi 拿到 IP（.NET 网络接口 API，毫秒级）
           ├─ GET webdisconnweb.do 判断是否已认证
           ├─ 未认证：
           │    ├─ 优先用状态接口返回的登录页地址
           │    ├─ 否则请求 msftconnecttest/generate_204 抓网关 302 的 Location
           │    ├─ 否则用本机 IP/MAC + config 拼出登录页地址
           │    ├─ GET 登录页 → 解析全部表单字段（跳过 disabled）
           │    ├─ 填入 userId / passwd / isRemind / remInfo / desc_lb
           │    └─ POST /webauth.do?<urlParameter>
           ├─ 复查状态 → 记日志“登录成功”
           └─ 循环：默认每 10 秒复查，掉线自动重登；连续失败指数退避（4s→15s→60s→…→10min）
```

关键设计点：

- **SYSTEM 计划任务**：开机时即启动，早于用户登录/解锁；不依赖桌面会话。
- **常驻循环**：不只是开机，全天掉线（会话到期、IP 变化、休眠唤醒）都会自动重连。
- **动态参数**：`wlanuserip` / `mac` / `wlanacname` 等每次开机可能不同，所以不写死，从网关 302 或本机网卡现场取值。
- **密码存储**：Windows DPAPI `LocalMachine` 作用域加密，本机能读取密文的用户也能解密。安装目录和文件仅授权 SYSTEM 和 Administrators。
- **失败退避**：连续失败按 4s→15s→60s→120s→300s→600s 退避，避免触发账号锁定。

## 三、目录与配置

运行时目录 `C:\CampusNet`：

| 文件 | 说明 |
|---|---|
| `config.json` | 门户查询地址与参数，POST 目标另有限制 |
| `cred.dat` | 学号和 DPAPI 加密的密码 |
| `login.ps1` | 守护脚本 |
| `portal-lib.ps1` | 门户协议函数库 |
| `test.ps1` | 断网回环测试 |
| `login.log` | 运行日志（UTF-8） |
| `pause.flag` | 存在时暂停自动登录（GUI“暂停”按钮创建） |

`config.json` 默认值：

```json
{
  "portalHost": "202.196.169.166",
  "wlanacname": "ZZHK-ZAX-BRAS",
  "wlanacip": "10.0.1.10",
  "wlanInterface": "WLAN",
  "onlineCheckSeconds": 10,
  "internetCheckSeconds": 60,
  "ssidRefreshSeconds": 15,
  "offCampusCheckSeconds": 15,
  "maxLogBytes": 2097152,
  "campusSsids": ["ZUA-Student"],
  "gatewayProbes": [
    "http://www.msftconnecttest.com/redirect",
    "http://connect.rom.miui.com/generate_204"
  ]
}
```

| 配置项 | 说明 |
|---|---|
| `onlineCheckSeconds` | 在线时查询门户认证状态的间隔（秒），默认 10 |
| `internetCheckSeconds` | 在线时抽检真实联网的间隔（秒），默认 60；用于识别"门户残留在线" |
| `ssidRefreshSeconds` | SSID 缓存刷新间隔（秒），默认 15 |
| `offCampusCheckSeconds` | 非校园网待机时的检查间隔（秒），默认 15 |
| `maxLogBytes` | 日志轮转阈值（字节），默认 2MB，0 表示不轮转 |
| `campusSsids` | 按完整名称区分大小写匹配，旧默认 ZUA-* 仅匹配 ZUA-Student。空列表禁止提交 |
| `wlanInterface` | 无线网卡名称，默认 `WLAN` |
| `gatewayProbes` | 未认证时用于触发网关 302 的探测地址 |

### 状态机概览（v1.3.0）

```
每轮循环：
  [心跳]  每 6 小时记一条（顺带检查日志轮转）
  [暂停]  存在 pause.flag → 等待（-Once 模式直接退出）
  [网络变化] 地址或可用性变化时唤醒常规等待并清除网络缓存，保留失败退避
  [SSID]  每 ssidRefreshSeconds 刷新一次当前 Wi-Fi 名
  [非校园网] SSID 不属于 campusSsids → 只读 SSID 待机，不发任何网络请求；
  门户状态？
    ├─ Online  → 上轮在线且距上次成功检测 < internetCheckSeconds → 视为在线，睡 onlineCheckSeconds
    │            └─ 到点了 → 真实联网探测
    │                  ├─ 通  → 在线
    │                  └─ 不通 → 判定"门户残留在线"，强制重新认证（退避 10/30/120/300/600s）
    ├─ Unreachable
    │     ├─ 状态刚变化时强制刷新 SSID：若已是非校园网 → 转为待机
    │     └─ 否则 → 记录 Wi-Fi/IP 及错误，5 秒后重试
    └─ Offline/Unknown → 抓登录页 → 填表 → POST → 复查真实联网
```

## 四、认证范围和报告

表单提交目标固定为 `http://202.196.169.166`。仅修改配置无法适配其他学校。静态 IP 和网络名称检查无法验证门户身份，HTTP 仍有明文传输风险。

导出时读取 `login.log.1` 和 `login.log` 最近 30 天可用记录，按白名单转换为事件代码。若 Windows 事件日志可用，补充首条程序记录前最多 3 分钟起的系统启动及 WLAN 事件。时间为本机时间，精度为秒。没有匹配的系统事件时，对应的 sources 标志为 false。

- `watcher_start` 到 `login_ok` 可衡量一次守护启动后的登录耗时。先确认期间没有切网、长时间待机或手动测试。
- `already_online` 表示当时已有连接，统计时与新登录分开。
- `portal_unreachable` 表示暂时无法访问门户，可能还没有发送登录表单。
- `reauth_ok` 与 `reauth_failed` 表示门户在线但公网检测未通过后主动重新认证的结果。
- `recentFailures` 和 `recentCredentialErrors` 只统计最近 40 行，跨日分析请用 `history.events`。

## 五、已知限制

- 门户升级/改版会导致脚本失效，需要按新接口调整。
- 部分学校在锁屏状态下不连接 Wi-Fi（取决于网卡驱动/组策略），此时只能“解锁后立刻登录”。
- 密码明文提交是学校门户的设计，本工具只是重放浏览器本就会发的内容；请在可信网络使用。
