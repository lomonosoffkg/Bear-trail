import http from 'node:http';
import {readFile} from 'node:fs/promises';
const key=process.env.GOOGLE_WEATHER_API_KEY;
const leafletAssets=new Map([
 ['leaflet.js','text/javascript; charset=utf-8'],
 ['leaflet.css','text/css; charset=utf-8'],
 ['LICENSE','text/plain; charset=utf-8'],
 ...['layers.png','layers-2x.png','marker-icon.png','marker-icon-2x.png','marker-shadow.png'].map(file=>['images/'+file,'image/png'])
].map(([file,type])=>['/vendor/leaflet/'+file,{url:new URL('./vendor/leaflet/'+file,import.meta.url),type}]));
for(const file of ['trd.jpg','rubicon.jpg'])leafletAssets.set('/assets/fleet/'+file,{url:new URL('./assets/fleet/'+file,import.meta.url),type:'image/jpeg'});
const limit=Number(process.env.WEATHER_MAX_CALLS_PER_HOUR||60);
let calls=0, hour=0;
const send=(res,status,data)=>{res.writeHead(status,{'Content-Type':'application/json','Cache-Control':'no-store'});res.end(JSON.stringify(data))};
const finite=x=>Number.isFinite(x)?x:null;
const quantity=(v,unit)=>v?.unit===unit?finite(v.quantity??v.value):null;
const dateString=d=>[d.year,String(d.month).padStart(2,'0'),String(d.day).padStart(2,'0')].join('-');
async function forecast(p,date){
 const u=new URL('https://weather.googleapis.com/v1/forecast/days:lookup');
 for(const [k,v] of Object.entries({key,'location.latitude':p.latitude,'location.longitude':p.longitude,days:10,pageSize:10,unitsSystem:'METRIC',languageCode:'ru'}))u.searchParams.set(k,String(v));
 const r=await fetch(u,{signal:AbortSignal.timeout(10000)});
 if(!r.ok)throw Error('provider unavailable');
 const d=(await r.json()).forecastDays?.find(x=>x.displayDate&&dateString(x.displayDate)===date);
 if(!d)return {};
 const parts=[d.daytimeForecast,d.nighttimeForecast].filter(Boolean);
 const amounts=parts.map(x=>quantity(x.precipitation?.qpf,'MILLIMETERS'));
 const gusts=parts.map(x=>quantity(x.wind?.gust,'KILOMETERS_PER_HOUR'));
 return {minC:d.minTemperature?.unit==='CELSIUS'?finite(d.minTemperature.degrees):null,maxC:d.maxTemperature?.unit==='CELSIUS'?finite(d.maxTemperature.degrees):null,precipMm:parts.length===2&&amounts.every(Number.isFinite)?amounts.reduce((a,b)=>a+b,0):null,snowCm:null,gustKmh:gusts.some(Number.isFinite)?Math.max(...gusts.filter(Number.isFinite)):null};
}
http.createServer(async(req,res)=>{
 try{
 if(req.method==='GET'&&(req.url==='/'||req.url==='/index.html')){const html=await readFile(new URL('./index.html',import.meta.url),'utf8');res.writeHead(200,{'Content-Type':'text/html; charset=utf-8'});return res.end(html.replace('</head>','<script>window.BEARTRAIL_WEATHER_ENDPOINT="/api/weather"</script></head>'))}
 const asset=leafletAssets.get(req.url);
 if(req.method==='GET'&&asset){const data=await readFile(asset.url);res.writeHead(200,{'Content-Type':asset.type,'X-Content-Type-Options':'nosniff'});return res.end(data)}
 if(req.method!=='POST'||req.url!=='/api/weather')return send(res,404,{error:'not found'});
 if(!key)return send(res,503,{error:'weather not configured'});
 let body='';for await(const chunk of req){body+=chunk;if(body.length>8192)return send(res,413,{error:'too large'})}
 let data;try{data=JSON.parse(body)}catch{return send(res,400,{error:'invalid JSON'})}
 const {date,points}=data||{};
 const today=new Intl.DateTimeFormat('sv-SE',{timeZone:'Asia/Bishkek'}).format(new Date());
 const delta=(Date.parse(date)-Date.parse(today))/86400000;
 if(typeof date!=='string'||!/^\d{4}-\d{2}-\d{2}$/.test(date)||!Number.isInteger(delta)||delta<0||delta>9||!Array.isArray(points)||points.length<1||points.length>6||points.some(p=>!p||!Number.isFinite(p.latitude)||!Number.isFinite(p.longitude)||p.latitude<39||p.latitude>44||p.longitude<69||p.longitude>81))return send(res,400,{error:'invalid date or points'});
 const h=Math.floor(Date.now()/3600000);if(h!==hour){hour=h;calls=0}
 if(!Number.isFinite(limit)||limit<1||calls+points.length>limit)return send(res,429,{error:'weather quota reached'});
 calls+=points.length;
 const forecasts=await Promise.all(points.map(p=>forecast(p,date)));
 return send(res,200,{source:'Google Maps Weather API',forecasts});
 }catch{return send(res,502,{error:'weather service unavailable'})}
}).listen(Number(process.env.PORT||8080),'0.0.0.0');
