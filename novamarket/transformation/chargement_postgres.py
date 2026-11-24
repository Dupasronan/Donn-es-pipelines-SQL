"""Chargeur S4 : offres fournisseurs validées (JSONL S3) -> PostgreSQL.

Grain : une observation = une offre (offer_id) à une date (observed_on).
Clé   : (offer_id, observed_on), compatible avec plusieurs dates pour une même offre.

Déroulement :
1. lire le JSONL et contrôler chaque ligne (types, date, devise, unités,
   référence produit S2, référence fournisseur, doublon de clé dans le lot) ;
2. dans UNE transaction : enregistrer le chargement, insérer ou mettre à jour
   les observations (ON CONFLICT), tracer les rejets ;
3. COMMIT si tout s'est bien passé, sinon ROLLBACK : aucune écriture partielle.
Rejouer le même lot n'insère rien : les lignes identiques sont comptées « inchangées ».

Connexion : variable NOVAMARKET_DSN (sans mot de passe), mot de passe via PGPASSWORD
ou PGPASSFILE. Exemples (depuis novamarket/, venv activé) :
    python transformation/chargement_postgres.py
    python transformation/chargement_postgres.py --fichier transformation/secours/offres.jsonl
    python transformation/chargement_postgres.py --simuler-echec
"""
import argparse
import hashlib
import json
import os
import re
import sys
import time
from datetime import date, datetime
from pathlib import Path

import psycopg
from psycopg.types.json import Jsonb

RACINE = Path(__file__).resolve().parents[1]          # dossier novamarket/
FICHIER_S3 = RACINE / "ingestion" / "data" / "valid" / "offres.jsonl"
FICHIER_SECOURS = RACINE / "transformation" / "secours" / "offres.jsonl"
DOSSIER_BILANS = RACINE / "transformation" / "bilans"

CHAMPS = ("offer_id", "supplier_id", "product_id", "price_cents",
          "currency", "available_units", "observed_on")
FOURNISSEURS = (("F01", "Fournisseur 01"), ("F02", "Fournisseur 02"), ("F03", "Fournisseur 03"))

DDL = """
CREATE SCHEMA IF NOT EXISTS fournisseur;

CREATE TABLE IF NOT EXISTS fournisseur.fournisseurs (
    supplier_id   text PRIMARY KEY CHECK (supplier_id ~ '^F[0-9]{2}$'),
    supplier_name text NOT NULL);

CREATE TABLE IF NOT EXISTS fournisseur.chargements (
    chargement_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    fichier          text        NOT NULL,
    empreinte_sha256 text        NOT NULL,
    lignes_lues      integer     NOT NULL,
    inserees         integer     NOT NULL,
    mises_a_jour     integer     NOT NULL,
    inchangees       integer     NOT NULL,
    rejetees         integer     NOT NULL,
    charge_le        timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS fournisseur.offres_observations (
    offer_id        text    NOT NULL,
    observed_on     date    NOT NULL,
    supplier_id     text    NOT NULL REFERENCES fournisseur.fournisseurs (supplier_id),
    product_id      integer NOT NULL REFERENCES metier.products (product_id),
    price_cents     integer NOT NULL CHECK (price_cents >= 0),
    currency        char(3) NOT NULL CHECK (currency = 'EUR'),
    available_units integer NOT NULL CHECK (available_units >= 0),
    chargement_id   bigint  NOT NULL REFERENCES fournisseur.chargements (chargement_id),
    PRIMARY KEY (offer_id, observed_on));

CREATE TABLE IF NOT EXISTS fournisseur.rejets_chargement (
    chargement_id bigint  NOT NULL REFERENCES fournisseur.chargements (chargement_id),
    num_ligne     integer NOT NULL,
    motif         text    NOT NULL,
    ligne_brute   jsonb   NOT NULL,
    PRIMARY KEY (chargement_id, num_ligne));
"""

# Insertion ou mise à jour ; une ligne identique n'est pas réécrite (WHERE ... IS DISTINCT FROM).
# xmax = 0 signifie que la ligne vient d'être insérée, sinon elle a été mise à jour.
UPSERT = """
INSERT INTO fournisseur.offres_observations
    (offer_id, observed_on, supplier_id, product_id, price_cents, currency, available_units, chargement_id)
VALUES (%s, %s, %s, %s, %s, %s, %s, %s)
ON CONFLICT (offer_id, observed_on) DO UPDATE SET
    supplier_id = excluded.supplier_id, product_id = excluded.product_id,
    price_cents = excluded.price_cents, currency = excluded.currency,
    available_units = excluded.available_units, chargement_id = excluded.chargement_id
WHERE (fournisseur.offres_observations.supplier_id, fournisseur.offres_observations.product_id,
       fournisseur.offres_observations.price_cents, fournisseur.offres_observations.currency,
       fournisseur.offres_observations.available_units)
   IS DISTINCT FROM
      (excluded.supplier_id, excluded.product_id, excluded.price_cents, excluded.currency,
       excluded.available_units)
RETURNING (xmax = 0) AS inseree
"""


def est_entier(valeur):
    return isinstance(valeur, int) and not isinstance(valeur, bool)


def controler(objet, produits, fournisseurs):
    """Retourne (observation typée, None) si la ligne est conforme, sinon (None, motif)."""
    if not isinstance(objet, dict):
        return None, "objet_non_conforme"
    manquants = [c for c in CHAMPS if objet.get(c) is None]
    if manquants:
        return None, "champ_manquant:" + ",".join(manquants)
    if not isinstance(objet["offer_id"], str) or not objet["offer_id"].strip():
        return None, "offer_id_invalide"
    if not isinstance(objet["supplier_id"], str) or not re.fullmatch(r"F\d{2}", objet["supplier_id"]):
        return None, "supplier_id_invalide"
    for champ in ("product_id", "price_cents", "available_units"):
        if not est_entier(objet[champ]):
            return None, f"{champ}_non_entier"
        if objet[champ] < 0:
            return None, f"{champ}_negatif"
    if objet["currency"] != "EUR":
        return None, "devise_invalide"
    try:
        observe_le = date.fromisoformat(objet["observed_on"])
    except (TypeError, ValueError):
        return None, "date_invalide"
    if objet["supplier_id"] not in fournisseurs:
        return None, "fournisseur_inconnu"
    if objet["product_id"] not in produits:
        return None, "produit_inconnu"
    return (objet["offer_id"], observe_le, objet["supplier_id"], objet["product_id"],
            objet["price_cents"], objet["currency"], objet["available_units"]), None


def lire_lot(fichier, produits, fournisseurs):
    """Lit le JSONL. Retourne (observations valides, rejets [(n° ligne, motif, brut)], lignes lues)."""
    valides, rejets, cles = [], [], {}
    with open(fichier, encoding="utf-8") as f:
        lignes = [l for l in f.read().splitlines() if l.strip()]
    for numero, texte in enumerate(lignes, start=1):
        try:
            objet = json.loads(texte)
        except json.JSONDecodeError:
            rejets.append((numero, "json_invalide", {"texte": texte}))
            continue
        observation, motif = controler(objet, produits, fournisseurs)
        if observation and observation[:2] in cles:
            motif = f"doublon_cle (ligne {cles[observation[:2]]})"
        if motif:
            rejets.append((numero, motif, objet if isinstance(objet, dict) else {"valeur": objet}))
        else:
            cles[observation[:2]] = numero
            valides.append(observation)
    return valides, rejets, len(lignes)


def charger(args):
    dsn = os.environ.get("NOVAMARKET_DSN")
    if not dsn:
        sys.exit("NOVAMARKET_DSN n'est pas défini (ex. 'host=127.0.0.1 port=15432 dbname=novamarket user=atelier').")
    fichier = args.fichier
    if not fichier.exists():
        if args.fichier == FICHIER_S3 and FICHIER_SECOURS.exists():
            print(f"{fichier} absent : utilisation de l'entrée de secours {FICHIER_SECOURS}")
            fichier = FICHIER_SECOURS
        else:
            sys.exit(f"Fichier introuvable : {fichier}")
    empreinte = hashlib.sha256(fichier.read_bytes()).hexdigest()
    nom = str(fichier.relative_to(RACINE)) if fichier.is_relative_to(RACINE) else str(fichier)
    bilan = {"fichier": nom, "empreinte_sha256": empreinte, "debut": datetime.now().isoformat(timespec="seconds"),
             "statut": "en_cours", "lignes_lues": 0, "inserees": 0, "mises_a_jour": 0,
             "inchangees": 0, "rejetees": 0, "chargement_id": None, "total_en_base": None}
    debut = time.perf_counter()

    with psycopg.connect(dsn, connect_timeout=5) as conn:   # sortie du bloc : COMMIT, ou ROLLBACK si exception
        try:
            with conn.transaction():
                conn.execute(DDL)
                with conn.cursor() as cur:
                    cur.executemany("INSERT INTO fournisseur.fournisseurs VALUES (%s, %s) ON CONFLICT DO NOTHING",
                                    FOURNISSEURS)
                produits = {r[0] for r in conn.execute("SELECT product_id FROM metier.products")}
                fournisseurs = {r[0] for r in conn.execute("SELECT supplier_id FROM fournisseur.fournisseurs")}
                valides, rejets, lues = lire_lot(fichier, produits, fournisseurs)
                bilan["lignes_lues"], bilan["rejetees"] = lues, len(rejets)
                bilan["rejets"] = [{"ligne": n, "motif": m} for n, m, _ in rejets]

                chargement_id = conn.execute(
                    """INSERT INTO fournisseur.chargements
                       (fichier, empreinte_sha256, lignes_lues, inserees, mises_a_jour, inchangees, rejetees)
                       VALUES (%s, %s, %s, 0, 0, 0, %s) RETURNING chargement_id""",
                    (nom, empreinte, lues, len(rejets))).fetchone()[0]
                for obs in valides:
                    resultat = conn.execute(UPSERT, (*obs, chargement_id)).fetchone()
                    if resultat is None:
                        bilan["inchangees"] += 1
                    elif resultat[0]:
                        bilan["inserees"] += 1
                    else:
                        bilan["mises_a_jour"] += 1
                for numero, motif, brut in rejets:
                    conn.execute("INSERT INTO fournisseur.rejets_chargement VALUES (%s, %s, %s, %s)",
                                 (chargement_id, numero, motif, Jsonb(brut)))
                conn.execute("""UPDATE fournisseur.chargements
                                SET inserees = %s, mises_a_jour = %s, inchangees = %s WHERE chargement_id = %s""",
                             (bilan["inserees"], bilan["mises_a_jour"], bilan["inchangees"], chargement_id))
                if args.simuler_echec:
                    raise RuntimeError("échec simulé après l'écriture du lot (--simuler-echec)")
            bilan["chargement_id"], bilan["statut"] = chargement_id, "valide"
        except Exception as e:                                # la transaction a été annulée
            bilan["statut"], bilan["erreur"] = "annule", str(e)
        bilan["total_en_base"] = conn.execute("SELECT count(*) FROM fournisseur.offres_observations").fetchone()[0] \
            if conn.execute("SELECT to_regclass('fournisseur.offres_observations')").fetchone()[0] else 0

    bilan["duree_s"] = round(time.perf_counter() - debut, 3)
    DOSSIER_BILANS.mkdir(parents=True, exist_ok=True)
    suffixe = f"lot{bilan['chargement_id']}" if bilan["chargement_id"] else "annule"
    chemin = DOSSIER_BILANS / f"chargement-{datetime.now():%Y%m%d-%H%M%S}-{suffixe}.json"
    chemin.write_text(json.dumps(bilan, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    afficher(bilan, chemin)
    return 0 if bilan["statut"] == "valide" else 1


def afficher(b, chemin):
    print("\n===== BILAN DE CHARGEMENT =====")
    print(f"fichier          : {b['fichier']}")
    print(f"statut           : {b['statut']}" + (f" — {b['erreur']} (ROLLBACK : rien n'est écrit)" if b.get("erreur") else ""))
    print(f"lignes lues      : {b['lignes_lues']}")
    print(f"insérées         : {b['inserees']}")
    print(f"mises à jour     : {b['mises_a_jour']}")
    print(f"inchangées       : {b['inchangees']} (déjà présentes, ignorées)")
    print(f"rejetées         : {b['rejetees']}")
    for r in b.get("rejets", []):
        print(f"   ligne {r['ligne']:>3} : {r['motif']}")
    print(f"total en base    : {b['total_en_base']} observations")
    print(f"durée            : {b['duree_s']} s")
    print(f"bilan            : {chemin.relative_to(RACINE) if chemin.is_relative_to(RACINE) else chemin}")


def main(argv=None):
    p = argparse.ArgumentParser(description="Charge les offres validées de S3 dans PostgreSQL.")
    p.add_argument("--fichier", type=Path, default=FICHIER_S3, help="JSONL d'offres validées")
    p.add_argument("--simuler-echec", action="store_true",
                   help="provoque une erreur en fin de transaction pour prouver le ROLLBACK")
    args = p.parse_args(argv)
    if not args.fichier.is_absolute():
        args.fichier = (Path.cwd() / args.fichier).resolve()
    return charger(args)


if __name__ == "__main__":
    sys.exit(main())
