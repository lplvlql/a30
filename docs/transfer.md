# Audio transfer protocol (from capture1, Dec 2026)

Source: `captures/capture1.pklg` (iPhone 16e, iOS 27.2.1, PacketLogger
with Bluetooth logging profile; earbuds D1301ZB1, buds 1.07 / case 1.01,
capture 17:10:21–17:12:21). Raw capture and derived files stay local
under gitignored `captures/`; this doc is the distilled finding.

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
| 0x85 ×304 | 504 bytes each (ATT MTU 512), last 384: SBC audio (below) | 0x83 every ~0.5 s: `05 000000 01` + 4 varying bytes |

Total audio payload bytes (headers stripped): 156,054. The whole
transfer took ~11 s (~140 KB/s effective).

## Audio payload

Concatenated 0x85 payloads begin with a 256-byte metadata block:
`31 31 36 36 00` ("1166"), fields including `10 01 00`, then ASCII
track name `Crow Call` NUL-padded with zeros. Audio starts at
payload offset 406 (256-byte metadata within the first 0x85 chunk),
with repeated SBC frame sync `9C 31 3C 52 ...`: 16 kHz, 16 blocks,
4 subbands, mono per the SBC frame header byte 0x31. No encryption
is evident — metadata is plaintext and audio frames are ordinary
SBC. Whether the earbuds verify extra per-file checksums beyond the
transfer acks is exactly what the substitution test (Work 4) decides.

## Open items

- Semantics of 0x97 payload byte, 0x8C/0x80 `BEST` blocks (likely
  file/container headers with sizes and checksums), 0x86 block
  (`58 000000` field, trailing 4 bytes), and the 4 varying bytes in
  0x83 acks (offset? CRC?).
- 05 05 library-info reply layout (200 bytes) — may list stored
  tracks and ids; decode before replay so track ids are known.
- Whether 0x8C `01020304` and the `aa01...` reply share structure.
- Clean A/B/A capture with two never-transferred tracks, to separate
  file-dependent from session-dependent bytes.
