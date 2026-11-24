-- 01_schema.sql : S1 M2 — schémas réception / rejets / métier et tables (relançable)
DROP SCHEMA IF EXISTS metier, rejets, reception CASCADE;
CREATE SCHEMA reception;   -- copie brute, tout en texte, aucune contrainte
CREATE SCHEMA rejets;      -- journal des lignes écartées et de leur cause
CREATE SCHEMA metier;      -- tables typées et contraintes

-- Réception : num_ligne = position de la ligne de données dans le fichier (hors en-tête)
CREATE TABLE reception.customers (
    num_ligne bigint GENERATED ALWAYS AS IDENTITY,
    customer_id text, customer_name text, city text);
CREATE TABLE reception.orders (
    num_ligne bigint GENERATED ALWAYS AS IDENTITY,
    order_id text, customer_id text, ordered_on text, status text);
CREATE TABLE reception.order_items (
    num_ligne bigint GENERATED ALWAYS AS IDENTITY,
    order_item_id text, order_id text, product_id text, quantity text, unit_price_cents text);
CREATE TABLE reception.payments_json (
    num_ligne bigint GENERATED ALWAYS AS IDENTITY,
    document jsonb);

CREATE TABLE rejets.journal (
    rejet_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    source      text        NOT NULL,
    num_ligne   bigint      NOT NULL,
    cle_source  text,
    cause       text        NOT NULL,
    ligne_brute jsonb       NOT NULL,
    detecte_le  timestamptz NOT NULL DEFAULT now());

-- Métier
CREATE TABLE metier.customers (
    customer_id   integer PRIMARY KEY,
    customer_name text    NOT NULL,
    city          text);

CREATE TABLE metier.orders (
    order_id    integer PRIMARY KEY,
    customer_id integer NOT NULL REFERENCES metier.customers (customer_id),
    ordered_on  date    NOT NULL,
    status      text    NOT NULL CHECK (status IN ('completed', 'pending', 'cancelled')));

CREATE TABLE metier.order_items (
    order_item_id    integer PRIMARY KEY,
    order_id         integer NOT NULL REFERENCES metier.orders (order_id),
    product_id       integer NOT NULL,          -- catalogue hors périmètre S1 : pas de FK
    quantity         integer NOT NULL CHECK (quantity > 0),
    unit_price_cents integer NOT NULL CHECK (unit_price_cents >= 0));

CREATE TABLE metier.payments (
    payment_id   integer PRIMARY KEY,
    order_id     integer NOT NULL REFERENCES metier.orders (order_id),
    paid_on      date    NOT NULL,
    amount_cents integer NOT NULL CHECK (amount_cents > 0),
    status       text    NOT NULL CHECK (status IN ('captured', 'pending')));

CREATE INDEX ON metier.orders (customer_id);
CREATE INDEX ON metier.order_items (order_id);
CREATE INDEX ON metier.payments (order_id);