# NovaMarket – S1 / S2 / S3 : SQL relationnel, SQL avancé et benchmark

Ronan Dupas

## Prérequis
Docker et Docker Compose. Le client `psql` est fourni dans le conteneur.
Toutes les commandes se lancent depuis le dossier `novamarket/`.

## Lancer le projet

### S1 — Schéma, imports, indicateurs, anomalies
```bash
docker compose up -d --wait postgres
for f in sql/0[1-6]_*.sql; do docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < "$f"; done
```

### S2 / S3 — Catalogue, SQL avancé, benchmark
À lancer après S1 :
```bash
docker compose exec -T postgres mkdir -p /tmp/novamarket-s2
docker compose cp s2/donnees/. postgres:/tmp/novamarket-s2/
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < s3/generer.sql   # une seule fois
for f in sql/08_*.sql sql/09_*.sql sql/10_*.sql sql/11_*.sql sql/12_*.sql sql/13_*.sql; do docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < "$f"; done
```

Les scripts sont rejouables. L'ordre à respecter est `01 → 06`, puis `08 → 13`. Si vous relancez `01_schema.sql`, il faut aussi relancer `08` et la suite, car `01` recrée les tables métier. `s3/generer.sql` ne se lance qu'une fois : s'il est relancé, il annule tout, car le schéma `benchmark` existe déjà.

## Organisation
| Fichier | Rôle |
|---|---|
| `sql/01_schema.sql` | Schémas `reception`, `rejets`, `metier` et tables |
| `sql/02_reception.sql` | Import brut des 3 CSV et du NDJSON |
| `sql/03_integration.sql` | Contrôles, journal des rejets, intégration métier |
| `sql/04_controles.sql` | Reçu = intégré + rejeté |
| `sql/05_indicateurs.sql` | Indicateurs commerciaux |
| `sql/06_anomalies.sql` | Doublons, orphelins, multiplication, impact du statut |
| `sql/08_catalogue.sql` | Import et intégration du catalogue, clé étrangère vers les ventes |
| `sql/09_catalogue_controles.sql` | Comptages, doublons, couverture, cohérence des dates |
| `sql/10_analyses.sql` | Classements (RANK), évolution (LAG/LEAD), CTE |
| `sql/11_avance_A1.sql` | Segmentation NTILE(4), hiérarchie WITH RECURSIVE |
| `sql/12_benchmark_mesures.sql` | Mesures avant/après index (médiane de 3 essais) |
| `sql/13_benchmark_analyse.sql` | Index inefficace, jointure qui multiplie, estimations |
| `docs/resultats.txt` | Sorties de l'exécution S1 |
| `docs/resultats_s2.txt` | Sorties de l'exécution S2/S3 |

## Volumes
| Source | Reçues | Intégrées | Rejetées |
|---|---|---|---|
| customers | 180 | 180 | 0 |
| orders | 400 | 400 | 0 |
| order_items | 802 | 800 | 2 (1 doublon, 1 orphelin) |
| payments | 480 | 480 | 0 |
| categories | 10 | 10 | 0 |
| products | 25 | 24 | 1 (doublon du produit 3) |
| benchmark_sales | 10 000 000 | — | — |

## Indicateurs S1
- Commandes : 320 completed, 40 pending, 40 cancelled
- Clients sans commande : 30
- CA des lignes (completed) : 26 210,00 €
- Panier moyen : 81,91 € (dénominateur : 320 commandes terminées)
- Paiements : encaissé = montant des lignes pour toutes les commandes terminées

## Résultats S2
- Catalogue : les 24 produits vendus sont au catalogue, clé étrangère `order_items → products` ajoutée.
- Classement produits : ex æquo entre les produits 7 et 18 (715 €), traités avec RANK.
- Évolution : la dernière semaine (4 jours) et la première (6 jours) sont incomplètes ; le CA moyen par jour reste stable.
- Segmentation : 4 quartiles de 30 clients (population : clients avec au moins une commande terminée).
- Hiérarchie : 2 racines, 3 niveaux, aucun cycle ; somme des racines = CA total.

## Résultats S3 (benchmark)
- Index `benchmark_sales_store_idx` sur `store_id` : 66 MB, environ 3 s de construction.
- Filtre rare (`store_id = 42`, 100 lignes) : Seq Scan → Index Scan, environ 200 ms → moins de 1 ms.
- Filtre large (`store_id = 1`, 95 % des lignes) : l'index est ignoré, et le forcer est plus lent.
- Jointure ventes × campagnes : les ventes du magasin 42 sont comptées deux fois (2 campagnes).

## Choix principaux
- Réception brute avant intégration : aucune anomalie perdue, reçu = intégré + rejeté.
- Montants en centimes (integer) : calculs exacts.
- On agrège par commande avant de joindre lignes et paiements.
- CA = commandes `completed` uniquement.
- Benchmark : même requête avant/après, premier passage isolé, médiane de 3 essais.

## Limites
- 40 commandes annulées ont des paiements encaissés : à vérifier avec le métier.
- Le produit 6 a des ventes antérieures à sa date de mise en vente (15/09).
- Doublons : on garde la première occurrence.
- Les temps du benchmark dépendent du poste et du cache (table de 498 MB > shared_buffers).