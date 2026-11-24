-- Chaque offre distincte de la source apparaît exactement une fois dans int_offres_courantes
-- (aucune perdue par une jointure, aucune dupliquée).
select s.n as offres_distinctes_source, i.n as lignes_intermediate
from (select count(distinct offer_id) as n from {{ source('fournisseur', 'offres_observations') }}) as s
cross join (select count(*) as n from {{ ref('int_offres_courantes') }}) as i
where s.n <> i.n
