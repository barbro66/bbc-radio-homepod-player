# BBC Radio HomePod Player

A Mac app that plays BBC radio on a HomePod, for listeners outside the UK. It adds switches to Apple Home, which let you control the radio with Siri and set up HomeKit automations, such as a radio alarm.

## Why it exists

BBC radio is now hard to play on a HomePod outside the UK. [BBC Sounds has closed to international listeners](https://help.bbc.com/hc/en-us/articles/42652680528659-Update-on-access-to-BBC-Sounds-outside-the-UK), and the HomePod has no BBC app. Its usual route to live radio is TuneIn, through Siri. For me, in Denmark in December 2026, that route fails for BBC stations: “Siri, play BBC Radio 4” ends with “sorry, I can’t play that station”, although other TuneIn stations play. You can still send the sound from a phone with AirPlay, but that needs the phone each time. It cannot wake you in the morning, and it cannot run while you are away.

The BBC still provides live streams for international listeners. This app plays 20 of them from a Mac straight to the speaker, and connects them to Apple Home. Choose a station and a speaker, then use the **BBC Radio** switch in Apple Home to start and stop playback. The Mac runs the stream, so the iPhone used for setup can be switched off afterwards.

This is an independent, unofficial project. I am not affiliated with, endorsed by or sponsored by the BBC or Apple. BBC is a trademark of the British Broadcasting Corporation, and the name is used here only to say which stations the app plays. No broadcast audio is included.

![The player window, stopped on BBC Radio 4 with the Bedroom HomePod selected](docs/screenshot.png)

## What the switch is for

The app adds an on/off switch called **BBC Radio** to the Apple Home app, like the switch for a lamp or a plug. Turning it on starts the radio on your speaker, and turning it off stops it. Because it is an ordinary Apple Home switch, everything that can control Apple Home can control the radio:

- Siri, on a HomePod, iPhone, Watch or CarPlay: “Siri, turn on BBC Radio”.
- Automations in the Home app. A time-based automation that turns the switch on at 07:00 on weekdays is a radio alarm. Another can turn it off when you leave home.
- Scenes, such as a “Good morning” scene that turns on the lights and the radio together.
- The Home app and Control Centre, from anywhere, if you have a home hub such as a HomePod or Apple TV.

You can also give single stations their own switches (see Advanced Options), for example “Siri, turn on BBC Radio 3”.

## Install on an Apple silicon Mac

[Download BBC.Radio.HomePod.Player.dmg](https://github.com/barbro66/bbc-radio-homepod-player/releases/latest/download/BBC.Radio.HomePod.Player.dmg) (57 MB), open it and drag the app to Applications. It needs an Apple silicon Mac with macOS 27 or later. The app carries its own helper and FFmpeg, so Homebrew, Python and Terminal are not needed. The app is unsigned: the first time, open it with a right-click and **Open**, or allow it under System Settings, Privacy & Security.

Quit the player before you replace it.

## First launch

1. Allow local network access if macOS asks. The app starts stopped on BBC Radio 4 at 35% with **Mac / manual AirPlay** selected. Press **Play** to listen locally.
2. For automatic playback, select a HomePod in **Play on**. Use **Scan** if needed. The AirPlay icon beside Stop is for manual routing.
3. On an iPhone, open Home, tap **+**, choose **Add Accessory** and scan the QR code in the Mac app. The software accessory is uncertified. Keep its QR code private.
4. Say “Siri, turn on BBC Radio” or “Siri, turn off BBC Radio”. You can also add the switch to a scene or a time-based Home automation.
5. Enable **Open at login** if desired. Closing the window keeps the app running. Quitting disconnects the switch.

The station menu in the main window changes what you hear now. The **BBC Radio** switch and its automations play the station set in Advanced Options, so listening to another station does not change an alarm. The volume slider sets the start volume while the radio is stopped, and only the current volume while it plays.

## Advanced Options

- Choose which station the **BBC Radio** switch plays.
- Tick any combination of stations to expose them as additional switches in Apple Home. They may appear grouped under the BBC Radio accessory. Turning on a station switch retunes the same speaker without changing the default station. Only one stream plays at a time.
- Click **Add stream URL** to save a unique name and a direct public HTTP or HTTPS audio URL. Use HTTPS when possible. A station webpage is not a stream. Custom URLs are stored in local preferences, so avoid credentials and private tokens. Tick the new station to include it in Home.
- Click **Update BBC URLs** to check [the bpsib GitHub gist](https://gist.github.com/bpsib/67089b959e4fa898af69fea59ad74bc3). The app checks matching international 96 kbps HLS entries on the BBC distribution host, uses HTTPS and validates changed playlists before offering an update. UK-only, unmatched and custom stations stay unchanged.

## Playback and limitations

- The Mac must be awake, logged in, running the app and on the same local network as the speaker. Test scheduled playback before relying on it. There is no backup alarm.
- The start volume applies once per playback request. A failed connection triggers a fresh scan. The app stops retrying after 15 minutes without audio and turns the switch off.
- On a tested HomePod mini, “Siri, stop” sent a pause event. Pause ends the live stream. Other receivers may behave differently. A plain disconnection can trigger a retry even when another person takes over playback.
- **Pair with code** in Advanced Options is for receivers that display an AirPlay PIN. On a screenless HomePod, check speaker access in Apple Home. If a Homeview displays no PIN, try **System AirPlay (multiple speakers)** and the AirPlay icon instead. Automatic Homeview playback is unverified.
- Programme rights, regional restrictions and stream changes can affect availability. The [station list](stations.json) uses public international playlists. The [community stream directory](https://gist.github.com/bpsib/67089b959e4fa898af69fea59ad74bc3) is a useful reference for updates.

## Privacy and troubleshooting

HomeKit pairing identity, optional AirPlay credentials, a rotating diagnostic log and the Python runtime live under `~/Library/Application Support/Radio4`. Keep that folder private. Pairing files are local and unencrypted. Do not upload them, the setup QR code or raw logs. The helper advertises a HomeKit switch on the local network using TCP port 51848 and Bonjour.

## Development

```sh
uv venv --python 3.13
uv pip install -r requirements.txt
.venv/bin/python -m unittest -v
sh build.sh
"./BBC Radio HomePod Player.app/Contents/MacOS/Radio4" --test-expiry
```

`build.sh` makes a development app that runs `sender.py` from the local virtual environment and uses FFmpeg from `/opt/homebrew/bin`. `sh install.sh` installs that kind of build with a private runtime.

`sh release.sh` makes the self-contained app and `release/BBC Radio HomePod Player.dmg`. It freezes the helper with PyInstaller from `.packaging` (a virtual environment with `requirements.txt`, `pyinstaller` and `imageio-ffmpeg`) and copies the FFmpeg binary from `imageio-ffmpeg`. That FFmpeg build is GPL, so a published disk image must follow the GPL for it. The frozen helper inherits the minimum macOS version of the Python that built it. Build with a python.org or python-build-standalone Python to support older macOS versions.

The helper adapts internal pyatv 0.18.0 interfaces for live PCM and AirPlay events. Keep the pyatv and srptools pins together when testing updates.

`check.py` checks Radio 4 decoding without playing it. `check_speaker.py "Speaker name"` sends five seconds of silence to a receiver and can interrupt existing playback. Neither test establishes that a listener heard a broadcast.

## Licence

The code is released under the GNU General Public License, version 3 or later. See [LICENSE](LICENSE).

The disk image also contains software by other people, each under its own licence: an FFmpeg 9.0 build from the [imageio-ffmpeg](https://github.com/imageio/imageio-ffmpeg) package, built with GPL components (source at [ffmpeg.org](https://ffmpeg.org/download.html)), a Python 3.13 runtime, and the Python packages in `requirements.txt`, among them [pyatv](https://github.com/postlund/pyatv) (MIT) and [HAP-python](https://github.com/ikalchev/HAP-python) (Apache 2.0).
