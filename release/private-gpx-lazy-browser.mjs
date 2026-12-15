import {chromium,webkit} from '@playwright/test';
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const name=process.env.BT_TEST_BROWSER;
assert.ok(['chromium','webkit'].includes(name));
const browser=await ({chromium,webkit})[name].launch();
const origin='http://127.0.0.1:8765';
const segments=Array.from({length:2},(_,s)=>Array.from({length:15022},(_,i)=>[Number((12+s+i/100000).toFixed(6)),Number((25+s+i/200000).toFixed(6)),100+i%100]));
const xml='<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1"><trk>'+segments.map(seg=>'<trkseg>'+seg.map(([lat,lon,ele])=>'<trkpt lat="'+lat+'" lon="'+lon+'"><ele>'+ele+'</ele></trkpt>').join('')+'</trkseg>').join('')+'</trk></gpx>';
try{for(const viewport of [{width:1280,height:800},{width:390,height:844}]){
 const page=await browser.newPage({viewport,serviceWorkers:'block'});const outside=[],errors=[],dataRequests=[];let privatePhase=true;let releaseMap;const gate=new Promise(r=>releaseMap=r);
 page.on('pageerror',e=>errors.push(e.message));page.on('request',r=>{if(privatePhase&&(r.method()!=='GET'||r.postDataBuffer()!==null||['fetch','xhr'].includes(r.resourceType())))dataRequests.push(r.url());});
 page.on('websocket',s=>{if(privatePhase)dataRequests.push(s.url());});
 await page.route('**/*',async r=>{const u=new URL(r.request().url());if(u.origin!==origin){outside.push(u.href);return r.abort();}if(u.pathname.startsWith('/assets/fleet/'))return r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"/>'});if(u.pathname.endsWith('/leaflet.js'))await gate;return r.continue();});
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
 await page.locator('#gpxFile').setInputFiles({name:'race.gpx',mimeType:'application/gpx+xml',buffer:Buffer.from('<gpx><trk><trkseg><trkpt lat="43.11" lon="77.12"/><trkpt lat="43.12" lon="77.13"/><trkpt lat="43.13" lon="77.14"/></trkseg></trk></gpx>')});await page.waitForFunction(()=>typeof window.releasePrivateRead==='function');await page.locator('#mapPrivacyToggle').click();await page.waitForTimeout(700);outside.length=0;dataRequests.length=0;privatePhase=true;await page.evaluate(()=>window.releasePrivateRead());await page.waitForFunction(()=>document.querySelector('#gpsStatus').textContent==='Загружено точек: 3');assert.ok((await page.locator('#mapPrivacyStatus').textContent()).startsWith('Приватный'));assert.equal(await page.locator('#gpsMap .leaflet-tile').count(),0);await page.waitForTimeout(800);assert.deepEqual(outside,[]);assert.deepEqual(dataRequests,[]);assert.deepEqual(errors,[]);console.log('LAZY_PRIVATE_GPX_PASS '+name+' '+viewport.width+'x'+viewport.height+' 30044 synthetic points KML before map, consent/reimport race');await page.close();
}}finally{await browser.close()}
