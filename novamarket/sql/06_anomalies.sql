-- 06_anomalies.sql : S1 M4 — doublons, orphelins, multiplication des montants, impact du statut

-- N1. Doublons d'identifiant en réception
SELECT order_item_id, count(*) AS occurrences, array_agg(num_ligne ORDER BY num_ligne) AS lignes_fichier
FROM reception.order_items GROUP BY order_item_id HAVING count(*) > 1;

-- N1b. Vrai doublon ? (contenu identique)
SELECT order_item_id, order_id, product_id, quantity, unit_price_cents, count(*) AS copies_identiques
FROM reception.order_items
GROUP BY order_item_id, order_id, product_id, quantity, unit_price_cents HAVING count(*) > 1;

-- N1c. Effet chiffré du doublon (commande 4)
WITH brut AS (SELECT sum(quantity::int * unit_price_cents::int) AS c FROM reception.order_items WHERE order_id = '4'),
     net  AS (SELECT sum(quantity * unit_price_cents) AS c FROM metier.order_items WHERE order_id = 4),
     pay  AS (SELECT sum(amount_cents) AS c FROM metier.payments WHERE order_id = 4)
SELECT (SELECT status FROM metier.orders WHERE order_id = 4) AS statut,
       brut.c AS lignes_avec_doublon_cents, net.c AS lignes_sans_doublon_cents,
       pay.c AS paiements_cents, brut.c - net.c AS surestimation_cents
FROM brut, net, pay;

-- N2. Références de commande orphelines
SELECT 'order_items' AS source, oi.num_ligne, oi.order_item_id AS cle, oi.order_id
FROM reception.order_items oi
WHERE NOT EXISTS (SELECT 1 FROM reception.orders o WHERE o.order_id = oi.order_id)
UNION ALL
SELECT 'payments', p.num_ligne, p.document->>'payment_id', p.document->>'order_id'
FROM reception.payments_json p
WHERE NOT EXISTS (SELECT 1 FROM reception.orders o WHERE o.order_id = p.document->>'order_id');

-- N3. Multiplication : jointure directe (FAUX) vs agrégation séparée (JUSTE)
SELECT 'FAUX : jointure directe' AS methode,
       sum(oi.quantity * oi.unit_price_cents) AS lignes_cents,
       sum(p.amount_cents)                    AS paiements_cents,
       count(*)                               AS nb_lignes_jointure
FROM metier.order_items oi
JOIN metier.payments p ON p.order_id = oi.order_id
UNION ALL
SELECT 'JUSTE : agrégation séparée',
       (SELECT sum(quantity * unit_price_cents) FROM metier.order_items),
       (SELECT sum(amount_cents) FROM metier.payments),
       NULL;

-- N3b. Exemple : 1 commande avec 2 lignes x 2 paiements = 4 lignes
WITH cible AS (
  SELECT o.order_id FROM metier.orders o
  WHERE (SELECT count(*) FROM metier.order_items i WHERE i.order_id = o.order_id) = 2
    AND (SELECT count(*) FROM metier.payments p WHERE p.order_id = o.order_id) = 2
  ORDER BY o.order_id LIMIT 1)
SELECT oi.order_id, oi.order_item_id, oi.quantity * oi.unit_price_cents AS montant_ligne_cents,
       p.payment_id, p.amount_cents
FROM metier.order_items oi JOIN metier.payments p USING (order_id)
WHERE oi.order_id = (SELECT order_id FROM cible)
ORDER BY oi.order_item_id, p.payment_id;

-- N4. Impact du statut sur le CA
WITH par_statut AS (
  SELECT o.status, count(DISTINCT o.order_id) AS nb_cmd, sum(oi.quantity * oi.unit_price_cents) AS ca_cents
  FROM metier.orders o JOIN metier.order_items oi USING (order_id) GROUP BY ROLLUP (o.status))
SELECT coalesce(status, 'TOUS STATUTS') AS perimetre, nb_cmd, ca_cents, round(ca_cents / 100.0, 2) AS ca_eur,
       round(100.0 * ca_cents / sum(ca_cents) FILTER (WHERE status IS NULL) OVER (), 1) AS part_pct
FROM par_statut ORDER BY status NULLS LAST;

WITH t AS (
  SELECT sum(oi.quantity * oi.unit_price_cents) AS tous,
         sum(oi.quantity * oi.unit_price_cents) FILTER (WHERE o.status = 'completed') AS completed
  FROM metier.order_items oi JOIN metier.orders o USING (order_id))
SELECT tous AS ca_tous_statuts_cents, completed AS ca_completed_cents, tous - completed AS ecart_cents,
       round(100.0 * (tous - completed) / completed, 1) AS surestimation_vs_completed_pct
FROM t;

-- N5. Commandes annulées avec paiements encaissés
SELECT count(DISTINCT o.order_id) AS cmd_annulees_encaissees, sum(p.amount_cents) AS montant_encaisse_cents
FROM metier.orders o JOIN metier.payments p USING (order_id)
WHERE o.status = 'cancelled' AND p.status = 'captured';