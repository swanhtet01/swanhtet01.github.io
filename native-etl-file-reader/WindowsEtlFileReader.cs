using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Web.Script.Serialization;
using Microsoft.Win32.SafeHandles;

// File-only, count-only ETL reader. It neither starts nor stops any trace session.
// No process/module/import closure, host isolation, publisher trust or authority
// is inferred from a successfully drained file. Run in a bounded owned process.
internal static class WindowsEtlFileReader
{
    const uint READ = 0x80000000, READ_ATTRIBUTES = 0x80, SHARE_READ = 1;
    const uint OPEN_EXISTING = 3, OPEN_REPARSE = 0x00200000, BACKUP = 0x02000000;
    const uint DIRECTORY = 0x10, REPARSE = 0x400;
    static readonly IntPtr INVALID = new IntPtr(-1);
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 8192, RecursionLimit = 8 };
    [StructLayout(LayoutKind.Sequential)] struct FILETIME { public uint low, high; }
    [StructLayout(LayoutKind.Sequential)] struct FILE_INFORMATION { public uint attributes; public FILETIME creation, access, write; public uint volume, sizeHigh, sizeLow, links, indexHigh, indexLow; }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool GetFileInformationByHandle(IntPtr handle, out FILE_INFORMATION info);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint GetFileType(IntPtr handle);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern uint GetFinalPathNameByHandleW(IntPtr handle, StringBuilder path, uint size, uint flags);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern uint GetDriveTypeW(string root);

    // Explicit x64 Windows SDK layouts. This program rejects all other ABIs.
    // TRACE_LOGFILE_HEADER's union at 40 exposes StartBuffers/PointerSize/
    // EventsLost/CpuSpeedInMHz. EVENT_TRACE_LOGFILE.EventsLost is NOT USED.
    [StructLayout(LayoutKind.Explicit, Size=280)] struct TRACE_HEADER {
        [FieldOffset(0)] public uint BufferSize;
        [FieldOffset(16)] public long EndTime;
        [FieldOffset(32)] public uint LogFileMode;
        [FieldOffset(36)] public uint BuffersWritten;
        [FieldOffset(44)] public uint PointerSize;
        [FieldOffset(48)] public uint EventsLost;
        [FieldOffset(264)] public long StartTime;
        [FieldOffset(276)] public uint BuffersLost;
    }
    [StructLayout(LayoutKind.Explicit, Size=448)] struct TRACE_LOGFILE {
        [FieldOffset(0)] public IntPtr LogFileName;
        [FieldOffset(8)] public IntPtr LoggerName;
        [FieldOffset(24)] public uint BuffersRead;
        [FieldOffset(28)] public uint ProcessTraceMode;
        [FieldOffset(120)] public TRACE_HEADER Header;
        [FieldOffset(400)] public IntPtr BufferCallback;
        [FieldOffset(408)] public uint BufferSize;
        [FieldOffset(412)] public uint Filled;
        [FieldOffset(424)] public IntPtr EventRecordCallback;
        [FieldOffset(432)] public uint IsKernelTrace;
        [FieldOffset(440)] public IntPtr Context;
    }
    [UnmanagedFunctionPointer(CallingConvention.Winapi)] delegate uint BufferDelegate(IntPtr logfile);
    [UnmanagedFunctionPointer(CallingConvention.Winapi)] delegate void RecordDelegate(IntPtr record);
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] static extern ulong OpenTraceW(ref TRACE_LOGFILE logfile);
    [DllImport("advapi32.dll", ExactSpelling=true)] static extern uint ProcessTrace([In] ulong[] handles, uint count, IntPtr startTime, IntPtr endTime);
    [DllImport("advapi32.dll", ExactSpelling=true)] static extern uint CloseTrace(ulong handle);

    sealed class ProtocolError : Exception { public ProtocolError(string code) : base(code) {} }
    static void Require(bool condition, string code) { if (!condition) throw new ProtocolError(code); }
    static void Win(bool success, string code) { if (!success) throw new ProtocolError(code + "_win32_" + Marshal.GetLastWin32Error()); }
    static bool Valid(IntPtr handle) { return handle != IntPtr.Zero && handle != INVALID; }
    static void Close(ref IntPtr handle) { if (Valid(handle)) { CloseHandle(handle); handle = IntPtr.Zero; } }
    static Dictionary<string,object> Map(object value) { var map = value as Dictionary<string,object>; Require(map != null, "request_object_invalid"); return map; }
    static void Keys(Dictionary<string,object> map, params string[] keys) { Require(map.Count == keys.Length, "request_keys_invalid"); foreach (string key in keys) Require(map.ContainsKey(key), "request_keys_invalid"); }
    static string Text(object value, int maximum) { var text = value as string; Require(text != null && text.Length <= maximum && text.IndexOf('\0') < 0, "request_string_invalid"); return text; }
    static long Number(object value, long minimum, long maximum) { Require(value is int || value is long, "request_integer_invalid"); long number = Convert.ToInt64(value); Require(number >= minimum && number <= maximum, "request_integer_invalid"); return number; }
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
        return new Binding { path = CanonicalPath(Text(map["path"], 240)), sha256 = hash, bytes = Number(map["bytes"], 1, 268435456) };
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

    sealed class Request {
        public Binding trace; public string nonce; public int timeout;
        public static Request Parse(string input) {
            var map = Map(Json.DeserializeObject(input));
            Keys(map, "contract", "nonce", "trace", "timeoutMs");
            Require(Text(map["contract"], 64) == "supermega.windows.etl_file_reader.request.v1", "request_contract_invalid");
            var result = new Request { trace = ParseBinding(map["trace"]), nonce = Text(map["nonce"], 36), timeout = (int)Number(map["timeoutMs"], 1, 120000) };
            Require(Regex.IsMatch(result.nonce, "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"), "request_nonce_invalid");
            Require(result.trace.path.EndsWith(".etl", StringComparison.OrdinalIgnoreCase), "trace_extension_invalid");
            return result;
        }
    }
    sealed class Result {
        public string contract = "supermega.windows-etl-file-probe.v1", nonce, status = "failed", failure;
        public bool authoritative = false, promotionEligible = false, collectorComplete = false, sessionControlInvoked = false;
        public bool headerRead, headerFinalized, processTraceReturnedSuccess, closeTraceReturnedSuccess, bufferCountsEqual;
        public bool traceBytesHeld, bindingsRecheckedAfterRun, callbackFailure;
        public uint? processTraceStatus, closeTraceStatus;
        public uint eventsLost, buffersLost, buffersRead, buffersWritten, headerLogFileMode, tracePointerSize;
        public long recordCallbacks, bufferCallbacks, traceBytes, elapsedMs;
        public string traceSha256;
    }
    sealed class Counts {
        internal readonly Result result; readonly Action guard; readonly TRACE_HEADER initial;
        internal Counts(Result target, TRACE_HEADER header, Action check) { result = target; initial = header; guard = check; }
        internal void Record(IntPtr pointer) {
            // No payload/path/command line/customer data is dereferenced or retained.
            try { guard(); Require(pointer != IntPtr.Zero, "event_pointer_missing"); Require(result.recordCallbacks < 20000000, "event_limit"); ++result.recordCallbacks; }
            catch { result.callbackFailure = true; }
        }
        internal uint Buffer(IntPtr pointer) {
            // Nothing may throw through the unmanaged callback boundary.
            try {
                guard(); Require(!result.callbackFailure && pointer != IntPtr.Zero, "callback_invalid");
                var file = (TRACE_LOGFILE)Marshal.PtrToStructure(pointer, typeof(TRACE_LOGFILE));
                Require(file.Header.BuffersWritten == initial.BuffersWritten && file.Header.EndTime == initial.EndTime
                    && file.Header.StartTime == initial.StartTime && file.Header.LogFileMode == initial.LogFileMode
                    && file.Header.PointerSize == initial.PointerSize, "trace_header_changed");
                Require(file.BuffersRead >= result.buffersRead && result.bufferCallbacks < 1000000, "buffer_counter_invalid");
                ++result.bufferCallbacks; result.buffersRead = file.BuffersRead;
                result.eventsLost = Math.Max(result.eventsLost, file.Header.EventsLost);
                result.buffersLost = Math.Max(result.buffersLost, file.Header.BuffersLost);
                Require(file.Filled <= file.BufferSize && file.BufferSize > 0, "buffer_size_invalid");
                return 1;
            } catch { result.callbackFailure = true; return 0; }
        }
    }
    static void CheckLayout() {
        Require(Environment.OSVersion.Platform == PlatformID.Win32NT && IntPtr.Size == 8, "platform_windows_x64_required");
        Require(Marshal.SizeOf(typeof(TRACE_HEADER)) == 280 && Marshal.SizeOf(typeof(TRACE_LOGFILE)) == 448, "native_layout_size_invalid");
        Require(Marshal.OffsetOf(typeof(TRACE_LOGFILE), "Header").ToInt32() == 120
            && Marshal.OffsetOf(typeof(TRACE_LOGFILE), "BufferCallback").ToInt32() == 400
            && Marshal.OffsetOf(typeof(TRACE_LOGFILE), "EventRecordCallback").ToInt32() == 424
            && Marshal.OffsetOf(typeof(TRACE_HEADER), "BuffersLost").ToInt32() == 276, "native_layout_offset_invalid");
    }
    static Result Run(Request request) {
        var result = new Result { nonce = request.nonce };
        var timer = Stopwatch.StartNew();
        Action guard = delegate() { Require(timer.ElapsedMilliseconds < request.timeout, "etl_reader_deadline"); };
        var bindings = new Bindings(guard);
        IntPtr filename = IntPtr.Zero; ulong trace = UInt64.MaxValue;
        RecordDelegate record = null; BufferDelegate buffer = null;
        try {
            CheckLayout(); guard(); bindings.HoldBinding(request.trace, true); bindings.Recheck(); result.traceBytesHeld = true;
            result.traceBytes = request.trace.bytes; result.traceSha256 = request.trace.sha256;
            filename = Marshal.StringToHGlobalUni(request.trace.path);
            // File mode only. LoggerName is null; no REAL_TIME or raw timestamp mode.
            var logfile = new TRACE_LOGFILE { LogFileName = filename, ProcessTraceMode = 0x10000000 };
            Counts counts = null;
            record = delegate(IntPtr p) { if (counts == null) result.callbackFailure = true; else counts.Record(p); };
            buffer = delegate(IntPtr p) { if (counts == null) { result.callbackFailure = true; return 0; } return counts.Buffer(p); };
            logfile.EventRecordCallback = Marshal.GetFunctionPointerForDelegate(record);
            logfile.BufferCallback = Marshal.GetFunctionPointerForDelegate(buffer);
            guard(); trace = OpenTraceW(ref logfile);
            Require(trace != UInt64.MaxValue, "open_trace_win32_" + Marshal.GetLastWin32Error());
            result.headerRead = true;
            var header = logfile.Header;
            result.eventsLost = header.EventsLost; result.buffersLost = header.BuffersLost;
            result.buffersWritten = header.BuffersWritten; result.headerLogFileMode = header.LogFileMode;
            result.tracePointerSize = header.PointerSize;
            result.headerFinalized = header.StartTime > 0 && header.EndTime >= header.StartTime;
            Require(result.headerFinalized && header.BuffersWritten > 0 && header.BufferSize > 0
                && (header.PointerSize == 4 || header.PointerSize == 8), "trace_header_unfinalized_or_invalid");
            // Circular/append/rotating/realtime files are outside this single-file proof.
            Require((header.LogFileMode & 0x10e) == 0, "trace_mode_unsupported");
            Require(header.EventsLost == 0 && header.BuffersLost == 0, "trace_header_loss");
            counts = new Counts(result, header, guard);
            guard(); result.processTraceStatus = ProcessTrace(new ulong[] { trace }, 1, IntPtr.Zero, IntPtr.Zero);
            result.processTraceReturnedSuccess = result.processTraceStatus == 0;
        } catch (Exception ex) { result.failure = ex is ProtocolError ? ex.Message : "etl_reader_internal_error"; }
        finally {
            // File-processing handle is closed ONLY after ProcessTrace returns.
            // Never pass a controller's StartTrace handle to CloseTrace.
            if (trace != UInt64.MaxValue) {
                try { result.closeTraceStatus = CloseTrace(trace); result.closeTraceReturnedSuccess = result.closeTraceStatus == 0; }
                catch { result.closeTraceReturnedSuccess = false; }
            }
            GC.KeepAlive(record); GC.KeepAlive(buffer);
            if (filename != IntPtr.Zero) Marshal.FreeHGlobal(filename);
            try {
                bindings.Recheck();
                if (result.traceBytesHeld) { bindings.image.VerifyBytes(request.trace, guard); result.bindingsRecheckedAfterRun = true; }
            } catch { result.bindingsRecheckedAfterRun = false; if (result.failure == null) result.failure = "trace_final_binding_failed"; }
            bindings.Dispose(); result.elapsedMs = timer.ElapsedMilliseconds;
        }
        result.bufferCountsEqual = result.buffersRead > 0 && result.buffersRead == result.buffersWritten;
        if (result.failure == null && result.elapsedMs >= request.timeout) result.failure = "etl_reader_deadline";
        if (result.failure == null && (!result.processTraceReturnedSuccess || !result.closeTraceReturnedSuccess)) result.failure = "trace_native_drain_or_close_failed";
        if (result.failure == null && (result.callbackFailure || !result.bufferCountsEqual || result.bufferCallbacks < 1 || result.recordCallbacks < 1 || result.eventsLost != 0 || result.buffersLost != 0)) result.failure = "trace_loss_or_drain_unproven";
        if (result.failure == null && !result.bindingsRecheckedAfterRun) result.failure = "trace_binding_unproven";
        if (result.failure == null) result.status = "candidate_consistent";
        return result;
    }
    static string ReadLine() {
        var line = new StringBuilder();
        for (;;) { int c = Console.In.Read(); Require(c >= 0, "protocol_input_closed"); if (c == '\n') return line.ToString().TrimEnd('\r'); Require(line.Length < 4096, "protocol_input_too_large"); line.Append((char)c); }
    }
    public static int Main(string[] args) {
        Console.InputEncoding = new UTF8Encoding(false, true); Console.OutputEncoding = new UTF8Encoding(false, true);
        Result result;
        try {
            if (args.Length == 1 && args[0] == "--layout-check") {
                CheckLayout(); Console.Out.WriteLine("{\"contract\":\"supermega.windows-etl-reader.layout-check.v1\",\"status\":\"PASS_LAYOUT_ONLY\",\"authoritative\":false,\"promotionEligible\":false}"); return 0;
            }
            string input;
            if (args.Length == 2 && args[0] == "--request-json") { Require(args[1].Length <= 4096, "protocol_input_too_large"); input = args[1]; }
            else { Require(args.Length == 0, "protocol_arguments_invalid"); input = ReadLine(); }
            result = Run(Request.Parse(input));
        } catch (Exception ex) { result = new Result { failure = ex is ProtocolError ? ex.Message : "protocol_invalid" }; }
        Console.Out.WriteLine(Json.Serialize(result)); return result.status == "candidate_consistent" ? 0 : 1;
    }
}
