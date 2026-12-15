import assert from 'node:assert/strict';
import test from 'node:test';
import { categorize, empty, minor, snapshot } from './budget.mjs';
import { applyAccount, collectAccount, linkSession } from './enable.mjs';

const institution = { name: 'Test', country: 'FR' };
const expires = '2099-12-10T12:00:00Z';
const session = uid => ({ session_id: uid, accounts: [
  { uid, name: 'Compte de test', identification_hash: 'stable', currency: 'EUR' }
] });
const row = { entry_reference: '42', transaction_amount: { currency: 'EUR', amount: '12.30' },
  creditor: { name: 'Café du matin' }, status: 'BOOK', booking_date: '2026-12-07', credit_debit_indicator: 'DBIT' };

test('montants exacts et catégorisation française', () => {
  assert.equal(minor('-10.20'), -1020);
  assert.equal(minor('1.1'), 110);
  assert.throws(() => minor('8.001'));
  assert.equal(categorize('Café du matin'), 'dining');
});

test('la reconnexion et la pagination conservent les corrections sans doublon', async () => {
  const db = empty();
  linkSession(db, institution, session('uid-1'), expires);
  const account = Object.values(db.accounts)[0];
  const call = async path => {
    if (path.endsWith('/balances')) {
      return { balances: [{ balance_type: 'CLBD', balance_amount: { currency: 'EUR', amount: '1200' } }] };
    }
    if (!path.includes('continuation_key')) return { transactions: [row], continuation_key: 'next' };
    return { transactions: [row, { ...row, entry_reference: '43', status: 'PDNG' }] };
  };
  applyAccount(db, account, await collectAccount(call, account, Date.now()), expires);
  const entry = Object.values(db.transactions)[0];
  assert.equal(entry.amount, -1230);
  assert.equal(account.balance, 120000);
  Object.assign(entry, { category: 'groceries', categoryOverride: true, excluded: true });

  linkSession(db, institution, session('uid-2'), expires);
  const updated = Object.values(db.accounts)[0];
  assert.equal(account.id, updated.id);
  assert.equal(updated.uid, 'uid-2');
  applyAccount(db, updated, await collectAccount(call, updated, Date.now()), expires);

  const data = snapshot(db);
  assert.equal(data.transactions.length, 1);
  assert.equal(data.transactions[0].category, 'groceries');
  assert.equal(data.transactions[0].excluded, true);
  assert.equal('uid' in data.accounts[0], false);
  assert.equal('sessionId' in data.connections[0], false);
});

test('deux opérations identiques sans référence restent distinctes', async () => {
  const account = { uid: 'uid', id: 'id' };
  const duplicate = { ...row, entry_reference: null };
  const call = async path => path.endsWith('/balances') ? { balances: [] } : { transactions: [duplicate, duplicate] };
  const first = await collectAccount(call, account, Date.now());
  const second = await collectAccount(call, account, Date.now());
  assert.equal(new Set(first.transactions.map(item => item.id)).size, 2);
  assert.deepEqual(first, second);
});

test('un échec pendant la pagination ne modifie pas les données existantes', async () => {
  const db = empty();
  linkSession(db, institution, session('uid'), expires);
  const account = Object.values(db.accounts)[0];
  account.balance = 800;
  const call = async path => {
    if (path.endsWith('/balances')) return { balances: [] };
    if (path.includes('continuation_key')) throw new Error('Indisponible');
    return { transactions: [row], continuation_key: 'next' };
  };
  await assert.rejects(collectAccount(call, account, Date.now()), /Indisponible/);
  assert.equal(account.balance, 800);
  assert.equal(Object.keys(db.transactions).length, 0);
});

test('une autorisation arrivée à échéance est identifiable', () => {
  const db = empty();
  linkSession(db, institution, session('uid'), '2020-01-01T00:00:00Z');
  assert.equal(snapshot(db).connections[0].expired, true);
});
