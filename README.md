# a30

Put a custom looping sound on Soundcore Sleep A30 / A30 Special earbuds for Local mode, no phone needed.

Status: custom audio uploads and plays in Local mode, verified on real hardware by ear ([docs/transfer.md](docs/transfer.md)). Loops up to 60 seconds work; the storage cap is between 60 and 120 seconds.

## Run

```bash
zig build run -- help
```

`a30 info` reads earbud state over the control channel (earbuds must be paired to the Mac first; see [docs/transport.md](docs/transport.md)).

```bash
a30 upload brown-noise.wav "Brown Noise"
```

`a30 upload` encodes the WAV with ffmpeg (must be installed) and stores it on the earbuds. Keep the earbuds awake in the open, plugged-in case next to the Mac during the transfer, then switch them to Local mode (double-tap the left bud) to listen.

## Check

```bash
zig build test
```

## Docs

- [docs/viability.md](docs/viability.md): what is known, what is not, and the capture-first plan with kill criteria.
- [docs/transfer.md](docs/transfer.md): the captured audio transfer protocol and SBC payload.
- [docs/transport.md](docs/transport.md): Mac CoreBluetooth transport, verified on hardware.
