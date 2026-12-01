# 校园网连接助手

面向 Windows 的北京师范大学校园网状态监测与自动认证工具。程序提供桌面控制面板、系统托盘后台监测、多账号认证、安装器和卸载器。

## 功能

- 每 30 秒检查互联网连接，并在持续断网后启动恢复流程。
- WLAN 断开时，尝试连接已保存的 `BNU` Wi-Fi 配置；Wi-Fi 已连接时不会主动断开或重连。
- 使用门户认证账号自动登录。账号按设置中的优先级逐个尝试；一个账号未能确认登录时会继续尝试下一个。
- 断网后按持续时间分段重试：前 2 小时每 15 分钟，2 到 12 小时每 30 分钟，超过 12 小时后每小时。网络恢复后重置计时。
- 每次连续断网期间最多自动打开一次校园网门户页面，避免重复打开浏览器标签页。
- 通过托盘控制面板查看网络状态、当前门户账号、流量、在线时长和账户余额；可以管理账号、切换账号、启动或停止监测。
- 支持 Windows 登录自启动、打开程序时自动启动监测，以及关闭窗口后继续驻留托盘。

## 安装和更新

运行 **安装校园网连接助手.exe**。默认安装到当前 Windows 用户的 `%LOCALAPPDATA%\Programs\校园网连接助手`，不需要管理员权限。

如果检测到已有安装，安装器会优先使用已记录的原安装路径，并显示“更新”。确认后会尝试关闭旧程序、停止旧版后台监测，再覆盖应用文件。账号、设置和日志保存在用户数据目录，更新时会保留。

首次安装后，在程序的“设置”中添加校园网账号，并按需要开启“Windows 登录时自动启动”和“打开助手时自动启动检测”。账号需要在每台 Windows 电脑上分别设置。

运行 **卸载校园网连接助手.exe** 可移除程序。卸载时默认保留本机账号、设置和日志；勾选删除数据后才会移除这些内容。

## 构建

构建需要 Windows、Windows PowerShell 5.1 和 .NET Framework C# 编译器。`portal-login.js` 的认证、门户查询和账号切换功能需要安装 Node.js，并确保 `node.exe` 可从 `PATH` 找到。

先关闭正在运行的校园网连接助手，然后在仓库根目录依次运行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\构建卸载程序.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\构建EXE.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\构建安装程序.ps1
```

构建输出：

- `校园网连接助手.exe`：桌面程序和内置监测器。
- `卸载校园网连接助手.exe`：独立卸载程序。
- `安装校园网连接助手.exe`：包含主程序、卸载程序、图标和门户辅助脚本的分发包。

主要源文件为 `CampusNetworkApp.ps1`、`开机网络检测.ps1`、`CampusNetworkAppHost.cs`、`CampusNetworkInstallerHost.cs`、`CampusNetworkUninstaller.ps1`、`CampusNetworkUninstallerHost.cs` 和 `portal-login.js`。

## 本机数据与隐私

程序数据保存在 `%LOCALAPPDATA%\CampusNetworkCheck`，包括账号凭据、设置和运行日志。账号密码使用当前 Windows 用户的 DPAPI 加密保存；凭据不能直接复制到另一台电脑或另一个 Windows 用户下使用，需要在目标电脑重新输入。

构建和分发仓库不需要包含个人账号、密码或本机数据目录。门户认证由本机的 `portal-login.js` 与校园网门户通信，不经过本项目的远程服务器。

## 运行限制

- 本工具针对北京师范大学校园网门户配置，门户地址为 `172.16.202.202`。
- 电脑关机、休眠或后台监测停止时，自动重试也会暂停；恢复运行后监测器会继续工作。
- 自动认证需要网络可达、门户可用、账号状态允许登录，并且 Node.js 已正确安装。
