-- Grain : 1 ligne = 1 offre observée à une date (offre_id, observe_le), comme la source.
select
    offer_id                      as offre_id,
    observed_on                   as observe_le,
    supplier_id                   as fournisseur_id,
    product_id                    as produit_id,
    price_cents                   as prix_cents,
    round(price_cents / 100.0, 2) as prix_eur,
    currency::text                as devise,
    available_units               as unites_disponibles,
    chargement_id
from {{ source('fournisseur', 'offres_observations') }}
