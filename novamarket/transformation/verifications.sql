-- verifications.sql : S4 M1 et M5 — contrôles du chargement et de la chaîne dbt
-- Lancement (depuis novamarket/) :
--   docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < transformation/verifications.sql

-- 1. Chargement : historique des lots (insérées / mises à jour / inchangées / rejetées)
SELECT chargement_id, fichier, lignes_lues, inserees, mises_a_jour, inchangees, rejetees, charge_le
FROM fournisseur.chargements ORDER BY chargement_id;

-- 2. Chargement : unicité de la clé (offer_id, observed_on) et références
SELECT count(*)                                      AS observations,
       count(DISTINCT (offer_id, observed_on))        AS cles_distinctes,
       count(DISTINCT offer_id)                       AS offres_distinctes,
       count(DISTINCT supplier_id)                    AS fournisseurs,
       count(DISTINCT product_id)                     AS produits
FROM fournisseur.offres_observations;

-- 3. Volumes par couche : source -> staging -> intermediate -> mart
SELECT 'source fournisseur.offres_observations' AS relation, 'offre x date' AS grain, count(*) AS lignes FROM fournisseur.offres_observations
UNION ALL SELECT 'staging stg_fournisseur__offres',      'offre x date', count(*) FROM dbt_dev.stg_fournisseur__offres
UNION ALL SELECT 'intermediate int_offres_courantes',    'offre',        count(*) FROM dbt_dev.int_offres_courantes
UNION ALL SELECT 'intermediate int_ventes_par_produit',  'produit vendu', count(*) FROM dbt_dev.int_ventes_par_produit
UNION ALL SELECT 'mart mart_offres_par_produit',         'produit',      count(*) FROM dbt_dev.mart_offres_par_produit;

-- 4. Absence de multiplication : totaux identiques entre couches
SELECT (SELECT sum(available_units) FROM fournisseur.offres_observations)     AS unites_source,
       (SELECT sum(unites_disponibles) FROM dbt_dev.mart_offres_par_produit)  AS unites_mart,
       (SELECT sum(oi.quantity * oi.unit_price_cents) FROM metier.order_items oi
          JOIN metier.orders o USING (order_id) WHERE o.status = 'completed') AS ca_source_cents,
       (SELECT sum(ca_cents) FROM dbt_dev.mart_offres_par_produit)            AS ca_mart_cents;

-- 5. Quelques lignes du staging
SELECT * FROM dbt_dev.stg_fournisseur__offres ORDER BY offre_id LIMIT 5;

-- 6. Le mart : une ligne par produit
SELECT produit_id, sku, categorie_nom, nb_offres, fournisseur_moins_cher,
       round(meilleur_prix_cents / 100.0, 2)    AS meilleur_prix_eur,
       round(prix_vente_moyen_cents / 100.0, 2) AS prix_vente_moyen_eur,
       round(ecart_prix_cents / 100.0, 2)       AS ecart_prix_eur,
       ecart_prix_pct, unites_disponibles, quantite_vendue
FROM dbt_dev.mart_offres_par_produit
ORDER BY produit_id;

-- 7. Produits du catalogue sans offre fournisseur courante
SELECT produit_id, sku, categorie_nom, quantite_vendue
FROM dbt_dev.mart_offres_par_produit WHERE nb_offres = 0 ORDER BY produit_id;
