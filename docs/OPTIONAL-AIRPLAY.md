# Optional: one AirPlay target for all speakers

HomeTunes does not need this. iTunes plays to several speakers on its own. It is useful if you also want to send music from **phones or other apps** to one target that passes it on to all speakers.

Two well-known projects do the work. Please follow their own documentation for the installation:

- [Shairport Sync](https://github.com/mikebrady/shairport-sync) receives AirPlay (image `mikebrady/shairport-sync:classic`)
- [OwnTone](https://github.com/owntone/owntone-server) sends it to the speakers (image `owntone/owntone`, [documentation](https://owntone.github.io/owntone-server/))

![Both containers running](images/containers-airplay.png)

Both containers need their own address in the LAN and share one folder with two named pipes:

```sh
mkfifo -m 666 shairport.raw shairport.raw.metadata
```

Mount that folder as `/music` in Shairport Sync and as `/srv/media` in OwnTone.

`shairport-sync.conf`:

```
general = {
  name = "All speakers";
  output_backend = "pipe";
};
pipe = {
  name = "/music/shairport.raw";
};
metadata = {
  enabled = "yes";
  include_cover_art = "no";
  pipe_name = "/music/shairport.raw.metadata";
};
```

Changes in `owntone.conf`:

```
library {
  directories = { "/srv/media" }
  pipe_autostart = true
}

# Never offer our own input as a speaker, that would create a loop.
# Must be the same name as in shairport-sync.conf.
airplay "All speakers" {
  exclude = true
}
```

What we learned:

- Use OwnTone **29.4 or newer**. With 28.12 the sound stopped after the first song change.
- Keep `include_cover_art = "no"`. Large covers overflowed OwnTone's metadata buffer, and 28.12 crashed.
- In iTunes, choose either this target or the single speakers, not both at the same time.
- For OwnTone speakers in the card, add the OwnTone integration to Home Assistant and set `lautsprecher: owntone`.
