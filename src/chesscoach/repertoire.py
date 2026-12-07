"""Opening recall from local PGN variations. Positions reached by transposition share a card."""

import io
import sqlite3
import time
from contextlib import closing, contextmanager
from pathlib import Path

import chess
import chess.pgn

from .library import library_dir

STARTER = """[Event "Italian Game"]
1. e4 e5 2. Nf3 Nc6 3. Bc4 Bc5 4. c3 Nf6 *

[Event "Queen's Gambit Declined"]
1. d4 d5 2. c4 e6 3. Nc3 Nf6 4. Bg5 Be7 *
"""


def positions(stream, side):
    cards = set()
    while game := chess.pgn.read_game(stream):
        board = game.board()
        if game.errors or type(board) is not chess.Board or board.chess960 or not board.is_valid():
            raise ValueError("Use a PGN with legal moves from standard chess.")
        for node in game.variations:
            stack = [(board, node)]
            while stack:
                before, child = stack.pop()
                move = child.move
                if move not in before.legal_moves:
                    raise ValueError("The opening contains an illegal move.")
                if before.turn == side:
                    cards.add((before.epd(), move.uci()))
                after = before.copy(stack=False)
                after.push(move)
                stack.extend((after, branch) for branch in child.variations)
    if not cards:
        raise ValueError("This PGN has no moves for the selected colour.")
    return cards


@contextmanager
def database():
    folder = library_dir()
    folder.mkdir(parents=True, exist_ok=True)
    with closing(sqlite3.connect(folder / "opening-recall.sqlite")) as db, db:
        db.execute("CREATE TABLE IF NOT EXISTS moves (epd TEXT, uci TEXT, PRIMARY KEY(epd, uci))")
        db.execute("CREATE TABLE IF NOT EXISTS recall (epd TEXT PRIMARY KEY, streak INTEGER, due INTEGER)")
        if not db.execute("SELECT 1 FROM moves LIMIT 1").fetchone():
            for side in (chess.WHITE, chess.BLACK):
                db.executemany("INSERT OR IGNORE INTO moves VALUES (?, ?)", positions(io.StringIO(STARTER), side))
        yield db


def colour(name):
    if name not in ("white", "black"):
        raise ValueError("Select White or Black.")
    return name == "white"


def add_file(path, name):
    with Path(path).open(encoding="utf-8-sig") as stream:
        cards = positions(stream, colour(name))
    with database() as db:
        before = db.total_changes
        db.executemany("INSERT OR IGNORE INTO moves VALUES (?, ?)", sorted(cards))
        return {"added": db.total_changes - before}


def next_card(name):
    turn = " w " if colour(name) else " b "
    with database() as db:
        row = db.execute("""
            SELECT m.epd FROM moves m LEFT JOIN recall r USING (epd)
            WHERE instr(m.epd, ?) AND coalesce(r.due, 0) <= ?
            GROUP BY m.epd ORDER BY coalesce(r.due, 0), random() LIMIT 1
        """, (turn, int(time.time()))).fetchone()
    if not row:
        return {}
    return card_for(chess.Board(row[0]), name)


def first_deviation(game, name):
    side = colour(name)
    board = game.board()
    with database() as db:
        for move in game.mainline_moves():
            if board.turn == side:
                saved = db.execute("SELECT uci FROM moves WHERE epd = ?", (board.epd(),)).fetchall()
                if saved and (move.uci(),) not in saved:
                    return dict(card_for(board, name), played=board.variation_san([move]))
            board.push(move)
    return {}


def card_for(board, name):
    dests = {}
    for m in board.legal_moves:
        dests.setdefault(chess.square_name(m.from_square), []).append(chess.square_name(m.to_square))
    return {"fen": board.fen(), "dests": dests, "turn": name}


def answer(fen, text):
    board = chess.Board(fen)
    key = board.epd()
    with database() as db:
        moves = [chess.Move.from_uci(r[0]) for r in db.execute(
            "SELECT uci FROM moves WHERE epd = ? ORDER BY uci", (key,))]
        if not moves:
            raise ValueError("Select a saved opening position.")
        try:
            played = board.parse_san(text.strip()) if text else None
        except ValueError:
            raise ValueError("Enter a legal move, such as Nf3.") from None
        if played is not None and played not in board.legal_moves:
            raise ValueError("Enter a legal move.")
        correct = played in moves
        now = int(time.time())
        db.execute("""
            INSERT INTO recall VALUES (?, ?, ?)
            ON CONFLICT(epd) DO UPDATE SET
                streak = CASE WHEN excluded.streak = 0 THEN 0 ELSE min(recall.streak + 1, 6) END,
                due = CASE WHEN excluded.streak = 0 THEN excluded.due
                           ELSE ? + 86400 * (1 << min(recall.streak, 5)) END
        """, (key, int(correct), now + (86400 if correct else 300), now))
    return {"correct": correct, "moves": [board.san(m) for m in moves]}
