-- Grain : 1 ligne = 1 produit du catalogue S2.
select
    product_id      as produit_id,
    sku,
    product_name    as produit_nom,
    category_id     as categorie_id,
    first_listed_on as mis_en_vente_le
from {{ source('metier', 'products') }}
