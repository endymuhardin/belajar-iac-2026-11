const express = require('express');
const { Pool } = require('pg');

const REQUIRED_ENV = ['PORT', 'DB_HOST', 'DB_PORT', 'DB_NAME', 'DB_USER', 'DB_PASSWORD'];
const missing = REQUIRED_ENV.filter((name) => !process.env[name]);
if (missing.length > 0) {
  console.error(`ERROR: environment variable belum di-set: ${missing.join(', ')}`);
  process.exit(1);
}

const pool = new Pool({
  host: process.env.DB_HOST,
  port: Number(process.env.DB_PORT),
  database: process.env.DB_NAME,
  user: process.env.DB_USER,
  password: process.env.DB_PASSWORD,
});

pool.on('error', (err) => {
  console.error('ERROR: koneksi PostgreSQL idle gagal', err);
});

const app = express();

// Menampilkan alamat PostgreSQL yang dijangkau aplikasi lewat jaringan privat
app.get('/', async (req, res) => {
  const result = await pool.query(
    'SELECT now() AS waktu_db, inet_server_addr() AS ip_db, inet_client_addr() AS ip_aplikasi, version() AS versi_db'
  );
  res.json({ aplikasi: 'iacdemo', database: result.rows[0] });
});

app.get('/health', async (req, res) => {
  await pool.query('SELECT 1');
  res.json({ status: 'ok' });
});

app.use((err, req, res, next) => {
  console.error('ERROR:', err);
  res.status(500).json({ error: err.message });
});

app.listen(Number(process.env.PORT), '127.0.0.1', () => {
  console.log(`iacdemo listen di 127.0.0.1:${process.env.PORT}, database ${process.env.DB_HOST}:${process.env.DB_PORT}`);
});
