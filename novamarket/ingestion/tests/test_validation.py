"""Tests unitaires des règles de validation (sans réseau ni API).

Lancement depuis novamarket/ :  python -m unittest discover -s ingestion/tests -v
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "src"))
from validation import controler_offre, valider_lot  # noqa: E402

PRODUITS = set(range(1, 25))


def offre(**modifs):
    base = dict(offer_id="O001", supplier_id="F01", product_id=1, price_cents=625,
                currency="EUR", available_units=2, observed_on="2026-11-24")
    base.update(modifs)
    return base


class TestControleOffre(unittest.TestCase):
    def test_offre_conforme(self):
        self.assertIsNone(controler_offre(offre(), PRODUITS))

    def test_champ_manquant(self):
        o = offre(); del o["supplier_id"]
        self.assertEqual(controler_offre(o, PRODUITS), "champ_manquant:supplier_id")

    def test_prix_texte(self):
        self.assertEqual(controler_offre(offre(price_cents="inconnu"), PRODUITS), "prix_non_entier")

    def test_prix_negatif(self):
        self.assertEqual(controler_offre(offre(price_cents=-1), PRODUITS), "prix_negatif")

    def test_booleen_refuse_comme_entier(self):
        self.assertEqual(controler_offre(offre(available_units=True), PRODUITS), "unites_non_entieres")

    def test_produit_inconnu(self):
        self.assertEqual(controler_offre(offre(product_id=9999), PRODUITS), "produit_inconnu")

    def test_devise(self):
        self.assertEqual(controler_offre(offre(currency="USD"), PRODUITS), "devise_invalide")

    def test_date_invalide(self):
        self.assertEqual(controler_offre(offre(observed_on="2026-13-01"), PRODUITS), "date_invalide")

    def test_objet_non_dict(self):
        self.assertEqual(controler_offre(["pas", "un", "objet"], PRODUITS), "objet_non_conforme")


class TestLot(unittest.TestCase):
    def test_doublon_garde_la_premiere_occurrence(self):
        pages = {2: [offre(offer_id="O001")], 1: [offre(offer_id="O001")]}
        valides, rejets = valider_lot(pages, PRODUITS)
        self.assertEqual(len(valides), 1)
        self.assertEqual((rejets[0]["page"], rejets[0]["position"]), (2, 1))
        self.assertTrue(rejets[0]["motif"].startswith("doublon_offer_id"))

    def test_valides_limitees_aux_champs_du_contrat(self):
        valides, _ = valider_lot({1: [offre(champ_inattendu="x")]}, PRODUITS)
        self.assertNotIn("champ_inattendu", valides[0])


if __name__ == "__main__":
    unittest.main()
