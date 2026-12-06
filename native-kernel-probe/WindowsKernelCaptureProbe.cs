using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Web.Script.Serialization;

// Internal isolated-runner qualification only. The reviewed owned-process
// helper must wrap this executable and bind its source, controller and probe.
// Job membership is checked here but is NOT helper identity or authorization.
internal static class WindowsKernelCaptureProbe
{
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength=16384, RecursionLimit=12 };
    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
    static extern bool IsProcessInJob(IntPtr process,IntPtr job,[MarshalAs(UnmanagedType.Bool)] out bool inJob);
    [DllImport("kernel32.dll",SetLastError=true)] [return:MarshalAs(UnmanagedType.Bool)]
    static extern bool TerminateProcess(IntPtr process,uint exitCode);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true,ExactSpelling=true)]
    [return:MarshalAs(UnmanagedType.Bool)] static extern bool QueryFullProcessImageNameW(IntPtr process,uint flags,StringBuilder image,ref uint length);
    sealed class Plan { internal string nonce,root,image,hash;internal long bytes; }
    sealed class Drain { internal volatile int count;internal volatile bool done,failed,overflow; }
    sealed class Report {
        public string contract="supermega.windows-kernel-capture.probe.v1",nonce,status="failed",failure;
        public int? probeProcessId,probeExitCode;public long? probeElapsedMs;
        public bool currentJobDetected,childJobDetected,probeRan,imageBindingMatched,probeCleanupProven;
        public bool probePipesDrained;public int probeStdoutChars,probeStderrChars;
        public WindowsKernelCapture.Receipt capture;
        public bool requiresRunnerQuarantine,authoritative=false,promotionEligible=false,collectorComplete=false;
        public bool workloadComplete=false,fullDescendantCorrelation=false,etlReaderRun=false;
    }
    static void Need(bool condition,string code) {if(!condition)throw new InvalidOperationException(code);}
    static string ProbePath() {return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),"System32","where.exe");}
    static Plan Parse(string input) {
        Need(input!=null && input.Length<=4096,"probe_request_size_invalid");
        var map=Json.DeserializeObject(input) as Dictionary<string,object>;
        Need(map!=null && map.Count==6 && map.ContainsKey("contract") && map.ContainsKey("nonce") && map.ContainsKey("workRoot") && map.ContainsKey("probeImage") && map.ContainsKey("probeSha256") && map.ContainsKey("probeBytes"),"probe_request_keys_invalid");
        Need(map["contract"] as string=="supermega.windows-kernel-capture.probe-request.v1","probe_contract_invalid");
        var p=new Plan {nonce=map["nonce"] as string,root=map["workRoot"] as string,image=map["probeImage"] as string,hash=map["probeSha256"] as string};
        WindowsKernelCapture.ValidateNonce(p.nonce);
        Need(p.root!=null && p.root.Length>0 && p.root.Length<=240 && p.root.IndexOf('\0')<0,"probe_root_invalid");
        Need(String.Equals(p.image,ProbePath(),StringComparison.OrdinalIgnoreCase),"probe_image_not_fixed_system_where");
        Need(p.hash!=null && p.hash.Length==64 && Regex.IsMatch(p.hash,"^[a-f0-9]{64}$"),"probe_digest_invalid");
        Need(map["probeBytes"] is int || map["probeBytes"] is long,"probe_size_invalid");
        p.bytes=Convert.ToInt64(map["probeBytes"]);Need(p.bytes>0 && p.bytes<=20971520,"probe_size_invalid");return p;
    }
    static string Hash(Stream stream) {stream.Position=0;using(var sha=SHA256.Create())return BitConverter.ToString(sha.ComputeHash(stream)).Replace("-","").ToLowerInvariant();}
    static void Read(StreamReader reader,Drain state) {
        try {var block=new char[64];for(;;){int n=reader.Read(block,0,block.Length);if(n==0)break;state.count+=n;if(state.count>256){state.overflow=true;break;}}}
        catch {state.failed=true;}finally {state.done=true;}
    }
    static bool Join(Thread thread,bool started) {return !started || thread.Join(1000);}
    static void ExecuteProbe(Plan plan,Report report,FileStream held) {
        using(var child=new Process()) {
            Thread stdout=null,stderr=null;bool started=false,outStarted=false,errStarted=false;
            var output=new Drain();var error=new Drain();var timer=new Stopwatch();
            child.StartInfo=new ProcessStartInfo {FileName=plan.image,Arguments="/q \""+plan.image+"\"",WorkingDirectory=plan.root,UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true,RedirectStandardInput=false};
            child.StartInfo.EnvironmentVariables.Clear();string win=Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            child.StartInfo.EnvironmentVariables["SystemRoot"]=win;child.StartInfo.EnvironmentVariables["WINDIR"]=win;child.StartInfo.EnvironmentVariables["PATH"]=Path.Combine(win,"System32");
            try {
                timer.Start();Need(child.Start(),"probe_child_start_failed");started=true;report.probeRan=true;report.probeProcessId=child.Id;
                bool member;Need(IsProcessInJob(child.Handle,IntPtr.Zero,out member) && member,"probe_child_job_unproven");report.childJobDetected=true;
                var actual=new StringBuilder(32768);uint length=(uint)actual.Capacity;
                Need(QueryFullProcessImageNameW(child.Handle,0,actual,ref length) && String.Equals(actual.ToString(),plan.image,StringComparison.OrdinalIgnoreCase),"probe_child_image_unproven");
                stdout=new Thread(delegate(){Read(child.StandardOutput,output);});stdout.IsBackground=true;
                stderr=new Thread(delegate(){Read(child.StandardError,error);});stderr.IsBackground=true;
                stdout.Start();outStarted=true;stderr.Start();errStarted=true;
                while(!child.WaitForExit(25)) {Need(timer.ElapsedMilliseconds<10000,"probe_child_deadline");Need(!output.overflow && !error.overflow,"probe_child_output_limit");}
                Need(timer.ElapsedMilliseconds<10000,"probe_child_deadline");report.probeExitCode=child.ExitCode;Need(child.ExitCode==0,"probe_child_nonzero");
            } finally {
                if(started) {
                    if(!child.HasExited) {TerminateProcess(child.Handle,1);child.WaitForExit(1000);}
                    report.probeCleanupProven=child.HasExited;
                }
                bool outDone=Join(stdout,outStarted),errDone=Join(stderr,errStarted);
                report.probePipesDrained=started && outStarted && errStarted && outDone && errDone && output.done && error.done && !output.failed && !error.failed && !output.overflow && !error.overflow;
                report.probeStdoutChars=output.count;report.probeStderrChars=error.count;report.probeElapsedMs=timer.ElapsedMilliseconds;
            }
            Need(report.probeCleanupProven && report.probePipesDrained,"probe_cleanup_or_drain_unproven");
            Need(report.probeStdoutChars==0 && report.probeStderrChars==0,"probe_unexpected_output");
            Need(held.Length==plan.bytes && Hash(held)==plan.hash,"probe_final_image_binding_failed");report.imageBindingMatched=true;
        }
    }
    public static int Main(string[] args) {
        var report=new Report();WindowsKernelCapture capture=null;
        try {
            Need(args.Length==2 && (args[0]=="--qualify-probe-json" || args[0]=="--validate-json"),"probe_explicit_mode_required");
            var plan=Parse(args[1]);report.nonce=plan.nonce;
            if(args[0]=="--validate-json") {Console.Out.WriteLine(Json.Serialize(new {contract="supermega.windows-kernel-capture.probe-validation.v1",status="PASS_INPUT_SHAPE_ONLY",nonce=plan.nonce,captureModeExecuted=false,authoritative=false,promotionEligible=false}));return 0;}
            bool member;Need(IsProcessInJob(new IntPtr(-1),IntPtr.Zero,out member) && member,"probe_outer_job_required");report.currentJobDetected=true;
            using(var held=new FileStream(plan.image,FileMode.Open,FileAccess.Read,FileShare.Read)) {
                Need(held.Length==plan.bytes && Hash(held)==plan.hash,"probe_image_binding_failed");
                capture=WindowsKernelCapture.Start(plan.root,plan.nonce,30000);
                var armed=capture.Snapshot();Need(armed.armed && armed.created && armed.status=="capturing" && !armed.deadlineExpired,"probe_capture_arming_unproven");
                ExecuteProbe(plan,report,held);
                report.capture=capture.Stop();
                Need(report.capture.status=="candidate_stopped" && report.capture.stopped && report.capture.finalized && !report.capture.requiresRunnerQuarantine && !report.capture.deadlineExpired,"probe_capture_finalization_unproven");
                report.status="PASS_CAPTURE_PROBE_ONLY";
            }
        } catch(WindowsKernelCapture.CaptureError ex) {report.capture=ex.Receipt;report.failure=ex.Message;}
          catch(Exception ex) {report.failure=ex is InvalidOperationException?ex.Message:"probe_internal_error";}
        finally {
            if(capture!=null) {try {report.capture=capture.Stop();}catch {report.requiresRunnerQuarantine=true;}finally {try {capture.Dispose();}catch {report.requiresRunnerQuarantine=true;}}}
            if(report.capture!=null)report.requiresRunnerQuarantine|=report.capture.requiresRunnerQuarantine || !report.capture.stopped || !report.capture.finalized;
            if(report.probeRan && (!report.probeCleanupProven || !report.probePipesDrained))report.requiresRunnerQuarantine=true;
        }
        if(report.requiresRunnerQuarantine || report.failure!=null)report.status="failed";
        Console.Out.WriteLine(Json.Serialize(report));return report.status=="PASS_CAPTURE_PROBE_ONLY"?0:1;
    }
}
