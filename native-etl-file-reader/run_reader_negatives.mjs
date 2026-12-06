import {readFile,writeFile,stat} from 'node:fs/promises';
import {createHash,randomBytes} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import assert from 'node:assert/strict';
import {invokeOwnedProcess} from '../native-owned-process/owned_windows_process.mjs';
const root=path.dirname(fileURLToPath(import.meta.url));
const hash=bytes=>createHash('sha256').update(bytes).digest('hex');
const binding=async filename=>{const bytes=await readFile(filename);return {path:filename,bytes:bytes.length,sha256:hash(bytes)};};
export async function verifyOwnedBridgeBinding(){
 const bridge=await binding(path.join(root,'..','native-owned-process','owned_windows_process.mjs'));
 assert.equal(bridge.sha256,'512c222e8d6f0f32174fd70e879f078a91fc51128afadfd6ed3b5dd545d3b40a');
 return bridge;
}
export async function runReaderNegatives(){
const helper=await binding(path.join(root,'WindowsOwnedProcess.exe'));
const image=await binding(path.join(root,'WindowsEtlFileReader.exe'));
assert.equal(helper.sha256,'b714404f8f71afcbe258c5705d9db22420cca4ab0f54eb6950e0e0d2f62a258f');
assert.equal(image.sha256,'0e4868c7fad8a04b56b3b63a777e3efc1959a7bf40858fcc747e8ffd62a2e306');
const bridge=await verifyOwnedBridgeBinding();
const fixture=path.join(root,'artifacts','invalid.etl');
await writeFile(fixture,Buffer.from('SUPERMEGA_INVALID_ETL_DATA_ONLY\n','utf8'),{flag:'wx'});
const trace=await binding(fixture);
const sourceBindings=[trace,bridge,await binding(path.join(root,'WindowsEtlFileReader.cs')),await binding(fileURLToPath(import.meta.url))];
const rows=[];
async function run(name,args,expectedFailure) {
  const request={contract:'supermega.windows.owned_process.request.v1',nonce:randomBytes(16).toString('hex'),image,sourceBindings,arguments:args,workingDirectory:root,environment:{SystemRoot:'C:\\Windows',WINDIR:'C:\\Windows'},timeoutMs:15000,maxOutputBytes:4096};
  const outer=await invokeOwnedProcess({helper,request});
  assert.equal(outer.cleanupProven,true);assert.equal(outer.pipesDrained,true);assert.equal(outer.bindingsRecheckedAfterRun,true);assert.equal(outer.activeProcessesAfterCleanup,0);
  const stdout=Buffer.from(outer.stdoutBase64,'base64').toString('utf8');
  const reader=JSON.parse(stdout);
  assert.equal(reader.authoritative,false);assert.equal(reader.promotionEligible,false);
  if(expectedFailure===null) {assert.equal(outer.status,'completed');assert.equal(reader.status,'PASS_LAYOUT_ONLY');}
  else {
    assert.equal(outer.status,'failed');assert.equal(outer.failure,'owned_process_exit_nonzero');
    assert.equal(reader.contract,'supermega.windows-etl-file-probe.v1');assert.equal(reader.status,'failed');
    assert.match(reader.failure,expectedFailure);assert.equal(reader.processTraceReturnedSuccess,false);assert.equal(reader.closeTraceReturnedSuccess,false);
    assert.equal(reader.collectorComplete,false);assert.equal(reader.sessionControlInvoked,false);
  }
  rows.push({name,status:'PASS_OFFLINE_FIXTURE_ONLY',outer,reader});
}
const request={contract:'supermega.windows.etl_file_reader.request.v1',nonce:'01234567-89ab-4cde-8123-456789abcdef',trace,timeoutMs:5000};
const args=value=>['--request-json',JSON.stringify(value)];
await run('managed_layout_only',['--layout-check'],null);
await run('bad_digest_denied_before_OpenTrace',args({...request,trace:{...trace,sha256:'0'.repeat(64)}}),/^binding_digest_mismatch$/);
await run('bad_size_denied_before_OpenTrace',args({...request,trace:{...trace,bytes:trace.bytes+1}}),/^binding_size_mismatch$/);
await run('malformed_ETL_native_OpenTrace_rejection',args(request),/^open_trace_win32_[0-9]+$/);
await run('extra_request_key_denied',args({...request,allowRealtime:true}),/^request_keys_invalid$/);
await run('noncanonical_path_denied',args({...request,trace:{...trace,path:path.join(root,'artifacts')+'\\..\\artifacts\\invalid.etl'}}),/^path_not_canonical$/);
await run('invalid_JSON_denied',['--request-json','{'],/^protocol_invalid$/);
await run('closed_stdin_denied',[],/^protocol_input_closed$/);
await run('transport_nonce_not_controller_UUID',args({...request,nonce:'0123456789abcdef0123456789abcdef'}),/^request_nonce_invalid$/);
await run('uppercase_controller_UUID_denied',args({...request,nonce:request.nonce.toUpperCase()}),/^request_nonce_invalid$/);

const result={contract:'supermega.windows-etl-reader.offline-fixture-result.v1',recordedAt:new Date().toISOString(),status:'PASS_OFFLINE_NEGATIVES_AND_LAYOUT_ONLY',cases:rows,helper,image,sourceBindings,liveCaptureRun:false,validEtlDrainRun:false,postgresRun:false,appRun:false,authorityGranted:false,promotionEligible:false};
await writeFile(path.join(root,'artifacts','OFFLINE-RESULT.json'),JSON.stringify(result,null,2)+'\n',{flag:'wx'});
process.stdout.write(JSON.stringify({status:result.status,cases:rows.map(r=>({name:r.name,status:r.status,failure:r.reader.failure??null})),liveCaptureRun:false,validEtlDrainRun:false})+'\n');
}

if(process.argv[1]&&path.resolve(process.argv[1])===fileURLToPath(import.meta.url))await runReaderNegatives();
