-- Grain : 1 ligne = 1 commande S1.
select
    order_id    as commande_id,
    customer_id as client_id,
    ordered_on  as commande_le,
    status      as statut
from {{ source('metier', 'orders') }}
