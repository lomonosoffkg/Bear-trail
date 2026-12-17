import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {Script} from 'node:vm';
import {prepare,port,applySafetyAndMetadata} from './prepare-private-gpx-lazy-port.mjs';
const input=readFileSync(new URL('./fixtures/production-307ab80.html',import.meta.url));
test('pinned source, output scripts parse, unrelated production assets and code retained',()=>{const out=prepare(input),source=input.toString('utf8');const scripts=s=>[...s.matchAll(/<script\b[^>]*>([\s\S]*?)<\/script>/g)].map(m=>m[1]);const a=scripts(source),b=scripts(out);assert.equal(a.length,b.length);for(let i=0;i<a.length;i++){new Script(b[i]);if(!a[i].includes("getElementById('gpxFile')"))assert.equal(a[i],b[i]);}for(const fragment of ['toyota-4runner-960.e06ec2d80c4b.jpg','jeep-rubicon-front-960.84cc12bea052.jpg','/assets/vendor/leaflet-1.9.4/leaflet.js','mapPrivacyToggle','privateMode=true','if(local)enablePrivate();const doc'])assert.ok(out.includes(fragment),fragment);assert.equal((out.match(/https:\/\/wa\.me\/message\/FWLP27IPSRIPC1/g)||[]).length,2);assert.equal(out.match(/<section id="fleet">[\s\S]*?<\/section>/)[0],source.match(/<section id="fleet">[\s\S]*?<\/section>/)[0]);});
test('reject changed source bytes',()=>assert.throws(()=>prepare(Buffer.concat([input,Buffer.from(' ')])),/Unexpected production blob/));
test('reject changed privacy anchors',()=>{for(const anchor of ["let map,layer,segments=[],revision=0;","if(current!==revision)return;const doc=new DOMParser()","apply.onclick=()=>{const f=file.files[0]","L.control.layers({'Обычная карта':street,'Рельеф':topo},{'GPX-маршрут':tracks}).addTo(map);map.bearTracks=tracks;"])assert.throws(()=>port(input.toString().replace(anchor,'BROKEN')),/Expected one occurrence/);});

test('release candidate excludes only the forbidden card and adds one canonical',()=>{
 const original=port(input.toString('utf8')),out=prepare(input);
 const cards=s=>[...s.matchAll(/<article\b[^>]*>[\s\S]*?<\/article>/g)].map(m=>m[0]);
 const scripts=s=>[...s.matchAll(/<script\b[^>]*>[\s\S]*?<\/script>/g)].map(m=>m[0]);
 assert.equal(cards(original).length,62);
 assert.equal(cards(out).length,61);
 assert.deepEqual(cards(out),cards(original).filter(c=>!c.includes('Нарын — Тосор — Тамга')));
 assert.deepEqual(scripts(out),scripts(original));
 assert.equal((out.match(/Тосор/g)||[]).length,1);
 assert.equal((out.match(/rel="canonical"/g)||[]).length,1);
 assert.ok(out.includes('<link rel="canonical" href="https://beartrailkg.com/">'));
 assert.ok(out.includes('id="tosor-restriction"'));
});
test('release safety port rejects stale anchors and unexpected metadata',()=>{
 const source=port(input.toString('utf8'));
 for(const changed of [
  source.replace('Нарын — Тосор — Тамга','Нарын — изменён'),
  source.replace('<title>Bear Trail | Кыргызстан</title>','<title>Other</title>'),
  source.replace('</head>','<link rel="canonical" href="/"></head>'),
  source.replace('</body>','<p>Tosor</p></body>')])
  assert.throws(()=>applySafetyAndMetadata(changed),/Expected one release anchor|Unexpected/);
});

test('generated GPX point parser rejects non-decimal coordinates without rejecting decimal syntax',()=>{
 const out=prepare(input);
 const match=out.match(/map\(p=>(\{const a=p\.getAttribute\('lat'\),b=p\.getAttribute\('lon'\);[\s\S]*?return \[lat,lon,[^\]]+\]\})\)/);
 assert.ok(match,'generated parser present');
 const parse=new Script('p=>'+match[1]).runInNewContext();
 const point=(lat,lon)=>({getAttribute:k=>k==='lat'?lat:lon,children:[]});
 for(const [lat,lon] of [['0x10','20'],['10','2e1'],['0b10','20'],['90.1','10'],['','10']])
  assert.throws(()=>parse(point(lat,lon)),/координат/);
 assert.deepEqual(Array.from(parse(point(' +10.25 ','-.5'))),[10.25,-0.5,null]);
 assert.deepEqual(Array.from(parse(point('0','180'))),[0,180,null]);
});
