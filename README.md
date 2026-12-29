# HomeTunes

**Your iTunes library, running in a container on the NAS and controlled from Home Assistant. For everybody at home. Finally: wake up with your smart iTunes radio playlists.**

HomeTunes puts the real iTunes for Windows on a home server and gives everyone at home a remote for it: playlists, speakers, volume, wake-up timers (alarm) and a sleep function, all on one Home Assistant card.

<p align="center"><img src="docs/images/card.png" width="380" alt="HomeTunes card in Home Assistant with current song, speakers, playlists, sleep and timers"></p>

## Why

We have used iTunes for about 20 years. The library is full of smart playlists built on ratings, play counts, skips, genre and date added. iPod still do exist. That is hard to move to another player, and we did not want to give it up. We wanted to:

- **Keep syncing iOS devices.** iTunes stays the one master library, so iPods, iPhones and iPads keep a place to sync from.
- **Stop depending on one PC.** The library used to live on a desktop computer that had to be switched on.
- **Give everyone access.** Anyone who can open Home Assistant can play music. No Apple device and no extra app needed.
- **Tame hundreds of playlists.** Ours has about 350 entries in nested folders. A library like that no longer fits on a single iOS device with its limited storage. On the NAS it is always complete.

| The usual flat playlist menu | The library in iTunes |
|---|---|
| <img src="docs/images/playlists-dropdown.png" width="260" alt="Long flat list of playlists"> | <img src="docs/images/itunes-library.png" width="560" alt="iTunes with nested playlist folders"> |

## What you get

- **Playlists as a folder tree** with search. Pairs such as `Rock (pc)` and `Rock (ts)` become one entry with a switch: least played first, or by date added. Nothing is renamed in iTunes.
- **Speakers directly from iTunes**, with native AirPlay multiroom and a volume slider for each speaker.
- **Timers** with time, weekdays, playlist, speakers and volume.
- **Sleep** after 15 to 90 minutes: the music fades out, then pauses.
- **Play counts keep working**, because iTunes itself plays the music.
- **Everything stays local.** The remote needs no cloud service.

## How it works

```mermaid
flowchart LR
  HA[Home Assistant<br>card, timers, sleep] -->|HTTP, port 8181| S[HomeTunes service<br>PowerShell]
  subgraph NAS container
    S -->|COM| I[iTunes for Windows]
    S -->|Remote protocol, port 3689| I
  end
  I -->|AirPlay| SP[Speakers]
```

1. [dockur/windows](https://github.com/dockur/windows) runs a small Windows 10 in a container.
2. A PowerShell service inside Windows imitates the Mac-only "itunes-api". That is why the existing [iTunes integration](https://www.home-assistant.io/integrations/itunes/) of Home Assistant works with it.
3. iTunes for Windows offers no way to script AirPlay speakers. So the service pairs with iTunes like Apple's "Remote" app on an iPhone, with a four-digit code, and switches the speakers that way.
4. A Home Assistant package and a card bring it all together.

## Resources

Our setup uses **16 GB of disk space and 4 GB of RAM** on a QNAP NAS with a 2-core Celeron and 16 GB of RAM. The music itself is not included in that. If Windows does nothing else, less memory may be enough, but we have not tried it.
Minimum would be 12-13 GB HDD and maybe 3GB ram. 

## Get started

- **[Setup guide](docs/SETUP.md)**: from the empty NAS to the card
- **[Adjusting the files to your network](docs/CONFIGURE.md)**: what to change where, with a ready-made prompt for an AI agent
- **[Optional: one AirPlay target for all speakers](docs/OPTIONAL-AIRPLAY.md)** with Shairport Sync and OwnTone

## Status

| Part | State |
|---|---|
| iTunes in the container, AirPlay to speakers | in use |
| Service, card, playlists, volume | in use |
| Pairing with iTunes as a "Remote" | works |
| Switching iTunes speakers from the card | tested against OwnTone, with iTunes just started |
| Timers and sleep | tested with a simulated iTunes, just started in daily use |
| Syncing iOS devices over USB from the container | planned, not tested yet |

The card, the script messages and the code comments are in German for now.

## Good to know

- You need a valid Windows licence. The image installs an evaluation version that expires after 90 days.
- The service has no password. The firewall rule limits it to your local network. Never forward its port to the internet.
- Back up your iTunes library before you move it.

## Credits

- **Idea, hardware, testing:** FaKK
- **Service, Home Assistant package and card:** checked by Claude
- **Built on:** [dockur/windows](https://github.com/dockur/windows), [Home Assistant](https://www.home-assistant.io/), [Shairport Sync](https://github.com/mikebrady/shairport-sync), [OwnTone](https://github.com/owntone/owntone-server)

HomeTunes is a private hobby project. It is not affiliated with or endorsed by Apple or Microsoft. iTunes, AirPlay, iPhone, iPad and iPod are trademarks of Apple Inc.
