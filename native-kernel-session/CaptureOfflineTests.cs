using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Web.Script.Serialization;
internal static class CaptureOfflineTests {
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)] static extern IntPtr LoadLibraryExW(string name,IntPtr file,uint flags);
    [DllImport("kernel32.dll",CharSet=CharSet.Ansi,SetLastError=true,ExactSpelling=true)] static extern IntPtr GetProcAddress(IntPtr module,string name);
    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)] static extern bool FreeLibrary(IntPtr module);
    static readonly List<string> passed = new List<string>();
    static readonly Guid Identity = new Guid("01234567-89ab-4cde-8123-456789abcdef");
    static void Check(string name, Action action) { action(); passed.Add(name); }
    static void Equal<T>(T left, T right) { if (!Object.Equals(left, right)) throw new Exception("offline_assert_failed"); }
    static void Reject(Action action, string error) { try { action(); } catch (InvalidOperationException ex) { Equal(ex.Message, error); return; } throw new Exception("offline_rejection_missing"); }
    public static int Main(string[] args) {
        try {
            Equal(args.Length, 0);
            Check("x64_managed_layout", WindowsKernelCapture.CheckLayout);
            Check("documented_etw_module_exports_resolve_without_call",delegate {
                string library=System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),"sechost.dll");
                IntPtr module=LoadLibraryExW(library,IntPtr.Zero,0x800);Equal(module!=IntPtr.Zero,true);
                try {
                    foreach(string name in new string[]{"StartTraceW","ControlTraceW"}) {
                        var method=typeof(WindowsKernelCapture).GetMethod(name,System.Reflection.BindingFlags.Static|System.Reflection.BindingFlags.NonPublic);
                        var import=(DllImportAttribute)Attribute.GetCustomAttribute(method,typeof(DllImportAttribute));
                        Equal(import.Value,"sechost.dll");Equal(import.ExactSpelling,true);Equal(import.CharSet,CharSet.Unicode);
                        Equal(GetProcAddress(module,name)!=IntPtr.Zero,true);
                    }
                } finally {Equal(FreeLibrary(module),true);}
            });
            Check("valid_canonical_controller_uuid", delegate { WindowsKernelCapture.ValidateNonce(Identity.ToString("D")); });
            foreach (string bad in new string[] { null, "", "0123456789abcdef0123456789abcdef", Identity.ToString("D").ToUpperInvariant(), "01234567-89ab-1cde-8123-456789abcdef", "01234567-89ab-4cde-1123-456789abcdef", Identity.ToString("D") + "\n", " " + Identity.ToString("D") }) {
                string value=bad; Check("bad_nonce_" + passed.Count, delegate { Reject(delegate { WindowsKernelCapture.ValidateNonce(value); }, "capture_nonce_invalid"); });
            }
            Check("no_empty_or_global_kernel_guid", delegate {
                Reject(delegate { WindowsKernelCapture.MakeProperties(Guid.Empty, true); }, "capture_guid_invalid");
                Reject(delegate { WindowsKernelCapture.MakeProperties(new Guid("9e814aad-3204-11d2-9a82-006008a86939"), true); }, "capture_guid_invalid");
            });
            Check("exact_capture_flags_and_limits", delegate {
                var p=WindowsKernelCapture.MakeProperties(Identity, true);
                Equal(p.TotalBytes,4216U); Equal(p.Guid,Identity); Equal(p.Clock,1U); Equal(p.WnodeFlags,0x20000U);
                Equal(p.LogFileMode,0x02000001U); Equal(p.EnableFlags,0x10000005U);
                Equal(p.BufferKilobytes,64U); Equal(p.MinimumBuffers,8U); Equal(p.MaximumBuffers,128U); Equal(p.MaximumFileMegabytes,256U);
                Equal(p.LoggerNameOffset,120U); Equal(p.LogFileNameOffset,2168U); Equal(p.FlushTimer,0U);
            });
            Check("control_properties_do_not_enable_providers", delegate {
                var p=WindowsKernelCapture.MakeProperties(Identity, false);
                Equal(p.Clock,0U); Equal(p.EnableFlags,0U); Equal(p.LogFileMode,0U); Equal(p.BufferKilobytes,0U); Equal(p.MaximumBuffers,0U);
                Equal(p.Guid,Identity); Equal(p.WnodeFlags,0x20000U);
            });
            Check("unicode_filename_and_zeroed_native_slots", delegate {
                using(var b=new WindowsKernelCapture.Block(Identity,true,"C:\\စမ်းသပ်\\capture.etl")) {
                    Equal(b.Text(120),WindowsKernelCapture.SessionName); Equal(b.Text(2168),"C:\\စမ်းသပ်\\capture.etl");
                    Equal((int)b.Text(2168)[3],0x1005);
                    Equal(Marshal.ReadInt64(b.Pointer,8),0L); Equal(Marshal.ReadInt64(b.Pointer,104),0L);
                }
            });
            Check("control_file_buffer_starts_empty", delegate {
                using(var b=new WindowsKernelCapture.Block(Identity,false,null)) { Equal(b.Text(120),""); Equal(b.Text(2168),""); }
            });
            Check("native_string_offsets_are_bounded", delegate {
                using(var b=new WindowsKernelCapture.Block(Identity,false,null)) {
                    foreach(uint offset in new uint[]{0,119,121,4215,4216,UInt32.MaxValue}) {
                        uint value=offset; Reject(delegate { b.Text(value); },"capture_native_string_offset_invalid");
                    }
                }
            });
            Check("native_returned_size_limits_string_reads", delegate {
                using(var b=new WindowsKernelCapture.Block(Identity,false,null)) {
                    Marshal.WriteInt32(b.Pointer,122); Equal(b.Text(120),"");
                    Reject(delegate { b.Text(2168); },"capture_native_string_offset_invalid");
                    Marshal.WriteInt32(b.Pointer,120); Reject(delegate { b.Text(120); },"capture_native_string_offset_invalid");
                }
            });
            Check("native_unterminated_string_is_rejected", delegate {
                using(var b=new WindowsKernelCapture.Block(Identity,false,null)) {
                    for(int i=0;i<1024;++i) Marshal.WriteInt16(b.Pointer,120+i*2,65);
                    Reject(delegate { b.Text(120); },"capture_native_string_unterminated");
                }
            });
            Check("native_header_lengths_are_bounded", delegate {
                foreach(int size in new int[]{0,119,4217,Int32.MaxValue}) {
                    using(var b=new WindowsKernelCapture.Block(Identity,false,null)) {
                        Marshal.WriteInt32(b.Pointer,size); Reject(delegate { b.Header(); },"capture_native_property_length_invalid");
                    }
                }
            });
            Check("property_filename_refuses_nul_and_overflow", delegate {
                Reject(delegate { using(var b=new WindowsKernelCapture.Block(Identity,true,"C:\\bad\0name")) {} },"capture_property_string_invalid");
                Reject(delegate { using(var b=new WindowsKernelCapture.Block(Identity,true,new string('x',1024))) {} },"capture_property_string_invalid");
            });
            Check("capture_file_cap_margin_is_not_success", delegate {
                WindowsKernelCapture.ValidateCaptureLength(65536,64);
                WindowsKernelCapture.ValidateCaptureLength(268369919,64);
                foreach(long bytes in new long[]{0,-1,268369920,268435455,268435456,Int64.MaxValue}) {
                    long value=bytes; Reject(delegate { WindowsKernelCapture.ValidateCaptureLength(value,64); },"capture_size_cap_or_length_unproven");
                }
                Reject(delegate { WindowsKernelCapture.ValidateCaptureLength(65536,0); },"capture_size_cap_or_length_unproven");
                Reject(delegate { WindowsKernelCapture.ValidateCaptureLength(65536,65); },"capture_size_cap_or_length_unproven");
            });
            Check("file_api_declaration_preserves_last_error", delegate {
                var method=typeof(WindowsKernelCapture).GetMethod("GetFileAttributesW",System.Reflection.BindingFlags.Static|System.Reflection.BindingFlags.NonPublic);
                var import=(DllImportAttribute)Attribute.GetCustomAttribute(method,typeof(DllImportAttribute));
                Equal(import.SetLastError,true); Equal(import.ExactSpelling,true);
            });
            Check("file_absence_never_accepts_other_errors", delegate {
                WindowsKernelCapture.ValidateFileAbsence(UInt32.MaxValue,2);
                foreach(int error in new int[]{0,3,5,32,123}) {int value=error;Reject(delegate {WindowsKernelCapture.ValidateFileAbsence(UInt32.MaxValue,value);},"capture_file_absence_unproven");}
                Reject(delegate {WindowsKernelCapture.ValidateFileAbsence(0,2);},"capture_file_already_exists");
                Reject(delegate {WindowsKernelCapture.ValidateFileAbsence(0x400,2);},"capture_file_already_exists");
            });
            Check("real_file_attributes_absent_and_present", delegate {
                string root=System.IO.Path.Combine(AppDomain.CurrentDomain.BaseDirectory,"filesystem-fixture-"+Guid.NewGuid().ToString("N"));
                System.IO.Directory.CreateDirectory(root);
                WindowsKernelCapture.CheckFileAbsent(System.IO.Path.Combine(root,"missing.etl"));
                string present=System.IO.Path.Combine(root,"present.etl");System.IO.File.WriteAllText(present,"data-only fixture; not ETL");
                Reject(delegate {WindowsKernelCapture.CheckFileAbsent(present);},"capture_file_already_exists");
                Reject(delegate {WindowsKernelCapture.CheckFileAbsent(System.IO.Path.Combine(root,"missing-parent","capture.etl"));},"capture_file_absence_unproven");
            });
            Check("artifact_failure_quarantines_after_confirmed_stop", delegate {
                Equal(WindowsKernelCapture.MustQuarantine(true,true,true,null),false);
                Equal(WindowsKernelCapture.MustQuarantine(true,true,true,"capture_file_identity_changed"),true);
                Equal(WindowsKernelCapture.MustQuarantine(false,true,true,null),true);
                Equal(WindowsKernelCapture.MustQuarantine(true,false,true,null),true);
                Equal(WindowsKernelCapture.MustQuarantine(true,true,false,null),true);
            });
            Check("disposed_block_is_not_readable", delegate {
                var b=new WindowsKernelCapture.Block(Identity,false,null); b.Dispose(); b.Dispose();
                Reject(delegate { b.Header(); },"capture_property_disposed");
                Reject(delegate { b.Text(120); },"capture_property_disposed");
            });
            Console.WriteLine(new JavaScriptSerializer().Serialize(new { contract="supermega.windows-kernel-capture.offline-tests.v1",status="PASS_OFFLINE_CONFIG_MEMORY_AND_FILE_CHECKS",count=passed.Count,passed=passed,etwSessionControlInvoked=false,traceCreated=false,workloadRun=false,authorityGranted=false,promotionEligible=false })); return 0;
        } catch(Exception ex) { Console.Error.WriteLine(ex is InvalidOperationException ? ex.Message : "capture_offline_test_failed"); return 1; }
    }
}
