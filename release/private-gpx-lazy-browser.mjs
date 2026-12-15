import {chromium,webkit} from '@playwright/test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const name=process.env.BT_TEST_BROWSER;
assert.ok(['chromium','webkit'].includes(name));
const browser=await ({chromium,webkit})[name].launch();
const origin='http://127.0.0.1:8765';
const staticPaths=new Set([
 '/', '/assets/rental-seo.css',
 '/assets/fleet/toyota-4runner-960.e06ec2d80c4b.jpg',
 '/assets/fleet/toyota-4runner-500.309f661d315d.jpg',
 '/assets/fleet/placeholder.8b2ae2747114.svg',
 '/assets/fleet/jeep-rubicon-front-960.84cc12bea052.jpg',
 '/assets/fleet/jeep-rubicon-front-500.2cfb83d79c7a.jpg',
 ...['leaflet.css','leaflet.js','images/layers.png','images/layers-2x.png','images/marker-icon.png','images/marker-icon-2x.png','images/marker-shadow.png'].map(p=>'/assets/vendor/leaflet-1.9.4/'+p)
]);
const segments=Array.from({length:2},(_,s)=>Array.from({length:15022},(_,i)=>[Number((12+s+i/100000).toFixed(6)),Number((25+s+i/200000).toFixed(6)),100+i%100]));
const xml='<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk>'+segments.map(seg=>'<trkseg>'+seg.map(([lat,lon,ele])=>'<trkpt lat="'+lat+'" lon="'+lon+'"><ele>'+ele+'</ele></trkpt>').join('')+'</trkseg>').join('')+'</trk></gpx>';
try{for(const viewport of [{width:1280,height:800},{width:390,height:844}]){
 const page=await browser.newPage({viewport,serviceWorkers:'block'});const outside=[],errors=[],dataRequests=[];let privatePhase=true;let releaseMap;let publicFixtureUrl=null;const publicRequests=[];const gate=new Promise(r=>releaseMap=r);
 page.on('pageerror',e=>errors.push(e.message));page.on('request',r=>{
   if(!privatePhase)return;
   const u=new URL(r.url());
   if(publicFixtureUrl===u.href&&r.method()==='GET'&&r.postDataBuffer()===null&&r.resourceType()==='fetch')return;
   if(u.origin!==origin||u.search!==''||!staticPaths.has(u.pathname)||r.method()!=='GET'||r.postDataBuffer()!==null||['fetch','xhr','ping'].includes(r.resourceType()))dataRequests.push(r.url());
 });
 page.on('websocket',s=>{if(privatePhase)dataRequests.push(s.url());});
 await page.route('**/*',async r=>{const u=new URL(r.request().url());if(u.origin!==origin){outside.push(u.href);
   if(publicFixtureUrl===u.href){
    publicRequests.push({url:u.href,method:r.request().method(),hasBody:r.request().postDataBuffer()!==null});
    return r.fulfill({status:200,contentType:'application/gpx+xml',headers:{'access-control-allow-origin':origin},body:'<gpx><trk><trkseg><trkpt lat="10.1" lon="20.1"/><trkpt lat="10.2" lon="20.2"/></trkseg></trk></gpx>'});
   }
   return r.abort();
  }if(u.pathname.endsWith('/leaflet.js'))await gate;return r.continue();});
 await page.goto(origin+'/',{waitUntil:'domcontentloaded'});assert.deepEqual(outside,[]);assert.ok(await page.locator('#weatherLoad').isDisabled());
 assert.equal(await page.locator('article').count(),61);assert.equal(await page.getByRole('heading',{name:'Нарын — Тосор — Тамга',exact:true}).count(),0);assert.ok(await page.locator('#tosor-restriction').isVisible());assert.equal(await page.locator('link[rel=canonical]').count(),1);assert.equal(await page.locator('link[rel=canonical]').getAttribute('href'),'https://beartrailkg.com/');console.log('TOSOR_CANONICAL_PASS '+name+' '+viewport.width+'x'+viewport.height);
 await page.locator('#gpxFile').setInputFiles({name:'synthetic.gpx',mimeType:'application/gpx+xml',buffer:Buffer.from(xml)});
 await page.waitForFunction(()=>document.querySelector('#gpsStatus').textContent==='Загружено точек: 30044');
 assert.equal(await page.evaluate(()=>typeof window.L),'undefined','KML must work before lazy library');
 assert.equal(await page.locator('#weatherResults a').count(),0);
 const [download]=await Promise.all([page.waitForEvent('download'),page.locator('#kmlExport').click()]);
 const kml=await readFile(await download.path(),'utf8');assert.deepEqual([...kml.matchAll(/<coordinates>([\s\S]*?)<\/coordinates>/g)].map(m=>m[1].trim().split(/\s+/)),segments.map(s=>s.map(([a,b,c])=>b+','+a+','+c)));
 releaseMap();await page.locator('#mapPrivacyToggle').waitFor();await page.waitForFunction(()=>document.querySelector('#mapStatus').textContent==='Карта готова.');assert.equal(await page.locator('#gpsMap .leaflet-tile').count(),0);await page.locator('#gpsMap .leaflet-control-zoom-in').click();await page.waitForTimeout(500);assert.deepEqual(outside,[]);assert.deepEqual(dataRequests,[]);
 privatePhase=false;page.on('dialog',d=>d.accept());await page.locator('#mapPrivacyToggle').click();await page.waitForFunction(()=>document.querySelector('#mapPrivacyStatus').textContent.startsWith('Онлайн'));await page.waitForTimeout(600);assert.ok(outside.length>0,'explicit online consent requests tiles');
 await page.evaluate(()=>{const old=Blob.prototype.text;Blob.prototype.text=async function(){if(this.name==='race.gpx')await new Promise(r=>window.releasePrivateRead=r);return old.call(this);};});
 await page.locator('#gpxFile').setInputFiles({name:'race.gpx',mimeType:'application/gpx+xml',buffer:Buffer.from('<gpx><trk><trkseg><trkpt lat="43.11" lon="77.12"/><trkpt lat="43.12" lon="77.13"/><trkpt lat="43.13" lon="77.14"/></trkseg></trk></gpx>')});await page.waitForFunction(()=>typeof window.releasePrivateRead==='function');await page.locator('#mapPrivacyToggle').click();await page.waitForTimeout(700);outside.length=0;dataRequests.length=0;privatePhase=true;await page.evaluate(()=>window.releasePrivateRead());await page.waitForFunction(()=>document.querySelector('#gpsStatus').textContent==='Загружено точек: 3');assert.ok((await page.locator('#mapPrivacyStatus').textContent()).startsWith('Приватный'));assert.equal(await page.locator('#gpsMap .leaflet-tile').count(),0);await page.waitForTimeout(800);assert.deepEqual(outside,[]);assert.deepEqual(dataRequests,[]);assert.deepEqual(errors,[]);console.log('LAZY_PRIVATE_GPX_PASS '+name+' '+viewport.width+'x'+viewport.height+' 30044 synthetic points KML before map, consent/reimport race');
 // A refused confirmation must not activate tiles or replace the loaded local route.
 page.removeAllListeners('dialog');
 page.once('dialog',d=>d.dismiss());
 await page.locator('#mapPrivacyToggle').click();
 assert.ok((await page.locator('#mapPrivacyStatus').textContent()).startsWith('Приватный'));
 assert.equal(await page.locator('#gpsMap .leaflet-tile').count(),0);
 const publicLink=page.locator('a[href$=".gpx"]').first();
 const publicButton=publicLink.locator('xpath=following-sibling::button[1]');
 const publicUrl=await publicLink.getAttribute('href');
 assert.equal(new URL(publicUrl).hostname,'kyrgyzmap.com');
 page.once('dialog',d=>d.dismiss());
 await publicButton.click();
 assert.equal(await page.locator('#gpsStatus').textContent(),'Загружено точек: 3');
 assert.deepEqual(outside,[]);assert.deepEqual(dataRequests,[]);
 // Explicit public-source consent permits only the selected URL. Fulfill a synthetic
 // response; never contact the external server or send the prior local file.
 publicFixtureUrl=publicUrl;
 page.once('dialog',d=>d.accept());await publicButton.click();
 await page.waitForFunction(()=>document.querySelector('#gpsStatus').textContent==='Загружено точек: 2');
 publicFixtureUrl=null;
 await page.waitForTimeout(500);
 assert.deepEqual(publicRequests,[{url:publicUrl,method:'GET',hasBody:false}]);
 assert.deepEqual(outside,[publicUrl]);assert.deepEqual(dataRequests,[]);
 assert.ok((await page.locator('#mapPrivacyStatus').textContent()).startsWith('Приватный'));
 assert.equal(await page.locator('#gpsMap .leaflet-tile').count(),0);
 const [publicDownload]=await Promise.all([page.waitForEvent('download'),page.locator('#kmlExport').click()]);
 const publicKml=await readFile(await publicDownload.path(),'utf8');
 assert.deepEqual([...publicKml.matchAll(/<coordinates>([\s\S]*?)<\/coordinates>/g)].map(m=>m[1].trim()),['20.1,10.1 20.2,10.2']);
 assert.deepEqual(errors,[]);assert.deepEqual(dataRequests,[]);assert.deepEqual(outside,[publicUrl]);
 console.log('PUBLIC_GPX_CONSENT_PASS '+name+' '+viewport.width+'x'+viewport.height+' reject/accept, exact URL, synthetic response, private mode retained');
 // Check actual production image bytes in the browser, not placeholder responses.
 const fleetImages=page.locator('img[srcset]');
 assert.equal(await fleetImages.count(),2);
 for(const img of await fleetImages.all()){
   await img.scrollIntoViewIfNeeded();
   await page.waitForFunction(el=>el.complete&&el.naturalWidth>0,await img.elementHandle());
   const actual=await img.evaluate(el=>new URL(el.currentSrc).pathname);
   const choices=(await img.getAttribute('srcset')).split(',').map(x=>x.trim().split(/\s+/)[0]);
   assert.ok(choices.includes(actual),'Fleet photo must decode without fallback: '+actual);
   assert.ok(staticPaths.has(actual));
 }
 assert.deepEqual(errors,[]);assert.deepEqual(dataRequests,[]);assert.deepEqual(outside,[publicUrl]);
 console.log('FLEET_REAL_ASSETS_PASS '+name+' '+viewport.width+'x'+viewport.height+' decoded both illustrative production photos');
 await page.close();
}}finally{await browser.close()}
