-- Grain : 1 ligne = 1 produit vendu.
-- Périmètre : lignes des commandes 'completed' (même périmètre que le CA S1).
-- Les ventes sont agrégées par produit AVANT toute jointure avec les offres,
-- pour éviter la multiplication des montants vue en S1.
select
    l.produit_id,
    count(distinct l.commande_id)                    as nb_commandes,
    sum(l.quantite)                                  as quantite_vendue,
    sum(l.quantite * l.prix_unitaire_cents)          as ca_cents,
    round(sum(l.quantite * l.prix_unitaire_cents)::numeric
          / nullif(sum(l.quantite), 0))              as prix_vente_moyen_cents
from {{ ref('stg_metier__lignes_commande') }} as l
join {{ ref('stg_metier__commandes') }} as c on c.commande_id = l.commande_id
where c.statut = 'completed'
group by l.produit_id
