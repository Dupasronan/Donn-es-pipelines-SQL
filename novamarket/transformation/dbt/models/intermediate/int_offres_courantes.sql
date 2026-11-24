-- Grain : 1 ligne = 1 offre, dans sa dernière observation connue.
-- Une offre peut être observée à plusieurs dates : on garde la plus récente
-- pour ne pas compter deux fois la même offre dans les agrégats.
with classees as (
    select
        o.*,
        row_number() over (partition by o.offre_id order by o.observe_le desc) as rang
    from {{ ref('stg_fournisseur__offres') }} as o
)

select
    c.offre_id,
    c.observe_le,
    c.fournisseur_id,
    f.fournisseur_nom,
    c.produit_id,
    p.sku,
    p.produit_nom,
    cat.categorie_nom,
    c.prix_cents,
    c.unites_disponibles
from classees as c
join {{ ref('stg_fournisseur__fournisseurs') }} as f   on f.fournisseur_id = c.fournisseur_id
join {{ ref('stg_metier__produits') }} as p            on p.produit_id = c.produit_id
join {{ ref('stg_metier__categories') }} as cat        on cat.categorie_id = p.categorie_id
where c.rang = 1
