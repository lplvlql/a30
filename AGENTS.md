# a30

Agent: Muse Code powered by muse-ember-1.1

## Map

- `README.md`: user guide (build, pair, upload, limits, troubleshooting).
- `docs/transfer.md`: captured audio transfer framing, SBC payload, checksums. Read before touching upload/replay.
- `docs/transport.md`: verified Mac transport facts (bridged peripheral, service/characteristic ids).
- `docs/viability.md`: investigation record and licensing notes.
- `src/packet.zig`: Soundcore framing and checksum, with hand-computed test vectors.
- `src/bt_shim.m`: the one platform-language file (CoreBluetooth); all protocol logic stays in Zig.
- `src/main.zig`: CLI — `info`, `upload FILE [NAME]` (works on hardware), `replay [FILE]` (research tool).

## Commands

- Check: `zig build test`
- Run: `zig build run -- help`
- Upload: `./zig-out/bin/a30 upload FILE.wav [NAME]` (needs escalated/unsandboxed shell for Bluetooth; earbuds awake in open plugged-in case next to the Mac)

## Rules

- Zig 0.17.1 (the version this machine pins), stdlib only, libc linked for the Bluetooth work.
- Never copy code from OpenSCQ30 (GPL-3.0). Wire facts only: framing, command bytes, offsets, reimplemented from captures and from soundcore-utilities' MIT PROTOCOL.md. See docs/viability.md.
- Hardware claims need the owner listening in Local mode: a commit ack (0x93) proves the earbuds stored the sound, not that it sounds right. Upload is proven up to 60 s; the exact storage cap between 60 s and 120 s (~1 MiB suspected) is unpinned.
- Keep user audio files and captures out of git: `captures/` is ignored, and personal/test sounds live outside the repo.
