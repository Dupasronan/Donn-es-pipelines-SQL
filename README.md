# NovaMarket — Ingénierie des données et pipelines SQL

Ronan Dupas

| Séance | Contenu | Preuves |
|---|---|---|
| S1 | SQL relationnel : schéma, imports, indicateurs, anomalies | `novamarket/docs/Livret_S1_Preuves.docx` |
| S2 | SQL avancé : catalogue, fenêtres, CTE, benchmark et index | `novamarket/docs/Livret_S2_Preuves.docx` |
| S3 | Ingestion asynchrone d'une API fournisseur | `novamarket/docs/Livret_S3_Preuves.docx` |

Version rendue : tag Git `rendu-final`.

## Prérequis

- Docker et Docker Compose (le client `psql` est fourni dans le conteneur).
- Python 3.12 pour S3.
- Toutes les commandes se lancent depuis le dossier `novamarket/` (sous Windows : terminal Git Bash ou WSL).

## Organisation

```
novamarket/
├── compose.yaml            services postgres et fournisseur (API S3)
├── requirements-v3.txt     dépendances Python S3
├── REFERENCE_SQL.md        référence SQL du cours
├── SAUVEGARDE_SQL.md       sauvegarde et reprise de la base
├── s1/  s2/  s3/           sources fournies, non modifiées
├── sql/                    scripts SQL S1 et S2
├── ingestion/              collecteur S3 (code, contrat, données produites)
└── docs/                   livrets de preuves, schéma, sorties d'exécution
```

| Script | Séance | Rôle |
|---|---|---|
| `sql/01_schema.sql` | S1 | Schémas `reception`, `rejets`, `metier` et tables |
| `sql/02_reception.sql` | S1 | Import brut des 3 CSV et du NDJSON |
| `sql/03_integration.sql` | S1 | Contrôles, journal des rejets, intégration métier |
| `sql/04_controles.sql` | S1 | Reçu = intégré + rejeté |
| `sql/05_indicateurs.sql` | S1 | Indicateurs commerciaux |
| `sql/06_anomalies.sql` | S1 | Doublons, orphelins, multiplication des montants, impact du statut |
| `sql/07_catalogue.sql` | S2 | Import du catalogue, clé étrangère des ventes vers les produits |
| `sql/08_catalogue_controles.sql` | S2 | Comptages, doublons, couverture, cohérence des dates |
| `sql/09_analyses.sql` | S2 | Classements (RANK), évolution (LAG), CTE |
| `sql/10_benchmark_mesures.sql` | S2 | Mesures avant/après index |
| `sql/11_benchmark_analyse.sql` | S2 | Index inefficace, jointure qui multiplie les lignes |

## S1 — SQL relationnel

```bash
docker compose up -d --wait postgres
for f in sql/0[1-6]_*.sql; do echo "== $f"; docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < "$f"; done > docs/resultats_s1.txt 2>&1
```

| Source | Reçues | Intégrées | Rejetées |
|---|---|---|---|
| customers | 180 | 180 | 0 |
| orders | 400 | 400 | 0 |
| order_items | 802 | 800 | 2 (1 doublon, 1 commande inconnue) |
| payments | 480 | 480 | 0 |

- Commandes : 320 completed, 40 pending, 40 cancelled ; 30 clients sans commande.
- CA des lignes des commandes terminées : 26 210,00 € ; panier moyen : 81,91 € (320 commandes).
- Paiements encaissés = montant des lignes pour les 320 commandes terminées.

## S2 — SQL avancé et benchmark

À lancer après S1. Sous Git Bash, garder `MSYS_NO_PATHCONV=1` sur les deux commandes de copie.

```bash
MSYS_NO_PATHCONV=1 docker compose exec -T postgres mkdir -p /tmp/novamarket-s2
MSYS_NO_PATHCONV=1 docker compose cp s2/donnees/. postgres:/tmp/novamarket-s2/
docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < s3/generer.sql   # une seule fois
for f in sql/07_*.sql sql/08_*.sql sql/09_*.sql sql/10_*.sql sql/11_*.sql; do echo "== $f"; docker compose exec -T postgres psql -X -v ON_ERROR_STOP=1 -U atelier -d novamarket < "$f"; done > docs/resultats_s2.txt 2>&1
```

- Catalogue : 10 catégories ; 25 fiches produit reçues, 24 intégrées (doublon du produit 3). Les 24 produits vendus sont au catalogue.
- Incohérence : le produit 6 est vendu 6 fois avant sa date de mise en vente (15/09).
- Classement : produits 7 et 18 ex æquo (715 €), traités avec RANK ; 114 clients sur 120 partagent leur montant.
- Évolution : première semaine (6 jours) et dernière (4 jours, −45,9 %) incomplètes ; le CA moyen par jour reste stable.
- Benchmark (10 000 000 lignes, 498 MB) : index sur `store_id` de 66 MB construit en 12,4 s. Filtre rare : 803,55 ms → 0,22 ms (médiane). Filtre large (95 % des lignes) : index ignoré ; forcé, il est 1,4 fois plus lent.
- Jointure ventes × campagnes : les ventes du magasin 42 sont comptées deux fois.

## S3 — Ingestion asynchrone

```bash
py -3.12 -m venv .venv && source .venv/Scripts/activate   # Linux / WSL : python3.12 -m venv .venv && source .venv/bin/activate
python -m pip install -r requirements-v3.txt
docker compose up -d --build --wait fournisseur
python ingestion/tests/disponibilite.py
python -m unittest discover -s ingestion/tests -v
python ingestion/src/collecteur.py --scenario clean   --run clean-seq-v1 --concurrence 1
python ingestion/src/collecteur.py --scenario clean   --run clean-conc-v1
python ingestion/src/collecteur.py --scenario panne   --run panne-v1
python ingestion/src/collecteur.py --scenario atelier --run atelier-v1
```

Options : `--scenario clean|atelier|panne`, `--run` (nouveau nom à chaque essai), `--concurrence` (3 par défaut, 1 = séquentiel), `--tentatives` (4), `--timeout` (1 s).

| Fichier | Rôle |
|---|---|
| `ingestion/CONTRAT.md` | Contrat de l'API : pagination, champs, scénarios, classement des erreurs |
| `ingestion/src/collecteur.py` | Collecte paginée concurrente bornée, reprises, publication |
| `ingestion/src/validation.py` | Règles de validation et motifs de rejet |
| `ingestion/src/journalisation.py` | Journal JSONL et bilan |
| `ingestion/tests/test_validation.py` | Tests unitaires des règles de validation |
| `ingestion/data/raw/` · `valid/` · `rejected/` | Pages reçues · offres conformes · rejets motivés, par run |
| `ingestion/data/logs/` · `bilans/` | Journal et compteurs de chaque run |
| `ingestion/data/valid/offres.jsonl` | Dernier lot complet publié, entrée de S4 |

- Clean : 6 pages, 24 offres ; 0,73 s en séquentiel, 0,37 s avec 3 requêtes simultanées.
- Atelier : 24 offres vues, 20 valides, 4 rejetées ; 9 requêtes HTTP dont 3 reprises (429, JSON invalide, timeout).
- Panne : page 6 abandonnée après 4 essais, lot non publié, `offres.jsonl` inchangé.

## S4 — Chargement PostgreSQL et dbt

```bash
export NOVAMARKET_DSN='host=127.0.0.1 port=15432 dbname=novamarket user=atelier'
read -rs PGPASSWORD; export PGPASSWORD          # mot de passe jamais écrit dans un fichier
python transformation/chargement_postgres.py    # rejouable : un second passage n'insère rien
docker compose --profile transfo build dbt
read -rs DBT_ENV_SECRET_PASSWORD; export DBT_ENV_SECRET_PASSWORD; export DBT_DATABASE=novamarket
MSYS_NO_PATHCONV=1 docker compose --profile transfo run --rm --no-deps --user "$(id -u):$(id -g)" -w /projet \
  -e DBT_ENV_SECRET_PASSWORD -e DBT_DATABASE dbt dbt build --profiles-dir /work/profil
docker compose exec -T postgres psql -X -U atelier -d novamarket < transformation/verifications.sql
```

| Fichier | Rôle |
|---|---|
| `transformation/chargement_postgres.py` | Chargement transactionnel et idempotent des offres validées (schéma `fournisseur`) |
| `transformation/dbt/models/staging/` | Sources et 6 vues de staging |
| `transformation/dbt/models/intermediate/` | Offres courantes, ventes par produit |
| `transformation/dbt/models/marts/` | `mart_offres_par_produit` (1 ligne par produit) |
| `transformation/dbt/tests/` | Contrôles de volume, de clé et de non-multiplication |
| `transformation/verifications.sql` | Volumes par couche et contenu du mart |

- Chargement : 20 offres insérées, rejeu 0 insertion / 20 inchangées, échec simulé annulé (ROLLBACK).
- dbt build : 9 modèles, 39 tests, PASS=48. Mart : 24 produits, dont 4 sans offre (rejetées en S3).
- Limite : une seule date d'observation dans les données ; l'écart de prix est nul dans la simulation.

## Choix principaux

- Réception brute avant intégration : aucune anomalie perdue, reçu = intégré + rejeté.
- Montants en centimes (`integer`) : calculs exacts.
- Agrégation par commande avant de joindre deux tables de détail.
- CA = commandes `completed` uniquement.
- Benchmark : même requête avant/après, premier passage isolé, médiane des 3 essais suivants.
- Ingestion : concurrence et essais bornés ; un lot incomplet n'est jamais publié.

## Reprise

- Ordre des scripts : `01 → 06`, puis `07 → 11`. Relancer `01_schema.sql` impose de relancer `07` et la suite.
- `s3/generer.sql` ne se lance qu'une fois (il s'annule si le schéma `benchmark` existe déjà).
- Arrêt : `docker compose stop` (jamais `down -v`, qui supprime la base).

## Limites

- 40 commandes annulées ont des paiements encaissés : à vérifier avec le métier.
- Le produit 6 a des ventes antérieures à sa date de mise en vente.
- Doublons : la première occurrence est gardée.
- Les temps du benchmark dépendent du poste et du cache (table de 498 MB, `shared_buffers` de 128 MB).