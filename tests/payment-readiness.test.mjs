import test from 'node:test';
import assert from 'node:assert/strict';
import {paymentReadiness} from '../src/featureImpact.mjs';

const saved = {cash_enabled:true, qr_enabled:true, online_enabled:true, pos_enabled:true};
const off = {cash_enabled:false};
const missing = {qr_enabled:false, pos_qr_enabled:false};
const check = (draft, channels=missing) => paymentReadiness(saved, {...saved,...draft}, channels);

test('owner sees missing receiver before disabling cash', () => {
  assert.match(check({}).message, /POS และ ออนไลน์/);
  assert.equal(check({}).blocked, false);
  assert.equal(check(off).blocked, true);
  assert.equal(check({...off, qr_enabled:false}).blocked, true);
});
test('a legacy online receiver does not enable POS', () => {
  const legacy = {qr_enabled:true, pos_qr_enabled:false};
  assert.equal(check(off, legacy).blocked, true);
  assert.doesNotMatch(check(off, legacy).message, /ออนไลน์/);
  assert.equal(check({...off, pos_enabled:false}, legacy).blocked, false);
  assert.equal(check(off, {...legacy, pos_qr_enabled:true}).blocked, false);
});
test('a closed shop can disable all payments', () => {
  assert.equal(check({...off, pos_enabled:false, online_enabled:false, qr_enabled:false}).blocked, false);
});
test('the server decides a simultaneous QR activation and cash deactivation', () => {
  assert.equal(paymentReadiness({...saved,qr_enabled:false}, {...saved,...off}, missing).blocked, false);
});
