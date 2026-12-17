# Audio transfer protocol

How `a30 FILE` stores a sound, distilled from iPhone PacketLogger
captures of the Soundcore app (earbuds D1301ZB1, buds 1.07 / case
1.01) and verified on hardware from the Mac. Raw captures stay in
gitignored `captures/`. Wire facts (framing, command bytes, offsets)
also came from soundcore-utilities' MIT PROTOCOL.md; no code was
copied from OpenSCQ30 (GPL-3.0).

Sections: Channels · Record framing · Session · Stream · Checksums ·
Commit · Limits · Unknowns

## Channels

- Control: the Soundcore framing in `src/packet.zig`, on the control
  characteristic (docs/transport.md). Before audio, a short preamble
  is sent: 01 01, 01 A6, 14 02, 14 01, 15 03, 05 05.
- Audio: a second characteristic pair on the same peripheral,
  resolved by discovery (handles differ per bearer).

## Record framing

Every audio write and notification: 1 opcode byte, u32 LE payload
length, payload.

## Session

| op | payload | ack |
|---|---|---|
| 0x99 | `00 00 00 01` | 0x9A |
| 0x97 | `0A` (slot byte) | 0x98 `01` |
| 0x90 | `00` | 0x91 `01` |
| 0x8C | 44 bytes: `BEST`, zeros, then `01 02 03 04 04 96 ce fd` (constant) | 0x8D |
| 0x80 | `BEST`, u32 stream length, CRC32 of the stream | — |
| 0x86 | u32 88, audio[-4:-1], zeros to 88 bytes, CRC32 of those 88 | 0x87 `01` |
| 0x85 … | the stream in writes of up to 504 bytes | — |
| 0x82 | after each 8,192-byte window: `BEST` + CRC32 of the window | 0x83 |
| 0x88 | empty | 0x84 `01` |
| 0x92 | `BEST` | 0x93 `01` = stored |

Pacing has no fixed delays; every wait ends on an event:

- Each request with a reply above waits for that reply, up to 5 s (an
  upper bound, not a delay). No reply in 5 s stops the upload.
- 0x98, 0x91, 0x87, 0x84 and 0x93 carry a status byte: `01` is
  success, anything else a refusal, which stops the upload at once and
  stays latched (a refusal can arrive between checkpoints). 0x9A, 0x8D
  and 0x83 are taken as they come. Malformed records are ignored.
- Every write, control or audio, goes as soon as CoreBluetooth can
  take the next write without response (up to 5 s; a refusal ends the
  wait too). 0x80 and the 0x85 data writes get no reply, so nothing
  else paces them; the 0x83 wait after each window is the earbuds' own
  throttle.
- The control preamble waits for each reply naming its command
  (`09 FF 00 00 01` + command), up to 1 s, and then moves on.

Unproven on hardware: data writes with no gap. Gate 1 saw lost windows
(0x84 instead of 0x83) at an unrecorded faster pace, with earlier
pacing code that was never timed.

Known-good baseline (owner upload worked): commit 5fd87f9, fixed
pacing: ~20 ms between data writes, each 0x83 waited up to 2 s, pauses
after 0x88 and 0x92. It is the fallback, and v0.1.0 ships it. A timing change ships only
as a new release (v0.1.1) after one owner upload confirms it.

## Stream

A 256-byte metadata block, then SBC audio.

- Audio: SBC, 16 kHz mono, 16 blocks, 8 subbands, loudness, bitpool
  60; 128-byte frames of 8 ms (header `9C 31 3C ..`). No encryption observed: metadata and
  audio are plaintext. `src/sbc.zig` encodes this profile from the
  A2DP spec, after macOS `afconvert` decodes the input to 16 kHz mono;
  checked against ffmpeg's encoder (same headers, delay and level, SNR
  within 1 dB on tones, brown noise and a full-scale square).
  The frame count must be even, or commit fails (0x84 `07`); the
  uploader drops the last frame when it is odd.
- Metadata: `1166` at 0; bytes 5–6 `10 01`; byte 8 a session counter
  (any value works); track name at 24 (NUL-padded); u16 at 89 =
  frames / 2; u32 at 92 = 128; u32 at 96 = 16000; u32 at 104 = 256;
  u16 at 108 = CRC-16 of the audio; u16 at 110 = CRC-16 of meta[0..110].
  Bytes 9, 10 and 16 are copied from a stock file.

## Checksums

- CRC32 is IEEE (zlib); all values little-endian.
- CRC-16 is CCITT, poly 0x1021, init 0 (XMODEM).
- Metadata bytes 108–109 (CRC-16 over the audio only) are the
  whole-file check: a file with any other field right but this one
  wrong is acked through 0x88 and then refused at commit.

## Commit

Accepted: 0x84 `01` after 0x88, then 0x93 `01` after 0x92. Refused:
0x84 `07` after 0x92 and no 0x93; the slot is then empty and Local
mode plays nothing. The 0x93 ack proves storage, not sound: hearing
it in Local mode is the final check.

## Limits

- One sound at a time; each upload replaces the last.
- The cap is 60 s (7,500 frames, stream 960,256 bytes): a safety pick
  by the owner, not a measured limit. 60 s uploads and plays; 120 s
  died mid-transfer at about 1.05 MB; nothing in between was tried.
  `a30` refuses anything longer than 60 s.
- Earbuds sleep after 2–3 idle minutes and drop the link, so they
  must be awake: open case, plugged in, next to the Mac.

## Unknowns

Not needed for upload:

- The 0x97 slot byte (0x0A works; the app used 0x0B once) and the
  0x8C constant block.
- The 05 05 reply: a firmware/device string, then eight timestamped
  24-byte records of unknown meaning.
