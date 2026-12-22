# Windows 安全提示与校验

EXE 尚未进行代码签名。运行时会请求管理员权限、启动 PowerShell，安装时会保存加密凭据并注册 SYSTEM 任务。安全软件可能针对这些操作显示警告。

遇到拦截先停止安装。确认来源是 [项目发布页](https://github.com/MW928194/zua-campus-net/releases)，在下载目录运行以下命令，对照同一版本的 `SHA256SUMS.txt`。

```powershell
Get-FileHash -Algorithm SHA256 .\ZUA-CampusNet-1.3.0.exe
```

校验值相同仅表示文件与发布产物一致。若校验失败或无法确认可信，请勿运行。保留系统防护，检查检测名称和文件路径，必要时向安全软件厂商提交核查。反馈时可提供版本和检测名称，请不要提交凭据目录或原始日志。
