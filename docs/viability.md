# Viability: custom local sounds for the Sleep A30 / A30 Special

Question: can a small standalone program put a custom looping sound
(e.g. generated brown noise) onto the earbuds for Local mode, without
the phone, by reimplementing the official app's transfer?

Short answer: worth a capture-first spike. The control protocol is
well reverse-engineered and the official app demonstrably transfers
audio files to the earbuds. The transfer itself is undocumented, and
whether the earbuds accept substituted payloads is the one unknown
that decides everything. Do not build the uploader before that
capture exists.

## What is known (verified in source, Dec 2026)

- OpenSCQ30 (Rust, GPL-3.0) supports the Sleep A30 as model `D1301`:
  state dump (`01 01`), listening mode Bluetooth/Local (`01 A9`,
  `00`/`01`), default listening mode (`10 95`), noise cancelling
  (`06 87`), sleep timer (`15 03`/`15 85`), auto-switch once asleep
  (`15 8F`), alarms (`14 01`/`14 81`/`14 82`), buttons, battery,
  firmware, serial. No audio transfer, file transfer, or custom-audio
  code exists in it (searched); its Wireshark dissector names only
  control commands.
- soundcore-utilities (Swift, MIT) documents the same protocol from
  PacketLogger captures of the official iOS app, and adds the
  transport facts OpenSCQ30's Mac backend implies: control is GATT
  over the Bluetooth Classic link (ATT over BR/EDR), service
  `0209F5DA-0000-1000-8000-00805F9B34FB`, write char `7777`, notify
  char `8888`. Plain LE writes are silently ignored. OpenSCQ30 on
  macOS instead uses IOBluetooth RFCOMM. Both carry identical
  framing, so the earbuds accept the protocol on either channel;
  which channel the official app uses for audio transfer is unknown.
- Framing (both sources agree, and OpenSCQ30's captured-packet tests
  pin it): outbound `08 EE 00 00 00`, inbound `09 FF 00 00 01`, then
  command (2 bytes), total length (u16 LE, includes checksum), body,
  checksum = low byte of the sum of all preceding bytes.
- The official app does transfer files: Audio Library → pick a
  white-noise track → Transfer → the track is stored on the earbuds
  and plays in Local mode. Only one white-noise track is stored at a
  time; a different one replaces it (delete, then add). Soundcore
  states third-party audio cannot be imported through the app. That
  is an app policy statement, not yet a known firmware check.
- A30 Special is D1301 family (D1301ZB1). OpenSCQ30 has one D1301
  implementation; whether the Special presents identically (name,
  firmware strings, state layout) is unverified until a real Special
  answers `01 01`. See Open decisions in PLAN.md.

## What is not known

1. The transfer commands: begin/metadata/chunks/end/ack, on which
   channel, with what chunk size and flow control.
2. The payload format: codec (AAC/MP3/Opus/SBC/PCM?), sample rate,
   container, per-file header, total-length and integrity fields.
3. Whether the earbuds verify anything beyond the packet checksum:
   a server-side signature, a file hash the app supplies, or nothing.
   This is the go/no-go question.
4. Storage limits on the Special (one white-noise track; apparent
   size from the capture will bound custom loop length).

## Plan of attack, with kill criteria

1. Capture (owner, one sitting): PacketLogger on the official iOS
   app while transferring a stock white-noise track; repeat with a
   second track. Diff the two captures: identical framing with
   differing payload = the transfer. Identify payload magic bytes
   and chunk structure.
   Kill: no payload transfer observed (sounds are factory-preloaded
   and only an index is sent), or payload is encrypted.
2. Replay: resend a captured stock transfer from our own code and
   confirm the earbuds store and play it. Proves we own the channel.
   Kill: transfer needs a phone-bound session secret.
3. Substitute: resend with a custom payload in the same envelope
   (adjust length/checksum fields the capture implicates). Play in
   Local mode with Bluetooth off.
   Kill: earbuds reject substituted payloads while accepting stock
   ones (signed assets). Document and stop; fallback is Bluetooth
   mode playback from the Mac, which needs no transfer at all.
4. Productise: wrap steps 2–3 in the `a30` CLI (see README).

Risks are bounded: worst credible outcome of a bad write is a
garbage track or a stuck transfer, cleared by deleting the track in
the official app or factory reset. No firmware modification is
involved at any step.

## Licensing and approach

OpenSCQ30 is GPL-3.0. Do not copy its code. Wire facts (framing,
checksums, command bytes, state offsets) are facts; this repo
reimplements them from captures and from soundcore-utilities'
MIT-licensed PROTOCOL.md, in Zig, with tests from our own captured
vectors. The repo stays private on GitHub regardless.

## Transport choice on the Mac (open decision)

- RFCOMM via IOBluetooth (OpenSCQ30's Mac path): proven to carry the
  control protocol from a Mac. In Zig this means libc/objc
  interop eyeballed against IOBluetooth headers.
- GATT over Classic via CoreBluetooth (soundcore-utilities' iOS
  path): on macOS the bridged identity problem differs; needs a
  hardware probe to confirm writes are not silently dropped.

Decide after the capture shows which channel the official app
transfers audio on; if it is neither, the capture will show that too.
