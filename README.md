# NovaMarket – S1 : SQL relationnel et premiers indicateurs

Ronan Dupas

## Prérequis
Docker et Docker Compose. Le client `psql` est fourni dans le conteneur.

## Lancer le projet
Depuis le dossier `novamarket/` :

```bash
docker compose up -d --wait postgres
for f in sql/0[1-6]_*.sql; do docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < "$f"; done
```

Les scripts sont rejouables : ils recréent tout à chaque exécution.

## Organisation
| Fichier | Rôle |
|---|---|
| `sql/01_schema.sql` | Schémas `reception`, `rejets`, `metier` et tables |
| `sql/02_reception.sql` | Import brut des 3 CSV et du NDJSON |
| `sql/03_integration.sql` | Contrôles, journal des rejets, intégration métier |
| `sql/04_controles.sql` | Reçu = intégré + rejeté |
| `sql/05_indicateurs.sql` | Indicateurs commerciaux |
| `sql/06_anomalies.sql` | Doublons, orphelins, multiplication, impact du statut |

## Volumes
| Source | Reçues | Intégrées | Rejetées |
|---|---|---|---|
| customers | 180 | 180 | 0 |
| orders | 400 | 400 | 0 |
| order_items | 802 | 800 | 2 (1 doublon, 1 orphelin) |
| payments | 480 | 480 | 0 |

## Indicateurs
- Commandes : 320 completed, 40 pending, 40 cancelled
- Clients sans commande : 30
- CA des lignes (completed) : 26 210,00 €
- Panier moyen : 81,91 € (dénominateur : 320 commandes terminées)
- Paiements : encaissé = montant des lignes pour toutes les commandes terminées

## Choix principaux
- Réception brute avant intégration : aucune anomalie perdue, reçu = intégré + rejeté.
- Montants en centimes (integer) : calculs exacts.
- On agrège par commande avant de joindre lignes et paiements.
- CA = commandes `completed` uniquement.

## Limites
- Catalogue (products, categories) non intégré : hors périmètre S1.
- 40 commandes annulées ont des paiements encaissés : à vérifier avec le métier.
- Doublons : on garde la première occurrence.