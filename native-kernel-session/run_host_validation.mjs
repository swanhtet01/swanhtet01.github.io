import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {readFile,writeFile,mkdtemp} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import path from 'node:path';
import os from 'node:os';
const root=path.dirname(fileURLToPath(import.meta.url));
const exe=path.join(root,'build','WindowsKernelCaptureHost.exe');
const run=promisify(execFile);
const base={contract:'supermega.windows-kernel-capture.request.v1',nonce:'01234567-89ab-4cde-8123-456789abcdef',workRoot:root,deadlineMs:1000};
const cases=[
 ['no_default_capture',[],1],
 ['unknown_mode',['--unknown',JSON.stringify(base)],1],
 ['valid_shape_only',['--validate-json',JSON.stringify(base)],0],
 ['reject_transport_nonce',['--validate-json',JSON.stringify({...base,nonce:'0123456789ab4cde8123456789abcdef'})],1],
 ['reject_extra_key',['--validate-json',JSON.stringify({...base,extra:true})],1],
 ['reject_boolean_deadline',['--validate-json',JSON.stringify({...base,deadlineMs:true})],1],
 ['reject_zero_deadline',['--validate-json',JSON.stringify({...base,deadlineMs:0})],1],
 ['reject_invalid_json',['--validate-json','{'],1],
];
const rows=[];
for(const [name,args,expectedExit] of cases){
 let result;try{result=await run(exe,args,{windowsHide:true,timeout:10000,maxBuffer:8192});result.code=0;}catch(error){result=error;}
 assert.equal(Number(result.code),expectedExit,name);
 const data=JSON.parse(result.stdout.trim());assert.equal(data.authoritative,false);assert.equal(data.promotionEligible,false);
 if(expectedExit===0){assert.equal(data.status,'PASS_INPUT_SHAPE_ONLY');assert.equal(data.etwSessionControlInvoked,false);}
 else {assert.equal(data.status,'failed');assert.equal(data.receipt,null);}
 rows.push({name,exit:Number(result.code),status:'PASS_VALIDATION_ONLY',event:data});
}
const binary=await readFile(exe);
const report={contract:'supermega.windows-kernel-capture.host-offline-tests.v1',status:'PASS_DEFAULT_OFF_AND_INPUT_SHAPE_ONLY',count:rows.length,cases:rows,executable:{bytes:binary.length,sha256:createHash('sha256').update(binary).digest('hex')},captureModeExecuted:false,etwSessionControlInvoked:false,authorityGranted:false,promotionEligible:false};
const outputDirectory=await mkdtemp(path.join(os.tmpdir(),'supermega-host-validation-'));
const outputFile=path.join(outputDirectory,'HOST-OFFLINE-RESULT.json');
await writeFile(outputFile,JSON.stringify(report,null,2)+'\n',{flag:'wx'});
console.log(JSON.stringify({status:report.status,count:rows.length,captureModeExecuted:false,outputFile}));
