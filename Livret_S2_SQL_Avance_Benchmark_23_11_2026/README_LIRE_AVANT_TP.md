# Livraison S2 — SQL avancé, optimisation et benchmark

**Lundi 23 novembre 2026 — 13h à 16h — 2 heures de TP**

## Intégration à votre travail S1 (important)

1. Conservez **votre dossier de travail S1 et son volume PostgreSQL**. Ne le supprimez pas, ne détruisez pas le volume Docker.
2. Depuis le ZIP de S2, copiez **`s2/`, `s3/`, `REFERENCE_SQL.md` et `SAUVEGARDE_SQL.md`** dans **la racine de votre dossier de travail existant**, au même niveau que `compose.yaml` et `s1/`. Le fichier `REFERENCE_SQL.md` remplace sa version précédente (référence cumulative mise à jour).
3. Le livret Word et les consignes d'évaluation peuvent rester à part ; ce sont les documents à lire et à rendre, pas des dossiers d'exécution Docker.

L'arborescence obtenue est :

```text
novamarket/                    ← votre dossier de travail existant (nom local libre)
├── compose.yaml               ← conserver celui utilisé depuis S1
├── s1/                        ← préserver fichiers et productions du groupe
├── s2/
│   ├── README.md
│   ├── exemple.sql
│   └── donnees/ (categories.csv, products.csv)
├── s3/
│   ├── README.md
│   ├── generer.sql
│   └── exemple.sql
├── REFERENCE_SQL.md           ← version cumulative
└── SAUVEGARDE_SQL.md
```

## Démarrage et missions

Depuis la racine du dossier contenant `compose.yaml` :

```bash
docker compose up -d --wait postgres
docker compose ps
```

- **Catalogue** : lire `s2/README.md` puis intégrer les catégories et produits à votre base S1.
- **SQL avancé** : réaliser les analyses de fenêtres et CTE du livret.
- **Benchmark** : lire `s3/README.md`, exécuter `s3/generer.sql` selon les instructions, puis réaliser vos mesures et interprétations. Le jeu `benchmark` est indépendant des ventes NovaMarket.
- **Dépôt** : consignes de l'évaluation collective n°1 dans le document joint. Aucune restitution orale.

**Attention :** le `compose.yaml` cumulatif peut mentionner dbt et Metabase (profils optionnels), mais **vous ne démarrez que `postgres` aujourd'hui**. La génération de 10 millions de lignes exige assez d'espace disque et peut prendre plus de temps selon les postes. En cas de difficulté, signaler le problème au formateur sans supprimer la base S1.

## Contenu du ZIP

- `S2_Livret_TP_SQL_Benchmark_V3.docx` : missions et preuves attendues ;
- `Evaluation_Collective_1_Consignes_Bareme.docx` : consignes de rendu ;
- `s2/` et `s3/` : données et scripts étudiants, exemples indépendants du projet métier ;
- `REFERENCE_SQL.md`, `SAUVEGARDE_SQL.md` : documentation cumulative et sauvegarde.

**Aucun corrigé formateur ni dump de benchmark n'est inclus.**
