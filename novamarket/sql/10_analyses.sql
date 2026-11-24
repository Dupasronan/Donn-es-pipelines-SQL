-- 10_analyses.sql : S2 M2 — classements (RANK), évolution (LAG/LEAD), CTE
-- Périmètre commun : lignes des commandes 'completed' (même périmètre que le CA S1 = 26 210,00 €).

-- ============================================================================
-- A. CLASSEMENT DES PRODUITS
--    Grain de sortie : 1 ligne = 1 produit. Mesure : CA des lignes (centimes).
--    rang_global : tous produits. rang_categorie : PARTITION BY catégorie.
--    RANK garde les ex æquo au même rang et laisse un trou ensuite.
-- ============================================================================
WITH ca_produit AS (
  SELECT p.product_id, p.sku, c.category_name,
         sum(oi.quantity * oi.unit_price_cents) AS ca_cents,
         sum(oi.quantity)                       AS quantite
  FROM metier.order_items oi
  JOIN metier.orders o     ON o.order_id = oi.order_id AND o.status = 'completed'
  JOIN metier.products p   ON p.product_id = oi.product_id
  JOIN metier.categories c ON c.category_id = p.category_id
  GROUP BY p.product_id, p.sku, c.category_name)
SELECT product_id, sku, category_name, ca_cents, round(ca_cents / 100.0, 2) AS ca_eur,
       RANK()       OVER (ORDER BY ca_cents DESC)                            AS rang_global,
       DENSE_RANK() OVER (ORDER BY ca_cents DESC)                            AS rang_dense,
       ROW_NUMBER() OVER (ORDER BY ca_cents DESC, product_id)                AS rang_unique,
       RANK()       OVER (PARTITION BY category_name ORDER BY ca_cents DESC) AS rang_categorie
FROM ca_produit
ORDER BY rang_global, product_id;

-- A2. Ex æquo détectés dans le classement produits
WITH ca_produit AS (
  SELECT oi.product_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.order_items oi JOIN metier.orders o ON o.order_id = oi.order_id AND o.status = 'completed'
  GROUP BY oi.product_id)
SELECT ca_cents, array_agg(product_id ORDER BY product_id) AS produits_ex_aequo
FROM ca_produit GROUP BY ca_cents HAVING count(*) > 1;

-- ============================================================================
-- B. CLASSEMENT DES CLIENTS
--    Grain : 1 ligne = 1 client ayant au moins une commande terminée.
--    Partition par ville pour comparer les clients d'une même ville.
-- ============================================================================
WITH ca_client AS (
  SELECT c.customer_id, c.city,
         count(DISTINCT o.order_id)             AS nb_commandes,
         sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.customers c
  JOIN metier.orders o       ON o.customer_id = c.customer_id AND o.status = 'completed'
  JOIN metier.order_items oi ON oi.order_id = o.order_id
  GROUP BY c.customer_id, c.city),
classe AS (
  SELECT *, RANK() OVER (ORDER BY ca_cents DESC)                    AS rang_global,
            RANK() OVER (PARTITION BY city ORDER BY ca_cents DESC)  AS rang_ville
  FROM ca_client)
SELECT * FROM classe WHERE rang_global <= 10 ORDER BY rang_global, customer_id;

-- B2. Synthèse du classement clients : population et ex æquo
WITH ca_client AS (
  SELECT o.customer_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.orders o JOIN metier.order_items oi ON oi.order_id = o.order_id
  WHERE o.status = 'completed' GROUP BY o.customer_id),
g AS (SELECT ca_cents, count(*) AS n FROM ca_client GROUP BY ca_cents)
SELECT (SELECT count(*) FROM ca_client)          AS clients_classes,
       (SELECT count(*) FROM metier.customers)    AS clients_total,
       count(*) FILTER (WHERE n > 1)              AS montants_partages,
       coalesce(sum(n) FILTER (WHERE n > 1), 0)   AS clients_ex_aequo
FROM g;

-- ============================================================================
-- C. EFFET D'UNE DUPLICATION SUR UN CLASSEMENT
--    On joint les ventes à la RÉCEPTION brute des produits (product_id 3 présent 2 fois)
--    au lieu de la table métier dédoublonnée.
-- ============================================================================
WITH juste AS (
  SELECT oi.product_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.order_items oi JOIN metier.orders o ON o.order_id = oi.order_id AND o.status = 'completed'
  JOIN metier.products p ON p.product_id = oi.product_id
  GROUP BY oi.product_id),
faux AS (
  SELECT oi.product_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.order_items oi JOIN metier.orders o ON o.order_id = oi.order_id AND o.status = 'completed'
  JOIN reception.products rp ON rp.product_id = oi.product_id::text
  GROUP BY oi.product_id),
cmp AS (
  SELECT j.product_id, j.ca_cents AS ca_juste, f.ca_cents AS ca_avec_doublon,
         RANK() OVER (ORDER BY j.ca_cents DESC) AS rang_juste,
         RANK() OVER (ORDER BY f.ca_cents DESC) AS rang_avec_doublon
  FROM juste j JOIN faux f USING (product_id))
SELECT * FROM cmp WHERE ca_juste <> ca_avec_doublon OR rang_juste <> rang_avec_doublon
ORDER BY product_id;

SELECT (SELECT sum(oi.quantity * oi.unit_price_cents) FROM metier.order_items oi
          JOIN metier.orders o ON o.order_id = oi.order_id AND o.status = 'completed') AS ca_total_juste,
       (SELECT sum(oi.quantity * oi.unit_price_cents) FROM metier.order_items oi
          JOIN metier.orders o ON o.order_id = oi.order_id AND o.status = 'completed'
          JOIN reception.products rp ON rp.product_id = oi.product_id::text)          AS ca_total_avec_doublon;

-- ============================================================================
-- D. ÉVOLUTION PAR PÉRIODE (LAG / LEAD)
--    Grain : 1 ligne = 1 semaine ISO (lundi). Le calendrier est généré pour
--    détecter les semaines sans vente, et chaque semaine indique combien de
--    jours elle couvre dans la plage observée (2026-09-01 → 2026-11-19).
-- ============================================================================
WITH bornes AS (
  SELECT min(ordered_on) AS debut, max(ordered_on) AS fin FROM metier.orders),
semaines AS (
  SELECT gs::date AS semaine
  FROM bornes, generate_series(date_trunc('week', debut), date_trunc('week', fin), interval '1 week') gs),
ventes AS (
  SELECT date_trunc('week', o.ordered_on)::date AS semaine,
         count(DISTINCT o.order_id)             AS nb_commandes,
         sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.orders o JOIN metier.order_items oi ON oi.order_id = o.order_id
  WHERE o.status = 'completed'
  GROUP BY 1),
serie AS (
  SELECT s.semaine,
         (least(s.semaine + 6, b.fin) - greatest(s.semaine, b.debut) + 1) AS jours_couverts,
         coalesce(v.nb_commandes, 0) AS nb_commandes,
         coalesce(v.ca_cents, 0)     AS ca_cents
  FROM semaines s CROSS JOIN bornes b LEFT JOIN ventes v USING (semaine))
SELECT semaine, jours_couverts,
       CASE WHEN jours_couverts < 7 THEN 'incomplète' ELSE 'complète' END AS statut_periode,
       nb_commandes, ca_cents,
       LAG(ca_cents)  OVER (ORDER BY semaine) AS ca_semaine_precedente,
       LEAD(ca_cents) OVER (ORDER BY semaine) AS ca_semaine_suivante,
       ca_cents - LAG(ca_cents) OVER (ORDER BY semaine) AS evolution_cents,
       round(100.0 * (ca_cents - LAG(ca_cents) OVER (ORDER BY semaine))
             / nullif(LAG(ca_cents) OVER (ORDER BY semaine), 0), 1) AS evolution_pct,
       round(ca_cents / 100.0 / jours_couverts, 2) AS ca_moyen_par_jour_eur
FROM serie
ORDER BY semaine;

-- D2. Même calcul par mois : novembre n'est couvert que jusqu'au 19
WITH mois AS (
  SELECT date_trunc('month', o.ordered_on)::date AS mois,
         count(DISTINCT o.ordered_on)            AS jours_avec_ventes,
         max(o.ordered_on)                       AS derniere_date,
         sum(oi.quantity * oi.unit_price_cents)  AS ca_cents
  FROM metier.orders o JOIN metier.order_items oi ON oi.order_id = o.order_id
  WHERE o.status = 'completed' GROUP BY 1)
SELECT mois, jours_avec_ventes,
       extract(day FROM (mois + interval '1 month - 1 day'))::int AS jours_du_mois,
       derniere_date, ca_cents,
       LAG(ca_cents) OVER (ORDER BY mois) AS ca_mois_precedent,
       round(100.0 * (ca_cents - LAG(ca_cents) OVER (ORDER BY mois)) / LAG(ca_cents) OVER (ORDER BY mois), 1) AS evolution_pct,
       round(ca_cents / 100.0 / jours_avec_ventes, 2) AS ca_moyen_par_jour_eur
FROM mois ORDER BY mois;

-- D3. Couverture des jours : jours sans aucune commande dans la plage observée
SELECT count(*) AS jours_sans_commande
FROM generate_series(DATE '2026-09-01', DATE '2026-11-19', interval '1 day') d
WHERE NOT EXISTS (SELECT 1 FROM metier.orders o WHERE o.ordered_on = d::date);

-- ============================================================================
-- E. CTE EN ÉTAPES : panier par commande puis statistiques par ville
--    Étape 1 (panier) : 1 ligne = 1 commande terminée.
--    Étape 2 (par_ville) : 1 ligne = 1 ville. Le panier moyen est calculé sur
--    des commandes, jamais sur des lignes d'articles.
-- ============================================================================
WITH panier AS (
  SELECT o.order_id, c.city, sum(oi.quantity * oi.unit_price_cents) AS montant_cents
  FROM metier.orders o
  JOIN metier.customers c    ON c.customer_id = o.customer_id
  JOIN metier.order_items oi ON oi.order_id = o.order_id
  WHERE o.status = 'completed'
  GROUP BY o.order_id, c.city),
par_ville AS (
  SELECT city, count(*) AS nb_commandes, sum(montant_cents) AS ca_cents,
         round(avg(montant_cents) / 100.0, 2) AS panier_moyen_eur
  FROM panier GROUP BY city)
SELECT city, nb_commandes, round(ca_cents / 100.0, 2) AS ca_eur, panier_moyen_eur,
       RANK() OVER (ORDER BY ca_cents DESC) AS rang_ville
FROM par_ville
ORDER BY rang_ville;
