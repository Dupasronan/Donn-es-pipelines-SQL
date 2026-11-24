"""Collecteur asynchrone des offres fournisseurs NovaMarket (S3).

Étapes :
1. lire la page 1 pour connaître total_pages (condition d'arrêt du contrat) ;
2. lire les pages 2..N en concurrence bornée (asyncio.Semaphore) ;
3. reprendre les erreurs transitoires (429, 5xx, timeout, JSON invalide) avec un
   nombre d'essais borné, en respectant Retry-After ;
4. si toutes les pages sont reçues : valider, écrire raw / valid / rejected et
   publier valid/offres.jsonl ; sinon : écrire raw et le bilan d'échec, sans
   publier de lot partiel.

Exemples (depuis novamarket/, venv activé) :
    python ingestion/src/collecteur.py --scenario clean
    python ingestion/src/collecteur.py --scenario atelier --run atelier-essai01
    python ingestion/src/collecteur.py --scenario clean --concurrence 1   # séquentiel
    python ingestion/src/collecteur.py --scenario panne
"""
import argparse
import asyncio
import json
import os
import sys
import time
from datetime import datetime
from pathlib import Path

import aiohttp

sys.path.insert(0, str(Path(__file__).resolve().parent))
from journalisation import Bilan, configurer_journal, ecrire_json, ecrire_jsonl  # noqa: E402
from validation import charger_produits, valider_lot  # noqa: E402

RACINE = Path(__file__).resolve().parents[2]          # dossier novamarket/
DONNEES = RACINE / "ingestion" / "data"
CATALOGUE = RACINE / "s2" / "donnees" / "products.csv"
STATUTS_TRANSITOIRES = {429, 500, 502, 503, 504}


class ErreurTransitoire(Exception):
    """Erreur qui peut disparaître si l'on réessaie."""

    def __init__(self, motif, statut=None, attente=None):
        super().__init__(motif)
        self.motif, self.statut, self.attente = motif, statut, attente


class ErreurPermanente(Exception):
    """Erreur qui ne disparaîtra pas en réessayant (ex. HTTP 400, 404)."""

    def __init__(self, motif, statut=None):
        super().__init__(motif)
        self.motif, self.statut = motif, statut


class PageEnEchec(Exception):
    """Page abandonnée après échec permanent ou épuisement des essais."""

    def __init__(self, page, motif, essais):
        super().__init__(f"page {page} : {motif} après {essais} essai(s)")
        self.page, self.motif, self.essais = page, motif, essais


def lire_retry_after(valeur, maximum):
    """Retry-After en secondes (entier) ; None si absent ou illisible. Borné par maximum."""
    try:
        return min(max(float(valeur), 0.0), maximum)
    except (TypeError, ValueError):
        return None


def verifier_enveloppe(donnees, page):
    """Contrat de transport : la réponse doit être la page demandée avec une liste items."""
    if not isinstance(donnees, dict) or not isinstance(donnees.get("items"), list):
        raise ErreurTransitoire("enveloppe_invalide")
    if donnees.get("page") != page or not isinstance(donnees.get("total_pages"), int):
        raise ErreurTransitoire("enveloppe_invalide")
    attendu = page + 1 if page < donnees["total_pages"] else None
    if donnees.get("next_page") != attendu:
        raise ErreurTransitoire("pagination_incoherente")


async def lire_page(session, limite, args, page, bilan, log):
    """Lit une page avec reprises bornées. Le sémaphore n'est tenu que pendant l'appel HTTP :
    une page en attente de reprise ne bloque pas les autres."""
    params = {"page": page, "scenario": args.scenario, "run": args.run}
    for essai in range(1, args.tentatives + 1):
        debut = time.perf_counter()
        attente = None
        try:
            async with limite:
                bilan.requetes_http += 1
                async with session.get(f"{args.url}/offers", params=params,
                                       timeout=aiohttp.ClientTimeout(total=args.timeout)) as reponse:
                    corps = await reponse.text()
                    if reponse.status in STATUTS_TRANSITOIRES:
                        raise ErreurTransitoire(f"http_{reponse.status}", reponse.status,
                                                lire_retry_after(reponse.headers.get("Retry-After"), args.attente_max))
                    if reponse.status != 200:
                        raise ErreurPermanente(f"http_{reponse.status}", reponse.status)
            try:
                donnees = json.loads(corps)
            except json.JSONDecodeError:
                raise ErreurTransitoire("json_invalide", 200) from None
            verifier_enveloppe(donnees, page)
            duree = round(time.perf_counter() - debut, 3)
            bilan.essais_par_page[str(page)] = essai
            log.info("page_recue", extra={"page": page, "essai": essai, "statut_http": 200,
                                          "lignes": len(donnees["items"]), "duree_s": duree})
            return {"run": args.run, "scenario": args.scenario, "page": page, "essais": essai,
                    "recu_le": datetime.now().isoformat(timespec="seconds"), "reponse": donnees}
        except ErreurPermanente as e:
            bilan.essais_par_page[str(page)] = essai
            log.error("page_abandonnee", extra={"page": page, "essai": essai, "statut_http": e.statut, "motif": e.motif})
            raise PageEnEchec(page, e.motif, essai) from None
        except ErreurTransitoire as e:
            motif, statut, attente = e.motif, e.statut, e.attente
        except TimeoutError:
            motif, statut = "timeout", None
        except aiohttp.ClientError as e:
            motif, statut = f"connexion:{type(e).__name__}", None

        if essai == args.tentatives:
            bilan.essais_par_page[str(page)] = essai
            log.error("page_abandonnee", extra={"page": page, "essai": essai, "statut_http": statut,
                                                "motif": f"{motif} (essais épuisés)"})
            raise PageEnEchec(page, motif, essai)
        if attente is None:                                   # backoff exponentiel borné
            attente = min(args.backoff * 2 ** (essai - 1), args.attente_max)
        bilan.noter_reprise(motif)
        log.warning("reprise", extra={"page": page, "essai": essai, "statut_http": statut,
                                      "motif": motif, "attente_s": attente})
        await asyncio.sleep(attente)                          # attente non bloquante


async def collecter(args, bilan, log):
    """Retourne (pages reçues {page: enregistrement brut}, liste des PageEnEchec)."""
    limite = asyncio.Semaphore(args.concurrence)
    connecteur = aiohttp.TCPConnector(limit=args.concurrence)
    recues, echecs = {}, []
    async with aiohttp.ClientSession(connector=connecteur) as session:
        try:
            premiere = await lire_page(session, limite, args, 1, bilan, log)
        except PageEnEchec as e:
            return recues, [e]
        recues[1] = premiere
        total = premiere["reponse"]["total_pages"]
        bilan.pages_attendues = total
        resultats = await asyncio.gather(
            *(lire_page(session, limite, args, p, bilan, log) for p in range(2, total + 1)),
            return_exceptions=True)
        for page, resultat in zip(range(2, total + 1), resultats):
            if isinstance(resultat, PageEnEchec):
                echecs.append(resultat)
            elif isinstance(resultat, BaseException):
                raise resultat
            else:
                recues[page] = resultat
    return recues, echecs


def analyser_arguments(argv=None):
    p = argparse.ArgumentParser(description="Collecte asynchrone des offres fournisseurs NovaMarket.")
    p.add_argument("--scenario", choices=["clean", "atelier", "panne"], default="atelier")
    p.add_argument("--run", help="identifiant de l'essai (lettres, chiffres, - et _) ; par défaut scénario + horodatage")
    p.add_argument("--concurrence", type=int, default=3, help="requêtes HTTP simultanées maximum (1 = séquentiel)")
    p.add_argument("--tentatives", type=int, default=4, help="essais maximum par page")
    p.add_argument("--timeout", type=float, default=1.0, help="délai maximum d'une requête, en secondes")
    p.add_argument("--backoff", type=float, default=0.3, help="première attente avant reprise, en secondes")
    p.add_argument("--attente-max", type=float, default=5.0, help="attente maximale entre deux essais")
    p.add_argument("--url", default=f"http://127.0.0.1:{int(os.environ.get('NOVAMARKET_API_PORT', '18080'))}")
    p.add_argument("--catalogue", type=Path, default=CATALOGUE)
    p.add_argument("--sortie", type=Path, default=DONNEES)
    args = p.parse_args(argv)
    args.run = args.run or f"{args.scenario}-{datetime.now():%Y%m%d-%H%M%S}"
    if not (1 <= args.concurrence <= 10 and 1 <= args.tentatives <= 10):
        p.error("--concurrence et --tentatives doivent être compris entre 1 et 10")
    return args


def main(argv=None):
    args = analyser_arguments(argv)
    sortie = args.sortie
    fichier_raw = sortie / "raw" / f"{args.run}.jsonl"
    if fichier_raw.exists():
        sys.exit(f"Le run '{args.run}' existe déjà ({fichier_raw}). Choisir un nouveau --run.")
    log = configurer_journal(sortie / "logs" / f"{args.run}.jsonl")
    produits = charger_produits(args.catalogue)
    bilan = Bilan(run=args.run, scenario=args.scenario, concurrence=args.concurrence,
                  tentatives_max=args.tentatives, timeout_s=args.timeout)
    log.info("debut_collecte", extra={"run": args.run})

    debut = time.perf_counter()
    recues, echecs = asyncio.run(collecter(args, bilan, log))
    bilan.duree_s = round(time.perf_counter() - debut, 3)

    # raw : toujours écrit, même en échec (trace de ce qui a été reçu)
    bilan.pages_recues = len(recues)
    ecrire_jsonl(fichier_raw, (recues[p] for p in sorted(recues)))
    bilan.fichiers["raw"] = str(fichier_raw.relative_to(RACINE)) if fichier_raw.is_relative_to(RACINE) else str(fichier_raw)

    complet = not echecs and bilan.pages_attendues > 0 and len(recues) == bilan.pages_attendues
    if complet:
        pages = {p: recues[p]["reponse"]["items"] for p in recues}
        valides, rejets = valider_lot(pages, produits)
        bilan.lignes_examinees = sum(len(items) for items in pages.values())
        bilan.lignes_valides, bilan.lignes_rejetees = len(valides), len(rejets)
        for r in rejets:
            bilan.noter_rejet(r["motif"].split(" ")[0])
            log.warning("offre_rejetee", extra={"page": r["page"], "position": r["position"], "motif": r["motif"],
                                                "offer_id": (r["objet"] or {}).get("offer_id") if isinstance(r["objet"], dict) else None})
        f_rejets = sortie / "rejected" / f"{args.run}.jsonl"
        f_valides_run = sortie / "valid" / f"{args.run}.jsonl"
        f_publie = sortie / "valid" / "offres.jsonl"
        ecrire_jsonl(f_rejets, ({"run": args.run, **r} for r in rejets))
        ecrire_jsonl(f_valides_run, valides)
        ecrire_jsonl(f_publie, valides)          # publication atomique du dernier lot complet
        bilan.statut, bilan.lot_publie = "complet", True
        for nom, chemin in (("rejected", f_rejets), ("valid_run", f_valides_run), ("valid_publie", f_publie)):
            bilan.fichiers[nom] = str(chemin.relative_to(RACINE)) if chemin.is_relative_to(RACINE) else str(chemin)
    else:
        bilan.statut = "echec"
        bilan.pages_en_echec = [{"page": e.page, "motif": e.motif, "essais": e.essais} for e in echecs]
        log.error("lot_non_publie", extra={"motif": "lot incomplet : valid/offres.jsonl n'est pas modifié"})

    fichier_bilan = sortie / "bilans" / f"{args.run}.json"
    ecrire_json(fichier_bilan, bilan.vers_dict())
    log.info("fin_collecte", extra={"run": args.run, "duree_s": bilan.duree_s})
    afficher_bilan(bilan, fichier_bilan)
    return 0 if complet else 1


def afficher_bilan(b, fichier):
    print("\n===== BILAN DE COLLECTE =====")
    print(f"run                : {b.run} (scénario {b.scenario})")
    print(f"statut             : {b.statut} — lot publié : {'oui' if b.lot_publie else 'non'}")
    print(f"pages reçues       : {b.pages_recues} / {b.pages_attendues or '?'}")
    print(f"requêtes HTTP      : {b.requetes_http} (reprises : {b.reprises} {b.reprises_par_motif})")
    print(f"lignes examinées   : {b.lignes_examinees}")
    print(f"lignes valides     : {b.lignes_valides}")
    print(f"lignes rejetées    : {b.lignes_rejetees} {b.rejets_par_motif}")
    if b.pages_en_echec:
        print(f"pages en échec     : {b.pages_en_echec}")
    print(f"concurrence        : {b.concurrence} — durée : {b.duree_s} s")
    print(f"bilan détaillé     : {fichier.relative_to(RACINE) if fichier.is_relative_to(RACINE) else fichier}")


if __name__ == "__main__":
    sys.exit(main())
