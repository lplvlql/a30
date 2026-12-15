# Plan

Next: substitute a short custom SBC payload in the captured envelope (Gate 2).

## Owner

- Confirm track A (Crow Call) is still available in the official app for retransmission before the replay step.
- Listen at both gates: Local mode, Bluetooth off, and at Gate 2 whether the sound loops cleanly.

## Work

1. Substitute a short custom payload in the preserved envelope, adjusting only proven payload-dependent fields. Gate 2 done when the owner hears the correct sound looping offline with no bad termination or loop discontinuity. Only then finish `a30 upload FILE` and loop preparation for longer sounds.

## Open decisions

- Payload signing: unknown until Gate 2. If stock replay works but substitution is rejected, stop, record the dead end in docs/, and fall back to Bluetooth playback from the Mac.
- Audio characteristic UUIDs on the Mac bearer: resolve by discovery during Work 1 (see docs/transport.md).

Settled: capture done as a single-transfer capture (differential
A/B/A incomplete, deferred unless replay stalls); read-only Mac
transport and `a30 info` verified on hardware (docs/transport.md);
A30 Special presents as D1301 family, firmware 1.07/1.01.
