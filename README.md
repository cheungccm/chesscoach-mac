# chesscoach-mac

Chess Analyser is a native macOS app built with Swift and SwiftUI.
The repository also includes the Python edition from [chesscoach](https://github.com/amryounis/chesscoach).

[Swift source](native/Sources) · [GPL-3.0-or-later license](LICENSE)

Review your chess games on your Mac. Stockfish 19 finds mistakes and calculates
the best replies. The app shows why a move lost material or allowed mate, and
lets you replay the move you played and the line Stockfish preferred.

**[Download Chess Analyser for Apple Silicon](https://github.com/cheungccm/chesscoach-mac/releases/latest/download/Chess-Analyser-macOS-arm64.zip)**

Requires an M-series Mac with macOS 14 or later. Unzip the file and open
**Chess Analyser**. Stockfish is included. The app has an ad hoc signature.
Apple has not notarized this release. If macOS blocks it, use **Privacy &
Security → Open Anyway** after checking that you trust the download.

- **Game review.** Open a PGN or try the built-in example. Select your colour
  and choose **Analyse with Stockfish**. Select a mistake to see its cause, the
  reply that exploits it, and a better move. Replay either line on the board.
- **Mistake practice.** Review games for your colour. The app uses your last
  20 such reviews to find repeated errors. Try a better move before you reveal
  the answer.
- **Opening trainer.** Open **Guided** to learn the Italian Game as White or the
  Queen’s Gambit Declined as Black. Click the highlighted piece and its
  destination, drag it, or enter its move. The trainer plays the opponent’s
  reply. Use **From memory** to practise the same line without move hints.
  Open **Repertoire** to import your own PGN, review due positions, or practise
  the first move in your game that differs from a saved line.
- **Lichess.** Enter a public username to check recent games and import the standard games.
  Use **Export full PGN** to save all available completed public games to a
  file. The export includes variants. The importer skips games that use other
  chess rules. Games already on your Mac work offline.
- **Local explanations.** Choose **Set up Ollama…** in the sidebar. The app
  checks whether Ollama is running and guides you through installation if
  needed. Choose **Download Qwen (398 MB)** once. When the app shows **Ollama
  is ready**, select a reviewed move and choose **Explain with Ollama**.
  Stockfish supplies the moves and grades.

The Swift app saves games and training progress in
`~/Library/Application Support/Chess Analyser Swift/`. You can use PGN files
to bring games across from the Python edition.

### Build the Swift app

Use Swift 6 or newer on macOS. Install Stockfish 19 with Homebrew. From the
repository root, run these commands.

```sh
brew install stockfish
native/test-macos.sh
native/package-macos.sh
```

The package script creates `dist/Chess-Analyser-macOS-arm64.zip`. It includes
the engine, its corresponding source, and the license files. To run from
source, use `swift run --package-path native ChessAnalyser`. Set
`CHESS_TEST_LICHESS=1` or `CHESS_TEST_OLLAMA=1` to enable the live tests.

The native app uses [Stockfish](https://github.com/official-stockfish/Stockfish),
[ChessKit](https://github.com/chesskit-app/chesskit-swift), and the
[Lichess game export API](https://lichess.org/api#tag/Games/operation/apiGamesUser).
The Python edition and its upstream guide follow.

## Python edition for Mac

Double-click **Chess Analyser.command** in Finder. The launcher uses the project’s Python environment, Stockfish, and Ollama with Qwen2.5 0.5B. Local analysis and opening practice work after the dependencies are installed. The game download requires an internet connection.

- **Review a game.** Open a PGN from Chess.com or Lichess in **Review**. Select your colour and start the review. Select a mistake to compare your move, the opponent’s reply, and the engine line.
- **Download games.** In **Games → Import**, select Lichess and enter a public username. Use **Find games** to select games for your library. Use **Export all Lichess games to PGN** to save the complete archive to a file you choose. The full export streams directly to disk. A failed export preserves an existing file. Public games need no token.
- **Practise mistakes.** In **Practice → Recommended practice**, replay the tactical problem that occurred in the most games among your last 20 reviewed games. Until a pattern occurs in two games, practice starts with your most serious errors.
- **Train openings.** In **Openings → Train repertoire**, select a colour. Play a move on the board or enter it in chess notation. Use **Add repertoire PGN** to add your lines and variations for that colour. Each saved alternative counts. Use **Train a deviation from the open game** to find the first saved position where your move differed. Stockfish grades move quality separately.
- **Repeat a position.** A missed or revealed opening move returns after five minutes. Correct answers return after one day, then at longer intervals, up to 32 days.

The launcher stores settings, game files, and training progress under `~/Library/Application Support/Chess Analyser/chesscoach/`. PGNs are in `games/`. The local model can make wording errors. Use the displayed engine variations to check a comment.

This edition extends the GPL-licensed chesscoach project. The original guide follows. [Upstream project](https://github.com/amryounis/chesscoach) · [Lichess game export API](https://lichess.org/api#tag/Games/operation/apiGamesUser)

# chesscoach

An offline chess coach that explains your games the way an annotated games
book does: few comments, on the moments that matter, in plain language.
Stockfish finds the moves; a language model only puts the facts into words,
and every fact it states about the pieces is checked on the board first.

![Reviewing a game: 8...Bg4 was a mistake; the better move g5 in green](docs/review.png)

## What it does

- **Review a game**: Stockfish analyses every move, the coach comments on
  the critical moments, with move marks (?! ? ??, judged as Lichess judges
  them), accuracy, an evaluation graph, *Show the better move*, how hard each
  error was to see, and a game summary
- **Explain this position**: a coach's sheet written from the board and
  Stockfish (material and pawns, kings, pieces, threats, candidate moves,
  moves to avoid), drawn on the board; the model adds only the plans
- **Ask the coach** ("Why not Nd2?"), and **All moves** with a verdict each
- **Play** against Maia at your rating, with hints a step at a time and a
  blunder alert; **Practice** your own mistakes as exercises
- **Openings** explorer, **Set up a position**, **Import** from Lichess and
  Chess.com, **Read aloud**, annotated PGN export
- Runs on your computer with Ollama, or with an online model and your own
  key (Google Gemini has a free one), checked on the board the same way

![Explain this position: the c5 pawn has no defender, and the f8 bishop is aimed at it](docs/explain.png)

## Install on Windows

1. Download `chesscoach-setup-<version>.exe` from
   [Releases](https://github.com/amryounis/chesscoach/releases) and run it.
   Windows may warn that the installer isn't signed: **More info** →
   **Run anyway**. It installs for your user only and brings Stockfish.
2. On first start, a short setup asks who writes the coach's words:
   - **Ollama** on your computer (nothing leaves it): install it from
     [ollama.com](https://ollama.com/download), then press *Download the
     model* in the setup (qwen3:14b, about 9 GB, for a 12 GB graphics card), or
   - **an online model**: a free Google Gemini key from
     [aistudio.google.com/apikey](https://aistudio.google.com/apikey).
     (A ChatGPT subscription is not an OpenAI API key.)

Maia (human-like play) isn't in the installer; everything else works
without it. Found a problem? Use **Report a problem** at the bottom right
of the window.

## From source (any system)

```
git clone https://github.com/amryounis/chesscoach
cd chesscoach
pip install -e ".[gui,advanced]"
chesscoach gui
```

You need Python 3.10+, [Stockfish](https://stockfishchess.org/download/),
and Ollama with a model (`ollama pull qwen3:14b`) or an online key.

## Why it can be trusted

Small language models can't calculate chess and invent pieces and pins. So
chesscoach never asks them to: Stockfish and code work out the facts (what a
move captured, what it left undefended, what each side threatens), code
writes the verdict, and the model only phrases it. Each sentence is then
checked on the board; a false one is rewritten once or removed. Opinions
such as "a strong attack" can't be checked, and the app says so.

## More

- [The full guide](docs/guide.md): every feature, the online model and its
  privacy, the opening study, the command line, the answer keys
- [Development](docs/development.md): tests, the installer build, the code
  layout

GPL-3.0-or-later. Uses python-chess and chessground (Lichess's board), both GPL-3.0.
