using System;
using System.IO;
using System.Management.Automation;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;

internal static class CampusNetworkAppHost
{
    private const string GuiMutexName = "Local\\CampusNetworkApp.Gui";
    private const string GuiActivateEventName = "Local\\CampusNetworkApp.Gui.Activate";
    private const string GuiExitEventName = "Local\\CampusNetworkApp.Gui.Exit";

    [STAThread]
    private static int Main(string[] args)
    {
        bool monitorMode = args != null && args.Length > 0 &&
            string.Equals(args[0], "--monitor", StringComparison.OrdinalIgnoreCase);
        try
        {
            if (monitorMode)
                return RunEmbeddedScript("开机网络检测.ps1", true);

            bool createdNew;
            using (Mutex guiMutex = new Mutex(true, GuiMutexName, out createdNew))
            {
                if (!createdNew)
                {
                    SignalExistingGui();
                    return 0;
                }

                try
                {
                    using (var activateEvent = new EventWaitHandle(false, EventResetMode.AutoReset, GuiActivateEventName))
                    using (var exitEvent = new EventWaitHandle(false, EventResetMode.AutoReset, GuiExitEventName))
                        return RunEmbeddedScript("CampusNetworkApp.ps1", false);
                }
                finally
                {
                    guiMutex.ReleaseMutex();
                }
            }
        }
        catch (Exception error)
        {
            if (args == null || args.Length == 0 || !string.Equals(args[0], "--monitor", StringComparison.OrdinalIgnoreCase))
                MessageBox.Show(error.Message, "校园网连接助手启动失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static void SignalExistingGui()
    {
        try
        {
            using (EventWaitHandle activateEvent = EventWaitHandle.OpenExisting(GuiActivateEventName))
                activateEvent.Set();
        }
        catch (WaitHandleCannotBeOpenedException) { }
    }

    private static int RunEmbeddedScript(string resourceName, bool monitorMode)
    {
        string script;
        using (Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(resourceName))
        {
            if (stream == null)
                throw new InvalidOperationException("Embedded PowerShell script is missing: " + resourceName);
            using (var reader = new StreamReader(stream, Encoding.UTF8, true))
                script = reader.ReadToEnd();
        }

        using (PowerShell powerShell = PowerShell.Create())
        {
            powerShell.AddScript(script);
            if (monitorMode)
                powerShell.AddParameter("Monitor");
            else
            {
                using (Stream monitorStream = Assembly.GetExecutingAssembly().GetManifestResourceStream("开机网络检测.ps1"))
                {
                    if (monitorStream == null)
                        throw new InvalidOperationException("Embedded monitor script is missing.");
                    using (var monitorReader = new StreamReader(monitorStream, Encoding.UTF8, true))
                        powerShell.AddParameter("MonitorScript", monitorReader.ReadToEnd());
                }
            }
            powerShell.Invoke();
            if (powerShell.HadErrors)
            {
                if (!monitorMode)
                {
                    foreach (var error in powerShell.Streams.Error)
                    {
                        MessageBox.Show(error.ToString(), "校园网连接助手启动失败", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        break;
                    }
                }
                return 1;
            }
        }
        return 0;
    }
}
