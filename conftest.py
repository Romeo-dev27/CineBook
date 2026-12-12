"""
conftest.py — Réglages communs à toutes les suites Python (backend et data_pipeline).

Garantit des tests reproductibles sur n'importe quelle machine :
  - aucune clé API : une clé présente dans un .env local n'est jamais utilisée ;
  - aucun accès réseau : toute connexion hors de la machine est bloquée, et le test
    qui l'a tentée échoue même si l'application a intercepté l'erreur.
"""

import ipaddress
import os
import socket

import pytest

# Script de vérification manuelle qui appelle le vrai TMDb : ce n'est pas un test unitaire.
collect_ignore = ["data_pipeline/test_tmdb.py"]

# Vide plutôt que supprimée : load_dotenv ne remplace pas une variable déjà définie.
# Fait ici car ce fichier est chargé avant tout import de l'application.
for _name in ("TMDB_API_KEY", "GEMINI_API_KEY"):
    os.environ[_name] = ""

_network = pytest.MonkeyPatch()
_blocked_hosts = []


def _is_local(host) -> bool:
    if host in (None, "", "localhost"):
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def _check_host(host) -> None:
    if not _is_local(host):
        _blocked_hosts.append(host)
        raise OSError(f"Accès réseau bloqué pendant les tests : {host}")


def pytest_configure(config):
    real_getaddrinfo = socket.getaddrinfo
    real_connect = socket.socket.connect

    def getaddrinfo(host, *args, **kwargs):
        _check_host(host)
        return real_getaddrinfo(host, *args, **kwargs)

    def connect(sock, address):
        if isinstance(address, tuple):  # les sockets Unix ont un chemin, pas un hôte
            _check_host(address[0])
        return real_connect(sock, address)

    _network.setattr(socket, "getaddrinfo", getaddrinfo)
    _network.setattr(socket.socket, "connect", connect)


def pytest_unconfigure(config):
    _network.undo()


@pytest.fixture(autouse=True)
def no_network():
    _blocked_hosts.clear()
    yield
    assert not _blocked_hosts, f"Le test a tenté de joindre {_blocked_hosts} : simule cet appel."
