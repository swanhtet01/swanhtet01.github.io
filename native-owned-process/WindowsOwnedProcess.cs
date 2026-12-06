using System;
using System.Collections;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

// A lower-level owned-process primitive, not a sandbox or an admission authority.
// It authenticates bytes against an already-authorized caller's pins only.
internal static class WindowsOwnedProcess
{
    const uint READ = 0x80000000, READ_ATTRIBUTES = 0x80, SHARE_READ = 1;
    const uint OPEN_EXISTING = 3, OPEN_REPARSE = 0x00200000, BACKUP = 0x02000000;
    const uint DIRECTORY = 0x10, REPARSE = 0x400, WAIT_OBJECT_0 = 0, WAIT_TIMEOUT = 258;
    const uint SUSPENDED = 4, NO_WINDOW = 0x08000000, UNICODE_ENV = 0x400, EXTENDED = 0x80000;
    const uint KILL_ON_CLOSE = 0x2000, INHERIT = 1, USE_STD = 0x100, USE_SHOW = 1;
    static readonly IntPtr INVALID = new IntPtr(-1);
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 4 * 1024 * 1024, RecursionLimit = 32 };

    [StructLayout(LayoutKind.Sequential)] struct SECURITY_ATTRIBUTES { public int length; public IntPtr descriptor; [MarshalAs(UnmanagedType.Bool)] public bool inherit; }
    [StructLayout(LayoutKind.Sequential)] struct FILETIME { public uint low, high; }
    [StructLayout(LayoutKind.Sequential)] struct FILE_INFORMATION { public uint attributes; public FILETIME creation, access, write; public uint volume, sizeHigh, sizeLow, links, indexHigh, indexLow; }
    [StructLayout(LayoutKind.Sequential)] struct BASIC_LIMIT { public long processTime, jobTime; public uint flags; public UIntPtr minWorkingSet, maxWorkingSet; public uint activeLimit; public UIntPtr affinity; public uint priority, scheduling; }
    [StructLayout(LayoutKind.Sequential)] struct IO_COUNTERS { public ulong readOps, writeOps, otherOps, readBytes, writeBytes, otherBytes; }
    [StructLayout(LayoutKind.Sequential)] struct EXTENDED_LIMIT { public BASIC_LIMIT basic; public IO_COUNTERS io; public UIntPtr processMemory, jobMemory, peakProcessMemory, peakJobMemory; }
    [StructLayout(LayoutKind.Sequential)] struct ACCOUNTING { public long userTime, kernelTime, thisUser, thisKernel; public uint pageFaults, total, active, terminated; }
    [StructLayout(LayoutKind.Sequential)] struct STARTUP_INFO { public uint cb; public IntPtr reserved, desktop, title; public uint x, y, xSize, ySize, xChars, yChars, fill, flags; public ushort show, reservedBytes; public IntPtr reserved2, input, output, error; }
    [StructLayout(LayoutKind.Sequential)] struct STARTUP_EX { public STARTUP_INFO startup; public IntPtr attributes; }
    [StructLayout(LayoutKind.Sequential)] struct PROCESS_INFORMATION { public IntPtr process, thread; public uint processId, threadId; }

    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern IntPtr CreateFileW(string name, uint access, uint share, ref SECURITY_ATTRIBUTES security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool GetFileInformationByHandle(IntPtr handle, out FILE_INFORMATION info);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint GetFileType(IntPtr handle);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern uint GetFinalPathNameByHandleW(IntPtr handle, StringBuilder path, uint size, uint flags);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern uint GetDriveTypeW(string root);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern IntPtr CreateJobObjectW(IntPtr security, string name);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool SetInformationJobObject(IntPtr job, int kind, ref EXTENDED_LIMIT info, uint size);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool QueryInformationJobObject(IntPtr job, int kind, out ACCOUNTING info, uint size, IntPtr length);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool IsProcessInJob(IntPtr process, IntPtr job, [MarshalAs(UnmanagedType.Bool)] out bool inside);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool TerminateJobObject(IntPtr job, uint code);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool TerminateProcess(IntPtr process, uint code);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool QueryFullProcessImageNameW(IntPtr process, uint flags, StringBuilder name, ref uint size);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool CreatePipe(out IntPtr read, out IntPtr write, ref SECURITY_ATTRIBUTES security, uint size);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool SetHandleInformation(IntPtr handle, uint mask, uint flags);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, uint flags, ref IntPtr size);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr attribute, IntPtr value, IntPtr size, IntPtr previous, IntPtr returned);
    [DllImport("kernel32.dll")] static extern void DeleteProcThreadAttributeList(IntPtr list);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool CreateProcessW(string application, StringBuilder commandLine, IntPtr processSecurity, IntPtr threadSecurity, [MarshalAs(UnmanagedType.Bool)] bool inherit, uint flags, IntPtr environment, string directory, ref STARTUP_EX startup, out PROCESS_INFORMATION process);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool ReadFile(IntPtr handle, byte[] bytes, uint requested, out uint read, IntPtr overlapped);

    sealed class ProtocolError : Exception { public ProtocolError(string code) : base(code) {} }
    static void Require(bool condition, string code) { if (!condition) throw new ProtocolError(code); }
    static void Win(bool success, string code) { if (!success) throw new ProtocolError(code + "_win32_" + Marshal.GetLastWin32Error()); }
    static bool Valid(IntPtr h) { return h != IntPtr.Zero && h != INVALID; }
    static void Close(ref IntPtr h) { if (Valid(h)) { CloseHandle(h); h = IntPtr.Zero; } }
    static string Hash(byte[] bytes) { using (var hash = SHA256.Create()) return BitConverter.ToString(hash.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant(); }
    static Dictionary<string, object> Map(object value) { var result = value as Dictionary<string, object>; Require(result != null, "request_object_invalid"); return result; }
    static void Keys(Dictionary<string, object> map, params string[] expected) { Require(map.Count == expected.Length, "request_keys_invalid"); foreach (string key in expected) Require(map.ContainsKey(key), "request_keys_invalid"); }
    static string Text(object value, int maximum) { var result = value as string; Require(result != null && result.Length <= maximum && result.IndexOf('\0') < 0, "request_string_invalid"); return result; }
    static long Number(object value, long minimum, long maximum) { Require(value is int || value is long, "request_integer_invalid"); long n = Convert.ToInt64(value); Require(n >= minimum && n <= maximum, "request_integer_invalid"); return n; }
    static IList List(object value, int maximum) { var result = value as IList; Require(result != null && result.Count <= maximum, "request_array_invalid"); return result; }
    static string CanonicalPath(string raw)
    {
        Require(raw != null && Regex.IsMatch(raw, @"^[A-Za-z]:\\") && raw.IndexOf('/') < 0 && raw.Length <= 240, "path_not_local_canonical");
        foreach (char c in raw) Require(c >= 32 && c != 127, "path_control_character");
        Require(raw.IndexOf(':', 2) < 0, "path_alternate_stream");
        string full = Path.GetFullPath(raw);
        Require(String.Equals(full, raw, StringComparison.OrdinalIgnoreCase), "path_not_canonical");
        string tail = raw.Substring(3);
        if (tail.EndsWith("\\", StringComparison.Ordinal)) tail = tail.Substring(0, tail.Length - 1);
        foreach (string part in tail.Split('\\')) {
            if (tail.Length == 0) break;
            Require(part.Length > 0 && part != "." && part != ".." && !part.EndsWith(".") && !part.EndsWith(" "), "path_segment_invalid");
            Require(!Regex.IsMatch(part, @"^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)", RegexOptions.IgnoreCase), "path_device_segment");
        }
        Require(GetDriveTypeW(Path.GetPathRoot(full)) == 3, "path_not_fixed_local_drive");
        return full.TrimEnd('\\').Length == 2 ? full.Substring(0,3) : full.TrimEnd('\\');
    }
    sealed class Binding { public string path, sha256; public long bytes; }
    static Binding ParseBinding(object value)
    {
        var map = Map(value); Keys(map, "path", "bytes", "sha256");
        string hash = Text(map["sha256"], 64);
        Require(Regex.IsMatch(hash, "^[0-9a-f]{64}$"), "binding_digest_invalid");
        return new Binding { path = CanonicalPath(Text(map["path"], 240)), sha256 = hash, bytes = Number(map["bytes"], 1, 1073741824) };
    }
    sealed class Request
    {
        public string nonce, directory; public Binding image; public List<Binding> bindings = new List<Binding>();
        public List<string> arguments = new List<string>(); public SortedDictionary<string,string> environment = new SortedDictionary<string,string>(StringComparer.OrdinalIgnoreCase);
        public int timeout, outputLimit;
        public static Request Parse(string json)
        {
            var map = Map(Json.DeserializeObject(json));
            Keys(map, "contract", "nonce", "image", "sourceBindings", "arguments", "workingDirectory", "environment", "timeoutMs", "maxOutputBytes");
            Require(Text(map["contract"], 64) == "supermega.windows.owned_process.request.v1", "request_contract_invalid");
            var request = new Request();
            request.nonce = Text(map["nonce"], 32); Require(Regex.IsMatch(request.nonce, "^[0-9a-f]{32}$"), "request_nonce_invalid");
            request.image = ParseBinding(map["image"]); Require(request.image.path.EndsWith(".exe", StringComparison.OrdinalIgnoreCase), "image_extension_invalid");
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase); seen.Add(request.image.path);
            foreach (object item in List(map["sourceBindings"], 256)) { Binding b = ParseBinding(item); Require(seen.Add(b.path), "duplicate_binding"); request.bindings.Add(b); }
            foreach (object item in List(map["arguments"], 128)) request.arguments.Add(Text(item, 4096));
            request.directory = CanonicalPath(Text(map["workingDirectory"], 240));
            var env = Map(map["environment"]); Require(env.Count <= 64, "environment_too_large");
            int envChars = 1;
            foreach (var item in env) {
                Require(Regex.IsMatch(item.Key, "^[A-Za-z_][A-Za-z0-9_]{0,63}$"), "environment_key_invalid");
                string val = Text(item.Value, 4096); Require(!request.environment.ContainsKey(item.Key), "environment_duplicate_key");
                request.environment.Add(item.Key, val); envChars += item.Key.Length + val.Length + 2;
            }
            Require(envChars <= 32767, "environment_too_large");
            Require(request.environment.ContainsKey("SystemRoot") && request.environment.ContainsKey("WINDIR"), "environment_systemroot_required");
            request.timeout = (int)Number(map["timeoutMs"], 1, 2400000);
            request.outputLimit = (int)Number(map["maxOutputBytes"], 1, 1048576);
            return request;
        }
    }
    sealed class HeldPath : IDisposable
    {
        internal readonly string path; internal IntPtr handle; readonly FILE_INFORMATION identity; readonly bool directory;
        internal HeldPath(string input, bool isDirectory)
        {
            path = input; directory = isDirectory;
            handle = CreateFileW(path, isDirectory ? READ_ATTRIBUTES : READ, SHARE_READ, IntPtr.Zero, OPEN_EXISTING, OPEN_REPARSE | (isDirectory ? BACKUP : 0), IntPtr.Zero);
            if (!Valid(handle)) throw new ProtocolError("binding_open_win32_" + Marshal.GetLastWin32Error());
            try { Win(GetFileInformationByHandle(handle, out identity), "binding_stat"); ValidateKind(identity); Require(FinalName(handle) == path.TrimEnd('\\').ToUpperInvariant(), "binding_final_path_mismatch"); }
            catch { Dispose(); throw; }
        }
        static string FinalName(IntPtr handle)
        {
            var result = new StringBuilder(32768); uint length = GetFinalPathNameByHandleW(handle, result, (uint)result.Capacity, 0);
            Require(length > 0 && length < result.Capacity, "binding_final_path_failed");
            string name = result.ToString(); Require(name.StartsWith(@"\\?\", StringComparison.Ordinal), "binding_final_path_invalid");
            return name.Substring(4).TrimEnd('\\').ToUpperInvariant();
        }
        void ValidateKind(FILE_INFORMATION info)
        {
            Require((info.attributes & REPARSE) == 0 && ((info.attributes & DIRECTORY) != 0) == directory, "binding_reparse_or_kind_invalid");
            Require(GetFileType(handle) == 1, "binding_not_disk");
        }
        static bool Same(FILE_INFORMATION a, FILE_INFORMATION b, bool directory) { return a.volume == b.volume && a.indexHigh == b.indexHigh && a.indexLow == b.indexLow && a.attributes == b.attributes && (directory || (a.sizeHigh == b.sizeHigh && a.sizeLow == b.sizeLow && a.write.high == b.write.high && a.write.low == b.write.low)); }
        internal void Recheck()
        {
            FILE_INFORMATION now; Win(GetFileInformationByHandle(handle, out now), "binding_recheck"); ValidateKind(now);
            Require(Same(identity, now, directory), "binding_handle_identity_changed");
            Require(FinalName(handle) == path.TrimEnd('\\').ToUpperInvariant(), "binding_final_path_changed");
            IntPtr again = CreateFileW(path, directory ? READ_ATTRIBUTES : READ, SHARE_READ, IntPtr.Zero, OPEN_EXISTING, OPEN_REPARSE | (directory ? BACKUP : 0), IntPtr.Zero);
            try { Require(Valid(again), "binding_path_reopen_failed"); FILE_INFORMATION reopened; Win(GetFileInformationByHandle(again, out reopened), "binding_path_recheck"); Require(Same(identity, reopened, directory), "binding_path_identity_changed"); }
            finally { Close(ref again); }
        }
        internal void VerifyBytes(Binding binding, Action guard)
        {
            Require(!directory && (((long)identity.sizeHigh << 32) | identity.sizeLow) == binding.bytes, "binding_size_mismatch");
            string hash;
            using (var wrapper = new SafeFileHandle(handle, false))
            using (var stream = new FileStream(wrapper, FileAccess.Read, 65536, false))
            using (var hasher = SHA256.Create()) {
                stream.Position = 0; var buffer = new byte[65536]; int read; long seen = 0;
                for (;;) { guard(); read = stream.Read(buffer, 0, buffer.Length); if (read == 0) break; seen += read; Require(seen <= binding.bytes, "binding_size_changed"); hasher.TransformBlock(buffer, 0, read, buffer, 0); }
                Require(seen == binding.bytes, "binding_size_changed"); hasher.TransformFinalBlock(new byte[0], 0, 0); hash = BitConverter.ToString(hasher.Hash).Replace("-", "").ToLowerInvariant();
            }
            Require(hash == binding.sha256, "binding_digest_mismatch"); Recheck();
        }
        public void Dispose() { Close(ref handle); }
    }
    sealed class Bindings : IDisposable
    {
        readonly Action guard; internal Bindings(Action check) { guard = check; }
        readonly List<HeldPath> held = new List<HeldPath>(); readonly HashSet<string> directories = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        internal HeldPath image;
        internal void HoldDirectory(string directory)
        {
            string drive = Path.GetPathRoot(directory); string current = drive;
            HoldOneDirectory(current);
            foreach (string part in directory.Substring(drive.Length).Split('\\')) { if (part.Length == 0) continue; current = Path.Combine(current, part); HoldOneDirectory(current); }
        }
        void HoldOneDirectory(string directory) { guard(); if (directories.Add(directory)) held.Add(new HeldPath(directory, true)); }
        internal void HoldBinding(Binding binding, bool isImage)
        {
            HoldDirectory(Path.GetDirectoryName(binding.path));
            var file = new HeldPath(binding.path, false); held.Add(file); file.VerifyBytes(binding, guard); if (isImage) image = file;
        }
        internal void Recheck() { foreach (HeldPath item in held) item.Recheck(); }
        public void Dispose() { for (int i = held.Count - 1; i >= 0; --i) held[i].Dispose(); }
    }
    internal static string Quote(string argument)
    {
        // Microsoft CRT argv rules; no command interpreter is involved.
        var text = new StringBuilder("\""); int slashes = 0;
        foreach (char c in argument) {
            if (c == '\\') { ++slashes; continue; }
            if (c == '"') { text.Append('\\', slashes * 2 + 1); text.Append(c); slashes = 0; continue; }
            text.Append('\\', slashes); slashes = 0; text.Append(c);
        }
        text.Append('\\', slashes * 2); text.Append('"'); return text.ToString();
    }
    sealed class Captures
    {
        internal readonly object sync = new object(); internal readonly MemoryStream stdout = new MemoryStream(), stderr = new MemoryStream();
        internal volatile bool overflow; internal volatile string error; readonly int maximum; long bytes;
        internal Captures(int limit) { maximum = limit; }
        internal void Read(IntPtr handle, bool isError)
        {
            try {
                byte[] buffer = new byte[4096]; uint read;
                while (true) {
                    if (!ReadFile(handle, buffer, (uint)buffer.Length, out read, IntPtr.Zero)) { int code = Marshal.GetLastWin32Error(); if (code == 109) break; throw new ProtocolError("pipe_read_win32_" + code); }
                    if (read == 0) break;
                    lock (sync) {
                        int keep = (int)Math.Min((long)read, Math.Max(0, maximum - bytes));
                        if (keep > 0) (isError ? stderr : stdout).Write(buffer, 0, keep);
                        bytes += read; if (bytes > maximum) overflow = true;
                    }
                }
            } catch (Exception ex) { lock (sync) error = ex is ProtocolError ? ex.Message : "pipe_read_failed"; }
        }
    }
    sealed class Cancellation { internal volatile bool value; }
    sealed class Result
    {
        public string contract = "supermega.windows.owned_process.result.v1", nonce, status = "failed", failure;
        public bool creationTimeJobAssociation, assignedBeforeResume, imageAndPathsHeld, bindingsRecheckedAfterRun, cleanupProven, pipesDrained;
        public int sourceBindingCount; public uint? ownedProcessId, exitCode, activeProcessesAfterCleanup;
        public string stdoutBase64, stderrBase64, stdoutSha256, stderrSha256; public int stdoutBytes, stderrBytes;
        public long elapsedMs; public long? workloadElapsedMs;
        public bool publisherAuthenticated = false, collectorComplete = false, fullDescendantAbsence = false, authorityGranted = false, promotionEligible = false;
    }
    static bool JoinStarted(Thread thread, bool started, int timeout)
    {
        if (!started || thread == null) return true;
        try { return thread.Join(timeout); } catch { return false; }
    }
    static uint Active(IntPtr job) { ACCOUNTING info; Win(QueryInformationJobObject(job, 1, out info, (uint)Marshal.SizeOf(typeof(ACCOUNTING)), IntPtr.Zero), "job_accounting"); return info.active; }
    static string ReadLineBounded(int maximum)
    {
        var value = new StringBuilder();
        for (;;) { int c = Console.In.Read(); Require(c >= 0, "protocol_input_closed"); if (c == '\n') return value.ToString().TrimEnd('\r'); Require(value.Length < maximum, "protocol_input_too_large"); value.Append((char)c); }
    }
    static Result Run(Request request)
    {
        var result = new Result { nonce = request.nonce, sourceBindingCount = request.bindings.Count };
        var timer = Stopwatch.StartNew();
        IntPtr job = IntPtr.Zero, outRead = IntPtr.Zero, outWrite = IntPtr.Zero, errRead = IntPtr.Zero, errWrite = IntPtr.Zero, input = IntPtr.Zero;
        IntPtr attributes = IntPtr.Zero, handleList = IntPtr.Zero, jobList = IntPtr.Zero, environment = IntPtr.Zero;
        PROCESS_INFORMATION child = new PROCESS_INFORMATION(); bool attributeInitialized = false, created = false, outStarted = false, errStarted = false;
        var cancellation = new Cancellation();
        Action guard = delegate() { if (cancellation.value) throw new ProtocolError("owned_process_cancelled"); if (timer.ElapsedMilliseconds >= request.timeout) throw new ProtocolError("owned_process_deadline"); };
        var bindings = new Bindings(guard); var captures = new Captures(request.outputLimit); Thread outThread = null, errThread = null;
        try {
            var cancelThread = new Thread(delegate() { try { string line = ReadLineBounded(64); cancellation.value = line == "cancel:" + request.nonce; if (!cancellation.value) cancellation.value = true; } catch { cancellation.value = true; } });
            cancelThread.IsBackground = true; cancelThread.Start();
            guard();
            bindings.HoldDirectory(request.directory); bindings.HoldBinding(request.image, true);
            foreach (Binding binding in request.bindings) bindings.HoldBinding(binding, false);
            bindings.Recheck(); result.imageAndPathsHeld = true;
            job = CreateJobObjectW(IntPtr.Zero, null); Require(Valid(job), "job_create_failed");
            EXTENDED_LIMIT limit = new EXTENDED_LIMIT(); limit.basic.flags = KILL_ON_CLOSE;
            Win(SetInformationJobObject(job, 9, ref limit, (uint)Marshal.SizeOf(typeof(EXTENDED_LIMIT))), "job_limit");
            SECURITY_ATTRIBUTES security = new SECURITY_ATTRIBUTES { length = Marshal.SizeOf(typeof(SECURITY_ATTRIBUTES)), inherit = true };
            Win(CreatePipe(out outRead, out outWrite, ref security, 0), "stdout_pipe");
            Win(CreatePipe(out errRead, out errWrite, ref security, 0), "stderr_pipe");
            Win(SetHandleInformation(outRead, INHERIT, 0), "stdout_read_noinherit");
            Win(SetHandleInformation(errRead, INHERIT, 0), "stderr_read_noinherit");
            input = CreateFileW("NUL", READ, 3, ref security, OPEN_EXISTING, 0, IntPtr.Zero); Require(Valid(input), "stdin_nul_open_failed");
            IntPtr attributeBytes = IntPtr.Zero;
            bool first = InitializeProcThreadAttributeList(IntPtr.Zero, 2, 0, ref attributeBytes);
            Require(!first && Marshal.GetLastWin32Error() == 122 && attributeBytes.ToInt64() > 0 && attributeBytes.ToInt64() <= 1048576, "attribute_size_invalid");
            attributes = Marshal.AllocHGlobal(attributeBytes);
            Win(InitializeProcThreadAttributeList(attributes, 2, 0, ref attributeBytes), "attribute_init"); attributeInitialized = true;
            handleList = Marshal.AllocHGlobal(IntPtr.Size * 3);
            Marshal.WriteIntPtr(handleList, 0, input); Marshal.WriteIntPtr(handleList, IntPtr.Size, outWrite); Marshal.WriteIntPtr(handleList, IntPtr.Size * 2, errWrite);
            Win(UpdateProcThreadAttribute(attributes, 0, new IntPtr(0x20002), handleList, new IntPtr(IntPtr.Size * 3), IntPtr.Zero, IntPtr.Zero), "attribute_handles");
            jobList = Marshal.AllocHGlobal(IntPtr.Size); Marshal.WriteIntPtr(jobList, job);
            // Windows 10+/Server 2016+: creation-time association. Do not
            // fall back to the create-then-assign orphan window on old systems.
            Win(UpdateProcThreadAttribute(attributes, 0, new IntPtr(0x2000d), jobList, new IntPtr(IntPtr.Size), IntPtr.Zero, IntPtr.Zero), "attribute_job_list");
            var startup = new STARTUP_EX(); startup.startup.cb = (uint)Marshal.SizeOf(typeof(STARTUP_EX)); startup.startup.flags = USE_STD | USE_SHOW; startup.startup.show = 0;
            startup.startup.input = input; startup.startup.output = outWrite; startup.startup.error = errWrite; startup.attributes = attributes;
            var command = new StringBuilder(Quote(request.image.path)); foreach (string arg in request.arguments) command.Append(' ').Append(Quote(arg)); Require(command.Length < 32767, "command_line_too_large");
            var env = new StringBuilder(); foreach (var entry in request.environment) env.Append(entry.Key).Append('=').Append(entry.Value).Append('\0'); env.Append('\0');
            environment = Marshal.StringToHGlobalUni(env.ToString());
            guard();
            Win(CreateProcessW(request.image.path, command, IntPtr.Zero, IntPtr.Zero, true, SUSPENDED | NO_WINDOW | UNICODE_ENV | EXTENDED, environment, request.directory, ref startup, out child), "process_create");
            created = true; result.ownedProcessId = child.processId;
            // Job association is supplied to CreateProcessW itself. This is
            // not a claim about transactional rollback if the caller dies.
            bool inJob; Win(IsProcessInJob(child.process, job, out inJob), "process_job_membership"); Require(inJob, "process_not_in_owned_job"); result.creationTimeJobAssociation = true;
            var childImage = new StringBuilder(32768); uint imageSize = (uint)childImage.Capacity;
            Win(QueryFullProcessImageNameW(child.process, 0, childImage, ref imageSize), "process_image_query");
            Require(String.Equals(CanonicalPath(childImage.ToString()), request.image.path, StringComparison.OrdinalIgnoreCase), "suspended_image_path_mismatch");
            bindings.Recheck();
            Close(ref outWrite); Close(ref errWrite); Close(ref input);
            outThread = new Thread(delegate() { captures.Read(outRead, false); }); outThread.IsBackground = true;
            errThread = new Thread(delegate() { captures.Read(errRead, true); }); errThread.IsBackground = true;
            outThread.Start(); outStarted = true; errThread.Start(); errStarted = true;
            guard();
            Require(ResumeThread(child.thread) == 1, "process_resume_failed"); result.assignedBeforeResume = true;
            for (;;) {
                guard();
                if (captures.overflow) throw new ProtocolError("owned_output_limit_exceeded");
                if (captures.error != null) throw new ProtocolError(captures.error);
                uint state = WaitForSingleObject(child.process, 0); Require(state == WAIT_OBJECT_0 || state == WAIT_TIMEOUT, "process_wait_failed");
                bool finished = state == WAIT_OBJECT_0 && Active(job) == 0; guard();
                if (finished) break;
                Thread.Sleep(10);
            }
            result.workloadElapsedMs = timer.ElapsedMilliseconds;
            uint exit; Win(GetExitCodeProcess(child.process, out exit), "process_exit_query"); result.exitCode = exit;
            Require(exit == 0, "owned_process_exit_nonzero");
        }
        catch (Exception ex) { result.failure = ex is ProtocolError ? ex.Message : "owned_process_internal_error"; }
        finally {
            var cleanup = Stopwatch.StartNew();
            try {
                try {
                    if (created) {
                        uint active = Active(job);
                        if (active > 0) TerminateJobObject(job, 1);
                        // A failed terminate can race an already-exited target.
                        // Always wait/query rather than throwing before proof.
                        while (Active(job) != 0 && cleanup.ElapsedMilliseconds < 5000) Thread.Sleep(10);
                        bool rootStopped = WaitForSingleObject(child.process, 0) == WAIT_OBJECT_0;
                        if (!rootStopped) {
                            // Defensive fallback uses only our returned process
                            // handle, never a PID lookup. It is not a PASS unless
                            // the subsequent wait and job accounting both agree.
                            TerminateProcess(child.process, 1);
                            uint remaining = (uint)Math.Max(0, 5000 - cleanup.ElapsedMilliseconds);
                            rootStopped = WaitForSingleObject(child.process, remaining) == WAIT_OBJECT_0;
                        }
                        result.activeProcessesAfterCleanup = Active(job);
                        result.cleanupProven = rootStopped && result.activeProcessesAfterCleanup == 0;
                    } else {
                        result.activeProcessesAfterCleanup = Valid(job) ? (uint?)Active(job) : null;
                        result.cleanupProven = !Valid(job) || result.activeProcessesAfterCleanup == 0;
                    }
                } catch { result.cleanupProven = false; }
                Close(ref outWrite); Close(ref errWrite); Close(ref input);
                bool outDone = JoinStarted(outThread, outStarted, (int)Math.Max(0, 5000 - cleanup.ElapsedMilliseconds));
                bool errDone = JoinStarted(errThread, errStarted, (int)Math.Max(0, 5000 - cleanup.ElapsedMilliseconds));
                result.pipesDrained = created && outStarted && errStarted && outDone && errDone && captures.error == null;
                if (outDone && errDone) {
                    byte[] stdout = captures.stdout.ToArray(), stderr = captures.stderr.ToArray();
                    result.stdoutBase64 = Convert.ToBase64String(stdout); result.stderrBase64 = Convert.ToBase64String(stderr);
                    result.stdoutSha256 = Hash(stdout); result.stderrSha256 = Hash(stderr); result.stdoutBytes = stdout.Length; result.stderrBytes = stderr.Length;
                }
                if (captures.overflow && result.failure == null) result.failure = "owned_output_limit_exceeded";
                if (!result.cleanupProven && result.failure == null) result.failure = "owned_cleanup_unproven";
                if (!result.pipesDrained && result.failure == null) result.failure = "owned_pipe_drain_unproven";
                try { bindings.Recheck(); result.bindingsRecheckedAfterRun = result.imageAndPathsHeld; }
                catch { result.bindingsRecheckedAfterRun = false; if (result.failure == null) result.failure = "owned_final_binding_failed"; }
            } catch {
                result.cleanupProven = false; result.pipesDrained = false;
                if (result.failure == null) result.failure = "owned_cleanup_exception";
            } finally {
                // Resource release cannot be skipped by a failed/unstarted join.
                Close(ref outWrite); Close(ref errWrite); Close(ref input);
                Close(ref outRead); Close(ref errRead); Close(ref child.thread); Close(ref child.process);
                Close(ref job);
                try { if (attributeInitialized) DeleteProcThreadAttributeList(attributes); }
                finally {
                    if (attributes != IntPtr.Zero) Marshal.FreeHGlobal(attributes);
                    if (handleList != IntPtr.Zero) Marshal.FreeHGlobal(handleList);
                    if (jobList != IntPtr.Zero) Marshal.FreeHGlobal(jobList);
                    if (environment != IntPtr.Zero) Marshal.FreeHGlobal(environment);
                    bindings.Dispose(); result.elapsedMs = timer.ElapsedMilliseconds;
                }
            }
        }
        if (result.failure == null && (!result.workloadElapsedMs.HasValue || result.workloadElapsedMs.Value >= request.timeout)) result.failure = "owned_process_deadline";
        if (result.failure == null && result.cleanupProven && result.pipesDrained && result.bindingsRecheckedAfterRun) result.status = "completed";
        return result;
    }
    public static int Main(string[] args)
    {
        Console.InputEncoding = new UTF8Encoding(false, true); Console.OutputEncoding = new UTF8Encoding(false, true);
        Result result;
        try { Require(args.Length == 0, "protocol_arguments_invalid"); var request = Request.Parse(ReadLineBounded(65536)); result = Run(request); }
        catch (Exception ex) { result = new Result { failure = ex is ProtocolError ? ex.Message : "protocol_invalid" }; }
        Console.Out.WriteLine(Json.Serialize(result));
        return result.status == "completed" ? 0 : 1;
    }
}
