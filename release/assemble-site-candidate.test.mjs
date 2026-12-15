import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,mkdtempSync,rmSync,readdirSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {collect,assemble,gitBlob} from './assemble-site-candidate.mjs';
const read=path=>readFileSync(new URL('../'+path,import.meta.url));
test('complete 19-file candidate preserves production asset and header hashes, deterministic manifest',()=>{
 const a=collect(),b=collect();
 assert.equal(a.files.size,19);
 assert.deepEqual(a.manifest,b.manifest);
 assert.equal(gitBlob(a.files.get('_headers')),'84d8299b24881ed3041bd559eba8f122e58ebbab');
 assert.equal(a.manifest.files.length,19);
 for(const {path,gitBlob:sha,bytes,sha256} of a.manifest.files){
  assert.equal(gitBlob(a.files.get(path)),sha);assert.equal(a.files.get(path).length,bytes);
  assert.match(sha256,/^[0-9a-f]{64}$/);
 }
});
test('reject changed source or any altered static asset before writing',()=>{
 for(const target of ['release/fixtures/production-307ab80.html','release/fixtures/production-307ab80.headers','website/vendor/leaflet/images/marker-icon.png','website/vendor/leaflet/leaflet.js']){
  assert.throws(()=>collect(p=>p===target?Buffer.concat([read(p),Buffer.from('x')]):read(p)),/blob mismatch/i);
 }
});
test('assemble exact files into new directory and refuse overwrite',()=>{
 const temp=mkdtempSync(join(tmpdir(),'bt-candidate-')),out=join(temp,'public');
 try{
  const m=assemble(out);
  for(const {path,gitBlob:sha} of m.files)assert.equal(gitBlob(readFileSync(join(out,path))),sha);
  const walk=(dir)=>readdirSync(dir,{withFileTypes:true}).flatMap(x=>x.isDirectory()?walk(join(dir,x.name)):[join(dir,x.name)]);
  assert.equal(walk(out).length,m.files.length);
  assert.throws(()=>assemble(out),/EEXIST/);
  assert.equal(gitBlob(readFileSync(join(out,'index.html'))),m.files.find(x=>x.path==='index.html').gitBlob);
 }finally{rmSync(temp,{recursive:true,force:true});}
});
