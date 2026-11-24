-- 05_indicateurs.sql : S1 M3 — indicateurs commerciaux (couche métier)

-- I1. Commandes par statut (+ total)
SELECT coalesce(status, 'TOTAL') AS status, count(*) AS nb_commandes
FROM metier.orders
GROUP BY ROLLUP (status)
ORDER BY status = 'TOTAL', status;

-- I2. Clients sans commande
SELECT count(*) AS clients_sans_commande
FROM metier.customers c
WHERE NOT EXISTS (SELECT 1 FROM metier.orders o WHERE o.customer_id = c.customer_id);

-- I3 + I4. Montant des lignes des commandes terminées + panier moyen
--   Grain : ligne d'article. Périmètre : status = 'completed'.
--   Dénominateur : commandes terminées ayant au moins une ligne.
WITH lignes_terminees AS (
  SELECT oi.order_id, oi.quantity * oi.unit_price_cents AS montant_cents
  FROM metier.order_items oi
  JOIN metier.orders o ON o.order_id = oi.order_id
  WHERE o.status = 'completed')
SELECT sum(montant_cents)                                                AS ca_lignes_cents,
       round(sum(montant_cents) / 100.0, 2)                              AS ca_lignes_eur,
       count(DISTINCT order_id)                                          AS nb_commandes_denominateur,
       (SELECT count(*) FROM metier.orders WHERE status = 'completed')   AS nb_commandes_terminees,
       round(sum(montant_cents)::numeric / count(DISTINCT order_id), 0)  AS panier_moyen_cents,
       round(sum(montant_cents) / 100.0 / count(DISTINCT order_id), 2)   AS panier_moyen_eur
FROM lignes_terminees;

-- I5. Rapprochement : on agrège CHAQUE côté par commande, PUIS on joint (1-1)
WITH lignes AS (
  SELECT order_id, sum(quantity * unit_price_cents) AS lignes_cents
  FROM metier.order_items GROUP BY order_id),
paiements AS (
  SELECT order_id,
         sum(amount_cents) FILTER (WHERE status = 'captured') AS encaisse_cents,
         sum(amount_cents) FILTER (WHERE status = 'pending')  AS en_attente_cents,
         count(*) AS nb_paiements
  FROM metier.payments GROUP BY order_id),
rappro AS (
  SELECT o.order_id, o.status,
         coalesce(l.lignes_cents, 0)     AS lignes_cents,
         coalesce(p.encaisse_cents, 0)   AS encaisse_cents,
         coalesce(p.en_attente_cents, 0) AS en_attente_cents,
         coalesce(p.nb_paiements, 0)     AS nb_paiements
  FROM metier.orders o
  LEFT JOIN lignes l    ON l.order_id = o.order_id
  LEFT JOIN paiements p ON p.order_id = o.order_id)
SELECT status,
       count(*)              AS nb_commandes,
       sum(nb_paiements)     AS nb_paiements,
       sum(lignes_cents)     AS lignes_cents,
       sum(encaisse_cents)   AS encaisse_cents,
       sum(en_attente_cents) AS en_attente_cents,
       count(*) FILTER (WHERE encaisse_cents = lignes_cents) AS cmd_encaisse_egal_lignes,
       count(*) FILTER (WHERE encaisse_cents + en_attente_cents = lignes_cents) AS cmd_encaisse_plus_attente_egal_lignes
FROM rappro
GROUP BY ROLLUP (status)
ORDER BY status NULLS LAST;

-- I6. Contrôles de cohérence (chaque ligne doit afficher ok = t)
WITH par_statut AS (
  SELECT o.status, sum(oi.quantity * oi.unit_price_cents) AS m
  FROM metier.order_items oi JOIN metier.orders o USING (order_id) GROUP BY o.status)
SELECT 'somme par statut = total lignes' AS controle,
       (SELECT sum(m) FROM par_statut) = (SELECT sum(quantity * unit_price_cents) FROM metier.order_items) AS ok
UNION ALL
SELECT 'aucun montant de ligne <= 0', NOT EXISTS (SELECT 1 FROM metier.order_items WHERE quantity * unit_price_cents <= 0)
UNION ALL
SELECT 'toute commande a au moins une ligne', NOT EXISTS (SELECT 1 FROM metier.orders o WHERE NOT EXISTS (SELECT 1 FROM metier.order_items i WHERE i.order_id = o.order_id))
UNION ALL
SELECT 'total encaissé agrégé = total brut captured',
       (SELECT sum(amount_cents) FROM metier.payments WHERE status = 'captured')
     = (SELECT sum(s) FROM (SELECT sum(amount_cents) s FROM metier.payments WHERE status = 'captured' GROUP BY order_id) t);