export const categories = {
  groceries: 'Courses', dining: 'Restaurants', transport: 'Transport',
  home: 'Logement', leisure: 'Loisirs', shopping: 'Achats', other: 'Autres'
};

export const empty = () => ({ accounts: {}, transactions: {}, connections: {}, pending: {}, limits: {} });

export function categorize(label) {
  const clean = label.normalize('NFD').replace(/\p{Diacritic}/gu, '').toLowerCase();
  const rules = [
    ['groceries', /carrefour|lidl|monoprix|supermarche|leclerc|intermarche|auchan/],
    ['dining', /restaurant|boulangerie|cafe|deliveroo|uber eats|bistro/],
    ['transport', /sncf|ratp|uber|essence|carburant|velib/],
    ['home', /loyer|electricite|edf|engie|assurance habitation/],
    ['leisure', /cinema|netflix|spotify|theatre|musee/],
    ['shopping', /amazon|fnac|decathlon|zara|vinted/]
  ];
  return rules.find(([, pattern]) => pattern.test(clean))?.[0] ?? 'other';
}

export function minor(raw) {
  const match = /^(-?)(\d+)(?:\.(\d{1,2}))?$/.exec(String(raw));
  if (!match) throw new Error('Montant EUR invalide');
  const cents = Number(match[2]) * 100 + Number((match[3] ?? '').padEnd(2, '0'));
  if (!Number.isSafeInteger(cents)) throw new Error('Montant EUR hors limites');
  return match[1] ? -cents : cents;
}

export function snapshot(db) {
  return {
    accounts: Object.values(db.accounts).map(({ id, name, bank, balance, syncedAt }) => (
      { id, name, bank, balance, syncedAt }
    )),
    transactions: Object.values(db.transactions).sort((a, b) => b.date.localeCompare(a.date)),
    connections: Object.values(db.connections).map(({ id, name, country, expiresAt, expired, syncedAt }) => (
      { id, name, country, expiresAt, expired: expired || Date.parse(expiresAt) <= Date.now(), syncedAt }
    )),
    limits: db.limits
  };
}
