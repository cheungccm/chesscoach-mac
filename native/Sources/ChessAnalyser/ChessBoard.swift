import SwiftUI

let pine = Color(red: 0.14, green: 0.37, blue: 0.30)

struct ChessBoard: View {
    let fen: String
    var flipped = false
    var last: String?
    var chosen: String?
    var hint: String?
    var select: ((String) -> Void)?
    var move: ((String, String) -> Void)?
    var animateMoves = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let names: [Character: String] = ["p":"pawn","n":"knight","b":"bishop","r":"rook","q":"queen","k":"king"]
    private var pieces: [Character?] {
        var result: [Character?] = []
        for c in fen.prefix(while: { $0 != " " }) where c != "/" {
            if let n = c.wholeNumberValue { result.append(contentsOf: Array(repeating: nil, count: n)) }
            else { result.append(c) }
        }
        return result.count == 64 ? result : Array(repeating: nil, count: 64)
    }

    var body: some View {
        GeometryReader { geometry in
            let cell = min(geometry.size.width, geometry.size.height) / 8
            let position = self.pieces
            let slides = slides(on: position)
            let highlight = last.map { [String($0.prefix(2)), String($0.dropFirst(2).prefix(2))] } ?? []
            VStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { col in
                            squareView(row: row, col: col, cell: cell, pieces: position, highlight: highlight, moving: slides.contains { $0.to == (flipped ? 63 - row * 8 - col : row * 8 + col) })
                        }
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                ForEach(slides, id: \.to) { slide in
                    if let piece = position[slide.to] {
                        MovingPiece(piece: piece, cell: cell, from: flipped ? 63 - slide.from : slide.from,
                                    to: flipped ? 63 - slide.to : slide.to)
                            .id(fen + "#" + String(slide.to))
                    }
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance: 7).onEnded { drag in
                guard let move, let from = square(at: drag.startLocation, cell: cell),
                      let to = square(at: drag.location, cell: cell), from != to else { return }
                move(from, to)
            })
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.black.opacity(0.12), lineWidth: 1))
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private struct Slide { let from: Int; let to: Int }

    private func slides(on position: [Character?]) -> [Slide] {
        guard animateMoves, !reduceMotion, let last else { return [] }
        let uci = Array(last)
        let files = Array("abcdefgh")
        guard uci.count >= 4, let fromFile = files.firstIndex(of: uci[0]), let toFile = files.firstIndex(of: uci[2]),
              let fromRank = uci[1].wholeNumberValue, let toRank = uci[3].wholeNumberValue,
              (1...8).contains(fromRank), (1...8).contains(toRank) else { return [] }
        let from = (8 - fromRank) * 8 + fromFile, to = (8 - toRank) * 8 + toFile
        guard let piece = position[to] else { return [] }
        var result = [Slide(from: from, to: to)]
        if piece.lowercased() == "k", abs(fromFile - toFile) == 2 {
            let row = (8 - toRank) * 8
            result.append(Slide(from: row + (toFile == 6 ? 7 : 0), to: row + (toFile == 6 ? 5 : 3)))
        }
        return result
    }

    private func square(at point: CGPoint, cell: CGFloat) -> String? {
        guard cell > 0, point.x >= 0, point.y >= 0, point.x < cell * 8, point.y < cell * 8 else { return nil }
        let index = Int(point.y / cell) * 8 + Int(point.x / cell)
        let oriented = flipped ? 63 - index : index
        return String(Array("abcdefgh")[oriented % 8]) + String(8 - oriented / 8)
    }

    private func squareView(row: Int, col: Int, cell: CGFloat, pieces: [Character?], highlight: [String], moving: Bool) -> some View {
        let index = flipped ? 63 - (row * 8 + col) : row * 8 + col
        let file = String(Array("abcdefgh")[index % 8])
        let rank = String(8 - index / 8)
        let square = file + rank
        let light = (row + col).isMultiple(of: 2)
        let piece = pieces[index]
        let name = piece.map { ($0.isUppercase ? "White " : "Black ") + (names[Character($0.lowercased())] ?? "") } ?? "empty"
        return Button { select?(square) } label: {
            ZStack {
                light ? Color(red: 0.92, green: 0.91, blue: 0.83) : Color(red: 0.40, green: 0.55, blue: 0.46)
                if highlight.contains(square) { Color.yellow.opacity(0.28) }
                if let hint, square == String(hint.prefix(2)) {
                    Rectangle().strokeBorder(Color(red: 0.11, green: 0.32, blue: 0.64), lineWidth: 3)
                }
                if let hint, square == String(hint.dropFirst(2).prefix(2)) {
                    Circle().strokeBorder(Color(red: 0.11, green: 0.32, blue: 0.64), lineWidth: 3)
                        .padding(cell * 0.18)
                }
                if chosen == square { Rectangle().strokeBorder(.yellow, lineWidth: 4) }
                if let piece, !moving { BoardPiece(piece: piece, cell: cell) }
            }
            .overlay(alignment: .topLeading) {
                if col == 0 { Text(rank).coordinate(light: light, size: cell) }
            }
            .overlay(alignment: .bottomTrailing) {
                if row == 7 { Text(file).coordinate(light: light, size: cell) }
            }
            .frame(width: cell, height: cell)
        }
        .buttonStyle(.plain)
        .focusable(select != nil)
        .accessibilityLabel(square + ", " + name)
    }
}

private struct BoardPiece: View {
    let piece: Character
    let cell: CGFloat
    private static let glyphs: [String: String] = ["p":"♟","n":"♞","b":"♝","r":"♜","q":"♛","k":"♚"]

    var body: some View {
        Text(verbatim: Self.glyphs[piece.lowercased()] ?? "")
            .font(.system(size: cell * 0.78))
            .foregroundStyle(piece.isUppercase ? Color.white : Color(red: 0.12, green: 0.16, blue: 0.15))
            .shadow(color: .black.opacity(piece.isUppercase ? 0.85 : 0.20), radius: 0.9, x: 0, y: 1)
    }
}

private struct MovingPiece: View {
    let piece: Character
    let cell: CGFloat
    let from: Int
    let to: Int
    @State private var arrived = false

    var body: some View {
        let index = arrived ? to : from
        BoardPiece(piece: piece, cell: cell)
            .frame(width: cell, height: cell)
            .offset(x: CGFloat(index % 8) * cell, y: CGFloat(index / 8) * cell)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.24)) { arrived = true }
            }
    }
}

private extension Text {
    func coordinate(light: Bool, size: CGFloat) -> some View {
        self.font(.system(size: max(8, size * 0.16), weight: .semibold, design: .rounded))
            .foregroundStyle(light ? Color(red: 0.22, green: 0.39, blue: 0.29) : .white.opacity(0.90))
            .padding(2)
    }
}

struct MoveInput: View {
    let fen: String
    let flipped: Bool
    let locked: Bool
    var last: String?
    var hint: String?
    let attempt: (String) -> Void
    @State private var square: String?
    @State private var san = ""
    @State private var pendingPromotion: String?

    private func choose(_ to: String) {
        guard !locked else { return }
        if let piece = piece(at: to), piece.isUppercase == (fen.split(separator: " ").dropFirst().first == "w") {
            square = square == to ? nil : to
            return
        }
        if let from = square {
            move(from: from, to: to)
        }
    }

    private func move(from: String, to: String) {
        guard !locked, let piece = piece(at: from),
              piece.isUppercase == (fen.split(separator: " ").dropFirst().first == "w") else { return }
        square = nil
        if (to.last == "8" || to.last == "1") && piece.lowercased() == "p" {
            pendingPromotion = from + to
        } else { attempt(from + to) }
    }

    private func piece(at target: String) -> Character? {
        let files = Array("abcdefgh")
        for (row, rank) in fen.prefix(while: { $0 != " " }).split(separator: "/").enumerated() {
            var col = 0
            for c in rank {
                if let n = c.wholeNumberValue { col += n }
                else {
                    if col < 8 && String(files[col]) + String(8 - row) == target { return c }
                    col += 1
                }
            }
        }
        return nil
    }

    var body: some View {
        VStack {
            ChessBoard(fen: fen, flipped: flipped, last: last, chosen: square, hint: hint,
                       select: locked ? nil : choose, move: locked ? nil : move, animateMoves: last != nil)
            HStack {
                TextField("Enter a move", text: $san).onSubmit { submit() }
                Button("Play move") { submit() }.disabled(san.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .disabled(locked)
        }
        .confirmationDialog("Promote pawn to", isPresented: Binding(get: { pendingPromotion != nil }, set: { if !$0 { pendingPromotion = nil } })) {
            ForEach(["Queen":"q","Rook":"r","Bishop":"b","Knight":"n"].sorted(by: { $0.value > $1.value }), id: \.key) { entry in
                Button(entry.key) { if let move = pendingPromotion { attempt(move + entry.value) }; pendingPromotion = nil }
            }
        }
        .onChange(of: fen) { square = nil; san = ""; pendingPromotion = nil }
    }
    func submit() {
        let move = san.trimmingCharacters(in: .whitespaces)
        if !locked && !move.isEmpty { attempt(move); san = ""; square = nil }
    }
}
