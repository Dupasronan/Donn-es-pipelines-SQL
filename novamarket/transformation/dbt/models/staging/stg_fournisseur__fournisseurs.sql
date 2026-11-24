-- Grain : 1 ligne = 1 fournisseur.
select
    supplier_id   as fournisseur_id,
    supplier_name as fournisseur_nom
from {{ source('fournisseur', 'fournisseurs') }}
