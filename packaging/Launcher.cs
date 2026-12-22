using System;
using System.IO;
using System.Reflection;
using System.Windows.Forms;
using System.Diagnostics;
using System.Security.Principal;
using System.Collections.Generic;
[assembly: AssemblyTitle("郑航校园网自动登录")]
[assembly: AssemblyProduct("ZUA CampusNet")]
[assembly: AssemblyVersion("1.3.0.0")]
[assembly: AssemblyFileVersion("1.3.0.0")]
[assembly: AssemblyInformationalVersion("1.3.0")]

internal static class Launcher {
    // Only these embedded resources are ever written to disk.
    static readonly string[] Files = {
        @"app\CampusNet-GUI.ps1", @"app\report.ps1", @"runtime\install-lib.ps1",
        @"runtime\login.ps1", @"runtime\portal-lib.ps1", @"runtime\test.ps1", "LICENSE"
    };

    [STAThread]
    static int Main(string[] args) {
        bool test = args.Length == 1 && args[0] == "--self-test";
        try {
            var admin = new WindowsPrincipal(WindowsIdentity.GetCurrent()).IsInRole(WindowsBuiltInRole.Administrator);
            if (!admin && !test) {
                var elevated = new ProcessStartInfo(Application.ExecutablePath) {
                    UseShellExecute = true, Verb = "runas", WorkingDirectory = Environment.SystemDirectory
                };
                using (Process p = Process.Start(elevated)) {
                    p.WaitForExit();
                    return p.ExitCode;
                }
            }
            int code = Run(test, admin);
            if (!test && code != 0) MessageBox.Show("管理界面未正常退出（代码 " + code +
                "）。请检查 Windows PowerShell 5.1 是否可用。", "郑航校园网自动登录");
            return code;
        } catch (System.ComponentModel.Win32Exception e) {
            if (!test && e.NativeErrorCode != 1223) MessageBox.Show(e.Message, "无法启动校园网工具");
            return e.NativeErrorCode;
        } catch (Exception e) {
            if (!test) MessageBox.Show(e.Message, "校园网工具启动失败");
            return 1;
        }
    }

    static int Run(bool test, bool admin) {
        // Elevated processes stage scripts outside the user-writable TEMP directory.
        string parent = admin ? Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles) : Path.GetTempPath();
        string root = Path.Combine(parent, "ZUACampusNet-" + Guid.NewGuid().ToString("N"));
        var created = new List<string>();
        Directory.CreateDirectory(root);
        try {
            foreach (string rel in Files) {
                string path = Path.Combine(root, rel);
                Directory.CreateDirectory(Path.GetDirectoryName(path));
                using (Stream input = Assembly.GetExecutingAssembly().GetManifestResourceStream(Path.GetFileName(rel))) {
                    if (input == null) throw new InvalidDataException(rel);
                    using (Stream dest = File.Open(path, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                        created.Add(path);
                        input.CopyTo(dest);
                    }
                }
            }
            string shell = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            var start = new ProcessStartInfo(shell) {
                WorkingDirectory = root, UseShellExecute = false, CreateNoWindow = true,
                Arguments = "-NoLogo -NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File \"" +
                    Path.Combine(root, Files[0]) + "\"" + (test ? " -SelfTest" : "")
            };
            using (Process p = Process.Start(start)) {
                p.WaitForExit();
                return p.ExitCode;
            }
        } finally {
            foreach (string file in created) { try { File.Delete(file); } catch (IOException) {} }
            foreach (string dir in new [] { Path.Combine(root,"app"), Path.Combine(root,"runtime"), root }) {
                try { Directory.Delete(dir, false); } catch (IOException) {}
            }
        }
    }
}
