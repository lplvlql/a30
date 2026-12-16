# Plan

Waits on the owner: pick a license and approve a history rewrite before going public.

## Owner

- Pick a license: MIT (proposed: short, matches soundcore-utilities, whose protocol notes we used) or Apache-2.0. The agent then adds `LICENSE`.
- Approve rewriting git history before going public (the tree is already clean): mask the earbud serial `1301XXXXXXXXXXXX` and the device string `…XXXXXXXXXXXXXXX` (commits 09a13a1, eb05328), and change the author email on all 17 commits to the GitHub noreply address. Proposed: `git filter-repo --replace-text` plus `--mailmap`, then force-push `main`. Or squash to a single fresh commit.
- Flip the repo public on GitHub once both are done.
