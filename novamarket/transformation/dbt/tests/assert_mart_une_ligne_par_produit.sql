-- Le mart contient exactement une ligne par produit du catalogue.
select p.n as produits_catalogue, m.n as lignes_mart
from (select count(*) as n from {{ ref('stg_metier__produits') }}) as p
cross join (select count(*) as n from {{ ref('mart_offres_par_produit') }}) as m
where p.n <> m.n
