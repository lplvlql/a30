# Plan

Done.

## Owner

- Nothing pending.

## Work

- None. `a30 upload FILE [NAME]` stores any audio file on the earbuds for Local mode, verified on hardware up to 60 s loops.

## Open decisions

- Exact storage cap between 60 s and 120 s (suspected ~1 MiB slot); only matters if loops over a minute are wanted.

Settled: capture-first approach (partner-reviewed); Mac
CoreBluetooth transport and `a30 info` verified on hardware
(docs/transport.md); verbatim replay plays; custom upload works
once metadata bytes 108–109 (CRC-16/CCITT over the audio) are
recomputed; odd SBC frame counts are rejected at commit and the
uploader trims the final frame (docs/transfer.md). A30 Special
is the D1301 family, firmware 1.07/1.01. No Soundcore app
needed after one-time pairing to the Mac.
