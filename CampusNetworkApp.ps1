[CmdletBinding()]
param([switch]$SelfTest, [string]$MonitorScript)

$ErrorActionPreference = 'Stop'
$script:monitorPowerShell = $null
$taskName = 'Campus Network Check and Portal'
$dataDirectory = Join-Path $env:LOCALAPPDATA 'CampusNetworkCheck'
$credentialPath = Join-Path $dataDirectory 'credential.xml'
$settingsPath = Join-Path $dataDirectory 'settings.json'
$startupRunPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$startupValueName = 'CampusNetworkAssistant'
$rejectedPath = Join-Path $dataDirectory 'auth-rejected.flag'
$legacyBlockedPath = Join-Path $dataDirectory 'auth-blocked.flag'
$logPath = Join-Path $dataDirectory 'startup.log'

function Get-SavedCredentials {
    if (-not (Test-Path -LiteralPath $credentialPath)) { return @() }
    try {
        $items = @(Import-Clixml -LiteralPath $credentialPath -ErrorAction Stop)
        return @($items | Where-Object { $_ -is [System.Management.Automation.PSCredential] })
    } catch { return @() }
}

function Save-SavedCredentials {
    param([object[]]$Credentials)
    $valid = @($Credentials | Where-Object { $_ -is [System.Management.Automation.PSCredential] })
    New-Item -ItemType Directory -Path $dataDirectory -Force | Out-Null
    if ($valid.Count -eq 0) {
        Remove-Item -LiteralPath $credentialPath -Force -ErrorAction SilentlyContinue
    } else {
        $valid | Export-Clixml -LiteralPath $credentialPath -Force
    }
    Remove-Item -LiteralPath $rejectedPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $legacyBlockedPath -Force -ErrorAction SilentlyContinue
}

function Get-SavedAccount {
    $accounts = @(Get-SavedCredentials)
    if ($accounts.Count -eq 0) {
        if (Test-Path -LiteralPath $credentialPath) { return '凭据不可用' }
        return '未设置'
    }
    return $accounts[0].UserName
}

function Get-RecentRecovery {
    if (-not (Test-Path -LiteralPath $logPath)) { return '暂无记录' }
    try {
        $lines = @(Get-Content -LiteralPath $logPath -Tail 500 -ErrorAction Stop)
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            $line = $lines[$i]
            if ($line -match '^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) (Internet connection restored\.|Internet restored after Wi-Fi reconnect attempt\.|Internet available after portal authentication check\.)$') {
                $method = switch ($Matches[2]) {
                    'Internet restored after Wi-Fi reconnect attempt.' { 'Wi-Fi 重连' }
                    'Internet available after portal authentication check.' { '门户认证检查' }
                    default { '连接恢复' }
                }
                return "$($Matches[1]) · $method"
            }
        }
    } catch { return '日志读取失败' }
    return '暂无记录'
}

function Get-MonitorState {
    if ($null -eq $script:monitorPowerShell) { return '已停止' }
    switch ($script:monitorPowerShell.InvocationStateInfo.State.ToString()) {
        'Running' { return '运行中' }
        'NotStarted' { return '已停止' }
        'Completed' { return '已停止' }
        'Stopped' { return '已停止' }
        'Failed' { return '启动失败' }
        default { return $script:monitorPowerShell.InvocationStateInfo.State.ToString() }
    }
}

if ($SelfTest) {
    [pscustomobject]@{
        Account = Get-SavedAccount
        RecentRecovery = Get-RecentRecovery
        Monitor = Get-MonitorState
        AuthenticationRejected = Test-Path -LiteralPath $rejectedPath
    } | Format-List
    exit 0
}



function Remove-LegacyMonitorTask {
    $legacyTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($null -eq $legacyTask) { return }
    if ($legacyTask.State -eq 'Running') {
        Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        $deadline = (Get-Date).AddSeconds(10)
        do {
            Start-Sleep -Milliseconds 200
            $legacyTask = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        } while ($legacyTask -and $legacyTask.State -in @('Running', 'Stopping') -and (Get-Date) -lt $deadline)
    }
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
}
function Stop-EmbeddedMonitoring {
    if ($null -eq $script:monitorPowerShell) { return }
    try {
        if ($script:monitorPowerShell.InvocationStateInfo.State -eq [System.Management.Automation.PSInvocationState]::Running) {
            $script:monitorPowerShell.Stop()
        }
    } finally {
        $script:monitorPowerShell.Dispose()
        $script:monitorPowerShell = $null
    }
}

function Start-EmbeddedMonitoring {
    if ((Get-MonitorState) -eq '运行中') { return $true }
    if ([string]::IsNullOrWhiteSpace($MonitorScript)) {
        $hint.Text = '内置监测脚本未加载，请重新构建程序。'
        return $false
    }
    try {
        $script:monitorPowerShell = [System.Management.Automation.PowerShell]::Create()
        $script:monitorPowerShell.AddScript($MonitorScript).AddParameter('Monitor') | Out-Null
        $null = $script:monitorPowerShell.BeginInvoke()
        Update-LocalState
        return $true
    } catch {
        Stop-EmbeddedMonitoring
        $hint.Text = "启动检测失败：$($_.Exception.Message)"
        $hint.ForeColor = [System.Drawing.Color]::FromArgb(183, 57, 45)
        return $false
    }
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = '校园网连接助手'
$form.ShowInTaskbar = $true
$form.ClientSize = New-Object System.Drawing.Size(580, 620)
$form.MinimumSize = New-Object System.Drawing.Size(580, 620)
$form.StartPosition = 'CenterScreen'
$form.BackColor = [System.Drawing.Color]::FromArgb(246, 248, 252)
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)
$form.AutoScaleMode = 'Dpi'

$script:notifyIcon = New-Object System.Windows.Forms.NotifyIcon
$script:notifyIcon.Icon = [System.Drawing.Icon]::ExtractAssociatedIcon([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
$script:notifyIcon.Text = '校园网连接助手'
$script:notifyIcon.Visible = $true
$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$openTrayItem = $trayMenu.Items.Add('打开校园网连接助手')
$null = $trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$script:openSettingsTrayItem = $trayMenu.Items.Add('打开设置')
$script:startupTrayItem = New-Object System.Windows.Forms.ToolStripMenuItem('开机自启动')
$script:startupTrayItem.CheckOnClick = $true
$null = $trayMenu.Items.Add($script:startupTrayItem)
$null = $trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$exitTrayItem = $trayMenu.Items.Add('退出校园网连接助手')
$script:notifyIcon.ContextMenuStrip = $trayMenu

function Add-Label {
    param($Parent, [string]$Text, [int]$X, [int]$Y, [int]$Width, [int]$Height, [float]$Size = 9, [bool]$Bold = $false)
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Text
    $label.Location = New-Object System.Drawing.Point($X, $Y)
    $label.Size = New-Object System.Drawing.Size($Width, $Height)
    $label.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', $Size, $(if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }))
    $label.ForeColor = [System.Drawing.Color]::FromArgb(39, 49, 66)
    $Parent.Controls.Add($label)
    return $label
}

function Add-Card {
    param([int]$X, [int]$Y, [int]$Width, [int]$Height)
    $panel = New-Object System.Windows.Forms.Panel
    $panel.Location = New-Object System.Drawing.Point($X, $Y)
    $panel.Size = New-Object System.Drawing.Size($Width, $Height)
    $panel.BackColor = [System.Drawing.Color]::White
    $form.Controls.Add($panel)
    return $panel
}

function Add-Button {
    param([string]$Text, [int]$X, [int]$Y, [int]$Width, [bool]$Primary = $false)
    $button = New-Object System.Windows.Forms.Button
    $button.Text = $Text
    $button.Location = New-Object System.Drawing.Point($X, $Y)
    $button.Size = New-Object System.Drawing.Size($Width, 38)
    $button.FlatStyle = 'Flat'
    $button.Cursor = 'Hand'
    $button.BackColor = if ($Primary) { [System.Drawing.Color]::FromArgb(44, 104, 214) } else { [System.Drawing.Color]::White }
    $button.ForeColor = if ($Primary) { [System.Drawing.Color]::White } else { [System.Drawing.Color]::FromArgb(44, 104, 214) }
    $button.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(210, 219, 235)
    $form.Controls.Add($button)
    return $button
}

$null = Add-Label $form '校园网连接助手' 24 18 520 40 17 $true
$null = Add-Label $form 'BNU · 自动监测与连接状态' 25 56 520 24 9 $false

$networkCard = Add-Card 24 92 532 72
$null = Add-Label $networkCard '当前网络' 16 10 200 22
$networkValue = Add-Label $networkCard '正在检测…' 16 34 490 27 12 $true

$recoveryCard = Add-Card 24 176 532 66
$null = Add-Label $recoveryCard '最近一次恢复联网' 16 8 450 20
$recoveryValue = Add-Label $recoveryCard '暂无记录' 16 30 490 26 11 $true

$accountCard = Add-Card 24 254 260 74
$null = Add-Label $accountCard '当前登录账号' 16 9 150 20
$accountValue = Add-Label $accountCard '正在查询门户…' 16 33 158 28 11 $true
$switchAccountButton = New-Object System.Windows.Forms.Button
$switchAccountButton.Text = '切换'
$switchAccountButton.Location = New-Object System.Drawing.Point(184, 25)
$switchAccountButton.Size = New-Object System.Drawing.Size(60, 32)
$switchAccountButton.FlatStyle = 'Flat'
$switchAccountButton.BackColor = [System.Drawing.Color]::FromArgb(44, 104, 214)
$switchAccountButton.ForeColor = [System.Drawing.Color]::White
$switchAccountButton.Cursor = 'Hand'
$accountCard.Controls.Add($switchAccountButton)

$monitorCard = Add-Card 296 254 260 74
$null = Add-Label $monitorCard '后台监测' 16 9 220 20
$monitorValue = Add-Label $monitorCard '读取中…' 16 33 228 28 11 $true

$portalInfoCard = Add-Card 24 340 532 178
$null = Add-Label $portalInfoCard '上网认证网关' 16 10 500 24 14 $true
$null = Add-Label $portalInfoCard '用户账号' 16 44 75 24 9 $true
$portalUsernameValue = Add-Label $portalInfoCard '读取中…' 94 44 155 24 10 $false
$null = Add-Label $portalInfoCard '已用流量' 270 44 75 24 9 $true
$trafficValue = Add-Label $portalInfoCard '读取中…' 348 44 165 24 10 $false
$null = Add-Label $portalInfoCard '已用时长' 16 84 75 24 9 $true
$durationValue = Add-Label $portalInfoCard '读取中…' 94 84 155 24 10 $false
$null = Add-Label $portalInfoCard '账户余额' 270 84 75 24 9 $true
$balanceValue = Add-Label $portalInfoCard '读取中…' 348 84 165 24 10 $false
$null = Add-Label $portalInfoCard 'IP 地址' 16 124 75 24 9 $true
$ipValue = Add-Label $portalInfoCard '读取中…' 94 124 155 24 10 $false
$null = Add-Label $portalInfoCard '产品名称' 270 124 75 24 9 $true
$productValue = Add-Label $portalInfoCard '读取中…' 348 124 165 24 10 $false

$checkButton = Add-Button '立即检测' 24 536 118 $true
$accountButton = Add-Button '账号管理' 150 536 118
$startButton = Add-Button '启动监测' 276 536 132
$stopButton = Add-Button '停止监测' 416 536 140
$hint = Add-Label $form '状态每 30 秒刷新。密码仅保存在当前 Windows 用户的加密凭据中。' 25 586 530 25 8 $false
$settingsButton = Add-Button '设置 ⚙' 464 19 92 $true
$settingsButton.BringToFront()

$script:appSettings = [pscustomobject]@{ CloseAction = 'Tray'; AutoStartMonitor = $false }
if (Test-Path -LiteralPath $settingsPath) {
    try {
        $savedSettings = Get-Content -LiteralPath $settingsPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        if ($savedSettings.CloseAction -in @('Exit', 'Tray')) { $script:appSettings.CloseAction = $savedSettings.CloseAction }
        if ($null -ne $savedSettings.AutoStartMonitor) { $script:appSettings.AutoStartMonitor = [bool]$savedSettings.AutoStartMonitor }
    } catch { }
}



$script:probeActive = $false
$script:probeClient = $null
$script:probeIndex = 0
$script:probeChecks = @(
    @{ Uri = 'https://www.msftconnecttest.com/connecttest.txt'; Body = 'Microsoft Connect Test' },
    @{ Uri = 'https://www.baidu.com/'; Body = $null }
)
$script:lastProbe = [datetime]::MinValue
$script:allowExit = $false
$script:activateEvent = $null
$script:exitEvent = $null
try {
    $script:activateEvent = [System.Threading.EventWaitHandle]::OpenExisting('Local\CampusNetworkApp.Gui.Activate')
} catch [System.Threading.WaitHandleCannotBeOpenedException] { }
try {
    $script:exitEvent = [System.Threading.EventWaitHandle]::OpenExisting('Local\CampusNetworkApp.Gui.Exit')
} catch [System.Threading.WaitHandleCannotBeOpenedException] { }

function Show-MainWindow {
    if ($form.IsDisposed) { return }
    if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
        $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    }
    if (-not $form.Visible) { $form.Show() }
    $form.Activate()
}

function Set-NetworkProbeResult {
    param([bool]$Online)
    $script:probeActive = $false
    $script:probeClient = $null
    $script:lastProbe = Get-Date
    if ($form.IsDisposed) { return }
    $networkValue.Text = if ($Online) { '互联网可用' } else { '互联网不可用或检测失败' }
    $networkValue.ForeColor = if ($Online) { [System.Drawing.Color]::FromArgb(29, 132, 85) } else { [System.Drawing.Color]::FromArgb(183, 57, 45) }
}

function Start-NetworkProbeTarget {
    if ($script:probeIndex -ge $script:probeChecks.Count) {
        Set-NetworkProbeResult $false
        return
    }

    $check = $script:probeChecks[$script:probeIndex]
    $client = New-Object System.Net.WebClient
    $client.Encoding = [System.Text.Encoding]::UTF8
    $script:probeClient = $client
    $client.add_DownloadStringCompleted({
        param($sender, $e)
        $expectedBody = $script:probeChecks[$script:probeIndex].Body
        $online = $null -eq $e.Error
        if ($online -and $null -ne $expectedBody) {
            $online = $e.Result.Trim() -eq $expectedBody
        } elseif ($online) {
            $online = -not [string]::IsNullOrWhiteSpace($e.Result)
        }

        $sender.Dispose()
        $script:probeClient = $null
        if ($online) {
            Set-NetworkProbeResult $true
        } else {
            $script:probeIndex++
            Start-NetworkProbeTarget
        }
    })
    $client.DownloadStringAsync([uri]$check.Uri)
}

function Start-NetworkProbe {
    if ($script:probeActive) { return }
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.SecurityProtocolType]::Tls12
    $script:probeActive = $true
    $script:probeIndex = 0
    $networkValue.Text = '正在检测…'
    Start-NetworkProbeTarget
}

function Update-LocalState {
    $recoveryValue.Text = Get-RecentRecovery
    $state = Get-MonitorState
    $monitorValue.Text = $state
    $startButton.Enabled = $state -in @('已停止', '已禁用')
    $stopButton.Enabled = $state -eq '运行中'
    if (Test-Path -LiteralPath $rejectedPath) {
        $hint.Text = '门户暂未接受认证，后台会按断网时长逐步放慢重试；请确认账号状态。'
        $hint.ForeColor = [System.Drawing.Color]::FromArgb(183, 105, 35)
    } else {
        $hint.Text = '状态每 30 秒刷新。密码仅保存在当前 Windows 用户的加密凭据中。'
        $hint.ForeColor = [System.Drawing.Color]::FromArgb(95, 105, 120)
    }
}

function Set-PortalStats {
    param($Stats)
    if ($null -eq $Stats) {
        $portalUsernameValue.Text = '未登录'
        $trafficValue.Text = '—'
        $durationValue.Text = '—'
        $balanceValue.Text = '—'
        $ipValue.Text = '—'
        $productValue.Text = '—'
        return
    }
    $portalUsernameValue.Text = if ($Stats.username) { [string]$Stats.username } else { '—' }
    $trafficValue.Text = '—'
    $byteCount = 0.0
    if ([double]::TryParse([string]$Stats.sum_bytes, [ref]$byteCount) -and $byteCount -ge 0) {
        $trafficValue.Text = '{0:N2} GB' -f ($byteCount / 1GB)
    }
    $durationValue.Text = '—'
    $seconds = 0.0
    if ([double]::TryParse([string]$Stats.sum_seconds, [ref]$seconds) -and $seconds -ge 0) {
        $totalSeconds = [long][math]::Floor($seconds)
        $hours = [math]::Floor($totalSeconds / 3600)
        $minutes = [math]::Floor(($totalSeconds % 3600) / 60)
        $remainingSeconds = $totalSeconds % 60
        $durationValue.Text = '{0}小时{1}分{2}秒' -f $hours, $minutes, $remainingSeconds
    }
    $balanceValue.Text = if ($null -ne $Stats.user_balance -and [string]$Stats.user_balance -ne '') { [string]$Stats.user_balance } else { '—' }
    $ipValue.Text = if ($Stats.online_ip) { [string]$Stats.online_ip } else { '—' }
    $productValue.Text = if ($Stats.product_name) { [string]$Stats.product_name } else { '—' }
}

$script:accountProbeActive = $false
$script:lastAccountProbe = [datetime]::MinValue
$script:accountProbeProcess = $null
function Start-AccountProbe {
    if ($null -ne $script:accountProbeProcess) {
        if (-not $script:accountProbeProcess.HasExited) { return }
        try {
            $output = $script:accountProbeProcess.StandardOutput.ReadToEnd()
            $script:accountProbeProcess.Dispose()
            $script:accountProbeProcess = $null
            $info = $output | ConvertFrom-Json -ErrorAction Stop
            if ($info.status -eq 'already_online' -and -not [string]::IsNullOrWhiteSpace($info.username)) {
                $accountValue.Text = [string]$info.username
                Set-PortalStats $info.stats
            } elseif ($info.status -eq 'already_online') {
                $accountValue.Text = '已联网，门户未返回账号'
                Set-PortalStats $info.stats
            } else {
                $accountValue.Text = '未检测到登录账号'
                Set-PortalStats $null
            }
        } catch {
            if ($null -ne $script:accountProbeProcess) { $script:accountProbeProcess.Dispose(); $script:accountProbeProcess = $null }
            $accountValue.Text = '暂时无法查询'
            Set-PortalStats $null
        }
        $script:accountProbeActive = $false
        return
    }
    if ($script:accountProbeActive -or ((Get-Date) - $script:lastAccountProbe).TotalSeconds -lt 30) { return }
    $script:accountProbeActive = $true
    $script:lastAccountProbe = Get-Date
    $accountValue.Text = '正在查询门户…'
    try {
        $node = (Get-Command node.exe -ErrorAction Stop).Source
        $helper = Join-Path $dataDirectory 'portal-login.js'
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $node
        $startInfo.Arguments = '"' + $helper + '" --probe'
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $script:accountProbeProcess = New-Object System.Diagnostics.Process
        $script:accountProbeProcess.StartInfo = $startInfo
        [void]$script:accountProbeProcess.Start()
    } catch {
        if ($null -ne $script:accountProbeProcess) { $script:accountProbeProcess.Dispose(); $script:accountProbeProcess = $null }
        $script:accountProbeActive = $false
        $accountValue.Text = '暂时无法查询'
    }
}

function Refresh-AccountManagerList {
    $script:accountManagerList.Items.Clear()
    for ($i = 0; $i -lt $script:accountManagerCredentials.Count; $i++) {
        $script:accountManagerList.Items.Add(('{0}.  {1}' -f ($i + 1), $script:accountManagerCredentials[$i].UserName)) | Out-Null
    }
    if ($script:accountManagerList.Items.Count -gt 0) {
        $script:accountManagerList.SelectedIndex = 0
    }
    $script:accountManagerRemoveButton.Enabled = $script:accountManagerList.Items.Count -gt 0
    $script:accountManagerEditButton.Enabled = $script:accountManagerList.Items.Count -gt 0
    $script:accountManagerUpButton.Enabled = $script:accountManagerList.Items.Count -gt 1
    $script:accountManagerDownButton.Enabled = $script:accountManagerList.Items.Count -gt 1
    if ($null -ne $script:accountManagerSwitchButton) { $script:accountManagerSwitchButton.Enabled = $script:accountManagerList.Items.Count -gt 0 }
}

function Show-CredentialEntryDialog {
    param($Owner, [string]$InitialUsername = '')
    $script:credentialEntryResult = $null
    $entry = New-Object System.Windows.Forms.Form
    $entry.Text = '添加校园网账号'
    $entry.ClientSize = New-Object System.Drawing.Size(380, 220)
    $entry.StartPosition = 'CenterParent'
    $entry.FormBorderStyle = 'FixedDialog'
    $entry.MaximizeBox = $false
    $entry.MinimizeBox = $false
    $entry.Font = $form.Font
    $null = Add-Label $entry '账号' 22 20 330 22
    $username = New-Object System.Windows.Forms.TextBox
    $username.Location = New-Object System.Drawing.Point(22, 45)
    $username.Size = New-Object System.Drawing.Size(336, 26)
    $username.Text = $InitialUsername
    $entry.Controls.Add($username)
    $null = Add-Label $entry '密码（保存时由当前 Windows 用户加密）' 22 84 336 22
    $password = New-Object System.Windows.Forms.TextBox
    $password.Location = New-Object System.Drawing.Point(22, 109)
    $password.Size = New-Object System.Drawing.Size(336, 26)
    $password.UseSystemPasswordChar = $true
    $entry.Controls.Add($password)
    $save = New-Object System.Windows.Forms.Button
    $save.Text = '确定'
    $save.Location = New-Object System.Drawing.Point(196, 165)
    $save.Size = New-Object System.Drawing.Size(76, 32)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = '取消'
    $cancel.Location = New-Object System.Drawing.Point(282, 165)
    $cancel.Size = New-Object System.Drawing.Size(76, 32)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $entry.Controls.AddRange(@($save, $cancel))
    $entry.AcceptButton = $save
    $entry.CancelButton = $cancel
    $save.Add_Click({
        if ([string]::IsNullOrWhiteSpace($username.Text) -or [string]::IsNullOrEmpty($password.Text)) {
            [System.Windows.Forms.MessageBox]::Show($entry, '账号和密码都需要填写。', '无法保存') | Out-Null
            return
        }
        $securePassword = ConvertTo-SecureString -String $password.Text -AsPlainText -Force
        $script:credentialEntryResult = New-Object System.Management.Automation.PSCredential($username.Text.Trim(), $securePassword)
        $password.Clear()
        $entry.DialogResult = [System.Windows.Forms.DialogResult]::OK
        $entry.Close()
    })
    try { [void]$entry.ShowDialog($Owner) } finally { $password.Clear(); $entry.Dispose() }
    return $script:credentialEntryResult
}

function Show-AccountManagerDialog {
    param($Owner = $form)
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = '账号与认证优先级'
    $dialog.ClientSize = New-Object System.Drawing.Size(540, 390)
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.Font = $form.Font
    $dialog.BackColor = [System.Drawing.Color]::FromArgb(246, 248, 252)
    $null = Add-Label $dialog '从上到下依次尝试认证。密码仅保存在本机当前 Windows 用户的加密凭据中。' 20 16 500 38 9 $false

    $script:accountManagerCredentials = @(Get-SavedCredentials)
    $script:accountManagerList = New-Object System.Windows.Forms.ListBox
    $script:accountManagerList.Location = New-Object System.Drawing.Point(22, 60)
    $script:accountManagerList.Size = New-Object System.Drawing.Size(350, 256)
    $script:accountManagerList.IntegralHeight = $false
    $dialog.Controls.Add($script:accountManagerList)

    $script:accountManagerAddButton = New-Object System.Windows.Forms.Button
    $script:accountManagerAddButton.Text = '添加账号'
    $script:accountManagerAddButton.Location = New-Object System.Drawing.Point(388, 64)
    $script:accountManagerAddButton.Size = New-Object System.Drawing.Size(128, 34)
    $dialog.Controls.Add($script:accountManagerAddButton)
    $script:accountManagerEditButton = New-Object System.Windows.Forms.Button
    $script:accountManagerEditButton.Text = '更新密码'
    $script:accountManagerEditButton.Location = New-Object System.Drawing.Point(388, 107)
    $script:accountManagerEditButton.Size = New-Object System.Drawing.Size(128, 34)
    $dialog.Controls.Add($script:accountManagerEditButton)
    $script:accountManagerRemoveButton = New-Object System.Windows.Forms.Button
    $script:accountManagerRemoveButton.Text = '删除账号'
    $script:accountManagerRemoveButton.Location = New-Object System.Drawing.Point(388, 150)
    $script:accountManagerRemoveButton.Size = New-Object System.Drawing.Size(128, 34)
    $dialog.Controls.Add($script:accountManagerRemoveButton)
    $script:accountManagerUpButton = New-Object System.Windows.Forms.Button
    $script:accountManagerUpButton.Text = '上移优先级'
    $script:accountManagerUpButton.Location = New-Object System.Drawing.Point(388, 210)
    $script:accountManagerUpButton.Size = New-Object System.Drawing.Size(128, 34)
    $dialog.Controls.Add($script:accountManagerUpButton)
    $script:accountManagerDownButton = New-Object System.Windows.Forms.Button
    $script:accountManagerDownButton.Text = '下移优先级'
    $script:accountManagerDownButton.Location = New-Object System.Drawing.Point(388, 253)
    $script:accountManagerDownButton.Size = New-Object System.Drawing.Size(128, 34)
    $dialog.Controls.Add($script:accountManagerDownButton)
    $script:accountManagerSwitchButton = New-Object System.Windows.Forms.Button
    $script:accountManagerSwitchButton.Text = '切换到所选账号'
    $script:accountManagerSwitchButton.Location = New-Object System.Drawing.Point(388, 296)
    $script:accountManagerSwitchButton.Size = New-Object System.Drawing.Size(128, 34)
    $script:accountManagerSwitchButton.BackColor = [System.Drawing.Color]::FromArgb(44, 104, 214)
    $script:accountManagerSwitchButton.ForeColor = [System.Drawing.Color]::White
    $dialog.Controls.Add($script:accountManagerSwitchButton)

    $save = New-Object System.Windows.Forms.Button
    $save.Text = '保存顺序'
    $save.Location = New-Object System.Drawing.Point(354, 336)
    $save.Size = New-Object System.Drawing.Size(78, 32)
    $save.FlatStyle = 'Flat'
    $save.BackColor = [System.Drawing.Color]::FromArgb(44, 104, 214)
    $save.ForeColor = [System.Drawing.Color]::White
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = '取消'
    $cancel.Location = New-Object System.Drawing.Point(440, 336)
    $cancel.Size = New-Object System.Drawing.Size(76, 32)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dialog.Controls.AddRange(@($save, $cancel))
    $dialog.AcceptButton = $save
    $dialog.CancelButton = $cancel

    $script:accountManagerAddButton.Add_Click({
        $newCredential = Show-CredentialEntryDialog $dialog
        if ($null -eq $newCredential) { return }
        $existingIndex = -1
        for ($i = 0; $i -lt $script:accountManagerCredentials.Count; $i++) {
            if ($script:accountManagerCredentials[$i].UserName -ieq $newCredential.UserName) { $existingIndex = $i; break }
        }
        if ($existingIndex -ge 0) {
            $replace = [System.Windows.Forms.MessageBox]::Show($dialog, '该账号已存在，是否更新它的密码？', '账号已存在', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
            if ($replace -ne [System.Windows.Forms.DialogResult]::Yes) { return }
            $script:accountManagerCredentials[$existingIndex] = $newCredential
        } else {
            $script:accountManagerCredentials = @($script:accountManagerCredentials) + @($newCredential)
        }
        Refresh-AccountManagerList
    })
    $script:accountManagerEditButton.Add_Click({
        $index = $script:accountManagerList.SelectedIndex
        if ($index -lt 0) { return }
        $newCredential = Show-CredentialEntryDialog $dialog $script:accountManagerCredentials[$index].UserName
        if ($null -ne $newCredential) {
            $script:accountManagerCredentials[$index] = $newCredential
            Refresh-AccountManagerList
            $script:accountManagerList.SelectedIndex = $index
        }
    })
    $script:accountManagerRemoveButton.Add_Click({
        $index = $script:accountManagerList.SelectedIndex
        if ($index -lt 0) { return }
        $remaining = @()
        for ($i = 0; $i -lt $script:accountManagerCredentials.Count; $i++) {
            if ($i -ne $index) { $remaining += $script:accountManagerCredentials[$i] }
        }
        $script:accountManagerCredentials = @($remaining)
        Refresh-AccountManagerList
    })
    $script:accountManagerUpButton.Add_Click({
        $index = $script:accountManagerList.SelectedIndex
        if ($index -le 0) { return }
        $items = @($script:accountManagerCredentials)
        $swap = $items[$index - 1]; $items[$index - 1] = $items[$index]; $items[$index] = $swap
        $script:accountManagerCredentials = $items
        Refresh-AccountManagerList
        $script:accountManagerList.SelectedIndex = $index - 1
    })
    $script:accountManagerDownButton.Add_Click({
        $index = $script:accountManagerList.SelectedIndex
        if ($index -lt 0 -or $index -ge $script:accountManagerCredentials.Count - 1) { return }
        $items = @($script:accountManagerCredentials)
        $swap = $items[$index + 1]; $items[$index + 1] = $items[$index]; $items[$index] = $swap
        $script:accountManagerCredentials = $items
        Refresh-AccountManagerList
        $script:accountManagerList.SelectedIndex = $index + 1
    })
    $script:accountManagerSwitchButton.Add_Click({
        $index = $script:accountManagerList.SelectedIndex
        if ($index -lt 0) { return }
        $selectedCredential = $script:accountManagerCredentials[$index]
        $orderedCredentials = @($selectedCredential) + @(
            for ($i = 0; $i -lt $script:accountManagerCredentials.Count; $i++) {
                if ($i -ne $index) { $script:accountManagerCredentials[$i] }
            }
        )
        try {
            Save-SavedCredentials -Credentials $orderedCredentials
            $script:accountManagerCredentials = @($orderedCredentials)
            Refresh-AccountManagerList
            $script:accountManagerList.SelectedIndex = 0

            $node = (Get-Command node.exe -ErrorAction Stop).Source
            $helper = Join-Path $dataDirectory 'portal-login.js'
            $startInfo = New-Object System.Diagnostics.ProcessStartInfo
            $startInfo.FileName = $node
            $startInfo.Arguments = '"' + $helper + '" --switch'
            $startInfo.UseShellExecute = $false
            $startInfo.CreateNoWindow = $true
            $startInfo.RedirectStandardInput = $true
            $startInfo.RedirectStandardOutput = $true
            $process = New-Object System.Diagnostics.Process
            $process.StartInfo = $startInfo
            [void]$process.Start()
            $payload = @{
                username = $selectedCredential.UserName
                password = $selectedCredential.GetNetworkCredential().Password
            } | ConvertTo-Json -Compress
            $process.StandardInput.WriteLine($payload)
            $process.StandardInput.Close()
            if (-not $process.WaitForExit(30000)) {
                $process.Kill()
                throw '门户切换请求超时。'
            }
            $result = $process.StandardOutput.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop
            $process.Dispose()
            if ($result.status -in @('authenticated', 'already_online')) {
                $accountValue.Text = $selectedCredential.UserName
                [System.Windows.Forms.MessageBox]::Show($dialog, "已切换到账号 $($selectedCredential.UserName)。", '账号切换', 'OK', 'Information') | Out-Null
            } elseif ($result.status -eq 'logout_failed' -or $result.status -eq 'logout_unconfirmed') {
                [System.Windows.Forms.MessageBox]::Show($dialog, '门户未能退出当前账号，切换没有完成。该账号已设为优先认证账号。', '账号切换失败', 'OK', 'Warning') | Out-Null
            } else {
                [System.Windows.Forms.MessageBox]::Show($dialog, "门户认证没有完成（$($result.status)）。该账号已设为优先认证账号。", '账号切换失败', 'OK', 'Warning') | Out-Null
            }
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dialog, "账号切换失败：$($_.Exception.Message)。所选账号已设为优先认证账号。", '账号切换失败', 'OK', 'Error') | Out-Null
        }
    })
    $save.Add_Click({
        try {
            Save-SavedCredentials -Credentials $script:accountManagerCredentials
            $dialog.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $dialog.Close()
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dialog, "保存账号失败：$($_.Exception.Message)", '错误') | Out-Null
        }
    })

    Refresh-AccountManagerList
    [void]$dialog.ShowDialog($Owner)
    $dialog.Dispose()
    Update-LocalState
}

function Test-RunAtWindowsStartup {
    try {
        $runValue = (Get-ItemProperty -LiteralPath $startupRunPath -Name $startupValueName -ErrorAction Stop).$startupValueName
        $exePath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        return $runValue -match [regex]::Escape($exePath)
    } catch { return $false }
}

function Set-RunAtWindowsStartup {
    param([bool]$Enabled)
    if ($Enabled) {
        if (-not (Test-Path -LiteralPath $startupRunPath)) { New-Item -Path $startupRunPath -Force | Out-Null }
        $exePath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        Set-ItemProperty -LiteralPath $startupRunPath -Name $startupValueName -Value ('"' + $exePath + '"') -Type String -ErrorAction Stop
    } else {
        Remove-ItemProperty -LiteralPath $startupRunPath -Name $startupValueName -ErrorAction SilentlyContinue
    }
}

function Stop-MonitorBeforeExit {
    Stop-EmbeddedMonitoring
    return $true
}

function Show-SettingsDialog {
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = '设置'
    $dialog.ClientSize = New-Object System.Drawing.Size(430, 300)
    $dialog.StartPosition = 'CenterParent'
    $dialog.FormBorderStyle = 'FixedDialog'
    $dialog.MaximizeBox = $false
    $dialog.MinimizeBox = $false
    $dialog.Font = $form.Font
    $dialog.BackColor = [System.Drawing.Color]::FromArgb(246, 248, 252)

    $null = Add-Label $dialog '关闭窗口时' 22 18 360 25 11 $true
    $exitRadio = New-Object System.Windows.Forms.RadioButton
    $exitRadio.Text = '直接退出程序'
    $exitRadio.Location = New-Object System.Drawing.Point(26, 53)
    $exitRadio.Size = New-Object System.Drawing.Size(360, 26)
    $exitRadio.Checked = $script:appSettings.CloseAction -eq 'Exit'
    $dialog.Controls.Add($exitRadio)
    $trayRadio = New-Object System.Windows.Forms.RadioButton
    $trayRadio.Text = '最小化到系统托盘，继续后台运行'
    $trayRadio.Location = New-Object System.Drawing.Point(26, 84)
    $trayRadio.Size = New-Object System.Drawing.Size(380, 26)
    $trayRadio.Checked = $script:appSettings.CloseAction -eq 'Tray'
    $dialog.Controls.Add($trayRadio)

    $null = Add-Label $dialog '启动选项' 22 126 360 25 11 $true
    $startupCheck = New-Object System.Windows.Forms.CheckBox
    $startupCheck.Text = 'Windows 登录时自动启动校园网连接助手'
    $startupCheck.Location = New-Object System.Drawing.Point(26, 154)
    $startupCheck.Size = New-Object System.Drawing.Size(380, 26)
    $startupCheck.Checked = Test-RunAtWindowsStartup
    $dialog.Controls.Add($startupCheck)

    $autoMonitorCheck = New-Object System.Windows.Forms.CheckBox
    $autoMonitorCheck.Text = '打开校园网连接助手时自动启动检测'
    $autoMonitorCheck.Location = New-Object System.Drawing.Point(26, 183)
    $autoMonitorCheck.Size = New-Object System.Drawing.Size(380, 26)
    $autoMonitorCheck.Checked = $script:appSettings.AutoStartMonitor
    $dialog.Controls.Add($autoMonitorCheck)

    $accountsButton = New-Object System.Windows.Forms.Button
    $accountsButton.Text = '账号与优先级…'
    $accountsButton.Location = New-Object System.Drawing.Point(22, 245)
    $accountsButton.Size = New-Object System.Drawing.Size(180, 32)
    $dialog.Controls.Add($accountsButton)
    $accountsButton.Add_Click({ Show-AccountManagerDialog $dialog })

    $save = New-Object System.Windows.Forms.Button
    $save.Text = '保存'
    $save.Location = New-Object System.Drawing.Point(246, 245)
    $save.Size = New-Object System.Drawing.Size(76, 32)
    $cancel = New-Object System.Windows.Forms.Button
    $cancel.Text = '取消'
    $cancel.Location = New-Object System.Drawing.Point(330, 245)
    $cancel.Size = New-Object System.Drawing.Size(76, 32)
    $cancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dialog.Controls.AddRange(@($save, $cancel))
    $dialog.AcceptButton = $save
    $dialog.CancelButton = $cancel
    $save.Add_Click({
        try {
            $script:appSettings.CloseAction = if ($exitRadio.Checked) { 'Exit' } else { 'Tray' }
            $script:appSettings.AutoStartMonitor = $autoMonitorCheck.Checked
            New-Item -ItemType Directory -Path $dataDirectory -Force | Out-Null
            $json = $script:appSettings | ConvertTo-Json
            [System.IO.File]::WriteAllText($settingsPath, $json, (New-Object System.Text.UTF8Encoding($false)))

            Set-RunAtWindowsStartup $startupCheck.Checked
            $script:startupTrayItem.Checked = $startupCheck.Checked
            $dialog.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $dialog.Close()
        } catch {
            [System.Windows.Forms.MessageBox]::Show($dialog, "设置保存失败：$($_.Exception.Message)", '错误', 'OK', 'Error') | Out-Null
        }
    })
    [void]$dialog.ShowDialog($form)
    $dialog.Dispose()
}

$checkButton.Add_Click({ Start-NetworkProbe; Update-LocalState })
$settingsButton.Add_Click({ Show-SettingsDialog })
$script:startupTrayItem.Checked = Test-RunAtWindowsStartup
$script:openSettingsTrayItem.Add_Click({ Show-MainWindow; Show-SettingsDialog })
$script:startupTrayItem.Add_Click({
    try {
        Set-RunAtWindowsStartup $script:startupTrayItem.Checked
    } catch {
        $script:startupTrayItem.Checked = Test-RunAtWindowsStartup
        [System.Windows.Forms.MessageBox]::Show($form, "开机自启动设置失败：$($_.Exception.Message)", '错误', 'OK', 'Error') | Out-Null
    }
})
$accountButton.Add_Click({ Show-AccountManagerDialog $form })
$switchAccountButton.Add_Click({ Show-AccountManagerDialog $form })
function Start-Monitoring {
    return Start-EmbeddedMonitoring
}
$startButton.Add_Click({
    if (-not (Start-Monitoring)) {
        [System.Windows.Forms.MessageBox]::Show($form, $hint.Text, '错误') | Out-Null
    }
})
$stopButton.Add_Click({
    Stop-EmbeddedMonitoring
    Update-LocalState
})
$openTrayItem.Add_Click({ Show-MainWindow })
$exitTrayItem.Add_Click({
    $script:allowExit = $true
    $form.Close()
})
$script:notifyIcon.Add_DoubleClick({ Show-MainWindow })
$form.Add_Resize({
    if ($form.WindowState -eq [System.Windows.Forms.FormWindowState]::Minimized) {
        $script:notifyIcon.Visible = $true
        $form.Hide()
    }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    if ($null -ne $script:exitEvent -and $script:exitEvent.WaitOne(0)) {
        $script:allowExit = $true
        $form.Close()
        return
    }
    if ($null -ne $script:activateEvent -and $script:activateEvent.WaitOne(0)) {
        Show-MainWindow
    }
    if (-not $script:probeActive -and ((Get-Date) - $script:lastProbe).TotalSeconds -ge 30) {
        Start-NetworkProbe
        Update-LocalState
    }
    Start-AccountProbe
})
$form.Add_FormClosing({
    param($sender, $e)
    if ($script:allowExit) {
        if (-not (Stop-MonitorBeforeExit)) {
            $script:allowExit = $false
            $e.Cancel = $true
        }
        return
    }
    if ($script:appSettings.CloseAction -eq 'Exit') {
        if (Stop-MonitorBeforeExit) {
            $script:allowExit = $true
        } else {
            $e.Cancel = $true
        }
    } else {
        $e.Cancel = $true
        $script:notifyIcon.Visible = $true
        $form.Hide()
    }
})
$form.Add_FormClosed({
    $timer.Stop()
    if ($null -ne $script:activateEvent) { $script:activateEvent.Dispose() }
    if ($null -ne $script:exitEvent) { $script:exitEvent.Dispose() }
    $script:notifyIcon.Visible = $false
    $script:notifyIcon.Dispose()
    $trayMenu.Dispose()
    if ($null -ne $script:probeClient) {
        try { $script:probeClient.CancelAsync() } catch { }
        $script:probeClient.Dispose()
    }
    if ($null -ne $script:accountProbeProcess) {
        if (-not $script:accountProbeProcess.HasExited) { try { $script:accountProbeProcess.Kill() } catch { } }
        $script:accountProbeProcess.Dispose()
    }
})

try { Remove-LegacyMonitorTask } catch {
    [System.Windows.Forms.MessageBox]::Show($form, "无法移除旧版后台监测任务：$($_.Exception.Message)", '后台监测启动失败', 'OK', 'Error') | Out-Null
}
Update-LocalState
$form.Add_Shown({
    Start-NetworkProbe
    Start-AccountProbe
    if ($script:appSettings.AutoStartMonitor) { [void](Start-Monitoring) }
    $timer.Start()
})
[System.Windows.Forms.Application]::Run($form)
