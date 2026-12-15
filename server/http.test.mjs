import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';

test('API privée, budget enregistré sur disque et chiffrement au redémarrage', async t => {
  const temp = await mkdtemp(join(tmpdir(), 'sillage-test-'));
  const reserved = createServer().listen(0, '127.0.0.1');
  await once(reserved, 'listening');
  const port = reserved.address().port;
  await new Promise(resolve => reserved.close(resolve));
  const file = join(temp, 'sillage.enc');
  const origin = 'http://127.0.0.1:' + port;
  const token = randomBytes(32).toString('hex');
  const env = {
    PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, PORT: String(port), SILLAGE_TOKEN: token,
    SILLAGE_DATA_KEY: randomBytes(32).toString('hex'), SILLAGE_DATA_FILE: file
  };
  let child;
  async function stop() {
    if (child && child.exitCode === null && child.signalCode === null) {
      const stopped = once(child, 'exit');
      child.kill();
      await stopped;
    }
  }
  t.after(async () => { await stop(); await rm(temp, { recursive: true, force: true }); });
  async function boot() {
    child = spawn(process.execPath, [fileURLToPath(new URL('./index.mjs', import.meta.url))],
      { env, stdio: ['ignore', 'pipe', 'inherit'] });
    const ready = await Promise.race([
      once(child.stdout, 'data').then(([chunk]) => String(chunk)),
      once(child, 'exit').then(() => ''),
      new Promise(resolve => setTimeout(() => resolve(''), 5000).unref())
    ]);
    assert.match(ready, /Serveur Sillage prêt/);
  }
  await boot();
  const route = path => origin + path;
  const headers = { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' };
  const save = amount => fetch(route('/api/limit'), {
    method: 'PUT', headers, body: JSON.stringify({ month: '2026-12', category: 'groceries', amount })
  });
  assert.equal((await fetch(route('/api/snapshot'))).status, 401);
  assert.equal((await fetch(route('/bank/callback?state=inconnu'), { redirect: 'manual' }))
    .headers.get('location'), 'sillage-budget://bank-return?result=error');
  assert.equal((await save(-1)).status, 400);
  assert.equal((await save(24500)).status, 200);
  assert.equal((await readFile(file)).includes(Buffer.from('groceries')), false);
  await stop();
  await boot();
  const response = await fetch(route('/api/snapshot'), { headers });
  const result = await response.json();
  assert.equal(result.limits['2026-12'].groceries, 24500);
  assert.equal(result.bankingConfigured, false);
});
