"""Contrôles des offres fournisseurs et motifs de rejet.

Un HTTP 200 ne garantit pas une donnée correcte : chaque offre est contrôlée
(structure, types, règles métier, référence produit, doublons) avant d'être
acceptée. Une offre reçoit au plus un motif : le premier contrôle en échec.
"""
import csv
import re
from datetime import date
from pathlib import Path

# Contrat de données : champs conservés dans valid/offres.jsonl, dans cet ordre
CHAMPS_CONTRAT = ("offer_id", "supplier_id", "product_id", "price_cents",
                  "currency", "available_units", "observed_on")
MOTIF_FOURNISSEUR = re.compile(r"F\d{2}")
DEVISE = "EUR"


def charger_produits(chemin_csv: Path) -> set:
    """Référentiel produit : identifiants entiers du catalogue S2 (doublons de fiches ignorés)."""
    with open(chemin_csv, encoding="utf-8", newline="") as f:
        return {int(ligne["product_id"]) for ligne in csv.DictReader(f)}


def est_entier(valeur) -> bool:
    """Vrai entier JSON ; True/False sont des bool en Python et sont refusés."""
    return isinstance(valeur, int) and not isinstance(valeur, bool)


def est_date_iso(valeur) -> bool:
    if not isinstance(valeur, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", valeur):
        return False
    try:
        date.fromisoformat(valeur)
    except ValueError:
        return False
    return True


def controler_offre(offre, produits: set):
    """Retourne None si l'offre respecte le contrat, sinon le motif de rejet."""
    if not isinstance(offre, dict):
        return "objet_non_conforme"
    manquants = [c for c in CHAMPS_CONTRAT if offre.get(c) is None]
    if manquants:
        return "champ_manquant:" + ",".join(manquants)
    if not isinstance(offre["offer_id"], str) or not offre["offer_id"].strip():
        return "offer_id_invalide"
    if not isinstance(offre["supplier_id"], str) or not MOTIF_FOURNISSEUR.fullmatch(offre["supplier_id"]):
        return "supplier_id_invalide"
    if not est_entier(offre["product_id"]):
        return "product_id_non_entier"
    if not est_entier(offre["price_cents"]):
        return "prix_non_entier"
    if offre["price_cents"] < 0:
        return "prix_negatif"
    if offre["currency"] != DEVISE:
        return "devise_invalide"
    if not est_entier(offre["available_units"]):
        return "unites_non_entieres"
    if offre["available_units"] < 0:
        return "unites_negatives"
    if not est_date_iso(offre["observed_on"]):
        return "date_invalide"
    if offre["product_id"] not in produits:
        return "produit_inconnu"
    return None


def valider_lot(pages: dict, produits: set):
    """Contrôle toutes les offres d'un lot complet.

    pages : {numéro de page: liste d'offres brutes}. Les pages sont parcourues dans
    l'ordre de leur numéro (et non dans l'ordre d'arrivée, qui dépend de la
    concurrence) : le résultat est donc identique d'une exécution à l'autre.
    Pour un offer_id déjà accepté, la première occurrence est gardée et les
    suivantes sont rejetées avec le motif 'doublon_offer_id'.

    Retourne (valides, rejets).
    """
    valides, rejets, deja_vus = [], [], {}
    for page in sorted(pages):
        for position, offre in enumerate(pages[page], start=1):
            motif = controler_offre(offre, produits)
            if motif is None and offre["offer_id"] in deja_vus:
                premiere = deja_vus[offre["offer_id"]]
                motif = f"doublon_offer_id (déjà vu page {premiere[0]} position {premiere[1]})"
            if motif is None:
                deja_vus[offre["offer_id"]] = (page, position)
                valides.append({c: offre[c] for c in CHAMPS_CONTRAT})
            else:
                rejets.append({"page": page, "position": position, "motif": motif, "objet": offre})
    return valides, rejets
