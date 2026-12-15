# Plan

Waits on the owner: identity probe, then one PacketLogger capture session (see Work).

## Owner

- Run a read-only `01 01` probe (OpenSCQ30 or any existing tool) against the actual earbuds; note model and firmware. Owner confirmed the model is D1301ZB1 (A30 Special), firmware 1.07 (buds) and 1.01 (case), Dec 2026.
- PacketLogger, official Soundcore iOS app: transfer track A, then B with no reconnect, then disconnect and reconnect and transfer A again. Keep the raw recordings. Note app version, iOS version, firmware, model, timestamps, and any interrupted connection. Owner constraint: no ongoing app use — this capture is one-off, and `a30` replaces the app afterwards (app then only remains for firmware updates, if ever).
- Confirm track A is still available in the official app for retransmission before the replay step.
- Listen at both gates: Local mode, Bluetooth off, and at Gate 2 whether the sound loops cleanly.

## Work

1. Analyse the capture: control vs audio channel, transfer commands, chunking, payload format, signing. Done as a single-transfer capture (differential A/B/A incomplete; see docs/transfer.md): separate audio characteristic, plaintext SBC payload identified and validated. A fresh differential capture is deferred unless replay stalls on unexplained fields.
2. Read-only transport and `a30 info`, once the control channel is identified — payload analysis need not finish first. Transport boundary allows separate control and audio channels; implement only the implicated one. Done when a real state dump parses and matches the official app.
3. Stock replay from a30, once transfer framing and envelope are understood enough to reproduce the capture. Preserve A's complete captured transfer first; if replay damages the stored track, restore A in the official app, and stop writes if that fails. Gate 1 done when the replayed track plays in Local mode with Bluetooth off.
4. Substitute a short custom payload in the preserved envelope, adjusting only proven payload-dependent fields. Gate 2 done when the owner hears the correct sound looping offline with no bad termination or loop discontinuity. Only then finish `a30 upload FILE` and loop preparation for longer sounds.

## Open decisions

- Transfer channel: the capture decides; RFCOMM vs GATT-over-Classic vs other, separately for control and audio. Probe both only if the capture cannot distinguish.
- Does the A30 Special (D1301ZB1) present identically to the A30 (D1301)? The owner's probe settles it.
- Payload signing: unknown until Work 1 and Gate 2. If stock replay works but substitution is rejected, stop, record the dead end in docs/, and fall back to Bluetooth playback from the Mac.
