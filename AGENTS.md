# a30

Agent: Muse Code powered by muse-ember-1.1

## Map

- `docs/viability.md`: known protocol, unknowns, capture plan, kill criteria. Read before touching transport.
- `src/packet.zig`: Soundcore framing and checksum, with hand-computed test vectors.
- `src/main.zig`: CLI entry; commands are stubs until the capture settles the transport.

## Commands

- Check: `zig build test`
- Run: `zig build run -- help`

## Rules

- Zig 0.17.1 (the version this machine pins), stdlib only, libc linked for the coming Bluetooth work.
- Never copy code from OpenSCQ30 (GPL-3.0). Wire facts only: framing, command bytes, offsets, reimplemented from captures and from soundcore-utilities' MIT PROTOCOL.md. See docs/viability.md.
- No Bluetooth writes to real earbuds until PLAN.md step 1 (capture) is done; first hardware steps are read-only (`info`) and owner-supervised.
- No playback claims without the owner listening: a passing test proves framing, not sound. Levels of done are in the global rules.
