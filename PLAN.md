# Plan

Waits on the owner: try the ready-made download on your Mac and listen, then publish it.

## Owner

- Try the draft release v0.1.0 (now with nothing to install): download `a30-mac.zip`, follow README "Get it" (download, pair, upload), send a short tone with `./a30 tone.wav` and a 60-second noise loop and listen on the buds in Local mode. This is the first hardware test of a30's own SBC encoder and of uploads paced only by the earbuds' replies (no fixed delays). If either stops, send the line a30 printed. If both sound right, publish the draft (`gh release edit v0.1.0 --draft=false`).
- Flip the repo public on GitHub.
