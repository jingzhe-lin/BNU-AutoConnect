$ErrorActionPreference = 'Stop'
$taskName = 'Campus Network Check and Portal'
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$runValueName = 'CampusNetworkAssistant'
$appDataDirectory = Join-Path $env:LOCALAPPDATA 'CampusNetworkCheck'
$appDirectory = [System.IO.Path]::GetDirectoryName([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
$appExecutable = Join-Path $appDirectory '校园网连接助手.exe'
$appIcon = Join-Path $appDirectory '校园网连接助手.ico'
$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\CampusNetworkAssistant'
$startMenuDirectory = Join-Path ([Environment]::GetFolderPath('Programs')) '校园网连接助手'
$desktopShortcut = Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) '校园网连接助手.lnk'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$form = New-Object System.Windows.Forms.Form
$form.Text = '卸载校园网连接助手'
$form.ClientSize = New-Object System.Drawing.Size(470, 300)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false
$form.BackColor = [System.Drawing.Color]::FromArgb(246, 248, 252)
$form.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 9)

$title = New-Object System.Windows.Forms.Label
$title.Text = '卸载校园网连接助手'
$title.Location = New-Object System.Drawing.Point(24, 20)
$title.Size = New-Object System.Drawing.Size(420, 34)
$title.Font = New-Object System.Drawing.Font('Microsoft YaHei UI', 16, [System.Drawing.FontStyle]::Bold)
$title.ForeColor = [System.Drawing.Color]::FromArgb(39, 49, 66)
$form.Controls.Add($title)

$description = New-Object System.Windows.Forms.Label
$description.Text = '卸载将停止后台监测、移除开机启动项和计划任务，并删除校园网连接助手程序文件。'
$description.Location = New-Object System.Drawing.Point(25, 66)
$description.Size = New-Object System.Drawing.Size(418, 48)
$description.ForeColor = [System.Drawing.Color]::FromArgb(75, 85, 100)
$form.Controls.Add($description)

$keepData = New-Object System.Windows.Forms.CheckBox
$keepData.Text = '同时删除本机保存的账号、设置和日志'
$keepData.Location = New-Object System.Drawing.Point(26, 129)
$keepData.Size = New-Object System.Drawing.Size(410, 28)
$keepData.Checked = $false
$form.Controls.Add($keepData)

$dataHint = New-Object System.Windows.Forms.Label
$dataHint.Text = '不勾选时会保留本机数据，之后重新安装仍可使用。'
$dataHint.Location = New-Object System.Drawing.Point(47, 157)
$dataHint.Size = New-Object System.Drawing.Size(390, 24)
$dataHint.ForeColor = [System.Drawing.Color]::FromArgb(105, 115, 130)
$form.Controls.Add($dataHint)

$status = New-Object System.Windows.Forms.Label
$status.Text = ''
$status.Location = New-Object System.Drawing.Point(26, 190)
$status.Size = New-Object System.Drawing.Size(414, 24)
$status.ForeColor = [System.Drawing.Color]::FromArgb(183, 57, 45)
$form.Controls.Add($status)

$uninstallButton = New-Object System.Windows.Forms.Button
$uninstallButton.Text = '开始卸载'
$uninstallButton.Location = New-Object System.Drawing.Point(257, 238)
$uninstallButton.Size = New-Object System.Drawing.Size(88, 36)
$uninstallButton.FlatStyle = 'Flat'
$uninstallButton.BackColor = [System.Drawing.Color]::FromArgb(44, 104, 214)
$uninstallButton.ForeColor = [System.Drawing.Color]::White
$uninstallButton.FlatAppearance.BorderSize = 0
$form.Controls.Add($uninstallButton)

$cancelButton = New-Object System.Windows.Forms.Button
$cancelButton.Text = '取消'
$cancelButton.Location = New-Object System.Drawing.Point(354, 238)
$cancelButton.Size = New-Object System.Drawing.Size(88, 36)
$cancelButton.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
$form.Controls.Add($cancelButton)
$form.CancelButton = $cancelButton

function Get-ApplicationProcesses {
    @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
        $_.ExecutablePath -ieq $appExecutable
    })
}

function Wait-ForApplicationExit {
    param([int]$TimeoutSeconds = 12)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        $processes = @(Get-ApplicationProcesses)
        if ($processes.Count -eq 0) { return $true }
        Start-Sleep -Milliseconds 250
    } while ((Get-Date) -lt $deadline)
    return (@(Get-ApplicationProcesses).Count -eq 0)
}

function Remove-Installation {
    $status.Text = '正在关闭校园网连接助手…'
    $form.Refresh()

    try {
        try {
            $exitEvent = [System.Threading.EventWaitHandle]::OpenExisting('Local\CampusNetworkApp.Gui.Exit')
            try { $exitEvent.Set() } finally { $exitEvent.Dispose() }
        } catch [System.Threading.WaitHandleCannotBeOpenedException] { }

        if (-not (Wait-ForApplicationExit)) {
            throw '主程序仍在运行。请先正常关闭校园网连接助手，再重新运行卸载程序。'
        }

        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if ($null -ne $task -and $task.State -in @('Running', 'Stopping')) {
            if ($task.State -eq 'Running') { Stop-ScheduledTask -TaskName $taskName -ErrorAction Stop }
            $deadline = (Get-Date).AddSeconds(12)
            do {
                Start-Sleep -Milliseconds 250
                $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
                $monitorProcesses = @(Get-ApplicationProcesses | Where-Object { $_.CommandLine -match '--monitor' })
            } while ((($null -ne $task -and $task.State -in @('Running', 'Stopping')) -or $monitorProcesses.Count -gt 0) -and (Get-Date) -lt $deadline)
            if (($null -ne $task -and $task.State -in @('Running', 'Stopping')) -or $monitorProcesses.Count -gt 0) {
                throw '后台监测进程没有正常停止，未删除程序文件。'
            }
        }

        if ($null -ne $task) {
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
        }
        Remove-ItemProperty -LiteralPath $runKey -Name $runValueName -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $uninstallKey -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $startMenuDirectory -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $desktopShortcut -Force -ErrorAction SilentlyContinue

        if ($keepData.Checked) {
            Remove-Item -LiteralPath $appDataDirectory -Recurse -Force -ErrorAction SilentlyContinue
        }

        foreach ($path in @($appExecutable, $appIcon)) {
            if (Test-Path -LiteralPath $path) {
                Remove-Item -LiteralPath $path -Force -ErrorAction Stop
            }
        }

        $status.Text = '卸载完成。'
        $form.Refresh()
        [System.Windows.Forms.MessageBox]::Show($form, '校园网连接助手已卸载。', '完成', 'OK', 'Information') | Out-Null

        $selfPath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        $quotedSelfPath = $selfPath.Replace("'", "''")
        $cleanupScript = "Start-Sleep -Seconds 2; Remove-Item -LiteralPath '$quotedSelfPath' -Force -ErrorAction SilentlyContinue"
        $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cleanupScript))
        $powerShellPath = Join-Path $PSHOME 'powershell.exe'
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $powerShellPath
        $startInfo.Arguments = "-NoLogo -NoProfile -NonInteractive -WindowStyle Hidden -EncodedCommand $encodedCommand"
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        [System.Diagnostics.Process]::Start($startInfo) | Out-Null
        $form.Close()
    } catch {
        $status.Text = '卸载未完成'
        [System.Windows.Forms.MessageBox]::Show($form, "卸载失败：$($_.Exception.Message)", '卸载失败', 'OK', 'Error') | Out-Null
    }
}

$uninstallButton.Add_Click({
    $message = if ($keepData.Checked) {
        '这会删除程序、后台监测任务、开机启动项，以及本机保存的账号、设置和日志。是否继续？'
    } else {
        '这会删除程序、后台监测任务和开机启动项；本机保存的账号、设置和日志会保留。是否继续？'
    }
    $choice = [System.Windows.Forms.MessageBox]::Show($form, $message, '确认卸载', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($choice -eq [System.Windows.Forms.DialogResult]::Yes) { Remove-Installation }
})

[System.Windows.Forms.Application]::Run($form)
