import {test} from 'node:test';
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {readFile} from 'node:fs/promises';
import {once} from 'node:events';
import net from 'node:net';
import {request as httpRequest} from 'node:http';
test('inline scripts parse',async()=>{const html=await readFile(new URL('./index.html',import.meta.url),'utf8');for(const m of html.matchAll(/<script>([\s\S]*?)<\/script>/g))assert.doesNotThrow(()=>new Function(m[1]));});
test('server serves website and local Leaflet safely, and disables weather without credentials',async t=>{
 const listener=net.createServer();listener.listen(0,'127.0.0.1');await once(listener,'listening');const port=listener.address().port;await new Promise(r=>listener.close(r));
 const child=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:String(port),GOOGLE_WEATHER_API_KEY:''},stdio:'ignore'});t.after(()=>child.kill());
 const base='http://127.0.0.1:'+port;let response;
 for(let i=0;i<50;i++){try{response=await fetch(base);break}catch{await new Promise(r=>setTimeout(r,100))}}
 assert.equal(response?.status,200);assert.match(await response.text(),/BEARTRAIL_WEATHER_ENDPOINT/);
 for(const [file,type] of [['leaflet.js','text/javascript; charset=utf-8'],['leaflet.css','text/css; charset=utf-8'],['LICENSE','text/plain; charset=utf-8'],...['layers.png','layers-2x.png','marker-icon.png','marker-icon-2x.png','marker-shadow.png'].map(name=>['images/'+name,'image/png'])]){
  const asset=await fetch(base+'/vendor/leaflet/'+file);
  assert.equal(asset.status,200,file);
  assert.equal(asset.headers.get('content-type'),type,file);
  assert.deepEqual(Buffer.from(await asset.arrayBuffer()),await readFile(new URL('./vendor/leaflet/'+file,import.meta.url)),file);
 }
 for(const file of ['trd.jpg','rubicon.jpg']){
  const asset=await fetch(base+'/assets/fleet/'+file);
  assert.equal(asset.status,200,file);
  assert.equal(asset.headers.get('content-type'),'image/jpeg',file);
  assert.deepEqual(Buffer.from(await asset.arrayBuffer()),await readFile(new URL('./assets/fleet/'+file,import.meta.url)),file);
 }
 assert.equal((await fetch(base+'/assets/fleet/unknown.jpg')).status,404);
 // Use raw request paths so URL normalization cannot hide traversal attempts.
 for(const path of ['/server.mjs','/vendor/leaflet/../../server.mjs','/vendor/leaflet/%2e%2e/%2e%2e/server.mjs','/vendor/leaflet/leaflet.js?file=../../server.mjs']){
  const status=await new Promise((resolve,reject)=>{const request=httpRequest(base,{path},res=>{res.resume();res.on('end',()=>resolve(res.statusCode))});request.on('error',reject);request.end()});
  assert.equal(status,404,path);
 }
 assert.equal((await fetch(base+'/vendor/leaflet/leaflet.js',{method:'POST',body:'private data'})).status,404);
 assert.equal((await fetch(base+'/api/weather',{method:'POST',body:'{}'})).status,503);
 assert.equal((await fetch(base+'/unknown')).status,404);
});
