import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {Script} from 'node:vm';
import {prepare} from './prepare-private-gpx-lazy-port.mjs';
import {candidate,localize} from './prepare-localized-lazy-port.mjs';
const bytes=readFileSync(new URL('./fixtures/production-307ab80.html',import.meta.url));
const before=prepare(bytes), files=candidate(bytes), ru=files['index.html'],en=files['en/index.html'];
const matches=(s,re)=>[...s.matchAll(re)].map(m=>m[0]);
test('localization preserves every card, executable script, form, inline CSS and restriction',()=>{
 for(const re of [/<article\b[^>]*>[\s\S]*?<\/article>/g,/<script>([\s\S]*?)<\/script>/g,/<form\b[^>]*>[\s\S]*?<\/form>/g,/<style>[\s\S]*?<\/style>/g])assert.deepEqual(matches(ru,re),matches(before,re));
 assert.equal(matches(ru,/<article\b/g).length,61);
 assert.ok(!ru.includes('Нарын — Тосор — Тамга'));
 assert.ok(ru.includes('id="tosor-restriction"'));
 for(const m of ru.matchAll(/<script>([\s\S]*?)<\/script>/g))new Script(m[1]);
});
test('canonical, alternates, JSON-LD, FAQ and demo limitations match both pages',()=>{
 for(const [page,lang,path] of [[ru,'ru','/'],[en,'en','/en/']]){
  assert.equal(matches(page,/<link rel="canonical"[^>]*>/g).length,1);
  assert.ok(page.includes('<link rel="canonical" href="https://beartrailkg.com'+path+'">'));
  for(const [l,p] of [['ru','/'],['en','/en/'],['x-default','/']])assert.ok(page.includes('<link rel="alternate" hreflang="'+l+'" href="https://beartrailkg.com'+p+'">'));
  const schema=JSON.parse(page.match(/<script type="application\/ld\+json">([\s\S]*?)<\/script>/)[1]);
  assert.equal(schema['@graph'].find(x=>x['@type']==='WebPage').inLanguage,lang);
  assert.equal(matches(page.match(/<section id="rental-questions"[\s\S]*?<\/section>/)[0],/<details>/g).length,6);
  assert.equal(matches(page,/https:\/\/wa\.me\/message\/FWLP27IPSRIPC1/g).length,2);
  assert.ok(page.includes('/assets/rental-seo.css'));
 }
 assert.ok(ru.includes('онлайн-бронирование недоступно'));assert.ok(en.includes('online booking is not yet available'));
 assert.ok(en.includes('Tosor Pass is prohibited'));
 assert.equal(matches(files['sitemap.xml'],/<loc>/g).length,2);
 assert.ok(files['robots.txt'].includes('Sitemap: https://beartrailkg.com/sitemap.xml'));
});
test('reject stale source and changed localization anchors',()=>{
 assert.throws(()=>candidate(Buffer.concat([bytes,Buffer.from(' ')])),/Unexpected production blob/);
 assert.throws(()=>localize(before.replace('<section id="routes">','<section id="changed">')),/Unexpected SEO anchor/);
 assert.throws(()=>localize(ru),/Unexpected SEO anchor/);
});
