# pop-os-scripts

One script to set up a fresh Pop!_OS 24.04 (COSMIC) development laptop: CLI tools, desktop apps,
Java/Node/Go/Rust, Docker, IDEs, cloud sync and games.

```bash
sudo apt install -y git
git clone https://github.com/deyvedvm/pop-os-scripts.git
cd pop-os-scripts
bash setup.sh --list     # see what it installs
bash setup.sh            # install everything
```

Useful options: `--only a,b`, `--skip a,b`, `--with latex,java11,...`, `--vm`. See `bash setup.sh --help`.

`pop-os-script.sh` and `pop-os-downloads.sh` are the old Pop!_OS 20.04/22.04 notes, kept for reference.
