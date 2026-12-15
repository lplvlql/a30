# a30

Put a custom looping sound on Soundcore Sleep A30 / A30 Special earbuds for Local mode, no phone needed.

Status: capture analysed and read-only `a30 info` verified on real hardware ([docs/transport.md](docs/transport.md)). Next is replaying a captured stock sound transfer, then substituting custom audio.

## Run

```bash
zig build run -- help
```

`a30 info` reads earbud state over the control channel (earbuds must be paired to the Mac first; see [docs/transport.md](docs/transport.md)). The other commands are stubs until the replay step.

## Check

```bash
zig build test
```

## Docs

- [docs/viability.md](docs/viability.md): what is known, what is not, and the capture-first plan with kill criteria.
- [docs/transfer.md](docs/transfer.md): the captured audio transfer protocol and SBC payload.
- [docs/transport.md](docs/transport.md): Mac CoreBluetooth transport, verified on hardware.
