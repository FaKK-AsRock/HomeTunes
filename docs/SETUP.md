# Setup guide

Tested on one QNAP NAS (x86, Container Station). Other Docker hosts should work in a similar way.
The addresses `192.0.2.x` are examples. [CONFIGURE.md](CONFIGURE.md) lists every place that needs your own values.

> We found these steps one by one on a running system and collected them here afterwards. The two scripts in `docker/` were only tested against a simulated Docker, not yet as a complete fresh installation.

## What you need

- An x86 NAS or server with Docker, SSH access and hardware virtualisation (`/dev/kvm` must exist)
- 16 GB of free disk space and 4 GB of free RAM, plus space for your music
- Home Assistant as a container in **host network mode** on the same machine, or on any other device in your network
- Three free addresses in your LAN, outside the automatic range of your router
- A Windows 10 licence. `10l` installs the LTSC evaluation, which expires after 90 days.
- A **backup** of your iTunes library

## 1. Windows in a container

1. Copy the folder `docker/` to the NAS.
2. Copy `hometunes.env.example` to `hometunes.env` and fill in your values.
3. Log in with SSH, change to the folder and run:

   ```sh
   ./create-windows.sh
   ```

4. Open `http://CONTAINER_IP:8006` in a browser and wait until Windows is installed.
5. Set the network address inside Windows (`ncpa.cpl`, adapter properties, IPv4): the address is `WINDOWS_IP`, gateway and DNS are your router.
   If Windows already gets an address from the router, you can reserve that one there instead.
6. Connect with Remote Desktop to `WINDOWS_IP`. The user is `Docker`, the password `admin`. **Change the password.**
7. Set the Windows network profile to "Private" and keep the firewall on.

![Windows container running](images/container-windows.png)

**Why the script does more than a plain `docker run`:**

- Windows needs its own address in your LAN, or iTunes finds no speakers. This requires a macvlan network. QNAP's own "Bridge" network is rejected with `DHCP=Y`.
- The default network card did not start on our NAS (`Timeout while waiting for QEMU to boot`). `ADAPTER=e1000e` solved it.
- With that card, Windows received no data until the container's start script opened the network device for reading as well.
- Speakers are found through multicast, which has to be switched on for the container's network device.

> **Do not save this container in Container Station.** That resets the network. If you delete or update the container, run `create-windows.sh` again. Windows itself stays in `STORAGE_DIR`.
> Never run two containers on the same `STORAGE_DIR` at the same time.

## 2. Connect the NAS and Windows

By design, a host cannot reach its own macvlan containers. A small helper container solves that:

```sh
./start-shim.sh
ping -c 3 WINDOWS_IP
```

From Windows, the shared folders of the NAS are now at `\\SHIM_IP`.
You can skip this step if Home Assistant and your music are on other devices.

## 3. iTunes and Bonjour

1. Install [iTunes for Windows](https://www.apple.com/itunes/download/win64) inside Windows.
2. Install [Bonjour Print Services for Windows](https://support.apple.com/en-is/106380). Current iTunes installers no longer contain Bonjour, and without it iTunes finds no speakers. Restart Windows.
3. Check in a command prompt that your speakers show up:

   ```
   dns-sd -B _raop._tcp
   ```

4. Copy your library. We keep the iTunes database on the virtual disk and the music files on the NAS. To open an existing library, hold Shift while starting iTunes.
5. Pick a speaker with the AirPlay symbol in iTunes and play a song. Go on only when you hear it.

## 4. The HomeTunes service

1. Copy both files from `windows/` to `C:\itunes-dienst` in Windows.
2. Open iTunes, then PowerShell **as administrator**:

   ```
   powershell -ExecutionPolicy Bypass -File C:\itunes-dienst\einrichten.ps1
   ```

   The script answers with the current song:

   ![Answer of the service](images/setup-powershell.png)

3. It then shows a four-digit code. In iTunes, click the small "Remote" symbol at the top left and type in the code. It can take a moment to appear.

   ![iTunes confirms the pairing](images/pairing.png)

4. Check from the NAS or another computer:

   ```sh
   curl -m 5 http://WINDOWS_IP:8181/now_playing
   curl -m 5 http://WINDOWS_IP:8181/airplay_devices
   ```

The service starts with every Windows login, so the Windows user has to stay logged in. Close Remote Desktop without signing out.

| Task | Command |
|---|---|
| Pair again | same command with `-Koppeln` |
| Remove the service | same command with `-Entfernen` |

## 5. Home Assistant

1. Add the player to `configuration.yaml`:

   ```yaml
   media_player:
     - platform: itunes
       host: WINDOWS_IP
   ```

2. If you do not use packages yet, add:

   ```yaml
   homeassistant:
     packages: !include_dir_named packages
   ```

3. Replace `WINDOWS_IP` in `itunes_fernbedienung.yaml` (two places) and put the file into `/config/packages/`.
4. Restart Home Assistant.
5. Install the card, either way:
   - **With [HACS](https://hacs.xyz/):** three dots > Custom repositories, paste the address of this repository, type "Dashboard". Then download HomeTunes.
   - **By hand:** put `dist/HomeTunes.js` into `/config/www/`. Under Settings > Dashboards > three dots > Resources, add `/local/HomeTunes.js?v=1` as a JavaScript module. When you update the file later, only raise the number, so browsers load the new version.

   HACS installs only the card. The Windows service and the package always have to be set up by hand.
6. Add a "Manual" card to your dashboard:

   ```yaml
   type: custom:itunes-fernbedienung
   ```

| Card option | Effect |
|---|---|
| `originalnamen: true` | shows playlist names exactly as in iTunes |
| `lautsprecher: owntone` | uses OwnTone speakers instead of iTunes speakers |
| `knopf: false` | hides the floating music button that appears on other pages while music plays |

## Troubleshooting

| Problem | Try this |
|---|---|
| No "Remote" symbol in iTunes | Restart iTunes and the Bonjour service, then pair again with `-Koppeln` |
| `dns-sd` lists no speakers | On the NAS, `docker exec hometunes-windows ip link show qemu` must show `ALLMULTI` |
| Windows cannot be reached from your PC | A VPN such as Tailscale may send LAN traffic through the NAS |
| NAS cannot reach Windows | Is the container `hometunes-shim` running? |
| "Custom element doesn't exist" | Check the file name and the resource address, then reload with Ctrl+F5 |
| Card says iTunes is busy ("beschäftigt") | A dialog is probably open in iTunes |
| New playlists are missing | They appear after about 12 minutes at the latest |
| Anything else | See `C:\ProgramData\iTunes-Dienst\itunes_dienst.log` |

## iOS devices over USB (not tested yet)

dockur/windows can [pass USB devices through](https://github.com/dockur/windows#how-do-i-pass-through-a-usb-device) to Windows. We have not tried this with an iPod or iPhone yet. Test it with a device whose content you can afford to lose, because iTunes may erase a device when it syncs with a different library.
