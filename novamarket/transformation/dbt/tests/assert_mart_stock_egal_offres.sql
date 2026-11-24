-- Le stock total du mart est égal au stock des offres courantes (aucune offre comptée deux fois).
select m.u as unites_mart, i.u as unites_offres
from (select sum(unites_disponibles) as u from {{ ref('mart_offres_par_produit') }}) as m
cross join (select sum(unites_disponibles) as u from {{ ref('int_offres_courantes') }}) as i
where m.u is distinct from i.u
