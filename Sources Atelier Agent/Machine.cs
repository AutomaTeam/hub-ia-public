using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Management;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows.Forms;

sealed class Machine
{
    const double Gib = 1073741824.0;
    public static double AvailableRam
    {
        get { return new Microsoft.VisualBasic.Devices.ComputerInfo().AvailablePhysicalMemory / Gib; }
    }

    public static double WorkspaceReserve(double capacity)
    {
        return Math.Max(8, Math.Min(24, Math.Ceiling(capacity * 0.15)));
    }

    public static double WorkspaceReserve()
    {
        return WorkspaceReserve(new Microsoft.VisualBasic.Devices.ComputerInfo().TotalPhysicalMemory / Gib) + UnrealReserve();
    }

    public static int InferenceThreads()
    {
        int logical = Environment.ProcessorCount;
        int cores = Hardware.Value.Cores;
        return Math.Max(1, Math.Min(16, Math.Min(cores > 0 ? cores : logical, logical * 3 / 4)));
    }

    public static int GpuReserveMiB()
    {
        var gpu = Execute("nvidia-smi.exe", "--query-gpu=memory.total --format=csv,noheader,nounits", null, 1800);
        if (gpu.ExitCode != 0) return 1536;
        int mib = gpu.Output.Split('\n').Select(line => {
            int size;
            return int.TryParse(line.Trim(), out size) && size > 0 ? size : int.MaxValue;
        }).Min();
        return mib == int.MaxValue ? 1536 : Math.Max(768, Math.Min(4096, (int)Math.Ceiling(mib * 0.1875)));
    }

    static int UnrealReserve()
    {
        var editors = Process.GetProcessesByName("UnrealEditor");
        foreach (var editor in editors) editor.Dispose();
        return editors.Length == 0 ? 0 : 8;
    }

    readonly Microsoft.VisualBasic.Devices.ComputerInfo memory = new Microsoft.VisualBasic.Devices.ComputerInfo();
    ulong lastIdle, lastTotal;
    public string CpuName { get; private set; }
    static readonly Lazy<Inventory> Hardware = new Lazy<Inventory>(ReadInventory);

    sealed class Inventory
    {
        public int Cores, Threads, Clock, MemoryModules, MemoryRate, MemorySlots;
    }

    static Inventory ReadInventory()
    {
        var hardware = new Inventory();
        try {
            using (var query = new ManagementObjectSearcher("SELECT NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed FROM Win32_Processor"))
            using (var rows = query.Get()) {
                foreach (ManagementObject row in rows) {
                    using (row) {
                        hardware.Cores += Convert.ToInt32(row["NumberOfCores"]);
                        hardware.Threads += Convert.ToInt32(row["NumberOfLogicalProcessors"]);
                        hardware.Clock = Math.Max(hardware.Clock, Convert.ToInt32(row["MaxClockSpeed"]));
                    }
                }
            }
            using (var query = new ManagementObjectSearcher("SELECT MemoryDevices FROM Win32_PhysicalMemoryArray"))
            using (var rows = query.Get()) {
                foreach (ManagementObject row in rows) using (row) hardware.MemorySlots += Convert.ToInt32(row["MemoryDevices"]);
            }
            using (var query = new ManagementObjectSearcher("SELECT ConfiguredClockSpeed FROM Win32_PhysicalMemory"))
            using (var rows = query.Get()) {
                foreach (ManagementObject row in rows) {
                    using (row) {
                        hardware.MemoryModules++;
                        int rate = Convert.ToInt32(row["ConfiguredClockSpeed"]);
                        if (rate > 0 && (hardware.MemoryRate == 0 || rate < hardware.MemoryRate)) hardware.MemoryRate = rate;
                    }
                }
            }
        } catch (ManagementException) { }
        catch (UnauthorizedAccessException) { }
        catch (COMException) { }
        return hardware;
    }

    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetSystemTimes(out ulong idle, out ulong kernel, out ulong user);

    public Machine()
    {
        object value = Microsoft.Win32.Registry.GetValue(
            @"HKEY_LOCAL_MACHINE\HARDWARE\DESCRIPTION\System\CentralProcessor\0", "ProcessorNameString", "");
        string name = value as string;
        CpuName = string.IsNullOrWhiteSpace(name) ? Environment.ProcessorCount + " threads" :
            name.Replace("(R)", "").Replace(" CPU", "").Split('@')[0].Trim();
        CpuUsage();
    }

    public Sample Read(string folder)
    {
        var hardware = Hardware.Value;
        var result = new Sample { Cpu = CpuUsage(), Cores = hardware.Cores, Threads = hardware.Threads,
            CpuClock = hardware.Clock, MemoryModules = hardware.MemoryModules, MemoryRate = hardware.MemoryRate };
        ulong physical = memory.TotalPhysicalMemory;
        result.RamCapacity = physical / 1073741824.0;
        result.RamFree = memory.AvailablePhysicalMemory / 1073741824.0;
        result.RamUsed = Math.Max(0, result.RamCapacity - result.RamFree);
        result.RamReserve = WorkspaceReserve(result.RamCapacity) + UnrealReserve();
        result.MemorySlots = hardware.MemorySlots;
        foreach (var server in Process.GetProcessesByName("llama-server")) {
            using (server) {
                try { result.InferenceResident += server.WorkingSet64 / Gib; }
                catch (InvalidOperationException) { }
                catch (System.ComponentModel.Win32Exception) { }
            }
        }
        var disk = new DriveInfo(Path.GetPathRoot(folder));
        result.Drive = disk.Name.TrimEnd('\\');
        result.DiskFree = disk.AvailableFreeSpace / 1073741824.0;
        result.DiskCapacity = disk.TotalSize / 1073741824.0;
        var gpu = Execute("nvidia-smi.exe", "--query-gpu=name,utilization.gpu,memory.used,memory.total,temperature.gpu,power.draw,driver_version,clocks.gr,fan.speed,power.limit,utilization.memory --format=csv,noheader,nounits", null, 2100);
        if (gpu.ExitCode != 0) return result;
        string[] columns = gpu.Output.Split('\n')[0].Split(',').Select(cell => cell.Trim()).ToArray();
        if (columns.Length < 6) return result;
        result.GpuName = columns[0].Replace("NVIDIA GeForce ", "");
        result.Gpu = Number(columns[1]);
        result.VramUsed = Number(columns[2]) / 1024;
        result.VramCapacity = Number(columns[3]) / 1024;
        result.Temperature = Number(columns[4]);
        result.Power = Number(columns[5]);
        result.Driver = columns.Length > 6 ? columns[6] : null;
        if (columns.Length >= 11) {
            result.GpuClock = Number(columns[7]);
            result.Fan = Number(columns[8]);
            result.PowerLimit = Number(columns[9]);
            result.MemoryActivity = Number(columns[10]);
        }
        return result;
    }

    double CpuUsage()
    {
        ulong idle, kernel, user;
        if (!GetSystemTimes(out idle, out kernel, out user)) return double.NaN;
        ulong total = kernel + user;
        double load = lastTotal != 0 && total > lastTotal && idle >= lastIdle
            ? 100 * (1.0 - (double)(idle - lastIdle) / (total - lastTotal)) : double.NaN;
        lastIdle = idle;
        lastTotal = total;
        return Math.Min(100, Math.Max(0, load));
    }

    static double Number(string text)
    {
        double value;
        return double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out value) ? value : double.NaN;
    }

    public sealed class Sample
    {
        public double Cpu, RamCapacity, RamUsed, RamFree, RamReserve, InferenceResident, DiskFree, DiskCapacity;
        public int Cores, Threads, CpuClock, MemoryModules, MemoryRate, MemorySlots;
        public double Gpu = double.NaN, VramUsed = double.NaN, VramCapacity = double.NaN;
        public double Temperature = double.NaN, Power = double.NaN;
        public double GpuClock = double.NaN, Fan = double.NaN, PowerLimit = double.NaN, MemoryActivity = double.NaN;
        public string GpuName, Drive, Driver;
    }

    public sealed class Result
    {
        public int ExitCode;
        public string Output;
    }

    public static Result Execute(string exe, string args, string directory, int timeout)
    {
        var setup = new ProcessStartInfo(exe, args) {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true
        };
        if (directory != null) setup.WorkingDirectory = directory;
        try {
            using (var process = Process.Start(setup)) {
                Task<string> stdout = process.StandardOutput.ReadToEndAsync();
                Task<string> stderr = process.StandardError.ReadToEndAsync();
                if (!process.WaitForExit(timeout)) {
                    AgentEngine.StopTree(process);
                    return new Result { ExitCode = -1, Output = "Délai dépassé (" + (timeout / 1000) + " s) : programme arrêté." };
                }
                if (!Task.WaitAll(new Task[] { stdout, stderr }, 750))
                    return new Result { ExitCode = process.ExitCode, Output = "Sortie du programme indisponible." };
                return new Result { ExitCode = process.ExitCode, Output = stdout.Result + stderr.Result };
            }
        } catch (System.ComponentModel.Win32Exception error) {
            return new Result { ExitCode = -1, Output = error.Message };
        }
    }
}

sealed class MetricCard : Control
{
    const int Window = 36;
    readonly Queue<double> points = new Queue<double>();
    readonly Font titleFont = new Font("Segoe UI Semibold", 9);
    readonly Font valueFont = new Font("Segoe UI Semibold", 19);
    readonly Font detailFont = new Font("Segoe UI", 9);
    readonly Color accent;
    readonly bool graph;
    string value = "—", detail = "";
    string[] extra = new string[0];

    public MetricCard(string caption, Color color, bool graph = true)
    {
        Text = caption;
        AccessibleName = caption;
        accent = color;
        this.graph = graph;
        Dock = DockStyle.Fill;
        Margin = new Padding(0, 0, 8, 0);
        BackColor = Color.FromArgb(17, 25, 38);
        DoubleBuffered = true;
        ResizeRedraw = true;
    }

    public void Set(string number, string secondary, double percent, params string[] details)
    {
        value = number;
        detail = secondary;
        extra = details.Where(item => !string.IsNullOrWhiteSpace(item)).ToArray();
        AccessibleDescription = string.Join(", ", new[] { number, secondary }.Concat(extra));
        points.Enqueue(double.IsNaN(percent) ? double.NaN : Math.Min(100, Math.Max(0, percent)));
        while (points.Count > Window) points.Dequeue();
        Invalidate();
    }

    public object Snapshot()
    {
        var history = points.Select(point => double.IsNaN(point) ? (double?)null : point).ToArray();
        return new { value, detail, details = extra, percent = history.LastOrDefault(), history = graph ? history : null };
    }

    protected override void OnPaint(PaintEventArgs args)
    {
        var graphics = args.Graphics;
        var frame = ClientRectangle;
        if (frame.Width <= 1 || frame.Height <= 1) return;
        graphics.SmoothingMode = SmoothingMode.AntiAlias;
        using (var fill = new LinearGradientBrush(frame, Color.FromArgb(23, 36, 51), BackColor, LinearGradientMode.ForwardDiagonal))
            graphics.FillRectangle(fill, frame);
        using (var border = new Pen(Color.FromArgb(40, 57, 74)))
            graphics.DrawRectangle(border, 0, 0, frame.Width - 1, frame.Height - 1);
        using (var indicator = new SolidBrush(accent))
            graphics.FillEllipse(indicator, 12, 16, 5, 5);
        var colorMuted = Color.FromArgb(159, 178, 201);
        var flags = TextFormatFlags.EndEllipsis | TextFormatFlags.SingleLine | TextFormatFlags.NoPadding;
        TextRenderer.DrawText(graphics, Text, titleFont, new Rectangle(25, 9, frame.Width - 34, 18), colorMuted, flags);
        TextRenderer.DrawText(graphics, value, valueFont, new Rectangle(12, 31, frame.Width - 24, 34), accent, flags);
        TextRenderer.DrawText(graphics, detail, detailFont, new Rectangle(12, 67, frame.Width - 24, 16), colorMuted, flags);
        for (int i = 0; i < extra.Length && 84 + (i + 1) * 12 < frame.Height; i++)
            TextRenderer.DrawText(graphics, extra[i], detailFont, new Rectangle(12, 84 + i * 12, frame.Width - 24, 14), colorMuted, flags);
        if (graph && frame.Width >= 186) DrawLine(graphics, new Rectangle(frame.Width * 3 / 5, 28, frame.Width * 2 / 5 - 12, 36));
        else if (points.Count > 0) {
            double ratio = points.Last() / 100;
            int width = Math.Max(0, frame.Width - 24);
            using (var track = new SolidBrush(Color.FromArgb(57, 67, 84)))
            using (var fill = new SolidBrush(accent)) {
                graphics.FillRectangle(track, 12, 60, width, 3);
                if (!double.IsNaN(ratio)) graphics.FillRectangle(fill, 12, 60, (float)(width * ratio), 3);
            }
        }
    }

    void DrawLine(Graphics graphics, Rectangle box)
    {
        if (box.Width < 3) return;
        var samples = points.ToArray();
        var line = new List<PointF>();
        using (var baseline = new Pen(Color.FromArgb(50, accent)))
        using (var pen = new Pen(Color.FromArgb(178, accent), 1.5f)) {
            graphics.DrawLine(baseline, box.Left, box.Bottom, box.Right, box.Bottom);
            for (int i = 0; i < samples.Length; i++) {
                if (double.IsNaN(samples[i])) {
                    if (line.Count > 1) graphics.DrawLines(pen, line.ToArray());
                    line.Clear();
                    continue;
                }
                float x = box.Right - (samples.Length - 1 - i) * box.Width / (float)(Window - 1);
                float y = box.Bottom - (float)(samples[i] / 100) * box.Height;
                line.Add(new PointF(x, y));
            }
            if (line.Count > 1) graphics.DrawLines(pen, line.ToArray());
            if (line.Count > 0) {
                var last = line[line.Count - 1];
                using (var fill = new SolidBrush(accent)) graphics.FillEllipse(fill, last.X - 2, last.Y - 2, 4, 4);
            }
        }
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { titleFont.Dispose(); valueFont.Dispose(); detailFont.Dispose(); }
        base.Dispose(disposing);
    }
}
