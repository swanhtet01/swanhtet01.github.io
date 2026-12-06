import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {validatePath,validateRequest,validateResult,observeOwnedHelperStream} from './owned_windows_process.mjs';
import {EventEmitter} from 'node:events';

const sha=bytes=>createHash('sha256').update(bytes).digest('hex');
const binding=(path='C:\\qa\\fixture.exe')=>({path,bytes:1234,sha256:'a'.repeat(64)});
function request(){return {contract:'supermega.windows.owned_process.request.v1',nonce:'b'.repeat(32),image:binding(),sourceBindings:[binding('C:\\qa\\source.mjs')],arguments:['','plain','two words','trailing\\','embedded"quote'],workingDirectory:'C:\\qa',environment:{SystemRoot:'C:\\Windows',WINDIR:'C:\\Windows'},timeoutMs:1000,maxOutputBytes:1024};}
function result(input=request()){const stdout=Buffer.from('bounded\n'),stderr=Buffer.alloc(0);return {contract:'supermega.windows.owned_process.result.v1',nonce:input.nonce,status:'completed',failure:null,sourceBindingCount:input.sourceBindings.length,ownedProcessId:1234,elapsedMs:20,workloadElapsedMs:10,creationTimeJobAssociation:true,exitCode:0,assignedBeforeResume:true,imageAndPathsHeld:true,bindingsRecheckedAfterRun:true,cleanupProven:true,pipesDrained:true,activeProcessesAfterCleanup:0,stdoutBase64:stdout.toString('base64'),stderrBase64:'',stdoutBytes:stdout.length,stderrBytes:0,stdoutSha256:sha(stdout),stderrSha256:sha(stderr),publisherAuthenticated:false,collectorComplete:false,fullDescendantAbsence:false,authorityGranted:false,promotionEligible:false};}

test('accepts a canonical bounded explicit request and returns a detached copy',()=>{const source=request(),value=validateRequest(source);assert.deepEqual(value,source);value.arguments.push('new');assert.notDeepEqual(value,source);});
for(const path of ['fixture.exe','C:fixture.exe','\\\\host\\share\\tool.exe','\\\\?\\C:\\tool.exe','C:\\qa\\..\\tool.exe','C:\\qa\\tool.exe:stream','C:\\qa\\NUL.exe','C:\\qa\\tool.','C:\\qa\\tool ','C:/qa/tool.exe','C:\\qa\\\u0001bad.exe'])test('rejects unsafe path '+JSON.stringify(path),()=>assert.throws(()=>validatePath(path),/owned_path_invalid/));
test('accepts fixed-drive canonical root syntax without claiming drive type',()=>assert.equal(validatePath('C:\\'),'C:\\'));
for(const field of ['timeoutMs','maxOutputBytes'])for(const value of [0,-1,1.5,Number.MAX_SAFE_INTEGER])test('rejects unbounded numeric '+field+' '+value,()=>{const input=request();input[field]=value;assert.throws(()=>validateRequest(input),/owned_request_invalid/);});
test('rejects unknown top-level keys',()=>{const input=request();input.authorized=true;assert.throws(()=>validateRequest(input),/owned_request_invalid/);});
test('rejects digest masquerading as execution authorization',()=>{const input=request();input.image.approved=true;assert.throws(()=>validateRequest(input),/owned_binding_invalid/);});
test('rejects null-terminated arguments',()=>{const input=request();input.arguments=['ok\0bad'];assert.throws(()=>validateRequest(input),/owned_arguments_invalid/);});
test('rejects case-insensitive duplicate source/image binding',()=>{const input=request();input.sourceBindings=[binding('c:\\QA\\FIXTURE.exe')];assert.throws(()=>validateRequest(input),/owned_duplicate_binding/);});
test('requires explicit SystemRoot and WINDIR',()=>{const input=request();delete input.environment.SystemRoot;assert.throws(()=>validateRequest(input),/owned_environment_invalid/);});
test('rejects case-folded duplicate environment keys',()=>{const input=request();input.environment.systemroot='C:\\elsewhere';assert.throws(()=>validateRequest(input),/owned_environment_invalid/);});
test('rejects malformed environment names without reading parent credentials',()=>{const input=request();input.environment['=C:']='bad';assert.throws(()=>validateRequest(input),/owned_environment_invalid/);});
test('accepts bounded authenticated-helper result shape without authority claims',()=>{const input=request();assert.equal(validateResult(result(input),input,0).status,'completed');});
for(const field of ['publisherAuthenticated','collectorComplete','fullDescendantAbsence','authorityGranted','promotionEligible'])test('rejects unsupported authority '+field,()=>{const input=request(),value=result(input);value[field]=true;assert.throws(()=>validateResult(value,input,0),/owned_helper_result_invalid/);});
for(const field of ['assignedBeforeResume','imageAndPathsHeld','bindingsRecheckedAfterRun','cleanupProven','pipesDrained'])test('rejects completion with missing '+field,()=>{const input=request(),value=result(input);value[field]=false;assert.throws(()=>validateResult(value,input,0),/owned_completed_evidence_missing/);});
test('rejects completion with remaining owned job processes',()=>{const input=request(),value=result(input);value.activeProcessesAfterCleanup=1;assert.throws(()=>validateResult(value,input,0),/owned_cleanup_evidence_invalid/);});
test('rejects substituted nonce',()=>{const input=request(),value=result(input);value.nonce='c'.repeat(32);assert.throws(()=>validateResult(value,input,0),/owned_helper_result_invalid/);});
test('rejects contradictory helper exit code',()=>{const input=request();assert.throws(()=>validateResult(result(input),input,1),/owned_helper_result_invalid/);});
test('rejects output corruption',()=>{const input=request(),value=result(input);value.stdoutBase64=Buffer.from('changed\n').toString('base64');assert.throws(()=>validateResult(value,input,0),/owned_output_digest_invalid/);});
test('rejects output exceeding shared byte ceiling',()=>{const input=request(),value=result(input);input.maxOutputBytes=1;assert.throws(()=>validateResult(value,input,0),/owned_output_limit_invalid/);});
test('retains a failed launch as failed with cleanup unproven',()=>{const input=request(),value=result(input);Object.assign(value,{status:'failed',failure:'process_create_win32_5',cleanupProven:false,pipesDrained:false,stdoutBase64:null,stderrBase64:null,stdoutBytes:0,stderrBytes:0,stdoutSha256:null,stderrSha256:null});assert.equal(validateResult(value,input,1).status,'failed');});

// These tests exercise request/result validation only. They do not execute the
// C# helper, verify kernel handle behavior, or satisfy Windows runtime cases.
// Native launch, failed assignment, deadline, cancellation, output overflow,
// owned-job cleanup and adversarial path races are explicitly NOT RUN here.

for(const workloadElapsedMs of [null,NaN,-1,1000,1001])test('rejects completed result without within-deadline work proof '+workloadElapsedMs,()=>{const input=request(),value=result(input);value.workloadElapsedMs=workloadElapsedMs;assert.throws(()=>validateResult(value,input,0),/owned_(?:completed_evidence_missing|helper_result_invalid)/);});

function failed(){return {...result(),status:'failed',failure:'owned_process_deadline',exitCode:null};}
test('rejects failed result with an omitted cleanup field',()=>{const value=failed();delete value.cleanupProven;assert.throws(()=>validateResult(value,request(),1),/owned_helper_result_invalid/);});
test('rejects failed result with string cleanup flag',()=>{const value=failed();value.cleanupProven='true';assert.throws(()=>validateResult(value,request(),1),/owned_helper_result_invalid/);});
test('rejects failed result claiming cleanup while job remains active',()=>{const value=failed();value.activeProcessesAfterCleanup=1;assert.throws(()=>validateResult(value,request(),1),/owned_cleanup_evidence_invalid/);});
test('rejects failed result claiming cleanup without owned-job accounting',()=>{const value=failed();value.activeProcessesAfterCleanup=null;assert.throws(()=>validateResult(value,request(),1),/owned_cleanup_evidence_invalid/);});
test('rejects a failed result without a failure reason',()=>{const value=failed();value.failure=null;assert.throws(()=>validateResult(value,request(),1),/owned_failed_evidence_invalid/);});
test('rejects extra result keys that could imply authority',()=>{const value=failed();value.approved=true;assert.throws(()=>validateResult(value,request(),1),/owned_helper_result_invalid/);});
test('rejects completed result without creation-time job association',()=>{const value=result();value.creationTimeJobAssociation=false;assert.throws(()=>validateResult(value,request(),0),/owned_completed_evidence_missing/);});

// Synthetic Node lifecycle tests. These do not execute a Windows helper or
// turn caller-supplied events into authenticated process evidence.
class SyntheticChild extends EventEmitter {
 constructor(started=true){super();this.pid=started?1234:undefined;this.stdout=new EventEmitter();this.stderr=new EventEmitter();this.stdin=new EventEmitter();this.stdin.writable=true;this.stdin.write=(data,done)=>{queueMicrotask(()=>done?.(null));return true;};this.killCalls=0;}
 kill(){this.killCalls++;this.emit('error',new Error('synthetic failed kill'));return false;}
}
const shortTiming={cleanupMs:30,graceMs:10,paddingMs:10000};
test('pre-spawn error is classified as start failure without a kill',async()=>{
 const child=new SyntheticChild(false);const pending=observeOwnedHelperStream(child,request(),undefined,shortTiming);
 child.emit('error',new Error('synthetic failed spawn'));
 await assert.rejects(pending,/owned_helper_start_failed/);assert.equal(child.killCalls,0);
});
test('failed post-spawn kill retains bounded cleanup instead of settling as start failure',async()=>{
 const child=new SyntheticChild(true);let settled=false;
 const pending=observeOwnedHelperStream(child,request(),undefined,shortTiming);pending.then(()=>{settled=true;},()=>{settled=true;});
 child.emit('error',new Error('synthetic post-spawn kill error'));await Promise.resolve();
 assert.equal(settled,false);assert.equal(child.killCalls,1);
 await assert.rejects(pending,/owned_helper_cleanup_unproven/);assert.equal(child.killCalls,1);
});
test('post-spawn error plus later close remains cleanup-unproven and never start-failed',async()=>{
 const child=new SyntheticChild(true);const pending=observeOwnedHelperStream(child,request(),undefined,shortTiming);
 child.emit('error',new Error('synthetic failed kill'));child.emit('close',1);
 await assert.rejects(pending,/owned_helper_cleanup_unproven/);assert.equal(child.killCalls,1);
});
test('ordinary stream result remains bound to nonce and completed-result checks',async()=>{
 const child=new SyntheticChild(true);const input=request();const pending=observeOwnedHelperStream(child,input,undefined,shortTiming);
 child.stdout.emit('data',Buffer.from(JSON.stringify(result(input))+'\n'));child.emit('close',0);
 const value=await pending;assert.equal(value.status,'completed');assert.equal(value.authorityGranted,false);assert.equal(child.killCalls,0);
});

for(const stream of ['stdin','stdout','stderr'])test('post-spawn '+stream+' stream error retains owned bounded cleanup',async()=>{
 const child=new SyntheticChild(true);const pending=observeOwnedHelperStream(child,request(),undefined,shortTiming);
 child[stream].emit('error',new Error('synthetic pipe failure'));
 await assert.rejects(pending,/owned_helper_cleanup_unproven/);assert.equal(child.killCalls,1);
});
