// Verify static asset routing with local Wrangler, never a deployed host.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
const origin='http://127.0.0.1:8766';
const dir=process.argv[2];
assert.ok(dir,'Pass assembled public directory');
const hash=b=>createHash('sha256').update(b).digest('hex');
const request=path=>fetch(origin+path,{redirect:'manual',signal:AbortSignal.timeout(5000)});
async function asset(path,file,type){
 const r=await request(path);
 assert.equal(r.status,200,path);
 assert.match(r.headers.get('content-type')??'',type,path);
 assert.equal(hash(Buffer.from(await r.arrayBuffer())),hash(readFileSync(join(dir,file))),path+' bytes');
 for(const [key,value] of Object.entries({'x-content-type-options':'nosniff','referrer-policy':'strict-origin-when-cross-origin','x-frame-options':'SAMEORIGIN'})){
  assert.equal(r.headers.get(key),value,path+' '+key);
 }
 return r.headers;
}
async function canonicalAlias(path,target){
 const seen=new Set();
 for(let i=0;i<5;i++){
  assert.ok(!seen.has(path),'redirect loop: '+path);seen.add(path);
  const r=await request(path);
  if(r.status===200){assert.equal(path,target);await r.body?.cancel();return;}
  assert.ok([301,302,307,308].includes(r.status),path+' status '+r.status);
  const loc=r.headers.get('location');assert.ok(loc,path+' location');
  const next=new URL(loc,origin+path);
  assert.equal(next.origin,origin,'unexpected redirect origin');
  assert.equal(next.search+next.hash,'','unexpected redirect suffix');
  path=next.pathname;await r.body?.cancel();
 }
 assert.fail('too many redirects');
}
for(const [path,file] of [['/','index.html'],['/en/','en/index.html']]){
 const h=await asset(path,file,/^text\/html\b/i);
 assert.doesNotMatch(h.get('cache-control')??'',/immutable/i);
}
for(const [path,target] of [['/index.html','/'],['/en','/en/'],['/en/index.html','/en/']])await canonicalAlias(path,target);
await asset('/robots.txt','robots.txt',/^text\/plain\b/i);
await asset('/sitemap.xml','sitemap.xml',/xml/i);
await asset('/assets/rental-seo.css','assets/rental-seo.css',/^text\/css\b/i);
for(const [file,type] of [['assets/vendor/leaflet-1.9.4/leaflet.js',/javascript/i],['assets/fleet/toyota-4runner-500.309f661d315d.jpg',/^image\/jpeg\b/i]]){
 const h=await asset('/'+file,file,type);
 assert.match(h.get('cache-control')??'',/max-age=31536000/);
 assert.match(h.get('cache-control')??'',/immutable/i);
}
for(const path of ['/missing-beartrail-ci-page','/_headers','/wrangler.jsonc','/admin/']){
 const r=await request(path);assert.equal(r.status,404,path);await r.body?.cancel();
}
console.log('LOCAL_WRANGLER_STATIC_PASS canonical aliases, exact bytes, security headers, cache and 404');
