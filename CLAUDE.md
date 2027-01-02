# CLAUDE.md

Personal dotfiles managed with Nix flakes, nix-darwin, and Home Manager.
Declarative, reproducible config for macOS (Apple Silicon), Linux, and Windows.

## Commands

- `rebuild` — apply configuration changes (delegates to the Makefile)
- `update` — update flake inputs, then rebuild
- `make gc` — drop generations older than `GC_KEEP` (7d) and collect garbage; `rebuild` and `update` run this at the end, so a plain `nix store gc` is rarely the right tool (every generation is a GC root)
- `nix flake check` — validate the configuration

Commit directly to `main`; do not create a branch first.

`git add` any new file before `rebuild`. Flakes only see Git-tracked paths, so a
file referenced from a `.nix` expression fails evaluation while it is untracked —
staging is enough, no commit needed.

## Layout

- `flake.nix` — inputs and outputs (macOS + Linux)
- `darwin.nix` — macOS system settings and Homebrew
- `home-common.nix` — packages, dotfiles, and shell config shared by all hosts
- `home-darwin.nix` / `home-linux.nix` — OS-specific overrides
- `skills/` — vendor-neutral [Agent Skills](https://agentskills.io) (open standard: `SKILL.md` folders, portable across Claude Code, Codex, Cursor, opencode, …). These are the canonical copies; `home-common.nix` symlinks each `skills/<name>` read-only into every consuming agent's discovery path. Today only Claude Code (`~/.claude/skills/<name>`); other tools are one extra symlink line. Add a directory plus a `home.file` line, then `rebuild`. Upstream skills are pulled instead from flake inputs (`agent-skills` = `anthropics/skills`, Apache-2.0; `mattpocock-skills` = `mattpocock/skills`, MIT — source of `grill-me` + `grilling`), pinned in `flake.lock` and symlinked from the Nix store — nothing is vendored, so nothing is redistributed; add one by symlinking another `skills/<name>` subdir of an input in `home-common.nix`.
- `windows/` — Windows host config (winget DSC + kanata + Google Japanese IME); applied with `winget configure`, not Nix
- `ime/` — Google Japanese IME config shared by macOS and Windows. `keymap.txt` is one complete Mozc keymap used by **both** OSes (the Windows rows key off `F13`/`F14`, the macOS rows off `Eisu`/`Hiragana`, and each is inert on the other OS); it is imported by hand through the IME GUI, since the on-disk config is a binary DB. `karabiner-ime-switch.json` maps left/right ⌘ taps to 英数/かな on the US MacBook layout and is symlinked into Karabiner's `assets/complex_modifications/` by `home-darwin.nix` — enable it once in the GUI, and re-enable after editing. See `ime/README.md`.
- `button-flow/` — macOS agent (Swift) that makes a Bluetooth headset's Play/Pause button start Wispr Flow dictation and its volume buttons stop it. `home-darwin.nix` compiles it with the system `swiftc` during activation into `~/.local/share/button-flow/` and runs it as a launchd agent; log in `/tmp/button-flow.log`. It cannot be built or run on Linux, so a change here is only verified by a `rebuild` on a Mac. See `button-flow/README.md`.
- `fonts/biz-udp/` — vendored, version-pinned BIZ UDPGothic TTFs (Japanese deck font) shared by both OSes; installed via `home-linux.nix` (Nix) and `windows/configuration.dsc.yaml` (DSC)

Roll back a bad macOS rebuild with `darwin-rebuild switch --rollback`.

## This repository is public

Keep employer- and machine-specific details out of it — that includes commit
messages, which should describe the change without naming internal hosts,
accounts, or organisations.

Work identities are configured out-of-tree instead: `programs.git.includes`
pulls in the untracked `~/.config/git/config.local`, and any per-employer
`includeIf "gitdir:…"` rules (address, signing key, `allowedSignersFile`) live
there or in the files it includes. Nothing here needs to know they exist. The
trade-off is that those files are outside Nix, so a new machine needs them
recreated by hand.

## Claude Code settings

`~/.claude/settings.json` is declared in `home-common.nix` under
`programs.claude-code.settings`, with `mutableSettings = true`: it is a
writable file that each `rebuild` merges the declaration into, not a store
symlink. The split is by whether a key is declared:

- **Declared keys** are reset to the declared value on every rebuild. Arrays
  (`permissions.allow`, `sandbox.excludedCommands`, …) are replaced wholesale,
  so a rule added through a permission prompt does not survive — add it to
  `home-common.nix` instead.
- **Undeclared keys** keep whatever the file holds. That is how `/model`
  persists a default: leave a key out of the declaration to make it locally
  switchable, and do not declare `model`.
- Removing a declaration does not remove the key from the file; delete it
  there by hand.

`~/.claude/keybindings.json`, `notify.sh`, `CLAUDE.md`, and the skills are
still read-only symlinks.

## Claude-powered git aliases

`home-common.nix` defines git aliases that call `claude` to generate text:
`gcma` (commit message), `gpr` (draft PR title + body), `gswa` (branch name).
