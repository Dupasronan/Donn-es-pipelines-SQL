-- 11_avance_A1.sql : S2 A1 — segmentation NTILE(4) et hiérarchie WITH RECURSIVE

-- ============================================================================
-- A. SEGMENTATION NTILE(4)
--    Population : clients ayant au moins une commande 'completed' (120 clients).
--    Les 60 clients sans commande terminée sont exclus : CA nul, ils formeraient
--    à eux seuls un quartile entier et fausseraient les frontières.
--    Mesure : CA des lignes. Ordre : CA décroissant, puis customer_id pour
--    rendre le découpage reproductible entre deux exécutions.
-- ============================================================================
WITH ca_client AS (
  SELECT o.customer_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.orders o JOIN metier.order_items oi ON oi.order_id = o.order_id
  WHERE o.status = 'completed' GROUP BY o.customer_id),
seg AS (
  SELECT customer_id, ca_cents, NTILE(4) OVER (ORDER BY ca_cents DESC, customer_id) AS quartile
  FROM ca_client)
SELECT quartile, count(*) AS nb_clients,
       round(min(ca_cents) / 100.0, 2) AS ca_min_eur, round(max(ca_cents) / 100.0, 2) AS ca_max_eur,
       round(sum(ca_cents) / 100.0, 2) AS ca_segment_eur,
       round(100.0 * sum(ca_cents) / sum(sum(ca_cents)) OVER (), 1) AS part_ca_pct
FROM seg GROUP BY quartile ORDER BY quartile;

-- A2. Égalités coupées par une frontière de quartile : même CA, quartiles différents
WITH ca_client AS (
  SELECT o.customer_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.orders o JOIN metier.order_items oi ON oi.order_id = o.order_id
  WHERE o.status = 'completed' GROUP BY o.customer_id),
seg AS (
  SELECT customer_id, ca_cents, NTILE(4) OVER (ORDER BY ca_cents DESC, customer_id) AS quartile
  FROM ca_client)
SELECT ca_cents, array_agg(DISTINCT quartile) AS quartiles, array_agg(customer_id ORDER BY customer_id) AS clients
FROM seg GROUP BY ca_cents HAVING count(DISTINCT quartile) > 1;

-- ============================================================================
-- B. HIÉRARCHIE DES CATÉGORIES (WITH RECURSIVE)
--    Ancre : catégories racines. Récursion : enfants du niveau précédent.
--    Garde-fou contre les cycles : le chemin parcouru est mémorisé et une
--    catégorie déjà présente dans le chemin n'est pas revisitée.
-- ============================================================================
WITH RECURSIVE arbre AS (
  SELECT category_id, category_name, parent_category_id, 0 AS profondeur,
         ARRAY[category_id] AS chemin, category_name::text AS chemin_lisible, false AS cycle
  FROM metier.categories WHERE parent_category_id IS NULL
  UNION ALL
  SELECT c.category_id, c.category_name, c.parent_category_id, a.profondeur + 1,
         a.chemin || c.category_id, a.chemin_lisible || ' > ' || c.category_name,
         c.category_id = ANY (a.chemin)
  FROM metier.categories c JOIN arbre a ON c.parent_category_id = a.category_id
  WHERE NOT a.cycle)
SELECT category_id, profondeur, chemin_lisible, cycle FROM arbre ORDER BY chemin;

-- B2. Contrôles de rattachement : catégories non atteintes depuis une racine (cycle ou parent cassé)
WITH RECURSIVE atteintes AS (
  SELECT category_id, ARRAY[category_id] AS chemin FROM metier.categories WHERE parent_category_id IS NULL
  UNION ALL
  SELECT c.category_id, a.chemin || c.category_id
  FROM metier.categories c JOIN atteintes a ON c.parent_category_id = a.category_id
  WHERE NOT c.category_id = ANY (a.chemin))
SELECT (SELECT count(*) FROM metier.categories)              AS categories_total,
       (SELECT count(DISTINCT category_id) FROM atteintes)    AS categories_atteintes,
       (SELECT count(*) FROM atteintes) - (SELECT count(DISTINCT category_id) FROM atteintes) AS chemins_en_double,
       (SELECT max(array_length(chemin, 1)) FROM atteintes)   AS profondeur_max_niveaux;

-- B3. Indicateur consolidé par branche : CA 'completed' de chaque catégorie
--     ET de toutes ses sous-catégories. Chaque catégorie est reliée à tous
--     ses ancêtres (paire ancêtre/descendant), puis on somme le CA des
--     produits rattachés aux descendants.
WITH RECURSIVE descendants AS (
  SELECT category_id AS ancetre_id, category_id AS descendant_id, ARRAY[category_id] AS chemin
  FROM metier.categories
  UNION ALL
  SELECT d.ancetre_id, c.category_id, d.chemin || c.category_id
  FROM descendants d JOIN metier.categories c ON c.parent_category_id = d.descendant_id
  WHERE NOT c.category_id = ANY (d.chemin)),
ca_categorie AS (
  SELECT p.category_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.order_items oi
  JOIN metier.orders o   ON o.order_id = oi.order_id AND o.status = 'completed'
  JOIN metier.products p ON p.product_id = oi.product_id
  GROUP BY p.category_id)
SELECT a.category_id, a.category_name,
       CASE WHEN a.parent_category_id IS NULL THEN 'racine' ELSE 'sous-catégorie' END AS niveau,
       count(d.descendant_id) - 1                       AS nb_sous_categories,
       coalesce(sum(cc.ca_cents), 0)                    AS ca_branche_cents,
       round(coalesce(sum(cc.ca_cents), 0) / 100.0, 2)  AS ca_branche_eur
FROM metier.categories a
JOIN descendants d       ON d.ancetre_id = a.category_id
LEFT JOIN ca_categorie cc ON cc.category_id = d.descendant_id
GROUP BY a.category_id, a.category_name, a.parent_category_id
ORDER BY a.parent_category_id NULLS FIRST, ca_branche_cents DESC;

-- B4. Contrôle anti double comptage : somme des racines = CA total ; somme de
--     toutes les branches > CA total (un même euro est compté à chaque niveau).
WITH RECURSIVE descendants AS (
  SELECT category_id AS ancetre_id, category_id AS descendant_id FROM metier.categories
  UNION ALL
  SELECT d.ancetre_id, c.category_id FROM descendants d JOIN metier.categories c ON c.parent_category_id = d.descendant_id),
ca_categorie AS (
  SELECT p.category_id, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.order_items oi JOIN metier.orders o ON o.order_id = oi.order_id AND o.status = 'completed'
  JOIN metier.products p ON p.product_id = oi.product_id GROUP BY p.category_id),
branches AS (
  SELECT d.ancetre_id, sum(cc.ca_cents) AS ca_cents
  FROM descendants d JOIN ca_categorie cc ON cc.category_id = d.descendant_id GROUP BY d.ancetre_id)
SELECT (SELECT sum(b.ca_cents) FROM branches b JOIN metier.categories c ON c.category_id = b.ancetre_id
         WHERE c.parent_category_id IS NULL)                                   AS somme_racines_cents,
       (SELECT sum(ca_cents) FROM ca_categorie)                                AS ca_total_cents,
       (SELECT sum(ca_cents) FROM branches)                                    AS somme_toutes_branches_cents;
