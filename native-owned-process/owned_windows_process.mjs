import { createHash } from 'node:crypto';
import { lstat, open } from 'node:fs/promises';
import { win32 } from 'node:path';
import { spawn } from 'node:child_process';

// This wrapper is not admission authority. The caller must independently
// authorize the helper, source pins, image, arguments and environment.
const REQUEST = 'supermega.windows.owned_process.request.v1';
const RESULT = 'supermega.windows.owned_process.result.v1';
const SHA = /^[a-f0-9]{64}$/;
const fail = code => { throw new Error(code); };
const exact = (value, keys) => value && Object.getPrototypeOf(value) === Object.prototype
  && Object.keys(value).sort().join('\0') === [...keys].sort().join('\0');
const text = (value, maximum) => typeof value === 'string' && value.length <= maximum && !value.includes('\0');
const integer = (value, min, max) => Number.isSafeInteger(value) && value >= min && value <= max;
const digest = value => createHash('sha256').update(value).digest('hex');
export function validatePath(value) {
  if (!text(value, 240) || !/^[a-z]:\\/i.test(value) || /[\/]/.test(value.slice(0,2))
    || value.includes('/') || /[\x00-\x1f\x7f]/.test(value) || value.slice(2).includes(':')
    || win32.normalize(value).toLowerCase() !== value.toLowerCase()) fail('owned_path_invalid');
  const segments = value.slice(3).replace(/\\$/, '').split('\\');
  if (value.length > 3 && segments.some(segment => !segment || /[. ]$/.test(segment)
    || /^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)/i.test(segment))) fail('owned_path_invalid');
  return value;
}
function binding(value) {
  if (!exact(value,['path','bytes','sha256']) || !integer(value.bytes,1,1073741824)
    || !SHA.test(value.sha256 || '')) fail('owned_binding_invalid');
  validatePath(value.path);
}
export function validateRequest(request) {
  if (!exact(request,['contract','nonce','image','sourceBindings','arguments','workingDirectory','environment','timeoutMs','maxOutputBytes'])
    || request.contract !== REQUEST || !/^[a-f0-9]{32}$/.test(request.nonce || '')
    || !integer(request.timeoutMs,1,2400000) || !integer(request.maxOutputBytes,1,1048576)) fail('owned_request_invalid');
  binding(request.image);
  if (!/\.exe$/i.test(request.image.path)) fail('owned_image_extension_invalid');
  if (!Array.isArray(request.sourceBindings) || request.sourceBindings.length > 256) fail('owned_bindings_invalid');
  const seen = new Set([request.image.path.toLowerCase()]);
  for (const row of request.sourceBindings) {
    binding(row); const key = row.path.toLowerCase();
    if (seen.has(key)) fail('owned_duplicate_binding'); seen.add(key);
  }
  validatePath(request.workingDirectory);
  if (!Array.isArray(request.arguments) || request.arguments.length > 128
    || request.arguments.some(value => !text(value,4096))) fail('owned_arguments_invalid');
  if (!request.environment || Object.getPrototypeOf(request.environment) !== Object.prototype
    || Object.keys(request.environment).length > 64) fail('owned_environment_invalid');
  const envNames = new Set(); let characters = 1;
  for (const [key,value] of Object.entries(request.environment)) {
    if (!/^[a-z_][a-z0-9_]{0,63}$/i.test(key) || !text(value,4096)
      || envNames.has(key.toLowerCase())) fail('owned_environment_invalid');
    envNames.add(key.toLowerCase()); characters += key.length + value.length + 2;
  }
  if (!envNames.has('systemroot') || !envNames.has('windir') || characters > 32767) fail('owned_environment_invalid');
  const encoded = JSON.stringify(request);
  if (Buffer.byteLength(encoded,'utf8') > 65536) fail('owned_request_too_large');
  return structuredClone(request);
}
const RESULT_KEYS=['contract','nonce','status','failure','creationTimeJobAssociation','assignedBeforeResume','imageAndPathsHeld','bindingsRecheckedAfterRun','cleanupProven','pipesDrained','sourceBindingCount','ownedProcessId','exitCode','activeProcessesAfterCleanup','stdoutBase64','stderrBase64','stdoutSha256','stderrSha256','stdoutBytes','stderrBytes','elapsedMs','workloadElapsedMs','publisherAuthenticated','collectorComplete','fullDescendantAbsence','authorityGranted','promotionEligible'];
export function validateResult(value, request, helperExit) {
  if (!exact(value,RESULT_KEYS) || value.contract !== RESULT || value.nonce !== request.nonce
    || !['completed','failed'].includes(value.status)
    || helperExit !== (value.status === 'completed' ? 0 : 1)
    || value.sourceBindingCount !== request.sourceBindings.length
    || ['creationTimeJobAssociation','assignedBeforeResume','imageAndPathsHeld','bindingsRecheckedAfterRun','cleanupProven','pipesDrained'].some(key=>typeof value[key]!=='boolean')
    || ['publisherAuthenticated','collectorComplete','fullDescendantAbsence','authorityGranted','promotionEligible'].some(key=>value[key]!==false)
    || !integer(value.elapsedMs,0,request.timeoutMs+20000)
    || (value.workloadElapsedMs!==null && !integer(value.workloadElapsedMs,0,value.elapsedMs))
    || (value.ownedProcessId!==null && !integer(value.ownedProcessId,1,4294967295))
    || (value.exitCode!==null && !integer(value.exitCode,0,4294967295))
    || (value.activeProcessesAfterCleanup!==null && !integer(value.activeProcessesAfterCleanup,0,4294967295))) fail('owned_helper_result_invalid');
  if (value.status==='failed' && (typeof value.failure!=='string' || !/^[a-z0-9_]{1,128}$/.test(value.failure))) fail('owned_failed_evidence_invalid');
  if ((value.ownedProcessId===null && (value.assignedBeforeResume || value.creationTimeJobAssociation || value.exitCode!==null))
    || (value.cleanupProven && ((value.activeProcessesAfterCleanup!==null && value.activeProcessesAfterCleanup!==0)
      || (value.ownedProcessId!==null && value.activeProcessesAfterCleanup!==0)))) fail('owned_cleanup_evidence_invalid');
  let total=0;
  const missing=value.stdoutBase64===null || value.stderrBase64===null;
  if (missing) {
    if (value.status!=='failed' || value.stdoutBase64!==null || value.stderrBase64!==null
      || value.stdoutBytes!==0 || value.stderrBytes!==0 || value.stdoutSha256!==null
      || value.stderrSha256!==null || value.pipesDrained) fail('owned_output_encoding_invalid');
  } else for (const prefix of ['stdout','stderr']) {
    const base64=value[prefix+'Base64'];
    if (typeof base64!=='string' || !/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(base64)) fail('owned_output_encoding_invalid');
    const bytes=Buffer.from(base64,'base64'); total+=bytes.length;
    if (bytes.length!==value[prefix+'Bytes'] || digest(bytes)!==value[prefix+'Sha256']) fail('owned_output_digest_invalid');
  }
  if(total>request.maxOutputBytes) fail('owned_output_limit_invalid');
  if(value.status==='completed' && (value.failure!==null || value.exitCode!==0
    || !integer(value.workloadElapsedMs,0,request.timeoutMs-1)
    || value.ownedProcessId===null || value.creationTimeJobAssociation!==true
    || value.assignedBeforeResume!==true || value.imageAndPathsHeld!==true
    || value.bindingsRecheckedAfterRun!==true || value.cleanupProven!==true
    || value.pipesDrained!==true || value.activeProcessesAfterCleanup!==0)) fail('owned_completed_evidence_missing');
  return value;
}
async function heldHelper(value) {
  binding(value); if (!/\.exe$/i.test(value.path)) fail('owned_helper_extension_invalid');
  const beforePath = await lstat(value.path);
  if (!beforePath.isFile() || beforePath.isSymbolicLink() || beforePath.size !== value.bytes
    || value.bytes > 16777216) fail('owned_helper_file_invalid');
  const handle = await open(value.path,'r');
  try {
    const before = await handle.stat();
    if (before.ino !== beforePath.ino || before.dev !== beforePath.dev || before.size !== value.bytes) fail('owned_helper_changed');
    const sha = createHash('sha256'); let seen = 0;
    for await (const chunk of handle.createReadStream({autoClose:false})) {
      seen += chunk.length; if (seen > value.bytes) fail('owned_helper_changed'); sha.update(chunk);
    }
    const after = await handle.stat();
    if (seen !== value.bytes || sha.digest('hex') !== value.sha256 || before.mtimeMs !== after.mtimeMs
      || before.ino !== after.ino || before.size !== after.size) fail('owned_helper_changed');
    return handle;
  } catch (error) { await handle.close(); throw error; }
}
// Stream/lifecycle receiver only: it neither creates a process nor establishes
// a Windows capability or admission authority. The real factory below supplies
// its actual ChildProcess; source tests may supply synthetic event streams.
export function observeOwnedHelperStream(child,accepted,signal,timing={cleanupMs:1000,graceMs:6000,paddingMs:10000}) {
  return new Promise((resolve,reject) => {
      let timer, grace, killWait, settled = false, cancelled = false, overflow = false, terminalError = null, killAttempted = false;
      let spawned = Number.isInteger(child.pid) && child.pid > 0;
      const output = []; let outputBytes = 0, errorBytes = 0;
      const settle = (error,value) => {
        if(settled) return; settled = true;
        clearTimeout(timer); clearTimeout(grace); clearTimeout(killWait);
        signal?.removeEventListener('abort',cancel);
        if(error) reject(error); else resolve(value);
      };
      const killOwnedHelper = () => {
        if(settled) return;
        terminalError ||= 'owned_helper_cleanup_unproven';
        // ChildProcess owns this handle. No PID lookup or unrelated termination.
        if(!killWait) killWait = setTimeout(()=>settle(new Error('owned_helper_cleanup_unproven')),timing.cleanupMs);
        if(killAttempted) return; killAttempted = true;
        try { child.kill(); } catch {}
      };
      const cancel = () => {
        if(cancelled || settled) return; cancelled = true;
        if(child?.stdin.writable) child.stdin.write('cancel:'+accepted.nonce+'\n',()=>{});
        grace = setTimeout(killOwnedHelper,timing.graceMs);
      };
      try {
        child.once('spawn',()=>{spawned=true;});
        child.on('error',()=>{
          if(settled) return;
          if(!spawned) { settle(new Error('owned_helper_start_failed')); return; }
          // A post-spawn error may report a failed kill. Keep ownership and
          // its bounded cleanup path; never misclassify it as no process.
          terminalError='owned_helper_cleanup_unproven'; killOwnedHelper();
        });
        child.stdin.on('error',()=>{ terminalError ||= 'owned_helper_input_failed'; killOwnedHelper(); });
        child.stdout.on('error',()=>{ terminalError='owned_helper_cleanup_unproven'; killOwnedHelper(); });
        child.stderr.on('error',()=>{ terminalError='owned_helper_cleanup_unproven'; killOwnedHelper(); });
        child.stdout.on('data',chunk=>{ outputBytes += chunk.length; if(outputBytes<=2*1048576) output.push(chunk); else {overflow=true;killOwnedHelper();} });
        child.stderr.on('data',chunk=>{ errorBytes += chunk.length; if(errorBytes>16384) {overflow=true;killOwnedHelper();} });
        child.once('close',code=>{
          if(settled) return;
          try {
            if(overflow || terminalError || errorBytes>0) fail(terminalError || 'owned_helper_protocol_failed');
            let value;
            try { value=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(Buffer.concat(output))); }
            catch { fail('owned_helper_protocol_failed'); }
            validateResult(value,accepted,code); settle(null,value);
          } catch(error) { settle(error); }
        });
        timer=setTimeout(cancel,accepted.timeoutMs+timing.paddingMs);
        signal?.addEventListener('abort',cancel,{once:true});
        child.stdin.write(JSON.stringify(accepted)+'\n',error=>{if(error) terminalError ||= 'owned_helper_input_failed';});
        if(signal?.aborted) cancel();
      } catch(error) { if(spawned) { terminalError="owned_helper_cleanup_unproven"; killOwnedHelper(); } else settle(new Error("owned_helper_start_failed")); }
    });
}
export async function invokeOwnedProcess({helper,request,signal}) {
  // This is a real Windows-only bridge, with no injected fake execution port.
  if (process.platform !== 'win32') fail('owned_windows_required');
  const accepted = validateRequest(request);
  if (signal?.aborted) fail('owned_cancelled_before_spawn');
  const helperHandle = await heldHelper(helper);
  try {
    const systemRoot = process.env.SystemRoot || process.env.SYSTEMROOT;
    if (!systemRoot) fail('owned_helper_systemroot_missing');
    const environment = {SystemRoot:systemRoot,WINDIR:systemRoot};
    // Provider credentials, NODE_OPTIONS and the parent PATH are not inherited.
    const child=spawn(helper.path,[],{windowsHide:true,shell:false,cwd:accepted.workingDirectory,env:environment,stdio:['pipe','pipe','pipe']});
    return await observeOwnedHelperStream(child,accepted,signal);
  } finally { await helperHandle.close(); }
}
