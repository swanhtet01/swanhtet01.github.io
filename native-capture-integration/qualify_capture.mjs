import {readFile,writeFile,mkdtemp,realpath} from 'node:fs/promises';
import {createHash,randomBytes,randomUUID} from 'node:crypto';
import path from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
const HEX=/^[0-9a-f]{64}$/;
const UUID=/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const sha=b=>createHash('sha256').update(b).digest('hex');
const need=(ok,code)=>{if(!ok)throw new Error(code);};
const integer=(n,min=0,max=Number.MAX_SAFE_INTEGER)=>Number.isSafeInteger(n)&&n>=min&&n<=max;
function nonauthoritative(value){need(value&&value.authoritative===false&&value.promotionEligible===false&&value.collectorComplete===false,'native_authority_fields_invalid');}
export function validateProbe(probe,nonce){
 need(UUID.test(nonce),'capture_nonce_invalid');nonauthoritative(probe);
 need(probe.contract==='supermega.windows-kernel-capture.probe.v1'&&probe.nonce===nonce&&probe.status==='PASS_CAPTURE_PROBE_ONLY'&&probe.failure===null,'capture_probe_failed');
 need(probe.currentJobDetected===true&&probe.childJobDetected===true&&probe.probeRan===true&&probe.imageBindingMatched===true&&probe.probeCleanupProven===true&&probe.probePipesDrained===true&&!probe.requiresRunnerQuarantine,'capture_probe_ownership_or_cleanup_unproven');
 need(integer(probe.probeProcessId,1,0xffffffff)&&probe.probeExitCode===0&&integer(probe.probeElapsedMs,0,13000)&&probe.probeStdoutChars===0&&probe.probeStderrChars===0,'capture_probe_execution_invalid');
 need(probe.workloadComplete===false&&probe.fullDescendantCorrelation===false&&probe.etlReaderRun===false,'capture_probe_claim_invalid');
 const c=probe.capture;nonauthoritative(c);
 need(c.contract==='supermega.windows-kernel-capture.result.v1'&&c.nonce===nonce&&UUID.test(c.sessionId)&&c.status==='candidate_stopped'&&c.failure===null&&c.captureName==='capture.etl','capture_stop_identity_invalid');
 for(const k of ['created','armed','stopAttempted','identityMatched','configurationMatched','stopped','fileMeasured','finalized'])need(c[k]===true,'capture_stop_'+k+'_unproven');
 for(const k of ['deadlineExpired','requiresRunnerQuarantine','stopUncertain','workloadComplete','fullDescendantCorrelation'])need(c[k]===false,'capture_stop_'+k+'_invalid');
 need(c.startStatus===0&&c.queryStatus===0&&c.stopStatus===0&&c.eventsLost===0&&c.logBuffersLost===0&&c.realTimeBuffersLost===0,'capture_stop_native_status_or_loss');
 need(integer(c.buffersWritten,1,0xffffffff)&&integer(c.traceBytes,1,268435456)&&HEX.test(c.traceSha256),'capture_trace_binding_invalid');
 return c;
}
export function validateDrain(reader,nonce,capture){
 nonauthoritative(reader);
 need(reader.contract==='supermega.windows-etl-file-probe.v1'&&reader.nonce===nonce&&reader.status==='candidate_consistent'&&reader.failure===null,'capture_reader_failed');
 need(reader.sessionControlInvoked===false&&reader.callbackFailure===false,'capture_reader_control_or_callback_invalid');
 for(const k of ['headerRead','headerFinalized','processTraceReturnedSuccess','closeTraceReturnedSuccess','bufferCountsEqual','traceBytesHeld','bindingsRecheckedAfterRun'])need(reader[k]===true,'capture_reader_'+k+'_unproven');
 need(reader.traceSha256===capture.traceSha256&&reader.traceBytes===capture.traceBytes,'capture_reader_input_binding_mismatch');
 need(reader.processTraceStatus===0&&reader.closeTraceStatus===0&&reader.eventsLost===0&&reader.buffersLost===0,'capture_reader_native_status_or_loss');
 need(integer(reader.buffersRead,1,0xffffffff)&&reader.buffersRead===reader.buffersWritten&&reader.buffersWritten===capture.buffersWritten&&integer(reader.bufferCallbacks,1)&&integer(reader.recordCallbacks,1),'capture_reader_counts_mismatch');
 need(reader.tracePointerSize===8&&integer(reader.headerLogFileMode,0,0xffffffff)&&(reader.headerLogFileMode&0x10e)===0,'capture_reader_mode_invalid');
 return true;
}
async function binding(filename){const canonical=await realpath(filename);need(canonical.toLowerCase()===path.resolve(filename).toLowerCase(),'capture_source_not_canonical');const data=await readFile(canonical);return {path:canonical,bytes:data.length,sha256:sha(data)};}
async function runnerAdmission(head){
 need(process.platform==='win32'&&process.arch==='x64','capture_windows_x64_only');
 need(/^[a-f0-9]{40}$/.test(head)&&process.env.EXACT_SHA===head,'capture_exact_head_required');
 const e=process.env;need(e.GITHUB_ACTIONS==='true'&&e.RUNNER_ENVIRONMENT==='github-hosted'&&e.RUNNER_OS==='Windows'&&e.GITHUB_REPOSITORY==='swanhtet01/swanhtet01.github.io'&&e.GITHUB_JOB==='observer-probe'&&e.GITHUB_EVENT_NAME==='pull_request'&&e.GITHUB_RUN_ATTEMPT==='1'&&e.GITHUB_ACTOR_ID==='98728123','capture_existing_observer_lane_required');
 const event=JSON.parse(await readFile(e.GITHUB_EVENT_PATH,'utf8'));
 need(event.action==='labeled'&&event.label?.name==='pg17-observer-probe'&&event.sender?.id===98728123&&event.sender?.type==='User'&&event.repository?.full_name===e.GITHUB_REPOSITORY,'capture_event_actor_invalid');
 const p=event.pull_request;need(p?.number===752&&p.state==='open'&&p.draft===true&&p.base?.ref==='codex/shop-main-integration-20261022'&&p.head?.sha===head&&p.head?.repo?.full_name===e.GITHUB_REPOSITORY,'capture_event_pr_invalid');
 // The integrating workflow must independently verify checkout/head, clean
 // source, private isolated host, compiler provenance and source postimages.
 // These environment guards do not attest a runner or grant authority.
}
export async function qualifyCapture(options={}){
 need(options.mode==='internal-where-capture-v1','capture_explicit_mode_required');
 await runnerAdmission(options.sourceHead);
 const nonce=randomUUID();const windows=path.win32.normalize('C:/Windows');const env={SystemRoot:windows,WINDIR:windows};
 need(options.signal&&!options.signal.aborted,'capture_external_abort_signal_required');
 const helper=await binding(options.helperPath);need(helper.sha256==='b714404f8f71afcbe258c5705d9db22420cca4ab0f54eb6950e0e0d2f62a258f','capture_helper_digest_invalid');
 const bridge=await binding(options.bridgePath);need(bridge.sha256==='512c222e8d6f0f32174fd70e879f078a91fc51128afadfd6ed3b5dd545d3b40a','capture_bridge_digest_invalid');
 const {invokeOwnedProcess}=await import(pathToFileURL(bridge.path).href);
 const qualifier=await binding(options.qualifierPath),reader=await binding(options.readerPath),probeImage=await binding(path.win32.normalize('C:/Windows/System32/where.exe'));
 need(reader.sha256==='0e4868c7fad8a04b56b3b63a777e3efc1959a7bf40858fcc747e8ffd62a2e306','capture_reader_digest_invalid');
 // Values must come from the source-reviewed compiler manifest, not hashes
 // freshly calculated as an approval substitute by an untrusted caller.
 need(qualifier.sha256===options.expectedQualifierSha256&&HEX.test(options.expectedQualifierSha256),'capture_qualifier_digest_invalid');
 need(Array.isArray(options.sourceBindings)&&options.sourceBindings.length>=3&&options.sourceBindings.length<=240,'capture_source_manifest_missing');
 const sources=[];for(const declared of options.sourceBindings){const actual=await binding(declared.path);need(actual.bytes===declared.bytes&&actual.sha256===declared.sha256,'capture_source_manifest_mismatch');sources.push(actual);}
 for(const name of ['WindowsKernelCapture.cs','WindowsKernelCaptureProbe.cs','WindowsEtlFileReader.cs','WindowsOwnedProcess.cs'])need(sources.filter(x=>path.basename(x.path)===name).length===1,'capture_source_manifest_required_postimage_missing');
 sources.push(await binding(fileURLToPath(import.meta.url)),bridge,probeImage);
 const workRoot=await mkdtemp(path.join(process.env.RUNNER_TEMP,'supermega-capture-private-'));
 async function owned(image,args,extra,timeoutMs){
  const result=await invokeOwnedProcess({helper,signal:options.signal,request:{contract:'supermega.windows.owned_process.request.v1',nonce:randomBytes(16).toString('hex'),image,sourceBindings:[...sources,...extra],arguments:args,workingDirectory:workRoot,environment:env,timeoutMs,maxOutputBytes:16384}});
  need(result.status==='completed'&&result.exitCode===0&&result.creationTimeJobAssociation===true&&result.assignedBeforeResume===true&&result.imageAndPathsHeld===true&&result.bindingsRecheckedAfterRun===true&&result.cleanupProven===true&&result.pipesDrained===true&&result.activeProcessesAfterCleanup===0,'capture_owned_execution_unproven');
  need(result.stderrBytes===0,'capture_owned_stderr_nonempty');
  return JSON.parse(Buffer.from(result.stdoutBase64,'base64').toString('utf8'));
 }
 try{
  const probe=await owned(qualifier,['--qualify-probe-json',JSON.stringify({contract:'supermega.windows-kernel-capture.probe-request.v1',nonce,workRoot,probeImage:probeImage.path,probeSha256:probeImage.sha256,probeBytes:probeImage.bytes})],[],45000);
  const capture=validateProbe(probe,nonce);
  const trace=await binding(path.join(workRoot,'capture.etl'));need(trace.sha256===capture.traceSha256&&trace.bytes===capture.traceBytes,'capture_stopped_file_changed');
  const drain=await owned(reader,['--request-json',JSON.stringify({contract:'supermega.windows.etl_file_reader.request.v1',nonce,trace,timeoutMs:30000})],[trace],45000);
  validateDrain(drain,nonce,capture);
  const report={contract:'supermega.windows-capture-drain.qualification.v1',status:'PASS_NATIVE_CAPTURE_AND_DRAIN_ONLY',sourceHead:options.sourceHead,nonce,tooling:{helperSha256:helper.sha256,qualifierSha256:qualifier.sha256,readerSha256:reader.sha256,bridgeSha256:bridge.sha256,probeSha256:probeImage.sha256,sourcePostimages:sources.map(x=>({name:path.basename(x.path),bytes:x.bytes,sha256:x.sha256}))},probe,capture,drain,authoritative:false,promotionEligible:false,collectorComplete:false,workloadComplete:false,fullDescendantCorrelation:false,postgresRun:false,appRun:false};
  await writeFile(path.join(workRoot,'QUALIFICATION.json'),JSON.stringify(report,null,2)+'\n',{flag:'wx'});
  return {report,privateWorkRoot:workRoot};
 }catch(error){
  await writeFile(path.join(workRoot,'QUARANTINE.json'),JSON.stringify({contract:'supermega.windows-capture-drain.quarantine.v1',sourceHead:options.sourceHead,nonce,requiresRunnerQuarantine:true,status:'INCONCLUSIVE',authorityGranted:false,promotionEligible:false})+'\n',{flag:'wx'}).catch(()=>{});
  throw new Error('capture_qualification_failed_runner_quarantine_required',{cause:error});
 }
}
