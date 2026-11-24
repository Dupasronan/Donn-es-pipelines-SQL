-- Grain : 1 ligne = 1 ligne d'article d'une commande S1.
select
    order_item_id    as ligne_id,
    order_id         as commande_id,
    product_id       as produit_id,
    quantity         as quantite,
    unit_price_cents as prix_unitaire_cents
from {{ source('metier', 'order_items') }}
