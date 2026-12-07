// chesscoach front end. All chess logic lives in Python; this file only
// shows positions, sends moves, and renders what the coach wrote.
import { Chessground } from "./vendor/chessground.min.js";

const $ = (id) => document.getElementById(id);
const api = () => window.pywebview.api;

// ---------------------------------------------------------------- helpers

const FIGURINES = { K: "♔", Q: "♕", R: "♖", B: "♗", N: "♘" };
const figurine = (san) => san.replace(/[KQRBN]/g, (p) => FIGURINES[p]);
// In sentences only the piece letters of moves become figurines ("Black" stays).
const figurineText = (text) => text.replace(
  /(^|[^A-Za-z])([KQRBN])(?=[a-h1-8]?x?[a-h][1-8])/g, (_, pre, p) => pre + FIGURINES[p]);

const PRAISE = new Set(["found the only good move", "punished the opponent's mistake",
                        "delivered checkmate"]);
function markOf(mv) {
  if (["!!", "!", "!?", "?!", "?", "??"].includes(mv.mark)) return mv.mark;
  switch (mv.label) {
    case "Blunder": return "??";
    case "Mistake": return "?";
    case "Inaccuracy": return "?!";
    case "Excellent": return PRAISE.has(mv.reason) ? "!" : "";
    default: return "";
  }
}
const JUDGMENT_TEXT = {
  Blunder: "Blunder", Mistake: "Mistake", Inaccuracy: "Inaccuracy",
  Good: "Good move", Excellent: "Excellent", Book: "Opening theory",
};
const BAD = new Set(["Inaccuracy", "Mistake", "Blunder"]);
// Tactical motifs (motifs.py), found by code in the engine's lines.
const MOTIFS = { mate: "a forced mate", back_rank_mate: "a back-rank mate", double_check: "a double check",
  fork: "a fork", pin: "a pin", skewer: "a skewer", discovered_attack: "a discovered attack",
  hanging_piece: "a hanging piece", capturing_defender: "taking a defender", sacrifice: "a sacrifice",
  promotion: "a promotion", advanced_pawn: "an advanced pawn" };
function tacticsHtml(mv) {
  const t = mv.tactics || {};
  const say = (xs) => (xs || []).map((x) => MOTIFS[x] || x).join(", ");
  const parts = [];
  if ((t.allowed || []).length) parts.push(`<span><b>Allowed</b> ${esc(say(t.allowed))}</span>`);
  if ((t.missed || []).length) parts.push(`<span><b>The engine had</b> ${esc(say(t.missed))}</span>`);
  return parts.length ? `<p class="tactics" title="Tactical motifs found by code in the engine's lines">${parts.join(" · ")}</p>` : "";
}
// How hard the better move was to find, and forced lines (difficulty.py).
const LEVEL_TEXT = { plain: "In plain sight: a two-move look already shows the better move.",
                     middle: "Partly hidden: a two-move look shows only part of why the better move is better.",
                     deep: "Hard to see: the better move only proves itself several moves deep." };
function difficultyHtml(mv) {
  const d = mv.difficulty || {};
  let html = "";
  if (d.level) {
    const rest = (d.text || "").replace(/^[^:]+:\s*/, "");
    html += `<p class="difficulty d-${d.level}" title="Measured: a 2-move Stockfish search against the full search, and what Maia (players at your rating) plays"><b>${esc(d.label)}.</b> ${esc(figurineText(rest))}</p>`;
  }
  for (const f of mv.forced || []) html += `<p class="forced">${esc(figurineText(f))}</p>`;
  return html;
}
// Said under every comment, so no one reads the model's opinions as verified.
const CHECKED_NOTE = `<div class="checked scope" title="Checked: pieces on squares, attacks and defences between named pieces, pins, forks, king shelter, files opened, material, legal moves. Not checked: judgements such as strong, weak, active or the initiative, and wording the checker does not recognise.">Facts about the pieces were checked against the board; judgements are the coach's opinion.</div>`;

function winPctWhite(cp, mate) {
  if (mate !== null && mate !== undefined) return mate > 0 ? 100 : mate < 0 ? 0 : 50;
  if (cp === null || cp === undefined) return 50;
  return 50 + 50 * (2 / (1 + Math.exp(-0.00368208 * cp)) - 1);
}

const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
const sqs = (uci) => [uci.slice(0, 2), uci.slice(2, 4)];
const isCheck = (san) => /[+#]$/.test(san || "");
const other = (c) => (c === "white" ? "black" : "white");
// The king in check after a move: the opponent's. Given as a colour, the
// board highlights that king whatever side it thinks is to move.
const checkedSide = (mv) => (mv && isCheck(mv.san) ? other(mv.color) : false);

function toast(text, ms = 3200) {
  const t = $("toast");
  t.textContent = text;
  t.hidden = false;
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => (t.hidden = true), ms);
}

async function call(name, ...args) {
  const res = await api()[name](...args);
  if (res && res.error) {
    toast(res.error, 5000);
    return null;
  }
  return res;
}

// ---------------------------------------------------------------- board

const START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1";

// ---- the look (Settings): a data-theme attribute the CSS keys on. Kept in
// this browser too, so the app opens in it without a flash of the default.
const THEMES = ["auto", "classic", "night", "parchment"];
function applyTheme(name) {
  const t = THEMES.includes(name) ? name : "auto";
  document.documentElement.setAttribute("data-theme", t);
  try { localStorage.setItem("theme", t); } catch (e) { /* storage off */ }
}
try { applyTheme(localStorage.getItem("theme") || "auto"); } catch (e) { applyTheme("auto"); }
const board = Chessground($("board"), {
  fen: START,
  coordinates: true,
  animation: { duration: 180 },
  movable: { free: false, color: undefined },
  premovable: { enabled: false },
  drawable: {
    enabled: true, visible: true,
    // the opponent's threat: a dashed arrow (see .cg-shapes rule in app.css)
    brushes: {
      threat: { key: "t", color: "#c4570a", opacity: 0.9, lineWidth: 8 },
      // what a move does (code facts): attack, defence, a piece left loose
      attack: { key: "at", color: "#c2362b", opacity: 0.8, lineWidth: 9 },
      defend: { key: "df", color: "#2f7d4f", opacity: 0.8, lineWidth: 9 },
      loose: { key: "lo", color: "#d06a1f", opacity: 0.9, lineWidth: 9 },
      played: { key: "pl", color: "#2f5f6e", opacity: 0.5, lineWidth: 7 },
    },
  },
  highlight: { lastMove: true, check: true },
});

let orientation = "white";
function setOrientation(o) {
  orientation = o;
  board.set({ orientation: o });
  $("eval").classList.toggle("flipped", o === "black");
  renderPlayers();
}

function setEval(pctWhite) {
  $("eval-fill").style.height = `${pctWhite}%`;
}

// ---------------------------------------------------------------- tabs

let tab = "review";
document.querySelectorAll(".tabs button").forEach((b) =>
  b.addEventListener("click", () => showTab(b.dataset.tab)));
document.querySelectorAll("input[name=color]").forEach((r) =>
  r.addEventListener("change", () => { if (!P.state) renderPlayBoard(); }));

function showTab(name) {
  tab = name;
  document.querySelectorAll(".tabs button").forEach((b) =>
    b.setAttribute("aria-selected", String(b.dataset.tab === name)));
  $("panel-review").hidden = name !== "review";
  $("panel-play").hidden = name !== "play";
  $("panel-practice").hidden = name !== "practice";
  $("panel-games").hidden = name !== "games";
  $("panel-openings").hidden = name !== "openings";
  // Move buttons belong to the review; copy and paste work everywhere.
  document.querySelectorAll("#nav [data-nav], #nav .nav-gap").forEach((b) => (b.hidden = name !== "review"));
  if (name !== "review" && name !== "play") showOpening(null);
  OPEN.shown = "";                     // the new tab shows its own game's opening
  $("eval").classList.toggle("off", name !== "review");
  if (name === "review") renderReviewBoard();
  else if (name === "practice") openPractice();
  else if (name === "games") { renderGamesBoard(); openGames(); }
  else if (name === "openings") { if (recall.active) drawRecall(); else { renderExplorerBoard(); explore(); } }
  else {
    renderPlayBoard();
    if (!P.state) showOpponent();       // Maia may have been set up since
  }
}

// ---------------------------------------------------------------- review

const R = { game: null, reviewed: false, cursor: -1, compare: false, polling: null,
            answers: {}, asking: false, node: null, view: "moves", games: [],
            running: false, follow: true, live: null };   // live: [cp, mate] per position while reviewing

// A finished review onto the open game: a new one, or one kept from before.
function applyReview(res) {
  const along = (R.game.moves || []).map((m) => m.opening_now || null);   // the review's moves don't carry it
  res.moves.forEach((m, i) => { if (m.opening_now === undefined) m.opening_now = along[i] || null; });
  R.game.moves = res.moves;
  R.game.summary = res.summary || [];
  R.game.patterns = res.patterns || R.game.patterns || [];
  R.game.models = res.models || [];
  R.game.accuracy = res.accuracy || {};
  R.game.stats = res.stats || {};
  R.reviewed = true;
  X.loaded = null;                // the practice list follows the latest review
  renderGraph();
  // The coach's comments are now part of the game: read them in the
  // Annotations pane, alongside the annotator's when the PGN had them.
  $("viewtabs").hidden = !R.game.tree;
  $("view-table").hidden = false;
  $("view-summary").hidden = false;
  renderNotes();
  if (R.game.tree) setView("notes");
  $("save-report").hidden = false;
  $("save-annotated").hidden = false;
  if (res.side) $("review-side").value = res.side;
  renderMoments();
}

function loadSummary(summary) {
  R.game = summary;
  R.reviewed = false;
  R.cursor = -1;
  R.compare = false;
  R.answers = {};
  R.node = null;
  if (summary.games) R.games = summary.games;
  renderGamePick(summary.index || 0);
  const tree = summary.tree;
  $("viewtabs").hidden = !(tree && tree.annotated);   // shown for every reviewed game too
  $("view-table").hidden = true;
  $("view-summary").hidden = true;
  setView(tree && tree.annotated ? "notes" : "moves");
  $("ask").hidden = false;
  const h = summary.headers;
  $("game-title").textContent = !summary.moves.length && h.Event && h.Event !== "?"
    ? h.Event : `${h.White || "?"} – ${h.Black || "?"}`;
  const bits = [h.Result, h.Event && h.Event !== "?" ? h.Event : "", h.Date && !h.Date.includes("?") ? h.Date : ""];
  const full = Math.ceil(summary.moves.length / 2);
  $("game-sub").textContent = summary.moves.length
    ? bits.filter(Boolean).join(", ") + `. ${full} moves.` + helpText(summary.help)
    : `${summary.start_fen.split(" ")[1] === "w" ? "White" : "Black"} to move. A position without moves: explain it, or ask the coach about it.`;
  $("review-controls").hidden = !summary.moves.length;
  $("save-report").hidden = true;
  $("save-annotated").hidden = true;
  $("moments").hidden = true;
  $("review-side").value = summary.side || guessSide(h);
  setOrientation(($("review-side").value === "black") ? "black" : "white");
  renderMoveList();
  renderNotes();
  renderGraph();
  renderReviewBoard();
  renderCoach();
  renderAsk();
  if (summary.review) {               // reviewed before: show that review
    applyReview(summary.review);
    goTo(-1);
    const when = (summary.review.reviewed_at || "").replace("T", " ").slice(0, 16);
    toast(`Showing the review from ${when || "before"}. "Review game" redoes it.`, 5000);
  }
}

// Help the player took in a game played here (hints, blunder alerts).
function helpText(help) {
  if (!help || !help.length) return "";
  const hinted = help.filter((h) => h.hint);
  const alerted = help.filter((h) => h.alerts.length);
  const parts = [];
  if (hinted.length) {
    const full = hinted.filter((h) => h.hint >= 4).length;
    parts.push(`hints on ${hinted.length} move${hinted.length === 1 ? "" : "s"}`
      + (full ? ` (the move shown ${full === hinted.length ? "each time" : `on ${full}`})` : ""));
  }
  if (alerted.length) {
    const n = alerted.length, changed = alerted.filter((h) => h.changed).length;
    const each = n === 1 ? "" : " each time";
    const what = changed === n ? `you changed your move${each}`
      : changed === 0 ? `you played the move anyway${each}`
      : `you changed your move ${changed} of ${n} times`;
    parts.push(`the blunder alert spoke ${n} time${n === 1 ? "" : "s"} and ${what}`);
  }
  return ` Help taken: ${parts.join("; ")}.`;
}

// ---- a file with many games: pick one

function renderGamePick(index) {
  const sel = $("game-pick");
  sel.hidden = R.games.length < 2;
  if (sel.hidden) return;
  sel.innerHTML = R.games.map((g) => `<option value="${g.index}">${g.index + 1}. ${esc(g.white)} – ${esc(g.black)} ${esc(g.result)}${g.annotated ? " ✎" : ""}</option>`).join("");
  sel.value = String(index);
}
$("game-pick").addEventListener("change", async () => {
  const res = await call("select_game", Number($("game-pick").value));
  if (res) loadSummary(res);
});

let settingsCache = null;
function guessSide(h) {
  // your name in Settings, or your Lichess / Chess.com name
  const mine = (settingsCache && settingsCache.my_names) || [];
  if (mine.includes((h.White || "").toLowerCase())) return "white";
  if (mine.includes((h.Black || "").toLowerCase())) return "black";
  return "both";
}

function renderPlayers() {
  const h = R.game ? R.game.headers : null;
  let top = "", bottom = "";
  if (tab === "review" && h) {
    const w = `<b>${esc(h.White || "White")}</b>`, b = `<b>${esc(h.Black || "Black")}</b>`;
    [top, bottom] = orientation === "white" ? [b, w] : [w, b];
  } else if (tab === "play" && P.state) {
    const me = `<b>${esc((settingsCache && settingsCache.player_name) || "You")}</b>`;
    const opp = `<b>${esc(P.state.opponent)}</b>`;
    [top, bottom] = [opp, me];
  }
  $("player-top").innerHTML = top;
  $("player-bottom").innerHTML = bottom;
}

// ---- the opening the game is in: under the board, in Review and Play.
// Named by position (Python), so a transposition gets the right name. A new
// name is highlighted, and said aloud when the speaker is on.
const OPEN = { shown: "", speak: false, cursor: -2 };
try { OPEN.speak = localStorage.getItem("speakOpenings") === "1"; } catch (e) { /* storage off */ }
$("speak-openings").setAttribute("aria-pressed", String(OPEN.speak));
$("speak-openings").addEventListener("click", () => {
  OPEN.speak = !OPEN.speak;
  $("speak-openings").setAttribute("aria-pressed", String(OPEN.speak));
  try { localStorage.setItem("speakOpenings", OPEN.speak ? "1" : "0"); } catch (e) { /* storage off */ }
  if (OPEN.speak && OPEN.shown) say(OPEN.shown);
});
// ---- speech (Windows' own voices, offline). Everything said for one step
// (a new opening, then the comment) is queued together; the next step
// interrupts it. Moves are said in words: "Nxe5+" -> "knight takes e5, check".
const SPEECH = { pending: [], timer: null };
const PIECE_WORDS = { K: "king", Q: "queen", R: "rook", B: "bishop", N: "knight" };
const FIG_LETTER = { "♔": "K", "♕": "Q", "♖": "R", "♗": "B", "♘": "N", "♚": "K", "♛": "Q", "♜": "R", "♝": "B", "♞": "N" };
function spoken(text) {
  return String(text)
    .replace(/[♔♕♖♗♘♚♛♜♝♞]/g, (c) => FIG_LETTER[c])
    .replace(/\*\*/g, "")
    .replace(/\b\d+\.(\.\.)?\s*(?=[KQRBNa-hO])/g, "")              // move numbers
    .replace(/\bO-O-O\b([+#]?)/g, (_, c) => "castles queenside" + (c === "#" ? ", checkmate" : c ? ", check" : ""))
    .replace(/\bO-O\b([+#]?)/g, (_, c) => "castles kingside" + (c === "#" ? ", checkmate" : c ? ", check" : ""))
    .replace(/\b([KQRBN])?([a-h])?([1-8])?(x)?([a-h][1-8])(?:=([QRBN]))?([+#])?(?![\w])/g,
      (m, p, f, r, x, to, promo, chk) => {
        if (!p && !x && !promo && !chk && !f) return m;                  // a bare square stays as it is
        const who = p ? PIECE_WORDS[p] : (f && x ? f : "");
        const words = [who, x ? "takes" : "", to, promo ? `promotes to ${PIECE_WORDS[promo]}` : ""]
          .filter(Boolean).join(" ");
        return words + (chk === "#" ? ", checkmate" : chk === "+" ? ", check" : "");
      });
}
window.__spoken = spoken;                    // for the page tests
function pickVoice() {
  try {
    const voices = window.speechSynthesis.getVoices();
    let want = "";
    try { want = localStorage.getItem("voice") || ""; } catch (e) { /* storage off */ }
    return voices.find((v) => v.name === want)
      || voices.find((v) => /^en/i.test(v.lang) && /natural|aria|jenny|guy/i.test(v.name))
      || voices.find((v) => /^en/i.test(v.lang)) || null;
  } catch (e) { return null; }
}
function say(text) {
  if (!text) return;
  SPEECH.pending.push(spoken(text));
  SPEECH.last = SPEECH.pending.join(" ");           // what is about to be said (tests read it)
  if (!window.speechSynthesis) return;
  clearTimeout(SPEECH.timer);
  SPEECH.timer = setTimeout(flushSpeech, 0);
}
function flushSpeech() {
  SPEECH.timer = null;
  try {
    window.speechSynthesis.cancel();
    const voice = pickVoice();
    for (const t of SPEECH.pending.splice(0)) {
      const u = new SpeechSynthesisUtterance(t);
      u.lang = voice ? voice.lang : "en-US";
      if (voice) u.voice = voice;
      window.speechSynthesis.speak(u);
    }
  } catch (e) { SPEECH.pending = []; /* no voice: the text is on screen */ }
}
function hush() {
  SPEECH.pending = [];
  try { if (window.speechSynthesis) window.speechSynthesis.cancel(); } catch (e) { /* nothing to stop */ }
}

// ---- the coach's comments read aloud (Review), as chess.com's game review does
const READ = { on: false, game: null, cursor: -2 };
try { READ.on = localStorage.getItem("readComments") === "1"; } catch (e) { /* storage off */ }
function commentSpeech(mv) {
  const text = Object.values(mv.annotations || {})[0];
  if (!text) return "";
  const lines = text.split(/\n+/).map((l) => l.trim()).filter(Boolean)
    .filter((l) => !/^\*\*assessment/i.test(l))
    .map((l) => l.replace(/^\*\*what happened\*\*:?\s*/i, "").replace(/^\*\*(.+?)\*\*:?\s*/, "$1: "));
  const label = JUDGMENT_TEXT[mv.label] || mv.label || "";
  const d = mv.difficulty && mv.difficulty.text ? [mv.difficulty.text] : [];
  return [`${mv.move_label}. ${label}.`, ...lines, ...d].join(" ");
}
function readComment(force = false) {
  if (!READ.on || !R.game || !R.reviewed || R.node !== null || R.cursor < 0) return;
  const mv = R.game.moves[R.cursor];
  if (!mv || (!force && READ.game === R.game && READ.cursor === R.cursor)) return;
  READ.game = R.game;
  READ.cursor = R.cursor;
  const text = commentSpeech(mv);
  if (text) say(text);
}
function setRead(on) {
  READ.on = on;
  $("speak-comments").setAttribute("aria-pressed", String(on));
  try { localStorage.setItem("readComments", on ? "1" : "0"); } catch (e) { /* storage off */ }
  if (on) readComment(true); else hush();
}
function showOpening(op, announce) {
  const el = $("opening-now");
  el.hidden = !op;
  if (!op) { OPEN.shown = ""; return; }
  if (op.name === OPEN.shown) return;
  OPEN.shown = op.name;
  $("opening-name").innerHTML = `<span class="eco">${esc(op.eco)}</span>${esc(op.name)}`;
  $("opening-name").title = `${op.eco} ${op.name}`;
  if (!announce) return;
  el.classList.add("new");
  clearTimeout(showOpening.timer);
  showOpening.timer = setTimeout(() => el.classList.remove("new"), 2500);
  if (OPEN.speak) say(op.name);
}
function reviewOpening() {
  if (!R.game) return showOpening(null);
  if (R.node !== null) return;                   // in a variation: keep the main line's
  const op = R.cursor < 0 ? R.game.start_opening : R.game.moves[R.cursor].opening_now;
  // said aloud only when stepping forward onto it, not while jumping about
  // or while a running review moves the board
  const forward = R.cursor === OPEN.cursor + 1 && !(R.running && R.follow);
  OPEN.cursor = R.cursor;
  showOpening(op, forward);
}

function renderReviewBoard() {
  if (tab !== "review") return;
  renderPlayers();
  reviewOpening();
  board.set({ movable: { color: undefined, dests: new Map() } });
  if (!R.game) {
    board.set({ fen: START, lastMove: undefined, check: false });
    board.setAutoShapes([]);
    setEval(50);
    return;
  }
  if (R.node !== null) {
    // a move in one of the annotator's variations
    const n = treeNode(R.node);
    board.set({ fen: n.fen, lastMove: n.uci ? sqs(n.uci) : undefined,
                turnColor: n.fen.split(" ")[1] === "w" ? "white" : "black",
                check: isCheck(n.san) ? (n.fen.split(" ")[1] === "w" ? "white" : "black") : false });
    board.setAutoShapes(noteShapes(n));
    setEval(50);
    return;
  }
  const mv = R.cursor >= 0 ? R.game.moves[R.cursor] : null;
  const threat = R.reviewed && mv && mv.threat && mv.threat.uci ? sqs(mv.threat.uci) : null;
  if (mv && R.compare && mv.best_uci) {
    // the position before the move: what was played (red) vs the engine
    // (green), and what the opponent was threatening (dashed)
    board.set({ fen: mv.fen_before, lastMove: undefined, check: false });
    const [pf, pt] = sqs(mv.uci), [bf, bt] = sqs(mv.best_uci);
    const shapes = [{ orig: pf, dest: pt, brush: "red" }, { orig: bf, dest: bt, brush: "green" }];
    if (mv.plan && mv.plan.idea_uci) {           // the idea the engine's move prepares
      const [i1, i2] = sqs(mv.plan.idea_uci);
      shapes.push({ orig: i1, dest: i2, brush: "blue" });
    }
    if (threat) shapes.push({ orig: threat[0], dest: threat[1], brush: "threat" });
    board.setAutoShapes(shapes.concat(factShapes()));
  } else {
    board.set({
      fen: mv ? mv.fen_after : R.game.start_fen,
      lastMove: mv ? sqs(mv.uci) : undefined,
      turnColor: mv ? (mv.color === "white" ? "black" : "white") : "white",
      check: checkedSide(mv),
    });
    // A threat the move ignored still stands after it: show it there too.
    const shapes = threat && mv.threat.ignored
      ? [{ orig: threat[0], dest: threat[1], brush: "threat" }] : [];
    // pointing at a line of the coach's sheet: only what that line says
    board.setAutoShapes(R.sheetHover ? sheetShapes()
      : shapes.concat(moveShapes(mv, shapes), factShapes(), noteShapes(mainNode(R.cursor)),
                      sheetShapes()));
  }
  const ev = evalAt(R.cursor);
  setEval(ev === null ? 50 : ev);
  markGraph();
}

function moveCell(mv, i, current, onPick, reviewed) {
  const b = document.createElement("button");
  b.className = "mv";
  b.setAttribute("role", "option");
  if (i === current) { b.classList.add("current"); b.setAttribute("aria-selected", "true"); }
  if (reviewed && mv.book) b.classList.add("book");
  if (reviewed && mv.reason) b.classList.add("moment");
  b.innerHTML = esc(figurine(mv.san));
  const m = reviewed ? markOf(mv) : "";
  if (m) b.innerHTML += `<span class="mark j-${mv.label}">${m}</span>`;
  b.title = reviewed && mv.label ? `${JUDGMENT_TEXT[mv.label] || mv.label}${mv.reason ? " — " + mv.reason : ""}` : "";
  if (onPick) b.addEventListener("click", () => onPick(i));
  return b;
}

function fillMoveGrid(el, moves, current, onPick, reviewed) {
  el.innerHTML = "";
  if (!moves.length) return;
  let i = 0;
  if (moves[0].color === "black") {            // game starting with Black to move
    el.append(numCell(moves[0].move_label), document.createElement("span"));
  }
  for (; i < moves.length; i++) {
    const mv = moves[i];
    if (mv.color === "white") el.append(numCell(mv.move_label));
    el.append(moveCell(mv, i, current, onPick, reviewed));
  }
  const cur = el.querySelector(".current");
  if (cur) cur.scrollIntoView({ block: "nearest" });
}
function numCell(label) {
  const s = document.createElement("span");
  s.className = "num";
  s.textContent = label.split(".")[0] + ".";
  return s;
}

function renderMoveList() {
  const el = $("movelist");
  // a pasted position has no moves: the list takes no room from the answers
  el.classList.toggle("no-moves", !R.game || !R.game.moves.length);
  if (!R.game) { el.innerHTML = ""; return; }
  fillMoveGrid(el, R.game.moves, R.cursor, goTo, R.reviewed);
}

function goTo(i) {
  if (!R.game) return;
  if (R.view === "summary") setView(R.lastView || "notes");   // a move: show it with its comment
  if (R.running && R.follow) {            // the player took over the board
    R.follow = false;
    $("follow-review").hidden = false;
  }
  R.cursor = Math.max(-1, Math.min(R.game.moves.length - 1, i));
  R.node = null;
  R.compare = false;
  R.facts = null;                    // set again by the move's facts panel
  renderMoveList();
  markNotes();
  markAnalysis();
  renderReviewBoard();
  renderCoach();
  renderMoments();
  renderAsk();
  $("coach-scroll").scrollTop = 0;   // a move opens on its comment
}

// A move inside one of the annotator's variations.
function goToNode(id) {
  const n = treeNode(id);
  if (!n) return;
  if (n.main) return goTo(n.ply);
  R.node = id;
  R.compare = false;
  R.facts = null;
  markNotes();
  renderReviewBoard();
  renderCoach();
  renderAsk();
  $("coach-scroll").scrollTop = 0;
}

function renderMoments() {
  const el = $("moments");
  if (!R.reviewed) { el.hidden = true; return; }
  const ms = R.game.moves.filter((m) => m.reason);
  el.hidden = false;
  el.innerHTML = ms.length ? "<span>Critical moments</span>" : "<span>No critical moments for this side.</span>";
  for (const m of ms) {
    const b = document.createElement("button");
    b.innerHTML = `${esc(figurine(m.move_label))}<span class="mark j-${m.label}">${markOf(m)}</span>`;
    b.title = m.reason;
    if (m.ply === R.cursor) b.classList.add("on");
    b.addEventListener("click", () => goTo(m.ply));
    el.append(b);
  }
  const errors = ms.filter((m) => BAD.has(m.label)).length;
  if (errors) {
    const b = document.createElement("button");
    b.className = "practice-link";
    b.textContent = `Practise ${errors === 1 ? "this move" : `these ${errors} moves`}`;
    b.title = "Replay the positions and find a better move";
    b.addEventListener("click", () => {
      document.querySelector("input[name=pscope][value=game]").checked = true;
      X.loaded = null;
      showTab("practice");
    });
    el.append(b);
  }
}

// The model's text arrives as "**Heading**: text" lines. The judgment is
// shown separately, so the Assessment line is dropped.
function renderAnnotation(text) {
  const out = [];
  let list = null;                       // "- " lines: one list until the next non-item
  let sec = "";                          // the sheet's section: its colour
  const inline = (s) => esc(s).replace(/\*\*(.+?)\*\*/g, "<b>$1</b>");
  const close = () => { if (list) { out.push(`<ul class="sheet${sec}">${list.join("")}</ul>`); list = null; } };
  const secOf = (h) => /^candidate/i.test(h) ? " sec-candidate" : /^moves to avoid/i.test(h) ? " sec-avoid"
    : /^threats/i.test(h) ? " sec-threats" : /^plans/i.test(h) ? " sec-plans" : "";
  for (const raw of text.split(/\n+/)) {
    const line = raw.trim();
    if (!line) continue;
    if (line.startsWith("- ")) { (list = list || []).push(`<li>${inline(line.slice(2))}</li>`); continue; }
    close();
    const m = line.match(/^\*\*(.+?)\*\*:?\s*(.*)$/);
    if (m && /assessment/i.test(m[1])) continue;
    if (m && /what happened/i.test(m[1])) out.push(`<p>${inline(m[2])}</p>`);
    else if (m && !m[2]) { sec = secOf(m[1]); out.push(`<p class="sheet-head${sec}">${esc(m[1])}</p>`); }   // a section of the sheet
    else if (m) out.push(`<p><b>${esc(m[1])}.</b> ${inline(m[2])}</p>`);
    else out.push(`<p>${inline(line)}</p>`);
  }
  close();
  return out.join("");
}

// What to do next, in the status bar (it was a paragraph in the comment
// panel): one line, gone while a review runs.
function statusHint(text, summaryLink = false) {
  const el = $("sb-hint");
  el.textContent = text;
  if (summaryLink) {
    const a = document.createElement("a");
    a.href = "#"; a.textContent = "Summary"; a.id = "to-summary";
    a.addEventListener("click", (e) => { e.preventDefault(); setView("summary"); });
    el.append(" The game summary is in the ", a, " tab.");
  }
}

function renderCoach() {
  readComment();
  const el = $("coach");
  statusHint("");
  if (!R.game) {
    el.innerHTML = "";
    statusHint("Open a game to review it: the coach comments on the moments that decided it.");
    return;
  }
  if (R.node !== null) {
    const n = treeNode(R.node);
    el.innerHTML = `<div class="move">${esc(figurine(n.move_label))}<span class="judgment">${n.nags.map((g) => esc(g.glyph)).join(" ")}</span></div>`
      + `<p class="empty">A move in one of the annotator's variations, not played in the game. The arrow keys follow the variation; the game's moves bring you back.</p>`;
    R.facts = null;
    return;
  }
  if (R.cursor < 0) {
    el.innerHTML = "";
    if (R.reviewed) statusHint("Pick a critical moment, or step through with the arrow keys.", true);
    else statusHint("Choose whose moves to comment on, then Review game.");
    R.facts = null;
    return;
  }
  const mv = R.game.moves[R.cursor];
  const mark = R.reviewed ? markOf(mv) : "";
  let html = `<div class="move">${esc(figurine(mv.move_label))}${mark ? `<span class="j-${mv.label}">${mark}</span>` : ""}`;
  if (R.reviewed) html += `<span class="judgment j-${mv.label}">${esc(JUDGMENT_TEXT[mv.label] || mv.label)}</span>`;
  html += `</div>`;
  if (!R.reviewed) {
    el.innerHTML = html + openingHtml(mv) + notesHtml(mv);
    statusHint("Review the game to see the coach's comments.");
    return;
  }
  html += `<div class="verdict">After this move: ${esc(mv.verdict)}.</div>`;
  html += openingHtml(mv);
  const text = Object.values(mv.annotations || {})[0];
  if (BAD.has(mv.label) && mv.best_uci) {
    html += `<button class="compare${R.compare ? " on" : ""}" id="compare">${R.compare ? "Back to the game" : "Show the better move"}</button>`;
    if (R.compare) html += `<span class="legend"><i style="background:#882020"></i>played <i style="background:#15781B;margin-left:10px"></i>${esc(figurine(mv.best_san))}`
      + (mv.plan && mv.plan.idea ? ` <i style="background:#003088;margin-left:10px"></i>its idea: ${esc(figurine(mv.plan.idea))}` : "") + `</span>`;
  }
  if (text) {
    if (mv.reason && mv.reason !== "every-move mode") html += `<div class="why">Commented because: ${esc(mv.reason)}.</div>`;
    html += renderAnnotation(text) + tacticsHtml(mv) + difficultyHtml(mv) + legendHtml(mv) + planHtml(mv);
    const removed = (Object.values(mv.stats || {})[0] || {}).removed || 0;
    if (removed) html += `<div class="checked" title="The coach's statements are checked against the board. A statement that was not true was taken out rather than shown.">${removed === 1 ? "One sentence was" : removed + " sentences were"} left out because ${removed === 1 ? "it was" : "they were"} not true on the board.</div>`;
    html += CHECKED_NOTE;
    html += factsHtml(mv);
  } else if (mv.reason && Object.values(mv.errors || {})[0]) {
    html += notesHtml(mv) + `<p class="coach-error">The coach could not write this comment: ${esc(Object.values(mv.errors)[0])}</p>`;
  } else if (mv.book) {
    html += notesHtml(mv) + (mv.opening && mv.opening.name ? "" : `<p class="empty">A standard opening move.</p>`);
  } else {
    html += notesHtml(mv) + `<p class="empty">No comment needed here.${mv.best_san && mv.best_san !== mv.san ? ` The engine slightly preferred ${esc(figurine(mv.best_san))}.` : ""}</p>`;
  }
  el.innerHTML = html;
  bindSummary(el);
  bindFacts(el, mv);
  renderReviewBoard();               // circles for the facts, if the panel is open
  const c = $("compare");
  if (c) c.addEventListener("click", () => { R.compare = !R.compare; renderReviewBoard(); renderCoach(); });
}

// ---- the annotator's notes: comments, variations, symbols, arrows

const treeNode = (id) => (R.game && R.game.tree ? R.game.tree.nodes[id] : null);
const mainNode = (ply) => (R.game && R.game.tree ? treeNode(ply < 0 ? 0 : R.game.tree.mainline[ply]) : null);
const BRUSH = { green: "green", red: "red", blue: "blue", yellow: "yellow" };

function noteShapes(n) {
  if (!n) return [];
  return n.arrows.map((a) => ({ orig: a.from, dest: a.to, brush: BRUSH[a.color] || "green" }))
    .concat(n.circles.map((c) => ({ orig: c.square, brush: BRUSH[c.color] || "green" })));
}

// A PGN saved by chesscoach marks its own notes "Coach:" / "Coach summary:".
// With the review open those notes are shown from the review itself, so
// the copies in the PGN are left out (else every comment shows twice).
function withoutCoach(t) {
  if (!R.reviewed || !t) return t;
  for (const mark of ["Coach summary:", "Coach:"]) {
    const i = t.indexOf(mark);
    if (i >= 0) t = t.slice(0, i);
  }
  return t.trim();
}

function commentText(c) {
  if (!c) return "";
  c = { en: withoutCoach(c.en || ""), de: withoutCoach(c.de || "") };
  const lang = (settingsCache && settingsCache.comment_language) || "en";
  const en = c.en || "", de = c.de || "";
  if (lang === "both") return [en, de].filter(Boolean).map((t, i) => i ? `<span class="de">${esc(figurineText(t))}</span>` : esc(figurineText(t))).join(" ");
  const t = lang === "de" ? (de || en) : (en || de);
  return esc(figurineText(t));
}

function moveTok(n, withNumber) {
  const num = n.white ? `${n.move_label.split(".")[0]}. ` : withNumber ? `${n.move_label.split("...")[0]}... ` : "";
  const rv = n.main ? reviewedMove(n.ply) : null;
  const moveGlyph = n.nags.filter((g) => g.move).map((g) => g.glyph).join("")
    || (rv && rv.reason ? markOf(rv) : "");
  const posGlyph = n.nags.filter((g) => !g.move).map((g) => `<span class="pos" title="${esc(g.words)}">${esc(g.glyph)}</span>`).join(" ");
  const cls = "tok" + (n.main ? " main" : "") + (moveGlyph.includes("?") ? " bad" : moveGlyph.includes("!") ? " good" : "");
  const title = n.nags.map((g) => g.words).filter(Boolean).join(", ");
  let html = "";
  const before = commentText(n.before);
  if (before) html += `<span class="cmt">${before}</span> `;
  html += `<a href="#" class="${cls}" data-node="${n.id}"${title ? ` title="${esc(title)}"` : ""}>${esc(num)}${esc(figurine(n.san))}${moveGlyph ? `<b>${esc(moveGlyph)}</b>` : ""}</a>`;
  if (posGlyph) html += ` ${posGlyph}`;
  const c = commentText(n.comment);
  if (c) html += n.main ? `</p><p class="cmt main">${c}</p><p class="line">` : ` <span class="cmt">${c}</span>`;
  const coach = n.main ? coachNote(n.ply) : "";
  if (coach) html += `</p>${coach}<p class="line">`;
  return { html, broke: Boolean(c || coach) };
}

// The coach's comment on a reviewed move, for the Annotations pane: what the
// review's comment says, with the move's mark when the PGN gave it none.
function reviewedMove(ply) {
  return R.reviewed && ply >= 0 ? R.game.moves[ply] : null;
}
function coachNote(ply) {
  const mv = reviewedMove(ply);
  const text = mv && Object.values(mv.annotations || {})[0];
  if (!text || !mv.reason) return "";
  const mark = markOf(mv);
  const head = `${esc(JUDGMENT_TEXT[mv.label] || mv.label)}${mark ? ` ${esc(mark)}` : ""}`;
  // how hard it was, and forced lines, here too: with the Annotations pane
  // open, the comment panel under it can be pushed out of view
  return `<div class="cmt coach"><span class="by-coach">Coach · ${head}</span>${renderAnnotation(text)}${difficultyHtml(mv)}</div>`;
}

// Main line in paragraphs, variations inline in brackets, as in a book.
function lineFrom(id, inVariation) {
  let out = "", cur = id, number = true;
  while (treeNode(cur).children.length) {
    const kids = treeNode(cur).children;
    const t = moveTok(treeNode(kids[0]), number);
    out += t.html + " ";
    number = t.broke;
    for (const alt of kids.slice(1)) {
      const a = moveTok(treeNode(alt), true);
      const rest = lineFrom(alt, true);
      out += inVariation ? `<span class="var">(${a.html} ${rest})</span> `
                         : `</p><p class="var-block">${a.html} ${rest}</p><p class="line">`;
      number = true;
    }
    cur = kids[0];
  }
  return out;
}

function renderNotes() {
  const el = $("annotations");
  const tree = R.game && R.game.tree;
  if (!tree || !(tree.annotated || R.reviewed)) { el.innerHTML = ""; return; }
  const intro = commentText(tree.nodes[0].comment);
  const h = R.game.headers;
  const by = [];
  if (tree.annotated) by.push(h.Annotator ? `Annotated by ${esc(h.Annotator)}` : "The PGN's annotations");
  if (R.reviewed) by.push(`${by.length ? "c" : "C"}omments by the coach from this review (${esc((R.game.models || [])[0] || "local model")})`);
  let html = by.length ? `<p class="by">${by.join("; ")}</p>` : "";
  if (intro) html += `<p class="cmt main">${intro}</p>`;
  html += `<p class="line">${lineFrom(0, false)}</p>`;
  el.innerHTML = html.replace(/<p class="line">\s*<\/p>/g, "");
  el.querySelectorAll("a.tok").forEach((a) => a.addEventListener("click", (e) => {
    e.preventDefault();
    goToNode(Number(a.dataset.node));
  }));
  markNotes();
}

function markNotes() {
  const el = $("annotations");
  if (!el || el.hidden || !R.game || !R.game.tree) return;
  const cur = R.node !== null ? R.node : (R.cursor >= 0 ? R.game.tree.mainline[R.cursor] : -1);
  el.querySelectorAll("a.tok.cur").forEach((a) => a.classList.remove("cur"));
  const a = el.querySelector(`a.tok[data-node="${cur}"]`);
  if (a) {
    a.classList.add("cur");
    a.scrollIntoView({ block: "nearest" });
  }
}

function setView(v) {
  if (v !== "summary") R.lastView = v;
  R.view = v;
  document.querySelectorAll("#viewtabs button").forEach((b) => b.setAttribute("aria-selected", String(b.dataset.view === v)));
  $("movelist").hidden = v !== "moves";
  $("annotations").hidden = v !== "notes";
  $("analysis").hidden = v !== "table";
  // the game summary has the whole space: no move list, no comment under it
  $("summary-view").hidden = v !== "summary";
  $("coach-scroll").hidden = v === "summary";
  markNotes();
  if (v === "table") renderAnalysis();
  if (v === "summary") renderSummaryView();
}

function renderSummaryView() {
  const el = $("summary-view");
  el.innerHTML = renderSummary() || `<p class="empty">No summary for this review.</p>`;
  // a move named in the summary: go to it, back in the view you came from
  el.querySelectorAll("a.ply").forEach((a) => a.addEventListener("click", (e) => {
    e.preventDefault();
    setView(R.lastView || "notes");
    goTo(Number(a.dataset.ply));
  }));
}

// ---- the analysis table (Lucas Chess's "All moves"): every move against
// Stockfish: its best move, what was lost, accuracy, and Stockfish's own
// win / draw / loss estimate for the side that moved.

const MARK_CLASS = { "!!": "brilliant", "!": "good", "!?": "interesting", "best": "best", "ok": "ok",
                     "?!": "inacc", "?": "mistake", "??": "blunder", "book": "book" };
R.tableSide = "all";

function renderAnalysis() {
  const el = $("analysis");
  if (!R.reviewed || !R.game) { el.innerHTML = ""; return; }
  const chip = (v, t) => `<button data-side="${v}" class="${R.tableSide === v ? "on" : ""}">${t}</button>`;
  let html = `<div class="an-head">${chip("all", "All moves")}${chip("white", "White")}${chip("black", "Black")}</div>`;
  html += `<table class="an-table"><thead><tr><th>Move</th><th>Best</th><th class="num" title="Pawns lost against the best move">Loss</th>`
    + `<th class="num">Acc.</th><th title="Stockfish's own win / draw / loss estimate for the side that moved, after the move. It models engine-against-engine play: a two-pawn edge reads as a near-certain win. For club play the winning chance (the graph, the accuracy) is the human measure.">SF win · draw · loss</th></tr></thead><tbody>`;
  for (const mv of R.game.moves) {
    if (R.tableSide !== "all" && mv.color !== R.tableSide) continue;
    const mark = markOf(mv);
    const cls = MARK_CLASS[mv.mark] || "";
    const best = mv.mark === "book" ? "" : (mv.best_san && mv.best_san !== mv.san ? figurine(mv.best_san) : "=");
    const loss = mv.cp_loss ? (mv.cp_loss / 100).toFixed(2) : "";
    const w = mv.wdl;
    const wdl = w ? `<span class="wdl sm" title="win ${w[0]}% · draw ${w[1]}% · loss ${w[2]}%">`
      + [["w", w[0]], ["d", w[1]], ["b", w[2]]].map(([c, x]) => x ? `<i class="${c}" style="width:${x}%">${x >= 22 ? Math.round(x) : ""}</i>` : "").join("")
      + `</span>` : "";
    html += `<tr data-ply="${mv.ply}" class="${mv.ply === R.cursor ? "cur" : ""}">`
      + `<td class="m ${cls}">${esc(figurine(mv.move_label))}<b>${esc(mark)}</b></td><td class="bm">${esc(best)}</td>`
      + `<td class="num">${loss}</td><td class="num">${mv.accuracy === null || mv.accuracy === undefined || mv.mark === "book" ? "" : Math.round(mv.accuracy)}</td>`
      + `<td>${wdl}</td></tr>`;
  }
  el.innerHTML = html + `</tbody></table>`;
  el.querySelectorAll(".an-head button").forEach((b) => b.addEventListener("click", () => { R.tableSide = b.dataset.side; renderAnalysis(); }));
  el.querySelectorAll("tbody tr").forEach((tr) => tr.addEventListener("click", () => goTo(Number(tr.dataset.ply))));
  const cur = el.querySelector("tr.cur");
  if (cur) cur.scrollIntoView({ block: "nearest" });
}

function markAnalysis() {
  const el = $("analysis");
  if (el.hidden) return;
  el.querySelectorAll("tr.cur").forEach((tr) => tr.classList.remove("cur"));
  const tr = el.querySelector(`tr[data-ply="${R.cursor}"]`);
  if (tr) { tr.classList.add("cur"); tr.scrollIntoView({ block: "nearest" }); }
}
document.querySelectorAll("#viewtabs button").forEach((b) => b.addEventListener("click", () => setView(b.dataset.view)));

// ---- evaluation graph: our review's evaluation once there is one, else the
// annotator's engine (ChessBase %evp). White's winning chance per move;
// click to go to that move.

function evalSeries() {
  if (!R.game) return null;
  if (R.running && R.live && R.live.length > 1)
    return { src: "live", vals: R.game.moves.map((_, i) => (R.live[i + 1] ? winPctWhite(R.live[i + 1][0], R.live[i + 1][1]) : null)) };
  if (R.reviewed) return { src: "review", vals: R.game.moves.map((m) => winPctWhite(m.score_cp, m.score_mate)) };
  const evp = R.game.tree && R.game.tree.evp;
  if (evp && evp.length > 1) return { src: "annotator", vals: R.game.moves.map((_, i) => (evp[i + 1] === undefined || evp[i + 1] === null ? null : winPctWhite(evp[i + 1], null))) };
  return null;
}

function evalAt(ply) {
  const s = evalSeries();
  if (!s || ply < 0) return R.reviewed || s ? 50 : null;
  const v = s.vals[ply];
  return v === null || v === undefined ? null : v;
}

function renderGraph() {
  const el = $("evalgraph");
  const s = evalSeries();
  if (!s) { el.hidden = true; el.innerHTML = ""; return; }
  const n = s.vals.length, W = 1000, H = 100;
  const x = (i) => (n <= 1 ? 0 : (i / (n - 1)) * W), y = (v) => H - (v / 100) * H;
  let path = "", started = false;
  s.vals.forEach((v, i) => {
    if (v === null) return;
    path += `${started ? "L" : "M"}${x(i).toFixed(1)},${y(v).toFixed(1)}`;
    started = true;
  });
  // A line on a framed panel: up is White, down is Black. (The filled area
  // blended into the page; a line reads at any size, in both themes.)
  const ticks = R.reviewed ? R.game.moves.map((m, i) => (m.reason && BAD.has(m.label)
    ? `<line class="tick j-${m.label}" x1="${x(i).toFixed(1)}" y1="${H - 9}" x2="${x(i).toFixed(1)}" y2="${H}"/>` : "")).join("") : "";
  el.hidden = false;
  el.innerHTML = `<div class="g-head"><span>${s.src === "review" ? "Evaluation (Stockfish, this review)" : s.src === "live" ? "Evaluation (Stockfish, analysing…)" : "Evaluation (the annotator's engine)"}</span><span class="g-tip" id="g-tip"></span></div>`
    + `<div class="g-frame"><div class="g-axis"><span>White</span><span>Black</span></div><svg viewBox="0 0 ${W} ${H}" preserveAspectRatio="none" role="img" aria-label="White's winning chance move by move">`
    + `<line class="mid" x1="0" y1="${H / 2}" x2="${W}" y2="${H / 2}"/>`
    + ticks + `<path class="ln" d="${path}"/>`
    + `<line class="cur" id="g-cur" x1="-10" y1="0" x2="-10" y2="${H}"/>`
    + `<line class="hov" id="g-hov" x1="-10" y1="0" x2="-10" y2="${H}"/></svg></div>`;
  const svg = el.querySelector("svg");
  const plyAt = (ev) => {
    const r = svg.getBoundingClientRect();
    return Math.max(0, Math.min(n - 1, Math.round(((ev.clientX - r.left) / r.width) * (n - 1))));
  };
  svg.addEventListener("mousemove", (ev) => {
    const i = plyAt(ev), v = s.vals[i];
    $("g-hov").setAttribute("x1", x(i)); $("g-hov").setAttribute("x2", x(i));
    $("g-tip").textContent = `${figurine(R.game.moves[i].move_label)}: ${v === null ? "no evaluation" : `White ${Math.round(v)}%`}`;
  });
  svg.addEventListener("mouseleave", () => { $("g-hov").setAttribute("x1", -10); $("g-hov").setAttribute("x2", -10); $("g-tip").textContent = ""; });
  svg.addEventListener("click", (ev) => goTo(plyAt(ev)));
  markGraph();
}

function markGraph() {
  const c = $("g-cur");
  const s = evalSeries();
  if (!c || !s) return;
  const n = s.vals.length;
  const i = R.node !== null ? -1 : R.cursor;
  const xx = i < 0 || n <= 1 ? -10 : (i / (n - 1)) * 1000;
  c.setAttribute("x1", xx); c.setAttribute("x2", xx);
}

// ---- arrows for what a move does: the move itself (from → to, faint), then
// what it attacks (red), defends (green), the threat it left (dashed) and
// a piece it left without a defender (orange ring). Facts from code.

const SHOW_ARROWS = { on: true };
function moveShapes(mv, already = []) {
  if (!mv || !SHOW_ARROWS.on) return [];
  const [f, t] = sqs(mv.uci);
  const out = [{ orig: f, dest: t, brush: "played" }];
  const seen = new Set(already.map((s) => s.orig + s.dest));
  for (const s of mv.shapes || []) {
    if (s.square) out.push({ orig: s.square, brush: s.kind === "loose" ? "loose" : "yellow" });
    else if (!seen.has(s.from + s.to)) out.push({ orig: s.from, dest: s.to, brush: s.kind === "threat" ? "threat" : s.kind });
  }
  return out;
}

function legendHtml(mv) {
  const kinds = new Set((mv.shapes || []).map((s) => s.kind));
  if (mv.threat && mv.threat.ignored) kinds.add("threat");
  if (!kinds.size || !SHOW_ARROWS.on) return "";
  const item = { attack: `<i class="lg attack"></i>attacks`, defend: `<i class="lg defend"></i>defends`,
                 threat: `<i class="lg threat"></i>threat left standing`, loose: `<i class="lg loose"></i>left without a defender` };
  return `<div class="legend-arrows">${["attack", "defend", "threat", "loose"].filter((k) => kinds.has(k)).map((k) => `<span>${item[k]}</span>`).join("")}</div>`;
}

// ---- the plan behind a quiet engine move (after DecodeChess's Plans):
// idea, why it fails at once, the quiet move first, the line after it.

function planHtml(mv) {
  const p = mv.plan;
  if (!p || !p.move) return "";
  const line = (l) => (l || []).map((m) => esc(figurine(m))).join(" ");
  const whose = p.played ? "your move" : "the engine's move";
  return `<section class="plan"><h4>The plan behind ${esc(figurine(p.move))} <span>(${whose})</span></h4>`
    + `<p><b class="k idea">Idea</b> ${esc(figurine(p.idea))}: ${esc(p.idea_words)}. <span class="ln">${line(p.idea_line)}</span></p>`
    + `<p><b class="k problem">Problem</b> Played at once, ${esc(figurine(p.idea))} gives a winning chance of ${Math.round(p.now_win)}% instead of ${Math.round(p.plan_win)}%.`
    + (p.problem_text ? ` ${esc(figurineText(p.problem_text))}.` : "") + `</p>`
    + `<p><b class="k solution">Solution</b> ${esc(figurine(p.move))} first.</p>`
    + `<p><b class="k outcome">Outcome</b> <span class="ln">${line(p.outcome)}</span></p></section>`;
}

// ---- what code can say about any move: the opening it reaches, where it
// leaves theory, and what it does (forks, threats, castling made possible).

function openingHtml(mv) {
  let html = "";
  if (mv.opening && mv.opening.name) {
    html += `<div class="opening"><span class="eco">${esc(mv.opening.eco)}</span> ${esc(mv.opening.name)}</div>`;
    if (mv.opening.idea) html += `<p class="idea">${esc(mv.opening.idea)}</p>`;
  }
  if (mv.left_theory && (mv.left_theory.opening || mv.left_theory.source)) {
    const n = mv.move_label.match(/^(\d+)(\.\.\.|\. )/);
    const num = n ? (n[2] === ". " ? `${n[1]}. ` : `${n[1]}...`) : "";
    const alts = (mv.left_theory.alternatives || []).map((a) =>
      `<b>${esc(figurine(num + a.san))}</b>${a.name ? ` (${esc(a.name)})` : ""}`);
    // Without an opening book the only evidence is the openings table, so
    // say exactly that rather than claiming the game left "theory".
    const named = mv.left_theory.source === "names";
    const what = named ? "This move leaves the named opening lines" : "This move leaves known opening theory";
    const cont = named ? "the named lines continue with" : "theory continues with";
    html += `<p class="theory">${what}${alts.length ? `; ${cont} ${alts.join(" or ")}` : ""}.</p>`;
  }
  return html;
}

function notesHtml(mv) {
  const notes = mv.notes || [];
  if (!notes.length) return legendHtml(mv);
  return `<ul class="notes">${notes.map((n) => `<li>${esc(figurineText(n))}.</li>`).join("")}</ul>` + legendHtml(mv);
}

// ---- facts behind a comment: the verified facts the coach was given, with
// their squares circled on the board while the panel is open (or while the
// pointer is on one fact).

function factSquares(text) {
  const out = [];
  for (const m of text.matchAll(/\b(?:on|from|to|at) ([a-h][1-8])\b/g)) out.push(m[1]);
  return [...new Set(out)];
}

function factShapes() {
  if (!R.facts) return [];
  const squares = R.facts.hover != null ? R.facts.hover : R.facts.all;
  return squares.map((s) => ({ orig: s, brush: "paleBlue" }));
}

function factsHtml(mv) {
  const facts = mv.key_facts || [];
  let threat = "";
  if (mv.threat && mv.threat.text) {
    threat = `<p class="threat"><i></i>${esc(mv.threat.text)}${mv.threat.ignored
      ? " — the move did not deal with it." : " — the move dealt with it."}</p>`;
  }
  if (!facts.length && !threat) return "";
  const items = facts.map((f) => `<li data-squares="${factSquares(f).join(" ")}">${esc(figurineText(f))}</li>`).join("");
  return `<details class="facts" id="facts"${R.factsOpen ? " open" : ""}><summary>Facts behind this comment</summary>`
    + threat + (items ? `<ul>${items}</ul>` : "")
    + `<p class="note">Verified by code before the coach wrote anything. Circled squares are the ones these facts name.</p></details>`;
}

function bindFacts(el, mv) {
  const d = el.querySelector("#facts");
  if (!d) { R.facts = null; return; }
  const all = [...new Set((mv.key_facts || []).flatMap(factSquares))];
  R.facts = d.open ? { all, hover: null } : null;
  d.addEventListener("toggle", () => {
    R.factsOpen = d.open;
    R.facts = d.open ? { all, hover: null } : null;
    renderReviewBoard();
  });
  d.querySelectorAll("li").forEach((li) => {
    const own = (li.dataset.squares || "").split(" ").filter(Boolean);
    li.addEventListener("mouseenter", () => { if (R.facts) { R.facts.hover = own; renderReviewBoard(); } });
    li.addEventListener("mouseleave", () => { if (R.facts) { R.facts.hover = null; renderReviewBoard(); } });
  });
}

// ---- game summary: written by code from stored facts; each claim can show
// the facts it rests on, and its moves are links into the game.

function claimHtml(c, linkMoves) {
  let text = esc(figurineText(c.text));
  if (linkMoves) {
    for (const p of c.plies) {
      const mv = R.game.moves[p];
      if (!mv) continue;
      const label = esc(figurineText(mv.move_label));
      text = text.split(label).join(`<a href="#" class="ply" data-ply="${p}">${label}</a>`);
    }
  }
  const facts = (c.facts || []).map((f) => `<li>${esc(figurineText(f))}</li>`).join("");
  return `<li>${text}${facts ? `<details><summary>Facts behind this</summary><ul>${facts}</ul></details>` : ""}</li>`;
}

// Lucas Chess's Summary: how each side's moves were classed, and accuracy
// and best moves by phase.
const MARK_ROWS = [["!!", "Brilliant"], ["!", "Good"], ["!?", "Interesting"], ["best", "Best"],
                   ["ok", "Acceptable"], ["?!", "Inaccuracies"], ["?", "Mistakes"], ["??", "Blunders"],
                   ["book", "Book"]];
function statsHtml() {
  const st = R.game.stats;
  if (!st || !st.white) return "";
  const acc = R.game.accuracy || {};
  const pct = (x) => (x === null || x === undefined ? "–" : `${Math.round(x)}%`);
  let rows = `<tr class="hd"><th></th><th>White</th><th>Black</th></tr>`;
  rows += `<tr class="em"><th>Accuracy</th><td>${pct(acc.white)}</td><td>${pct(acc.black)}</td></tr>`;
  rows += `<tr><th>Best moves</th><td>${pct(st.white.best_pct)}</td><td>${pct(st.black.best_pct)}</td></tr>`;
  for (const [k, t] of MARK_ROWS) {
    const a = st.white.counts[k] || 0, b = st.black.counts[k] || 0;
    if (!a && !b && ["!!", "!", "!?", "book"].includes(k)) continue;     // praise only when earned
    const n = (x) => (x ? x : `<span class="zero">0</span>`);
    rows += `<tr class="${MARK_CLASS[k]}"><th>${["best", "ok", "book"].includes(k) ? "" : `<b>${esc(k)}</b> `}${t}</th><td>${n(a)}</td><td>${n(b)}</td></tr>`;
  }
  let ph = `<tr class="hd"><th>By phase</th><th>White</th><th>Black</th></tr>`;
  for (const p of ["opening", "middlegame", "endgame"]) {
    const w = st.white.phases[p], b = st.black.phases[p];
    if (!w.moves && !b.moves) continue;
    const cell = (x) => (x.moves ? `${pct(x.accuracy)} <span class="sub">· best ${pct(x.best_pct)} · ${x.moves}</span>` : "–");
    ph += `<tr><th>${p[0].toUpperCase() + p.slice(1)}</th><td>${cell(w)}</td><td>${cell(b)}</td></tr>`;
  }
  return `<div class="stats"><table class="st-table">${rows}</table>`
    + `<table class="st-table phase" title="Accuracy · share of the engine's first choice · moves">${ph}</table></div>`;
}

function renderSummary() {
  const sum = R.game.summary || [];
  const pats = R.game.patterns || [];
  if (!sum.length && !pats.length) return "";
  let html = `<section class="summary" id="summary"><h3>Game summary</h3>${statsHtml()}<ul>`;
  html += sum.map((c) => claimHtml(c, true)).join("") + `</ul>`;
  if (pats.length) {
    html += `<h3>Across your reviewed games</h3><ul>` + pats.map((c) => claimHtml(c, false)).join("") + `</ul>`;
  }
  return html + `</section>`;
}

function bindSummary(el) {
  el.querySelectorAll("a.ply").forEach((a) => a.addEventListener("click", (e) => {
    e.preventDefault();
    goTo(Number(a.dataset.ply));
  }));
}

// ---- ask the coach: answers belong to a position, so they are kept per move

// ---- all moves: every legal move with the engine's short verdict
const AM_CLASS = { Best: "Excellent", Good: "Good", Inaccuracy: "Inaccuracy", Mistake: "Mistake", Blunder: "Blunder" };
function allMovesHtml(res, marks) {
  const side = res.fen.split(" ")[1] === "w" ? "White" : "Black";
  let html = `<p class="am-head" title="A quick search of every move at once. Near a borderline (an inaccuracy is 10 points of winning chance) its verdict can differ from the review's deeper search of the move played.">${res.moves.length} moves for ${side} · quick search, depth ${res.depth}; hover a move for its line</p>`;
  html += `<div class="am-wrap"><table class="all-moves">`;
  for (const m of res.moves) {
    const tag = marks[m.uci] ? ` <span class="am-tag">${esc(marks[m.uci])}</span>` : "";
    html += `<tr class="j-${AM_CLASS[m.label] || ""}${marks[m.uci] ? " marked" : ""}" data-uci="${m.uci}" title="${esc(figurineText(m.line))}">`
      + `<td class="mv">${esc(figurine(m.san))}${tag}</td><td>${esc(figurineText(m.text))}</td></tr>`;
  }
  return html + `</table></div>`;
}
// Hovering a row draws the move on the board; leaving puts the board back.
function bindAllMoves(el, restore) {
  el.querySelectorAll("table.all-moves tr[data-uci]").forEach((tr) => {
    tr.addEventListener("mouseenter", () => {
      const u = tr.dataset.uci;
      board.setAutoShapes([{ orig: u.slice(0, 2), dest: u.slice(2, 4), brush: "blue" }]);
    });
    tr.addEventListener("mouseleave", restore);
  });
}

// Each answer is a card; the newest is open, the earlier ones fold to their
// question (click to open), so a new answer is never lost among the old.
function answerBody(a) {
  if (a.kind === "all") {
    if (a.pending) return `<p class="thinking">Stockfish is looking at every move…</p>`;
    const marks = {};
    const next = R.game.moves[R.cursor + 1];
    if (next && next.uci) {
      marks[next.uci] = R.reviewed && BAD.has(next.label)
        ? `played in the game (${next.label.toLowerCase()} in the review)` : "played in the game";
    }
    return allMovesHtml(a, marks);
  }
  if (a.pending) return `<p class="thinking">The coach is checking the position with the engine…</p>`;
  let html = renderAnnotation(a.text);
  const meta = [];
  if (a.removed && a.removed.length)
    meta.push(`${a.removed.length === 1 ? "One sentence was" : a.removed.length + " sentences were"} left out because ${a.removed.length === 1 ? "it was" : "they were"} not true on the board.`);
  if (!(a.removed && a.removed.length))
    meta.push(a.question && a.route !== "sheet" ? "Piece facts checked against the board; judgements are the model's."
                         : "Written from the board and Stockfish; the plans are the model's, checked against the board.");
  if (a.marks && a.marks.length) meta.push("Point at a line to see it on the board.");
  if (a.secs) meta.push(`${a.secs}s`);
  if (meta.length) html += `<p class="meta">${esc(meta.join(" · "))}</p>`;
  return html;
}

function renderAsk() {
  const el = $("ask-answer");
  const list = R.answers[R.cursor] || [];
  $("panel-review").classList.toggle("has-answers", list.length > 0);
  const last = list.length - 1;
  el.innerHTML = list.map((a, i) => {
    const label = a.kind === "all" ? "All moves"
      : a.question ? `You asked: ${esc(a.question)}` : "Explain this position";
    const open = i === last ? a.open !== false : a.open === true;
    return `<details class="answer${i === last ? " latest" : ""}" data-i="${i}"${open ? " open" : ""}>`
      + `<summary class="q">${label}</summary><div class="answer-body">${answerBody(a)}</div></details>`;
  }).join("");
  el.querySelectorAll("details.answer").forEach((d) => {
    const a = list[+d.dataset.i];
    // only the reader's own clicks are remembered (a card opened for being
    // the newest folds when a newer one comes)
    d.querySelector("summary").addEventListener("click", () => { a.open = !d.open; });
    // the sheet: each line knows what to draw on the board
    if (a.marks && a.marks.length) {
      d.querySelectorAll("ul.sheet li").forEach((li, k) => {
        const m = a.marks[k];
        if (!m || !m.shapes.length) return;
        li.classList.add("drawn");
        li.addEventListener("mouseenter", () => { R.sheetHover = { a, k }; renderReviewBoard(); });
        li.addEventListener("mouseleave", () => {
          if (R.sheetHover && R.sheetHover.a === a && R.sheetHover.k === k) R.sheetHover = null;
          renderReviewBoard();
        });
      });
    }
  });
  bindAllMoves(el, () => renderReviewBoard());
  $("explain-btn").disabled = R.asking;
  $("ask-btn").disabled = R.asking;
  $("all-moves-btn").disabled = R.asking;
}

// What the sheet draws: the line pointed at, else the candidate moves and the
// moves to avoid of the newest open sheet at this move.
function sheetShapes() {
  if (R.sheetHover) return R.sheetHover.a.marks[R.sheetHover.k].shapes;
  const list = R.answers[R.cursor] || [];
  for (let i = list.length - 1; i >= 0; i--) {
    const a = list[i];
    if (a.marks && a.marks.length && !a.pending) {
      const open = i === list.length - 1 ? a.open !== false : a.open === true;
      return open ? a.marks.filter((m) => m.main).flatMap((m) => m.shapes) : [];
    }
  }
  return [];
}

$("all-moves-btn").addEventListener("click", async () => {
  if (!R.game || R.asking || R.node !== null) return;
  const ply = R.cursor;
  const entry = { kind: "all", pending: true };
  (R.answers[ply] = R.answers[ply] || []).push(entry);
  R.asking = true;
  renderAsk();
  showLatestAnswer();
  const res = await call("all_moves", "review", ply);
  R.asking = false;
  if (res) Object.assign(entry, res, { pending: false });
  else R.answers[ply] = R.answers[ply].filter((a) => a !== entry);
  if (R.cursor === ply) { renderAsk(); showLatestAnswer(); }
  else { $("explain-btn").disabled = false; $("ask-btn").disabled = false; $("all-moves-btn").disabled = false; }
});

async function askCoach(question) {
  if (!R.game || R.asking) return;
  const ply = R.cursor;
  const entry = { question, pending: true };
  (R.answers[ply] = R.answers[ply] || []).push(entry);
  R.asking = true;
  renderAsk();
  showLatestAnswer();
  const res = question ? await call("ask_coach", ply, question)
                       : await call("explain_position", ply);
  R.asking = false;
  if (res && READ.on && R.cursor === ply && res.text) say(res.text);
  if (res) Object.assign(entry, res, { pending: false });
  else R.answers[ply] = R.answers[ply].filter((a) => a !== entry);
  if (R.cursor === ply) { renderAsk(); showLatestAnswer(); }
  else { $("explain-btn").disabled = false; $("ask-btn").disabled = false; $("all-moves-btn").disabled = false; }
}

// The newest question at the top of the view; the comment is above it, one
// scroll away, and comes back first when you return to this move.
function showLatestAnswer() {
  R.sheetHover = null;
  renderReviewBoard();
  const qs = $("ask-answer").querySelectorAll(".q");
  if (qs.length) qs[qs.length - 1].scrollIntoView({ block: "start", behavior: "smooth" });
}

$("explain-btn").addEventListener("click", () => askCoach(""));
$("speak-comments").setAttribute("aria-pressed", String(READ.on));
$("speak-comments").addEventListener("click", () => setRead(!READ.on));
$("ask-form").addEventListener("submit", (ev) => {
  ev.preventDefault();
  const q = $("ask-q").value.trim();
  if (!q) return;
  $("ask-q").value = "";
  askCoach(q);
});

// ---- running a review

$("open-pgn").addEventListener("click", async () => {
  const res = await call("open_pgn_dialog");
  if (res && !res.cancelled) loadSummary(res);
});

$("start-review").addEventListener("click", startReview);
// While a review runs, the game and the settings stay as they are: the
// result belongs to the game it was started on.
function lockForReview(on) {
  for (const id of ["start-review", "game-pick", "open-pgn", "open-settings", "review-played", "review-side"])
    $(id).disabled = on;
}

async function startReview() {
  const res = await call("start_review", $("review-side").value, false);
  if (!res) return;
  lockForReview(true);
  R.running = true; R.follow = true; R.live = []; R.liveShown = null;
  $("follow-review").hidden = true;
  $("coach").innerHTML = "";
  $("progress").hidden = false;
  $("progress").classList.remove("failed");
  $("cancel-review").hidden = false;
  $("progress-fill").style.width = "0%";
  $("progress-text").textContent = "Starting";
  clearInterval(R.polling);
  R.polling = setInterval(pollReview, 500);
}

async function pollReview() {
  const s = await api().review_status();
  if (s.state === "running") {
    // engine analysis is the first ~40% of the bar, comments the rest
    const frac = s.total ? s.done / s.total : 0;
    const pct = s.stage === "engine" ? frac * 40 : s.stage === "prepare" ? 40 : 40 + frac * 60;
    $("progress-fill").style.width = `${pct}%`;
    // How long this one step has taken, once it is more than a few seconds:
    // a slow step then reads as slow, not as a hang.
    const step = `${s.stage}:${s.done}:${s.ply}:${s.message}`;
    if (R.step !== step) { R.step = step; R.stepSince = Date.now(); }
    const secs = Math.round((Date.now() - R.stepSince) / 1000);
    const took = secs >= 4 ? ` · ${secs}s` : "";
    $("progress-text").textContent = reviewStatus(s) + took;
    showLive(s);
    return;
  }
  clearInterval(R.polling);
  lockForReview(false);
  R.running = false;
  $("follow-review").hidden = true;
  $("progress").hidden = true;
  if (s.state === "finished") {
    const res = s.result;
    if (res.key !== undefined && R.game.key !== undefined && res.key !== R.game.key) {
      toast("That review was for another game; it was not applied.", 5000);
      return;
    }
    applyReview(res);
    const n = res.moves.filter((m) => m.reason).length;
    toast(`Review complete: ${n} critical moments.${res.saved_to ? ` Kept in your games (${res.saved_to}).` : ""}`, 4500);
    goTo(-1);                       // open on the game summary
  } else {
    // stopped or failed: back to the game as it was, without the live graph
    R.live = null;
    renderGraph();
    goTo(R.cursor);
    if (s.state === "error") {
      // it stays in the status bar: a toast alone is easy to miss, and the
      // panel still shows the game's earlier review
      toast(s.message, 6000);
      $("progress").hidden = false;
      $("progress").classList.add("failed");
      $("cancel-review").hidden = true;
      $("progress-text").textContent = `The review failed: ${s.message} — what is shown is the earlier review, if any (details in chesscoach.log)`;
    } else if (s.state === "cancelled") toast("Review stopped.");
  }
}

// The status bar's line while a review runs: what is being done, and where.
function reviewStatus(s) {
  const pos = s.ply === null || s.ply === undefined || !R.game ? null
    : s.stage === "engine" ? s.ply : s.ply + 1;
  const mv = pos ? R.game.moves[pos - 1] : null;
  const where = pos === null ? "" : mv ? figurine(mv.move_label) : "the starting position";
  if (s.stage === "engine" && where) {
    const n = Math.min(s.done + (s.searching ? 1 : 0), s.total);
    return `Stockfish: ${where}${!s.searching && s.verdict ? ` — ${s.verdict}` : "…"} (position ${n} of ${s.total})`;
  }
  if (s.stage === "coach" && where)
    return `Coach writing about ${where} (moment ${s.done + 1} of ${s.total})`;
  return s.message;
}

// Who writes the coach's words, at the right of the status bar.
function showCoachStatus() {
  const s = settingsCache;
  if (!s) return;
  $("sb-coach").textContent = s.coach_llm === "online"
    ? `Coach: ${s.online_model || "online model (no model chosen)"} · online`
    : `Coach: ${s.model} · on this computer`;
}

$("cancel-review").addEventListener("click", () => api().cancel_review());

// ---- Report a problem: the tester sees the details, then sends them
async function refreshReport() {
  const r = await call("problem_report", $("report-what").value);
  if (r) $("report-text").value = r.text;
  return r;
}
$("report-problem").addEventListener("click", async (e) => {
  e.preventDefault();
  if (!(await refreshReport())) return;
  $("report-dialog").showModal();
  $("report-what").focus();
});
let reportTimer = null;
$("report-what").addEventListener("input", () => {        // the preview follows the typing
  clearTimeout(reportTimer);
  reportTimer = setTimeout(refreshReport, 400);
});
$("report-copy").addEventListener("click", async () => {
  const r = await refreshReport();
  if (r) copyText(r.text, "The report");
});
$("report-github").addEventListener("click", async () => {
  if (await call("open_report_page", $("report-what").value))
    toast("GitHub opened in your browser: check the text there, then Submit.", 5000);
});
$("follow-review").addEventListener("click", () => {
  R.follow = true;
  R.liveShown = null;
  $("follow-review").hidden = true;
});

// While a review runs, the board follows it: each position as Stockfish
// analyses it (eval bar, move list and graph filling in), then each critical
// moment while the coach writes about it. Clicking a move takes the board
// back; "Follow" returns it to the analysis.
function showLive(s) {
  if (s.live && s.live.length !== (R.live || []).length) {
    R.live = s.live;
    renderGraph();
  }
  if (s.stage === "prepare") {
    $("coach").innerHTML = "";
    R.liveShown = null;
    return;
  }
  if (!R.follow || s.ply === null || s.ply === undefined || !R.game) return;
  const pos = s.stage === "engine" ? s.ply : s.ply + 1;          // position index, 0 = start
  const key = `${s.stage}:${pos}:${s.searching ? "s" : "d"}`;
  if (R.liveShown === key) return;
  R.liveShown = key;
  const mv = pos > 0 ? R.game.moves[pos - 1] : null;
  R.cursor = pos - 1;
  renderMoveList();
  markNotes();                       // the Annotations pane follows too
  markGraph();
  if (tab === "review") {
    board.set({ fen: mv ? mv.fen_after : R.game.start_fen, lastMove: mv ? sqs(mv.uci) : undefined,
                turnColor: mv ? other(mv.color) : "white",
                check: mv ? checkedSide(mv) : false, movable: { color: undefined, dests: new Map() } });
    board.setAutoShapes([]);
    const sc = s.stage === "engine" && !s.searching ? R.live[pos] : null;
    if (sc) setEval(winPctWhite(sc[0], sc[1]));
  }
  $("coach").innerHTML = "";            // the comments come when the review is done
  $("coach-scroll").scrollTop = 0;
}
$("save-annotated").addEventListener("click", async () => {
  const res = await call("save_annotated_pgn_dialog");
  if (res && res.saved) toast(`Saved ${res.saved}`);
});
$("save-report").addEventListener("click", async () => {
  const res = await call("save_report_dialog");
  if (res && res.saved) toast(`Saved ${res.saved}`);
});

document.querySelectorAll("#nav button[data-nav]").forEach((b) => b.addEventListener("click", () => nav(b.dataset.nav)));
function nav(what) {
  if (what === "flip") return setOrientation(orientation === "white" ? "black" : "white");
  if (what === "arrows") {
    SHOW_ARROWS.on = !SHOW_ARROWS.on;
    $("arrows-btn").setAttribute("aria-pressed", String(SHOW_ARROWS.on));
    renderReviewBoard();
    renderCoach();
    return;
  }
  if (!R.game) return;
  if (R.node !== null) {                       // inside a variation: follow it
    const n = treeNode(R.node);
    if (what === "next" && n.children.length) return goToNode(n.children[0]);
    if (what === "prev") return goToNode(n.parent);
    if (what === "first" || what === "last") return goTo(what === "first" ? -1 : R.game.moves.length - 1);
    return;
  }
  const last = R.game.moves.length - 1;
  goTo({ first: -1, prev: R.cursor - 1, next: R.cursor + 1, last }[what]);
}
document.addEventListener("keydown", (e) => {
  if (tab !== "review" || e.target.closest("input, select, dialog")) return;
  const k = { ArrowLeft: "prev", ArrowRight: "next", Home: "first", End: "last", f: "flip", a: "arrows" }[e.key];
  if (k) { e.preventDefault(); nav(k); }
});

// ---------------------------------------------------------------- copy and paste

function currentFen() {
  if (tab === "play") return P.state ? P.state.fen : START;
  if (tab === "practice") { const d = curDrill(); return d ? d.fen : ""; }
  if (tab === "openings" && recall.active) return recall.card?.fen || START;
  if (tab === "openings") return G.ex && G.ex.fen ? G.ex.fen : START;
  if (tab === "games") return START;
  if (!R.game) return "";
  if (R.node !== null && treeNode(R.node)) return treeNode(R.node).fen;
  return R.cursor < 0 ? R.game.start_fen : R.game.moves[R.cursor].fen_after;
}

// The async clipboard can wait forever on a permission nobody is asked
// for; give it a moment, then use the old way.
const soon = (p, ms = 800) => Promise.race([p, new Promise((_, no) => setTimeout(() => no(new Error("timeout")), ms))]);

async function copyText(text, what) {
  let ok = false;
  try { await soon(navigator.clipboard.writeText(text)); ok = true; } catch (e) { /* fall back below */ }
  if (!ok) {
    const t = document.createElement("textarea");
    t.value = text;
    t.style.position = "fixed"; t.style.opacity = "0";
    document.body.appendChild(t);
    t.select();
    try { ok = document.execCommand("copy"); } catch (e) { ok = false; }
    t.remove();
  }
  toast(ok ? `${what} copied.` : `Couldn't reach the clipboard.`);
}

$("copy-fen").addEventListener("click", () => {
  const fen = currentFen();
  if (fen) copyText(fen, "Position (FEN)"); else toast("No position on the board yet.");
});
$("copy-pgn").addEventListener("click", async () => {
  const res = await call("copy_pgn", tab === "play" ? "play" : "review");
  if (res) copyText(res.text, tab !== "play" && R.reviewed ? "Game with the coach's notes (PGN)" : "Game (PGN)");
});

// The advanced analyzer (uciboard) in its own window, on what is on the board here.
$("analyzer-btn").addEventListener("click", async () => {
  let where = "position", ply = null;
  if (tab === "play" && P.state && P.state.moves && P.state.moves.length) where = "play";
  else if (tab === "review" && R.game && R.node === null) { where = "review"; ply = R.cursor + 1; }
  const res = await call("open_analyzer", where, ply, currentFen() || "");
  if (!res) return;
  toast(res.message || (res.reused ? "The analyzer window shows this game now."
    : "The analyzer opened in its own window. Its engine is off until you press Analyse there."), 5000);
});

async function openPasted(text) {
  const s = await call("paste_text", text);
  if (!s) return;
  showTab("review");
  loadSummary(s);
  if (!s.moves.length) toast("Position opened. Explain this position, or ask the coach about it.", 5000);
}
$("paste-btn").addEventListener("click", async () => {
  let text = "";
  try { text = await soon(navigator.clipboard.readText()); } catch (e) { /* not allowed: ask for it */ }
  if (text && text.trim()) return openPasted(text);
  $("paste-area").value = "";
  $("paste-dialog").showModal();
  $("paste-area").focus();
});
$("paste-dialog").addEventListener("close", () => {
  if ($("paste-dialog").returnValue === "open" && $("paste-area").value.trim()) openPasted($("paste-area").value);
});
// Ctrl+V anywhere but in a text field opens what is on the clipboard.
document.addEventListener("paste", (e) => {
  if (e.target.closest("input, textarea, select, dialog")) return;
  const text = e.clipboardData && e.clipboardData.getData("text");
  if (!text || !text.trim()) return;
  e.preventDefault();
  openPasted(text);
});

// ---------------------------------------------------------------- set up a position

const SP = { cg: null, tool: null, timer: null, checked: null, seq: 0 };
const SP_ROLES = ["king", "queen", "rook", "bishop", "knight", "pawn"];
const SP_START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR";

function spPalette(color) {
  const el = $(color === "white" ? "sp-white" : "sp-black");
  el.innerHTML = SP_ROLES.map((r) =>
    `<button type="button" class="sp-piece" data-color="${color}" data-role="${r}" title="${color} ${r}"><piece class="${color} ${r}"></piece></button>`
  ).join("") + `<button type="button" class="sp-piece sp-erase" data-erase="1" title="Remove pieces: click them">&#x2715;</button>`;
  el.querySelectorAll(".sp-piece").forEach((b) => {
    b.addEventListener("click", () => spTool(b.dataset.erase ? "erase" : { color: b.dataset.color, role: b.dataset.role }));
    if (!b.dataset.erase) b.addEventListener("mousedown", (e) => {
      // drag it straight onto the board, too
      SP.cg.dragNewPiece({ color: b.dataset.color, role: b.dataset.role }, e);
    });
  });
}

function spTool(t) {
  const same = SP.tool && t && (t === SP.tool || (t.role && SP.tool.role === t.role && SP.tool.color === t.color));
  SP.tool = same ? null : t;
  document.querySelectorAll("#setup-pos .sp-piece").forEach((b) => {
    const on = SP.tool && (SP.tool === "erase" ? b.dataset.erase
      : b.dataset.role === SP.tool.role && b.dataset.color === SP.tool.color);
    b.classList.toggle("on", !!on);
  });
}

function spFen() {
  const turn = document.querySelector("input[name=sp-turn]:checked").value;
  const castle = [...document.querySelectorAll("#sp-castling input")]
    .filter((c) => c.checked && !c.disabled).map((c) => c.dataset.c).join("") || "-";
  const ep = $("sp-ep").value || "-";
  const n = Math.max(1, parseInt($("sp-move").value, 10) || 1);
  return `${SP.cg.getFen()} ${turn} ${castle} ${ep} 0 ${n}`;
}

function spChanged() {
  clearTimeout(SP.timer);
  SP.timer = setTimeout(spCheck, 120);
}

async function spCheck() {
  const fen = spFen();
  const seq = ++SP.seq;
  const r = await call("check_setup", fen);
  if (!r || seq !== SP.seq) return;
  SP.checked = r;
  document.querySelectorAll("#sp-castling input").forEach((c) => {
    const can = r.castling_possible[c.dataset.c];
    c.disabled = !can;
    if (!can) c.checked = false;
  });
  const ep = $("sp-ep"), was = ep.value;
  ep.innerHTML = `<option value="">none</option>` + r.ep_squares.map((s) => `<option>${s}</option>`).join("");
  ep.value = r.ep_squares.includes(was) ? was : "";
  if (document.activeElement !== $("sp-fen")) $("sp-fen").value = r.fen;
  $("sp-problems").innerHTML = r.problems.map((p) => `<li class="${r.ok ? "note" : "bad"}">${esc(p)}</li>`).join("");
  $("sp-ok").disabled = !r.ok;
}

function spLoad(fen) {
  const parts = (fen || "").trim().split(/\s+/);
  SP.cg.set({ fen: parts[0] || SP_START, lastMove: undefined });
  const turn = parts[1] === "b" ? "b" : "w";
  document.querySelector(`input[name=sp-turn][value=${turn}]`).checked = true;
  const castle = parts[2] || "-";
  document.querySelectorAll("#sp-castling input").forEach((c) => { c.checked = castle.includes(c.dataset.c); });
  $("sp-ep").innerHTML = `<option value="">none</option>` + (parts[3] && parts[3] !== "-" ? `<option selected>${parts[3]}</option>` : "");
  $("sp-move").value = parseInt(parts[5], 10) || 1;
  spCheck();
}

function spOpen() {
  if (!SP.cg) {
    SP.cg = Chessground($("sp-board"), {
      fen: SP_START, coordinates: true, animation: { enabled: false },
      movable: { free: true, color: "both", showDests: false, events: { afterNewPiece: spChanged } },
      draggable: { deleteOnDropOff: true },
      premovable: { enabled: false }, drawable: { enabled: false },
      highlight: { lastMove: false, check: false },
      events: {
        change: spChanged,
        select: (key) => {
          if (!SP.tool) return;
          const pieces = new Map();
          if (SP.tool === "erase") pieces.set(key, undefined);
          else {
            const now = SP.cg.state.pieces.get(key);
            const same = now && now.role === SP.tool.role && now.color === SP.tool.color;
            pieces.set(key, same ? undefined : { role: SP.tool.role, color: SP.tool.color });
          }
          SP.cg.setPieces(pieces);
          SP.cg.selectSquare(null);
          spChanged();
        },
      },
    });
    $("sp-board").addEventListener("contextmenu", (e) => {
      e.preventDefault();
      const key = SP.cg.getKeyAtDomPos([e.clientX, e.clientY]);
      if (key) { SP.cg.setPieces(new Map([[key, undefined]])); spChanged(); }
    });
    spPalette("white");
    spPalette("black");
  }
  spTool(null);
  SP.cg.set({ orientation });
  spLoad(currentFen() || START);
  $("setup-pos").showModal();
  SP.cg.redrawAll();
}

$("setup-pos-btn").addEventListener("click", spOpen);
document.querySelectorAll("input[name=sp-turn], #sp-castling input").forEach((i) => i.addEventListener("change", spChanged));
$("sp-ep").addEventListener("change", spChanged);
$("sp-move").addEventListener("input", spChanged);
$("sp-start").addEventListener("click", () => spLoad(`${SP_START} w KQkq - 0 1`));
$("sp-clear").addEventListener("click", () => spLoad("8/8/8/8/8/8/8/8 w - - 0 1"));
$("sp-current").addEventListener("click", () => spLoad(currentFen() || START));
$("sp-flip").addEventListener("click", () => SP.cg.toggleOrientation());
$("sp-copy").addEventListener("click", () => copyText(SP.checked ? SP.checked.fen : spFen(), "The FEN"));
$("sp-paste").addEventListener("click", async () => {
  let text = "";
  try { text = await soon(navigator.clipboard.readText()); } catch (e) { /* not allowed */ }
  if (text && text.trim()) spLoad(text.trim());
  else { $("sp-fen").focus(); $("sp-fen").select(); toast("Paste the FEN into the FEN box (Ctrl+V), then press Enter.", 5000); }
});
$("sp-fen").addEventListener("keydown", (e) => {
  if (e.key === "Enter") { e.preventDefault(); spLoad($("sp-fen").value); $("sp-fen").blur(); }
});
$("sp-fen").addEventListener("change", () => spLoad($("sp-fen").value));
$("sp-ok").addEventListener("click", async () => {
  const fen = SP.checked && SP.checked.ok ? SP.checked.fen : spFen();
  const s = await call("open_setup", fen);
  if (!s) return;
  $("setup-pos").close();
  showTab("review");
  loadSummary(s);
  toast("Position set up. Explain this position, or ask the coach about it.", 5000);
});

// ---------------------------------------------------------------- play

const P = { state: null, busy: false, hint: null, alert: null };

// Hints come one step at a time; the board shows the latest step's marks.
function hintHtml(h) {
  return `<ol>${h.steps.map((st) => `<li>${esc(figurineText(st.text))}</li>`).join("")}</ol>`;
}
function hintShapes(h) {
  return h && h.steps.length ? h.steps[h.steps.length - 1].shapes : [];
}
function hintLabel(h) {
  if (!h) return "Hint";
  return h.n >= h.total ? "No more hints" : `Hint ${h.n + 1} of ${h.total}`;
}

$("elo").addEventListener("input", () => {
  $("elo-out").textContent = $("elo").value;
  showOpponent();
});

// Say who the player will actually face: Maia at the chosen rating, or, when
// Maia is missing, Stockfish at its effective (possibly clamped) strength.
let opponentSeq = 0;
async function showOpponent() {
  const seq = ++opponentSeq;
  const op = await call("play_opponent", Number($("elo").value));
  if (!op || seq !== opponentSeq) return;
  opponentNote($("opponent-note"), op);
  $("play-sub").textContent = op.human_like
    ? "Maia plays like a human of the rating you choose, mistakes included. When the game ends, review it here."
    : "Pick a rating and play. When the game ends, review it here.";
}

function opponentNote(el, op) {
  el.textContent = op ? op.note : "";
  el.classList.toggle("warn", !!op && !op.human_like);
}

$("start-game").addEventListener("click", startGame);
$("new-game").addEventListener("click", () => {
  P.hint = null;
  P.alert = null;
  $("play-live").hidden = true;
  $("play-setup").hidden = false;
  showOpponent();
  P.state = null;
  renderPlayBoard();
});

async function startGame() {
  const color = document.querySelector("input[name=color]:checked").value;
  $("start-game").disabled = true;
  $("play-status").textContent = "Setting up the board…";
  const st = await call("new_game", color, Number($("elo").value));
  $("start-game").disabled = false;
  if (!st) return;
  $("play-setup").hidden = true;
  $("play-live").hidden = false;
  applyPlayState(st);
}

function applyPlayState(st) {
  if (!P.state || P.state.fen !== st.fen) P.hint = null;   // hints belong to one position
  if (tab === "play") showOpening(st.opening, true);
  P.state = st;
  P.busy = false;
  P.alert = st.alert || null;
  setOrientation(st.orientation);
  renderPlayBoard();
  $("play-status").textContent = st.status;
  if (st.saved_to) toast(`Game kept in your games (${st.saved_to}).`);
  opponentNote($("play-opponent"), st.opponent_info);
  fillMoveGrid($("play-moves"), st.moves, st.moves.length - 1, null, false);
  $("takeback").hidden = st.over;
  $("resign").hidden = st.over;
  renderPlayHelp();
  $("review-played").hidden = !st.over;
  $("save-pgn").hidden = !st.over && st.moves.length === 0;
  $("new-game").hidden = !st.over;
}

function renderPlayHelp() {
  const st = P.state;
  const mine = st && !st.over && st.turn === st.orientation;
  $("play-hint-btn").hidden = !mine;
  $("play-hint-btn").textContent = hintLabel(P.hint);
  $("play-hint-btn").disabled = !!P.hint && P.hint.n >= P.hint.total;
  $("play-hint").hidden = !(mine && P.hint);
  $("play-hint").innerHTML = P.hint ? hintHtml(P.hint) : "";
  $("play-alert").hidden = !P.alert;
  $("play-alert-text").textContent = P.alert ? figurineText(P.alert.text) : "";
}

$("play-hint-btn").addEventListener("click", async () => {
  if (P.busy) return;
  const btn = $("play-hint-btn");
  btn.disabled = true;
  btn.textContent = "Thinking…";
  const h = await call("play_hint");
  if (h) P.hint = h;
  renderPlayHelp();
  renderPlayBoard();
});
$("alert-back").addEventListener("click", () => {
  P.alert = null;
  renderPlayHelp();
  renderPlayBoard();
});
$("alert-play").addEventListener("click", async () => {
  const a = P.alert;
  if (!a) return;
  P.alert = null;
  P.busy = true;
  renderPlayHelp();
  $("play-status").textContent = `${P.state.opponent} is thinking…`;
  const st = await call("play_move", a.uci, true);
  if (!st) { P.busy = false; renderPlayBoard(); return; }
  applyPlayState(st);
});

function renderPlayBoard() {
  if (tab !== "play") return;
  renderPlayers();
  setEval(50);
  board.setAutoShapes([]);
  if (!P.state) {
    const c = document.querySelector("input[name=color]:checked").value;
    setOrientation(c === "black" ? "black" : "white");
    showOpening(null);
    board.set({ fen: START, lastMove: undefined, check: false, movable: { color: undefined, dests: new Map() } });
    return;
  }
  const st = P.state;
  showOpening(st.opening, false);
  board.set({
    fen: st.fen,
    turnColor: st.turn,
    lastMove: st.last_move ? sqs(st.last_move) : undefined,
    check: st.check,
    movable: {
      free: false,
      color: P.busy || st.over ? undefined : st.orientation,
      dests: new Map(Object.entries(st.dests)),
      showDests: true,
      events: { after: onPlayerMove },
    },
  });
  if (P.hint && P.hint.fen === st.fen) board.setAutoShapes(hintShapes(P.hint));
}

async function onPlayerMove(orig, dest) {
  let uci = orig + dest;
  if (await api().needs_promotion(orig, dest) === true) {
    const piece = await pickPromotion();
    if (!piece) { renderPlayBoard(); return; }
    uci += piece;
  }
  P.busy = true;
  P.alert = null;
  renderPlayHelp();
  board.set({ movable: { color: undefined } });
  $("play-status").textContent = `${P.state.opponent} is thinking…`;
  const st = await call("play_move", uci);
  if (!st) { P.busy = false; renderPlayBoard(); $("play-status").textContent = P.state.status; return; }
  applyPlayState(st);
}

function pickPromotion() {
  return new Promise((resolve) => {
    const box = $("promo");
    box.hidden = false;
    const done = (p) => { box.hidden = true; box.onclick = null; resolve(p); };
    box.onclick = (e) => {
      const b = e.target.closest("button");
      done(b ? b.dataset.piece : null);
    };
  });
}

$("takeback").addEventListener("click", async () => { const st = await call("takeback"); if (st) applyPlayState(st); });
$("resign").addEventListener("click", async () => { const st = await call("resign"); if (st) applyPlayState(st); });
$("save-pgn").addEventListener("click", async () => {
  const res = await call("save_pgn_dialog");
  if (res && res.saved) toast(`Saved ${res.saved}`);
});
$("review-played").addEventListener("click", async () => {
  const summary = await call("review_played_game");
  if (!summary) return;
  showTab("review");
  loadSummary(summary);
  startReview();
});

// ---------------------------------------------------------------- settings

const SETTINGS_FIELDS = ["stockfish_path", "book_path", "maia_cmd", "model", "player_name", "player_elo", "depth",
                         "comment_language", "library_dir", "max_seconds", "blunder_alert", "lichess_token",
                         "theme", "coach_llm", "online_service", "online_url", "online_model", "online_key"];
const SETTINGS_CHECKS = ["autosave", "start_maximized", "online_one_request"];

// Who writes the coach's words: Ollama here, or an online model with the user's key.
let SERVICES = {};
function coachLlm() {
  const f = $("settings-form");
  const online = f.elements.coach_llm.value === "online";
  $("online-fields").classList.toggle("off", !online);
  $("ollama-fields").classList.toggle("off", online);
  for (const el of $("online-fields").querySelectorAll("input, select, button")) el.disabled = !online;
  f.elements.model.disabled = online;
  const svc = SERVICES[$("online-service").value] || {};
  $("online-url").placeholder = svc.url || "https://…/v1";
  $("key-page").textContent = svc.key_page ? `(get one at ${svc.key_page})` : "";
  $("online-privacy").textContent = svc.privacy || "";
}
for (const el of document.querySelectorAll('#settings-form input[name="coach_llm"]')) el.addEventListener("change", coachLlm);
$("online-service").addEventListener("change", () => { $("online-models").innerHTML = ""; coachLlm(); });
$("list-models").addEventListener("click", async () => {
  const res = await call("list_online_models", $("online-service").value, $("online-url").value.trim(),
                         $("online-key").value.trim());
  if (!res) return;
  $("online-models").innerHTML = res.models.map((m) => `<option value="${esc(m)}">`).join("");
  toast(res.models.length ? `${res.models.length} models: click the Model box to choose one.`
    : "The service listed no models for this key.", 5000);
  $("online-model").focus();
});
$("open-settings").addEventListener("click", async () => {
  const s = await call("get_settings");
  if (!s) return;
  settingsCache = s; showCoachStatus();
  const f = $("settings-form");
  SERVICES = s.online_services || {};
  $("online-service").innerHTML = Object.entries(SERVICES)
    .map(([k, v]) => `<option value="${esc(k)}">${esc(v.name)}</option>`).join("");
  for (const k of SETTINGS_FIELDS) {
    const el = f.elements[k], v = String(s[k] ?? "");
    // a value set in the config file that the list doesn't offer: keep it
    if (el.tagName === "SELECT" && v && ![...el.options].some((o) => o.value === v)) el.add(new Option(v, v));
    el.value = v;
  }
  for (const k of SETTINGS_CHECKS) f.elements[k].checked = !!s[k];
  coachLlm();
  $("settings-file").textContent = `Saved to ${s.config_file}`;
  $("settings-error").hidden = true;
  $("settings").showModal();
});
// the voice for reading aloud: kept in this browser (it belongs to this computer)
function fillVoices() {
  const sel = $("voice-pick");
  let voices = [];
  try { voices = window.speechSynthesis ? window.speechSynthesis.getVoices() : []; } catch (e) { voices = []; }
  const en = voices.filter((v) => /^en/i.test(v.lang));
  const cur = pickVoice();
  sel.innerHTML = (en.length ? en : voices).map((v) => `<option>${esc(v.name)}</option>`).join("")
    || `<option value="">No voice on this computer</option>`;
  if (cur) sel.value = cur.name;
}
try { if (window.speechSynthesis) window.speechSynthesis.onvoiceschanged = fillVoices; } catch (e) { /* no speech */ }
$("voice-pick").addEventListener("change", () => {
  try { localStorage.setItem("voice", $("voice-pick").value); } catch (e) { /* storage off */ }
  say("This is how the coach will sound.");
});
$("open-settings").addEventListener("click", fillVoices);

// the look changes as you pick it; Cancel puts the saved one back
$("theme-pick").addEventListener("change", () => applyTheme($("theme-pick").value));
$("settings").addEventListener("close", () => applyTheme((settingsCache && settingsCache.theme) || "auto"));
$("settings-form").addEventListener("submit", async (e) => {
  if (e.submitter && e.submitter.value === "cancel") return;   // let the dialog close
  e.preventDefault();
  const f = e.target;
  const values = Object.fromEntries(SETTINGS_FIELDS.map((k) => [k, String(f.elements[k].value || "").trim()]));
  for (const k of SETTINGS_CHECKS) values[k] = f.elements[k].checked;
  const res = await api().save_settings(values);
  if (res.error) {
    $("settings-error").textContent = res.error;
    $("settings-error").hidden = false;
    return;
  }
  settingsCache = res; showCoachStatus();
  applyTheme(res.theme);
  $("settings").close();
  toast("Settings saved.");
  if (R.game && R.game.tree) renderNotes();
});

// ---------------------------------------------------------------- practice
//
// Your reviewed mistakes come back as positions to solve. The board takes
// one move; Stockfish (in Python) judges it against the review's numbers.

const X = { drills: [], i: 0, result: null, loaded: null, busy: false, hint: null };
const VERDICT = { best: "Correct", good: "That works too", repeat: "Same move as in the game",
                  miss: "Not quite", revealed: "The answer", hinted: "Correct, with hints" };

document.querySelectorAll("input[name=pscope]").forEach((r) =>
  r.addEventListener("change", () => { X.loaded = null; openPractice(); }));
$("drill-next").addEventListener("click", () => {
  if (!X.drills.length) return;
  X.i = (X.i + 1) % X.drills.length;
  X.result = null;
  X.hint = null;
  renderDrill();
});
$("drill-retry").addEventListener("click", () => { X.result = null; X.hint = null; renderDrill(); });
$("drill-hint").addEventListener("click", async () => {
  const d = curDrill();
  if (!d || X.busy || X.result) return;
  const btn = $("drill-hint");
  btn.disabled = true;
  btn.textContent = "Thinking…";
  const h = await call("practice_hint", d.id);
  if (h) X.hint = h;
  renderDrill();
});
$("drill-reveal").addEventListener("click", () => submitDrill(null));


async function openPractice() {
  let scope = document.querySelector("input[name=pscope]:checked").value;
  if (scope === "game" && !R.reviewed) {
    scope = "all";
    document.querySelector("input[name=pscope][value=all]").checked = true;
  }
  if (X.loaded !== scope) {
    X.drills = []; X.result = null; X.i = 0; X.hint = null;
    renderDrill();
    const res = await call("practice_drills", scope);
    X.loaded = scope;
    X.drills = res ? res.drills : [];
    $("practice-empty").textContent = res ? res.empty : "";
    $("practice-focus").textContent = res?.recommendation || "";
    $("practice-focus").hidden = !res?.recommendation;
  }
  renderDrill();
}

const curDrill = () => X.drills[X.i] || null;

function lineText(fen, sans) {
  const parts = fen.split(" ");
  let n = Number(parts[5]) || 1, white = parts[1] === "w";
  return sans.map((san, k) => {
    const s = white ? `${n}. ${san}` : (k === 0 ? `${n}...${san}` : san);
    if (!white) n += 1;
    white = !white;
    return figurine(s);
  }).join(" ");
}

function renderDrill() {
  const d = curDrill();
  $("practice-empty").hidden = !!d || !X.loaded;
  $("drill").hidden = !d;
  renderPlayers();
  setEval(50);
  if (!d) {
    if (tab === "practice") {
      board.set({ fen: START, lastMove: undefined, check: false, movable: { color: undefined, dests: new Map() } });
      board.setAutoShapes([]);
    }
    return;
  }
  const where = d.game_name ? ` · ${d.game_name}` : "";
  const p = d.progress || {};
  const record = p.tries ? ` · solved ${p.solved} of ${p.tries} ${p.tries === 1 ? "try" : "tries"}` : "";
  const why = d.queue ? ` · ${d.queue}` : "";           // all games: why it is in this place
  $("drill-count").textContent = `Exercise ${X.i + 1} of ${X.drills.length}${where}${why}${record}`;
  const side = d.color === "white" ? "White" : "Black";
  $("drill-prompt").innerHTML = `${side} to move. In the game you played <b>${esc(figurine(d.move_label))}</b>, ${/^[aeiou]/i.test(d.label) ? "an" : "a"} ${esc(d.label.toLowerCase())}. Find a better move.`;
  const r = X.result;
  $("drill-reveal").hidden = !!r;
  const hint = !r && X.hint && X.hint.fen === d.fen ? X.hint : null;
  $("drill-hint").hidden = !!r;
  $("drill-hint").textContent = hintLabel(hint);
  $("drill-hint").disabled = !!hint && hint.n >= hint.total;
  $("drill-hint-box").hidden = !hint;
  $("drill-hint-box").innerHTML = hint ? hintHtml(hint) : "";
  $("drill-retry").hidden = !r || ["best", "revealed", "hinted"].includes(r.verdict);
  $("drill-result").innerHTML = r ? drillResultHtml(d, r) : "";
  if (tab !== "practice") return;
  if (orientation !== d.color) setOrientation(d.color);
  board.set({
    fen: d.fen,
    turnColor: d.color,
    lastMove: undefined,
    check: false,
    movable: {
      free: false,
      color: r || X.busy ? undefined : d.color,
      dests: new Map(Object.entries(d.dests || {})),
      showDests: true,
      events: { after: onDrillMove },
    },
  });
  board.setAutoShapes(drillShapes(d, r, hint));
}

function drillShapes(d, r, hint) {
  const shapes = [];
  if (r) {
    if (r.answer_san && r.verdict !== "best") {
      const u = r.answer_uci || "";
      if (u) shapes.push({ orig: u.slice(0, 2), dest: u.slice(2, 4), brush: r.verdict === "good" ? "played" : "attack" });
    }
    shapes.push({ orig: d.best_uci.slice(0, 2), dest: d.best_uci.slice(2, 4), brush: "defend" });
  } else if (hint) {
    shapes.push(...hintShapes(hint));
  }
  return shapes;
}

function drillResultHtml(d, r) {
  const cls = ["best", "good", "hinted"].includes(r.verdict) ? "ok" : "no";
  let html = `<p class="verdict ${cls}"><b>${esc(VERDICT[r.verdict] || "")}.</b> ${esc(figurineText(r.message))}</p>`;
  if (r.line && r.line.length) html += `<p class="line"><b class="k">Engine line</b> ${esc(lineText(d.fen, r.line))}</p>`;
  if (d.difficulty && LEVEL_TEXT[d.difficulty]) html += `<p class="difficulty d-${d.difficulty}">${esc(LEVEL_TEXT[d.difficulty])}</p>`;
  if (d.explanation) html += `<div class="drill-why"><b class="k">The coach said in the review</b>${renderAnnotation(d.explanation)}</div>`;
  return html;
}

async function onDrillMove(orig, dest) {
  const d = curDrill();
  if (!d) return;
  let uci = orig + dest;
  const piece = board.state.pieces.get(dest);
  if (piece && piece.role === "pawn" && (dest[1] === "8" || dest[1] === "1")) {
    const promo = await pickPromotion();
    if (!promo) { renderDrill(); return; }
    uci += promo;
  }
  await submitDrill(uci);
}

async function submitDrill(uci) {
  const d = curDrill();
  if (!d || X.busy) return;
  X.busy = true;
  board.set({ movable: { color: undefined } });
  $("drill-result").innerHTML = `<p class="sub">Checking with Stockfish…</p>`;
  const res = uci ? await call("practice_answer", d.id, uci) : await call("practice_reveal", d.id);
  X.busy = false;
  if (!res) { renderDrill(); return; }
  res.answer_uci = uci || "";
  d.progress = res.progress || d.progress;
  X.result = res;
  X.hint = null;
  renderDrill();
  if (uci) board.set({ fen: d.fen });        // show the position, arrows carry the moves
}

// ---------------------------------------------------------------- games
//
// The library: ordinary PGN files (Played.pgn, Reviewed.pgn and any you
// add) with an index. Double-click or Open puts a game in the Review tab
// (with its review, if it was reviewed before). The explorer reads the
// same games' openings.

const G = { sort: "date", desc: true, selected: null, rows: [], line: [], ex: null,
            armed: false, timer: null };
for (const id of ["lib-file", "lib-mine", "lib-result", "lib-reviewed"])
  $(id).addEventListener("change", () => openGames());
$("lib-q").addEventListener("input", () => { clearTimeout(G.timer); G.timer = setTimeout(openGames, 250); });
document.querySelectorAll(".lib-table:not(.ex-table) th[data-sort]").forEach((th) => th.addEventListener("click", () => {
  G.desc = G.sort === th.dataset.sort ? !G.desc : th.dataset.sort === "date";
  G.sort = th.dataset.sort;
  document.querySelectorAll(".lib-table th[data-sort]").forEach((x) => x.classList.remove("sorted", "desc"));
  th.classList.add("sorted");
  if (G.desc) th.classList.add("desc");
  openGames();
}));
$("lib-add").addEventListener("click", async () => {
  const res = await call("library_add_dialog");
  if (res && res.file) {
    toast(`Added ${res.games} game${res.games === 1 ? "" : "s"} as ${res.file}.`);
    $("lib-file").value = "";
    openGames();
  }
});
$("lib-open").addEventListener("click", () => G.selected !== null && openFromLibrary(G.selected));

// ---- Import: your games from Lichess or Chess.com (online, on request).
// Step 1 finds them; step 2 lists them to pick from (all new ones ticked),
// or opens one straight in Review.
const IMP = { rows: [], picked: new Set() };
function importUser() {
  const s = settingsCache || {};
  return ($("import-site").value === "lichess" ? s.lichess_user : s.chesscom_user) || s.player_name || "";
}
function importStep(n) {
  $("import-export").hidden = $("import-site").value !== "lichess";
  $("import-step1").hidden = n !== 1;
  $("import-step2").hidden = n !== 2;
  $("import-back").hidden = n !== 2;
  $("import-error").hidden = true;
  $("import-go").disabled = false;
  importLabel();
}
function importLabel() {
  if (!$("import-step2").hidden) {
    const n = IMP.picked.size;
    $("import-go").textContent = n ? `Import ${n} game${n === 1 ? "" : "s"}` : "Nothing picked";
    $("import-go").disabled = !n;
  } else {
    $("import-go").textContent = "Find games";
  }
}
function importVisible() {
  const q = $("import-filter").value.trim().toLowerCase();
  return IMP.rows.filter((g) => !q || [g.white, g.black, g.opening, g.speed, g.date, g.result]
    .join(" ").toLowerCase().includes(q));
}
function renderImport() {
  const rows = importVisible();
  $("import-rows").innerHTML = rows.map((g) => {
    const name = (n, elo) => `${esc(n)}${elo ? ` <span class="sub">${esc(elo)}</span>` : ""}`;
    return `<tr data-key="${esc(g.key)}" class="${g.have ? "have" : ""}">`
      + `<td>${g.have ? "" : `<input type="checkbox" ${IMP.picked.has(g.key) ? "checked" : ""} aria-label="Import this game">`}</td>`
      + `<td>${esc(g.date)}</td><td>${name(g.white, g.white_elo)}</td><td>${name(g.black, g.black_elo)}</td>`
      + `<td>${esc(g.result)}</td><td>${esc(g.speed)}</td><td title="${esc(g.opening)}">${esc(g.opening)}</td>`
      + `<td class="num">${g.moves}</td>`
      + `<td><button type="button" class="rv" title="${g.have ? "Open it in Review" : "Import this game and open it in Review"}">Review</button></td></tr>`;
  }).join("");
  $("import-rows").querySelectorAll("tr").forEach((tr) => {
    const key = tr.dataset.key;
    const box = tr.querySelector("input");
    if (box) box.addEventListener("change", () => {
      if (box.checked) IMP.picked.add(key); else IMP.picked.delete(key);
      importLabel();
    });
    tr.querySelector(".rv").addEventListener("click", async () => {
      const s = await call("import_review", key);
      if (!s) return;
      $("import-dialog").close();
      settingsCache = await api().get_settings(); showCoachStatus();
      showTab("review");
      loadSummary(s);
    });
  });
  const fresh = rows.filter((g) => !g.have);
  $("import-all").checked = fresh.length > 0 && fresh.every((g) => IMP.picked.has(g.key));
  importLabel();
}
$("import-filter").addEventListener("input", renderImport);
$("import-all").addEventListener("change", () => {
  for (const g of importVisible()) if (!g.have) {
    if ($("import-all").checked) IMP.picked.add(g.key); else IMP.picked.delete(g.key);
  }
  renderImport();
});
$("lib-import").addEventListener("click", () => {
  $("import-user").value = importUser();
  importStep(1);
  $("import-dialog").showModal();
});
$("import-site").addEventListener("change", () => {
  $("import-user").value = importUser();
  $("import-export").hidden = $("import-site").value !== "lichess";
  $("export-status").textContent = "";
});
$("import-export").addEventListener("click", async () => {
  const button = $("import-export");
  button.disabled = true;
  $("export-status").textContent = "Choose where to save the full archive.";
  try {
    const result = await api().export_lichess_dialog($("import-user").value.trim());
    $("export-status").textContent = result.error || (result.cancelled ? "" : "Saved to " + result.file);
  } finally { button.disabled = false; }
});
$("import-back").addEventListener("click", () => importStep(1));
$("import-form").addEventListener("submit", async (e) => {
  if (e.submitter && e.submitter.value === "cancel") return;
  e.preventDefault();
  const fail = (msg) => { $("import-error").textContent = msg; $("import-error").hidden = false; };
  if (!$("import-step1").hidden) {                          // step 1: find them
    const site = $("import-site").value, user = $("import-user").value.trim();
    if (!user) return fail("Type your name on that site.");
    $("import-go").disabled = true;
    $("import-go").textContent = "Downloading…";
    $("import-error").hidden = true;
    const res = await api().import_find(site, user, $("import-period").value);
    if (res.error) { importStep(1); return fail(res.error); }
    IMP.rows = res.games;
    IMP.picked = new Set(res.games.filter((g) => !g.have).map((g) => g.key));
    $("import-found").textContent = `${res.games.length} game${res.games.length === 1 ? "" : "s"} found on ${res.site}`
      + `, ${res.new} new` + (res.games.length > res.new ? ` (the others are already in your games)` : "");
    $("import-filter").value = "";
    importStep(2);
    renderImport();
    return;
  }
  // step 2: add the ones picked
  $("import-go").disabled = true;
  const res = await api().import_add([...IMP.picked]);
  if (res.error) { $("import-go").disabled = false; return fail(res.error); }
  $("import-dialog").close();
  settingsCache = await api().get_settings(); showCoachStatus();              // the name is now known as yours
  toast(`Added ${res.added} game${res.added === 1 ? "" : "s"} from ${res.site} to ${res.file}.`, 5000);
  fillFiles([...new Set([...[...$("lib-file").options].map((o) => o.value).filter(Boolean), res.file])]);
  $("lib-file").value = res.file;
  openGames();
});
$("lib-remove").addEventListener("click", async () => {
  if (G.selected === null) return;
  // two clicks, no dialog: the first arms it, the second removes
  if (!G.armed) {
    G.armed = true;
    $("lib-remove").textContent = "Click again to remove";
    setTimeout(() => { G.armed = false; $("lib-remove").textContent = "Remove from file…"; }, 3000);
    return;
  }
  G.armed = false;
  $("lib-remove").textContent = "Remove from file…";
  const res = await call("library_remove", G.selected);
  if (res) { G.selected = null; toast("Removed."); openGames(); }
});
$("ex-start").addEventListener("click", () => { G.line = []; explore(); });
$("ex-source").addEventListener("change", () => explore());
for (const id of ["ex-file", "ex-mine"]) $(id).addEventListener("change", () => explore());
$("ex-back").addEventListener("click", () => { G.line.pop(); explore(); });

function openGames() {
  listGames();
}

async function listGames() {
  const res = await call("library_list", {
    text: $("lib-q").value, file: $("lib-file").value, mine: $("lib-mine").value,
    result: $("lib-result").value, reviewed: $("lib-reviewed").checked, sort: G.sort, desc: G.desc });
  if (!res) return;
  fillFiles(res.files);
  G.rows = res.games;
  $("lib-path").textContent = `Folder: ${res.folder}`;
  $("lib-path").title = res.folder;
  const meName = (res.me || "").toLowerCase();
  $("lib-rows").innerHTML = res.games.map((g) => {
    const me = (n) => (meName && n.toLowerCase() === meName ? " me" : "");
    const opening = g.eco || g.opening ? `${esc(g.eco)} ${esc(g.opening)}`.trim() : "";
    return `<tr data-id="${g.id}" class="${g.id === G.selected ? "sel" : ""}" title="${esc(g.event)} · ${esc(g.file)}">`
      + `<td class="${me(g.white)}">${esc(g.white)}</td><td class="${me(g.black)}">${esc(g.black)}</td>`
      + `<td>${esc(g.result === "1/2-1/2" ? "½-½" : g.result)}</td><td>${esc(g.date.replace(/\.\?\?/g, ""))}</td>`
      + `<td class="op" title="${opening}">${opening}</td><td class="num">${Math.ceil(g.plies / 2)}</td>`
      + `<td>${g.reviewed ? "✓" : ""}</td></tr>`;
  }).join("");
  $("lib-rows").querySelectorAll("tr").forEach((tr) => {
    tr.addEventListener("click", () => selectRow(Number(tr.dataset.id)));
    tr.addEventListener("dblclick", () => openFromLibrary(Number(tr.dataset.id)));
  });
  const shown = res.games.length;
  $("lib-count").textContent = res.total ? `${shown < res.total ? `${shown} of ` : ""}${res.total} game${res.total === 1 ? "" : "s"}` : "";
  $("lib-empty").hidden = res.total > 0;
  $("lib-empty").textContent = res.files.length
    ? "No games match." : "No games yet. Play or review a game, or add a PGN file.";
  selectRow(res.games.some((g) => g.id === G.selected) ? G.selected : null);
}

function fillFiles(files, id = "lib-file") {
  const sel = $(id), cur = sel.value;
  sel.innerHTML = `<option value="">All files</option>` + files.map((f) => `<option>${esc(f)}</option>`).join("");
  sel.value = files.includes(cur) ? cur : "";
}

function selectRow(id) {
  G.selected = id;
  $("lib-rows").querySelectorAll("tr").forEach((tr) => tr.classList.toggle("sel", Number(tr.dataset.id) === id));
  $("lib-open").disabled = id === null;
  $("lib-remove").disabled = id === null;
}

async function openFromLibrary(id) {
  const res = await call("library_open", id);
  if (!res) return;
  showTab("review");
  loadSummary(res);
}

async function explore() {
  const source = $("ex-source").value;
  // which file and whose games: for your own games only
  $("ex-mine").hidden = $("ex-file").hidden = !!source;
  if (source) $("ex-empty").hidden = true;
  const res = await call("library_explore", G.line, source ? "" : $("ex-mine").value,
                         source ? "" : $("ex-file").value, source);
  if (!res) {
    if (source && !G.line.length) { $("ex-source").value = ""; return explore(); }   // e.g. no token yet
    G.line.pop();
    return;
  }
  fillFiles(res.files || [], "ex-file");
  G.ex = res;
  $("ex-line").textContent = res.line || "Starting position";
  $("ex-back").disabled = $("ex-start").disabled = !G.line.length;
  const mine = source ? "" : $("ex-mine").value;
  $("ex-score-h").textContent = mine === "white" || mine === "black" ? "Your score"
    : `${res.turn === "white" ? "White" : "Black"}'s score`;
  $("ex-games-h").title = source ? `${res.label}: games that reached this position` : "Your games";
  // the book's moves (with the coach's idea) and your games' moves, merged
  const book = (res.book && res.book.moves) || [];
  const byUci = {};
  for (const b of book) byUci[b.uci] = { uci: b.uci, san: b.san, games: 0, white: 0, draws: 0, black: 0, score: null, book: b };
  for (const m of res.moves) byUci[m.uci] = Object.assign(byUci[m.uci] || {}, m);
  const share = (m) => (m.book ? m.book.share : 0);
  const rows = Object.values(byUci).sort((a, b) => source
    ? (b.games - a.games) || (share(b) - share(a))            // what is played most first
    : (share(b) - share(a)) || (b.games - a.games));
  const op = res.opening ? `<b>${esc(res.opening.eco)} ${esc(res.opening.name)}</b>` : "";
  const here = res.book && res.book.verdict ? ` <span class="sub">Stockfish: ${esc(res.book.verdict)}</span>` : "";
  const last = G.line.length ? res.line.split(" ").slice(-1)[0] : "";
  let src = "";
  if (source) {
    const when = (res.cached || "").replace("T", " ");
    src = `<p class="sub ex-src">${esc(res.label)}${source === "lichess" ? " around your rating (blitz, rapid, classical)" : ""}`
      + ` · ${Number(res.games || 0).toLocaleString()} games`
      + (res.stale ? ` · <b>offline: Lichess's answer from ${esc(when)}</b>` : when ? ` · as of ${esc(when)}` : "") + `</p>`;
  }
  $("ex-about").innerHTML = src + (op || here ? `<p>${op}${here}</p>` : "")
    + (res.why ? `<p class="why"><b class="k">The idea of ${esc(figurine(last))}</b> ${esc(figurineText(res.why))}</p>` : "")
    + (!res.study || !res.study.ideas
      ? `<p class="sub">Run <code>chesscoach book study</code> once to add an opening book's moves here, each with the coach's explanation of its idea.</p>` : "");
  G.ex.rows = rows;
  $("ex-rows").innerHTML = rows.map((m) => {
    const t = m.white + m.draws + m.black || 1;
    const seg = (cls, k) => {
      const pct = Math.round(100 * k / t);
      return k ? `<i class="${cls}" style="width:${100 * k / t}%">${pct >= 18 ? pct + "%" : ""}</i>` : "";
    };
    const bar = `<span class="wdl">${seg("w", m.white)}${seg("d", m.draws)}${seg("b", m.black)}</span>`;
    const bk = m.book;
    const tip = [bk && bk.idea ? bk.idea : "", m.rating ? `average rating ${m.rating}` : ""].filter(Boolean).join(" · ");
    return `<tr data-uci="${m.uci}"${tip ? ` title="${esc(tip)}"` : ""} class="${bk ? "inbook" : ""}">`
      + `<td class="mv-san">${esc(figurine(m.san))}${bk && bk.idea ? ' <span class="has-idea" aria-label="has an idea">●</span>' : ""}</td>`
      + `<td class="num">${bk ? Math.round(bk.share * 100) + "%" : ""}</td>`
      + `<td class="verdict">${bk && bk.verdict ? esc(bk.verdict) : ""}</td>`
      + `<td class="num">${m.games ? Number(m.games).toLocaleString() : ""}</td>`
      + `<td title="${m.white} · ${m.draws} · ${m.black}">${m.games ? bar : ""}</td><td class="num">${m.score === null || m.score === undefined ? "–" : m.score + "%"}</td></tr>`;
  }).join("");
  $("ex-rows").querySelectorAll("tr").forEach((tr) => tr.addEventListener("click", () => {
    G.line.push(tr.dataset.uci);
    explore();
  }));
  $("ex-empty").hidden = rows.length > 0;
  $("ex-empty").textContent = source ? `No ${res.label.toLowerCase()} game reached this position.`
    : res.games === 0 && !G.line.length
    ? (mine ? "None of your games yet: set your name in Settings, as it appears in your PGNs." : "No games yet.")
    : "No game in your library reached this position.";
  renderExplorerBoard();
}

function renderGamesBoard() {
  if (tab !== "games") return;
  renderPlayers();
  setEval(50);
  board.setAutoShapes([]);
  board.set({ fen: START, lastMove: undefined, check: false, movable: { color: undefined, dests: new Map() } });
}

const recall = { active: false, card: null, answered: false, busy: false, request: 0 };

function drawRecall() {
  if (tab !== "openings" || !recall.active) return;
  const c = recall.card;
  const playable = c && !recall.answered && !recall.busy;
  if (c && orientation !== c.turn) setOrientation(c.turn);
  board.setAutoShapes([]);
  board.set({ fen: c?.fen || START, turnColor: c?.turn || "white", lastMove: undefined, check: false,
    movable: { free: false, color: playable ? c.turn : undefined,
      dests: new Map(Object.entries(playable ? c.dests : {})),
      events: { after: async (o, d) => {
        let move = o + d;
        if (isPromotion(o, d)) {
          const piece = await pickPromotion();
          if (!piece || recall.card !== c) { drawRecall(); return; }
          move += piece;
        }
        submitRecall(move);
      } } } });
  $("recall-form").hidden = !playable;
  $("recall-next").hidden = !recall.answered;
}

async function loadRecall(fromGame = false) {
  const request = ++recall.request;
  recall.card = null;
  recall.answered = recall.busy = false;
  $("recall-move").value = "";
  drawRecall();
  const card = await call(fromGame === true ? "opening_deviation" : "opening_card", $("recall-side").value);
  if (request !== recall.request) return;
  recall.card = card?.fen ? card : null;
  $("recall-status").textContent = card?.played ? "You played " + card.played + ". Find a saved repertoire move."
    : !card ? "Could not load the position."
    : fromGame === true && !recall.card ? "No deviation found in a saved position for this colour."
    : recall.card ? "Play a repertoire move on the board or enter it below."
    : card ? "No positions are due. Missed moves return after five minutes." : "Could not load the repertoire.";
  drawRecall();
}

async function submitRecall(move) {
  if (!recall.card || recall.busy || recall.answered) return;
  const request = recall.request;
  recall.busy = true;
  const result = await call("opening_answer", recall.card.fen, move);
  if (request !== recall.request) return;
  recall.busy = false;
  if (result) {
    recall.answered = true;
    const label = result.correct ? "Correct." : move ? "That move is outside your repertoire." : "Answer revealed.";
    $("recall-status").textContent = label + " Saved moves: " + result.moves.join(", ");
  }
  drawRecall();
}

$("recall-toggle").addEventListener("click", () => {
  recall.active = !recall.active;
  $("recall-toggle").setAttribute("aria-pressed", String(recall.active));
  $("recall-toggle").textContent = recall.active ? "Back to explorer" : "Train repertoire";
  $("opening-recall").hidden = !recall.active;
  $("lib-explorer").hidden = recall.active;
  if (recall.active) loadRecall();
  else { recall.request++; renderExplorerBoard(); explore(); }
});
$("recall-game").addEventListener("click", () => loadRecall(true));
$("recall-next").addEventListener("click", loadRecall);
$("recall-side").addEventListener("change", loadRecall);
$("recall-reveal").addEventListener("click", () => submitRecall(""));
$("recall-form").addEventListener("submit", (e) => {
  e.preventDefault();
  const move = $("recall-move").value.trim();
  if (move) submitRecall(move);
});
$("recall-import").addEventListener("click", async () => {
  const result = await call("opening_import", $("recall-side").value);
  if (result && !result.cancelled) { toast("Added " + result.added + " repertoire moves."); loadRecall(); }
});

// the Openings tab: the explorer's position, and moves played on the board go on from it
function renderExplorerBoard() {
  if (tab !== "openings" || recall.active) return;
  renderPlayers();
  setEval(50);
  board.setAutoShapes([]);
  if (!G.ex) {
    board.set({ fen: START, lastMove: undefined, check: false, movable: { color: undefined, dests: new Map() } });
    return;
  }
  const last = G.line[G.line.length - 1];
  board.set({
    fen: G.ex.fen, turnColor: G.ex.turn, lastMove: last ? sqs(last) : undefined, check: false,
    movable: { free: false, color: G.ex.turn, dests: new Map(Object.entries(G.ex.dests)), showDests: true,
               events: { after: (o, d) => { G.line.push(o + d + (isPromotion(o, d) ? "q" : "")); explore(); } } },
  });
  // the book's main moves (else your most played) as arrows
  board.setAutoShapes((G.ex.rows || G.ex.moves).slice(0, 3).map((m, i) => ({ orig: m.uci.slice(0, 2), dest: m.uci.slice(2, 4), brush: i ? "played" : "defend" })));
}

function isPromotion(o, d) {
  const p = board.state.pieces.get(d);
  return p && p.role === "pawn" && (d[1] === "8" || d[1] === "1");
}

// ---------------------------------------------------------------- start

// ---- the first-run setup ------------------------------------------------------
const SETUP = { status: null, timer: null };
function setupChoice() { return $("setup-form").elements.coach_llm.value || "ollama"; }
function renderSetup() {
  const s = SETUP.status;
  if (!s) return;
  const sf = s.stockfish;
  $("setup-engine").innerHTML = sf.ok
    ? `\u2714 Stockfish is ready${sf.bundled ? " (it came with chesscoach)" : ""}: <code>${esc(sf.path)}</code>`
    : `\u2716 Stockfish wasn't found. Download it from stockfishchess.org and set its path in Settings.`;
  const g = s.gpu;
  $("setup-machine").textContent = (g ? `Graphics card: ${g.name}, ${g.vram_gb} GB.` : "No NVIDIA graphics card found.")
    + (s.ram_gb ? ` Memory: ${s.ram_gb} GB.` : "");
  $("setup-suggest").textContent = `Suggested: ${s.suggest.text}`;
  const o = s.ollama, online = setupChoice() === "online";
  $("setup-ollama").classList.toggle("off", online);
  $("setup-online").classList.toggle("off", !online);
  $("setup-ollama-state").innerHTML = !o.running
    ? "\u2716 Ollama isn't running. Get it at <b>ollama.com/download</b>, install it, then press Check again."
    : o.has ? `\u2714 Ollama has ${esc(s.model)}: ready.`
      : `Ollama is running. ${esc(s.model)} isn't downloaded yet${s.size ? ` (${esc(s.size)})` : ""}.`;
  $("setup-pull").disabled = online || !o.running || o.has || (SETUP.pull && SETUP.pull.running);
}
async function loadSetup(model) {
  const s = await call("setup_status", model || "");
  if (!s) return;
  SETUP.status = s;
  if (!model) $("setup-model").value = s.model;
  renderSetup();
}
async function openSetup() {
  const f = $("setup-form");
  await loadSetup("");
  const s = SETUP.status || {};
  f.elements.coach_llm.value = (s.suggest && s.suggest.coach) || "ollama";
  f.elements.lichess_user.value = s.lichess_user || "";
  f.elements.chesscom_user.value = s.chesscom_user || "";
  f.elements.player_elo.value = s.player_elo || "";
  renderSetup();
  if (!$("setup").open) $("setup").showModal();
}
async function watchPull() {
  clearTimeout(SETUP.timer);
  const p = await call("setup_pull_progress");
  if (!p) return;
  SETUP.pull = p;
  $("setup-progress").hidden = !p.model;
  const pct = p.total ? Math.round(100 * p.completed / p.total) : 0;
  $("setup-bar").style.width = `${pct}%`;
  $("setup-progress-text").textContent = p.error ? p.error
    : p.done ? `${p.model} is downloaded.`
      : `${p.status || "starting"}${p.total ? ` — ${pct}% of ${(p.total / 2 ** 30).toFixed(1)} GB` : ""}`;
  if (p.running) SETUP.timer = setTimeout(watchPull, 1000);
  else if (p.done) loadSetup($("setup-model").value.trim());
  renderSetup();
}
for (const el of document.querySelectorAll('#setup-form input[name="coach_llm"]')) el.addEventListener("change", renderSetup);
$("setup-check").addEventListener("click", () => loadSetup($("setup-model").value.trim()));
$("setup-model").addEventListener("change", () => loadSetup($("setup-model").value.trim()));
$("setup-pull").addEventListener("click", async () => {
  const res = await call("setup_pull", $("setup-model").value.trim());
  if (res) watchPull();
});
$("rerun-setup").addEventListener("click", () => { $("settings").close(); openSetup(); });
$("setup-form").addEventListener("submit", async (e) => {
  if (e.submitter && e.submitter.value === "cancel") return;
  e.preventDefault();
  const f = e.target;
  const res = await call("finish_setup", {
    coach_llm: setupChoice(), model: $("setup-model").value.trim(),
    lichess_user: f.elements.lichess_user.value.trim(), chesscom_user: f.elements.chesscom_user.value.trim(),
    player_elo: f.elements.player_elo.value.trim(),
  });
  if (!res) return;
  $("setup").close();
  if (res.open_settings) {
    $("open-settings").click();
    setTimeout(() => {
      const r = document.querySelector('#settings-form input[name="coach_llm"][value="online"]');
      if (r) { r.checked = true; r.dispatchEvent(new Event("change")); }
      const k = $("online-key"); if (k) k.focus();
    }, 300);
  } else toast("All set. Open a game, or import yours from the Games tab.", 5000);
});

async function init() {
  settingsCache = await api().get_settings(); showCoachStatus();
  if (settingsCache && settingsCache.theme) applyTheme(settingsCache.theme);
  if (settingsCache && settingsCache.version) {
    $("app-version").textContent = `v${settingsCache.version}`;
    document.title = `chesscoach ${settingsCache.version}`;
  }
  if (settingsCache && !settingsCache.error && !settingsCache.stockfish_path) {
    toast("Set the Stockfish path in Settings before reviewing a game.", 6000);
  }
  renderCoach();
  showTab("review");
  if (settingsCache && settingsCache.first_run) openSetup();
}
if (window.pywebview && window.pywebview.api) init();
else window.addEventListener("pywebviewready", init, { once: true });
