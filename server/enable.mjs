import { createHash, createPrivateKey, randomUUID, sign } from 'node:crypto';
import { categorize, minor } from './budget.mjs';

const api = 'https://api.enablebanking.com';
const digest = value => createHash('sha256').update(value).digest('hex');
export const connectionId = ({ country, name }) => digest(JSON.stringify([country, name]));
const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url');

export class ProviderError extends Error {
  constructor(status, code) {
    super('Enable Banking a refusé la requête');
    this.status = status;
    this.code = code;
  }
}

export function client(applicationId, pem) {
  const key = createPrivateKey(pem);
  return async (path, method = 'GET', body, headers = {}) => {
    const iat = Math.floor(Date.now() / 1000);
    const token = encode({ typ: 'JWT', alg: 'RS256', kid: applicationId }) + '.' +
      encode({ iss: 'enablebanking.com', aud: 'api.enablebanking.com', iat, exp: iat + 120 });
    const authorization = token + '.' + sign('RSA-SHA256', Buffer.from(token), key).toString('base64url');
    const response = await fetch(api + path, {
      method, redirect: 'error', signal: AbortSignal.timeout(20000),
      headers: { ...headers, Authorization: 'Bearer ' + authorization, Accept: 'application/json',
        ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined
    });
    const data = await response.json().catch(() => null);
    if (!response.ok) throw new ProviderError(response.status, data?.code ?? data?.error);
    if (!data) throw new Error('Réponse Enable Banking illisible');
    return data;
  };
}

export function linkSession(db, bank, session, requestedExpiry) {
  const id = connectionId(bank);
  if (!session.session_id || !Array.isArray(session.accounts)) throw new Error('Session bancaire invalide');
  const accountIds = [];
  for (const raw of session.accounts) {
    if (raw.currency && raw.currency !== 'EUR') continue;
    if (!raw.uid) throw new Error('Identifiant de compte absent');
    const hashes = [...new Set([raw.identification_hash, ...(raw.identification_hashes ?? [])].filter(Boolean))];
    if (raw.account_id?.iban) hashes.push(digest(raw.account_id.iban.replace(/\s/g, '').toUpperCase()));
    const existing = Object.values(db.accounts).find(account =>
      account.connectionId === id && (account.uid === raw.uid || account.hashes.some(hash => hashes.includes(hash))));
    const accountId = existing?.id ?? randomUUID();
    db.accounts[accountId] = {
      id: accountId, connectionId: id, uid: raw.uid, hashes: [...new Set([...hashes, ...(existing?.hashes ?? [])])],
      name: raw.name || raw.product || 'Compte bancaire', bank: bank.name,
      balance: existing?.balance ?? null, syncedAt: existing?.syncedAt ?? null
    };
    accountIds.push(accountId);
  }
  db.connections[id] = {
    id, ...bank, sessionId: session.session_id, accountIds: [...new Set(accountIds)],
    expiresAt: session.access?.valid_until ?? requestedExpiry, expired: false,
    syncedAt: db.connections[id]?.syncedAt ?? null
  };
}

export async function collectAccount(call, account, now, headers) {
  const path = '/accounts/' + encodeURIComponent(account.uid);
  const balanceResponse = await call(path + '/balances', 'GET', undefined, headers);
  const balances = balanceResponse.balances.filter(item => item.balance_amount?.currency === 'EUR');
  const balance = ['ITBD', 'CLBD', 'ITAV', 'CLAV'].map(type => balances.find(b => b.balance_type === type))
    .find(Boolean) ?? balances[0];
  const transactions = [];
  const fallbackCounts = new Map();
  const seenPages = new Set();
  const query = new URLSearchParams({ date_from: new Date(now - 90 * 86400000).toISOString().slice(0, 10),
    transaction_status: 'BOOK' });
  do {
    const page = await call(path + '/transactions?' + query, 'GET', undefined, headers);
    for (const item of page.transactions) {
      if (item.status !== 'BOOK' || item.transaction_amount?.currency !== 'EUR') continue;
      const date = item.booking_date ?? item.value_date ?? item.transaction_date;
      if (!/^\d{4}-\d{2}-\d{2}$/.test(date ?? '')) continue;
      if (!['DBIT', 'CRDT'].includes(item.credit_debit_indicator)) throw new Error('Sens bancaire invalide');
      const debit = item.credit_debit_indicator === 'DBIT';
      const amount = Math.abs(minor(item.transaction_amount.amount)) * (debit ? -1 : 1);
      const memo = item.remittance_information?.filter(Boolean).join(' ');
      const party = debit ? item.creditor?.name : item.debtor?.name;
      const label = party || memo || 'Opération bancaire';
      let identity = 'entry:' + item.entry_reference;
      if (!item.entry_reference) {
        const fingerprint = JSON.stringify([date, amount, item.reference_number, party, memo]);
        const occurrence = (fallbackCounts.get(fingerprint) ?? 0) + 1;
        fallbackCounts.set(fingerprint, occurrence);
        identity = 'fallback:' + fingerprint + ':' + occurrence;
      }
      transactions.push({ id: digest(JSON.stringify([account.id, identity])), accountId: account.id,
        date, label, amount, category: categorize([label, memo].filter(Boolean).join(' ')), excluded: false });
    }
    const next = page.continuation_key;
    if (!next) break;
    if (seenPages.has(next) || seenPages.size >= 100) throw new Error('Pagination bancaire interrompue');
    seenPages.add(next);
    query.delete('date_from');
    query.set('continuation_key', next);
  } while (true);
  return { balance: balance ? minor(balance.balance_amount.amount) : null, transactions };
}

export function applyAccount(db, account, result, syncedAt) {
  account.balance = result.balance;
  account.syncedAt = syncedAt;
  for (const transaction of result.transactions) {
    const previous = db.transactions[transaction.id];
    db.transactions[transaction.id] = { ...transaction,
      category: previous?.categoryOverride ? previous.category : transaction.category,
      categoryOverride: previous?.categoryOverride ?? false, excluded: previous?.excluded ?? false };
  }
}
