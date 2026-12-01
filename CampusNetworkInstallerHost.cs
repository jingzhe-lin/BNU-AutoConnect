using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

internal sealed class InstallerForm : Form
{
    private const string AppName = "校园网连接助手";
    private const string ProductKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\CampusNetworkAssistant";
    private readonly TextBox destination;
    private readonly CheckBox desktopShortcut;
    private readonly CheckBox launchAfterInstall;
    private readonly Label status;
    private readonly string existingInstallPath;
    private readonly bool existingInstallDetected;

    private InstallerForm()
    {
        Text = "安装校园网连接助手";
        ClientSize = new System.Drawing.Size(540, 330);
        StartPosition = FormStartPosition.CenterScreen;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        Font = new System.Drawing.Font("Microsoft YaHei UI", 9F);
        BackColor = System.Drawing.Color.FromArgb(246, 248, 252);
        try
        {
            using (Stream icon = OpenResource("CampusNetworkAssistant.ico"))
                Icon = new System.Drawing.Icon(icon);
        }
        catch { }

        Controls.Add(MakeLabel("安装校园网连接助手", 24, 20, 470, 36, 16F, true));
        existingInstallPath = FindExistingInstallation();
        existingInstallDetected = !String.IsNullOrWhiteSpace(existingInstallPath);
        Controls.Add(MakeLabel(existingInstallDetected
            ? "检测到已有安装。更新会关闭旧程序、覆盖程序文件并保留本机账号和设置。"
            : "安装后可从开始菜单启动。设置和账号数据保存在当前 Windows 用户配置中。", 26, 68, 480, 42, 9F, false));
        Controls.Add(MakeLabel("安装位置", 26, 127, 100, 26, 9F, true));
        string defaultPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", AppName);
        destination = new TextBox { Left = 26, Top = 155, Width = 395, Height = 28, Text = existingInstallDetected ? existingInstallPath : defaultPath, ReadOnly = existingInstallDetected };
        Controls.Add(destination);
        var browse = new Button { Text = "浏览…", Left = 432, Top = 153, Width = 80, Height = 30 };
        browse.Enabled = !existingInstallDetected;
        browse.Click += (s, e) => Browse();
        Controls.Add(browse);

        desktopShortcut = new CheckBox { Text = "创建桌面快捷方式", Left = 27, Top = 202, Width = 220, Height = 25, Checked = true };
        launchAfterInstall = new CheckBox { Text = "安装完成后启动程序", Left = 27, Top = 231, Width = 220, Height = 25, Checked = true };
        Controls.Add(desktopShortcut);
        Controls.Add(launchAfterInstall);
        status = MakeLabel("", 27, 264, 490, 24, 9F, false);
        status.ForeColor = System.Drawing.Color.FromArgb(183, 57, 45);
        Controls.Add(status);
        var install = new Button { Text = existingInstallDetected ? "更新" : "安装", Left = 326, Top = 285, Width = 88, Height = 34, BackColor = System.Drawing.Color.FromArgb(44, 104, 214), ForeColor = System.Drawing.Color.White, FlatStyle = FlatStyle.Flat };
        install.FlatAppearance.BorderSize = 0;
        install.Click += (s, e) => Install();
        Controls.Add(install);
        var cancel = new Button { Text = "取消", Left = 423, Top = 285, Width = 88, Height = 34, DialogResult = DialogResult.Cancel };
        Controls.Add(cancel);
        CancelButton = cancel;
    }

    private static Label MakeLabel(string text, int x, int y, int w, int h, float size, bool bold)
    {
        return new Label { Text = text, Left = x, Top = y, Width = w, Height = h, ForeColor = System.Drawing.Color.FromArgb(39, 49, 66), Font = new System.Drawing.Font("Microsoft YaHei UI", size, bold ? System.Drawing.FontStyle.Bold : System.Drawing.FontStyle.Regular) };
    }

    private static string FindExistingInstallation()
    {
        try
        {
            using (RegistryKey key = Registry.CurrentUser.OpenSubKey(ProductKey))
            {
                if (key != null)
                {
                    string registeredPath = key.GetValue("InstallLocation") as string;
                    if (!String.IsNullOrWhiteSpace(registeredPath))
                    {
                        registeredPath = Path.GetFullPath(registeredPath);
                        if (File.Exists(Path.Combine(registeredPath, "校园网连接助手.exe"))) return registeredPath;
                    }
                }
            }
        }
        catch { }

        string defaultPath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", AppName);
        return File.Exists(Path.Combine(defaultPath, "校园网连接助手.exe")) ? defaultPath : null;
    }

    private static bool IsApplicationRunningAtPath(string executablePath)
    {
        foreach (Process process in Process.GetProcesses())
        {
            try
            {
                if (String.Equals(process.MainModule.FileName, executablePath, StringComparison.OrdinalIgnoreCase)) return true;
            }
            catch { }
            finally { process.Dispose(); }
        }
        return false;
    }

    private static bool WaitForApplicationExit(string executablePath, int timeoutMilliseconds)
    {
        DateTime deadline = DateTime.UtcNow.AddMilliseconds(timeoutMilliseconds);
        do
        {
            if (!IsApplicationRunningAtPath(executablePath)) return true;
            Thread.Sleep(250);
        }
        while (DateTime.UtcNow < deadline);
        return !IsApplicationRunningAtPath(executablePath);
    }

    private static void StopLegacyMonitorTask()
    {
        const string script = "$ErrorActionPreference='Stop'; $name='Campus Network Check and Portal'; $task=Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue; if($task){ if($task.State -eq 'Running'){ Stop-ScheduledTask -TaskName $name -ErrorAction Stop; $deadline=(Get-Date).AddSeconds(10); do { Start-Sleep -Milliseconds 200; $task=Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue } while($task -and $task.State -in @('Running','Stopping') -and (Get-Date) -lt $deadline); if($task -and $task.State -in @('Running','Stopping')){ throw '后台监测任务未能停止。' } }; Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Stop }";
        string powershellPath = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell\\v1.0\\powershell.exe");
        if (!File.Exists(powershellPath)) throw new FileNotFoundException("找不到 Windows PowerShell，无法安全停止旧监测任务。", powershellPath);
        string encoded = Convert.ToBase64String(Encoding.Unicode.GetBytes(script));
        var startInfo = new ProcessStartInfo
        {
            FileName = powershellPath,
            Arguments = "-NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -EncodedCommand " + encoded,
            UseShellExecute = false,
            CreateNoWindow = true,
            WindowStyle = ProcessWindowStyle.Hidden
        };
        using (Process process = Process.Start(startInfo))
        {
            if (process == null || !process.WaitForExit(20000)) throw new InvalidOperationException("停止旧版后台监测任务超时，未覆盖安装文件。");
            if (process.ExitCode != 0) throw new InvalidOperationException("无法停止旧版后台监测任务，未覆盖安装文件。");
        }
    }

    private static void StopExistingApplication(string executablePath)
    {
        StopLegacyMonitorTask();
        try
        {
            using (EventWaitHandle exitEvent = EventWaitHandle.OpenExisting("Local\\CampusNetworkApp.Gui.Exit"))
                exitEvent.Set();
        }
        catch (WaitHandleCannotBeOpenedException) { }
        catch (UnauthorizedAccessException) { }

        if (WaitForApplicationExit(executablePath, 12000)) return;
        foreach (Process process in Process.GetProcesses())
        {
            try
            {
                if (String.Equals(process.MainModule.FileName, executablePath, StringComparison.OrdinalIgnoreCase))
                    process.CloseMainWindow();
            }
            catch { }
            finally { process.Dispose(); }
        }
        if (!WaitForApplicationExit(executablePath, 5000))
            throw new InvalidOperationException("旧版程序仍在运行。请先关闭校园网连接助手，再重新执行更新。旧程序文件未被覆盖。");
    }

    private static Stream OpenResource(string name)
    {
        Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        if (stream == null) throw new InvalidOperationException("安装包缺少文件：" + name);
        return stream;
    }

    private void Browse()
    {
        using (var dialog = new FolderBrowserDialog())
        {
            dialog.Description = "选择校园网连接助手的安装文件夹";
            dialog.SelectedPath = Directory.Exists(destination.Text) ? destination.Text : Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (dialog.ShowDialog(this) == DialogResult.OK) destination.Text = Path.Combine(dialog.SelectedPath, AppName);
        }
    }

    private void Install()
    {
        if (existingInstallDetected)
        {
            DialogResult choice = MessageBox.Show(this,
                "将关闭当前版本并覆盖程序文件。本机保存的账号、设置和日志会保留；未保存的修改会丢失。是否继续？",
                "确认更新", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
            if (choice != DialogResult.Yes) return;
        }
        string folder = Path.GetFullPath(destination.Text.Trim());
        if (String.IsNullOrWhiteSpace(destination.Text)) { status.Text = "请选择安装位置。"; return; }
        try
        {
            status.Text = "正在安装…";
            Refresh();
            if (existingInstallDetected)
                StopExistingApplication(Path.Combine(existingInstallPath, "校园网连接助手.exe"));
            Directory.CreateDirectory(folder);
            WriteResource("CampusNetworkAssistant.exe", Path.Combine(folder, "校园网连接助手.exe"));
            WriteResource("CampusNetworkAssistant.ico", Path.Combine(folder, "校园网连接助手.ico"));
            WriteResource("CampusNetworkAssistantUninstaller.exe", Path.Combine(folder, "卸载校园网连接助手.exe"));

            string data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CampusNetworkCheck");
            Directory.CreateDirectory(data);
            WriteResource("portal-login.js", Path.Combine(data, "portal-login.js"));

            string startMenu = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), AppName);
            Directory.CreateDirectory(startMenu);
            string app = Path.Combine(folder, "校园网连接助手.exe");
            CreateShortcut(Path.Combine(startMenu, AppName + ".lnk"), app, folder, Path.Combine(folder, "校园网连接助手.ico"));
            if (desktopShortcut.Checked)
                CreateShortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), AppName + ".lnk"), app, folder, Path.Combine(folder, "校园网连接助手.ico"));

            using (RegistryKey key = Registry.CurrentUser.CreateSubKey(ProductKey))
            {
                key.SetValue("DisplayName", AppName);
                key.SetValue("DisplayVersion", "1.0.0");
                key.SetValue("Publisher", AppName);
                key.SetValue("InstallLocation", folder);
                key.SetValue("DisplayIcon", Path.Combine(folder, "校园网连接助手.exe"));
                key.SetValue("UninstallString", "\"" + Path.Combine(folder, "卸载校园网连接助手.exe") + "\"");
                key.SetValue("NoModify", 1, RegistryValueKind.DWord);
                key.SetValue("NoRepair", 1, RegistryValueKind.DWord);
            }
            status.ForeColor = System.Drawing.Color.FromArgb(32, 125, 77);
            status.Text = "安装完成。";
            MessageBox.Show(this, existingInstallDetected ? "校园网连接助手已更新。" : "校园网连接助手已安装。", existingInstallDetected ? "更新完成" : "安装完成", MessageBoxButtons.OK, MessageBoxIcon.Information);
            if (launchAfterInstall.Checked) Process.Start(app);
            Close();
        }
        catch (Exception ex)
        {
            status.ForeColor = System.Drawing.Color.FromArgb(183, 57, 45);
            status.Text = "安装失败。";
            MessageBox.Show(this, "安装失败：" + ex.Message, "安装失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    private static void WriteResource(string resourceName, string path)
    {
        using (Stream input = OpenResource(resourceName))
        using (var output = new FileStream(path, FileMode.Create, FileAccess.Write, FileShare.None))
            input.CopyTo(output);
    }

    private static void CreateShortcut(string path, string target, string workingDirectory, string icon)
    {
        Type shellType = Type.GetTypeFromProgID("WScript.Shell");
        dynamic shell = Activator.CreateInstance(shellType);
        dynamic shortcut = shell.CreateShortcut(path);
        shortcut.TargetPath = target;
        shortcut.WorkingDirectory = workingDirectory;
        shortcut.IconLocation = icon;
        shortcut.Save();
    }

    [STAThread]
    private static void Main()
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new InstallerForm());
    }
}
