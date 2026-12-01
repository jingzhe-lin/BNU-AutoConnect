$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$app = Join-Path $root '校园网连接助手.exe'
$uninstaller = Join-Path $root '卸载校园网连接助手.exe'
$installerSource = Join-Path $root 'CampusNetworkInstallerHost.cs'
$icon = Join-Path $root '校园网连接助手.ico'
$helper = Join-Path $root 'portal-login.js'
$output = Join-Path $root '安装校园网连接助手.exe'

if (-not (Test-Path -LiteralPath $compiler)) { throw '未找到 .NET Framework C# 编译器。' }
foreach ($path in @($app, $uninstaller, $installerSource, $icon, $helper)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "安装包所需文件不存在：$path" }
}

& $compiler /nologo /target:winexe /platform:anycpu /optimize+ "/out:$output" "/win32icon:$icon" "/resource:$app,CampusNetworkAssistant.exe" "/resource:$uninstaller,CampusNetworkAssistantUninstaller.exe" "/resource:$icon,CampusNetworkAssistant.ico" "/resource:$helper,portal-login.js" /reference:System.Windows.Forms.dll /reference:Microsoft.CSharp.dll $installerSource
if ($LASTEXITCODE -ne 0) { throw "安装程序构建失败：$LASTEXITCODE" }
Write-Output $output
