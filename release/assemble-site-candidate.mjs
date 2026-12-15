// Assemble an ephemeral candidate; no network, credentials, deploy or overwrite.
import {readFileSync,writeFileSync,mkdirSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {join,dirname} from 'node:path';
import {fileURLToPath,pathToFileURL} from 'node:url';
import {candidate} from './prepare-localized-lazy-port.mjs';
const root=fileURLToPath(new URL('../',import.meta.url));
const pins=JSON.parse(readFileSync(new URL('./production-307ab80-assets.json',import.meta.url),'utf8'));
const generatedPaths=['assets/rental-seo.css','en/index.html','index.html','robots.txt','sitemap.xml'];
export const gitBlob=bytes=>createHash('sha1').update('blob '+bytes.length+'\0').update(bytes).digest('hex');
const sha256=bytes=>createHash('sha256').update(bytes).digest('hex');
const read=path=>readFileSync(join(root,path));
export function collect(readSource=read){
 const input=readSource('release/fixtures/production-307ab80.html');
 if(gitBlob(input)!==pins.sourceBlob)throw Error('Source blob mismatch');
 const generated=candidate(input);
 if(JSON.stringify(Object.keys(generated).sort())!==JSON.stringify(generatedPaths))throw Error('Unexpected generated file set');
 const files=new Map(Object.entries(generated).map(([name,content])=>[name,Buffer.from(content)]));
 for(const {dest,src,sha} of pins.assets){
  if(files.has(dest))throw Error('Duplicate output: '+dest);
  const bytes=readSource(src);
  if(gitBlob(bytes)!==sha)throw Error('Asset blob mismatch: '+dest);
  files.set(dest,bytes);
 }
 const entries=[...files].sort(([a],[b])=>a<b?-1:a>b?1:0);
 return {files:new Map(entries),manifest:{productionCommit:pins.productionCommit,sourceBlob:pins.sourceBlob,files:entries.map(([path,bytes])=>({path,bytes:bytes.length,gitBlob:gitBlob(bytes),sha256:sha256(bytes)}))}};
}
export function assemble(output,readSource=read){
 const {files,manifest}=collect(readSource);
 // Never touch an existing directory, including the production tree.
 mkdirSync(output);
 for(const [path,bytes] of files){
  const dest=join(output,path);mkdirSync(dirname(dest),{recursive:true});writeFileSync(dest,bytes,{flag:'wx'});
 }
 return manifest;
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 if(process.argv.length!==3)throw Error('Usage: node release/assemble-site-candidate.mjs NEW-directory');
 console.log(JSON.stringify(assemble(process.argv[2]),null,2));
}
