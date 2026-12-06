using System;
using System.Collections.Generic;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;

// Internal CI calibration host. The capture flag expresses intent, NOT
// authorization. Only the independently admitted isolated-runner caller may use
// it. No command-line flag establishes host eligibility or grants authority.
internal static class WindowsKernelCaptureHost
{
    static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength=8192, RecursionLimit=8 };
    sealed class Plan { internal string nonce, root; internal int deadline; }
    sealed class Command { internal volatile string value; }
    static void Need(bool value,string code) { if(!value)throw new InvalidOperationException(code); }
    static Plan Parse(string json) {
        Need(json != null && json.Length <= 4096,"capture_host_request_too_large");
        var map=Json.DeserializeObject(json) as Dictionary<string,object>;
        Need(map != null && map.Count==4 && map.ContainsKey("contract") && map.ContainsKey("nonce") && map.ContainsKey("workRoot") && map.ContainsKey("deadlineMs"),"capture_host_request_keys_invalid");
        Need(map["contract"] as string == "supermega.windows-kernel-capture.request.v1","capture_host_contract_invalid");
        string nonce=map["nonce"] as string; WindowsKernelCapture.ValidateNonce(nonce);
        string root=map["workRoot"] as string;
        Need(root != null && root.Length>0 && root.Length<=240 && root.IndexOf('\0')<0,"capture_host_root_invalid");
        Need(map["deadlineMs"] is int || map["deadlineMs"] is long,"capture_host_deadline_invalid");
        long timeout=Convert.ToInt64(map["deadlineMs"]);
        Need(timeout>=1000 && timeout<=2400000,"capture_host_deadline_invalid");
        return new Plan { nonce=nonce,root=root,deadline=(int)timeout };
    }
    static string ReadCommand() {
        var text=new StringBuilder();
        for(;;) { int c=Console.In.Read(); if(c<0)return "eof"; if(c=='\n')return text.ToString().TrimEnd('\r'); if(text.Length>=64)return "overlong"; text.Append((char)c); }
    }
    static void Emit(object value) { Console.Out.WriteLine(Json.Serialize(value)); Console.Out.Flush(); }
    public static int Main(string[] args) {
        Console.InputEncoding=new UTF8Encoding(false,true); Console.OutputEncoding=new UTF8Encoding(false,true);
        WindowsKernelCapture capture=null;
        try {
            Need(args.Length==2 && (args[0]=="--capture-session-json" || args[0]=="--validate-json"),"capture_host_explicit_mode_required");
            var plan=Parse(args[1]);
            if(args[0]=="--validate-json") {
                Emit(new {contract="supermega.windows-kernel-capture.host-validation.v1",status="PASS_INPUT_SHAPE_ONLY",nonce=plan.nonce,etwSessionControlInvoked=false,authoritative=false,promotionEligible=false});return 0;
            }
            // Caller authorization/isolation/tooling preflight is external.
            // This executable is never a merchant/customer app entry point.
            using(var signal=new ManualResetEvent(false)) {
                var command=new Command();
                var reader=new Thread(delegate() {
                    try { command.value=ReadCommand(); } catch { command.value="input_error"; }
                    finally { try { signal.Set(); } catch(ObjectDisposedException) {} }
                });reader.IsBackground=true;
                capture=WindowsKernelCapture.Start(plan.root,plan.nonce,plan.deadline);
                reader.Start();
                var armed=capture.Snapshot();
                Need(armed.created && armed.armed && !armed.deadlineExpired && armed.status=="capturing","capture_host_arming_unproven");
                Emit(new {contract="supermega.windows-kernel-capture.host-event.v1",phase="armed",nonce=plan.nonce,receipt=armed,authoritative=false,promotionEligible=false});
                string reason=null;
                while(!signal.WaitOne(50)) {
                    var current=capture.Snapshot();
                    if(current.deadlineExpired || current.stopAttempted) {reason="deadline_or_early_stop";break;}
                }
                if(reason==null)reason=command.value=="stop:"+plan.nonce?"requested_stop":command.value=="cancel:"+plan.nonce?"cancelled":"input_closed_or_invalid";
                var result=capture.Stop();
                bool consistent=reason=="requested_stop" && result.status=="candidate_stopped" && result.stopped && result.finalized && !result.requiresRunnerQuarantine && !result.deadlineExpired;
                Emit(new {contract="supermega.windows-kernel-capture.host-event.v1",phase="stopped",nonce=plan.nonce,status=consistent?"candidate_stopped":"failed",reason=reason,receipt=result,authoritative=false,promotionEligible=false});
                return consistent?0:1;
            }
        } catch(WindowsKernelCapture.CaptureError ex) {
            Emit(new {contract="supermega.windows-kernel-capture.host-event.v1",phase="failed",status="failed",failure=ex.Message,receipt=ex.Receipt,authoritative=false,promotionEligible=false});return 1;
        } catch(Exception ex) {
            WindowsKernelCapture.Receipt cleanup=null;
            if(capture!=null) { try { cleanup=capture.Stop(); } catch {} }
            Emit(new {contract="supermega.windows-kernel-capture.host-event.v1",phase="failed",status="failed",failure=ex is InvalidOperationException?ex.Message:"capture_host_invalid_request_or_internal_error",receipt=cleanup,authoritative=false,promotionEligible=false});return 1;
        } finally {if(capture!=null)capture.Dispose();}
    }
}
