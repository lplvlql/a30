# Audio transfer protocol (from capture1, Dec 2026)

Source: `captures/capture1.pklg` (iPhone 16e, iOS 27.2.1, PacketLogger
with Bluetooth logging profile; earbuds D1301ZB1, buds 1.07 / case 1.01,
capture 17:10:21–17:12:21). Raw capture and derived files stay local
under gitignored `captures/`; this doc is the distilled finding.

Status: successful transfer capture; differential A/B/A incomplete
(only one bulk transfer occurred — see below). Partner-reviewed
Dec 2026.

Sequence in that capture: Crow Call selected, Flamingo selected,
reconnect, Crow Call selected. Only one bulk file transfer occurred
(t≈85–97 s after first ATT packet): the other selections sent only
small control frames, consistent with those sounds already being
stored on the earbuds from earlier attempts. A clean A/B/A diff with
two unseen tracks is still worth having before replay.

## Channels

- Control: GATT over Classic, service per soundcore-utilities;
  phone writes characteristic handle 0xA102, earbuds notify 0xA105.
  Framing as in docs/viability.md; every frame in this capture
  checksums correctly. Commands seen: 01 01 (state, 150-byte reply
  confirms firmware strings `01.07`), 01 A6 (phone sends 10 bytes:
  `c785206b0a ffffffff 0a`; empty ack), 14 01/14 02 (alarms),
  15 03 (timer), 05 05 (phone query, earbuds reply 200 bytes
  starting `aa01 0001 00c8...` — likely stored-sound library info,
  unresolved), 13 01/13 03 pushes around track selection.
- Audio transfer: a second characteristic pair on the same
  connection — phone writes handle 0xA002, earbuds notify 0xA002.
  Handles differ per bearer (on the Classic connection the pair was
  0xA102/0xA105 for control and notifications arrived on 0xA002);
  resolve by service discovery, not by memorised handles.

## Transfer framing (characteristic 0xA002)

Every write and notification value is: 1 opcode byte, u32 LE payload
length, payload. Phone→earbuds sequence for the one transfer:

| op (phone) | payload | ack (earbuds) |
|---|---|---|
| 0x97 | 1 byte: `0A` (track id?) | 0x98, payload `01` |
| 0x90 | 1 byte: `00` | 0x91, payload `01` |
| 0x8C | 44 bytes: `BEST` + zeros + `01 02 03 04 04 96 ce fd` | 0x8D, 40 bytes |
| 0x80 | 12 bytes: `BEST 00 61 02 00 76 b6 ea 42` | (folded into stream) |
| 0x86 | 92 bytes: `58 00 00 00` + patterned/zero bytes, ends `9b e4 0f 38` | 0x87, payload `01` |
| 0x85 ×323 | 504 bytes each (ATT MTU 512), plus 18 single-frame writes of 128 and a final 384: SBC audio (below) | 0x83 every ~0.5 s: `05 000000 01` + 4 varying bytes |

Byte accounting (payloads, headers stripped): 0x97 1 + 0x90 1 +
0x8C 44 + 0x80 12 + 0x86 92 + 0x85 155,904 = 156,054 total. The
0x85 stream is 256 bytes of metadata + 155,648 bytes of audio
(exactly 1,216 SBC frames). The whole transfer took ~11 s
(~140 KB/s effective). Writes do not align to SBC frame boundaries
except the 128-byte ones; the stream is continuous.

## Audio payload

Concatenated 0x85 payloads begin with a 256-byte metadata block:
`31 31 36 36 00` ("1166"), fields including `10 01 00`, then ASCII
track name `Crow Call` NUL-padded with zeros. Audio starts right
after that block with SBC frames `9C 31 3C 52 ...`: sync 0x9C,
header byte 0x31 = 16 kHz, 16 blocks, mono, loudness allocation,
8 subbands; bitpool 0x3C (60), CRC byte 0x52. Frame size is 128
bytes, and the audio region parses as 1,216 consecutive valid
frames (every 128th byte is a sync word) — about 9.7 seconds at
16 kHz. No encryption is evident — metadata is plaintext and audio
frames are ordinary SBC. Whether the earbuds verify extra per-file
checksums beyond the transfer acks is exactly what the substitution
test (Work 4) decides.

The 05 05 reply (200 bytes) decodes minimally as a header, the
string `01.071040XXXXXXXXXXXXXXX` (firmware plus device string),
then eight 24-byte records each carrying a little-endian timestamp
near the capture date plus small fields. Whether these are stored
sounds, transfer log entries, or alarms is unresolved; it is not
blocking replay.

## Replay verified (Gate 1, Dec 2026)

`a30 replay` resends the captured transfer from the Mac over the
bridged CoreBluetooth peripheral (docs/transport.md) and the
earbuds ack the full sequence (98, 91, 8D, 87, 19×83, 84, 93) and
play the sound in Local mode (owner-verified by ear). Details that
mattered:

- Session begins with 0x99 payload `00 00 00 01` (ack 0x9A), then
  0x97/0x90/0x8C/0x80/0x86 as above. A short control preamble
  (01 01, 01 A6, 14 02, 14 01, 15 03, 05 05) precedes audio.
- Data windows: 17 writes of 0x85 totalling 8,192 payload bytes,
  then a 0x82 checkpoint (`BEST` + 4 bytes), pause for the 0x83
  ack (~0.5 s cadence overall). 19 windows.
- End: 0x88 (empty) acked by 0x84, then 0x92 (4-byte payload)
  acked by 0x93 after ~0.7 s. The 0x93 ack marks commit; without
  it the stored slot stays empty and Local mode plays nothing.
- Earbuds must be awake: in the open case next to the Mac worked
  reliably; idle in ears they sleep and drop the link.
- Pacing mirrors the capture (~20 ms between data writes, pauses
  after 0x82/0x88/0x92). Faster pacing loses windows (0x84 nacks
  instead of 0x83 for those windows).

Captured manifests live in gitignored `captures/replay.bin`
generated from `captures/raw.txt`; regenerate with the parser
scripts noted in git history if the capture is ever replaced.

## Checksums (solved Dec 2026)

- 0x82 checkpoint tail: CRC32 (IEEE, zlib) of the preceding
  8,192-byte window of the 0x85 stream, little-endian, after the
  ASCII `BEST`. Verified on both captured transfers.
- 0x80 tail: CRC32 of the entire 0x85 stream (256-byte metadata +
  audio), little-endian. Verified on all captured transfers.
- 0x86 tail: CRC32 of the first 88 bytes of the 0x86 payload
  itself. The 0x86 payload starts `58 00 00 00` (88) plus 3
  pattern bytes, then zeros.
- 0x8C payload is byte-identical across all captured transfers
  (Crow Call, Flamingo, Cat Purr): constant header, no file
  dependence found.

Metadata block (256 bytes, inside the first 0x85 chunk): `1166`
constant, track name at offset 24, duration field u16 at 89
(half the SBC frame count), frame size u32 at 92 (128), sample
rate u32 at 96 (16000), u32 at 104 (256). Bytes 108–109:
little-endian CRC-16/CCITT (poly 0x1021, init 0) over the audio
bytes only — this is the whole-file validation the earbuds check
at commit (see Gate 2 below); same CRC family and init as the
bytes 110–111 check (CRC over meta[:110]) below. Byte 8 is a
session counter (increments across transfers within one app
session in capture1: 0x0C, 0x0D, 0x0E); its value does not need
to match anything.

## Gate 2 passed: custom audio plays (Dec 2026)

Every modified-audio attempt was silent until the metadata
audio CRC was recomputed. The chain of isolations:

- Verbatim stock replays (Crow Call, Cat Purr) play; slot content
  follows the replay (Crow replay → Crow, Cat replay → Cat), so
  replay really commits.
- One flipped sample bit (window CRC and 0x80 stream CRC
  recomputed, frame CRC byte still valid — byte 3 is an affine
  GF(2) function of header bits only, verified on all 2,393
  stock frames) → silent. Two adjacent whole SBC frames swapped
  (both decode cleanly) → silent. So validation is neither
  decode failure nor a hidden frame counter (none found).
- Commit-time rejection signature: after 0x88 the earbuds ack
  0x84 status `01`, then answer 0x92 with 0x84 status `07` and
  no 0x93. Accepted files get 0x84 `01` then 0x93 `01`.
- The missing field: metadata bytes 108–109 are CRC-16/CCITT
  (init 0) over the audio only (Crow 0x0201, Cat 0x1727). Fixing
  that field (and the metadata CRC at 110–111 over the updated
  prefix) made the swapped-frame file play, and then a loud
  custom tone with all fields corrected played in Local mode.
- 0x86 bytes 4–6 are audio[-4:-1]; set them from the new audio
  and recompute the 0x86 tail CRC. The 0x80 u32 at offset 4 is
  simply the stream length (Crow 155904, Cat 150912, Flamingo
  333184).

`a30 upload FILE.wav [NAME]` now does the whole job: ffmpeg
encodes to SBC (mono, 16 kHz, 128-byte frames), builds the
metadata block and transfer records, and sends them (504-byte
writes, 8192-byte windows, ack-driven 0x83 waits). Verified on
hardware: tone, 30 s and 60 s brown noise, and recorded audio
mixed under rain and brown noise all play in Local mode
(owner-verified by ear). An odd SBC frame count is rejected at
commit (0x84 status `07`); the uploader drops the final 8 ms
frame to stay even.

Length limit: 60 s (stream 960,256 bytes, 118 windows) uploads
and plays. 120 s (1,920,256 bytes) dies mid-transfer after
128–135 windows (~1.05–1.1 MB) across three attempts, plugged
in or not — consistent with a ~1 MiB storage slot (exact cap
unproven; the disconnect happens during data writes, before
commit). The duration field (frames/2 in u16) would allow
~17 minutes, so the slot is the binding limit. Keep loops at
60 s or under until the cap is pinned exactly. Note the
earbuds also fall asleep in the open case after ~2–3 minutes,
so long transfers need the case plugged in, lid open, next to
the Mac, and a lid cycle to wake before retrying.

## Open items

- Exact storage cap between 60 s and 120 s (suspected ~1 MiB
  slot); only matters for loops over a minute.
- Semantics of the 0x97 slot byte (0x0A used for every upload so
  far; Flamingo used 0x0B in the app) and the 0x8C constant block.
- 05 05 reply records: eight timestamped 24-byte records, meaning
  unresolved (stored sounds? transfer log? alarms?).
