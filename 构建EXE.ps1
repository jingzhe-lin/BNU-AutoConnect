$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$automation = [System.Management.Automation.PSObject].Assembly.Location
$source = Join-Path $PSScriptRoot 'CampusNetworkAppHost.cs'
$script = Join-Path $PSScriptRoot 'CampusNetworkApp.ps1'
$monitorScript = Join-Path $PSScriptRoot '开机网络检测.ps1'
$icon = Join-Path $PSScriptRoot '校园网连接助手.ico'
$portalHelper = Join-Path $PSScriptRoot 'portal-login.js'
$installedPortalHelper = Join-Path $env:LOCALAPPDATA 'CampusNetworkCheck\portal-login.js'
$output = Join-Path $PSScriptRoot '校园网连接助手.exe'
$taskName = 'Campus Network Check and Portal'
if (-not (Test-Path -LiteralPath $compiler)) { throw '未找到 .NET Framework C# 编译器。' }
if (-not (Test-Path -LiteralPath $automation)) { throw '未找到 Windows PowerShell 运行库。' }
if (-not (Test-Path -LiteralPath $icon)) { throw '未找到程序图标文件。' }
if (-not (Test-Path -LiteralPath $portalHelper)) { throw '未找到门户查询助手 portal-login.js。' }
$task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
$restartTask = $null -ne $task -and $task.State -eq 'Running'
if ($restartTask) {
    Stop-ScheduledTask -TaskName $taskName -ErrorAction Stop
    $deadline = (Get-Date).AddSeconds(15)
    $monitorProcesses = @()
    do {
        Start-Sleep -Milliseconds 250
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        $monitorProcesses = @(Get-CimInstance Win32_Process | Where-Object {
            $_.ExecutablePath -ieq $output -and $_.CommandLine -match '--monitor'
        })
    } while ((($task -and $task.State -eq 'Running') -or $monitorProcesses.Count -gt 0) -and (Get-Date) -lt $deadline)
    if (($task -and $task.State -eq 'Running') -or $monitorProcesses.Count -gt 0) {
        throw '无法停止正在运行的网络监测任务，EXE 未重建。'
    }
}
try {
    New-Item -ItemType Directory -Path (Split-Path -Parent $installedPortalHelper) -Force | Out-Null
    Copy-Item -LiteralPath $portalHelper -Destination $installedPortalHelper -Force
    & $compiler /nologo /target:winexe /platform:anycpu /optimize+ "/out:$output" "/win32icon:$icon" "/resource:$script,CampusNetworkApp.ps1" "/resource:$monitorScript,开机网络检测.ps1" "/reference:$automation" /reference:System.Windows.Forms.dll $source
    if ($LASTEXITCODE -ne 0) { throw "EXE 构建失败：$LASTEXITCODE" }

    if ($task) {
        $action = New-ScheduledTaskAction -Execute $output -Argument '--monitor'
        Set-ScheduledTask -TaskName $taskName -Action $action -ErrorAction Stop | Out-Null
    }
} finally {
    if ($restartTask) { Start-ScheduledTask -TaskName $taskName -ErrorAction Stop }
}
Write-Output $output
