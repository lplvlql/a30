# a30

Put any audio file of up to 60 seconds on Soundcore Sleep A30 / A30 Special earbuds as their Local mode sound, without the phone or the Soundcore app.

## Get it

You need a Mac and the earbuds (D1301 family; tested on a D1301ZB1 Special, buds firmware 1.07, case 1.01).

1. Install [ffmpeg](https://ffmpeg.org), which a30 uses to read your sound: `brew install ffmpeg` (with [Homebrew](https://brew.sh)).
2. Download `a30-mac.zip` from the [latest release](https://github.com/lplvlql/a30/releases/latest) (its SHA-256 checksum is beside it) and double-click it to unzip. It runs on Apple silicon and Intel Macs (Intel is built but untested).
3. Pair the earbuds to the Mac once in System Settings → Bluetooth.
4. Open Terminal, go to the folder with `a30` (for example `cd ~/Downloads`), and run `./a30 info`.

The first time, macOS says it can't check a30 for malicious software, because a30 isn't from an identified developer. Open System Settings → Privacy & Security, click **Open Anyway** next to a30, and run it again. If there's no such button, run `xattr -d com.apple.quarantine a30` once in that folder; it clears the warning for this one file only. Allow Bluetooth for Terminal if macOS asks.

## Run

### Upload a sound

1. Put the earbuds in their open case, plugged in, next to the Mac. They must be awake: idle earbuds fall asleep after a few minutes and the transfer fails.
2. Run:

```bash
./a30 upload path/to/your-sound.wav "Sound Name"
```

The name is optional; without it, the file name is used. Any file ffmpeg reads works (WAV, MP3 and so on). a30 accepts sounds up to **60 seconds**; a longer file is refused, so trim it first. A 60-second sound takes about two minutes to send.

3. Wait for `a30: done`. If it says the earbuds didn't store the sound, wake them (close and open the case lid, case plugged in) and run the same command again.
4. Put the earbuds in and switch to Local mode (double-tap the left bud) to hear it.

Each upload replaces the previous sound. The sound repeats from the start when it ends, so for a seamless loop use a file whose end joins its start smoothly. To get a stock sound back, use the Soundcore app once (Audio Library → Transfer); a30 never touches firmware.

### Check the earbuds

```bash
./a30 info
```

Prints firmware versions, battery, and whether the source is Local or Bluetooth. It also confirms the earbuds are reachable before an upload.

### Troubleshooting

- **Can't reach the earbuds**: they're asleep or out of range. Plug in the case, open the lid, keep it next to the Mac, and retry.
- **The case is stuck on "transferring"** after a failed upload: close and open the lid, then retry.
- **Stored but silent**: make sure you're in Local mode, not Bluetooth.

### Build from source

With [Zig](https://ziglang.org) 0.17.1 (`brew install zig`):

```bash
zig build
```

This puts the program at `./zig-out/bin/a30`.

## Check

```bash
zig build test
```

## Docs

- [docs/transfer.md](docs/transfer.md): the transfer protocol and SBC payload, including the checksums the earbuds verify.
- [docs/transport.md](docs/transport.md): the Mac Bluetooth transport and how the earbuds are found.

Wire facts only (framing, command bytes, offsets) came from captures and from soundcore-utilities' MIT PROTOCOL.md; no code was copied from OpenSCQ30 (GPL-3.0).

Not affiliated with or endorsed by Anker or Soundcore; the names are theirs. Use at your own risk: a30 writes only the Local mode sound, never firmware. To restore a stock sound, use the Soundcore app's Audio Library → Transfer.

MIT licensed; see [LICENSE](LICENSE).
