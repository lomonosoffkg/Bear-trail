// Offline only. Never run against a live checkout or publish its output.
// Usage: node release/prepare-private-gpx-port.mjs /scratch/seo/public/index.html /scratch/private-gpx/website > /scratch/combined-index.html
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {join} from 'node:path';
const blob=b=>createHash('sha1').update('blob '+b.length+'\0').update(b).digest('hex');
const requireBlob=(b,sha,label)=>{if(blob(b)!==sha)throw Error('Unexpected Git blob: '+label);return b;};
const args=process.argv.slice(2);
if(args.length!==2)throw Error('Provide prepared SEO index and pinned GPX website directory');
const [seoIndex,website]=args;
const production=requireBlob(readFileSync(seoIndex),'cf006c16d0942deb67ce1861bbabad52cd69f3c4','SEO index').toString('utf8');
const verified=requireBlob(readFileSync(join(website,'index.html')),'42819ab4e738a071f08a35b356624eb77f469def','GPX index').toString('utf8');
const assets=[
  [
    "assets/fleet/rubicon.jpg",
    "99754a4bfa6069279118affc3aafb4c3c96aa14a"
  ],
  [
    "assets/fleet/trd.jpg",
    "caecf741221a608ef138ff99814e149c11e1c870"
  ],
  [
    "vendor/leaflet/LICENSE",
    "bcb3ba1aca095155857556d96e3193a50fe1bd11"
  ],
  [
    "vendor/leaflet/images/layers-2x.png",
    "200c333dca9652ac4cba004d609e5af4eee168c1"
  ],
  [
    "vendor/leaflet/images/layers.png",
    "1a72e5784b2b456eac5d7670738db80697af3377"
  ],
  [
    "vendor/leaflet/images/marker-icon-2x.png",
    "88f9e501888c9c6cb29ad340d9a888627dd1b6d8"
  ],
  [
    "vendor/leaflet/images/marker-icon.png",
    "950edf24677ded147df13b26f91baa2b0fa70513"
  ],
  [
    "vendor/leaflet/images/marker-shadow.png",
    "9fd2979532a19a15b824ce763c76e04a8dafadfb"
  ],
  [
    "vendor/leaflet/leaflet.css",
    "2961b7618a57617d1015d31d2094c425c3d86ce9"
  ],
  [
    "vendor/leaflet/leaflet.js",
    "a3bf693d0fcaff885cc5f21b3a699aaa567b3533"
  ]
];
for(const [path,sha] of assets)requireBlob(readFileSync(join(website,path)),sha,path);
function compose(production, verified) {
  const one=(html,re)=>{const hits=[...html.matchAll(re)];if(hits.length!==1)throw Error("Expected one match: "+re.source);return hits[0][0];};
  const fleet=/<section id="fleet">[\s\S]*?<\/section>/g;
  const map=/<script>\(\(\)=>\{const input=document\.getElementById\('gpxFile'\)[\s\S]*?<\/script>/g;
  const oldLeaf=/<link rel="stylesheet" href="https:\/\/unpkg\.com\/leaflet@1\.9\.4\/dist\/leaflet\.css" crossorigin=""><script src="https:\/\/unpkg\.com\/leaflet@1\.9\.4\/dist\/leaflet\.js" crossorigin=""><\/script>/g;
  const newLeaf=/<link rel="stylesheet" href="\.\/vendor\/leaflet\/leaflet\.css" crossorigin=""><script src="\.\/vendor\/leaflet\/leaflet\.js" crossorigin=""><\/script>/g;
  const oldMap=one(production,map);
  if(oldMap.includes("satelliteButton"))throw Error("Unexpected satellite feature in production");
  const fixedMap=one(verified,map);
  const satellite=one(fixedMap,/const satelliteButton=document\.createElement\('button'\);[\s\S]*?window\.open\(u\.href,'_blank','noopener,noreferrer'\)\};(?=const panel=document\.createElement\('section'\))/g);
  const candidateMap=fixedMap.replace(satellite,"");
  if(candidateMap.includes("satelliteButton")||!candidateMap.includes("revision=0,privateMode=true,enablePrivate="))throw Error("Unexpected privacy port");
  const replacements=[[one(production,fleet),one(verified,fleet)],[one(production,oldLeaf),one(verified,newLeaf)],[oldMap,candidateMap]];
  let html=production;
  for(const [before,after] of replacements){if(html.split(before).length!==2)throw Error("Non-unique source");html=html.replace(before,()=>after);}
  let reversed=html;
  for(const [before,after] of [...replacements].reverse()){if(reversed.split(after).length!==2)throw Error("Non-unique output");reversed=reversed.replace(after,()=>before);}
  if(reversed!==production)throw Error("Unrelated bytes changed");
  const wa=x=>(x.match(/https:\/\/wa\.me\/message\/FWLP27IPSRIPC1/g)||[]).length;
  if(wa(production)!==2||wa(html)!==2||html.includes("Нарын — Тосор — Тамга")||html.includes("https://unpkg.com/leaflet@1.9.4"))throw Error("Release invariant violated");
  return html;
}
const html=compose(production,verified);
requireBlob(Buffer.from(html,'utf8'),'56b64645baa7843c655fdcd08accedc06e24c4c7','combined index');
process.stdout.write(html);
