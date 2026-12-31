using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("BF6 Server Picker")]
[assembly: AssemblyProduct("BF6 Server Picker")]
[assembly: AssemblyDescription("Matchmaking filters and a Portal server browser for Battlefield 6")]
[assembly: AssemblyVersion(Launcher.AppVersion)]
[assembly: AssemblyFileVersion(Launcher.AppVersion)]
[assembly: AssemblyInformationalVersion(Launcher.AppVersion)]

internal static class Launcher
{
    internal const string AppVersion = "1.0.0";
    private const string Title = "BF6 Server Picker v" + AppVersion;

    [STAThread]
    private static int Main(string[] args)
    {
        var english = System.Globalization.CultureInfo.GetCultureInfo("en-US");
        Thread.CurrentThread.CurrentUICulture = english;
        bool selfTest = Array.IndexOf(args, "--self-test") >= 0;
        string executable = Assembly.GetExecutingAssembly().Location;

        try
        {
            if (args.Length == 1 && args[0] == "--version")
            {
                using (var output = new StreamWriter(Console.OpenStandardOutput(), new System.Text.UTF8Encoding(false)))
                    output.WriteLine(AppVersion);
                return 0;
            }
            string selection = null;
            if (args.Length > 0 && args[0] == "--filter")
            {
                if (args.Length != 2 || args[1].Length > 900)
                    throw new ArgumentException("Choose locations in the app first.");
                selection = args[1];
            }
            return RunPicker(executable, selfTest, selection);
        }
        catch (Exception error)
        {
            if (args.Length > 0 && args[0] == "--filter")
            {
                if (error.Message.Contains("firewall profile")) return 4;
                if (error.Message.Contains("bf6.exe")) return 5;
                return 1;
            }
            return Report(error, selfTest);
        }
    }

    private static int RunPicker(string executable, bool selfTest, string selection)
    {
        var state = InitialSessionState.CreateDefault();
        using (var runspace = RunspaceFactory.CreateRunspace(state))
        using (var shell = PowerShell.Create())
        {
            runspace.ApartmentState = ApartmentState.STA;
            runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
            runspace.Open();
            shell.Runspace = runspace;
            if (selection != null)
            {
                shell.AddScript(Resource("MatchmakingFilter.ps1"), false)
                    .AddParameter("Selection", selection)
                    .AddParameter("Snapshot", Resource("aws-ec2-ranges.json"))
                    .AddParameter("Locations", Resource("locations.json"))
                    .AddParameter("FirewallCode", Resource("FirewallRules.ps1"));
                var applied = shell.Invoke();
                if (applied.Count != 1 || !(applied[0].BaseObject is bool))
                    throw new InvalidOperationException("Could not verify the Windows Firewall rules.");
                return (bool)applied[0].BaseObject ? 0 : 2;
            }
            shell.AddScript(Resource("MainWindow.ps1"), false)
                .AddParameter("AppVersion", AppVersion)
                .AddParameter("OcrCode", Resource("ServerBrowserOcr.ps1"))
                .AddParameter("FirewallCode", Resource("FirewallRules.ps1"))
                .AddParameter("Locations", Resource("locations.json"))
                .AddParameter("Layout", Resource("MainWindow.xaml"))
                .AddParameter("ExecutablePath", executable);
            if (selfTest)
                shell.AddParameter("SelfTest");

            var result = shell.Invoke();
            if (selfTest)
            {
                if (shell.Streams.Error.Count > 0)
                    throw new InvalidOperationException(shell.Streams.Error[0].ToString());
                if (result.Count != 1)
                    throw new InvalidOperationException("Self-test returned an unexpected result.");
                using (var output = new StreamWriter(Console.OpenStandardOutput(), new System.Text.UTF8Encoding(false)))
                    output.WriteLine(result[0]);
            }
            return 0;
        }
    }

    private static string Resource(string name)
    {
        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        {
            if (stream == null)
                throw new InvalidOperationException("Missing embedded resource: " + name);
            using (var reader = new StreamReader(stream))
                return reader.ReadToEnd();
        }
    }

    private static int Report(Exception error, bool selfTest)
    {
        if (selfTest)
        {
            using (var output = new StreamWriter(Console.OpenStandardError(), new System.Text.UTF8Encoding(false)))
                output.WriteLine(error);
        }
        else
            MessageBox.Show(error.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
        return 1;
    }
}
