# Contrat de l'API fournisseur (S3 · M1)

## Transport

| Élément | Contrat observé |
|---|---|
| URL de base | `http://127.0.0.1:18080` (port réglable par `NOVAMARKET_API_PORT`) |
| `GET /health` | `200` et `{"status": "ok"}` |
| `GET /offers` | paramètres `page` (1 à 6), `scenario` (`clean`, `atelier`, `panne`), `run` (lettres, chiffres, `-`, `_`, 64 caractères maximum) |
| Paramètre invalide | `400` et `{"error": "parametres"}` : erreur permanente, on ne réessaie pas |
| Format | JSON UTF-8, `Content-Type: application/json` |

## Pagination et condition d'arrêt

- 6 pages de 4 offres, soit 24 offres attendues.
- Chaque réponse contient `page`, `total_pages`, `next_page` et `items`.
- `next_page` vaut `page + 1`, puis `null` sur la dernière page.
- **Condition d'arrêt :** le collecteur lit la page 1, lit `total_pages`, puis demande les pages 2 à `total_pages` en concurrence. La collecte est complète seulement si les `total_pages` pages ont été reçues et si chacune est cohérente : `page` égale à la page demandée, `next_page` cohérent, `items` est une liste.

## Données : une offre

| Champ | Type | Règle |
|---|---|---|
| `offer_id` | texte | **Clé métier**, unique dans un lot |
| `supplier_id` | texte | `F` suivi de 2 chiffres (F01, F02, F03) |
| `product_id` | entier | Doit exister dans le catalogue S2 (`s2/donnees/products.csv`) |
| `price_cents` | entier ≥ 0 | Prix en centimes d'euro |
| `currency` | texte | Toujours `EUR` |
| `available_units` | entier ≥ 0 | Unités disponibles |
| `observed_on` | texte | Date ISO `AAAA-MM-JJ` |

## Exemple de réponse (scénario `clean`, page 1, 2 offres sur 4 ; données fictives)

```json
{
  "page": 1,
  "total_pages": 6,
  "next_page": 2,
  "items": [
    {"offer_id": "O001", "supplier_id": "F01", "product_id": 1, "price_cents": 625,
     "currency": "EUR", "available_units": 2, "observed_on": "2026-11-24"},
    {"offer_id": "O002", "supplier_id": "F02", "product_id": 2, "price_cents": 750,
     "currency": "EUR", "available_units": 4, "observed_on": "2026-11-24"}
  ]
}
```

## Comparaison des scénarios (un HTTP 200 ne garantit pas une donnée correcte)

| Scénario | Incidents de transport (1er essai d'un `run`) | Anomalies de données |
|---|---|---|
| `clean` | Aucun | Aucune : 24 offres conformes |
| `atelier` | Page 2 : `429` avec `Retry-After: 1`. Page 3 : `200` mais JSON invalide. Page 4 : réponse en plus de 1,5 s (timeout) | Page 2 : `supplier_id` absent. Page 3 : `price_cents = "inconnu"`. Page 5 : `product_id = 9999` (inconnu). Page 6 : doublon de `O001` |
| `panne` | Page 6 : `503` à chaque essai (erreur permanente) | Le lot est incomplet : rien n'est publié |

Les incidents de transport ne se produisent qu'au **premier essai** d'une page pour un `run` donné. Il faut un nouveau `run` pour les reproduire.

## Classement des erreurs dans le collecteur

| Catégorie | Cas | Traitement |
|---|---|---|
| Transitoire | `429`, `500`, `502`, `503`, `504`, timeout, erreur de connexion, JSON invalide, enveloppe incohérente | Reprise bornée (4 essais) ; attente = `Retry-After` s'il est fourni, sinon 0,3 s, 0,6 s, 1,2 s… (5 s maximum) |
| Permanente | autre statut que `200` (ex. `400`, `404`) | Page abandonnée immédiatement |
| Donnée invalide | `200` mais offre non conforme | Offre écrite dans `rejected/` avec page, position, motif et objet brut |
