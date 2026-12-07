import io
from unittest.mock import patch

import chess
import pytest

from chesscoach import config, repertoire


def test_repertoire_round_trip(tmp_path, monkeypatch):
    monkeypatch.setattr(config.settings, "library_dir", str(tmp_path))
    pgn = tmp_path / "lines.pgn"
    pgn.write_text("1. Nf3 (1. g3 d5 2. Nf3) d5 2. g3 *", encoding="utf-8")
    assert repertoire.add_file(pgn, "white")["added"] == 4
    assert repertoire.add_file(pgn, "white")["added"] == 0
    fen = chess.STARTING_FEN
    with patch("chesscoach.repertoire.time.time", return_value=500):
        assert set(repertoire.answer(fen, "Nf3")["moves"]) == {"e4", "d4", "Nf3", "g3"}
        assert repertoire.answer(fen, "h4")["correct"] is False
        with pytest.raises(ValueError, match="legal"):
            repertoire.answer(fen, "Ne9")
        with repertoire.database() as db:
            assert db.execute("SELECT streak, due FROM recall").fetchone() == (0, 800)
        served = set()
        while card := repertoire.next_card("white"):
            assert card["turn"] == "white" and card["dests"] and card["fen"] not in served
            served.add(card["fen"])
            repertoire.answer(card["fen"], "")
        assert fen not in served and served
        assert repertoire.next_card("black")["turn"] == "black"
    with patch("chesscoach.repertoire.time.time", return_value=801):
        assert repertoire.next_card("white")["fen"] in served | {fen}


def test_invalid_import_preserves_repertoire(tmp_path, monkeypatch):
    monkeypatch.setattr(config.settings, "library_dir", str(tmp_path))
    bad = tmp_path / "bad.pgn"
    bad.write_text("1. a4 a5 2. Qxe8 *", encoding="utf-8")
    with pytest.raises(ValueError):
        repertoire.add_file(bad, "white")
    assert "a4" not in repertoire.answer(chess.STARTING_FEN, "")["moves"]


def test_transposed_positions_share_answers():
    pgn = "1. Nf3 (1. g3 d5 2. Nf3 Nf6 3. d4) d5 2. g3 Nf6 3. Bg2 *"
    cards = repertoire.positions(io.StringIO(pgn), chess.WHITE)
    b = chess.Board()
    for move in ("Nf3", "d5", "g3", "Nf6"):
        b.push_san(move)
    assert {uci for epd, uci in cards if epd == b.epd()} == {"f1g2", "d2d4"}


def test_first_deviation_uses_the_players_side(tmp_path, monkeypatch):
    monkeypatch.setattr(config.settings, "library_dir", str(tmp_path))
    game = chess.pgn.read_game(io.StringIO("1. e4 e5 2. Nf3 Nc6 3. Bc4 Nf6 *"))
    assert repertoire.first_deviation(game, "white") == {}
    card = repertoire.first_deviation(game, "black")
    assert card["played"] == "3...Nf6"
    assert repertoire.answer(card["fen"], "Bc5")["correct"]
