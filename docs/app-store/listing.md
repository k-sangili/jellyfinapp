# App Store listing (draft)

Bundle ID: `com.kamesh.lumijelly` (watch: `com.kamesh.lumijelly.watchkitapp`)

| Field | Value |
|---|---|
| Name (30 max) | Lumijelly |
| Subtitle (30 max) | Client for Jellyfin servers |
| Category | Entertainment |
| Price | Free |
| Keywords (100 max) | media server,movies,tv shows,music,streaming,live tv,equalizer,self hosted,home theater,player |
| Privacy policy | https://github.com/k-sangili/jellyfinapp/blob/main/PRIVACY.md |
| Support URL | https://github.com/k-sangili/jellyfinapp/issues |
| App privacy | Data Not Collected |
| Encryption | Exempt (system HTTPS only) |

## Description

Lumijelly plays the movies, shows, music and live TV on your own Jellyfin server.

- Pick up where you left off, with Continue Watching and Next Up
- Browse and search your libraries
- Watch with Picture in Picture and AirPlay
- Listen with a queue, lock screen controls and a 10-band equalizer
- Watch live TV and mark favorite channels, if your server has a tuner
- Save home and remote addresses; the app picks the fastest one it can reach
- Play your music on Apple Watch, or use the watch as a remote

You need a Jellyfin server, version 10.9 or newer. The app doesn't include any media.

Lumijelly is an independent app and is not affiliated with or endorsed by the Jellyfin project.

## Notes for App Review

This app is a client for Jellyfin, open-source media server software that users run themselves. It includes no content and sells nothing.

To test with the Jellyfin project's public demo server:
1. Server address: https://demo.jellyfin.org/stable
2. Username: demo
3. Password: leave blank

Why the app allows insecure HTTP loads: users enter their own server's address, and many home servers have no TLS certificate. These addresses can be local or on a private VPN, so they can't be listed in advance.

Background audio keeps music, movies, shows and live TV playing when the phone is locked. To see it, play a song or a movie and lock the phone; the lock screen has the playback controls.

## Screenshots

In `screenshots/`, in upload order. All show the public Jellyfin demo server.

- iPhone 6.9": four, 1320 x 2868
- Apple Watch 42 mm: two, 374 x 446
