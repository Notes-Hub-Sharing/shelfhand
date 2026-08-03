// shelfhand — 单文件启动器（自解压）
//
// Copyright (C) 2026 Notes-Hub-Sharing
// 本程序是自由软件，依据 GNU GPL v3 或更新版本授权，不附带任何担保。详见 LICENSE。
// This program is free software under the GNU GPL v3 or later.
// It comes with ABSOLUTELY NO WARRANTY. See LICENSE.
//
// ---------------------------------------------------------------------------
// 这**不是**编译出来的独立程序。PowerShell 脚本没法真正编译成原生二进制。
// 它是个自解压壳：内嵌一份 zip（就是完整的 shelfhand 源码），首次运行解到
//     %LOCALAPPDATA%\shelfhand\app-<版本>\
// 之后直接拉起里面的 PowerShell 脚本。第二次起就不再解压了。
//
// 依赖：Windows 自带的 PowerShell 5.1（零安装）。终端图形界面额外要 PS7。
//
// GPL 要求提供源码 —— 内嵌的 zip 就是完整源码，随时可以
//     shelfhand.exe --extract
// 把它原样吐出来。
//
// 由 build-release.ps1 编译：__APPNAME__ / __VERSION__ 是构建时替换的占位符。
// ---------------------------------------------------------------------------
using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

static class Launcher
{
    const string AppName = "__APPNAME__";
    const string Version = "__VERSION__";
    const string ResourceName = "payload.zip";

    // 界面 -> 脚本 + 要不要控制台窗口
    class Ui
    {
        public string Flag, Script, Desc;
        public bool Console;
        public Ui(string f, string s, bool c, string d) { Flag = f; Script = s; Console = c; Desc = d; }
    }

    static readonly Ui[] Uis = new Ui[] {
        new Ui("--gui", "src/intake-gui.ps1", false, "图形界面（默认，Windows 原生窗口）"),
        new Ui("--web", "src/intake-web.ps1", false, "网页界面（浏览器里操作）"),
        new Ui("--cli", "src/intake-cli.ps1", true,  "命令行菜单界面"),
        new Ui("--tui", "src/intake-tui.ps1", true,  "全屏终端界面（需 PowerShell 7）")
    };

    static void Note(string title, string msg)
    {
        // 本程序是 winexe，没有控制台，所以只能弹窗
        MessageBox.Show(msg, AppName + " " + Version + " — " + title,
                        MessageBoxButtons.OK, MessageBoxIcon.Information);
    }
    static void Fail(string msg)
    {
        MessageBox.Show(msg, AppName + " " + Version + " — 出错了",
                        MessageBoxButtons.OK, MessageBoxIcon.Error);
        Environment.Exit(1);
    }

    static string Help()
    {
        StringBuilder sb = new StringBuilder();
        sb.AppendLine(AppName + " " + Version + " —— 影视资源自动识别与 Plex 规范归位");
        sb.AppendLine();
        sb.AppendLine("直接双击 = 打开图形界面。命令行参数：");
        sb.AppendLine();
        foreach (Ui u in Uis) sb.AppendLine("  " + u.Flag.PadRight(12) + u.Desc);
        sb.AppendLine();
        sb.AppendLine("  --extract [目录]  把内含的完整源码解出来（不启动界面）");
        sb.AppendLine("  --where           显示解压位置");
        sb.AppendLine("  --version         版本号");
        sb.AppendLine("  --help            本说明");
        sb.AppendLine();
        sb.AppendLine("其余参数原样转交给对应脚本，例如：");
        sb.AppendLine("  " + AppName + ".exe --web -Port 9000 -Persist");
        sb.AppendLine();
        sb.AppendLine("这是自解压壳，不是原生二进制：内嵌的 zip 就是完整源码，");
        sb.AppendLine("--extract 可原样取出。GPL-3.0，详见包内 LICENSE。");
        return sb.ToString();
    }

    /*  解压缓存放 %LOCALAPPDATA%\<名字>\app\<版本>\

        刻意多套一层 app\：那个目录同时是程序的**数据目录**（config.json、
        tmdb.key、撤销脚本都在里面）。早先把负载直接解成 app-<版本>\ 平铺在
        数据目录下，用户翻自己的配置时会看到一堆程序文件；而且每装一个版本
        就多一个顶层目录。套一层之后，不管有多少版本，数据目录里只多出
        一个 app\ 而已。                                                     */
    static string AppDir()
    {
        string bas = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return Path.Combine(Path.Combine(Path.Combine(bas, AppName), "app"), Version);
    }

    // 纯解压，不留任何标记文件。--extract 用这个
    static void Unpack(string dir)
    {
        Assembly asm = Assembly.GetExecutingAssembly();
        using (Stream rs = asm.GetManifestResourceStream(ResourceName))
        {
            if (rs == null) { Fail("内嵌负载丢了（资源 " + ResourceName + " 不存在）。这个 exe 是坏的，重新下载一份。"); return; }
            // 先解到临时目录再整体换过去，避免解一半失败留下半成品
            string tmp = dir + ".tmp-" + Guid.NewGuid().ToString("N").Substring(0, 8);
            Directory.CreateDirectory(tmp);
            string zipPath = Path.Combine(tmp, "payload.zip");
            using (FileStream fs = File.Create(zipPath)) rs.CopyTo(fs);
            try
            {
                ZipFile.ExtractToDirectory(zipPath, tmp);
                File.Delete(zipPath);
                if (Directory.Exists(dir)) Directory.Delete(dir, true);
                Directory.CreateDirectory(Path.GetDirectoryName(dir));
                Directory.Move(tmp, dir);
            }
            catch (Exception ex)
            {
                try { Directory.Delete(tmp, true); } catch { }
                Fail("解压失败：" + ex.Message + "\n\n目标：" + dir);
            }
        }
    }

    // 缓存目录用：已经解好过就跳过（靠 .ok 标记判断，不逐个比对文件）
    static void EnsureCached(string dir)
    {
        string marker = Path.Combine(dir, ".ok");
        if (File.Exists(marker) && File.ReadAllText(marker).Trim() == Version) return;
        Unpack(dir);
        File.WriteAllText(marker, Version);
    }

    [STAThread]
    static int Main(string[] rawArgs)
    {
        // zip 内是 <名字>-<版本>/... 一层前缀，解压后要进那一层
        string root = Path.Combine(AppDir(), AppName + "-" + Version);

        Ui pick = Uis[0];               // 默认图形界面
        var pass = new System.Collections.Generic.List<string>();
        for (int i = 0; i < rawArgs.Length; i++)
        {
            string a = rawArgs[i];
            string low = a.ToLowerInvariant();
            bool matched = false;
            foreach (Ui u in Uis) if (low == u.Flag) { pick = u; matched = true; break; }
            if (matched) continue;

            if (low == "--help" || low == "-h" || low == "/?") { Note("用法", Help()); return 0; }
            if (low == "--version") { Note("版本", AppName + " " + Version); return 0; }
            if (low == "--where") { Note("解压位置", root); return 0; }
            if (low == "--extract")
            {
                string dst = (i + 1 < rawArgs.Length && !rawArgs[i + 1].StartsWith("-"))
                             ? rawArgs[i + 1]
                             : Path.Combine(Directory.GetCurrentDirectory(), AppName + "-" + Version + "-src");
                Unpack(dst);
                Note("已解出源码", "内含的完整源码已解到：\n\n" +
                     Path.Combine(dst, AppName + "-" + Version) +
                     "\n\n这就是本程序的全部源代码（GPL-3.0）。");
                return 0;
            }
            pass.Add(a);                // 其余原样转交
        }

        EnsureCached(AppDir());

        string script = Path.Combine(root, pick.Script.Replace('/', '\\'));
        if (!File.Exists(script)) { Fail("解压后找不到脚本：\n" + script + "\n\n试试 --extract 看看包里有什么。"); return 1; }

        // 命令行拼接：脚本路径和转交参数都要能带空格
        StringBuilder args = new StringBuilder();
        args.Append("-NoProfile -ExecutionPolicy Bypass ");
        if (!pick.Console) args.Append("-STA ");   // WinForms 必需；网页界面带着也无害
        args.Append("-File \"").Append(script).Append("\"");
        foreach (string a in pass) args.Append(" \"").Append(a.Replace("\"", "\\\"")).Append("\"");

        ProcessStartInfo psi = new ProcessStartInfo("powershell.exe", args.ToString());
        psi.WorkingDirectory = root;
        if (pick.Console)
        {
            // 终端界面：要可见控制台，交给 shell 起
            psi.UseShellExecute = true;
        }
        else
        {
            /*  图形/网页界面：不要控制台。
                注意 CreateNoWindow 会把 SW_HIDE 传给子进程的第一个顶层窗口，
                WinForms 主窗口会一起被藏起来 —— intake-gui.ps1 的 Shown 事件里
                有对应的补救（显式置为 Normal + Visible + Activate）。
                改这里之前先看那段注释。                                        */
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
        }

        try
        {
            Process p = Process.Start(psi);
            if (pick.Console && p != null) { p.WaitForExit(); return p.ExitCode; }
            return 0;
        }
        catch (Exception ex)
        {
            Fail("启动 PowerShell 失败：" + ex.Message +
                 "\n\n本程序依赖 Windows 自带的 PowerShell。");
            return 1;
        }
    }
}
