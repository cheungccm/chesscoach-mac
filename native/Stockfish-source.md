# Stockfish 19

The app includes the Apple Silicon Homebrew build of Stockfish 19. Stockfish
runs as a separate program. Its GPL license and author list are in this folder.

The archive in this folder contains the matching Stockfish source. The engine
contains the original neural network. To build the engine on Apple Silicon,
open a terminal in this folder and run these commands.

```sh
tar -xzf Stockfish-sf_19.tar.gz
../../MacOS/stockfish export_net Stockfish-sf_19/src/nn-1a298aa575a0.nnue
shasum -a 256 Stockfish-sf_19/src/nn-1a298aa575a0.nnue
make -C Stockfish-sf_19/src profile-build CXX=clang++ ARCH=apple-silicon
```

The network SHA-256 is
`1a298aa575a085434d29027978dc36867fe9c5bcea9376654b7a8eba1e52dfc2`.
The source archive SHA-256 is
`519b653d0d1ffb96531d982ccbe5c6a19425e8388e0e3c2f70f34b424ab32d76`.

[Stockfish source](https://github.com/official-stockfish/Stockfish/tree/sf_19) ·
[Original neural network](https://tests.stockfishchess.org/api/nn/nn-1a298aa575a0.nnue)
