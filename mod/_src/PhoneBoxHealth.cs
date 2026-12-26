using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Globalization;
using Verse;
using RimWorld;

namespace PhoneBoxHealth
{
    [StaticConstructorOnStartup]
    public static class PhoneBoxHealthBootstrap
    {
        static PhoneBoxHealthBootstrap()
        {
            try
            {
                Server.Start();
                Log.Message("[PhoneBoxHealth] bootstrap ok");
                StartRimWatch();
            }
            catch (Exception e)
            {
                Log.Error("[PhoneBoxHealth] bootstrap failed: " + e);
            }
        }

        [System.Runtime.InteropServices.DllImport("kernel32.dll", SetLastError = true, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        private static extern bool CreateProcess(
            string lpApplicationName,
            string lpCommandLine,
            IntPtr lpProcessAttributes,
            IntPtr lpThreadAttributes,
            bool bInheritHandles,
            uint dwCreationFlags,
            IntPtr lpEnvironment,
            string lpCurrentDirectory,
            ref STARTUPINFO lpStartupInfo,
            out PROCESS_INFORMATION lpProcessInformation);

        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential, CharSet = System.Runtime.InteropServices.CharSet.Unicode)]
        private struct STARTUPINFO
        {
            public int cb;
            public string lpReserved;
            public string lpDesktop;
            public string lpTitle;
            public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute;
            public int dwFlags;
            public short wShowWindow;
            public short cbReserved2;
            public IntPtr lpReserved2;
            public IntPtr hStdInput, hStdOutput, hStdError;
        }

        [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
        private struct PROCESS_INFORMATION
        {
            public IntPtr hProcess;
            public IntPtr hThread;
            public int dwProcessId;
            public int dwThreadId;
        }

        private const uint CREATE_NO_WINDOW = 0x08000000;
        private const uint CREATE_UNICODE_ENVIRONMENT = 0x00000400;

        // Ищем папку scripts рядом с DLL (../scripts)
        private static string FindScriptsDir()
        {
            // 1. Через LoadedModManager
            try
            {
                var mod = LoadedModManager.RunningModsListForReading
                    .FirstOrDefault(m => m.PackageId == "narkonimi.phoneboxhealth");
                if (mod != null && !string.IsNullOrEmpty(mod.RootDir))
                {
                    string d = Path.Combine(mod.RootDir, "scripts");
                    if (Directory.Exists(d)) return d;
                }
            }
            catch { }

            // 2. Относительно DLL (Assemblies/../scripts)
            try
            {
                string dllDir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
                if (!string.IsNullOrEmpty(dllDir))
                {
                    string d = Path.GetFullPath(Path.Combine(dllDir, "..", "scripts"));
                    if (Directory.Exists(d)) return d;
                }
            }
            catch { }

            return null;
        }

        // Ищем pythonw.exe: сначала в pythonw_path.txt, потом в стандартных местах, потом в PATH
        private static string FindPythonw(string scriptsDir)
        {
            // 1. pythonw_path.txt в scripts/
            try
            {
                if (!string.IsNullOrEmpty(scriptsDir))
                {
                    string pwFile = Path.Combine(scriptsDir, "pythonw_path.txt");
                    if (File.Exists(pwFile))
                    {
                        string p = File.ReadAllText(pwFile).Trim();
                        if (!string.IsNullOrEmpty(p) && File.Exists(p)) return p;
                    }
                }
            }
            catch { }

            // 2. Стандартные места
            try
            {
                string[] dirs = new string[]
                {
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Python"),
                    Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                    Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
                    Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Python"),
                };
                foreach (string dir in dirs)
                {
                    if (string.IsNullOrEmpty(dir) || !Directory.Exists(dir)) continue;
                    try
                    {
                        foreach (string sub in Directory.GetDirectories(dir))
                        {
                            string p = Path.Combine(sub, "pythonw.exe");
                            if (File.Exists(p)) return p;
                        }
                    }
                    catch { }
                }
            }
            catch { }

            // 3. PATH
            try
            {
                string pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
                foreach (string dir in pathEnv.Split(';'))
                {
                    if (string.IsNullOrEmpty(dir)) continue;
                    string p = Path.Combine(dir.Trim(), "pythonw.exe");
                    if (File.Exists(p)) return p;
                }
            }
            catch { }

            return null;
        }

        private static void StartRimWatch()
        {
            try
            {
                string scriptsDir = FindScriptsDir();
                if (scriptsDir == null)
                {
                    Log.Warning("[PhoneBoxHealth] scripts dir not found");
                    return;
                }

                string rimWatchPath = Path.Combine(scriptsDir, "rim_watch.py");
                if (!File.Exists(rimWatchPath))
                {
                    Log.Warning("[PhoneBoxHealth] rim_watch.py not found: " + rimWatchPath);
                    return;
                }

                string pythonw = FindPythonw(scriptsDir);
                if (pythonw == null)
                {
                    Log.Warning("[PhoneBoxHealth] pythonw not found — установи Python 3.x");
                    return;
                }

                STARTUPINFO si = new STARTUPINFO();
                si.cb = System.Runtime.InteropServices.Marshal.SizeOf(typeof(STARTUPINFO));
                PROCESS_INFORMATION pi;

                string cmdLine = "\"" + pythonw + "\" \"" + rimWatchPath + "\"";

                bool ok = CreateProcess(
                    null,
                    cmdLine,
                    IntPtr.Zero,
                    IntPtr.Zero,
                    false,
                    CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
                    IntPtr.Zero,
                    null,
                    ref si,
                    out pi);

                if (!ok)
                {
                    int err = System.Runtime.InteropServices.Marshal.GetLastWin32Error();
                    Log.Error("[PhoneBoxHealth] CreateProcess failed, error=" + err);
                    return;
                }

                Log.Message("[PhoneBoxHealth] rim_watch started, pythonw=" + pythonw + ", pid=" + pi.dwProcessId);
            }
            catch (Exception e)
            {
                Log.Error("[PhoneBoxHealth] StartRimWatch failed: " + e);
            }
        }
    }

    public static class Server
    {
        public const int PORT = 229;
        private static TcpListener listener;
        private static Thread thread;
        private static volatile bool running;
        private static int started = 0;

        public static void Start()
        {
            if (Interlocked.CompareExchange(ref started, 1, 0) != 0) return;
            try
            {
                listener = new TcpListener(IPAddress.Loopback, PORT);
                listener.Start();
                running = true;
                thread = new Thread(Loop);
                thread.IsBackground = true;
                thread.Name = "PhoneBoxHealth";
                thread.Start();
                Log.Message("[PhoneBoxHealth] listening on 127.0.0.1:" + PORT);
            }
            catch (Exception e)
            {
                Log.Error("[PhoneBoxHealth] Start failed: " + e);
                started = 0;
            }
        }

        private static void Loop()
        {
            while (running)
            {
                try
                {
                    TcpClient client = listener.AcceptTcpClient();
                    ThreadPool.QueueUserWorkItem(HandleClient, client);
                }
                catch (SocketException) { if (!running) break; }
                catch (Exception e) { Log.Warning("[PhoneBoxHealth] loop: " + e.Message); }
            }
        }

        private static void HandleClient(object state)
        {
            TcpClient client = (TcpClient)state;
            try
            {
                client.ReceiveTimeout = 2000;
                client.SendTimeout = 2000;
                using (NetworkStream stream = client.GetStream())
                {
                    byte[] buffer = new byte[8192];
                    int n = stream.Read(buffer, 0, buffer.Length);
                    if (n <= 0) return;

                    string req = Encoding.UTF8.GetString(buffer, 0, n);
                    int eol = req.IndexOf("\r\n");
                    if (eol < 0) return;
                    string firstLine = req.Substring(0, eol);
                    string[] parts = firstLine.Split(' ');
                    if (parts.Length < 2) return;
                    string path = parts[1];

                    string body = Route(path);
                    byte[] bodyBytes = Encoding.UTF8.GetBytes(body);
                    string headers =
                        "HTTP/1.1 200 OK\r\n" +
                        "Content-Type: application/json; charset=utf-8\r\n" +
                        "Content-Length: " + bodyBytes.Length + "\r\n" +
                        "Connection: close\r\n" +
                        "Access-Control-Allow-Origin: *\r\n" +
                        "\r\n";
                    byte[] headerBytes = Encoding.ASCII.GetBytes(headers);
                    stream.Write(headerBytes, 0, headerBytes.Length);
                    stream.Write(bodyBytes, 0, bodyBytes.Length);
                }
            }
            catch (Exception e) { Log.Warning("[PhoneBoxHealth] client: " + e.Message); }
            finally { try { client.Close(); } catch { } }
        }

        private static string Route(string path)
        {
            int q = path.IndexOf('?');
            string endpoint = q >= 0 ? path.Substring(0, q) : path;
            string query = q >= 0 ? path.Substring(q + 1) : "";

            if (endpoint == "/health")
                return "{\"success\":true,\"ok\":\"PhoneBoxHealth v1\"}";

            if (endpoint == "/capacities")
            {
                int id = ParseIntParam(query, "id");
                if (id < 0) return "{\"success\":false,\"error\":\"bad id\"}";
                return BuildCapacities(id);
            }

            return "{\"success\":false,\"error\":\"unknown\"}";
        }

        private static int ParseIntParam(string query, string name)
        {
            if (string.IsNullOrEmpty(query)) return -1;
            foreach (string pair in query.Split('&'))
            {
                int eq = pair.IndexOf('=');
                if (eq < 0) continue;
                if (pair.Substring(0, eq) == name && int.TryParse(pair.Substring(eq + 1), out int r)) return r;
            }
            return -1;
        }

        private static string BuildCapacities(int id)
        {
            Pawn pawn = FindPawn(id);
            if (pawn == null) return "{\"success\":false,\"error\":\"pawn not found\"}";

            StringBuilder sb = new StringBuilder();
            sb.Append("{\"success\":true,\"data\":{");
            sb.Append("\"id\":").Append(pawn.thingIDNumber).Append(",");
            sb.Append("\"name\":\"").Append(Escape(pawn.LabelShort)).Append("\",");
            sb.Append("\"capacities\":{");

            string[] capNames = new string[] {
                "Consciousness", "Moving", "Manipulation", "Talking", "Eating",
                "Sight", "Hearing", "Breathing", "BloodFiltration", "BloodPumping", "Digestion"
            };

            bool first = true;
            foreach (string capName in capNames)
            {
                PawnCapacityDef def = DefDatabase<PawnCapacityDef>.GetNamed(capName, false);
                if (def == null) continue;
                float level = 0f;
                try { level = pawn.health.capacities.GetLevel(def); } catch { }
                if (!first) sb.Append(",");
                first = false;
                sb.Append("\"").Append(capName).Append("\":")
                  .Append(level.ToString("0.###", CultureInfo.InvariantCulture));
            }

            sb.Append("},");
            float pain = 0f;
            try { pain = pawn.health.hediffSet.PainTotal; } catch { }
            sb.Append("\"pain\":").Append(pain.ToString("0.###", CultureInfo.InvariantCulture));
            sb.Append("}}");
            return sb.ToString();
        }

        private static Pawn FindPawn(int id)
        {
            if (Find.Maps == null) return null;
            foreach (Map map in Find.Maps)
            {
                if (map == null || map.mapPawns == null) continue;
                try
                {
                    foreach (Pawn p in map.mapPawns.FreeColonistsAndPrisoners)
                        if (p != null && p.thingIDNumber == id) return p;
                }
                catch { }
                try
                {
                    foreach (Pawn p in map.mapPawns.AllPawnsSpawned)
                        if (p != null && p.thingIDNumber == id && p.IsColonist) return p;
                }
                catch { }
            }
            return null;
        }

        private static string Escape(string s)
        {
            if (s == null) return "";
            return s.Replace("\\", "\\\\").Replace("\"", "\\\"")
                    .Replace("\n", "\\n").Replace("\r", "\\r").Replace("\t", "\\t");
        }
    }
}
