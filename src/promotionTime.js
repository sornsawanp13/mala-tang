// The shop uses Bangkok time, including when the owner edits from another zone.
export function promotionInput(value) {
  if (!value) return '';
  const bangkok = new Date(Date.parse(value) + 7 * 3600000);
  return bangkok.toISOString().slice(0, 23).replace(/\.000$/, '').replace(/(T\d\d:\d\d):00$/, '$1');
}

export function promotionInstant(value) {
  return value ? new Date(value + '+07:00').toISOString() : null;
}
