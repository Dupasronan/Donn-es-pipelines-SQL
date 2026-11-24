-- Clé de grain du staging : (offre_id, observe_le) unique.
select offre_id, observe_le, count(*) as occurrences
from {{ ref('stg_fournisseur__offres') }}
group by offre_id, observe_le
having count(*) > 1
