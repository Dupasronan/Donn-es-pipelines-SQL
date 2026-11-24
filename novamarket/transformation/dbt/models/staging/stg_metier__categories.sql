-- Grain : 1 ligne = 1 catégorie (parent_id nul pour une racine).
select
    category_id        as categorie_id,
    category_name      as categorie_nom,
    parent_category_id as categorie_parent_id
from {{ source('metier', 'categories') }}
