# a30

Put any audio file on Soundcore Sleep A30 / A30 Special earbuds for Local mode, without the phone or the Soundcore app.

This is a small Mac command-line tool. It encodes your file the way the earbuds store it, sends it over Bluetooth, and the earbuds play it as their Local mode sound — no phone needed after a one-time pairing.

## You need

- A Mac.
- Soundcore Sleep A30 or A30 Special earbuds (model D1301 family; tested on a D1301ZB1 Special, buds firmware 1.07 / case 1.01).
- [Zig](https://ziglang.org) 0.17.1 and [ffmpeg](https://ffmpeg.org) installed (`brew install zig ffmpeg`).
- The earbuds paired to your Mac, once: System Settings → Bluetooth → pair the earbuds. macOS may also ask for Bluetooth permission for your terminal app; allow it.

## Build

```bash
zig build
```

This puts the program at `./zig-out/bin/a30`. The commands below write it as `a30`; use the full path or add `zig-out/bin` to your `PATH`.

## Upload a sound

1. Put the earbuds in their open case, plugged in (a cable to power helps), next to the Mac. Awake earbuds are essential: idle earbuds fall asleep in a few minutes and the transfer fails.
2. Run:

```bash
a30 upload path/to/your-sound.wav "Sound Name"
```

The name is optional — without it, the file name is used. Any audio file ffmpeg can read works (WAV, MP3, and so on); the tool converts it to mono 16 kHz SBC, the format the earbuds store. A 60-second loop takes about two minutes to send.

3. Wait for success. The tool prints `a30: earbuds accepted and stored the sound (commit ack 0x93)` when the earbuds confirm they stored it. If it instead says no commit ack arrived, the sound was not stored: wake the earbuds (close and open the case lid, or plug the case in), then run the same command again.
4. Listen with the buds in your ears in Local mode (double-tap the left bud to switch, per the earbuds' normal controls). Local mode plays with Bluetooth off, so no phone is involved.

Only one sound is stored at a time: each successful upload replaces the previous one. To put a stock sound back at any point, use the Soundcore app once (Audio Library → Transfer) — a30 never touches firmware, only the stored sound.

## Limits

- Keep loops to **60 seconds or under**. 60 s uploads and plays reliably. Longer files (tested at 120 s) die partway through because the earbuds' storage slot holds roughly 1 MiB; the exact cap between 60 s and 120 s is unpinned. The tool warns if your file is over 60 s.
- The sound starts again from the beginning when it ends. For a seamless loop, use a file whose end joins its start smoothly (for example, generated noise loops naturally; for recordings, trim the file so the loop point is quiet-to-quiet).
- One-time playback note: the acceptance message above proves the earbuds stored the sound; hearing it in Local mode is the final check, and is a human step by design.

## Check the earbuds

```bash
a30 info
```

Prints firmware versions, battery, and whether the source is Local or Bluetooth. This also confirms the earbuds are reachable before a long upload.

## Troubleshooting

- **"open failed" or no response**: earbuds asleep or out of range. Plug in the case, open the lid, keep the buds next to the Mac, and retry. A lid close/open cycle wakes them.
- **Case shows a stuck "transferring" status after a failed upload**: close and open the lid to clear it, then retry.
- **Transfer stops partway on a long file**: almost certainly the ~1 MiB slot (see Limits). Trim to 60 s or under.
- **Stored but silent in Local mode**: re-run the upload and watch for the acceptance message; without it, nothing was stored. Also confirm you are actually in Local mode, not Bluetooth.

## Check (for contributors)

```bash
zig build test
```

## How it works

- [docs/transfer.md](docs/transfer.md): the captured transfer protocol and SBC payload, including the checksums the earbuds verify.
- [docs/transport.md](docs/transport.md): the Mac CoreBluetooth transport and how the earbuds are found.
- [docs/viability.md](docs/viability.md): the investigation record — what was unknown, how it was settled, and the licensing notes (wire facts only; no code copied from OpenSCQ30).

`a30 replay` resends a captured stock transfer. It is a research tool used to prove the protocol, not needed for normal uploads.
