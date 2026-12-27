"""Compteur des mises à jour (27/12/2026) : une fiche muette depuis 7 jours, ou une appli Android signée avec
l'ancienne clé (avant 1.95.0), ne propose plus de mise à jour : Home Assistant ne la compte plus."""
import time

from custom_components.pc_parental import update


def _pc(version, platform="android", vu=None):
    return {"platform": platform, "agent": {"version": version}, "last_seen": time.time() if vu is None else vu}


def test_appareil_a_jour_ou_en_retard_reste_compte():
    assert not update.hors_compte(_pc("1.113.0"))
    assert not update.hors_compte(_pc("1.95.0"))
    assert not update.hors_compte(_pc("1.90.0", platform="windows"))  # un PC n'a pas de clé Android


def test_ancienne_cle_hors_compte():
    assert update.ancienne_cle(_pc("1.94.0"))
    assert update.ancienne_cle(_pc("1.93.06.3"))
    assert update.hors_compte(_pc("1.90.3"))
    assert not update.ancienne_cle(_pc(""))


def test_fiche_muette_hors_compte():
    maintenant = time.time()
    assert update.muet(_pc("1.113.0", vu=maintenant - 8 * 86400), maintenant)
    assert not update.muet(_pc("1.113.0", vu=maintenant - 6 * 86400), maintenant)
    assert not update.muet(_pc("1.113.0", vu=0), maintenant)  # jamais vu : vient d'être inscrit
