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
rate u32 at 96 (16000), u32 at 104 (256). Bytes 108–111 and byte 8
vary per transfer even for the same audio file (session-dependent;
semantics unresolved). Byte 8 increments across transfers within
one app session in capture1 (0x0C, 0x0D, 0x0E).

## Substitution attempts (Gate 2, in progress)

Custom tone (437.5 Hz sine, SBC mono 16 kHz/bitpool 60, exactly
the stock frame format and length) swapped into the captured
envelope. Results by attempt (0x93 = finalize ack received):

| attempt | audio | 0x80 CRC | 0x82 CRCs | 0x86 | 0x93 | Local |
|---|---|---|---|---|---|---|
| 1 | tone (quiet) | stock | stock | stock | yes | silent (quiet caveat) |
| 2 | tone (quiet) | recomputed | recomputed | stock | no (×2) | silent |
| isoA | tone (quiet) | stock | recomputed | stock | no (×2) | silent |
| isoB | tone (quiet) | recomputed | stock | stock | yes | silent (quiet caveat) |
| custom3 | tone (loud) | recomputed | recomputed | stock | yes | silent (awake-verified) |
| custom4 | tone (loud) | recomputed | recomputed | tail-bytes fixed | no | silent |
| hybrid | 1 window ffmpeg tone in stock | recomputed | 1 recomputed | stock | yes (rerun) | silent |
| hybrid2 | 1 window stock Cat frames in stock | recomputed | 1 recomputed | stock | no (×3) | silent (awake-verified) |
| reenc | stock PCM re-encoded by ffmpeg | recomputed | recomputed | tail-bytes fixed | yes | silent |

Verbatim stock replays (Crow Call ×3, Cat Purr ×1) all play.
Manifest CRCs in every generated file were verified offline
against the formulas above. Frame byte 3 matches an affine
GF(2) function of (control, bitpool, scalefactors) learned from
stock frames, and ffmpeg frames satisfy the same function, so
encoder frame checksums are not the differentiator.

Metadata bytes 110–111 solved: little-endian CRC-16/CCITT
(poly 0x1021, init 0) over the first 110 metadata bytes, matches
all four captured transfers. It was already valid in every
attempt (prefix kept stock). Byte 108 looks like a per-track
index (Crow 1, Flamingo 6, Cat 39); byte 109 varies by track.

Remaining suspects: the 0x80 size field (bytes 4–7 after `BEST`:
Crow 159488, Flamingo 333952, Cat 150656 vs stream lengths
155904/333184/150912), the 0x86 pattern bytes 4–6 (equal to
audio[-4:-1] in all captures; hybrid2 kept them stock-correct
under that rule and still failed to commit), and an unidentified
whole-file validation. Note the pattern: runs with recomputed
0x82 CRCs usually miss the 0x93 ack, runs with stock 0x82 tails
always received it.

## Open items

- Semantics of 0x97 payload byte, 0x8C/0x80 `BEST` blocks (likely
  file/container headers with sizes and checksums), 0x86 block
  (`58 000000` field, trailing 4 bytes), and the 4 varying bytes in
  0x83 acks (offset? CRC?).
- 05 05 reply records: eight timestamped 24-byte records, meaning
  unresolved (stored sounds? transfer log? alarms?).
- Whether 0x8C `01020304` and the `aa01...` reply share structure.
- Clean differential capture with two never-transferred tracks,
  only if replay stalls on unexplained dynamic fields (partner
  decision: defer; do not delete stored sounds to force it).
