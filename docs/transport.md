# Mac transport (verified on hardware, Dec 2026)

`a30 info` reads real state from the owner's A30 Special over
CoreBluetooth, via the small ObjC shim in `src/bt_shim.m` under the
Zig CLI. Packet framing and parsing stay in Zig (`src/packet.zig`);
the shim only connects, discovers, subscribes, writes one frame,
and forwards notify values.

Verified output on the owner's earbuds:

```
firmware left=01.07 right=01.07
serial=1301XXXXXXXXXXXX
case firmware=01.01
battery raw left=9 right=9
source=Bluetooth
```

## What the hardware actually presents

- The system-connected peripheral is named
  `soundcore Sleep A30 Special LE` (the bridged identity). It must
  be obtained via `retrieveConnectedPeripherals`, which requires
  the earbuds to be paired to the Mac first. Scanning finds a
  `soundcore ` advertisement (service `DAF51A04`), but the working
  path is the bridged peripheral, matching the iOS findings in
  soundcore-utilities.
- On that peripheral the control service is
  `041AF5DA-0000-1000-8000-00805F9B34FB` with write characteristic
  `7777` (write/write-without-response) and notify characteristic
  `8888` (read+notify). A decoy service
  `66666666-6666-6666-6666-666666666666` carries a lookalike
  `77777777-...` characteristic: match exact ids, never substrings,
  and wait for full discovery before choosing.
- The Classic-bearer service recorded by soundcore-utilities
  (`0209F5DA-...`, handles 0xA102/0xA105 in our iPhone capture) is
  the same logical service on the other bearer. Keep both ids in
  the retrieve list; resolve characteristics only by discovery.

## Owner prerequisites (one-time)

1. Grant Bluetooth permission to the hosting app
   (System Settings > Privacy & Security > Bluetooth).
2. Pair the earbuds to the Mac in System Settings > Bluetooth.
3. Earbuds out of the case and reachable. The phone holding a
   Classic connection is not a blocker for the bridged path.

## Audio transfer over this bearer

The same bridged peripheral also carries the audio transfer
characteristics, resolved by discovery in `src/bt_shim.m`;
`a30 upload` and `a30 replay` run over them (docs/transfer.md).
The earbuds must be awake for a transfer: open case next to the
Mac works reliably; idle earbuds sleep after a few minutes and
drop the link, so keep the case plugged in for long files and
cycle the lid to wake them before a retry.
