-- 12_benchmark_mesures.sql : S2 M3 — benchmark avant / après index (relançable)
-- Prérequis : s3/generer.sql exécuté une fois (schéma benchmark, 10 000 000 lignes).
-- Deux requêtes de lecture identiques, seule la valeur filtrée change :
--   filtre RARE  : store_id = 42 -> 100 lignes sur 10 M (très sélectif)
--   filtre LARGE : store_id = 1  -> 9 500 000 lignes sur 10 M (très peu sélectif)
\timing on

-- 0. État de départ : aucun index de test, statistiques à jour
DROP INDEX IF EXISTS benchmark.benchmark_sales_store_idx;
ANALYZE benchmark.benchmark_sales;

-- 1. Preuve du volume et contexte
SELECT current_database() AS base, version() AS version_postgres;
SELECT count(*) AS lignes FROM benchmark.benchmark_sales;
SELECT pg_size_pretty(pg_relation_size('benchmark.benchmark_sales'))       AS taille_table,
       pg_size_pretty(pg_total_relation_size('benchmark.benchmark_sales')) AS taille_totale;
SELECT store_id = 1 AS magasin_1, count(DISTINCT store_id) AS nb_magasins, count(*) AS lignes
FROM benchmark.benchmark_sales GROUP BY 1 ORDER BY 1;
SELECT name, setting, unit FROM pg_settings
WHERE name IN ('shared_buffers', 'work_mem', 'max_parallel_workers_per_gather', 'random_page_cost', 'effective_cache_size');
SELECT indexrelid::regclass AS index_existant FROM pg_index WHERE indrelid = 'benchmark.benchmark_sales'::regclass;

-- 2. Outil de mesure : exécute EXPLAIN (ANALYZE, BUFFERS) n fois et range les chiffres
DROP TABLE IF EXISTS benchmark.mesures;
CREATE TABLE benchmark.mesures (
    mesure_id       serial PRIMARY KEY,
    phase           text, filtre text, essai int, premier_passage boolean,
    noeud_acces     text, execution_ms numeric, planning_ms numeric,
    shared_hit      bigint, shared_read bigint, lignes_resultat bigint,
    mesure_le       timestamptz DEFAULT clock_timestamp());

CREATE OR REPLACE FUNCTION benchmark.mesurer(p_phase text, p_filtre text, p_sql text, p_n int DEFAULT 4)
RETURNS void LANGUAGE plpgsql AS $$
DECLARE j jsonb; i int;
BEGIN
  FOR i IN 1..p_n LOOP
    EXECUTE 'EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON) ' || p_sql INTO j;
    INSERT INTO benchmark.mesures (phase, filtre, essai, premier_passage, noeud_acces,
                                   execution_ms, planning_ms, shared_hit, shared_read, lignes_resultat)
    VALUES (p_phase, p_filtre, i, i = 1,
            jsonb_path_query_first(j, 'lax $[0].Plan.**."Node Type" ? (@ like_regex "Scan")') #>> '{}',
            (j -> 0 ->> 'Execution Time')::numeric, (j -> 0 ->> 'Planning Time')::numeric,
            (j -> 0 -> 'Plan' ->> 'Shared Hit Blocks')::bigint, (j -> 0 -> 'Plan' ->> 'Shared Read Blocks')::bigint,
            (j -> 0 -> 'Plan' ->> 'Actual Rows')::bigint);
  END LOOP;
END $$;

-- 3. RÉFÉRENCE SANS INDEX
EXPLAIN SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 42;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 42;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 1;
SELECT benchmark.mesurer('1 sans index', 'RARE  store_id = 42', 'SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 42');
SELECT benchmark.mesurer('1 sans index', 'LARGE store_id = 1',  'SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 1');

-- 4. INDEX : coût de construction (temps affiché par \timing) et taille
CREATE INDEX benchmark_sales_store_idx ON benchmark.benchmark_sales (store_id);
ANALYZE benchmark.benchmark_sales;
SELECT pg_size_pretty(pg_relation_size('benchmark.benchmark_sales_store_idx')) AS taille_index,
       round(100.0 * pg_relation_size('benchmark.benchmark_sales_store_idx')
             / pg_relation_size('benchmark.benchmark_sales'), 1)               AS pct_de_la_table;

-- 5. APRÈS INDEX : mêmes requêtes, mêmes répétitions
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 42;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 1;
SELECT benchmark.mesurer('2 avec index', 'RARE  store_id = 42', 'SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 42');
SELECT benchmark.mesurer('2 avec index', 'LARGE store_id = 1',  'SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 1');

-- 6. TABLEAU DE MESURES
-- 6a. Détail des essais (essai 1 = premier passage, isolé)
SELECT phase, filtre, essai, premier_passage, noeud_acces, round(execution_ms, 2) AS execution_ms,
       shared_hit, shared_read, lignes_resultat
FROM benchmark.mesures ORDER BY filtre, phase, essai;

-- 6b. Synthèse : médiane des essais 2 à 4 (premier passage exclu)
WITH s AS (
  SELECT filtre, phase, min(noeud_acces) AS noeud_acces,
         percentile_cont(0.5) WITHIN GROUP (ORDER BY execution_ms) FILTER (WHERE NOT premier_passage) AS mediane_ms,
         max(execution_ms) FILTER (WHERE premier_passage) AS premier_passage_ms,
         round(avg(shared_hit + shared_read)) AS blocs_lus
  FROM benchmark.mesures GROUP BY filtre, phase)
SELECT filtre, phase, noeud_acces, round(premier_passage_ms, 2) AS premier_passage_ms,
       round(mediane_ms::numeric, 2) AS mediane_ms, blocs_lus,
       round((lag(mediane_ms) OVER (PARTITION BY filtre ORDER BY phase) / mediane_ms)::numeric, 1) AS gain_x
FROM s ORDER BY filtre, phase;
