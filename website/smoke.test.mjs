import {test} from 'node:test';
import assert from 'node:assert/strict';
import {spawn} from 'node:child_process';
import {readFile} from 'node:fs/promises';
import {once} from 'node:events';
import net from 'node:net';
test('inline scripts parse',async()=>{const html=await readFile(new URL('./index.html',import.meta.url),'utf8');for(const m of html.matchAll(/<script>([\s\S]*?)<\/script>/g))assert.doesNotThrow(()=>new Function(m[1]));});
test('server serves website and disables weather without credentials',async t=>{
 const listener=net.createServer();listener.listen(0,'127.0.0.1');await once(listener,'listening');const port=listener.address().port;await new Promise(r=>listener.close(r));
 const child=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{...process.env,PORT:String(port),GOOGLE_WEATHER_API_KEY:''},stdio:'ignore'});t.after(()=>child.kill());
 const base='http://127.0.0.1:'+port;let response;
 for(let i=0;i<50;i++){try{response=await fetch(base);break}catch{await new Promise(r=>setTimeout(r,100))}}
 assert.equal(response?.status,200);assert.match(await response.text(),/BEARTRAIL_WEATHER_ENDPOINT/);
 assert.equal((await fetch(base+'/api/weather',{method:'POST',body:'{}'})).status,503);
 assert.equal((await fetch(base+'/unknown')).status,404);
});
