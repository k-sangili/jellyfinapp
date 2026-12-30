# Jellyfin for Apple Platforms

A native SwiftUI client for [Jellyfin](https://jellyfin.org) on **macOS**, **iPhone**, **Apple TV** and **Apple Watch**.
It's built with the Liquid Glass design language and talks directly to the Jellyfin 10.9+ REST API.
There are no web views and no third-party dependencies.

![Platforms](https://img.shields.io/badge/platforms-macOS%2026%20%7C%20iOS%2026.1%20%7C%20tvOS%2026%20%7C%20watchOS%2010-blue)
![Swift](https://img.shields.io/badge/Swift-5-orange)
![UI](https://img.shields.io/badge/UI-SwiftUI-purple)

## Why I built this

### The problem

I run Jellyfin at home and watch and listen on a Mac and an iPhone. The existing clients each felt different on each device: different layouts, different controls, and different features depending on which app I opened. I also couldn't put the things I use most in front. Every client ships its own fixed set of features and priorities, and I had to work around them.

### The goal

- **The same experience on macOS and iPhone.** One design language and one mental model. Home, libraries, music and Live TV work the same way on both. On the Mac I can use the keyboard, and on the iPhone I use touch.
- **My features first.** The things I reach for every day sit at the front: Continue Watching, music with a real equalizer and track details, Live TV channel surfing with favorites, and fast switching between LAN and remote addresses. They aren't hidden behind settings menus.
- **Start small and grow it as needed.** I didn't want to settle for someone else's standard feature set. I started with the basics (sign in, browse, play) and add or improve a feature when I need it. The equalizer, the Live TV guide, multi-address failover and the Apple Watch remote were each added that way.

### The approach

It's a native SwiftUI app that talks directly to the Jellyfin REST API, with no web views and no third-party dependencies. The code stays small, so adding the next feature takes an evening, not a fork of someone else's large codebase.

## Screenshots

### macOS

| Home | Music · Now Playing | Live TV |
|---|---|---|
| ![macOS home](docs/screenshots/mac-home.png) | ![macOS music player](docs/screenshots/mac-music.png) | ![macOS Live TV](docs/screenshots/mac-livetv.png) |

### iPhone

| Home | Library | Now Playing |
|---|---|---|
| <img src="docs/screenshots/ios-home.png" width="260" alt="iPhone home"> | <img src="docs/screenshots/ios-library.png" width="260" alt="iPhone library"> | <img src="docs/screenshots/ios-music.png" width="260" alt="iPhone now playing"> |

### Apple TV

| Home | Library | Now Playing |
|---|---|---|
| ![Apple TV home](docs/screenshots/tv-home.png) | ![Apple TV library](docs/screenshots/tv-library.png) | ![Apple TV now playing](docs/screenshots/tv-music.png) |

<sub>Media shown comes from the public [Jellyfin demo server](https://demo.jellyfin.org/stable) (public-domain films and promo music). The Live TV screenshot comes from a home HDHomeRun setup.</sub>

## Features

### Browse & watch
- **Home:** rotating hero, Continue Watching, Next Up, and Recently Added for each library
- **Libraries:** poster grids with sort (name, date added, release date, rating, random), an Unwatched filter and infinite scroll. Also Favorites and Search (titles and people)
- **Detail pages:** backdrop and logo, seasons and episodes, cast, similar titles, and watched/favorite toggles
- **Video:** AVKit player with resume, progress reporting, *Up Next* autoplay for episodes, Picture in Picture, full screen and AirPlay.
  MP4/MOV (H.264/HEVC) is direct-played; everything else is HLS-transcoded by the server

### Music
- Mini player, Now Playing with queue, shuffle/repeat, album track lists, and Play Next / Add to Queue
- Media keys, Control Center and lock screen (`MPNowPlayingInfo`)
- **Track info panel:** format, Lossless/Hi-Res badge, bit rate, sample rate, bit depth, channels, file size, Direct Play vs. Transcoding, and ReplayGain
- **10-band equalizer** with presets (Rock, Pop, Jazz, Classical, Electronic, Hip-Hop, Acoustic, Vocal, Bass/Treble Boost, Late Night) and draggable bands.
  On the Mac: ⌥⌘E toggles it, and ⌥⌘[ / ⌥⌘] cycle presets. Applies to direct-played tracks.

### Live TV (e.g. HDHomeRun)
- **On Now** channel grid and a 6-hour **Guide** timeline (Mac); a channel list with what's airing (iPhone)
- iPhone: movies, shows and Live TV keep playing with the phone locked, with play/pause and skip or channel buttons on the lock screen
- Channel up/down in the player (⌘↑ / ⌘↓ on the Mac, chevrons on iPhone). It wraps around the list you tuned from, so with *Favorites only* on you surf just your favorites
- **TV Guide Source:** add an XMLTV feed (`.xml` or `.xml.gz`, by link or server file path) from any of the apps. The server imports it, so every Jellyfin client gets the listings. The app checks that the feed loads, shows which channels matched and lets you match the rest by hand. Needs an administrator account
- Favorite channels, plus search by channel name, number or show
- Live streams are always requested as HLS (tuners send MPEG-TS, which AVPlayer can't play), and the tuner is released on stop, channel change or quit

### Connectivity
- Server discovery tries `:8096` and HTTPS automatically. The token is stored in the Keychain
- **Multiple server addresses** (e.g. LAN + Tailscale): the fastest reachable address is picked at launch and after network changes
- Remote streaming quality cap (default 20 Mbps) for non-LAN addresses

## Apps

### macOS (`Jellyfin` target · macOS 26+)
The full experience: sidebar navigation, all the features above, and keyboard shortcuts (Esc to leave the player).
Manage server addresses from the account menu (bottom of the sidebar) ▸ **Server Addresses…**

### iPhone (`JellyfinPhone` target · iOS 26.1+)
Installed as **Lumijelly**, as is its watch app.
It shares the Mac app's session/server-address logic, playback engines, equalizer and card components.
The screens in `JellyfinPhone/Views` are designed for iPhone: tab bar (Home, Library, Live TV, Settings, Search), library grids, detail pages,
the AVKit video player (PiP, AirPlay, Up Next, channel surfing), mini player + Now Playing, and Settings (server addresses, remote quality, EQ).
The iPhone app also hosts the watch app and signs the watch in for you (see below).

### Apple TV (`JellyfinTV` target · tvOS 26+)
Home, Library, Live TV, Search, Settings and music with Now Playing, laid out for the Siri Remote. Video uses the system player.
- Sign in with **Quick Connect** or username + password
- Hold the select button on a card for actions (favorite, watched, queue); Play/Pause on a card starts it
- Live TV: change channel from the player's control bar. The tuner is released when you leave the app

### Apple Watch (`JellyfinWatch` target · watchOS 10+)
An independent music app that runs without the phone once installed.
- Sign in with **Quick Connect** (approve the code on the Mac, phone or web app) or username + password. The iPhone app can send its server addresses and approve the code automatically; the watch gets its own token
- Shuffle All, Recently Added, Albums, Artists, Favorite Songs, Playlists and Search
- Streams to Bluetooth headphones with background playback. MP3/AAC are direct-played; everything else is transcoded to 256 kbps AAC. The Digital Crown controls volume
- **Remote:** controls other Jellyfin clients (web, TV, phone): play/pause, skip, stop, volume

## Requirements
- Xcode 26 or later
- A Jellyfin server, 10.9 or newer
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), only needed if you change `project.yml`
- For Live TV: a tuner configured in the Jellyfin Dashboard ▸ Live TV. The guide needs a TV guide data provider: add XMLTV in the app (see below) or Schedules Direct in the Dashboard. Without one, channels still play and the apps say that guide data is missing

## Build & run

```bash
xcodegen generate                 # regenerate Jellyfin.xcodeproj from project.yml (after editing it)
open Jellyfin.xcodeproj
```

**macOS**
```bash
xcodebuild -scheme Jellyfin -derivedDataPath build build
open build/Build/Products/Debug/Jellyfin.app
```

**iPhone** (device; the watch app is embedded and installs through the iPhone's Watch app)
```bash
xcrun devicectl list devices                                   # find your iPhone's identifier
xcodebuild -scheme JellyfinPhone -destination 'id=<iPhone UDID>' -derivedDataPath build -allowProvisioningUpdates build
xcrun devicectl device install app --device <iPhone UDID> build/Build/Products/Debug-iphoneos/Lumijelly.app
```
Then, for the watch: iPhone **Watch** app ▸ My Watch ▸ Available Apps ▸ Install.

**Apple TV** (pair it first in Xcode ▸ Devices, with Developer Mode on)
```bash
xcodebuild -scheme JellyfinTV -destination 'id=<Apple TV UDID>' -derivedDataPath build -allowProvisioningUpdates build
xcrun devicectl device install app --device <Apple TV UDID> build/Build/Products/Debug-appletvos/Jellyfin.app
```

> Signing: set your own team in `project.yml` (`DEVELOPMENT_TEAM`) or in Xcode's *Signing & Capabilities*.

## Development

Debug builds accept environment variables for a throwaway session (nothing is saved):

| Variable | Effect |
|---|---|
| `JF_SERVER`, `JF_USER`, `JF_PASS` | Sign in to this server for this launch only |
| `JF_AUTOPLAY=<itemId>` | Play an item on launch; add `JF_START=<seconds>` to start partway in |
| `JF_SHUFFLE=<musicLibraryId>` | Shuffle a music library; add `JF_NOWPLAYING=1` to open the player |
| `JF_MUTE=1` | Start the music player muted |
| `JF_LIVETV=1\|guide\|play\|setup` | Mac: open Live TV (Guide tab / tune the first channel / guide source sheet). iPhone: `play` tunes the first channel |
| `JF_TAB=home\|library\|livetv\|settings\|search` | iPhone, Apple TV: open that tab on launch |
| `JF_GUIDE_SETUP=1` | iPhone, Apple TV: with `JF_TAB=settings`, open TV Guide Source on launch |
| `JF_ITEM=<itemId>` | Apple TV: open that item's page on launch |

```bash
# macOS, against the public demo server
open -n --env JF_SERVER=https://demo.jellyfin.org/stable --env JF_USER=demo build/Build/Products/Debug/Jellyfin.app

# iPhone simulator
SIMCTL_CHILD_JF_SERVER=https://demo.jellyfin.org/stable SIMCTL_CHILD_JF_USER=demo SIMCTL_CHILD_JF_TAB=library \
  xcrun simctl launch booted com.kamesh.lumijelly

# Apple Watch simulator
xcodebuild -scheme JellyfinWatch -destination 'platform=watchOS Simulator,name=Apple Watch Series 11 (42mm)' -derivedDataPath build build
SIMCTL_CHILD_JF_SERVER=https://demo.jellyfin.org/stable SIMCTL_CHILD_JF_USER=demo SIMCTL_CHILD_JF_SHUFFLE=1 \
  xcrun simctl launch booted com.kamesh.lumijelly.watchkitapp
```

Playback diagnostics (stream URLs, HLS errors, tuner open/close):
```bash
log stream --predicate 'subsystem == "com.kamesh.jellyfin"' --info
```

## Free HDHomeRun guide, updated daily

SiliconDust gives HDHomeRun owners 3 days of listings without an account (14 with a paid DVR guide subscription). The access code changes daily, so a fixed link stops working.
`scripts/update_guide.sh` reads the current code from your tuner and saves the listings to a file. It needs only a shell and `curl`. Run it on the Jellyfin server, or anywhere that can write to a folder the server can read:

```bash
scripts/update_guide.sh /path/to/guide.xml 192.168.1.50      # your tuner's IP; default hdhomerun.local
```

Schedule it with `crontab -e` (daily, at a random time between 3 and 7 am, as SiliconDust asks):

```
0 3 * * * /path/to/update_guide.sh --delay 14400 /path/to/guide.xml 192.168.1.50
```

Then add `/path/to/guide.xml` once under **TV Guide Source** in the app. In Docker, use the path as seen inside the container. If a download fails, the previous guide stays in place.

## Troubleshooting Live TV

| Symptom | Cause / fix |
|---|---|
| "No TV guide data" | The server has no guide provider. Add an XMLTV source: on the Mac, account menu ▸ **TV Guide Source…**; on iPhone and Apple TV, Settings ▸ **TV Guide Source** |
| Some channels have no listings | The feed names them differently. Select the channel marked *No match* under TV Guide Source and choose its listings |
| An XMLTV link is refused | The *server* must be able to open it, and compressed feeds must end in `.gz` |
| "No Channels" | No tuner is configured or it's unreachable. Check Dashboard ▸ Live TV ▸ Tuner Devices |
| Tuning takes a few seconds | Expected: the server opens the tuner and waits for two HLS segments before playback starts, which avoids stalls at the live edge |
| "All tuners in use" | Another client holds the tuner. The apps release it on stop, channel change and quit; a tuner held by a crashed client frees up when the server times it out |

## Project layout

```
Jellyfin/                 macOS app + code shared with iPhone/TV/watch
  App/                    AppModel (session, server addresses, network monitor)
  Networking/             JellyfinClient (REST API), models, AVPlayer device profile
  Playback/               PlayerEngine (AVPlayer + queue + reporting), PlaybackCenter, Equalizer
  Support/                Keychain, formatting, image loading
  Views/                  Onboarding, Main (sidebar), Home, Library, Detail, Search, Music, LiveTV, Player
JellyfinPhone/            iPhone screens, watch bridge (sign-in hand-off)
JellyfinTV/               Apple TV screens
JellyfinWatch/            watchOS app: sign-in, music, remote control, player
scripts/update_guide.sh   Downloads HDHomeRun listings as an XMLTV file
scripts/make_icon.swift   Renders the jellyfish app icon
scripts/make_tv_icons.swift  Builds the layered tvOS icon and Top Shelf images
docs/screenshots/         README images
project.yml               XcodeGen spec (source of truth for the Xcode project)
```

The app icon is generated with `swift scripts/make_icon.swift out.png`, then resized into
`Assets.xcassets/AppIcon.appiconset` with `sips -z N N`.

## License

[MIT](LICENSE). Jellyfin is a trademark of the Jellyfin project; this is an independent client.
