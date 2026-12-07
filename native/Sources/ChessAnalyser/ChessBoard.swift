import SwiftUI

let pine = Color(red: 0.14, green: 0.37, blue: 0.30)

struct ChessBoard: View {
    let fen: String
    var flipped = false
    var last: String?
    var chosen: String?
    var select: ((String) -> Void)?

    private let glyphs: [Character: String] = ["p":"♟","n":"♞","b":"♝","r":"♜","q":"♛","k":"♚","P":"♟","N":"♞","B":"♝","R":"♜","Q":"♛","K":"♚"]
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
            let highlight = last.map { [String($0.prefix(2)), String($0.dropFirst(2).prefix(2))] } ?? []
            VStack(spacing: 0) {
                ForEach(0..<8, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<8, id: \.self) { col in
                            squareView(row: row, col: col, cell: cell, pieces: position, highlight: highlight)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.black.opacity(0.12), lineWidth: 1))
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func squareView(row: Int, col: Int, cell: CGFloat, pieces: [Character?], highlight: [String]) -> some View {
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
                if chosen == square { Rectangle().strokeBorder(.yellow, lineWidth: 4) }
                if let piece, let glyph = glyphs[piece] {
                    Text(verbatim: glyph)
                        .font(.system(size: cell * 0.78))
                        .foregroundStyle(piece.isUppercase ? Color.white : Color(red: 0.12, green: 0.16, blue: 0.15))
                        .shadow(color: .black.opacity(piece.isUppercase ? 0.85 : 0.20), radius: 0.9, x: 0, y: 1)
                }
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
    let attempt: (String) -> Void
    @State private var square: String?
    @State private var san = ""
    @State private var pendingPromotion: String?

    private func choose(_ to: String) {
        guard !locked else { return }
        if let from = square {
            square = nil
            guard to != from else { return }
            let rank = to.last
            if (rank == "8" || rank == "1") && piece(at: from)?.lowercased() == "p" {
                pendingPromotion = from + to
            } else { attempt(from + to) }
        } else { square = to }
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
            ChessBoard(fen: fen, flipped: flipped, chosen: square, select: locked ? nil : choose)
            if !locked {
                HStack {
                    TextField("Move, e.g. Nf3", text: $san).onSubmit { submit() }
                    Button("Check move") { submit() }.disabled(san.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .confirmationDialog("Promote pawn to", isPresented: Binding(get: { pendingPromotion != nil }, set: { if !$0 { pendingPromotion = nil } })) {
            ForEach(["Queen":"q","Rook":"r","Bishop":"b","Knight":"n"].sorted(by: { $0.value > $1.value }), id: \.key) { entry in
                Button(entry.key) { if let move = pendingPromotion { attempt(move + entry.value) }; pendingPromotion = nil }
            }
        }
        .onChange(of: fen) { square = nil; san = "" }
    }
    func submit() {
        let move = san.trimmingCharacters(in: .whitespaces)
        if !move.isEmpty { attempt(move); san = ""; square = nil }
    }
}
