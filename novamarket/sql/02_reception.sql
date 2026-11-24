-- 02_reception.sql : S1 M2 — chargement brut des fichiers, sans transformation
TRUNCATE reception.customers, reception.orders, reception.order_items, reception.payments_json RESTART IDENTITY;
\copy reception.customers   (customer_id, customer_name, city)                                FROM '/s1/donnees/customers.csv'   WITH (FORMAT csv, HEADER true)
\copy reception.orders      (order_id, customer_id, ordered_on, status)                       FROM '/s1/donnees/orders.csv'      WITH (FORMAT csv, HEADER true)
\copy reception.order_items (order_item_id, order_id, product_id, quantity, unit_price_cents) FROM '/s1/donnees/order_items.csv' WITH (FORMAT csv, HEADER true)
\copy reception.payments_json (document)                                                      FROM '/s1/donnees/payments.ndjson' WITH (FORMAT csv, QUOTE E'\x01', DELIMITER E'\x02')

SELECT 'customers' AS source, count(*) AS lignes_recues FROM reception.customers
UNION ALL SELECT 'orders',      count(*) FROM reception.orders
UNION ALL SELECT 'order_items', count(*) FROM reception.order_items
UNION ALL SELECT 'payments',    count(*) FROM reception.payments_json;