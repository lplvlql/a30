# Viability: custom local sounds for the Sleep A30 / A30 Special

Question: can a small standalone program put a custom looping sound
(e.g. generated brown noise) onto the earbuds for Local mode, without
the phone, by reimplementing the official app's transfer?

Outcome (Dec 2026): resolved — custom audio uploads and plays in
Local mode. `a30 upload FILE [NAME]` does the whole job; see
README.md to use it and docs/transfer.md for how it works. This
doc is kept as the record of the investigation that got there.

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

Settled with the partner agent (relay, Dec 2026): capture first, no
Bluetooth transport code until the capture implicates a channel.

0. Device identification (cheap probe, owner): read-only `01 01`
   against the actual earbuds (the Special if that is the target),
   via OpenSCQ30 or any existing tool. Confirms D1301/D1301ZB1
   identity, firmware, and that the control service answers. This
   separates device compatibility from the transfer question; it
   does not answer the transfer question.
1. Capture (owner, one sitting): PacketLogger on the official iOS
   app. Preserve the complete raw recordings (timestamps, channel
   identity, direction), not just extracted packets. Transfer track
   A, then track B, then A again: the repeat distinguishes
   file-dependent bytes from session-dependent bytes. Compare A/B:
   does changing the track change transmitted data, and are actual
   audio bytes sent or only an index? Do not conclude "no transfer"
   from similar-looking captures alone — compression, caching or
   dedup can look like that; investigate ambiguity first.
2. Replay: resend a captured stock transfer from our own code and
   confirm the earbuds store and play it. Success 1 of 2.
   Kill: transfer needs a phone-bound session secret that normal
   pairing does not provide.
3. Substitute: change only the audio payload inside the captured
   envelope, adjusting the fields proven to depend on payload
   length/contents. First attempt is a short valid file, not a long
   loop. Success 2 of 2: accepted, correct sound, plays and loops
   in Local mode with Bluetooth off, with no bad termination or
   loop discontinuity. Before the replay step, preserve a
   known-good stock track and its complete capture, and confirm it
   remains available in the official app for retransmission. Do not
   deliberately cause a bad transfer to test recovery: if replay
   damages the stored track, restore it in the official app, and
   stop writes if that fails (partner, Dec 2026).
   Kill: stock replay works but substitution is rejected (signed
   assets or an inaccessible secret). That proves transport, not
   viability — stop, do not polish the uploader. Fallback is
   Bluetooth-mode playback from the Mac, which needs no transfer.
4. Productise: wrap steps 2–3 in the `a30` CLI (see README), only
   after step 3 succeeds.

Encrypted payloads split three ways: reproducible transformation
or a session key from normal pairing → keep investigating;
inaccessible server-side secret → kill; signed and firmware rejects
modified assets → kill. Encryption alone is not fatal.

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
If the capture cannot distinguish channels, probe both minimally on
hardware before committing. Keep the transport boundary small so it
can be replaced without touching framing or transfer logic; RFCOMM
is the fallback, not an assumption (partner, Dec 2026).
