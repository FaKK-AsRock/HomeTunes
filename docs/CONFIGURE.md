# Adjusting the files to your network

The files contain no real addresses. Replace these placeholders:

| Value | Meaning | Where |
|---|---|---|
| `WINDOWS_IP` | address of Windows | `docker/hometunes.env`, `homeassistant/packages/itunes_fernbedienung.yaml` (2 places), the `media_player` entry in `configuration.yaml` |
| `CONTAINER_IP` | address of the container (screen in the browser) | `docker/hometunes.env` |
| `SHIM_IP` | extra address of the NAS | `docker/hometunes.env` |
| `ROUTER_IP`, `LAN_SUBNET` | your router and network | `docker/hometunes.env` |
| `NAS_INTERFACE` | network card of the NAS, for example `eth0` or `br0` | `docker/hometunes.env` |
| `STORAGE_DIR` | folder for the virtual hard disk | `docker/hometunes.env` |

Nothing needs to be changed in the two PowerShell files or in the card. The service uses port `8181`. For another port, call `einrichten.ps1 -Port 8282` and change it in the package and, with `port: 8282`, in the `media_player` entry too.

## Let an AI agent do it

We recommend a coding agent such as Claude Code that can read and edit the files. Open the repository in it and use this prompt:

```text
Read README.md, docs/SETUP.md and docs/CONFIGURE.md in this repository.
Help me adjust HomeTunes to my network.

1. Ask me for every value in the table in docs/CONFIGURE.md. For each one, give me
   the command that shows it on my system.
2. Check that the three addresses are in my subnet, differ from each other and are
   not in use. Remind me to keep them out of the router's DHCP range.
3. Create docker/hometunes.env from the example and fill it in.
4. Replace WINDOWS_IP in a copy of the Home Assistant package and show me the
   media_player entry for configuration.yaml.
5. Search all changed files for leftover placeholders and 192.0.2 addresses.
6. Then guide me through docs/SETUP.md one step at a time. Wait for my result
   after each step.

Do not run anything on the NAS, in Windows or in Home Assistant without asking me.
Do not commit my addresses, names or passwords.
```

`docker/hometunes.env` is in `.gitignore`. Fill in the package as a copy outside the repository, so that your own address does not end up in a commit.
