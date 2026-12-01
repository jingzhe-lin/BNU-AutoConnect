[CmdletBinding()]
param(
    [switch]$Install,
    [switch]$Uninstall,
    [switch]$SetCredential,
    [switch]$TestCredential,
    [switch]$Monitor
)

$ErrorActionPreference = 'Stop'
$TaskName = 'Campus Network Check and Portal'
$PortalUrl = 'http://172.16.202.202/'
$WifiInterface = 'WLAN'
$WifiProfile = 'BNU'
$LogDirectory = Join-Path $env:LOCALAPPDATA 'CampusNetworkCheck'
$LogPath = Join-Path $LogDirectory 'startup.log'
$CredentialPath = Join-Path $LogDirectory 'credential.xml'
$AuthRejectedPath = Join-Path $LogDirectory 'auth-rejected.flag'
$LegacyAuthBlockedPath = Join-Path $LogDirectory 'auth-blocked.flag'
$LoginHelperPath = Join-Path $LogDirectory 'portal-login.js'
$CheckIntervalSeconds = 30
$WifiRetryInterval = [TimeSpan]::FromMinutes(5)
$AuthRetryIntervalInitial = [TimeSpan]::FromMinutes(15)
$AuthRetryIntervalAfterTwoHours = [TimeSpan]::FromMinutes(30)
$AuthRetryIntervalAfterTwelveHours = [TimeSpan]::FromHours(1)

function Write-Log {
    param([string]$Message)
    try {
        New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null
        Add-Content -LiteralPath $LogPath -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $Message" -Encoding UTF8
    } catch { }
}

if ($Uninstall) {
    $task = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($task) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Output "已移除网络监测任务：$TaskName"
    } else {
        Write-Output '未找到已安装的网络监测任务。'
    }
    exit 0
}

if ($SetCredential) {
    Write-Output '请输入北京师范大学校园网认证账号和密码；密码输入时不会显示。'
    $userName = Read-Host '校园网账号'
    $securePassword = Read-Host '校园网密码' -AsSecureString
    $credential = New-Object System.Management.Automation.PSCredential($userName, $securePassword)
    if ($null -eq $credential -or [string]::IsNullOrWhiteSpace($credential.UserName) -or [string]::IsNullOrEmpty($credential.GetNetworkCredential().Password)) {
        throw '未保存凭据：账号或密码为空。'
    }
    New-Item -ItemType Directory -Path $LogDirectory -Force | Out-Null
    $credential | Export-Clixml -LiteralPath $CredentialPath
    Remove-Item -LiteralPath $AuthRejectedPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $LegacyAuthBlockedPath -Force -ErrorAction SilentlyContinue
    Write-Output '校园网凭据已使用当前 Windows 用户的 DPAPI 加密保存；内置监测器会在下次需要认证时读取。'
    exit 0
}

if ($Install) {
    Write-Output '当前版本由校园网连接助手在单一进程内运行监测器；请在助手设置中启用 Windows 登录自启动和自动监测。'
    exit 0
}

function Test-Internet {
    $tests = @(
        @{ Uri = 'https://www.msftconnecttest.com/connecttest.txt'; ExpectedStatus = 200; ExpectedBody = 'Microsoft Connect Test' },
        @{ Uri = 'https://connectivitycheck.gstatic.com/generate_204'; ExpectedStatus = 204; ExpectedBody = $null }
    )

    foreach ($test in $tests) {
        try {
            $response = Invoke-WebRequest -Uri $test.Uri -Method Get -TimeoutSec 5 -MaximumRedirection 3 -UseBasicParsing
            if ([int]$response.StatusCode -ne $test.ExpectedStatus) { continue }
            if ($null -ne $test.ExpectedBody -and $response.Content.Trim() -ne $test.ExpectedBody) { continue }
            return $true
        } catch { }
    }
    return $false
}

function Test-PortalAvailable {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $connect = $client.BeginConnect('172.16.202.202', 80, $null, $null)
        if (-not $connect.AsyncWaitHandle.WaitOne(3000)) { return $false }
        $client.EndConnect($connect)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

$lastWifiAttempt = [DateTime]::MinValue
$lastAuthAttempt = [DateTime]::MinValue
$portalOpenedDuringOutage = $false
$offlineSince = [DateTime]::MinValue

function Get-AuthRetryInterval {
    if ($script:offlineSince -eq [DateTime]::MinValue) { return $AuthRetryIntervalInitial }
    $offlineDuration = (Get-Date) - $script:offlineSince
    if ($offlineDuration -ge [TimeSpan]::FromHours(12)) { return $AuthRetryIntervalAfterTwelveHours }
    if ($offlineDuration -ge [TimeSpan]::FromHours(2)) { return $AuthRetryIntervalAfterTwoHours }
    return $AuthRetryIntervalInitial
}

function Invoke-PortalLogin {
    if (-not (Test-Path -LiteralPath $CredentialPath) -or -not (Test-Path -LiteralPath $LoginHelperPath)) {
        return $null
    }
    try {
        $credentials = @(Import-Clixml -LiteralPath $CredentialPath | Where-Object { $_ -is [System.Management.Automation.PSCredential] })
        if ($credentials.Count -eq 0) { throw 'invalid_credential' }
        $node = (Get-Command node.exe -ErrorAction Stop).Source
        $lastResult = $null
        for ($credentialIndex = 0; $credentialIndex -lt $credentials.Count; $credentialIndex++) {
            $credential = $credentials[$credentialIndex]
            $payload = @{ username = $credential.UserName; password = $credential.GetNetworkCredential().Password } | ConvertTo-Json -Compress
            $process = $null
            try {
                $process = New-Object System.Diagnostics.Process
                $process.StartInfo.FileName = $node
                $process.StartInfo.Arguments = ('"{0}"' -f $LoginHelperPath)
                $process.StartInfo.UseShellExecute = $false
                $process.StartInfo.CreateNoWindow = $true
                $process.StartInfo.RedirectStandardInput = $true
                $process.StartInfo.RedirectStandardOutput = $true
                $process.StartInfo.RedirectStandardError = $true
                [void]$process.Start()
                $process.StandardInput.WriteLine($payload)
                $process.StandardInput.Close()
                if (-not $process.WaitForExit(60000)) {
                    $process.Kill()
                    throw 'login_helper_timeout'
                }
                $lastResult = $process.StandardOutput.ReadToEnd() | ConvertFrom-Json
            } catch {
                Write-Log "Automatic portal login attempt for account priority $($credentialIndex + 1) failed before a result; trying the next saved account."
                continue
            } finally {
                if ($null -ne $process) { $process.Dispose() }
            }
            if ($lastResult.status -in @('authenticated', 'already_online')) { return $lastResult }
            Write-Log "Automatic portal login attempt for account priority $($credentialIndex + 1) returned $($lastResult.status); trying the next saved account."
        }
        return $lastResult
    } catch {
        Write-Log 'Automatic portal login could not run; check helper and credential configuration.'
        return $null
    }
}

function Invoke-Recovery {
    $now = Get-Date
    try {
        $wifi = Get-NetAdapter -Name $WifiInterface -ErrorAction Stop
    } catch {
        $wifi = $null
    }

    if ($wifi -and $wifi.Status -eq 'Disconnected' -and ($now - $script:lastWifiAttempt) -ge $WifiRetryInterval) {
        $script:lastWifiAttempt = $now
        Write-Log "Internet unavailable; trying saved Wi-Fi profile $WifiProfile."
        $netsh = New-Object System.Diagnostics.Process
        $netsh.StartInfo.FileName = Join-Path $env:WINDIR 'System32\netsh.exe'
        $netsh.StartInfo.Arguments = "wlan connect `"name=$WifiProfile`" `"interface=$WifiInterface`""
        $netsh.StartInfo.UseShellExecute = $false
        $netsh.StartInfo.CreateNoWindow = $true
        $netsh.StartInfo.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        $netsh.StartInfo.RedirectStandardOutput = $true
        $netsh.StartInfo.RedirectStandardError = $true
        try {
            [void]$netsh.Start()
            $null = $netsh.StandardOutput.ReadToEnd()
            $null = $netsh.StandardError.ReadToEnd()
            $netsh.WaitForExit()
            $netshExitCode = $netsh.ExitCode
        } finally { $netsh.Dispose() }
        Write-Log "Wi-Fi reconnect command exited with code $netshExitCode."
        Start-Sleep -Seconds 8
        if (Test-Internet) {
            Write-Log 'Internet restored after Wi-Fi reconnect attempt.'
            return
        }
    }

    if (-not (Test-PortalAvailable)) { return }

    if (($now - $script:lastAuthAttempt) -ge (Get-AuthRetryInterval) -and (Test-Path -LiteralPath $CredentialPath)) {
        $script:lastAuthAttempt = Get-Date
        $result = Invoke-PortalLogin
        if ($result) {
            Write-Log "Automatic portal login result: $($result.status) ($($result.code))."
            if ($result.status -eq 'auth_failed') {
                Set-Content -LiteralPath $AuthRejectedPath -Value (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') -Encoding ASCII
                Write-Log 'Portal rejected authentication; automatic retry remains enabled with the configured retry interval.'
            }
            if ($result.status -in @('authenticated', 'already_online')) {
                Remove-Item -LiteralPath $AuthRejectedPath -Force -ErrorAction SilentlyContinue
                Start-Sleep -Seconds 3
                if (Test-Internet) {
                    Write-Log 'Internet available after portal authentication check.'
                }
                return
            }
        }
    }

    if (-not $script:portalOpenedDuringOutage) {
        $script:portalOpenedDuringOutage = $true
        Write-Log 'Internet unavailable; opening reachable campus authentication portal.'
        try { Start-Process $PortalUrl } catch { Write-Log "Could not open portal: $($_.Exception.Message)" }
    }
}

if ($TestCredential) {
    $result = Invoke-PortalLogin
    if ($null -eq $result) { throw '自动认证尚未就绪；请检查已保存凭据、认证程序或停用标记。' }
    Write-Output ("门户认证检查：{0}" -f $result.status)
    exit 0
}

if ($Monitor) {
    # Older versions permanently blocked authentication after one rejection.
    # Remove that legacy lock so existing installations resume automatic retries.
    Remove-Item -LiteralPath $LegacyAuthBlockedPath -Force -ErrorAction SilentlyContinue
    Write-Log 'Continuous network monitoring started.'
    $failures = 0
    $wasOffline = $false
    while ($true) {
        if (Test-Internet) {
            Remove-Item -LiteralPath $AuthRejectedPath -Force -ErrorAction SilentlyContinue
            $script:portalOpenedDuringOutage = $false
            $script:offlineSince = [DateTime]::MinValue
            $script:lastAuthAttempt = [DateTime]::MinValue
            if ($wasOffline) { Write-Log 'Internet connection restored.' }
            $failures = 0
            $wasOffline = $false
        } else {
            $failures++
            if (-not $wasOffline -and $failures -ge 2) {
                $wasOffline = $true
                $script:offlineSince = Get-Date
                Write-Log 'Internet failed two consecutive checks; starting recovery.'
            }
            if ($failures -ge 2) { Invoke-Recovery }
        }
        Start-Sleep -Seconds $CheckIntervalSeconds
    }
}

# Manual one-time check; allow Wi-Fi and DHCP to come up after sign-in.
for ($attempt = 1; $attempt -le 6; $attempt++) {
    if (Test-Internet) {
        Write-Log 'Internet check passed; no recovery needed.'
        exit 0
    }
    if ($attempt -lt 6) { Start-Sleep -Seconds 5 }
}

Write-Log 'Internet check failed; starting recovery.'
Invoke-Recovery
