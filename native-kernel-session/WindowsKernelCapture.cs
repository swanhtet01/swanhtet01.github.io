using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

// Internal capture primitive, not host eligibility, a launch authority or an
// application entry point. Use ONLY in the approved isolated Windows runner.
// Raw ETL contains SYSTEM-WIDE process/image metadata, including command lines
// and SIDs. Require a private isolated runner directory; never export the raw
// file. This class does not attest isolation/ACLs or filter the raw capture.
// A caller hard deadline and runner quarantine remain mandatory: native calls
// can block, and abrupt owner death does not automatically stop an ETW session.
internal sealed class WindowsKernelCapture : IDisposable
{
    internal const string SessionName = "SuperMega-PG17-Calibration";
    const uint SYSTEM_LOGGER = 0x02000000, SEQUENTIAL = 1;
    const uint PROCESS_IMAGE_NO_SYSCONFIG = 0x10000005, TRACED_GUID = 0x00020000;
    const uint QUERY = 0, STOP = 1, MAX_TRACE_BYTES = 268435456;
    const int HEADER_BYTES = 120, STRING_CHARS = 1024, NAME_OFFSET = 120;
    const int FILE_OFFSET = NAME_OFFSET + STRING_CHARS * 2;
    const int PROPERTY_BYTES = FILE_OFFSET + STRING_CHARS * 2;
    static readonly Guid SystemTraceGuid = new Guid("9e814aad-3204-11d2-9a82-006008a86939");
    readonly object gate = new object();
    readonly string nonce, workRoot, tracePath;
    readonly Guid sessionGuid;
    readonly int deadlineMs;
    readonly Stopwatch timer = Stopwatch.StartNew();
    readonly List<DirectoryLease> directories = new List<DirectoryLease>();
    readonly Receipt state;
    ulong sessionHandle;
    Timer watchdog;
    bool disposed, finishAttempted;

    [StructLayout(LayoutKind.Explicit, Size=120)] internal struct Properties {
        [FieldOffset(0)] internal uint TotalBytes;
        [FieldOffset(24)] internal Guid Guid;
        [FieldOffset(40)] internal uint Clock;
        [FieldOffset(44)] internal uint WnodeFlags;
        [FieldOffset(48)] internal uint BufferKilobytes;
        [FieldOffset(52)] internal uint MinimumBuffers;
        [FieldOffset(56)] internal uint MaximumBuffers;
        [FieldOffset(60)] internal uint MaximumFileMegabytes;
        [FieldOffset(64)] internal uint LogFileMode;
        [FieldOffset(68)] internal uint FlushTimer;
        [FieldOffset(72)] internal uint EnableFlags;
        [FieldOffset(80)] internal uint NumberOfBuffers;
        [FieldOffset(84)] internal uint FreeBuffers;
        [FieldOffset(88)] internal uint EventsLost;
        [FieldOffset(92)] internal uint BuffersWritten;
        [FieldOffset(96)] internal uint LogBuffersLost;
        [FieldOffset(100)] internal uint RealTimeBuffersLost;
        [FieldOffset(112)] internal uint LogFileNameOffset;
        [FieldOffset(116)] internal uint LoggerNameOffset;
    }
    [DllImport("sechost.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern uint StartTraceW(out ulong traceId, string name, IntPtr properties);
    [DllImport("sechost.dll", CharSet=CharSet.Unicode, ExactSpelling=true)]
    static extern uint ControlTraceW(ulong traceId, string name, IntPtr properties, uint code);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
    static extern uint GetFileAttributesW(string path);

    internal sealed class CaptureError : Exception {
        internal readonly Receipt Receipt;
        internal CaptureError(string code, Receipt receipt) : base(code) { Receipt = receipt; }
    }
    internal sealed class Receipt {
        public string contract = "supermega.windows-kernel-capture.result.v1", nonce, sessionId;
        public string status = "failed", failure, traceSha256;
        public string captureName = "capture.etl";
        public uint? startStatus, queryStatus, stopStatus;
        public bool created, armed, stopAttempted, identityMatched, configurationMatched;
        public bool stopped, fileMeasured, finalized, deadlineExpired, requiresRunnerQuarantine, stopUncertain;
        public uint eventsLost, logBuffersLost, realTimeBuffersLost, buffersWritten;
        public uint effectiveBufferKilobytes, effectiveMinimumBuffers, effectiveMaximumBuffers, effectiveAllocatedBuffers, effectiveMaximumFileMegabytes;
        public string effectivePropertiesStage;
        public uint stoppedAllocatedBuffers, stoppedBufferKilobytes;
        public long traceBytes, elapsedMs;
        public bool authoritative = false, promotionEligible = false, collectorComplete = false;
        public bool workloadComplete = false, fullDescendantCorrelation = false;
        internal Receipt Copy() { return (Receipt)MemberwiseClone(); }
    }
    static void Need(bool value, string code) { if (!value) throw new InvalidOperationException(code); }
    internal static void ValidateNonce(string value) {
        Need(value != null && value.Length == 36 && Regex.IsMatch(value, "^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$"), "capture_nonce_invalid");
    }
    internal static void CheckLayout() {
        Need(Environment.OSVersion.Platform == PlatformID.Win32NT && IntPtr.Size == 8, "capture_windows_x64_required");
        Need(Marshal.SizeOf(typeof(Properties)) == HEADER_BYTES
            && Marshal.OffsetOf(typeof(Properties), "Guid").ToInt32() == 24
            && Marshal.OffsetOf(typeof(Properties), "EventsLost").ToInt32() == 88
            && Marshal.OffsetOf(typeof(Properties), "LogFileNameOffset").ToInt32() == 112,
            "capture_native_layout_invalid");
    }
    internal static Properties MakeProperties(Guid identity, bool start) {
        Need(identity != Guid.Empty && identity != SystemTraceGuid, "capture_guid_invalid");
        return new Properties { TotalBytes = PROPERTY_BYTES, Guid = identity,
            WnodeFlags = TRACED_GUID, Clock = start ? 1U : 0U,
            BufferKilobytes = start ? 64U : 0U, MinimumBuffers = start ? 8U : 0U,
            MaximumBuffers = start ? 128U : 0U, MaximumFileMegabytes = start ? 256U : 0U,
            LogFileMode = start ? SYSTEM_LOGGER | SEQUENTIAL : 0U,
            FlushTimer = 0, EnableFlags = start ? PROCESS_IMAGE_NO_SYSCONFIG : 0U,
            LoggerNameOffset = NAME_OFFSET, LogFileNameOffset = FILE_OFFSET };
    }
    internal sealed class Block : IDisposable {
        internal IntPtr Pointer; internal readonly int Length = PROPERTY_BYTES;
        internal Block(Guid identity, bool start, string file) {
            Pointer = Marshal.AllocHGlobal(Length);
            try {
                Marshal.Copy(new byte[Length], 0, Pointer, Length);
                Marshal.StructureToPtr(MakeProperties(identity, start), Pointer, false);
                if (start) { Put(NAME_OFFSET, SessionName); Put(FILE_OFFSET, file); }
            } catch { Dispose(); throw; }
        }
        void Put(int offset, string value) {
            Need(value != null && value.Length < STRING_CHARS && value.IndexOf('\0') < 0, "capture_property_string_invalid");
            byte[] bytes = Encoding.Unicode.GetBytes(value + "\0");
            Need(offset >= HEADER_BYTES && offset + bytes.Length <= Length, "capture_property_bounds");
            Marshal.Copy(bytes, 0, IntPtr.Add(Pointer, offset), bytes.Length);
        }
        internal Properties Header() {
            Need(Pointer != IntPtr.Zero, "capture_property_disposed");
            var value = (Properties)Marshal.PtrToStructure(Pointer, typeof(Properties));
            Need(value.TotalBytes >= HEADER_BYTES && value.TotalBytes <= Length, "capture_native_property_length_invalid");
            return value;
        }
        internal string Text(uint offset) {
            Need(Pointer != IntPtr.Zero, "capture_property_disposed");
            int returnedBytes = (int)Header().TotalBytes;
            Need(offset >= HEADER_BYTES && offset <= returnedBytes - 2 && offset % 2 == 0, "capture_native_string_offset_invalid");
            var value = new StringBuilder();
            int maximum = Math.Min(STRING_CHARS, (returnedBytes - (int)offset) / 2);
            for (int i=0; i<maximum; ++i) {
                char c = (char)Marshal.ReadInt16(Pointer, (int)offset + i*2);
                if (c == 0) return value.ToString();
                value.Append(c);
            }
            throw new InvalidOperationException("capture_native_string_unterminated");
        }
        public void Dispose() { if (Pointer != IntPtr.Zero) { Marshal.FreeHGlobal(Pointer); Pointer = IntPtr.Zero; } }
    }
    WindowsKernelCapture(string directory, string controllerNonce, int milliseconds) {
        CheckLayout(); ValidateNonce(controllerNonce);
        Need(milliseconds >= 1000 && milliseconds <= 2400000, "capture_deadline_invalid");
        nonce = controllerNonce; workRoot = CanonicalPath(directory);
        tracePath = Path.Combine(workRoot, "capture.etl"); deadlineMs = milliseconds;
        Need(tracePath.Length <= 240, "capture_trace_path_too_long");
        sessionGuid = Guid.NewGuid();
        state = new Receipt { nonce = nonce, sessionId = sessionGuid.ToString("D") };
    }
    void GuardBeforeStart() { Need(timer.ElapsedMilliseconds < deadlineMs, "capture_deadline_before_start"); }
    void HoldDirectories() {
        string root = Path.GetPathRoot(workRoot), current = root;
        directories.Add(new DirectoryLease(current));
        foreach (string part in workRoot.Substring(root.Length).Split('\\')) {
            if (part.Length == 0) continue;
            current = Path.Combine(current, part); directories.Add(new DirectoryLease(current));
        }
        foreach (var item in directories) item.Recheck();
        CheckFileAbsent(tracePath);
    }
    internal static void ValidateFileAbsence(uint attributes, int nativeError) {
        Need(attributes == UInt32.MaxValue, "capture_file_already_exists");
        Need(nativeError == 2, "capture_file_absence_unproven");
    }
    internal static void CheckFileAbsent(string path) {
        uint attributes = GetFileAttributesW(path);
        int nativeError = Marshal.GetLastWin32Error(); // Cache immediately.
        ValidateFileAbsence(attributes, nativeError);
    }
    void RecordEffective(Properties value, string stage) {
        state.effectiveBufferKilobytes = value.BufferKilobytes;
        state.effectiveMinimumBuffers = value.MinimumBuffers; state.effectiveMaximumBuffers = value.MaximumBuffers;
        state.effectiveAllocatedBuffers = value.NumberOfBuffers; state.effectiveMaximumFileMegabytes = value.MaximumFileMegabytes;
        state.effectivePropertiesStage = stage;
    }
    internal static void ValidateCaptureLength(long bytes, uint bufferKilobytes) {
        Need(bufferKilobytes > 0 && bufferKilobytes <= 64 && bytes > 0
            && bytes < MAX_TRACE_BYTES - (long)bufferKilobytes * 1024, "capture_size_cap_or_length_unproven");
    }
    bool InspectIdentity(Block block, out bool configurationMatches) {
        var value = block.Header();
        bool ours = value.Guid == sessionGuid
            && String.Equals(block.Text(value.LoggerNameOffset), SessionName, StringComparison.Ordinal)
            && String.Equals(block.Text(value.LogFileNameOffset), tracePath, StringComparison.OrdinalIgnoreCase);
        // Correlate the returned name/path from initially EMPTY output slots.
        // Only GUID+name+file agreement permits stopping our captured handle.
        // A mode/limit mismatch still fails arming, even if cleanup is possible.
        configurationMatches = ours
            && (value.LogFileMode & (SYSTEM_LOGGER | SEQUENTIAL)) == (SYSTEM_LOGGER | SEQUENTIAL)
            && (value.LogFileMode & 0x10e) == 0
            && value.EnableFlags == PROCESS_IMAGE_NO_SYSCONFIG
            && value.BufferKilobytes > 0 && value.BufferKilobytes <= 64
            && value.MinimumBuffers > 0 && value.MinimumBuffers <= 128
            && value.MaximumBuffers >= value.MinimumBuffers && value.MaximumBuffers <= 128
            && value.NumberOfBuffers > 0 && value.NumberOfBuffers <= 128
            && value.MaximumFileMegabytes == 256;
        return ours;
    }
    internal static WindowsKernelCapture Start(string workRoot, string nonce, int deadlineMs) {
        var capture = new WindowsKernelCapture(workRoot, nonce, deadlineMs);
        try {
            capture.HoldDirectories(); capture.GuardBeforeStart();
            // Allocate a DISABLED watchdog before creating the system resource.
            capture.watchdog = new Timer(capture.OnDeadline, null, Timeout.Infinite, Timeout.Infinite);
            using (var properties = new Block(capture.sessionGuid, true, capture.tracePath)) {
                capture.GuardBeforeStart();
                uint code = StartTraceW(out capture.sessionHandle, SessionName, properties.Pointer);
                capture.state.startStatus = code;
                if (code != 0) { capture.state.requiresRunnerQuarantine = code == 183; throw new InvalidOperationException("capture_start_win32_" + code); }
                capture.state.created = true; // Record ownership before later work.
                Need(capture.sessionHandle != 0, "capture_created_handle_invalid");
            }
            using (var query = new Block(capture.sessionGuid, false, null)) {
                uint code = ControlTraceW(capture.sessionHandle, SessionName, query.Pointer, QUERY);
                capture.state.queryStatus = code; Need(code == 0, "capture_query_win32_" + code);
                bool configuration;
                capture.RecordEffective(query.Header(), "armed_query");
                capture.state.identityMatched = capture.InspectIdentity(query, out configuration);
                capture.state.configurationMatched = configuration;
                Need(capture.state.identityMatched && configuration, "capture_created_identity_or_configuration_mismatch");
            }
            lock (capture.gate) {
                capture.GuardBeforeStart();
                int remaining = (int)Math.Max(1, deadlineMs - capture.timer.ElapsedMilliseconds);
                Need(capture.watchdog.Change(remaining, Timeout.Infinite), "capture_watchdog_unarmed");
                capture.state.armed = true; capture.state.status = "capturing";
            }
            return capture;
        } catch (Exception ex) {
            capture.state.failure = ex is InvalidOperationException ? ex.Message : "capture_start_internal_error";
            capture.Stop();
            Receipt result = capture.Snapshot(); capture.ReleaseDirectories();
            throw new CaptureError(result.failure, result);
        }
    }
    void OnDeadline(object ignored) {
        try { lock(gate) { if (disposed || finishAttempted) return; state.deadlineExpired = true; if (state.failure == null) state.failure = "capture_deadline_expired"; } Stop(); }
        catch { lock(gate) { state.requiresRunnerQuarantine = state.created && !state.stopped; if (state.failure == null) state.failure = "capture_watchdog_stop_failed"; } }
    }
    internal static bool MustQuarantine(bool stopped, bool identityMatched, bool configurationMatched, string failure) {
        return !stopped || !identityMatched || !configurationMatched || failure != null;
    }
    internal Receipt Snapshot() { lock(gate) { state.elapsedMs = timer.ElapsedMilliseconds; return state.Copy(); } }
    internal Receipt Stop() {
        lock(gate) {
            if (finishAttempted) return Snapshot();
            finishAttempted = true; state.armed = false; state.status = "failed";
            if (timer.ElapsedMilliseconds >= deadlineMs) { state.deadlineExpired = true; if (state.failure == null) state.failure = "capture_deadline_expired"; }
            if (watchdog != null) watchdog.Dispose();
            if (!state.created) return Snapshot(); // Never stop a collision/foreign name.
            try {
                Need(sessionHandle != 0, "capture_owned_handle_missing");
                using (var query = new Block(sessionGuid, false, null)) {
                    uint code = ControlTraceW(sessionHandle, SessionName, query.Pointer, QUERY);
                    state.queryStatus = code; Need(code == 0, "capture_stop_query_win32_" + code);
                    bool configuration; RecordEffective(query.Header(), "prestop_query"); state.identityMatched = InspectIdentity(query, out configuration);
                    state.configurationMatched = state.configurationMatched && configuration;
                    Need(state.identityMatched, "capture_stop_identity_unproven");
                }
                using (var stop = new Block(sessionGuid, false, null)) {
                    state.stopAttempted = true;
                    uint code = ControlTraceW(sessionHandle, SessionName, stop.Pointer, STOP);
                    state.stopStatus = code; Need(code == 0, "capture_stop_win32_" + code);
                    state.stopped = true; // A counter/metadata failure does not undo STOP.
                    // The immediately preceding QUERY admitted GUID+name+file
                    // and effective limits. After STOP, allocated buffers may
                    // already be released; do not require live pool counts here.
                    var value = stop.Header();
                    state.stoppedAllocatedBuffers = value.NumberOfBuffers;
                    state.stoppedBufferKilobytes = value.BufferKilobytes;
                    state.eventsLost = value.EventsLost; state.logBuffersLost = value.LogBuffersLost;
                    state.realTimeBuffersLost = value.RealTimeBuffersLost; state.buffersWritten = value.BuffersWritten;
                }
                MeasureStoppedFile();
                Need(state.configurationMatched, "capture_configuration_changed");
                ValidateCaptureLength(state.traceBytes, state.effectiveBufferKilobytes);
                Need(state.eventsLost == 0 && state.logBuffersLost == 0 && state.realTimeBuffersLost == 0 && state.buffersWritten > 0, "capture_loss_or_empty");
                state.finalized = state.fileMeasured;
                if (state.failure == null && !state.deadlineExpired) state.status = "candidate_stopped";
            } catch (Exception ex) { if (state.failure == null) state.failure = ex is InvalidOperationException ? ex.Message : "capture_stop_internal_error"; }
            finally { state.stopUncertain = !state.stopped || !state.identityMatched; state.requiresRunnerQuarantine = state.requiresRunnerQuarantine || MustQuarantine(state.stopped, state.identityMatched, state.configurationMatched, state.failure); state.elapsedMs = timer.ElapsedMilliseconds; }
            return state.Copy();
        }
    }
    void MeasureStoppedFile() {
        foreach (var directory in directories) directory.Recheck();
        using (var file = new CapturedFile(tracePath)) {
            string digest; long bytes;
            Action guard = delegate() { Need(timer.ElapsedMilliseconds <= (long)deadlineMs + 5000, "capture_file_measure_deadline"); };
            file.Measure(MAX_TRACE_BYTES, guard, out bytes, out digest);
            foreach (var directory in directories) directory.Recheck();
            state.traceBytes = bytes; state.traceSha256 = digest; state.fileMeasured = true;
        }
    }
    void ReleaseDirectories() { for (int i=directories.Count-1; i>=0; --i) directories[i].Dispose(); directories.Clear(); }
    public void Dispose() { lock(gate) { if (disposed) return; try { Stop(); } finally { disposed = true; if (watchdog != null) watchdog.Dispose(); ReleaseDirectories(); } } }

    const uint READ = 0x80000000, READ_ATTRIBUTES = 0x80, SHARE_READ = 1;
    const uint OPEN_EXISTING = 3, OPEN_REPARSE = 0x00200000, BACKUP = 0x02000000;
    const uint DIRECTORY = 0x10, REPARSE = 0x400;
    static readonly IntPtr INVALID = new IntPtr(-1);
    [StructLayout(LayoutKind.Sequential)] struct FILETIME { internal uint low, high; }
    [StructLayout(LayoutKind.Sequential)] struct FILE_INFORMATION { internal uint attributes; internal FILETIME creation, access, write; internal uint volume, sizeHigh, sizeLow, links, indexHigh, indexLow; }
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern IntPtr CreateFileW(string name, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)] static extern bool GetFileInformationByHandle(IntPtr handle, out FILE_INFORMATION info);
    [DllImport("kernel32.dll", SetLastError=true)] static extern uint GetFileType(IntPtr handle);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)] static extern uint GetFinalPathNameByHandleW(IntPtr handle, StringBuilder path, uint size, uint flags);
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true)] static extern uint GetDriveTypeW(string root);
    static string CanonicalPath(string raw) {
        Need(raw != null && Regex.IsMatch(raw, @"^[A-Za-z]:\\") && raw.IndexOf('/') < 0 && raw.Length <= 240, "capture_path_not_local_canonical");
        foreach (char c in raw) Need(c >= 32 && c != 127, "capture_path_control_character");
        Need(raw.IndexOf(':', 2) < 0, "capture_path_alternate_stream");
        string full = Path.GetFullPath(raw);
        Need(String.Equals(full, raw, StringComparison.OrdinalIgnoreCase), "capture_path_not_canonical");
        string tail = raw.Substring(3);
        if (tail.EndsWith("\\", StringComparison.Ordinal)) tail = tail.Substring(0, tail.Length-1);
        foreach (string part in tail.Split('\\')) {
            if (tail.Length == 0) break;
            Need(part.Length > 0 && part != "." && part != ".." && !part.EndsWith(".") && !part.EndsWith(" "), "capture_path_segment_invalid");
            Need(!Regex.IsMatch(part, @"^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)", RegexOptions.IgnoreCase), "capture_path_device_segment");
        }
        Need(GetDriveTypeW(Path.GetPathRoot(full)) == 3, "capture_path_not_fixed_drive");
        return full.TrimEnd('\\').Length == 2 ? full.Substring(0,3) : full.TrimEnd('\\');
    }
    class PathLease : IDisposable {
        readonly string path; readonly bool directory; readonly FILE_INFORMATION identity;
        IntPtr handle;
        internal PathLease(string input, bool isDirectory) {
            path = input; directory = isDirectory;
            handle = CreateFileW(path, directory ? READ_ATTRIBUTES : READ, SHARE_READ, IntPtr.Zero, OPEN_EXISTING, OPEN_REPARSE | (directory ? BACKUP : 0), IntPtr.Zero);
            Need(handle != IntPtr.Zero && handle != INVALID, "capture_path_open_failed");
            try { Need(GetFileInformationByHandle(handle, out identity), "capture_path_stat_failed"); Kind(identity); Need(Final(handle) == path.TrimEnd('\\').ToUpperInvariant(), "capture_path_final_mismatch"); }
            catch { Dispose(); throw; }
        }
        static string Final(IntPtr handle) {
            var text = new StringBuilder(32768); uint length = GetFinalPathNameByHandleW(handle, text, (uint)text.Capacity, 0);
            Need(length > 0 && length < text.Capacity, "capture_path_final_failed");
            string value = text.ToString(); Need(value.StartsWith(@"\\?\", StringComparison.Ordinal), "capture_path_final_invalid");
            return value.Substring(4).TrimEnd('\\').ToUpperInvariant();
        }
        void Kind(FILE_INFORMATION value) { Need((value.attributes & REPARSE) == 0 && ((value.attributes & DIRECTORY) != 0) == directory && GetFileType(handle) == 1, "capture_path_reparse_or_kind_invalid"); }
        bool Same(FILE_INFORMATION value) { return value.volume == identity.volume && value.indexHigh == identity.indexHigh && value.indexLow == identity.indexLow && value.attributes == identity.attributes && (directory || (value.sizeHigh == identity.sizeHigh && value.sizeLow == identity.sizeLow && value.write.high == identity.write.high && value.write.low == identity.write.low)); }
        internal void Recheck() {
            FILE_INFORMATION value; Need(GetFileInformationByHandle(handle, out value), "capture_path_recheck_failed"); Kind(value);
            Need(Same(value) && Final(handle) == path.TrimEnd('\\').ToUpperInvariant(), "capture_path_identity_changed");
            IntPtr reopened = CreateFileW(path, directory ? READ_ATTRIBUTES : READ, SHARE_READ, IntPtr.Zero, OPEN_EXISTING, OPEN_REPARSE | (directory ? BACKUP : 0), IntPtr.Zero);
            try { Need(reopened != IntPtr.Zero && reopened != INVALID, "capture_path_reopen_failed"); Need(GetFileInformationByHandle(reopened, out value) && Same(value), "capture_path_reopen_changed"); }
            finally { if (reopened != IntPtr.Zero && reopened != INVALID) CloseHandle(reopened); }
        }
        internal void Measure(long maximum, Action guard, out long bytes, out string digest) {
            Need(!directory, "capture_measure_directory_forbidden"); Recheck();
            bytes = ((long)identity.sizeHigh << 32) | identity.sizeLow;
            Need(bytes > 0 && bytes <= maximum, "capture_file_size_invalid");
            using (var safe = new Microsoft.Win32.SafeHandles.SafeFileHandle(handle, false))
            using (var stream = new FileStream(safe, FileAccess.Read, 65536, false))
            using (var hash = SHA256.Create()) {
                var buffer = new byte[65536]; long seen=0;
                for (;;) { guard(); int read = stream.Read(buffer, 0, buffer.Length); if (read == 0) break; seen += read; Need(seen <= bytes, "capture_file_size_changed"); hash.TransformBlock(buffer, 0, read, buffer, 0); }
                Need(seen == bytes, "capture_file_size_changed"); hash.TransformFinalBlock(new byte[0], 0, 0);
                digest = BitConverter.ToString(hash.Hash).Replace("-", "").ToLowerInvariant();
            }
            guard(); Recheck();
        }
        public void Dispose() { if (handle != IntPtr.Zero && handle != INVALID) { CloseHandle(handle); handle = IntPtr.Zero; } }
    }
    sealed class DirectoryLease : PathLease { internal DirectoryLease(string path) : base(path, true) {} }
    sealed class CapturedFile : PathLease { internal CapturedFile(string path) : base(path, false) {} }
}
