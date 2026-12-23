// Disposable local D1. Only synthetic reservation data crosses this pipe.
// No listener for the database, no cloud binding or durable credentials.
const { Miniflare } = require('miniflare');
const { createInterface } = require('node:readline');
const assert = require('node:assert/strict');

async function main() {
  const mf = new Miniflare({
    modules: true,
    script: 'export default { fetch() { return new Response(null, {status: 404}); } }',
    host: '127.0.0.1',
    compatibilityDate: '2026-07-30',
    d1Databases: ['DB'],
    d1Persist: false,
  });
  try {
    const db = await mf.getD1Database('DB');
    await db.exec("CREATE TABLE bookings (slot INTEGER PRIMARY KEY CHECK(slot=1), id TEXT NOT NULL UNIQUE, payload TEXT NOT NULL, cancelled INTEGER)");
    for await (const line of createInterface({input: process.stdin})) {
      const {op, row, id, at} = JSON.parse(line);
      if (op === 'create') {
        assert.equal(row.status, 'pending');
        assert.equal(row.platform, 'android');
        const result = await db.prepare('INSERT INTO bookings(slot,id,payload) VALUES(1,?,?)')
          .bind(row.id, JSON.stringify(row)).run();
        assert.equal(result.meta.changes, 1);
      } else if (op === 'cancel') {
        assert(Number.isSafeInteger(at) && at > 0);
        const result = await db.prepare('UPDATE bookings SET cancelled=? WHERE id=? AND cancelled IS NULL')
          .bind(at, id).run();
        assert.equal(result.meta.changes, 1);
      } else {
        assert.equal(op, 'read');
      }
      const record = await db.prepare('SELECT id,payload,cancelled FROM bookings WHERE slot=1').first();
      const value = record ? JSON.parse(record.payload) : null;
      if (record) {
        assert.equal(record.id, value.id);
        if (record.cancelled !== null) {
          value.status = 'cancelled';
          value.cancelledAt = record.cancelled;
        }
      }
      process.stdout.write(JSON.stringify(value) + '\n');
    }
  } finally {
    await mf.dispose();
  }
}
main().catch(() => { console.error('BT_LOCAL_D1_ERROR'); process.exitCode = 1; });
