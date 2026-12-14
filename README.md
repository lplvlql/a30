# a30

Put a custom looping sound on Soundcore Sleep A30 / A30 Special earbuds for Local mode, no phone needed.

Status: viability assessed in [docs/viability.md](docs/viability.md). The control protocol is known and packet framing is implemented and tested; the audio transfer itself still needs a Bluetooth capture of the official app before any uploader can be built.

## Run

```bash
zig build run -- help
```

Commands (`scan`, `info`, `local`, `bluetooth`, `upload`) are stubs until the transport decision in PLAN.md is settled.

## Check

```bash
zig build test
```

## Docs

- [docs/viability.md](docs/viability.md): what is known, what is not, and the capture-first plan with kill criteria.
