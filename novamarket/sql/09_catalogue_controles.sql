-- 09_catalogue_controles.sql : S2 M1 — comptages, multiplicités, couverture et cohérence des dates

-- C1. Reçu = intégré + rejeté
SELECT s.source, s.recues, s.integrees, s.rejetees, s.recues = s.integrees + s.rejetees AS equilibre
FROM (
  SELECT 'categories' AS source, (SELECT count(*) FROM reception.categories) AS recues,
         (SELECT count(*) FROM metier.categories) AS integrees,
         (SELECT count(*) FROM rejets.journal WHERE source = 'categories') AS rejetees
  UNION ALL
  SELECT 'products', (SELECT count(*) FROM reception.products), (SELECT count(*) FROM metier.products),
         (SELECT count(*) FROM rejets.journal WHERE source = 'products')) s;

-- C2. Journal des rejets du catalogue
SELECT source, num_ligne, cle_source, cause, ligne_brute
FROM rejets.journal WHERE source IN ('categories', 'products') ORDER BY source, num_ligne;

-- C3. Multiplicités à la réception : fiches répétées (identiques ou contradictoires)
SELECT product_id, count(*) AS occurrences, count(DISTINCT (sku, product_name, category_id, first_listed_on)) AS versions_distinctes,
       array_agg(num_ligne ORDER BY num_ligne) AS lignes_fichier
FROM reception.products GROUP BY product_id HAVING count(*) > 1;

-- C4. Couverture : produits vendus absents du catalogue / produits du catalogue jamais vendus
SELECT 'produits vendus sans fiche catalogue' AS controle, count(DISTINCT oi.product_id) AS nb
FROM metier.order_items oi WHERE NOT EXISTS (SELECT 1 FROM metier.products p WHERE p.product_id = oi.product_id)
UNION ALL
SELECT 'produits du catalogue jamais vendus', count(*)
FROM metier.products p WHERE NOT EXISTS (SELECT 1 FROM metier.order_items oi WHERE oi.product_id = p.product_id)
UNION ALL
SELECT 'produits distincts vendus', count(DISTINCT product_id) FROM metier.order_items
UNION ALL
SELECT 'produits au catalogue', count(*) FROM metier.products;

-- C5. Produits rattachés à une catégorie qui a elle-même des enfants (rattachement non feuille)
SELECT p.product_id, p.category_id
FROM metier.products p
WHERE EXISTS (SELECT 1 FROM metier.categories c WHERE c.parent_category_id = p.category_id);

-- C6. Cohérence des dates : ventes antérieures à la première mise en vente déclarée
SELECT p.product_id, p.sku, p.first_listed_on,
       count(*)              AS lignes_vendues_avant,
       count(DISTINCT o.order_id) AS commandes_concernees,
       min(o.ordered_on)     AS premiere_vente,
       sum(oi.quantity * oi.unit_price_cents) AS montant_cents
FROM metier.order_items oi
JOIN metier.orders o   USING (order_id)
JOIN metier.products p USING (product_id)
WHERE o.ordered_on < p.first_listed_on
GROUP BY p.product_id, p.sku, p.first_listed_on;

-- C7. Contraintes en place sur les ventes
SELECT conname, conrelid::regclass AS table_, pg_get_constraintdef(oid) AS definition
FROM pg_constraint WHERE conname = 'order_items_product_fk';
