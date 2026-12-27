import assert from 'node:assert/strict';
import pg from 'pg';
import { randomUUID } from 'node:crypto';

const { Client } = pg;
const connectionConfig = {
  host: process.env.PGHOST || '127.0.0.1',
  port: Number(process.env.PGPORT || 5432),
  user: process.env.PGUSER || 'postgres',
  password: process.env.PGPASSWORD || 'postgres',
  database: process.env.PGDATABASE || 'postgres',
  connectionTimeoutMillis: 5000,
};

const schema = `concurrency_test_${randomUUID().replaceAll('-', '')}`;
const admin = new Client(connectionConfig);
await admin.connect();

const q = (sql, params = []) => admin.query(sql, params);
const checks = [];
function passed(name) {
  checks.push(name);
  console.log(`✓ ${name}`);
}

async function resetFixture(total, payments) {
  await q(`DROP TABLE IF EXISTS ${schema}.payments, ${schema}.sales CASCADE`);
  await q(`CREATE SCHEMA IF NOT EXISTS ${schema}`);
  await q(`CREATE TABLE ${schema}.sales (
    id integer PRIMARY KEY,
    total numeric(14,2) NOT NULL,
    amount_paid numeric(14,2) NOT NULL DEFAULT 0
  )`);
  await q(`CREATE TABLE ${schema}.payments (
    id integer PRIMARY KEY,
    sale_id integer NOT NULL REFERENCES ${schema}.sales(id),
    amount numeric(14,2) NOT NULL,
    status text NOT NULL CHECK (status IN ('pending','completed','failed'))
  )`);
  await q(`INSERT INTO ${schema}.sales(id,total,amount_paid) VALUES (1,$1,0)`, [total]);
  for (const payment of payments) {
    await q(`INSERT INTO ${schema}.payments(id,sale_id,amount,status)
      VALUES ($1,1,$2,'pending')`, [payment.id, payment.amount]);
  }
}

async function confirmPayment(paymentId) {
  const client = new Client(connectionConfig);
  await client.connect();
  try {
    await client.query('BEGIN');
    // Match the production lock order: parent sale first, then payment.
    const saleResult = await client.query(
      `SELECT * FROM ${schema}.sales WHERE id=1 FOR UPDATE`
    );
    const sale = saleResult.rows[0];
    const paymentResult = await client.query(
      `SELECT * FROM ${schema}.payments WHERE id=$1 AND sale_id=1 FOR UPDATE`,
      [paymentId]
    );
    const payment = paymentResult.rows[0];
    assert.ok(sale && payment, 'Fixture rows must exist');

    const pendingResult = await client.query(
      `SELECT COALESCE(SUM(amount),0) AS amount
       FROM ${schema}.payments
       WHERE sale_id=1 AND status='pending' AND id<>$1`,
      [paymentId]
    );
    const otherPending = Number(pendingResult.rows[0].amount);
    if (Number(sale.amount_paid) + otherPending + Number(payment.amount) > Number(sale.total)) {
      await client.query('ROLLBACK');
      return { ok: false, reason: 'overpayment' };
    }

    await client.query(
      `UPDATE ${schema}.payments SET status='completed' WHERE id=$1`,
      [paymentId]
    );
    await client.query(
      `UPDATE ${schema}.sales SET amount_paid=amount_paid+$1 WHERE id=1`,
      [payment.amount]
    );
    await client.query('COMMIT');
    return { ok: true };
  } catch (error) {
    await client.query('ROLLBACK');
    throw error;
  } finally {
    await client.end();
  }
}

try {
  await q(`CREATE SCHEMA ${schema}`);

  await resetFixture(100, [{ id: 1, amount: 60 }, { id: 2, amount: 40 }]);
  const validPair = await Promise.all([confirmPayment(1), confirmPayment(2)]);
  assert.deepEqual(validPair.map((result) => result.ok).sort(), [true, true]);
  const validState = await q(`SELECT s.total,s.amount_paid,
    (SELECT COALESCE(SUM(amount),0) FROM ${schema}.payments WHERE status='completed') AS completed
    FROM ${schema}.sales s WHERE id=1`);
  assert.equal(Number(validState.rows[0].amount_paid), 100);
  assert.equal(Number(validState.rows[0].completed), 100);
  passed('Two simultaneous valid callbacks serialize and settle exactly the invoice total');

  await resetFixture(100, [{ id: 1, amount: 70 }, { id: 2, amount: 50 }]);
  const overpayPair = await Promise.all([confirmPayment(1), confirmPayment(2)]);
  assert.ok(overpayPair.every((result) => !result.ok), 'Both callbacks must be rejected while their combined pending amount exceeds the invoice');
  const overpayState = await q(`SELECT s.amount_paid,
    (SELECT COALESCE(SUM(amount),0) FROM ${schema}.payments WHERE status='completed') AS completed
    FROM ${schema}.sales s WHERE id=1`);
  assert.equal(Number(overpayState.rows[0].amount_paid), 0);
  assert.equal(Number(overpayState.rows[0].completed), 0);
  passed('Concurrent callbacks whose combined pending amount exceeds the invoice cannot overpay it');

  await resetFixture(100, [{ id: 1, amount: 80 }, { id: 2, amount: 30 }]);
  const onePending = await confirmPayment(1);
  assert.equal(onePending.ok, false);
  await q(`UPDATE ${schema}.payments SET status='failed' WHERE id=1`);
  const remaining = await confirmPayment(2);
  assert.equal(remaining.ok, true);
  const finalState = await q(`SELECT amount_paid FROM ${schema}.sales WHERE id=1`);
  assert.equal(Number(finalState.rows[0].amount_paid), 30);
  passed('An over-limit pending request does not prevent a later valid smaller payment from settling');

  console.log(`PostgreSQL concurrency integration checks passed: ${checks.length}`);
} finally {
  await q(`DROP SCHEMA IF EXISTS ${schema} CASCADE`).catch(() => {});
  await admin.end();
}
