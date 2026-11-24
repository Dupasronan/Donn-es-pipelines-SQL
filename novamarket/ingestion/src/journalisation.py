"""Journal structuré et bilan de collecte.

Chaque événement est écrit :
- dans la console, sous une forme lisible ;
- dans un fichier JSONL (un objet JSON par ligne), exploitable comme preuve.
"""
import json
import logging
import os
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path

# Champs complémentaires acceptés dans extra={...}
CHAMPS_EXTRA = ("run", "page", "essai", "statut_http", "motif", "attente_s", "duree_s",
                "position", "offer_id", "lignes", "fichier")


class FormatJSON(logging.Formatter):
    """Une ligne JSON par événement, avec horodatage ISO."""

    def format(self, record):
        objet = {
            "horodatage": self.formatTime(record, "%Y-%m-%dT%H:%M:%S") + f".{int(record.msecs):03d}",
            "niveau": record.levelname,
            "evenement": record.getMessage(),
        }
        for champ in CHAMPS_EXTRA:
            if getattr(record, champ, None) is not None:
                objet[champ] = getattr(record, champ)
        return json.dumps(objet, ensure_ascii=False)


class FormatConsole(logging.Formatter):
    """Format lisible : heure, niveau, événement puis détails clé=valeur."""

    def format(self, record):
        details = " ".join(f"{c}={getattr(record, c)}" for c in CHAMPS_EXTRA
                           if getattr(record, c, None) is not None)
        return f"{self.formatTime(record, '%H:%M:%S')} {record.levelname:<7} {record.getMessage()} {details}".rstrip()


def configurer_journal(fichier: Path) -> logging.Logger:
    """Crée le logger 'collecteur' avec une sortie console et une sortie fichier JSONL."""
    fichier.parent.mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("collecteur")
    logger.setLevel(logging.INFO)
    logger.handlers.clear()
    logger.propagate = False

    console = logging.StreamHandler(sys.stderr)
    console.setFormatter(FormatConsole())
    logger.addHandler(console)

    sortie = logging.FileHandler(fichier, encoding="utf-8")
    sortie.setFormatter(FormatJSON())
    logger.addHandler(sortie)
    return logger


@dataclass
class Bilan:
    """Compteurs de fin d'exécution. Les essais HTTP et les lignes sont comptés séparément."""

    run: str
    scenario: str
    concurrence: int
    tentatives_max: int
    timeout_s: float
    pages_attendues: int = 0
    pages_recues: int = 0
    pages_en_echec: list = field(default_factory=list)
    requetes_http: int = 0
    reprises: int = 0
    reprises_par_motif: dict = field(default_factory=dict)
    essais_par_page: dict = field(default_factory=dict)
    lignes_examinees: int = 0
    lignes_valides: int = 0
    lignes_rejetees: int = 0
    rejets_par_motif: dict = field(default_factory=dict)
    duree_s: float = 0.0
    statut: str = "en_cours"
    lot_publie: bool = False
    fichiers: dict = field(default_factory=dict)

    def noter_reprise(self, motif: str) -> None:
        self.reprises += 1
        self.reprises_par_motif[motif] = self.reprises_par_motif.get(motif, 0) + 1

    def noter_rejet(self, motif: str) -> None:
        self.rejets_par_motif[motif] = self.rejets_par_motif.get(motif, 0) + 1

    def vers_dict(self) -> dict:
        d = asdict(self)
        d["essais_par_page"] = dict(sorted(d["essais_par_page"].items(), key=lambda kv: int(kv[0])))
        return d


def ecrire_jsonl(chemin: Path, objets) -> int:
    """Écrit des objets en JSONL UTF-8 de façon atomique (fichier temporaire puis renommage).

    Un lecteur ne voit donc jamais un fichier à moitié écrit. Retourne le nombre de lignes.
    """
    chemin.parent.mkdir(parents=True, exist_ok=True)
    temporaire = chemin.with_name(chemin.name + ".tmp")
    n = 0
    with open(temporaire, "w", encoding="utf-8", newline="\n") as f:
        for objet in objets:
            f.write(json.dumps(objet, ensure_ascii=False) + "\n")
            n += 1
    os.replace(temporaire, chemin)
    return n


def ecrire_json(chemin: Path, objet: dict) -> None:
    """Écrit un document JSON lisible (bilan) de façon atomique."""
    chemin.parent.mkdir(parents=True, exist_ok=True)
    temporaire = chemin.with_name(chemin.name + ".tmp")
    with open(temporaire, "w", encoding="utf-8", newline="\n") as f:
        json.dump(objet, f, ensure_ascii=False, indent=2)
        f.write("\n")
    os.replace(temporaire, chemin)
