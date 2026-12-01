$ErrorActionPreference = 'Stop'
$compiler = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$automation = [System.Management.Automation.PSObject].Assembly.Location
$source = Join-Path $PSScriptRoot 'CampusNetworkUninstallerHost.cs'
$script = Join-Path $PSScriptRoot 'CampusNetworkUninstaller.ps1'
$output = Join-Path $PSScriptRoot '卸载校园网连接助手.exe'
if (-not (Test-Path -LiteralPath $compiler)) { throw '未找到 .NET Framework C# 编译器。' }
if (-not (Test-Path -LiteralPath $automation)) { throw '未找到 Windows PowerShell 运行库。' }
& $compiler /nologo /target:winexe /platform:anycpu /optimize+ "/out:$output" "/resource:$script,CampusNetworkUninstaller.ps1" "/reference:$automation" /reference:System.Windows.Forms.dll $source
if ($LASTEXITCODE -ne 0) { throw "卸载程序构建失败：$LASTEXITCODE" }
Write-Output $output
