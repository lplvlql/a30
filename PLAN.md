# Plan

Waits on the owner: identify the earbuds, then one PacketLogger capture session (see Work).

## Owner

- Run a read-only `01 01` probe (OpenSCQ30 or any existing tool) against the actual earbuds; note model and firmware.
- Capture the official app transferring track A, then B, then A again; keep the raw PacketLogger files.
- Listen to Local playback at replay and substitution steps; Bluetooth off.

## Work

1. Analyse the A/B/A capture: transfer channel, commands, chunking, payload format, any signing. Done when payload bytes are identified or a kill criterion in docs/viability.md fires.
2. Implement that Mac transport in Zig and read-only `a30 info`. Done when a state dump parses on hardware.
3. Replay one captured stock transfer from a30; verify storage and Local playback. Done when the replayed track plays with Bluetooth off.
4. Substitute only the payload (short valid file first), envelope preserved; verify by ear. Done when the owner hears the custom sound in Local mode. Only then finish `a30 upload FILE`.

## Open decisions

- Transport on the Mac: the capture decides (RFCOMM via IOBluetooth vs GATT-over-Classic via CoreBluetooth vs other). Probe both only if the capture is ambiguous.
- Does the A30 Special (D1301ZB1) present identically to the A30 (D1301)? Owner's Work 0 probe settles it.
- Payload signing: unknown until Work 1/3. If stock replay works but substitution is rejected, stop and record the dead end in docs/.
