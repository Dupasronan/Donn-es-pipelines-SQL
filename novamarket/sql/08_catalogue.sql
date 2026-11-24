-- 08_catalogue.sql : S2 M1 — réception, contrôle et intégration du catalogue (relançable)
-- Prérequis : base S1 chargée (scripts 01 à 03) et fichiers copiés dans le conteneur :
--   docker compose exec -T postgres mkdir -p /tmp/novamarket-s2
--   docker compose cp s2/donnees/. postgres:/tmp/novamarket-s2/

-- Remise à zéro de la partie catalogue uniquement (le travail S1 n'est pas touché)
ALTER TABLE IF EXISTS metier.order_items DROP CONSTRAINT IF EXISTS order_items_product_fk;
DROP TABLE IF EXISTS metier.products, metier.categories, reception.products, reception.categories;
DELETE FROM rejets.journal WHERE source IN ('categories', 'products');

-- Réception brute
CREATE TABLE reception.categories (
    num_ligne bigint GENERATED ALWAYS AS IDENTITY,
    category_id text, category_name text, parent_category_id text);
CREATE TABLE reception.products (
    num_ligne bigint GENERATED ALWAYS AS IDENTITY,
    product_id text, sku text, product_name text, category_id text, first_listed_on text);

\copy reception.categories (category_id, category_name, parent_category_id)             FROM '/tmp/novamarket-s2/categories.csv' WITH (FORMAT csv, HEADER true)
\copy reception.products   (product_id, sku, product_name, category_id, first_listed_on) FROM '/tmp/novamarket-s2/products.csv'   WITH (FORMAT csv, HEADER true)

-- Tables métier
CREATE TABLE metier.categories (
    category_id        integer PRIMARY KEY,
    category_name      text    NOT NULL,
    parent_category_id integer REFERENCES metier.categories (category_id),   -- NULL = racine
    CHECK (parent_category_id IS DISTINCT FROM category_id));

CREATE TABLE metier.products (
    product_id      integer PRIMARY KEY,
    sku             text    NOT NULL UNIQUE,
    product_name    text    NOT NULL,
    category_id     integer NOT NULL REFERENCES metier.categories (category_id),
    first_listed_on date    NOT NULL);
CREATE INDEX ON metier.products (category_id);

BEGIN;
-- 1) CATEGORIES : un parent doit exister parmi les catégories valides reçues
CREATE TEMP TABLE ctl_categories ON COMMIT DROP AS
SELECT r.*,
  CASE
    WHEN r.category_id IS NULL OR NOT pg_input_is_valid(r.category_id, 'integer')                THEN 'category_id absent ou non entier'
    WHEN nullif(btrim(r.category_name), '') IS NULL                                              THEN 'category_name absent'
    WHEN r.parent_category_id IS NOT NULL AND NOT pg_input_is_valid(r.parent_category_id, 'integer') THEN 'parent non entier'
    WHEN row_number() OVER (PARTITION BY r.category_id ORDER BY r.num_ligne) > 1                 THEN 'doublon de category_id'
    WHEN r.parent_category_id = r.category_id                                                    THEN 'catégorie parente d''elle-même'
    WHEN r.parent_category_id IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM reception.categories p WHERE p.category_id = r.parent_category_id)
                                                                                                 THEN 'parent inconnu (orphelin)'
  END AS cause
FROM reception.categories r;

INSERT INTO rejets.journal (source, num_ligne, cle_source, cause, ligne_brute)
SELECT 'categories', num_ligne, category_id, cause, to_jsonb(c) - 'cause' - 'num_ligne'
FROM ctl_categories c WHERE cause IS NOT NULL;

INSERT INTO metier.categories (category_id, category_name, parent_category_id)
SELECT category_id::int, btrim(category_name), parent_category_id::int
FROM ctl_categories WHERE cause IS NULL;

-- 2) PRODUCTS
CREATE TEMP TABLE ctl_products ON COMMIT DROP AS
SELECT r.*,
  CASE
    WHEN r.product_id IS NULL OR NOT pg_input_is_valid(r.product_id, 'integer')          THEN 'product_id absent ou non entier'
    WHEN nullif(btrim(r.sku), '') IS NULL                                                THEN 'sku absent'
    WHEN nullif(btrim(r.product_name), '') IS NULL                                       THEN 'product_name absent'
    WHEN r.category_id IS NULL OR NOT pg_input_is_valid(r.category_id, 'integer')        THEN 'category_id absent ou non entier'
    WHEN r.first_listed_on IS NULL OR NOT pg_input_is_valid(r.first_listed_on, 'date')   THEN 'first_listed_on absente ou invalide'
    WHEN row_number() OVER (PARTITION BY r.product_id ORDER BY r.num_ligne) > 1          THEN 'doublon de product_id'
    WHEN row_number() OVER (PARTITION BY r.sku ORDER BY r.num_ligne) > 1                 THEN 'sku déjà utilisé par un autre produit'
    WHEN NOT EXISTS (SELECT 1 FROM metier.categories c WHERE c.category_id::text = r.category_id)
                                                                                         THEN 'catégorie inconnue (orpheline)'
  END AS cause
FROM reception.products r;

INSERT INTO rejets.journal (source, num_ligne, cle_source, cause, ligne_brute)
SELECT 'products', num_ligne, product_id, cause, to_jsonb(c) - 'cause' - 'num_ligne'
FROM ctl_products c WHERE cause IS NOT NULL;

INSERT INTO metier.products (product_id, sku, product_name, category_id, first_listed_on)
SELECT product_id::int, btrim(sku), btrim(product_name), category_id::int, first_listed_on::date
FROM ctl_products WHERE cause IS NULL;

-- 3) Intégrité des ventes S1 : chaque ligne vendue doit pointer vers un produit du catalogue.
--    La contrainte n'est ajoutée qu'après contrôle de couverture (script 09) : ici elle échoue
--    et annule toute la transaction si un produit vendu manquait.
ALTER TABLE metier.order_items
  ADD CONSTRAINT order_items_product_fk FOREIGN KEY (product_id) REFERENCES metier.products (product_id);
COMMIT;
ANALYZE metier.categories;
ANALYZE metier.products;

SELECT 'categories' AS source, (SELECT count(*) FROM reception.categories) AS recues,
       (SELECT count(*) FROM metier.categories) AS integrees,
       (SELECT count(*) FROM rejets.journal WHERE source = 'categories') AS rejetees
UNION ALL
SELECT 'products', (SELECT count(*) FROM reception.products), (SELECT count(*) FROM metier.products),
       (SELECT count(*) FROM rejets.journal WHERE source = 'products');
