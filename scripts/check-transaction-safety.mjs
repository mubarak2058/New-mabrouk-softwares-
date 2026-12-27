import fs from 'node:fs';
import assert from 'node:assert/strict';

const read = (name) => fs.readFileSync(new URL(`../supabase/migrations/${name}`, import.meta.url), 'utf8');
const checks = [];
function check(label, fn) {
  fn();
  checks.push(label);
}

const mpesa = read('20261227050651_fix_mpesa_parent_lock_order.sql').toLowerCase();
const daraja = read('20261227051420_prevent_daraja_pending_overpayment.sql').toLowerCase();

check('Manual M-Pesa locks sale before payment', () => {
  const saleLock = mpesa.indexOf('from public.sales');
  const paymentLock = mpesa.indexOf('from public.payments', mpesa.indexOf('select * into v_payment\n'));
  assert.ok(saleLock >= 0 && paymentLock > saleLock, 'Expected sale row lock before payment row lock');
  assert.match(mpesa.slice(saleLock, paymentLock), /for update/);
  assert.match(mpesa.slice(paymentLock), /for update/);
});

check('Manual M-Pesa reserves remaining balance including other pending requests', () => {
  assert.match(mpesa, /sum\(amount\).*into v_other_pending/s);
  assert.match(mpesa, /status='pending'.*id<>p_payment_id/s);
  assert.match(mpesa, /v_sale\.total-v_sale\.amount_paid-v_other_pending/);
  assert.match(mpesa, /v_purchase\.total-v_purchase\.amount_paid-v_other_pending/);
});

check('Daraja locks sale before payment', () => {
  const saleLock = daraja.indexOf('from public.sales');
  const paymentLock = daraja.indexOf('from public.payments', daraja.indexOf('select * into v_payment\n'));
  assert.ok(saleLock >= 0 && paymentLock > saleLock, 'Expected sale row lock before payment row lock');
  assert.match(daraja.slice(saleLock, paymentLock), /for update/);
  assert.match(daraja.slice(paymentLock), /for update/);
});

check('Daraja counts all other pending requests before confirmation', () => {
  assert.match(daraja, /sum\(amount\).*into v_other_pending/s);
  assert.match(daraja, /status='pending'.*id<>v_payment\.id/s);
  assert.match(daraja, /v_sale\.amount_paid\+v_other_pending\+v_payment\.amount>v_sale\.total/);
});

check('Daraja callback is not executable by public, anonymous, or authenticated roles', () => {
  assert.match(daraja, /revoke all on function public\.complete_daraja_payment\([^;]+from public, anon, authenticated/);
  assert.match(daraja, /grant execute on function public\.complete_daraja_payment\([^;]+to service_role/);
});

console.log(`Transaction safety checks passed: ${checks.length}`);
for (const label of checks) console.log(`✓ ${label}`);
