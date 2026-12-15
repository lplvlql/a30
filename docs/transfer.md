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
