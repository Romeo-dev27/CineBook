"""
rate_limit.py — Limitation des tentatives d'authentification (anti brute-force, CWE-307)

Compteur d'échecs partagé entre processus via une base SQLite dédiée (mode WAL),
afin d'éviter le contournement entre les workers Uvicorn sans modifier le schéma
applicatif ni dépendre d'un service externe (Redis/PostgreSQL).

Les clés sont indexées par couple `(ip_client, email)` (hachées en SHA-256) pour
éviter qu'une IP partagée (NAT, proxy) ne bloque des utilisateurs légitimes ou
qu'un attaquant ne verrouille un compte tiers depuis une autre adresse IP.
"""

import hashlib
import ipaddress
import json
import os
import sqlite3
import tempfile
import threading
import time
from contextlib import contextmanager
from pathlib import Path
from typing import Callable, Iterable, Iterator, List, Optional, Sequence, Tuple, Union

from starlette.requests import Request

MAX_FAILURES = 5
WINDOW_SECONDS = 15 * 60

# Réseaux de proxy internes utilisés par Render (loopback, RFC 1918, RFC 6598).
# Utilisés uniquement lorsque RENDER est défini et que TRUSTED_PROXY_IPS n'est pas
# surchargé explicitement. En dehors de ce cas, aucun en-tête de proxy n'est cru.
_RENDER_DEFAULT_TRUSTED_PROXIES: Tuple[str, ...] = (
    "127.0.0.0/8",
    "::1/128",
    "10.0.0.0/8",
    "172.16.0.0/12",
    "192.168.0.0/16",
    "100.64.0.0/10",
)

IPNetwork = Union[ipaddress.IPv4Network, ipaddress.IPv6Network]
IPAddress = Union[ipaddress.IPv4Address, ipaddress.IPv6Address]


def _default_db_path() -> Path:
    env_path = os.getenv("RATE_LIMIT_DB_PATH", "").strip()
    if env_path:
        return Path(env_path)
    repo_digest = hashlib.sha256(str(Path(__file__).resolve()).encode("utf-8")).hexdigest()[:12]
    return Path(tempfile.gettempdir()) / f"cinebook_rate_limit_{repo_digest}.sqlite3"


def _normalize_ip(raw: str) -> Optional[IPAddress]:
    try:
        addr = ipaddress.ip_address(raw.strip())
    except ValueError:
        return None
    if isinstance(addr, ipaddress.IPv6Address) and addr.ipv4_mapped is not None:
        return addr.ipv4_mapped
    return addr


def parse_trusted_proxies(specs: Optional[Sequence[str]] = None) -> List[IPNetwork]:
    """Parse une liste d'IPs ou CIDRs de proxies de confiance."""
    if specs is None:
        raw_env = os.getenv("TRUSTED_PROXY_IPS")
        if raw_env is None:
            specs = _RENDER_DEFAULT_TRUSTED_PROXIES if os.getenv("RENDER") else ()
        else:
            specs = [part.strip() for part in raw_env.split(",") if part.strip()]

    networks: List[IPNetwork] = []
    for item in specs:
        try:
            net = ipaddress.ip_network(item.strip(), strict=False)
        except ValueError:
            continue
        if isinstance(net, ipaddress.IPv6Network) and net.network_address.ipv4_mapped is not None:
            # Convertir un éventuel ::ffff:a.b.c.d/128 en réseau IPv4 équivalent
            prefix_delta = net.prefixlen - 96
            if 0 <= prefix_delta <= 32:
                net = ipaddress.ip_network(
                    f"{net.network_address.ipv4_mapped}/{prefix_delta}", strict=False
                )
        networks.append(net)
    return networks


def _is_trusted_ip(addr: Optional[IPAddress], networks: Sequence[IPNetwork]) -> bool:
    if addr is None or not networks:
        return False
    return any(addr in net for net in networks)


def _render_client_ip(request: Request) -> Optional[str]:
    """
    Adresse du client sur Render, lue dans CF-Connecting-IP.

    Tout le trafic public d'un service web Render traverse Cloudflare, qui fixe cet
    en-tête et n'accepte pas la valeur d'un client. X-Forwarded-For ne convient pas :
    Cloudflare le complète sans effacer la partie fournie par le client, et y laisse
    des adresses de proxy publiques. Une valeur absente, multiple ou invalide est refusée.
    Réf. : https://render.com/articles/host-pocketbase-on-render
    """
    values = request.headers.getlist("cf-connecting-ip")
    addr = _normalize_ip(values[0]) if len(values) == 1 else None
    return str(addr) if addr is not None else None


def get_client_ip(
    request: Request,
    trusted_proxies: Optional[Sequence[str]] = None,
) -> str:
    """
    Extrait l'adresse IP réelle du client sans jamais faire confiance aux en-têtes
    envoyés par un client non fiable.

    Si le pair TCP direct (`request.client.host`) n'appartient pas aux proxies de
    confiance, tous les en-têtes sont ignorés. Sinon :
      - sur Render, seul `CF-Connecting-IP` est lu ; à défaut, l'adresse du pair sert de clé ;
      - ailleurs (TRUSTED_PROXY_IPS défini), `X-Forwarded-For` est parcouru de droite à
        gauche pour extraire la première adresse qui n'est pas un proxy de confiance.
    """
    peer_host = request.client.host.strip() if request.client and request.client.host else ""
    if not peer_host:
        return "unknown"

    networks = parse_trusted_proxies(trusted_proxies)
    peer_ip = _normalize_ip(peer_host)
    if not _is_trusted_ip(peer_ip, networks):
        return str(peer_ip) if peer_ip is not None else peer_host

    if os.getenv("RENDER"):
        return _render_client_ip(request) or str(peer_ip)

    xff = request.headers.get("x-forwarded-for", "")
    if not xff:
        return str(peer_ip) if peer_ip is not None else peer_host

    parsed_hops = [_normalize_ip(part) for part in xff.split(",")]
    valid_hops = [hop for hop in parsed_hops if hop is not None]
    for hop in reversed(valid_hops):
        if not _is_trusted_ip(hop, networks):
            return str(hop)

    return str(peer_ip) if peer_ip is not None else peer_host


def make_login_key(client_ip: str, email: str) -> str:
    """Construit une clé composite (ip, email) isolant chaque utilisateur sur IP partagée."""
    clean_ip = (client_ip or "unknown").strip()
    clean_email = (email or "").strip().lower()
    return f"pair:{clean_ip}|{clean_email}"


def _hash_key(key: str) -> str:
    return hashlib.sha256(key.encode("utf-8")).hexdigest()


_COUNT_RECENT_FAILURES = """
    SELECT COUNT(*)
    FROM auth_failures
    WHERE key_hash IN (SELECT value FROM json_each(?)) AND failed_at > ?
    GROUP BY key_hash
"""
_FIND_FAILURE = """
    SELECT 1 FROM auth_failures
    WHERE key_hash IN (SELECT value FROM json_each(?)) LIMIT 1
"""
_DELETE_FAILURES = """
    DELETE FROM auth_failures
    WHERE key_hash IN (SELECT value FROM json_each(?))
"""


def _try_enable_wal(conn: sqlite3.Connection) -> Optional[sqlite3.OperationalError]:
    """Tente d'activer WAL ; renvoie l'erreur de verrou au lieu de la lever."""
    try:
        conn.execute("PRAGMA journal_mode=WAL")
    except sqlite3.OperationalError as exc:
        return exc
    return None


def _enable_wal(conn: sqlite3.Connection, attempts: int = 50) -> None:
    """Active WAL. SQLite n'attend pas le verrou ici : deux workers qui démarrent
    ensemble obtiendraient sinon « database is locked »."""
    for attempt in range(attempts):
        error = _try_enable_wal(conn)
        if error is None:
            return
        if attempt == attempts - 1:
            raise error
        time.sleep(0.02)


class RateLimiter:
    """Limiteur d'échecs partagé entre processus sur SQLite (mode WAL)."""

    def __init__(
        self,
        db_path: Optional[Path] = None,
        max_failures: int = MAX_FAILURES,
        window_seconds: int = WINDOW_SECONDS,
        now_fn: Callable[[], float] = time.time,
    ) -> None:
        self._explicit_db_path = db_path
        self.max_failures = max_failures
        self.window_seconds = window_seconds
        self._now_fn = now_fn
        self._lock = threading.Lock()
        self._initialized_paths: set[str] = set()

    @property
    def db_path(self) -> Path:
        return self._explicit_db_path if self._explicit_db_path is not None else _default_db_path()

    def _connect(self) -> sqlite3.Connection:
        path = self.db_path
        path.parent.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(str(path), timeout=5.0, isolation_level=None)
        path_key = str(path.resolve())
        if path_key not in self._initialized_paths:
            _enable_wal(conn)
            conn.execute("PRAGMA synchronous=NORMAL")
            conn.execute(
                """
                CREATE TABLE IF NOT EXISTS auth_failures (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    key_hash TEXT NOT NULL,
                    failed_at REAL NOT NULL
                )
                """
            )
            conn.execute(
                """
                CREATE INDEX IF NOT EXISTS idx_auth_failures_hash_time
                ON auth_failures (key_hash, failed_at)
                """
            )
            self._initialized_paths.add(path_key)
        conn.execute("PRAGMA busy_timeout=5000")
        return conn

    def is_blocked(self, *keys: str) -> bool:
        """Vrai si l'une des clés a atteint le nombre maximal d'échecs récents."""
        hashed = [_hash_key(k) for k in keys if k]
        if not hashed:
            return False
        cutoff = self._now_fn() - self.window_seconds
        with self._lock:
            conn = self._connect()
            try:
                rows = conn.execute(_COUNT_RECENT_FAILURES, (json.dumps(hashed), cutoff)).fetchall()
                return any(count >= self.max_failures for (count,) in rows)
            finally:
                conn.close()

    @contextmanager
    def _transaction(self) -> Iterator[sqlite3.Connection]:
        """Écriture exclusive : validée si tout réussit, annulée sinon."""
        with self._lock:
            conn = self._connect()
            try:
                conn.execute("BEGIN IMMEDIATE")
                try:
                    yield conn
                except Exception:
                    conn.execute("ROLLBACK")
                    raise
                conn.execute("COMMIT")
            finally:
                conn.close()

    def record_failure(self, *keys: str) -> None:
        hashed = [_hash_key(k) for k in keys if k]
        if not hashed:
            return
        now = self._now_fn()
        with self._transaction() as conn:
            conn.execute("DELETE FROM auth_failures WHERE failed_at <= ?", (now - self.window_seconds,))
            conn.executemany(
                "INSERT INTO auth_failures (key_hash, failed_at) VALUES (?, ?)",
                [(h, now) for h in hashed],
            )

    def _has_failures(self, payload: str) -> bool:
        with self._lock:
            conn = self._connect()
            try:
                return conn.execute(_FIND_FAILURE, (payload,)).fetchone() is not None
            finally:
                conn.close()

    def reset(self, *keys: str) -> None:
        hashed = [_hash_key(k) for k in keys if k]
        if not hashed:
            return
        payload = json.dumps(hashed)
        # Cas courant (connexion réussie sans échec préalable) : aucune écriture.
        if not self._has_failures(payload):
            return
        with self._transaction() as conn:
            conn.execute(_DELETE_FAILURES, (payload,))

    def hit(self, rules: Sequence[Tuple[str, int, int]]) -> int:
        """
        Compte une tentative sur chacune des règles `(clé, limite, fenêtre en secondes)`.

        Contrairement à record_failure (échecs de connexion), toute tentative compte, réussie ou non :
        c'est le coût de l'opération (hachage Argon2, écriture en base) qui est protégé.
        Renvoie 0 si la tentative est autorisée (elle est alors enregistrée sur toutes les règles).
        Si une règle est dépassée, renvoie le nombre de secondes avant la prochaine tentative possible
        et n'enregistre rien : un client bloqué qui insiste ne prolonge donc pas son blocage.
        Les fenêtres sont plafonnées à WINDOW_SECONDS (durée de conservation des lignes).
        """
        now = self._now_fn()
        prepared = [
            (_hash_key(key), max(1, int(limit)), min(max(1, int(window)), WINDOW_SECONDS))
            for key, limit, window in rules
            if key
        ]
        if not prepared:
            return 0
        with self._transaction() as conn:
            conn.execute("DELETE FROM auth_failures WHERE failed_at <= ?", (now - WINDOW_SECONDS,))
            retry_after = 0
            for key_hash, limit, window in prepared:
                rows = conn.execute(
                    "SELECT failed_at FROM auth_failures WHERE key_hash = ? AND failed_at > ? ORDER BY failed_at",
                    (key_hash, now - window),
                ).fetchall()
                if len(rows) >= limit:
                    # La plus ancienne tentative qui compte sort de la fenêtre dans ce délai.
                    oldest_counted = rows[len(rows) - limit][0]
                    wait = int(oldest_counted + window - now) + 1
                    retry_after = max(retry_after, wait)
            if retry_after:
                return retry_after
            conn.executemany(
                "INSERT INTO auth_failures (key_hash, failed_at) VALUES (?, ?)",
                [(h, now) for h, _, _ in prepared],
            )
            return 0

    def clear_all(self) -> None:
        with self._transaction() as conn:
            conn.execute("DELETE FROM auth_failures")


_default_limiter = RateLimiter()


def is_blocked(*keys: str) -> bool:
    return _default_limiter.is_blocked(*keys)


def record_failure(*keys: str) -> None:
    _default_limiter.record_failure(*keys)


def reset(*keys: str) -> None:
    _default_limiter.reset(*keys)


def reserve_login_attempt(key: str) -> int:
    """
    Compte une tentative de connexion (atomique entre processus). Renvoie 0 si elle est autorisée,
    sinon les secondes à attendre. Appeler reset() après un mot de passe correct : seuls les échecs
    restent alors comptés. Une tentative refusée n'est pas enregistrée.
    """
    return _default_limiter.hit([(key, _default_limiter.max_failures, _default_limiter.window_seconds)])


def clear_all() -> None:
    _default_limiter.clear_all()


# ── Limites par opération sensible (P2-05) ────────────────────────────────────
# (limite par IP, limite par compte ou None) sur WINDOW_SECONDS. Seuils généreux pour un usage normal
# (un étudiant s'inscrit une fois, change son mot de passe rarement) mais qui stoppent un script.
SENSITIVE_LIMITS = {
    "register": (10, None),
    "change_password": (20, 5),
    "delete_account": (20, 5),
}


def enforce_sensitive_limit(request: Request, action: str, user_id: Optional[int] = None) -> None:
    """
    Lève une HTTPException 429 (avec Retry-After) si l'opération sensible `action` est trop fréquente
    pour cette IP ou ce compte. Le message ne révèle ni l'adresse IP, ni le compteur, ni l'email.
    """
    from fastapi import HTTPException, status  # import local : ce module reste utilisable sans FastAPI chargé

    ip_limit, user_limit = SENSITIVE_LIMITS[action]
    rules = [(f"rl:{action}:ip:{get_client_ip(request)}", ip_limit, WINDOW_SECONDS)]
    if user_limit is not None and user_id is not None:
        rules.append((f"rl:{action}:user:{int(user_id)}", user_limit, WINDOW_SECONDS))
    retry_after = _default_limiter.hit(rules)
    if retry_after:
        raise HTTPException(
            status_code=status.HTTP_429_TOO_MANY_REQUESTS,
            detail="Trop de tentatives. Réessayez dans quelques minutes.",
            headers={"Retry-After": str(retry_after)},
        )

