# Plan

Next: pick the final sound to leave on the earbuds.

## Owner

- Choose the stored sound: a synthesized "recorded" loop is on the earbuds now  a seamless 60 s Brown Noise loop is on the Desktop at `a30-brown-loop.wav`, ready to upload.
- Only if a loop over 60 s is wanted: help pin the exact storage cap (between 60 s and 120 s; suspected ~1 MiB slot).

## Work

1. Upload the chosen final sound and confirm it loops cleanly in Local mode.

## Open decisions

- Exact storage cap: only matters for loops over a minute.

Settled: capture-first approach (partner-reviewed); Mac
CoreBluetooth transport and `a30 info` verified on hardware
(docs/transport.md); Gate 1 verbatim replay plays; Gate 2
passed once metadata bytes 108–109 (CRC-16/CCITT over the
audio) were recomputed — `a30 upload` works end to end and
60 s loops play in Local mode (docs/transfer.md). A30 Special
is the D1301 family, firmware 1.07/1.01. No Soundcore app
needed after pairing.
