# Plan

Waits on the owner: try the new faster upload on your Mac and listen.

## Owner

- Test the reply-paced upload (main, not yet in the release): `zig build`, then `./zig-out/bin/a30 tone.wav` and a 60-second noise loop, listen in Local mode. If both sound right, say so and the release zip moves to it; if either stops, send the line a30 printed and the release keeps the 5fd87f9 baseline.
- Publish the draft release v0.1.0 when happy (`gh release edit v0.1.0 --draft=false`); its zip is the known-good baseline again.
- Flip the repo public on GitHub.
