// Live CORS probe: only the previously validated public GPX is requested.
// A blank document at the production origin is fulfilled locally; no
// production page is loaded, no credentials or private GPX are used.
// The public GPX response itself is NOT intercepted or replayed.
import assert from 'node:assert/strict';
import {chromium, webkit} from '@playwright/test';

const origin = 'https://beartrailkg.com';
const source = 'https://kyrgyzmap.com/wp-content/uploads/routes/wikiloc-country-cached-source-177463375-5782f785a880.gpx';
const expectedHash = '5782f785a8807cabede4c0e3b30dd740c36a95942c47a1eed71134ebb309bf24';

// Header-only diagnostic using the same fixed public URL; this is NOT a browser pass.
try {
  const probe = await fetch(source, {headers: {Origin: origin}, credentials: 'omit',
    redirect: 'manual', signal: AbortSignal.timeout(30000)});
  try {
    const allowOrigin = probe.headers.get('access-control-allow-origin');
    console.log('PUBLIC_SOURCE_ORIGIN_PROBE ' + JSON.stringify({
      status: probe.status, allowOrigin, originAllowed: allowOrigin === '*' || allowOrigin === origin,
      redirect: probe.status >= 300 && probe.status < 400, vary: probe.headers.get('vary')
    }));
  } finally { await probe.body?.cancel(); }
} catch (e) {
  console.error('PUBLIC_SOURCE_ORIGIN_PROBE_FAILED ' + JSON.stringify({name:e.name, cause:e.cause?.code ?? null}));
}

const failures = [];
for (const [name, engine] of [['chromium', chromium], ['webkit', webkit]]) {
  let browser;
  try {
    browser = await engine.launch();
    const context = await browser.newContext({serviceWorkers: 'block'});
    const page = await context.newPage();
    const unexpected = [], requests = [];
    page.on('requestfailed', r => {
      if (r.url() === source) console.error('PUBLIC_BROWSER_REQUEST_FAILED ' + name + ' ' + JSON.stringify(r.failure()));
    });
    page.on('console', msg => {
      if (msg.type() === 'error') console.error('PUBLIC_BROWSER_CONSOLE ' + name + ' ' + JSON.stringify(msg.text().slice(0, 600)));
    });
    page.on('response', r => {
      if (r.url() === source) console.log('PUBLIC_BROWSER_RESPONSE ' + name + ' status=' + r.status());
    });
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
        console.log('PUBLIC_BROWSER_REQUEST ' + name + ' ' + JSON.stringify(requests.at(-1)));
        if (headers.origin === origin && !headers.cookie && !headers.authorization) {
          return route.continue();
        }
      }
      unexpected.push(request.method() + ' ' + request.resourceType());
      console.error('PUBLIC_BROWSER_GUARD_ABORT ' + name + ' ' + JSON.stringify({method:request.method(), type:request.resourceType(), knownSource:request.url()===source}));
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
  } catch (e) {
    failures.push(name);
    console.error('LIVE_PUBLIC_GPX_CORS_FAIL ' + name + ' ' + JSON.stringify({name:e.name,message:e.message.slice(0,1000)}));
  } finally {
    await browser?.close();
  }
}
assert.deepEqual(failures, [], 'Live browser CORS failures (see diagnostics above)');
