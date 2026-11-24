-- Le staging ne change pas le grain : autant de lignes que la source.
select s.n as lignes_source, t.n as lignes_staging
from (select count(*) as n from {{ source('fournisseur', 'offres_observations') }}) as s
cross join (select count(*) as n from {{ ref('stg_fournisseur__offres') }}) as t
where s.n <> t.n
