-- E-commerce schema + sample catalog.
-- Mounted into postgres via /docker-entrypoint-initdb.d (runs once on first boot).

CREATE TABLE IF NOT EXISTS products (
    id    SERIAL PRIMARY KEY,
    name  TEXT NOT NULL,
    price NUMERIC(10, 2) NOT NULL,
    stock INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS orders (
    id         SERIAL PRIMARY KEY,
    product_id INTEGER NOT NULL REFERENCES products(id),
    quantity   INTEGER NOT NULL CHECK (quantity > 0),
    email      TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO products (name, price, stock) VALUES
    ('Mechanical Keyboard',   89.99,  25),
    ('Wireless Mouse',        29.99,  60),
    ('USB-C Hub 7-in-1',      49.99,  40),
    ('Webcam 1080p',          59.99,  30),
    ('Laptop Stand',          39.99,  50),
    ('Noise-Cancelling Buds', 129.99, 20),
    ('27" Monitor',           249.99, 15),
    ('Desk Lamp LED',         34.99,  45)
ON CONFLICT DO NOTHING;
