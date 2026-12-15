import {chromium,webkit} from '@playwright/test';
import assert from 'node:assert/strict';
const name=process.env.BT_TEST_BROWSER, origin='http://127.0.0.1:8765';
const browser=await ({chromium,webkit})[name].launch();
try{
 for(const viewport of [{width:1280,height:800},{width:375,height:667}]){
  const page=await browser.newPage({viewport,javaScriptEnabled:false,serviceWorkers:'block'});
  const outside=[];
  await page.route('**/*',async r=>{const u=new URL(r.request().url());if(u.origin!==origin){outside.push(u.href);return r.abort()}if(u.pathname.startsWith('/assets/fleet/'))return r.fulfill({contentType:'image/svg+xml',body:'<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"/>'});return r.continue()});
  for(const [path,lang,other] of [['/','ru','/en/'],['/en/','en','/']]){
   const response=await page.goto(origin+path);assert.equal(response.status(),200);
   assert.equal(await page.locator('html').getAttribute('lang'),lang);
   assert.equal(await page.locator('link[rel=canonical]').getAttribute('href'),'https://beartrailkg.com'+path);
   assert.equal(await page.locator('link[rel=alternate][hreflang]').count(),3);
   assert.equal(await page.locator('#rental-questions details').count(),6);
   await page.locator('#rental-questions summary').first().click();
   assert.notEqual(await page.locator('#rental-questions details').first().getAttribute('open'),null);
   await page.locator('.hero').scrollIntoViewIfNeeded();assert.ok(await page.locator('.hero .rental-status').isVisible());
   for(const a of await page.locator('.hero .hero-actions a').all()){const b=await a.boundingBox();assert.ok(b&&b.x>=0&&b.x+b.width<=viewport.width+1,'hero action overflow')}
   await page.locator('.language-nav a[href="'+other+'"]').click();await page.waitForURL(origin+other);
   assert.equal(await page.locator('html').getAttribute('lang'),lang==='en'?'ru':'en');
  }
  assert.deepEqual(outside,[]);await page.close();
  console.log('LOCALIZED_LAZY_SEO_PASS '+name+' '+viewport.width+'x'+viewport.height+' RU/EN without JS');
 }
}finally{await browser.close()}
