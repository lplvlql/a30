# a30


## Map

- `README.md`: user guide (build, pair, upload, limits, troubleshooting).
- `docs/transfer.md`: captured audio transfer framing, SBC payload, checksums. Read before touching upload.
- `docs/transport.md`: verified Mac transport facts (bridged peripheral, service/characteristic ids).
- `src/packet.zig`: Soundcore framing and checksum, with hand-computed test vectors.
- `src/sbc.zig`: our SBC encoder for the earbuds' one profile (no ffmpeg; input decoded by macOS `afconvert`).
- `src/bt_shim.m`: the one platform-language file (CoreBluetooth); all protocol logic stays in Zig.
- `src/main.zig`: CLI — `a30 FILE [NAME]` puts a sound on the earbuds; that is the only command.

## Commands

- Check: `zig build test`
- Run: `zig build run -- help`
- Upload: `./zig-out/bin/a30 FILE [NAME]` (needs escalated/unsandboxed shell for Bluetooth; earbuds awake in open plugged-in case next to the Mac)
- Release (`a30-mac.zip`, universal, ad-hoc signed): for t in aarch64 x86_64, `zig build -Doptimize=ReleaseSafe -Dtarget=$t-macos -Dsdk="$(xcrun --show-sdk-path)" --prefix OUT/$t`; then `lipo -create OUT/*/bin/a30 -output a30`, `codesign --force --sign - a30`, `zip a30-mac.zip a30`, `shasum -a 256 a30-mac.zip`; attach both to a new GitHub release (`gh release create vX.Y.Z`). Published releases are never edited: each change is a new version.

## Rules

- Zig 0.17.1 (the version this machine pins), stdlib only, libc linked for the Bluetooth work.
- Never copy code from OpenSCQ30 (GPL-3.0). Wire facts only: framing, command bytes, offsets, reimplemented from captures and from soundcore-utilities' MIT PROTOCOL.md.
- Hardware claims need the owner listening in Local mode: a commit ack (0x93) proves the earbuds stored the sound, not that it sounds right. The storage cap is 60 s (owner decision); `a30` refuses longer files. Don't test past it.
- Keep user audio files and captures out of git: `captures/` is ignored, and personal/test sounds live outside the repo.
