"""
Your own games from Lichess and Chess.com, into your games folder.

Online only when you press Import (Games tab, or `chesscoach import`). Both
sites publish a player's games as PGN without an account:

  Lichess    lichess.org/api/games/user/<name>: newest first, `since` a time.
             A Lichess token (Settings) is sent if there is one: Lichess
             then serves the download faster. Clock times and the opening
             name come with each game.
  Chess.com  api.chess.com/pub/player/<name>/games/archives lists the months
             that have games; each month downloads as one PGN.

FICS has no such service (ficsgames.org is a search form), so a FICS file
downloaded there comes in with "Add PGN file…" as before.

The games go to Lichess.pgn / Chess.com.pgn in your games folder. A game
already there (same game link) is skipped, so importing again adds only
new games. Each import takes at most MAX_GAMES, newest first.
"""

from __future__ import annotations

import datetime
import http.client
import os
import re
import shutil
import tempfile
from contextlib import contextmanager
import io
import json
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Callable, Optional

import chess.pgn

from . import __version__, config

SITES = {"lichess": "Lichess", "chesscom": "Chess.com"}
FILES = {"lichess": "Lichess.pgn", "chesscom": "Chess.com.pgn"}
PERIODS = {"new": "New since the last import", "month": "The last month",
           "year": "The last year", "all": "Everything"}
MAX_GAMES = 2000
TIMEOUT = 60                       # seconds without data before giving up (a long download streams)


class OnlineError(Exception):
    """Something the player should read."""


@contextmanager
def _response(url: str, accept: str, token: str = ""):
    headers = {"Accept": accept, "User-Agent": f"chesscoach/{__version__} (offline chess coach)"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=headers),
                                    timeout=TIMEOUT) as r:
            yield r
    except urllib.error.HTTPError as e:
        if e.code == 404:
            raise OnlineError("No such player there: check the name.") from None
        if e.code == 429:
            raise OnlineError("The site asked for a pause (too many requests); "
                              "try again in a minute.") from None
        if e.code in (401, 403) and token:
            raise OnlineError("Lichess refused the token in Settings; remove it or "
                              "create a new one.") from None
        raise OnlineError(f"The site answered with an error ({e.code}); try again later.") from None
    except (urllib.error.URLError, TimeoutError, ConnectionError, http.client.HTTPException):
        raise OnlineError("The site can't be reached: no internet connection?") from None


def _request(url: str, accept: str, token: str = "") -> bytes:
    with _response(url, accept, token) as response:
        return response.read()


def get_text(url: str, token: str = "") -> str:
    return _request(url, "application/x-chess-pgn", token).decode("utf-8", errors="replace")


def get_json(url: str) -> dict:
    try:
        return json.loads(_request(url, "application/json").decode("utf-8"))
    except ValueError:
        raise OnlineError("The site sent an answer chesscoach could not read.") from None


# --- downloads -------------------------------------------------------------

def lichess_pgn(user: str, since: Optional[datetime.datetime], max_games: int = MAX_GAMES,
                token: str = "", fetch: Callable = get_text) -> str:
    return fetch(lichess_url(user, since, max_games), token)


def lichess_url(user, since=None, max_games=None):
    if not re.fullmatch(r"[A-Za-z0-9_-]{1,30}", user):
        raise OnlineError("Enter a Lichess username.")
    params = {"clocks": "true", "opening": "true", "evals": "false",
              "moves": "true", "tags": "true"}
    if max_games is not None:
        params["max"] = max_games
    if since is not None:
        params["since"] = int(since.timestamp() * 1000)
    url = (f"https://lichess.org/api/games/user/{urllib.parse.quote(user)}?"
           + urllib.parse.urlencode(params))
    return url


def export_lichess(user: str, path: Path) -> int:
    """Stream the full finished-game archive. Publish only a completed download."""
    url = lichess_url(user)
    temp = None
    try:
        with _response(url, "application/x-chess-pgn", config.settings.lichess_token) as response:
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
                temp = Path(out.name)
                shutil.copyfileobj(response, out)
                size = out.tell()
                expected = response.headers.get("Content-Length")
                if expected and size != int(expected):
                    raise OnlineError("The download stopped early. Try the export again.")
        if size == 0:
            raise OnlineError("Lichess returned no games for this player.")
        os.replace(temp, path)
        return size
    finally:
        if temp is not None:
            temp.unlink(missing_ok=True)


def chesscom_pgn(user: str, since: Optional[datetime.datetime], max_games: int = MAX_GAMES,
                 fetch_json: Callable = get_json, fetch: Callable = get_text) -> str:
    base = f"https://api.chess.com/pub/player/{urllib.parse.quote(user.lower())}/games/archives"
    months = list(fetch_json(base).get("archives") or [])
    if since is not None:
        first = (since.year, since.month)
        months = [m for m in months if tuple(int(x) for x in m.rstrip("/").split("/")[-2:]) >= first]
    out, n = [], 0
    for m in reversed(months):                        # newest month first, up to max_games
        text = fetch(m.rstrip("/") + "/pgn", "")
        out.insert(0, text)
        n += text.count("[Event ")
        if n >= max_games:
            break
    return "\n\n".join(out)


# --- into the games folder ------------------------------------------------------

def game_key(game: chess.pgn.Game) -> str:
    """The game's link on its site (Lichess: Site; Chess.com: Link), else its
    moves: two different games can have the same short sequence of moves."""
    for tag in ("Link", "Site"):
        v = game.headers.get(tag, "")
        if v.startswith("http"):
            return v
    from .library import game_id
    return "moves:" + game_id(game)


def _games(text: str) -> list:
    out, f = [], io.StringIO(text)
    while True:
        g = chess.pgn.read_game(f)
        if g is None:
            break
        if g.errors or g.next() is None:
            continue
        out.append(g)
    return out


def _state_path(folder: Path) -> Path:
    return folder / "imports.json"


def _state(folder: Path) -> dict:
    try:
        data = json.loads(_state_path(folder).read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _since(period: str, last: Optional[float], now: datetime.datetime) -> Optional[datetime.datetime]:
    if period == "month":
        return now - datetime.timedelta(days=31)
    if period == "year":
        return now - datetime.timedelta(days=366)
    if period == "new":
        # since the last import; the first time, the last month
        return (datetime.datetime.fromtimestamp(last) - datetime.timedelta(hours=1) if last
                else now - datetime.timedelta(days=31))
    return None                                         # everything (newest MAX_GAMES)


def download(site: str, user: str, period: str = "new", folder: Optional[Path] = None,
          fetch: Optional[Callable] = None, fetch_json: Optional[Callable] = None,
          now: Optional[datetime.datetime] = None) -> list:
    """Download `user`'s games from `site` ("lichess" / "chesscom") for the
    period; nothing is written. -> [chess.pgn.Game], in the order played."""
    from . import library
    if site not in SITES:
        raise ValueError(f"Unknown site: {site}")
    user = (user or "").strip()
    if not user or any(c in user for c in "/?#&% "):
        raise OnlineError("Type the player's name on that site.")
    folder = folder or library.library_dir()
    now = now or datetime.datetime.now()
    since = _since(period, (_state(folder).get(f"{site}:{user.lower()}") or {}).get("last"), now)
    if site == "lichess":
        text = lichess_pgn(user, since, token=(config.settings.lichess_token or "").strip(),
                           fetch=fetch or get_text)
    else:
        text = chesscom_pgn(user, since, fetch_json=fetch_json or get_json, fetch=fetch or get_text)
    games = _games(text)
    # in the order they were played (Lichess sends newest first)
    games.sort(key=lambda g: (g.headers.get("UTCDate") or g.headers.get("Date", ""),
                              g.headers.get("UTCTime") or g.headers.get("StartTime", "")))
    return games


def have(site: str, folder: Optional[Path] = None) -> set:
    """The keys of the games already in that site's file."""
    from . import library
    path = (folder or library.library_dir()) / FILES[site]
    return {game_key(g) for g in library._games_in(path)} if path.exists() else set()


def add(site: str, user: str, games: list, folder: Optional[Path] = None,
        now: Optional[datetime.datetime] = None) -> dict:
    """Add the games not already there to the site's file, and remember the
    import (for "new since the last import"). -> {file, added, skipped, user, site}"""
    from . import library
    folder = folder or library.library_dir()
    folder.mkdir(parents=True, exist_ok=True)
    now = now or datetime.datetime.now()
    path = folder / FILES[site]
    with library._LOCK:
        known = have(site, folder)
        new = []
        for g in games:
            k = game_key(g)
            if k not in known:
                known.add(k)
                new.append(g)
        if new:
            with open(path, "a", encoding="utf-8", newline="\n") as f:
                for g in new:
                    f.write(str(g) + "\n\n")
    state = _state(folder)
    state[f"{site}:{user.strip().lower()}"] = {"last": time.mktime(now.timetuple()), "user": user.strip()}
    try:
        _state_path(folder).write_text(json.dumps(state, indent=1), encoding="utf-8")
    except OSError:
        pass
    return {"file": FILES[site], "added": len(new), "skipped": len(games) - len(new),
            "user": user.strip(), "site": SITES[site]}


def import_games(site: str, user: str, period: str = "new", folder: Optional[Path] = None,
                 fetch: Optional[Callable] = None, fetch_json: Optional[Callable] = None,
                 now: Optional[datetime.datetime] = None) -> dict:
    """Download and add every new game (the command line's import)."""
    games = download(site, user, period, folder, fetch, fetch_json, now)
    return add(site, user, games, folder, now)


def _speed(tc: str) -> str:
    """'180+2' -> 'blitz' (Lichess's bands, from the estimated game time)."""
    try:
        base, _, inc = (tc or "").partition("+")
        if "/" in base:                              # daily: '1/259200'
            return "daily"
        t = int(base) + 40 * int(inc or 0)
    except ValueError:
        return ""
    return ("bullet" if t < 180 else "blitz" if t < 480 else "rapid" if t < 1500 else "classical")


def summary(game: chess.pgn.Game, known: set) -> dict:
    """One row of the import list."""
    h = game.headers
    opening = h.get("Opening", "")
    if not opening and "openings/" in h.get("ECOUrl", ""):
        opening = h["ECOUrl"].rsplit("/", 1)[-1].replace("-", " ")
    date = (h.get("UTCDate") or h.get("Date") or "").replace(".", "-")
    plies = sum(1 for _ in game.mainline_moves())
    return {"key": game_key(game), "date": date, "white": h.get("White", "?"),
            "black": h.get("Black", "?"), "white_elo": h.get("WhiteElo", ""),
            "black_elo": h.get("BlackElo", ""), "result": h.get("Result", "*"),
            "time": h.get("TimeControl", ""), "speed": _speed(h.get("TimeControl", "")),
            "opening": opening, "moves": (plies + 1) // 2, "have": game_key(game) in known}
