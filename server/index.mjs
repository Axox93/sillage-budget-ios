import { createServer } from 'node:http';
import { createCipheriv, createDecipheriv, createHash, randomBytes, randomUUID, timingSafeEqual } from 'node:crypto';
import { readFile, mkdir, rename, writeFile, rm } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { categories, empty, snapshot } from './budget.mjs';
import { applyAccount, client, collectAccount, linkSession, ProviderError } from './enable.mjs';

const env = process.env;
const token = env.SILLAGE_TOKEN ?? '';
const secret = env.SILLAGE_DATA_KEY ?? '';
if (token.length < 32 || !/^[0-9a-f]{64}$/i.test(secret)) {
  throw new Error('Configurer SILLAGE_TOKEN (32 caractères minimum) et SILLAGE_DATA_KEY (64 caractères hexadécimaux).');
}
const key = Buffer.from(secret, 'hex');
const fingerprint = value => createHash('sha256').update(value).digest();
const expected = fingerprint('Bearer ' + token);
const file = resolve(env.SILLAGE_DATA_FILE ?? 'data/sillage.enc');
const mode = env.ENABLE_ENV ?? 'sandbox';
if (!['sandbox', 'production'].includes(mode)) throw new Error('ENABLE_ENV invalide');
const origin = new URL(env.PUBLIC_ORIGIN ?? 'http://localhost:8787');
const redirectURL = new URL('/bank/callback', origin).href;
const config = [env.ENABLE_APP_ID, env.ENABLE_PRIVATE_KEY_FILE, env.PUBLIC_ORIGIN];
if (config.some(Boolean) && (!config.every(Boolean) || origin.protocol !== 'https:')) {
  throw new Error('Configurer ENABLE_APP_ID, ENABLE_PRIVATE_KEY_FILE et PUBLIC_ORIGIN (HTTPS) ensemble.');
}
const bank = config.every(Boolean) ? client(env.ENABLE_APP_ID, await readFile(env.ENABLE_PRIVATE_KEY_FILE)) : null;
const country = env.ENABLE_COUNTRY ?? 'FR';
if (!/^[A-Z]{2}$/.test(country)) throw new Error('ENABLE_COUNTRY invalide');
const listenHost = env.SILLAGE_HOST ?? '127.0.0.1';

async function openDatabase() {
  let data;
  try { data = await readFile(file); }
  catch (error) {
    if (error.code === 'ENOENT') return empty();
    throw error;
  }
  const cipher = createDecipheriv('aes-256-gcm', key, data.subarray(0, 12));
  cipher.setAuthTag(data.subarray(12, 28));
  return JSON.parse(Buffer.concat([cipher.update(data.subarray(28)), cipher.final()]));
}

let db = await openDatabase();
let queue = Promise.resolve();
async function save(next) {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, iv);
  const encrypted = Buffer.concat([cipher.update(JSON.stringify(next)), cipher.final()]);
  const temp = file + '.' + randomUUID();
  await mkdir(dirname(file), { recursive: true, mode: 0o700 });
  try {
    await writeFile(temp, Buffer.concat([iv, cipher.getAuthTag(), encrypted]), { mode: 0o600 });
    await rename(temp, file);
  } finally { await rm(temp, { force: true }); }
  db = next;
}

function mutate(operation) {
  const task = queue.then(async () => {
    const next = structuredClone(db);
    const result = await operation(next);
    await save(next);
    return result;
  });
  queue = task.catch(() => {});
  return task;
}

const problem = (status, message) => Object.assign(new Error(message), { httpStatus: status });
function send(response, status, data) {
  response.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
  response.end(JSON.stringify(data));
}

async function body(request) {
  let length = 0;
  const chunks = [];
  for await (const chunk of request) {
    length += chunk.length;
    if (length > 4096) throw problem(413, 'Requête trop volumineuse.');
    chunks.push(chunk);
  }
  try {
    const value = JSON.parse(Buffer.concat(chunks).toString('utf8'));
    if (!value || Array.isArray(value) || typeof value !== 'object') throw new Error();
    return value;
  } catch { throw problem(400, 'Requête JSON invalide.'); }
}

async function institutions() {
  if (!bank) throw problem(503, 'Enable Banking doit être configuré sur le serveur.');
  const result = await bank('/aspsps?country=' + country + '&psu_type=personal');
  return result.aspsps.filter(item => !item.psu_types || item.psu_types.includes('personal'));
}

function finish(response, result) {
  response.writeHead(303, { Location: 'sillage-budget://bank-return?result=' + result });
  response.end();
}

async function callback(url, response) {
  const state = url.searchParams.get('state');
  if (!state || !/^[\da-f-]{36}$/.test(state) || !db.pending[state]) return finish(response, 'error');
  try {
    const pending = await mutate(next => {
      const current = next.pending[state];
      delete next.pending[state];
      return current;
    });
    const code = url.searchParams.get('code');
    if (!pending || pending.deadline < Date.now() || !code || !bank) return finish(response, 'error');
    const session = await bank('/sessions', 'POST', { code });
    await mutate(next => linkSession(next, pending.bank, session, pending.expiresAt));
    finish(response, 'ok');
  } catch { finish(response, 'error'); }
}

async function synchronize(request) {
  if (!bank) throw problem(503, 'Enable Banking doit être configuré sur le serveur.');
  const headers = { 'Psu-User-Agent': String(request.headers['user-agent'] ?? 'Sillage').slice(0, 300) };
  // Only proxies that overwrite this header may be trusted.
  if (env.TRUST_PROXY === '1' && request.headers['x-real-ip']) {
    headers['Psu-Ip-Address'] = String(request.headers['x-real-ip']);
  }
  let failures = 0;
  if (Object.keys(db.connections).length === 0) return { snapshot: snapshot(db), message: null };
  await mutate(async next => {
    for (const connection of Object.values(next.connections)) {
      if (connection.expired || Date.parse(connection.expiresAt) <= Date.now()) {
        connection.expired = true;
        continue;
      }
      const syncedAt = new Date().toISOString();
      try {
        const session = await bank('/sessions/' + encodeURIComponent(connection.sessionId));
        if (['EXPIRED', 'REVOKED', 'CLOSED', 'CANCELLED', 'INVALID'].includes(session.status)) {
          connection.expired = true;
          continue;
        }
        const fetched = [];
        for (const id of connection.accountIds) {
          fetched.push(await collectAccount(bank, next.accounts[id], Date.now(), headers));
        }
        fetched.forEach((result, index) => applyAccount(next, next.accounts[connection.accountIds[index]], result, syncedAt));
        connection.syncedAt = syncedAt;
      } catch (error) {
        if (error instanceof ProviderError && (
          ['SESSION_EXPIRED', 'SESSION_NOT_FOUND', 'ACCOUNT_ACCESS_REVOKED'].includes(error.code)
        )) connection.expired = true;
        else failures += 1;
      }
    }
  });
  return { snapshot: snapshot(db), message: failures ?
    'Certaines banques sont momentanément indisponibles. Les dernières données sont conservées.' : null };
}

const server = createServer(async (request, response) => {
  response.setHeader('Cache-Control', 'no-store');
  response.setHeader('Referrer-Policy', 'no-referrer');
  response.setHeader('X-Content-Type-Options', 'nosniff');
  try {
    const url = new URL(request.url, 'http://localhost');
    const path = url.pathname;
    const method = request.method;
    if (method === 'GET' && path === '/bank/callback') return await callback(url, response);
    if (method === 'GET' && path === '/health') return send(response, 200, { ok: true });
    if (!timingSafeEqual(expected, fingerprint(request.headers.authorization ?? ''))) {
      return send(response, 401, { message: 'Clé d’accès incorrecte.' });
    }
    if (method === 'GET' && path === '/api/snapshot') {
      return send(response, 200, { ...snapshot(db), mode, bankingConfigured: Boolean(bank) });
    }
    if (method === 'GET' && path === '/api/banks') {
      const items = await institutions();
      return send(response, 200, items.map(({ name, country }) => ({ name, country })));
    }
    if (method === 'POST' && path === '/api/connect') {
      const selection = await body(request);
      const item = (await institutions()).find(entry => entry.name === selection.name && entry.country === selection.country);
      if (!item) throw problem(400, 'Banque indisponible.');
      const aspsp = { name: item.name, country: item.country };
      const duration = Math.min(item.maximum_consent_validity || 86400, 90 * 86400);
      const expiresAt = new Date(Date.now() + Math.max(1, duration - 60) * 1000).toISOString();
      const state = randomUUID();
      const result = await bank('/auth', 'POST', {
        access: { valid_until: expiresAt }, aspsp, state, redirect_url: redirectURL, psu_type: 'personal', language: 'fr'
      });
      if (new URL(result.url).protocol !== 'https:') throw new Error('URL bancaire invalide');
      await mutate(next => {
        for (const [id, value] of Object.entries(next.pending)) {
          if (value.deadline < Date.now()) delete next.pending[id];
        }
        next.pending[state] = { bank: aspsp, expiresAt, deadline: Date.now() + 15 * 60000 };
      });
      return send(response, 200, { url: result.url });
    }
    if (method === 'POST' && path === '/api/sync') return send(response, 200, await synchronize(request));
    if (method === 'PATCH' && path === '/api/transaction') {
      const { id, category, excluded } = await body(request);
      if (typeof id !== 'string' || !/^[a-f0-9]{64}$/.test(id) ||
        !Object.hasOwn(categories, category) || typeof excluded !== 'boolean') throw problem(400, 'Opération invalide.');
      await mutate(next => {
        const entry = next.transactions[id];
        if (!entry) throw problem(404, 'Opération introuvable.');
        entry.category = category;
        entry.categoryOverride = true;
        entry.excluded = excluded;
      });
      return send(response, 200, snapshot(db));
    }
    if (method === 'PUT' && path === '/api/limit') {
      const { month, category, amount } = await body(request);
      if (typeof month !== 'string' || !/^\d{4}-(0[1-9]|1[0-2])$/.test(month) ||
        !Object.hasOwn(categories, category) || !Number.isSafeInteger(amount) || amount < 0 || amount > 100000000) {
        throw problem(400, 'Plafond invalide.');
      }
      await mutate(next => {
        next.limits[month] ??= {};
        if (amount === 0) delete next.limits[month][category];
        else next.limits[month][category] = amount;
      });
      return send(response, 200, snapshot(db));
    }
    return send(response, 404, { message: 'Page introuvable.' });
  } catch (error) {
    const status = error.httpStatus ?? (error instanceof ProviderError ? 502 : 500);
    if (status >= 500) console.error('Erreur serveur', status, error.constructor.name);
    if (!response.headersSent) send(response, status, {
      message: error.httpStatus ? error.message : 'Service temporairement indisponible.'
    });
  }
});
server.listen(Number(env.PORT ?? 8787), listenHost, () => console.log('Serveur Sillage prêt.'));
