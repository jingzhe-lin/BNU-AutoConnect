using System;
using System.IO;
using System.Management.Automation;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

internal static class CampusNetworkUninstallerHost
{
    [STAThread]
    private static int Main()
    {
        try
        {
            string script;
            using (Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("CampusNetworkUninstaller.ps1"))
            {
                if (stream == null)
                    throw new InvalidOperationException("Uninstaller script resource is missing.");
                using (var reader = new StreamReader(stream, Encoding.UTF8, true))
                    script = reader.ReadToEnd();
            }

            using (PowerShell powerShell = PowerShell.Create())
            {
                powerShell.AddScript(script);
                powerShell.Invoke();
                if (powerShell.HadErrors)
                {
                    foreach (var error in powerShell.Streams.Error)
                    {
                        MessageBox.Show(error.ToString(), "卸载程序启动失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        break;
                    }
                    return 1;
                }
            }
            return 0;
        }
        catch (Exception error)
        {
            MessageBox.Show(error.Message, "卸载程序启动失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
