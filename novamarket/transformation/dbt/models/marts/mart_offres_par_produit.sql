-- Grain : 1 ligne = 1 produit du catalogue (y compris sans offre ou sans vente).
-- Compare la meilleure offre fournisseur courante au prix de vente moyen constaté en S1
-- (écart = prix de vente moyen NovaMarket - meilleur prix fournisseur).
-- Les offres et les ventes sont chacune agrégées par produit avant la jointure (1-1).
with offres as (
    select
        produit_id,
        count(*)                                                           as nb_offres,
        count(distinct fournisseur_id)                                     as nb_fournisseurs,
        min(prix_cents)                                                    as meilleur_prix_cents,
        (array_agg(fournisseur_id order by prix_cents, offre_id))[1]       as fournisseur_moins_cher,
        sum(unites_disponibles)                                            as unites_disponibles,
        max(observe_le)                                                    as derniere_observation
    from {{ ref('int_offres_courantes') }}
    group by produit_id
)

select
    p.produit_id,
    p.sku,
    p.produit_nom,
    cat.categorie_nom,
    coalesce(o.nb_offres, 0)                                   as nb_offres,
    coalesce(o.nb_fournisseurs, 0)                             as nb_fournisseurs,
    o.meilleur_prix_cents,
    o.fournisseur_moins_cher,
    coalesce(o.unites_disponibles, 0)                          as unites_disponibles,
    o.derniere_observation,
    coalesce(v.quantite_vendue, 0)                             as quantite_vendue,
    coalesce(v.ca_cents, 0)                                    as ca_cents,
    v.prix_vente_moyen_cents,
    v.prix_vente_moyen_cents - o.meilleur_prix_cents           as ecart_prix_cents,
    round(100.0 * (v.prix_vente_moyen_cents - o.meilleur_prix_cents)
          / nullif(v.prix_vente_moyen_cents, 0), 1)            as ecart_prix_pct
from {{ ref('stg_metier__produits') }} as p
join {{ ref('stg_metier__categories') }} as cat on cat.categorie_id = p.categorie_id
left join offres as o                        on o.produit_id = p.produit_id
left join {{ ref('int_ventes_par_produit') }} as v on v.produit_id = p.produit_id
