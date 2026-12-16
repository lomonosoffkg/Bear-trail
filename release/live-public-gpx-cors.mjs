// Live CORS probe: only the previously validated public GPX is requested.
// A blank document at the production origin is fulfilled locally; no
// production page is loaded, no credentials or private GPX are used.
// The public GPX response itself is NOT intercepted or replayed.
import assert from 'node:assert/strict';
import {chromium, webkit} from '@playwright/test';

const origin = 'https://beartrailkg.com';
const source = 'https://kyrgyzmap.com/wp-content/uploads/routes/wikiloc-country-cached-source-177463375-5782f785a880.gpx';
const expectedHash = '5782f785a8807cabede4c0e3b30dd740c36a95942c47a1eed71134ebb309bf24';

for (const [name, engine] of [['chromium', chromium], ['webkit', webkit]]) {
  const browser = await engine.launch();
  try {
    const context = await browser.newContext({serviceWorkers: 'block'});
    const page = await context.newPage();
    const unexpected = [], requests = [];
    await context.route('**/*', async route => {
      const request = route.request();
      if (request.url() === origin + '/' && request.isNavigationRequest() && request.method() === 'GET') {
        return route.fulfill({status: 200, contentType: 'text/html',
          headers: {'referrer-policy': 'no-referrer'},
          body: '<!doctype html><meta charset="utf-8"><title>BearTrail CORS probe</title>'});
      }
      if (request.url() === source && request.method() === 'GET' &&
          request.resourceType() === 'fetch' && request.postDataBuffer() === null) {
        const headers = await request.allHeaders();
        requests.push({origin: headers.origin, credentialFree: !headers.cookie && !headers.authorization});
        if (headers.origin === origin && !headers.cookie && !headers.authorization) {
          return route.continue();
        }
      }
      unexpected.push(request.method() + ' ' + request.resourceType());
      return route.abort();
    });
    await page.goto(origin + '/');
    const result = await page.evaluate(async url => {
      const response = await fetch(url, {mode: 'cors', credentials: 'omit',
        redirect: 'error', signal: AbortSignal.timeout(30000)});
      if (!response.ok || response.type !== 'cors' || !response.body) {
        throw new Error('Unexpected response status/type: ' + response.status + '/' + response.type);
      }
      const reader = response.body.getReader();
      let size = 0;
      const chunks = [];
      while (true) {
        const {done, value} = await reader.read();
        if (done) break;
        size += value.byteLength;
        if (size > 20000000) { await reader.cancel(); throw new Error('Public file exceeds 20 MB'); }
        chunks.push(value);
      }
      const bytes = new Uint8Array(size);
      let offset = 0;
      for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
      const hash = [...new Uint8Array(await crypto.subtle.digest('SHA-256', bytes))]
        .map(n => n.toString(16).padStart(2, '0')).join('');
      const xml = new DOMParser().parseFromString(new TextDecoder().decode(bytes), 'application/xml');
      if (xml.querySelector('parsererror')) throw new Error('Invalid GPX XML');
      return {status: response.status, type: response.type, size, hash,
        points: xml.querySelectorAll('trkpt, rtept').length,
        segments: xml.querySelectorAll('trkseg, rte').length};
    }, source);
    assert.deepEqual(requests, [{origin, credentialFree: true}]);
    assert.deepEqual(unexpected, []);
    assert.equal(result.hash, expectedHash, 'Public source bytes changed; verify separately');
    assert.equal(result.points, 20005);
    assert.equal(result.segments, 1);
    console.log('LIVE_PUBLIC_GPX_CORS_PASS ' + name + ' ' + JSON.stringify(result));
  } finally {
    await browser.close();
  }
}
