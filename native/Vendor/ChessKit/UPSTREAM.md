# ChessKit

The Swift source and MIT license come from [ChessKit](https://github.com/chesskit-app/chesskit-swift/tree/03873f295bef5caabe40c10949f16b33b5d76fd2). The source is included so the app builds offline. Local fixes clear en passant after a capture, reset the halfmove clock, and remove castling rights when a rook is captured.

Move simulation removes captured pieces and uses the source position for disambiguation. Check detection stops at the first legal reply. The app also uses a public check query to validate imported positions.
