// Membres de QwenUi.Natif : mesures du PC sans lancer de programme ni passer par WMI.
[DllImport("iphlpapi.dll")] private static extern uint GetExtendedTcpTable(IntPtr table, ref int taille, bool tri, int famille, int classe, uint reserve);
// PID du programme qui ecoute sur ce port (IPv4 puis IPv6), 0 si aucun.
public static int EcouteurPort(int port) {
    foreach (int famille in new[] { 2, 23 }) {
        int taille = 0, ligne = famille == 2 ? 24 : 56, posPort = famille == 2 ? 8 : 20, posPid = famille == 2 ? 20 : 52;
        GetExtendedTcpTable(IntPtr.Zero, ref taille, false, famille, 3, 0);
        for (int essai = 0; essai < 3 && taille > 0; essai++) {
            taille += 1024;
            IntPtr m = Marshal.AllocHGlobal(taille);
            try {
                uint code = GetExtendedTcpTable(m, ref taille, false, famille, 3, 0);
                if (code == 122) continue;   // la table a grandi entre les deux appels
                if (code != 0) break;
                int n = Marshal.ReadInt32(m);
                for (int i = 0; i < n; i++) {
                    int p = 4 + i * ligne;
                    if (((Marshal.ReadByte(m, p + posPort) << 8) | Marshal.ReadByte(m, p + posPort + 1)) == port) return Marshal.ReadInt32(m, p + posPid);
                }
                break;
            } finally { Marshal.FreeHGlobal(m); }
        }
    }
    return 0;
}

[DllImport("kernel32.dll")] private static extern bool GetSystemTimes(out long repos, out long noyau, out long utilisateur);
private static long cpuRepos, cpuTotal;
private static double cpuDernier = -1;
// Charge moyenne du processeur (0-100) depuis l'appel precedent ; -1 tant qu'il n'y a pas assez de recul.
public static double Cpu() {
    long r, k, u;
    if (!GetSystemTimes(out r, out k, out u)) return -1;
    long total = k + u, ecart = total - cpuTotal;   // le temps noyau compte deja le repos
    if (cpuTotal != 0 && ecart < 1500000L * Environment.ProcessorCount) return cpuDernier;
    if (cpuTotal != 0) cpuDernier = Math.Max(0, Math.Min(100, 100.0 * (ecart - (r - cpuRepos)) / ecart));
    cpuRepos = r; cpuTotal = total;
    return cpuDernier;
}

[StructLayout(LayoutKind.Sequential)]
private struct EtatMemoire { public uint taille, charge; public ulong total, libre, pageTotal, pageLibre, virtTotal, virtLibre, virtEtendu; }
[DllImport("kernel32.dll")] private static extern bool GlobalMemoryStatusEx(ref EtatMemoire m);
// RAM libre puis totale, en octets.
public static double[] Ram() {
    var m = new EtatMemoire { taille = 64 };
    return GlobalMemoryStatusEx(ref m) ? new double[] { m.libre, m.total } : null;
}

[StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
private struct EntreeProcessus {
    public uint taille, usage, id; public IntPtr tas; public uint module, fils, parent; public int priorite; public uint drapeaux;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string nom;
}
[DllImport("kernel32.dll")] private static extern IntPtr CreateToolhelp32Snapshot(uint quoi, uint id);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern bool Process32FirstW(IntPtr h, ref EntreeProcessus e);
[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] private static extern bool Process32NextW(IntPtr h, ref EntreeProcessus e);
[DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr h);
// "nom:pid:parent" des programmes demandes : sert a savoir si la liste a change avant une requete WMI couteuse.
public static string Programmes(string[] noms) {
    IntPtr h = CreateToolhelp32Snapshot(2, 0);
    if (h == new IntPtr(-1)) return null;
    try {
        var s = new System.Text.StringBuilder();
        var e = new EntreeProcessus(); e.taille = (uint)Marshal.SizeOf(typeof(EntreeProcessus));
        for (bool ok = Process32FirstW(h, ref e); ok; ok = Process32NextW(h, ref e))
            foreach (string n in noms)
                if (string.Equals(n, e.nom, StringComparison.OrdinalIgnoreCase)) s.Append(n).Append(':').Append(e.id).Append(':').Append(e.parent).Append(';');
        return s.ToString();
    } finally { CloseHandle(h); }
}

// NVIDIA : bibliotheque du pilote, celle que nvidia-smi utilise lui-meme.
[StructLayout(LayoutKind.Sequential)] private struct MemoireNvml { public uint version; public ulong total, reserve, libre, utilise; }
[StructLayout(LayoutKind.Sequential)] private struct ChargeNvml { public uint calcul, memoire; }
[DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] private static extern int nvmlInit_v2();
[DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] private static extern int nvmlShutdown();
[DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] private static extern int nvmlDeviceGetHandleByIndex_v2(uint i, out IntPtr carte);
[DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] private static extern int nvmlDeviceGetMemoryInfo_v2(IntPtr carte, ref MemoireNvml m);
[DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] private static extern int nvmlDeviceGetUtilizationRates(IntPtr carte, out ChargeNvml c);
[DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] private static extern int nvmlDeviceGetTemperature(IntPtr carte, int capteur, out uint degres);
private static IntPtr carteNvml = IntPtr.Zero;
// Meme ligne que nvidia-smi (utilisee, totale, calcul %, degres, libre, en Mio) ; null : pas de carte NVIDIA ou pilote trop ancien.
public static string Nvidia() {
    try {
        if (carteNvml == IntPtr.Zero) {
            if (nvmlInit_v2() != 0) return null;
            if (nvmlDeviceGetHandleByIndex_v2(0, out carteNvml) != 0) { carteNvml = IntPtr.Zero; nvmlShutdown(); return null; }
        }
        var m = new MemoireNvml(); m.version = (uint)Marshal.SizeOf(typeof(MemoireNvml)) | (2u << 24);
        if (nvmlDeviceGetMemoryInfo_v2(carteNvml, ref m) != 0) { carteNvml = IntPtr.Zero; nvmlShutdown(); return null; }   // pilote redemarre : on repart de zero
        ChargeNvml c; uint t;
        string calcul = nvmlDeviceGetUtilizationRates(carteNvml, out c) == 0 ? c.calcul.ToString() : "-";
        string degres = nvmlDeviceGetTemperature(carteNvml, 0, out t) == 0 ? t.ToString() : "-";
        return (m.utilise >> 20) + ", " + (m.total >> 20) + ", " + calcul + ", " + degres + ", " + (m.libre >> 20);
    } catch (DllNotFoundException) { return null; } catch (EntryPointNotFoundException) { return null; }
}
