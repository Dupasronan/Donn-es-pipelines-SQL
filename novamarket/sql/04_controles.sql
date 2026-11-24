-- 04_controles.sql : S1 M2 — reçu = intégré + rejeté, et journal des rejets
WITH v AS (
  SELECT 'customers' AS source, (SELECT count(*) FROM reception.customers) AS recues, (SELECT count(*) FROM metier.customers) AS integrees
  UNION ALL SELECT 'orders',      (SELECT count(*) FROM reception.orders),        (SELECT count(*) FROM metier.orders)
  UNION ALL SELECT 'order_items', (SELECT count(*) FROM reception.order_items),   (SELECT count(*) FROM metier.order_items)
  UNION ALL SELECT 'payments',    (SELECT count(*) FROM reception.payments_json), (SELECT count(*) FROM metier.payments))
SELECT v.source, v.recues, v.integrees,
       (SELECT count(*) FROM rejets.journal j WHERE j.source = v.source) AS rejetees,
       v.recues = v.integrees + (SELECT count(*) FROM rejets.journal j WHERE j.source = v.source) AS equilibre
FROM v;

SELECT source, num_ligne, cle_source, cause, ligne_brute FROM rejets.journal ORDER BY source, num_ligne;
SELECT source, cause, count(*) AS nb FROM rejets.journal GROUP BY source, cause ORDER BY source, cause;