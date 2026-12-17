# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This repository contains bash scripts to automate setting up a Pop!_OS (Ubuntu-based) development machine. It is maintained as a personal reference and run manually when setting up a new system.

## Script

### `setup.sh`
Single unified script replacing the original `pop-os-script.sh` + `pop-os-downloads.sh`. Sections (in order):

1. Core CLI utilities — always installed
2. Media & codecs — skipped in VM mode
3. Desktop apps — skipped in VM mode
4. Java LTS (11, 17, 21) + SDKMAN (Maven, Gradle, Kotlin) + Elixir
5. Docker CE (official repo) + Portainer CE
6. Kubernetes: kubectl, kompose, Minikube
7. VSCode, NVM, Go, Serverless Framework
8. JetBrains Toolbox — skipped in VM mode
9. KVM/virt-manager — skipped in VM mode
10. Games (Steam, Lutris) — skipped in VM mode
11. System config, cleanup, and verification

## Running the Script

```bash
bash setup.sh              # auto-detects VM, installs everything appropriate
bash setup.sh --vm         # force VM/headless mode (skips GUI, games, KVM)
bash setup.sh --skip-gui   # skip only GUI/desktop apps
bash setup.sh --all        # install everything, overriding VM detection
```

No build step, no test suite, no package manager. Run directly on a fresh Pop!_OS install.

## VM Testing

The script auto-detects virtual machines via `systemd-detect-virt` and skips packages that require GPU, display server, or bare-metal hardware. A verification section at the end checks all installed CLI tools.

## Conventions

- Each script section has a numbered comment header.
- New tool additions go under the relevant section using the `apt_install` wrapper (which continues on failure rather than aborting).
- Tools requiring manual download (DaVinci Resolve, Insomnia, MegaSync, etc.) are listed in the final summary only — they cannot be automated due to license agreements.
- Commits are named after the tool being added (e.g., `Install MongoDB Compass`).
