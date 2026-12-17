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

test('generated public GPX reader cancels rejected/stale bodies and releases its lock',async()=>{
 const out=prepare(input);
 const start=out.indexOf('if(ticket!==revision||!response.ok)');
 const end=out.indexOf('await loadTrack(new Blob(chunks)',start);
 assert.ok(start>=0&&end>start,'generated download boundary present');
 const run=new Script('(async(response,state,counts)=>{const ticket=1;'+out.slice(start,end).replaceAll('revision','state.revision')+'counts.accepted=true})').runInNewContext();
 async function scenario(kind){
  const counts={cancel:0,release:0,read:0,bodyCancel:0,accepted:false},state={revision:1};
  const reader={read:async()=>{counts.read++;if(kind==='stale')state.revision=2;if(kind==='read-error')throw Error('read failed');return counts.read===1?{done:false,value:{byteLength:kind==='oversize'?20000001:3}}:{done:true}},cancel:async()=>{counts.cancel++},releaseLock:()=>{counts.release++}};
  const response={ok:kind!=='http',status:503,body:kind==='empty'?null:{cancel:async()=>{counts.bodyCancel++},getReader:()=>reader}};
  let error;try{await run(response,state,counts)}catch(e){error=e.message}
  return {...counts,error};
 }
 assert.deepEqual(await scenario('http'),{cancel:0,release:0,read:0,bodyCancel:1,accepted:false,error:'HTTP 503'});
 assert.deepEqual(await scenario('stale'),{cancel:1,release:1,read:1,bodyCancel:0,accepted:false,error:undefined});
 assert.deepEqual(await scenario('ok'),{cancel:0,release:1,read:2,bodyCancel:0,accepted:true,error:undefined});
 assert.deepEqual(await scenario('oversize'),{cancel:1,release:1,read:1,bodyCancel:0,accepted:false,error:'Файл больше 20 МБ'});
 assert.deepEqual(await scenario('read-error'),{cancel:1,release:1,read:1,bodyCancel:0,accepted:false,error:'read failed'});
 assert.deepEqual(await scenario('empty'),{cancel:0,release:0,read:0,bodyCancel:0,accepted:false,error:'Пустой ответ GPX'});
});

test('generated public GPX download aborts immediately on local import or replacement and clears its deadline',async()=>{
 const out=prepare(input);
 const begin=out.indexOf('let map,layer,segments=[],revision=0,privateMode=true;');
 const end=out.indexOf('const privateBeforeMap=',begin);
 const handlers=out.indexOf("input.addEventListener('change',",end);
 const handlerEnd=out.indexOf("button.addEventListener('click',",handlers);
 assert.ok(begin>=0&&end>begin&&handlers>end&&handlerEnd>handlers);
 const setup=new Script('(function(env){const {input,status,document,window,URL,AbortController,AbortSignal,setTimeout,clearTimeout,fetch,enablePrivate}=env;'+out.slice(begin,end)+';const loadTrack=(file,local)=>{++revision;env.imports.push([file,local])};'+out.slice(handlers,handlerEnd)+';})').runInNewContext();
 const calls=[],buttons=[],imports=[],timers=new Map();
 let nextTimer=0,consent=true;
 class Controller{constructor(){this.signal={aborted:false}}abort(){if(this.signal.aborted)return;this.signal.aborted=true;this.signal.reject?.(Error('aborted'))}}
 const localInput={files:[],addEventListener:(_,fn)=>{localInput.change=fn}};
 const links=['a','b'].map(name=>({href:'https://kyrgyzmap.com/'+name+'.gpx',after:b=>buttons.push(b)}));
 const status={textContent:'',append(){}};
 setup({input:localInput,status,document:{querySelectorAll:()=>links,createElement:()=>({addEventListener(_,fn){this.click=fn}}),getElementById:()=>({scrollIntoView(){}})},window:{confirm:()=>consent},URL,AbortController:Controller,AbortSignal:{timeout:()=>({aborted:false})},setTimeout:fn=>{timers.set(++nextTimer,fn);return nextTimer},clearTimeout:id=>timers.delete(id),fetch:(_,options)=>{calls.push(options.signal);return new Promise((_,reject)=>{options.signal.reject=reject})},enablePrivate(){},imports});
 const first=buttons[0].click();
 assert.equal(calls.length,1);
 consent=false;await buttons[1].click();assert.equal(calls[0].aborted,false);assert.equal(calls.length,1);
 consent=true;localInput.change();assert.equal(calls[0].aborted,false);
 localInput.files=[{name:'synthetic.gpx'}];localInput.change();
 assert.equal(calls[0].aborted,true,'local import must abort pending public request immediately');
 await first;assert.equal(imports.length,1);assert.equal(timers.size,0);assert.equal(buttons[0].disabled,false);
 const second=buttons[0].click(),third=buttons[1].click();
 assert.equal(calls[1].aborted,true,'replacement must abort previous public request');
 await second;assert.equal(calls[2].aborted,false);assert.equal(timers.size,1);
 localInput.change();assert.equal(calls[2].aborted,true,'old finally must not clear current request');
 await third;assert.equal(timers.size,0);
 const fourth=buttons[0].click();assert.equal(timers.size,1);
 [...timers.values()][0]();await fourth;
 assert.equal(calls[3].aborted,true);assert.equal(timers.size,0);assert.equal(buttons[0].disabled,false);
 assert.ok(status.textContent.includes('Автозагрузка недоступна'));
});

async function weatherBoundary(out, scenario, Url=URL) {
 const begin=out.indexOf("const weatherButton=document.getElementById('weatherLoad')");
 const end=out.indexOf("function initMap()",begin);
 if(begin<0||end<=begin)throw Error('weather handler missing');
 const state={requests:0,redirected:0,rendered:0,options:null};
 const button={disabled:false,addEventListener(_,fn){this.click=fn}};
 const date={value:'2027-02-20',min:'2027-02-19'};
 const weatherStatus={textContent:''},card={dataset:{weatherLat:'1.0',weatherLon:'2.0'},append(){state.rendered++}};
 const env={document:{getElementById:id=>id==='weatherLoad'?button:date,createElement:()=>({})},window:{BEARTRAIL_WEATHER_ENDPOINT:scenario==='foreign'?'https://other.invalid/weather':'/weather'},location:{href:'https://beartrailkg.com/',origin:'https://beartrailkg.com'},URL:Url,AbortSignal:{timeout:()=>({})},fetch:async(_,options)=>{state.requests++;state.options=options;if(scenario==='redirect'){if(options.redirect==='error')throw Error('redirect blocked');state.redirected++;}return {ok:true,json:async()=>({forecasts:[{}]})}},privateMode:scenario==='private',revision:1,showPoints(){},results:{querySelectorAll:()=>[card]},weatherStatus,poiButton:{}};
 new Function('env','const {document,window,location,URL,AbortSignal,fetch,privateMode,revision,showPoints,results,weatherStatus,poiButton}=env;'+out.slice(begin,end))(env);
 await button.click();
 return state;
}

test('weather coordinate POST rejects redirects and foreign endpoints and stays off in private mode',async()=>{
 const out=prepare(input);
 const redirect=await weatherBoundary(out,'redirect');
 assert.equal(redirect.requests,1);
 assert.equal(redirect.redirected,0);
 assert.equal(redirect.rendered,0);
 const normal=await weatherBoundary(out,'normal');
 assert.equal(normal.rendered,1);
 assert.equal(normal.options.mode,'same-origin');
 assert.equal(normal.options.redirect,'error');
 assert.equal(normal.options.referrerPolicy,'no-referrer');
 assert.equal((await weatherBoundary(out,'private')).requests,0);
 assert.equal((await weatherBoundary(out,'foreign')).requests,0);
});
