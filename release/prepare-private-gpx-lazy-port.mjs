// Offline candidate only; never deploy. Pinned production input.
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {pathToFileURL} from 'node:url';
export function port(html){
 const replace=(s,a,b)=>{if(s.split(a).length!==2)throw Error("Expected one occurrence: "+a.slice(0,100));return s.replace(a,()=>b)};
 const maps=[...html.matchAll(/<script>\(\(\)=>\{const input=document\.getElementById\('gpxFile'\)[\s\S]*?<\/script>/g)];
 if(maps.length!==1)throw Error("Expected one production map script");
 const original=maps[0][0];let m=original;
 const r=(a,b)=>{m=replace(m,a,b)};
 r("let map,layer,segments=[],revision=0;","let map,layer,segments=[],revision=0,privateMode=true;\nconst privateBeforeMap=()=>{privateMode=true;weatherRequest++;poiButton.disabled=true;weatherButton.disabled=true;showPoints()};\nlet enablePrivate=privateBeforeMap;");
 r("let mapPending=null,mapObserver=null,mapPanel=null;","let mapPending=null,mapObserver=null,mapPanel=null,mapModePanel=null;");
 r("if(mapPanel){mapPanel.remove();mapPanel=null}","if(mapPanel){mapPanel.remove();mapPanel=null}\n    if(mapModePanel){mapModePanel.remove();mapModePanel=null}\n    enablePrivate=privateBeforeMap;enablePrivate();");
 r("poiOutput.replaceChildren();const cards=","poiOutput.replaceChildren();if(privateMode){poiOutput.textContent='Приватный режим: внешние сервисы отключены.';return}const cards=");
 r("card.dataset.weatherLon=lon.toFixed(5);for(const [label,url]","card.dataset.weatherLon=lon.toFixed(5);if(!privateMode)for(const [label,url]");
 r("weatherStatus.textContent='Ключевые точки GPX готовы.","if(privateMode){weatherStatus.textContent='Приватный режим: координаты остаются на устройстве.';return}weatherStatus.textContent='Ключевые точки GPX готовы.");
 r("weatherButton.addEventListener('click',async()=>{showPoints();","weatherButton.addEventListener('click',async()=>{if(privateMode)return;showPoints();");
 r("if(track===revision)weatherStatus.textContent='Прогноз недоступен:","if(ticket===weatherRequest&&track===revision&&!privateMode)weatherStatus.textContent='Прогноз недоступен:");
 r("finally{weatherButton.disabled=false}});function initMap()","finally{if(ticket===weatherRequest)weatherButton.disabled=privateMode}});poiButton.disabled=true;weatherButton.disabled=true;function initMap()");
 r("attribution:'&copy; OpenStreetMap contributors'}).addTo(map);","attribution:'&copy; OpenStreetMap contributors'});");
 r("L.control.layers({'Обычная карта':street,'Рельеф':topo},{'GPX-маршрут':tracks}).addTo(map);map.bearTracks=tracks;","const onlineLayers=L.control.layers({'Обычная карта':street,'Рельеф':topo},{'GPX-маршрут':tracks});map.bearTracks=tracks;\nconst modePanel=document.createElement('div');mapModePanel=modePanel;mapElement.before(modePanel);\nconst mode=document.createElement('button');mode.type='button';mode.id='mapPrivacyToggle';modePanel.append(mode);\nconst note=document.createElement('p');note.id='mapPrivacyStatus';note.setAttribute('role','status');modePanel.append(note);\nconst syncMode=()=>{mode.textContent=privateMode?'Включить онлайн-карту':'Включить приватный режим';mode.setAttribute('aria-pressed',String(privateMode));note.textContent=privateMode?'Приватный режим: без внешних карт и передачи координат.':'Онлайн-карта: поставщики карт получают сведения о просматриваемой области.';poiButton.disabled=privateMode;weatherButton.disabled=privateMode;showPoints()};\nenablePrivate=()=>{privateMode=true;map.stop();map.removeLayer(street);map.removeLayer(topo);onlineLayers.remove();weatherRequest++;syncMode()};\nmode.onclick=()=>{if(!privateMode){enablePrivate();return}if(!window.confirm('Внешний картографический сервис получит сведения о просматриваемой области, в том числе о местоположении загруженного маршрута. Продолжить?'))return;privateMode=false;street.addTo(map);onlineLayers.addTo(map);syncMode()};syncMode();");
 r("apply.onclick=()=>{const f=file.files[0]","apply.onclick=()=>{enablePrivate();const f=file.files[0]");
 r("async function loadTrack(file){","async function loadTrack(file,local=false){");
 r("if(current!==revision)return;const doc=new DOMParser()","if(current!==revision)return;if(local)enablePrivate();const doc=new DOMParser()");
 r("input.addEventListener('change',()=>loadTrack(input.files[0]));","input.addEventListener('change',()=>{enablePrivate();loadTrack(input.files[0],true)});");
 r("b.addEventListener('click',async()=>{const ticket=++revision;","b.addEventListener('click',async()=>{if(privateMode&&!window.confirm('Загрузить публичный трек с внешнего сайта kyrgyzmap.com? Ваш локальный GPX не будет отправлен.'))return;const ticket=++revision;");
 r("status.textContent='Загрузка GPX из источника…';try{const url=new URL(link.href);if(url.protocol!=='https:'||url.hostname!=='kyrgyzmap.com')throw Error('Источник не поддерживается');const response=await fetch(url,{credentials:'omit',signal:AbortSignal.timeout(20000)});","status.textContent='Загрузка GPX из источника…';let sourceUrl=null;try{const url=new URL(link.href);if(url.origin!=='https://kyrgyzmap.com'||url.username||url.password||url.search||url.hash||!url.pathname.endsWith('.gpx'))throw Error('Источник не поддерживается');sourceUrl=url.href;const response=await fetch(url,{mode:'cors',credentials:'omit',redirect:'error',referrerPolicy:'no-referrer',signal:AbortSignal.timeout(20000)});");
 r("catch(e){if(ticket===revision)status.textContent='Автозагрузка недоступна. Скачайте GPX по исходной ссылке и выберите файл вручную. '+e.message}finally{b.disabled=false}","catch(e){if(ticket===revision){status.textContent='Автозагрузка недоступна. Скачайте GPX по исходной ссылке и выберите файл вручную.';if(sourceUrl){const manual=document.createElement('a');manual.id='publicGpxManualDownload';manual.href=sourceUrl;manual.target='_blank';manual.rel='noopener noreferrer';manual.referrerPolicy='no-referrer';manual.textContent='Открыть исходный GPX (внешний сайт)';status.append(' ',manual)}}}finally{b.disabled=false}");
 let result=replace(html,original,m);
 result=replace(result,"Карта требует интернета. Для офлайн-навигации заранее скачайте карты в OsmAnd.","Приватный режим не загружает внешние карты. Онлайн-карту можно включить отдельно после согласия. Для офлайн-навигации заранее скачайте карты в OsmAnd.");
 if(replace(replace(result,m,original),"Приватный режим не загружает внешние карты. Онлайн-карту можно включить отдельно после согласия. Для офлайн-навигации заранее скачайте карты в OsmAnd.","Карта требует интернета. Для офлайн-навигации заранее скачайте карты в OsmAnd.")!==html)throw Error("Unexpected changes outside GPX");
 return result;
}
export function applySafetyAndMetadata(html){
 const once=(a,b)=>{if(html.split(a).length!==2)throw Error('Expected one release anchor: '+a.slice(0,80));html=html.replace(a,()=>b)};
 if(/rel=["']canonical["']|name=["']description["']/i.test(html))throw Error('Unexpected existing metadata; rebase required');
 const forbidden='<article><h3>Нарын — Тосор — Тамга</h3><p>Нарынская / Иссык-Кульская</p><p>219 км по программе тура; сложный перевал, только после проверки и согласования аренды</p><p>GPX: отсутствует · проверка на местности: нет</p><a href="https://kyrgyzroutes.com/tour/kyrgyzstan-self-drive-tour/" target="_blank" rel="noopener noreferrer">Источник: Kyrgyz Routes</a></article>';
 once(forbidden,'');
 if(/Тосор|Tosor/i.test(html))throw Error('Unexpected remaining Tosor reference; review required');
 once('<section id="independent-routes"><h2>Маршруты из независимых источников</h2>','<section id="independent-routes"><h2>Маршруты из независимых источников</h2><p id="tosor-restriction">Проезд через перевал Тосор на автомобилях Bear Trail запрещён.</p>');
 once('<title>Bear Trail | Кыргызстан</title>','<title>Прокат внедорожников 4×4 в Кыргызстане | Bear Trail</title>\n<meta name="description" content="Bear Trail — прокат внедорожников в Кыргызстане. Toyota 4Runner и Jeep Wrangler Rubicon. Демонстрационный расчёт аренды; даты и условия уточняйте в WhatsApp.">\n<link rel="canonical" href="https://beartrailkg.com/">');
 return html;
}
export function prepare(bytes){const hash=createHash('sha1').update('blob '+bytes.length+'\0').update(bytes).digest('hex');if(hash!=='90aafa7f2c18d390b011475ec7db43e7b623d99b')throw Error('Unexpected production blob; rebase required');return applySafetyAndMetadata(port(bytes.toString('utf8')));}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){if(process.argv.length!==3)throw Error('Usage: node prepare-private-gpx-lazy-port.mjs pinned-index.html > candidate.html');process.stdout.write(prepare(readFileSync(process.argv[2])));}
