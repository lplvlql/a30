# Plan

Waits on the owner: one PacketLogger capture session with the official app (see Work 1).

## Owner

- Capture the official app transferring a stock white-noise track, then a different one (PacketLogger, iPhone or Mac).
- Confirm the earbuds model string and firmware from a read-only `info` once transport exists, and listen to any uploaded sound in Local mode.

## Work

1. Capture two stock transfers in the official app; diff to find transfer commands, channel, chunking, and payload format. Done when the payload bytes are identified (codec/header) or a kill criterion in docs/viability.md fires.
2. Implement Mac transport in Zig (channel per capture) and `a30 info` read-only against the real earbuds. Done when a state dump parses on hardware.
3. Replay a captured stock transfer from a30 and verify storage and Local playback. Done when the earbuds play the replayed track with Bluetooth off.
4. Substitute a custom looping payload, verify, then finish `a30 upload FILE`. Done when the owner hears the custom sound in Local mode.

## Open decisions

- Transport on the Mac: RFCOMM via IOBluetooth vs GATT-over-Classic via CoreBluetooth. Settle from the Work 1 capture.
- Does the A30 Special (D1301ZB1) present identically to the A30 (D1301) in OpenSCQ30's model matching? Settle at Work 2 with the owner's earbuds.
- Payload signing: unknown until Work 1/3. If signed, stop and record the dead end in docs/.
