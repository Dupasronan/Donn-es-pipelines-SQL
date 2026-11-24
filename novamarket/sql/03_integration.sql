-- 03_integration.sql : S1 M2 — contrôle ligne à ligne, journal des rejets, intégration métier
-- Règle : une ligne reçoit au plus UNE cause (la première vérifiée), sinon elle est intégrée.
BEGIN;
TRUNCATE metier.payments, metier.order_items, metier.orders, metier.customers, rejets.journal RESTART IDENTITY;

-- 1) CUSTOMERS
CREATE TEMP TABLE ctl_customers ON COMMIT DROP AS
SELECT r.*,
  CASE
    WHEN r.customer_id IS NULL OR NOT pg_input_is_valid(r.customer_id, 'integer') THEN 'customer_id absent ou non entier'
    WHEN nullif(btrim(r.customer_name), '') IS NULL                              THEN 'customer_name absent'
    WHEN row_number() OVER (PARTITION BY r.customer_id ORDER BY r.num_ligne) > 1   THEN 'doublon de customer_id'
  END AS cause
FROM reception.customers r;

INSERT INTO rejets.journal (source, num_ligne, cle_source, cause, ligne_brute)
SELECT 'customers', num_ligne, customer_id, cause, to_jsonb(c) - 'cause' - 'num_ligne'
FROM ctl_customers c WHERE cause IS NOT NULL;

INSERT INTO metier.customers (customer_id, customer_name, city)
SELECT customer_id::int, btrim(customer_name), nullif(btrim(city), '')
FROM ctl_customers WHERE cause IS NULL;

-- 2) ORDERS
CREATE TEMP TABLE ctl_orders ON COMMIT DROP AS
SELECT r.*,
  CASE
    WHEN r.order_id IS NULL OR NOT pg_input_is_valid(r.order_id, 'integer')        THEN 'order_id absent ou non entier'
    WHEN r.customer_id IS NULL OR NOT pg_input_is_valid(r.customer_id, 'integer')  THEN 'customer_id absent ou non entier'
    WHEN r.ordered_on IS NULL OR NOT pg_input_is_valid(r.ordered_on, 'date')       THEN 'ordered_on absente ou invalide'
    WHEN r.status IS NULL OR r.status NOT IN ('completed', 'pending', 'cancelled') THEN 'status hors domaine'
    WHEN row_number() OVER (PARTITION BY r.order_id ORDER BY r.num_ligne) > 1      THEN 'doublon de order_id'
    WHEN NOT EXISTS (SELECT 1 FROM metier.customers c WHERE c.customer_id::text = r.customer_id) THEN 'client inconnu (orphelin)'
  END AS cause
FROM reception.orders r;

INSERT INTO rejets.journal (source, num_ligne, cle_source, cause, ligne_brute)
SELECT 'orders', num_ligne, order_id, cause, to_jsonb(c) - 'cause' - 'num_ligne'
FROM ctl_orders c WHERE cause IS NOT NULL;

INSERT INTO metier.orders (order_id, customer_id, ordered_on, status)
SELECT order_id::int, customer_id::int, ordered_on::date, status
FROM ctl_orders WHERE cause IS NULL;

-- 3) ORDER_ITEMS
CREATE TEMP TABLE ctl_order_items ON COMMIT DROP AS
SELECT r.*,
  CASE
    WHEN r.order_item_id IS NULL OR NOT pg_input_is_valid(r.order_item_id, 'integer')        THEN 'order_item_id absent ou non entier'
    WHEN r.order_id IS NULL OR NOT pg_input_is_valid(r.order_id, 'integer')                  THEN 'order_id absent ou non entier'
    WHEN r.product_id IS NULL OR NOT pg_input_is_valid(r.product_id, 'integer')              THEN 'product_id absent ou non entier'
    WHEN NOT pg_input_is_valid(r.quantity, 'integer') OR r.quantity::int <= 0                THEN 'quantity invalide'
    WHEN NOT pg_input_is_valid(r.unit_price_cents, 'integer') OR r.unit_price_cents::int < 0 THEN 'unit_price_cents invalide'
    WHEN row_number() OVER (PARTITION BY r.order_item_id ORDER BY r.num_ligne) > 1           THEN 'doublon de order_item_id'
    WHEN NOT EXISTS (SELECT 1 FROM metier.orders o WHERE o.order_id::text = r.order_id)     THEN 'commande inconnue (orphelin)'
  END AS cause
FROM reception.order_items r;

INSERT INTO rejets.journal (source, num_ligne, cle_source, cause, ligne_brute)
SELECT 'order_items', num_ligne, order_item_id, cause, to_jsonb(c) - 'cause' - 'num_ligne'
FROM ctl_order_items c WHERE cause IS NOT NULL;

INSERT INTO metier.order_items (order_item_id, order_id, product_id, quantity, unit_price_cents)
SELECT order_item_id::int, order_id::int, product_id::int, quantity::int, unit_price_cents::int
FROM ctl_order_items WHERE cause IS NULL;

-- 4) PAYMENTS (NDJSON)
CREATE TEMP TABLE ctl_payments ON COMMIT DROP AS
WITH r AS (
  SELECT j.num_ligne, j.document,
         j.document->>'payment_id'   AS payment_id,
         j.document->>'order_id'     AS order_id,
         j.document->>'paid_on'      AS paid_on,
         j.document->>'amount_cents' AS amount_cents,
         j.document->>'status'       AS status
  FROM reception.payments_json j)
SELECT r.*,
  CASE
    WHEN r.payment_id IS NULL OR NOT pg_input_is_valid(r.payment_id, 'integer')         THEN 'payment_id absent ou non entier'
    WHEN r.order_id IS NULL OR NOT pg_input_is_valid(r.order_id, 'integer')             THEN 'order_id absent ou non entier'
    WHEN r.paid_on IS NULL OR NOT pg_input_is_valid(r.paid_on, 'date')                  THEN 'paid_on absente ou invalide'
    WHEN NOT pg_input_is_valid(r.amount_cents, 'integer') OR r.amount_cents::int <= 0   THEN 'amount_cents invalide'
    WHEN r.status IS NULL OR r.status NOT IN ('captured', 'pending')                    THEN 'status hors domaine'
    WHEN row_number() OVER (PARTITION BY r.payment_id ORDER BY r.num_ligne) > 1         THEN 'doublon de payment_id'
    WHEN NOT EXISTS (SELECT 1 FROM metier.orders o WHERE o.order_id::text = r.order_id) THEN 'commande inconnue (orphelin)'
  END AS cause
FROM r;

INSERT INTO rejets.journal (source, num_ligne, cle_source, cause, ligne_brute)
SELECT 'payments', num_ligne, payment_id, cause, document
FROM ctl_payments WHERE cause IS NOT NULL;

INSERT INTO metier.payments (payment_id, order_id, paid_on, amount_cents, status)
SELECT payment_id::int, order_id::int, paid_on::date, amount_cents::int, status
FROM ctl_payments WHERE cause IS NULL;

COMMIT;
ANALYZE;