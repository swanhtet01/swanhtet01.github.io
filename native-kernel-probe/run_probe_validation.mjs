import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {readFile,writeFile,mkdtemp} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import os from 'node:os';
const root=path.dirname(fileURLToPath(import.meta.url));
const exe=path.join(root,'build','WindowsKernelCaptureProbe.exe');
const run=promisify(execFile);
const base={contract:'supermega.windows-kernel-capture.probe-request.v1',nonce:'01234567-89ab-4cde-8123-456789abcdef',workRoot:root,probeImage:path.win32.normalize('C:/Windows/System32/where.exe'),probeSha256:'0'.repeat(64),probeBytes:1};
const cases=[
 ['no_default_capture',[],1],
 ['unknown_mode',['--unknown',JSON.stringify(base)],1],
 ['valid_shape_only',['--validate-json',JSON.stringify(base)],0],
 ['noncanonical_nonce',['--validate-json',JSON.stringify({...base,nonce:'0123456789abcdef0123456789abcdef'})],1],
 ['extra_key',['--validate-json',JSON.stringify({...base,arguments:['/unexpected']})],1],
 ['arbitrary_image',['--validate-json',JSON.stringify({...base,probeImage:'C:/other.exe'})],1],
 ['nonhex_digest',['--validate-json',JSON.stringify({...base,probeSha256:'Z'.repeat(64)})],1],
 ['newline_digest',['--validate-json',JSON.stringify({...base,probeSha256:base.probeSha256+'\n'})],1],
 ['boolean_size',['--validate-json',JSON.stringify({...base,probeBytes:true})],1],
 ['zero_size',['--validate-json',JSON.stringify({...base,probeBytes:0})],1],
 ['oversized_image',['--validate-json',JSON.stringify({...base,probeBytes:20971521})],1],
 ['malformed_json',['--validate-json','{'],1],
];
const rows=[];
for(const [name,args,expectedExit] of cases){
 let result;try{result=await run(exe,args,{windowsHide:true,timeout:10000,maxBuffer:8192});result.code=0;}catch(error){result=error;}
 assert.equal(Number(result.code),expectedExit,name);
 const data=JSON.parse(result.stdout.trim());assert.equal(data.authoritative,false);assert.equal(data.promotionEligible,false);
 if(expectedExit===0){assert.equal(data.status,'PASS_INPUT_SHAPE_ONLY');assert.equal(data.captureModeExecuted,false);}
 else {assert.equal(data.status,'failed');assert.equal(data.capture,null);assert.equal(data.probeRan,false);assert.equal(data.requiresRunnerQuarantine,false);}
 rows.push({name,exit:Number(result.code),status:'PASS_DEFAULT_OFF_OR_INPUT_SHAPE_ONLY',result:data});
}
const artifact=await readFile(exe);
const report={contract:'supermega.windows-kernel-capture.probe-validation-tests.v1',status:'PASS_DEFAULT_OFF_AND_INPUT_SHAPE_ONLY',count:rows.length,cases:rows,executable:{bytes:artifact.length,sha256:createHash('sha256').update(artifact).digest('hex')},captureModeExecuted:false,probeExecuted:false,etlReaderRun:false,authorityGranted:false,promotionEligible:false};
const outputDirectory=await mkdtemp(path.join(os.tmpdir(),'supermega-probe-validation-'));
const outputFile=path.join(outputDirectory,'VALIDATION-LOG.json');
await writeFile(outputFile,JSON.stringify(report,null,2)+'\n',{flag:'wx'});
console.log(JSON.stringify({status:report.status,count:rows.length,captureModeExecuted:false,probeExecuted:false,outputFile}));
