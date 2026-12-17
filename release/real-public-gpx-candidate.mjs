import {chromium,webkit,devices} from '@playwright/test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
import {createHash} from 'node:crypto';
import {collect} from './assemble-site-candidate.mjs';

const origin='http://127.0.0.1:8765';
const source='https://kyrgyzmap.com/wp-content/uploads/routes/wikiloc-country-cached-source-177463375-5782f785a880.gpx';
const expectedCount=20005;
const allowed=new Set(['/',...collect().manifest.files
 .map(f=>'/'+f.path).filter(p=>p.startsWith('/assets/'))]);
const response=await fetch(source,{redirect:'error',credentials:'omit',signal:AbortSignal.timeout(30000)});
assert.equal(response.status,200,'Public source HTTP response');
assert.ok(response.body,'Missing public source body');
let size=0;const chunks=[];
for await(const chunk of response.body){
 size+=chunk.byteLength;
 assert.ok(size<=20000000,'Public source exceeds 20 MB');
 chunks.push(Buffer.from(chunk));
}
const data=Buffer.concat(chunks);
console.log('PUBLIC_SOURCE_HTTP_200 bytes='+data.length+' sha256='+createHash('sha256').update(data).digest('hex'));

async function checkExport(page,expected){
 await page.locator('.leaflet-overlay-pane path[stroke="#ff681f"]').first().waitFor({state:'attached'});
 const [download]=await Promise.all([page.waitForEvent('download'),page.locator('#kmlExport').click()]);
 const kml=await readFile(await download.path(),'utf8');
 const actual=await page.evaluate(xml=>[...new DOMParser().parseFromString(xml,'application/xml').querySelectorAll('LineString coordinates')]
  .map(el=>el.textContent.trim().split(/\s+/).map(p=>p.split(',').slice(0,2).map(Number))),kml);
 assert.ok(JSON.stringify(actual)===JSON.stringify(expected),'KML segment or longitude/latitude mismatch');
 assert.ok((await page.locator('#mapPrivacyStatus').textContent()).startsWith('Приватный'));
 assert.equal(await page.locator('#gpsMap .leaflet-tile').count(),0);
 assert.ok(await page.locator('#weatherLoad').isDisabled());
}
for(const [name,engine,options] of [['desktop',chromium,{viewport:{width:1280,height:800}}],['android',chromium,devices['Pixel 7']],['iphone',webkit,devices['iPhone 13']]]){
 const browser=await engine.launch();
 try{
  const page=await browser.newPage({...options,serviceWorkers:'block',acceptDownloads:true});
  const denied=[],errors=[],publicRequests=[];let replay=false, simulateFailure=false, invalidResponse=null;
  page.on('pageerror',e=>errors.push(e.message));
  page.on('websocket',()=>denied.push('websocket'));
  await page.route('**/*',async route=>{
   const r=route.request(),u=new URL(r.url());
   if(u.origin===origin&&u.search===''&&allowed.has(u.pathname)&&r.method()==='GET'&&r.postDataBuffer()===null&&!['fetch','xhr','ping'].includes(r.resourceType()))return route.continue();
   if((replay||simulateFailure||invalidResponse!==null)&&u.href===source&&r.method()==='GET'&&r.postDataBuffer()===null&&r.resourceType()==='fetch'){
    const headers=await r.allHeaders();
    assert.ok(!headers.cookie&&!headers.authorization&&!headers.referer,'Public fetch must not send credentials or referrer');
    publicRequests.push(r.method());
    if(simulateFailure)return route.abort('failed');
    return route.fulfill({status:200,contentType:'application/gpx+xml',headers:{'access-control-allow-origin':origin},body:invalidResponse===null?data:invalidResponse});
   }
   denied.push('unexpected '+r.method()+' '+r.resourceType());
   return route.abort();
  });
  await page.goto(origin+'/',{waitUntil:'domcontentloaded'});
  const link=page.locator('a[href="'+source+'"]').first();
  assert.equal(await link.getAttribute('href'),source);
  const expected=await page.evaluate(xml=>{
   const doc=new DOMParser().parseFromString(xml,'application/xml');
   if(doc.querySelector('parsererror'))throw Error('Invalid source XML');
   return [...doc.querySelectorAll('trkseg, rte')].map(seg=>[...seg.querySelectorAll('trkpt, rtept')]
    .map(p=>[Number(p.getAttribute('lon')),Number(p.getAttribute('lat'))])).filter(s=>s.length>1);
  },data.toString('utf8'));
  assert.equal(expected.length,1,'Previously validated segment count');
  assert.equal(expected.flat().length,expectedCount,'Previously validated point count');
  await page.locator('#gpxFile').setInputFiles({name:'public-source.gpx',mimeType:'application/gpx+xml',buffer:data});
  await page.waitForFunction(n=>document.querySelector('#gpsStatus').textContent==='Загружено точек: '+n,expectedCount);
  await checkExport(page,expected);
  assert.deepEqual(denied,[]);assert.deepEqual(publicRequests,[]);assert.deepEqual(errors,[]);
  console.log('REAL_PUBLIC_LOCAL_IMPORT_PASS '+name+' 1 segment; '+expectedCount+' matching points');
  // Exercise the consent button with the real downloaded bytes, without a second remote fetch.
  await page.locator('#gpxFile').setInputFiles({name:'synthetic.gpx',mimeType:'application/gpx+xml',buffer:Buffer.from('<gpx><trk><trkseg><trkpt lat="10.1" lon="20.1"/><trkpt lat="10.2" lon="20.2"/></trkseg></trk></gpx>')});
  await page.waitForFunction(()=>document.querySelector('#gpsStatus').textContent==='Загружено точек: 2');
  const button=link.locator('xpath=following-sibling::button[1]');
  page.once('dialog',d=>d.dismiss());await button.click();
  assert.equal(await page.locator('#gpsStatus').textContent(),'Загружено точек: 2');
  assert.deepEqual(publicRequests,[]);
  // Invalid local input must not erase a previously imported route.
  await page.locator('#gpxFile').setInputFiles({name:'invalid.gpx',mimeType:'application/gpx+xml',buffer:Buffer.from('<gpx><broken>')});
  await page.waitForFunction(()=>document.querySelector('#gpsStatus').textContent.startsWith('Не удалось загрузить GPX:'));
  assert.ok((await page.locator('#gpsStatus').textContent()).includes('Предыдущий маршрут сохранён.'));
  await checkExport(page,[[[20.1,10.1],[20.2,10.2]]]);
  assert.deepEqual(publicRequests,[]);assert.deepEqual(denied,[]);assert.deepEqual(errors,[]);
  console.log('INVALID_LOCAL_GPX_RETAINED_PASS '+name);
  // A simulated browser network failure must leave the previous track exportable.
  simulateFailure=true;
  page.once('dialog',d=>d.accept());await button.click();
  await page.waitForFunction(()=>document.querySelector('#gpsStatus').textContent.includes('выберите файл вручную'));
  await checkExport(page,[[[20.1,10.1],[20.2,10.2]]]);
  assert.equal(await button.isEnabled(),true);
  const manual=page.locator('#gpsStatus #publicGpxManualDownload');
  assert.equal(await manual.count(),1);
  assert.equal(await manual.getAttribute('href'),source);
  assert.equal(await manual.getAttribute('target'),'_blank');
  assert.equal(await manual.getAttribute('rel'),'noopener noreferrer');
  assert.equal(await manual.getAttribute('referrerpolicy'),'no-referrer');
  assert.deepEqual(publicRequests,['GET']);assert.deepEqual(denied,[]);assert.deepEqual(errors,[]);
  console.log('REAL_PUBLIC_NETWORK_FALLBACK_PASS '+name+' previous track retained and exportable');
  simulateFailure=false;
  // HTTP 200 alone is not a valid GPX: reject HTML and invalid coordinates atomically.
  for(const [kind,payload] of [['html','<html><body>upstream error</body></html>'],['coordinate','<gpx><trk><trkseg><trkpt lat="10.1" lon="20.1"/><trkpt lat="99" lon="20.2"/></trkseg></trk></gpx>'],['hex-coordinate','<gpx><trk><trkseg><trkpt lat="10.1" lon="20.1"/><trkpt lat="0x10" lon="20.2"/></trkseg></trk></gpx>'],['exponent-coordinate','<gpx><trk><trkseg><trkpt lat="10.1" lon="20.1"/><trkpt lat="10.2" lon="2e1"/></trkseg></trk></gpx>']]){
   invalidResponse=payload;
   page.once('dialog',d=>d.accept());await button.click();
   await page.waitForFunction(()=>document.querySelector('#gpsStatus #publicGpxManualDownload'));
   assert.equal(await page.locator('#gpsStatus #publicGpxManualDownload').getAttribute('href'),source);
   assert.equal(await button.isEnabled(),true);
   await checkExport(page,[[[20.1,10.1],[20.2,10.2]]]);
   assert.deepEqual(denied,[]);assert.deepEqual(errors,[]);
   console.log('INVALID_PUBLIC_GPX_RETAINED_PASS '+name+' '+kind);
  }
  invalidResponse=null;
  assert.deepEqual(publicRequests,['GET','GET','GET','GET','GET']);
  replay=true;
  page.once('dialog',d=>d.accept());await button.click();
  await page.waitForFunction(n=>document.querySelector('#gpsStatus').textContent==='Загружено точек: '+n,expectedCount);
  replay=false;
  assert.equal(await page.locator('#publicGpxManualDownload').count(),0,'Stale manual link after successful retry');
  await checkExport(page,expected);
  await page.waitForTimeout(500);
  assert.deepEqual(publicRequests,['GET','GET','GET','GET','GET','GET']);assert.deepEqual(denied,[]);assert.deepEqual(errors,[]);
  console.log('REAL_PUBLIC_CONSENT_REPLAY_PASS '+name+' 1 segment; '+expectedCount+' matching points; private mode retained');
 }finally{await browser.close()}
}
