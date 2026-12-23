// Exchange only small synthetic test messages in immutable, run-local artifacts.
// No manifests, auth headers, certificates, checkout files, or device logs.
import {mkdtemp, readFile, rm, writeFile} from 'node:fs/promises';
import {join} from 'node:path';
import {pathToFileURL} from 'node:url';
import {setTimeout as sleep} from 'node:timers/promises';
import assert from 'node:assert/strict';

import {createInterface} from 'node:readline';
const tmp = process.env.RUNNER_TEMP;
const {default: client, ArtifactNotFoundError} = await import(pathToFileURL(
  join(tmp, 'bt-mail/node_modules/@actions/artifact/lib/artifact.js')));

async function exchange(mode, tag, seconds, data) {
  assert(/^(online|ready|request-[0-9]+|reply-[0-9]+)$/.test(tag));
  const name = 'd1-' + process.env.GITHUB_RUN_ATTEMPT + '-' + tag;
  const dir = await mkdtemp(join(tmp, 'bt-message-'));
  const file = join(dir, 'event.json');
  try {
    if (mode === 'send') {
      assert(data.length < 4096);
      await writeFile(file, data);
      await client.uploadArtifact(name, [file], dir, {retentionDays: 1});
      return null;
    }
    assert(mode === 'receive');
    const end = Date.now() + Number(seconds) * 1000;
    while (true) {
      try {
        const {artifact} = await client.getArtifact(name);
        assert(artifact.size < 8192);
        await client.downloadArtifact(artifact.id, {path: dir});
        return JSON.parse(await readFile(file, 'utf8'));
      } catch (error) {
        if (!(error instanceof ArtifactNotFoundError) || Date.now() > end) throw error;
        await sleep(seconds > 1000 ? 1800 : 500);
      }
    }
  } finally {
    await rm(dir, {recursive:true, force:true});
  }
}

if (process.argv.length > 2) {
  let data = '';
  for await (const part of process.stdin) data += part;
  const [mode, tag, seconds] = process.argv.slice(2);
  console.log('MESSAGE:' + JSON.stringify(await exchange(mode, tag, seconds, data)));
} else {
  // Import the SDK just once, before the simulator's HTTP timeout starts.
  for await (const input of createInterface({input: process.stdin})) {
    const {mode, tag, seconds, value} = JSON.parse(input);
    const result = await exchange(mode, tag, seconds, JSON.stringify(value));
    console.log('MESSAGE:' + JSON.stringify(result));
  }
}
