# Hermes Agent on Raspberry Pi 4 (DietPi) — Ultimate Install Kit

A complete, opinionated toolkit for running [**Hermes Agent**](https://hermes-agent.nousresearch.com/docs/) — Nous Research's self-improving AI agent — as a tidy little appliance on a **Raspberry Pi 4** running **[DietPi](https://dietpi.com/)**.

It gives you two paths to the same result:

| Path | When to use it | Effort |
|------|----------------|--------|
| **🤖 Automated** | New SD card, hands-off. Configure one boot file, flash, walk away. | Edit 2 files |
| **🧑‍💻 Interactive** | Existing DietPi/Debian box. A friendly wizard asks the questions. | Run 1 script |

Both install Hermes as a dedicated `hermes` service user, wire up **systemd** services for the **web dashboard** and **messaging gateway**, harden permissions, and add swap so a 2–4 GB Pi 4 copes with model context.

---

## What you get

```
Hermes_DietPi_RPi1234/
├── install-hermes.sh          # main installer — interactive OR --unattended
├── uninstall-hermes.sh        # clean removal (--purge to wipe config too)
├── hermes.conf.example        # answer file for unattended installs
├── lib/common.sh              # shared bash helpers (logging, prompts, retry)
├── dietpi/
│   ├── dietpi.txt             # first-boot automation overlay (drop on /boot)
│   ├── dietpi-wifi.txt        # Wi-Fi credentials template (drop on /boot)
│   └── Automation_Custom_Script.sh   # runs at first boot → calls the installer
├── systemd/
│   ├── hermes-gateway.service # messaging gateway unit (templated)
│   └── hermes-dashboard.service # web dashboard unit (templated)
└── config/
    ├── env.example            # ~/.hermes/.env template (Pi-relevant subset)
    └── cli-config.yaml.example# optional starter config (usually not needed)
```

---

## Requirements

- **Raspberry Pi 4** (2 GB minimum, **4 GB+ recommended**). A Pi 5 works too.
- **DietPi 64-bit** image for the Pi 4 (Hermes runs best on `arm64`/aarch64). 32-bit `armhf` works but is discouraged. The **`DietPi_RPi234-ARMv8-Trixie`** image (Pi 2/3/4, 64-bit, Debian 13) is the right one — grab the current build from the [downloads page](https://dietpi.com/#download).
- A microSD card (or USB SSD — faster and kinder to the agent's memory store).
- Internet access during install. Hermes bundles `uv` and pulls Python 3.11, Node.js, `ripgrep`, and `ffmpeg`.
- At least **one model provider API key** (e.g. [OpenRouter](https://openrouter.ai) gives you 300+ models behind a single key). You can also point at a local/remote Ollama and use no key at all.

---

## 🤖 Path A — Fully automated (DietPi first boot)

This uses DietPi's [first-boot automation](https://dietpi.com/docs/usage/#how-to-do-an-automatic-base-installation-at-first-boot-dietpi-automation): DietPi installs the base OS + dependency packages unattended, then runs our `Automation_Custom_Script.sh`, which fetches this kit and runs `install-hermes.sh --unattended`.

1. **Flash** the DietPi Raspberry Pi 4 (64-bit) image to your SD card.
2. Open the **`boot`** (FAT32) partition that appears, and copy in three files from `hermes-pi/dietpi/`:
   - `dietpi.txt`            → merge/replace `/boot/dietpi.txt`
   - `Automation_Custom_Script.sh` → `/boot/Automation_Custom_Script.sh`
   - `dietpi-wifi.txt`       → only if you use Wi-Fi
3. **Edit `dietpi.txt`** and set at least:
   - `AUTO_SETUP_GLOBAL_PASSWORD=` — a real password (root/dietpi login).
   - Wi-Fi: `AUTO_SETUP_NET_WIFI_ENABLED=1` + fill `dietpi-wifi.txt`.
   - Optional: a static IP block so your dashboard URL never changes.
4. **Edit `Automation_Custom_Script.sh`** → the `USER SETTINGS` block:
   - `HERMES_PROVIDER_KEY_VALUE=` — paste your API key.
   - `DASHBOARD_PASSWORD=` — required because `DASHBOARD_HOST=0.0.0.0` (LAN access).
   - Confirm `HERMES_PI_REPO` / `HERMES_PI_BRANCH` point at where this kit lives.
5. **Boot the Pi.** First boot does everything. Track progress over SSH:
   ```bash
   tail -f /var/log/hermes-firstboot.log     # our wrapper
   tail -f /var/log/hermes-install.log       # the installer
   ```
6. When it finishes, open `http://<pi-ip>:9119` and log in.

> The dependency packages (FFmpeg `7`, Node.js `9`, Git `17`, Python 3 `130`, plus `ripgrep`/`build-essential` via APT) are declared in `dietpi.txt`, so they're present before our script runs.

---

## 🧑‍💻 Path B — Interactive (existing DietPi/Debian)

SSH into the Pi and run the wizard:

```bash
git clone https://github.com/Meatboat5000/Hermes_DietPi_RPi1234
cd Hermes_DietPi_RPi1234
sudo ./install-hermes.sh
```

You'll be asked about install method, provider key, the dashboard (local-only vs LAN + credentials), the messaging gateway, and swap. Sensible defaults are pre-filled — press Enter to accept each.

### Unattended without DietPi

Same script, driven by an answer file:

```bash
cp hermes.conf.example hermes.conf
nano hermes.conf                      # set provider key, dashboard password, etc.
sudo ./install-hermes.sh --unattended --config hermes.conf
```

Or drive it entirely with flags / env vars:

```bash
sudo ./install-hermes.sh --unattended \
  --provider-key OPENROUTER_API_KEY=sk-or-... \
  --model anthropic/claude-opus-4.6 \
  --dashboard-host 0.0.0.0 --dashboard-pass 'a-strong-password' \
  --gateway 1
```

`--help` lists every option.

---

## Native vs Docker

`install-hermes.sh` supports two backends (`--method`, default `native`):

- **native** *(recommended for a Pi appliance)* — runs the official Hermes installer under the `hermes` user and manages it with the systemd units in `systemd/`. Lighter, faster cold-start, integrates with `journalctl`.
- **docker** — installs Docker + Compose and brings up the upstream [`docker-compose.yml`](https://github.com/NousResearch/hermes-agent/blob/main/docker-compose.yml) (`gateway` + `dashboard` services, `~/.hermes` mounted as the data volume). Better isolation; heavier on a Pi.

---

## The web dashboard

The [web dashboard](https://hermes-agent.nousresearch.com/docs/user-guide/features/web-dashboard) is a browser UI for config, API keys, sessions, skills/MCP, cron jobs, channels, and host stats.

- Default bind: **`127.0.0.1:9119`** (local only, no auth needed).
- This kit can bind it to **`0.0.0.0`** for LAN access — which Hermes only allows **with credentials**. The installer writes them to `~/.hermes/.env`:
  ```
  HERMES_DASHBOARD_BASIC_AUTH_USERNAME=admin
  HERMES_DASHBOARD_BASIC_AUTH_PASSWORD=********
  HERMES_DASHBOARD_BASIC_AUTH_SECRET=<random>
  ```
- **Local-only but want remote access?** Keep it on loopback and SSH-tunnel:
  ```bash
  ssh -L 9119:127.0.0.1:9119 hermes@<pi-ip>
  # then browse http://127.0.0.1:9119 on your laptop
  ```

> Basic-auth is meant for trusted home/LAN networks — do **not** expose the dashboard straight to the public internet. Front it with a reverse proxy + TLS (or Nous Portal OAuth / OIDC) if you must.

---

## Day-2 operations

```bash
# Status / logs
systemctl status hermes-dashboard hermes-gateway
journalctl -u hermes-dashboard -f

# Restart after editing the env file
sudoedit /home/hermes/.hermes/.env
sudo systemctl restart hermes-gateway hermes-dashboard

# Use the agent directly
sudo -u hermes -H hermes              # interactive chat
sudo -u hermes -H hermes setup        # full config wizard
sudo -u hermes -H hermes model        # switch model/provider
sudo -u hermes -H hermes tools        # toggle tools
sudo -u hermes -H hermes update       # update Hermes

# Enable a messaging platform (example: Telegram)
#   add TELEGRAM_BOT_TOKEN=... and TELEGRAM_ALLOWED_USERS=@you to ~/.hermes/.env
sudo systemctl enable --now hermes-gateway
```

### Uninstall

```bash
sudo ./uninstall-hermes.sh           # remove services, keep config/data
sudo ./uninstall-hermes.sh --purge   # also delete the hermes user + ~/.hermes
```

---

## How it fits together

```
 DietPi first boot
   ├─ dietpi.txt ............ unattended OS + dependency packages
   └─ Automation_Custom_Script.sh
        └─ git clone this kit ─► install-hermes.sh --unattended ──┐
                                                                  │ (same script,
 SSH / interactive ─► install-hermes.sh ──────────────────────────┘  wizard mode)
        ├─ apt deps + swap + create 'hermes' user
        ├─ official Hermes installer (uv → python/node/ripgrep/ffmpeg)
        ├─ write ~/.hermes/.env   (provider key, dashboard auth)
        ├─ render + enable systemd units (dashboard, gateway)
        └─ health checks ─► http://<pi>:9119
```

---

## Security notes

- The installer never echoes your API key/password back to the terminal and writes `~/.hermes/.env` as `chmod 600`, owned by `hermes`.
- Services run as the unprivileged `hermes` user with systemd hardening (`NoNewPrivileges`, `ProtectSystem=full`, `ProtectHome=read-only`, scoped `ReadWritePaths`) and memory limits sized for a Pi 4.
- Change `AUTO_SETUP_GLOBAL_PASSWORD` in `dietpi.txt` — leaving the default is the #1 mistake.
- Treat anything in `~/.hermes/.env` as a secret; it holds every provider/platform credential.

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| First-boot script "bad/illegal format or missing url" | Network not up yet at first boot. The script already retries 5×; ensure `AUTO_SETUP_BOOT_WAIT_FOR_NETWORK=1`. Re-run: `bash /opt/hermes-pi-src/hermes-pi/install-hermes.sh --unattended --config /opt/hermes-pi-src/hermes-pi/hermes.conf` |
| `hermes: command not found` for the service | The unit calls hermes via a login shell; if you moved the binary, re-run the installer or edit `ExecStart` in the unit. |
| Dashboard won't start on `0.0.0.0` | A password is mandatory. Set `HERMES_DASHBOARD_BASIC_AUTH_*` in `~/.hermes/.env`, then restart. |
| Out-of-memory / killed during install | Increase `SWAP_MIB` (e.g. `4096`) and use a 4 GB+ Pi 4. |
| Dashboard extras / `pip` blocked on Debian 13 (Trixie) | Expected — system pip is PEP 668 "externally managed". The installer handles this automatically (installs `hermes-agent[web,pty]` via `uv`, falling back to `pip --break-system-packages`). |
| Where are the logs? | `/var/log/hermes-install.log`, `/var/log/hermes-firstboot.log`, and `journalctl -u hermes-*`. |

---

## References

- Hermes Agent docs — <https://hermes-agent.nousresearch.com/docs/>
- Hermes Agent repo — <https://github.com/NousResearch/hermes-agent>
- Web dashboard — <https://hermes-agent.nousresearch.com/docs/user-guide/features/web-dashboard>
- DietPi automation — <https://dietpi.com/docs/usage/#how-to-do-an-automatic-base-installation-at-first-boot-dietpi-automation>
- DietPi software catalogue — <https://dietpi.com/docs/software/>

*This kit is an unofficial community installer and is not affiliated with Nous Research or DietPi. Hermes Agent is MIT-licensed by Nous Research.*
