import test from 'node:test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {validateProbe,validateDrain,qualifyCapture} from './qualify_capture.mjs';
import {verifyOwnedBridgeBinding} from '../native-etl-file-reader/run_reader_negatives.mjs';
const nonce='01234567-89ab-4cde-8123-456789abcdef';
const capture={contract:'supermega.windows-kernel-capture.result.v1',nonce,sessionId:'11234567-89ab-4cde-8123-456789abcdef',status:'candidate_stopped',failure:null,captureName:'capture.etl',created:true,armed:true,stopAttempted:true,identityMatched:true,configurationMatched:true,stopped:true,fileMeasured:true,finalized:true,deadlineExpired:false,requiresRunnerQuarantine:false,stopUncertain:false,workloadComplete:false,fullDescendantCorrelation:false,startStatus:0,queryStatus:0,stopStatus:0,eventsLost:0,logBuffersLost:0,realTimeBuffersLost:0,buffersWritten:4,traceBytes:65536,traceSha256:'1'.repeat(64),authoritative:false,promotionEligible:false,collectorComplete:false};
const probe={contract:'supermega.windows-kernel-capture.probe.v1',nonce,status:'PASS_CAPTURE_PROBE_ONLY',failure:null,currentJobDetected:true,childJobDetected:true,probeRan:true,imageBindingMatched:true,probeCleanupProven:true,probePipesDrained:true,requiresRunnerQuarantine:false,probeProcessId:123,probeExitCode:0,probeElapsedMs:3,probeStdoutChars:0,probeStderrChars:0,workloadComplete:false,fullDescendantCorrelation:false,etlReaderRun:false,capture,authoritative:false,promotionEligible:false,collectorComplete:false};
const drain={contract:'supermega.windows-etl-file-probe.v1',nonce,status:'candidate_consistent',failure:null,sessionControlInvoked:false,callbackFailure:false,headerRead:true,headerFinalized:true,processTraceReturnedSuccess:true,closeTraceReturnedSuccess:true,bufferCountsEqual:true,traceBytesHeld:true,bindingsRecheckedAfterRun:true,traceSha256:capture.traceSha256,traceBytes:capture.traceBytes,processTraceStatus:0,closeTraceStatus:0,eventsLost:0,buffersLost:0,buffersRead:4,buffersWritten:4,bufferCallbacks:4,recordCallbacks:12,tracePointerSize:8,headerLogFileMode:0x2000001,authoritative:false,promotionEligible:false,collectorComplete:false};
test('reference parser relations only; not native execution',()=>{assert.equal(validateProbe(probe,nonce),capture);assert.equal(validateDrain(drain,nonce,capture),true);});
for(const [name,change] of Object.entries({nonce:{nonce:'21234567-89ab-4cde-8123-456789abcdef'},job:{currentJobDetected:false},childJob:{childJobDetected:false},cleanup:{probeCleanupProven:false},pipes:{probePipesDrained:false},output:{probeStdoutChars:1},nonzero:{probeExitCode:42},quarantine:{requiresRunnerQuarantine:true},authority:{authoritative:true},promotion:{promotionEligible:true},collector:{collectorComplete:true}}))test('probe rejects '+name,()=>assert.throws(()=>validateProbe({...probe,...change},nonce)));
for(const [name,change] of Object.entries({nonce:{nonce:'21234567-89ab-4cde-8123-456789abcdef'},session:{sessionId:'not-a-uuid'},identity:{identityMatched:false},configuration:{configurationMatched:false},stop:{stopped:false},stopStatus:{stopStatus:234},finalize:{finalized:false},loss:{eventsLost:1},deadline:{deadlineExpired:true},digest:{traceSha256:'x'.repeat(64)},byteSize:{traceBytes:0},quarantine:{requiresRunnerQuarantine:true},authority:{authoritative:true}}))test('stop rejects '+name,()=>assert.throws(()=>validateProbe({...probe,capture:{...capture,...change}},nonce)));
for(const [name,change] of Object.entries({nonce:{nonce:'21234567-89ab-4cde-8123-456789abcdef'},digest:{traceSha256:'2'.repeat(64)},bytes:{traceBytes:65537},header:{headerFinalized:false},held:{traceBytesHeld:false},recheck:{bindingsRecheckedAfterRun:false},drain:{processTraceReturnedSuccess:false},close:{closeTraceReturnedSuccess:false},nativeStatus:{closeTraceStatus:234},loss:{buffersLost:1},control:{sessionControlInvoked:true},callback:{callbackFailure:true},counter:{buffersRead:3},stopCounter:{buffersWritten:5,buffersRead:5},noBuffers:{bufferCallbacks:0},noRecords:{recordCallbacks:0},arch:{tracePointerSize:4},realtime:{headerLogFileMode:0x100},collector:{collectorComplete:true}}))test('drain rejects '+name,()=>assert.throws(()=>validateDrain({...drain,...change},nonce,capture)));
test('missing explicit mode never reaches runner or native functions',async()=>assert.rejects(qualifyCapture(),/capture_explicit_mode_required/));

test('composition entry points pin and resolve the corrected owned-process bridge',async()=>{
 const expected='512c222e8d6f0f32174fd70e879f078a91fc51128afadfd6ed3b5dd545d3b40a';
 const predecessor='3ab28b11bc8268f96adf3f991914cc8f4ba34d36cf1c599725a0057f6f0e615a';
 const bridge=new URL('../native-owned-process/owned_windows_process.mjs',import.meta.url);
 const integrationSource=await readFile(new URL('./qualify_capture.mjs',import.meta.url),'utf8');
 const negativeSource=await readFile(new URL('../native-etl-file-reader/run_reader_negatives.mjs',import.meta.url),'utf8');
 const bridgeBytes=await readFile(bridge);
 assert.equal(createHash('sha256').update(bridgeBytes).digest('hex'),expected);
 assert.equal((await verifyOwnedBridgeBinding()).sha256,expected);
 assert.match(integrationSource,new RegExp(expected));
 assert.match(negativeSource,new RegExp(expected));
 assert.match(negativeSource,/from '\.\.\/native-owned-process\/owned_windows_process\.mjs'/);
 assert.doesNotMatch(integrationSource,new RegExp(predecessor));
 assert.doesNotMatch(negativeSource,new RegExp(predecessor));
});

test('stop rejects trailing newline in digest',()=>assert.throws(()=>validateProbe({...probe,capture:{...capture,traceSha256:capture.traceSha256+'\n'}},nonce)));
test('stop rejects trailing newline in session UUID',()=>assert.throws(()=>validateProbe({...probe,capture:{...capture,sessionId:capture.sessionId+'\n'}},nonce)));
