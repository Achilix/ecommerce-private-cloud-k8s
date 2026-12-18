// Minimal e-commerce backend: products catalog + orders, backed by PostgreSQL.
// Config comes exclusively from environment variables (wired from a k8s Secret).
'use strict';

const express = require('express');
const { Pool } = require('pg');

const app = express();
app.use(express.json());

const pool = new Pool({
  host: process.env.DB_HOST || 'localhost',
  port: Number(process.env.DB_PORT || 5432),
  user: process.env.DB_USER,
  password: process.env.DB_PASSWORD,
  database: process.env.DB_NAME || 'shop',
});

// Liveness/readiness probe endpoint.
app.get('/api/health', (req, res) => {
  res.json({ status: 'ok', uptime: process.uptime() });
});

app.get('/api/products', async (req, res) => {
  try {
    const { rows } = await pool.query(
      'SELECT id, name, price, stock FROM products ORDER BY id'
    );
    res.json(rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

app.post('/api/orders', async (req, res) => {
  const { product_id, quantity, email } = req.body || {};
  if (!product_id || !quantity || !email) {
    return res.status(400).json({ error: 'product_id, quantity and email are required' });
  }
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const { rows } = await client.query(
      `INSERT INTO orders (product_id, quantity, email) VALUES ($1, $2, $3)
       RETURNING id, product_id, quantity, email, created_at`,
      [product_id, quantity, email]
    );
    await client.query('UPDATE products SET stock = stock - $1 WHERE id = $2', [
      quantity,
      product_id,
    ]);
    await client.query('COMMIT');
    res.status(201).json(rows[0]);
  } catch (err) {
    await client.query('ROLLBACK');
    res.status(500).json({ error: err.message });
  } finally {
    client.release();
  }
});

app.get('/api/orders', async (req, res) => {
  try {
    const { rows } = await pool.query(
      'SELECT id, product_id, quantity, email, created_at FROM orders ORDER BY id DESC LIMIT 50'
    );
    res.json(rows);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// CPU-heavy endpoint used by the autoscaling demo (tests/load-test.js).
// The synchronous busy loop pegs one core for ~2s per request.
app.get('/api/stress', (req, res) => {
  const deadline = Date.now() + 2000;
  let acc = 0;
  while (Date.now() < deadline) {
    for (let i = 0; i < 1e6; i++) acc += Math.sqrt(i);
  }
  res.json({ result: acc });
});

const port = Number(process.env.PORT || 3000);
app.listen(port, () => console.log(`shop-backend listening on :${port}`));
