# a30

Put your own sound (up to 60 seconds) on Soundcore Sleep A30 earbuds for Local mode, from a Mac, without the Soundcore app.

## Get it

1. Download `a30-mac.zip` from the [latest release](https://github.com/lplvlql/a30/releases/latest) and unzip it.
2. Pair the earbuds with the Mac in System Settings → Bluetooth.
3. In Terminal, go to the folder with `a30` (e.g. `cd ~/Downloads`) and run `./a30 info`.

If macOS blocks it, click **Open Anyway** in System Settings → Privacy & Security and run it again. Allow Bluetooth if asked.

## Run

Keep the earbuds awake: in the open case, plugged in, next to the Mac. Then:

```bash
./a30 upload your-sound.mp3 "Sound Name"
```

The name is optional. WAV, MP3, M4A, AIFF and FLAC work. A 60-second sound takes about two minutes. When it says `done`, put the earbuds in and double-tap the left bud for Local mode.

Each upload replaces the last one, and the sound loops. To get a stock sound back, use the Soundcore app (Audio Library → Transfer).

If it fails or the case is stuck on "transferring", close and open the lid and try again.

## Build from source

With [Zig](https://ziglang.org) 0.17.1: `zig build` puts the program at `zig-out/bin/a30`.

## Check

`zig build test`

## Docs

- [docs/transfer.md](docs/transfer.md): the transfer protocol.
- [docs/transport.md](docs/transport.md): the Mac Bluetooth transport.

Built from Bluetooth captures and soundcore-utilities' notes. Not affiliated with Anker or Soundcore. MIT licensed.
