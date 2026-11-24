-- 13_benchmark_analyse.sql : S2 M4 / A1 — analyse critique du benchmark
-- Prérequis : 12_benchmark_mesures.sql exécuté (index benchmark_sales_store_idx présent).
-- Toutes les expériences qui modifient des réglages ou des statistiques sont dans
-- une transaction annulée : l'état du benchmark n'est pas changé.
\timing on

-- ============================================================================
-- A. INDEX INEFFICACE : filtre large store_id = 1 (95 % de la table)
--    Le planificateur garde le Seq Scan alors que l'index existe.
--    On force l'usage de l'index pour comparer les deux chemins.
-- ============================================================================
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 1;

BEGIN;
SET LOCAL enable_seqscan = off;            -- interdit le parcours séquentiel pour cette transaction
SET LOCAL max_parallel_workers_per_gather = 0;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 1;
ROLLBACK;

-- Référence équitable : même requête en Seq Scan sans parallélisme
BEGIN;
SET LOCAL max_parallel_workers_per_gather = 0;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*), sum(amount_cents) FROM benchmark.benchmark_sales WHERE store_id = 1;
ROLLBACK;

-- ============================================================================
-- B. JOINTURE QUI MULTIPLIE LES LIGNES : ventes x campagnes
--    Le magasin 42 appartient à 2 campagnes (101 et 102) : chaque vente est dupliquée.
-- ============================================================================
SELECT store_id, array_agg(campaign_id ORDER BY campaign_id) AS campagnes
FROM benchmark.campaign_assignments GROUP BY store_id ORDER BY store_id;

-- FAUX : jointure directe
SELECT 'FAUX : jointure directe' AS methode, count(*) AS lignes, sum(s.amount_cents) AS montant_cents
FROM benchmark.benchmark_sales s
JOIN benchmark.campaign_assignments ca ON ca.store_id = s.store_id
WHERE s.store_id = 42
UNION ALL
-- JUSTE : on teste l'appartenance à au moins une campagne sans multiplier les ventes
SELECT 'JUSTE : EXISTS', count(*), sum(s.amount_cents)
FROM benchmark.benchmark_sales s
WHERE s.store_id = 42
  AND EXISTS (SELECT 1 FROM benchmark.campaign_assignments ca WHERE ca.store_id = s.store_id)
UNION ALL
SELECT 'Référence : ventes du magasin 42', count(*), sum(amount_cents)
FROM benchmark.benchmark_sales WHERE store_id = 42;

-- Le plan montre le grain : 100 lignes en entrée, 200 en sortie de jointure
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM benchmark.benchmark_sales s
JOIN benchmark.campaign_assignments ca ON ca.store_id = s.store_id
WHERE s.store_id = 42;

-- CA par campagne : ici la répétition est voulue (une vente compte pour chaque
-- campagne du magasin), mais le total des campagnes ne doit pas être présenté
-- comme le CA des magasins.
SELECT ca.campaign_id, count(*) AS ventes, sum(s.amount_cents) AS montant_cents
FROM benchmark.campaign_assignments ca
JOIN benchmark.benchmark_sales s ON s.store_id = ca.store_id
GROUP BY ca.campaign_id ORDER BY ca.campaign_id;

-- ============================================================================
-- C. ÉCART ENTRE LIGNES ESTIMÉES ET RÉELLES (colonnes corrélées)
--    zone_id et channel_id sont toujours égaux dans le jeu. Le planificateur
--    suppose les deux filtres indépendants : 10 % x 10 % = 1 %.
-- ============================================================================
SELECT count(*) FILTER (WHERE zone_id = channel_id) AS lignes_zone_egale_canal, count(*) AS total
FROM benchmark.benchmark_sales;

-- C1. Filtre cohérent : estimé ~100 000, réel 1 000 000
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM benchmark.benchmark_sales WHERE zone_id = 3 AND channel_id = 3;
-- C2. Filtre impossible : estimé ~100 000, réel 0
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM benchmark.benchmark_sales WHERE zone_id = 3 AND channel_id = 4;

-- C3. Correction : statistiques étendues sur les deux colonnes (annulées ensuite)
BEGIN;
CREATE STATISTICS benchmark.st_zone_canal (dependencies, mcv) ON zone_id, channel_id FROM benchmark.benchmark_sales;
ANALYZE benchmark.benchmark_sales;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM benchmark.benchmark_sales WHERE zone_id = 3 AND channel_id = 3;
EXPLAIN (ANALYZE, BUFFERS) SELECT count(*) FROM benchmark.benchmark_sales WHERE zone_id = 3 AND channel_id = 4;
ROLLBACK;

-- C4. Écart sur le filtre rare : la statistique de store_id est échantillonnée
SELECT n_distinct, null_frac, most_common_vals IS NOT NULL AS mcv_present
FROM pg_stats WHERE schemaname = 'benchmark' AND tablename = 'benchmark_sales' AND attname = 'store_id';
