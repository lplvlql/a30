# a30

Agent: Muse Code powered by muse-ember-1.1

## Map

- `docs/viability.md`: known protocol, unknowns, capture plan, kill criteria.
- `docs/transfer.md`: captured audio transfer framing and SBC payload. Read before touching replay.
- `docs/transport.md`: verified Mac transport facts (bridged peripheral, service/characteristic ids).
- `src/packet.zig`: Soundcore framing and checksum, with hand-computed test vectors.
- `src/bt_shim.m`: the one platform-language file (CoreBluetooth); all protocol logic stays in Zig.
- `src/main.zig`: CLI entry; `info` works on hardware, other commands are stubs.

## Commands

- Check: `zig build test`
- Run: `zig build run -- help`

## Rules

- Zig 0.17.1 (the version this machine pins), stdlib only, libc linked for the coming Bluetooth work.
- Never copy code from OpenSCQ30 (GPL-3.0). Wire facts only: framing, command bytes, offsets, reimplemented from captures and from soundcore-utilities' MIT PROTOCOL.md. See docs/viability.md.
- No Bluetooth writes to real earbuds until PLAN.md step 1 (capture) is done; first hardware steps are read-only (`info`) and owner-supervised.
- No playback claims without the owner listening: a passing test proves framing, not sound. Levels of done are in the global rules.
