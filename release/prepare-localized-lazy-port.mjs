// Offline candidate only. No deployment.
import {readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {join,dirname} from 'node:path';
import {pathToFileURL} from 'node:url';
import {prepare} from './prepare-private-gpx-lazy-port.mjs';
const {pairs,templates}=JSON.parse(readFileSync(new URL('./localized-307ab80.json',import.meta.url),'utf8'));
export function localize(html){
 for(const [a,b] of pairs){
  if(html.split(a).length!==2)throw Error('Unexpected SEO anchor: '+a.slice(0,80));
  html=html.replace(a,()=>b);
 }
 return html;
}
export function candidate(bytes){return {'index.html':localize(prepare(bytes)),...templates};}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 if(process.argv.length!==4)throw Error('Usage: node prepare-localized-lazy-port.mjs pinned.html output-directory');
 for(const [path,content] of Object.entries(candidate(readFileSync(process.argv[2])))){
  const out=join(process.argv[3],path);mkdirSync(dirname(out),{recursive:true});writeFileSync(out,content,{flag:'wx'});
 }
}
