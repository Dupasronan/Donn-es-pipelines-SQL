-- Pas de multiplication artificielle : le CA total du mart est égal au CA des lignes
-- des commandes terminées calculé directement sur la source (26 210,00 € en S1).
select m.ca as ca_mart, s.ca as ca_source
from (select sum(ca_cents) as ca from {{ ref('mart_offres_par_produit') }}) as m
cross join (
    select sum(oi.quantity * oi.unit_price_cents) as ca
    from {{ source('metier', 'order_items') }} as oi
    join {{ source('metier', 'orders') }} as o on o.order_id = oi.order_id
    where o.status = 'completed'
) as s
where m.ca is distinct from s.ca
