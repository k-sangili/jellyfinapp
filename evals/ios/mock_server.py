#!/usr/bin/env python3
"""A pretend Jellyfin server for the iPhone UI eval. Standard library only.

Base address: http://127.0.0.1:PORT/<session>/<flags>
Each <session> has its own state, so tests can run side by side. <flags> is "-" or a
comma-separated list: noguide, nochannels, viewer (not an administrator), failhome, failplay,
slow (takes 6 seconds to answer a play request, and 6 more to start the stream).

Test-only endpoints: GET /<session>/<flags>/_log    what the app asked for
                     POST /_report                  a screen's result, saved under OUT
Usage: mock_server.py PORT MEDIA_DIR OUT_DIR
"""
import base64, datetime, json, os, re, struct, sys, threading, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlsplit

PORT, MEDIA, OUT = int(sys.argv[1]), sys.argv[2], sys.argv[3]
TICKS = 10_000_000
LONG = "The Extraordinarily Long Adventures of a Title That Never Seems to Reach Its End"


def png(w, h, hue):
    """Vertical bands with a white frame, so cropping and stretching are visible."""
    base = [(200, 70, 90), (60, 130, 200), (70, 160, 110), (190, 140, 50), (130, 90, 190)][hue % 5]
    rows = []
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            edge = x < 4 or y < 4 or x >= w - 4 or y >= h - 4
            k = 0.6 + 0.4 * ((x // 20 + y // 20) % 2)
            row += bytes((255, 255, 255)) if edge else bytes(int(c * k) for c in base)
        rows.append(bytes(row))
    def chunk(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows))) + chunk(b"IEND", b""))


# Image shapes by item id; anything else gets the usual shape for its type.
SHAPES = {("al-wide", "Primary"): (400, 300), ("al-tall", "Primary"): (200, 360),
          ("mv-night", "Backdrop"): (640, 200), ("mv-long", "Backdrop"): (240, 360), ("mv-long", "Primary"): (400, 200)}
_images = {}


def image(item, kind):
    shape = SHAPES.get((item, kind)) or {"Backdrop": (480, 270), "Thumb": (480, 270), "Logo": (300, 100)}.get(kind) \
        or ((240, 240) if item[:2] in ("al", "ar", "pl", "us", "pe") else (200, 300))
    key = (shape, sum(map(ord, item)) % 5)
    if key not in _images: _images[key] = png(*shape, key[1])
    return _images[key]


def item(id, name, type, **kw):
    d = {"Id": id, "Name": name, "Type": type, "ServerId": "eval", "ImageTags": {"Primary": "1"}, "BackdropImageTags": [],
         "UserData": {"PlaybackPositionTicks": 0, "Played": False, "IsFavorite": False}}
    d.update(kw)
    return d


def content():
    people = [{"Id": "pe-ada", "Name": "Ada Example", "Role": "Captain", "Type": "Actor", "PrimaryImageTag": "1"},
              {"Id": "pe-bo", "Name": "Bartholomew Longsurname-Featherstone", "Role": "Second Officer", "Type": "Actor"}]
    overview = "A quiet harbour town wakes to find its lighthouse gone. " * 4
    mv = lambda id, name, year=2001, **kw: item(id, name, "Movie", _parent="lib-movies", ProductionYear=year, RunTimeTicks=5940 * TICKS,
        Genres=["Drama", "Science Fiction", "Mystery"], OfficialRating="PG-13", CommunityRating=7.6, Overview=overview, People=people,
        **{"BackdropImageTags": ["1"], **kw})
    out = [
        mv("mv-night", "Night Train", UserData={"PlaybackPositionTicks": 20 * TICKS, "PlayedPercentage": 48.0, "Played": False, "IsFavorite": False}),
        mv("mv-long", LONG, 2010),
        mv("mv-plain", "Plain Movie", 1999, ImageTags={}, BackdropImageTags=[]),
        mv("mv-seen", "Seen Movie", 1998, UserData={"PlaybackPositionTicks": 0, "Played": True, "IsFavorite": False}),
        item("se-harbor", "Harbor Lights", "Series", _parent="lib-shows", ProductionYear=2015, Overview=overview, People=people,
             BackdropImageTags=["1"], Genres=["Drama"], UserData={"UnplayedItemCount": 5, "Played": False, "IsFavorite": False}),
        item("ar-waters", "The Waters Edge", "MusicArtist", _parent="lib-music"),
        item("al-wide", "Wide Cover", "MusicAlbum", _parent="lib-music", AlbumArtist="The Waters Edge", ProductionYear=2001),
        item("al-tall", "Tall Cover", "MusicAlbum", _parent="lib-music", AlbumArtist="The Waters Edge", ProductionYear=2004),
        item("al-none", "No Cover", "MusicAlbum", _parent="lib-music", AlbumArtist="Someone With a Really Rather Long Name", ImageTags={}),
        item("pl-road", "Road Mix", "Playlist", _parent="lib-playlists"),
        item("bx-night", "Night Collection", "BoxSet", _parent="lib-sets"),
    ]
    out += [mv(f"mv-fill{i:02}", f"Filler Movie {i:02}", 1950 + i, BackdropImageTags=[]) for i in range(1, 71)]
    for s, n in ((1, 3), (2, 2)):
        out.append(item(f"sn-{s}", f"Season {s}", "Season", _parent="se-harbor", SeriesId="se-harbor", IndexNumber=s))
        for e in range(1, n + 1):
            out.append(item(f"ep-{s}{e}", ["Low Tide", "The Longest Episode Name That Anyone Has Ever Written Down", "Fog"][e - 1] if s == 1 else f"Return Part {e}",
                            "Episode", _parent=f"sn-{s}", SeriesId="se-harbor", SeriesName="Harbor Lights", SeasonId=f"sn-{s}", IndexNumber=e,
                            ParentIndexNumber=s, RunTimeTicks=2700 * TICKS, Overview=overview))
    def tr(id, name, al, n, album): return item(id, name, "Audio", _parent=al, AlbumId=al, Album=album, AlbumArtist="The Waters Edge",
        Artists=["The Waters Edge"], IndexNumber=n, RunTimeTicks=60 * TICKS, MediaType="Audio", AlbumPrimaryImageTag="1", ImageTags={})
    out.append(tr("tr-broken", "Broken", "al-wide", 1, "Wide Cover"))
    out += [tr(f"tr-{n:02}", "A Song Title Long Enough to Need Shortening on Any Phone" if n == 2 else f"Tall Track {n}", "al-tall", n, "Tall Cover") for n in range(1, 13)]
    return {i["Id"]: i for i in out}


VIEWS = [("lib-movies", "Movies", "movies"), ("lib-shows", "Shows", "tvshows"), ("lib-music", "Music", "music"), ("lib-playlists", "Playlists", "playlists"),
         ("lib-sets", "Collections", "boxsets"), ("lib-empty", "Home Videos", "homevideos"), ("lib-tv", "Live TV", "livetv")]
CHANNELS = [("2.1", "Channel Two"), ("4.1", "Four News"), ("13.1", "A Channel Name Much Longer Than Most Channel Names Are"), ("20.1", "Movies Twenty")]
FEED = [{"Id": f"feed{i}", "Name": f"Feed Channel {i}"} for i in range(1, 6)]


class Session:
    def __init__(self):
        self.items, self.log, self.lock = content(), [], threading.Lock()
        self.sources, self.maps, self.refresh = [], {}, 0


sessions, slock = {}, threading.Lock()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def reply(self, data=b"", status=200, ctype="application/json", extra=()):
        if not isinstance(data, bytes): data = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", ctype); self.send_header("Content-Length", str(len(data)))
        for k, v in extra: self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD": self.wfile.write(data)

    def media(self, name, ctype):
        data = open(os.path.join(MEDIA, name), "rb").read()
        m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if not m: return self.reply(data, ctype=ctype, extra=[("Accept-Ranges", "bytes")])
        a = int(m[1]); b = min(int(m[2] or len(data) - 1), len(data) - 1)
        self.reply(data[a:b + 1], 206, ctype, [("Accept-Ranges", "bytes"), ("Content-Range", f"bytes {a}-{b}/{len(data)}")])

    def handle_any(self):
        try: self.route()
        except (BrokenPipeError, ConnectionResetError): pass
    do_GET = do_POST = do_DELETE = do_HEAD = handle_any

    def route(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        u = urlsplit(self.path)
        if u.path == "/_report": return self.report(json.loads(raw))
        parts = [unquote(p) for p in u.path.split("/") if p]
        if len(parts) < 3: return self.reply({"ok": True}) if u.path == "/_up" else self.reply(b"Not found", 404)
        flags, p = set(parts[1].split(",")), "/".join(parts[2:])
        q = {k.lower(): v[0] for k, v in parse_qs(u.query).items()}
        with slock: s = sessions.setdefault(parts[0], Session())
        if p == "_log": return self.reply(s.log)
        body = json.loads(raw) if raw[:1] in (b"{", b"[") else {}
        if "slow" in flags and re.search(r"/(PlaybackInfo|stream|master\.m3u8)$", p): time.sleep(6)
        with s.lock:
            if "/Images/" not in p: s.log.append(f"{self.command} {p}" + (f"?{u.query}" if u.query else "") + (f" {json.dumps(body)}" if body and "Name" not in p else ""))
            return self.api(s, flags, p, q, body)

    def api(self, s, flags, p, q, body):
        m = lambda pat: re.fullmatch(pat, p, re.I)
        def page(items):
            a = int(q.get("startindex", 0)); lim = int(q.get("limit", 1000))
            return self.reply({"Items": items[a:a + lim], "TotalRecordCount": len(items), "StartIndex": a})
        every = list(s.items.values())

        if x := m(r"(?:Items|Users)/([^/]+)/Images/(\w+)(?:/\d+)?"): return self.reply(image(x[1], x[2]), ctype="image/png")
        if x := m(r"(Audio|Videos)/[^/]+/stream"): return self.media(*(("track.m4a", "audio/mp4") if x[1].lower() == "audio" else ("clip.mp4", "video/mp4")))
        if m(r"Videos/[^/]+/master\.m3u8"): return self.media("live.m3u8", "application/vnd.apple.mpegurl")
        if x := m(r"Videos/[^/]+/(live\d+\.ts)"): return self.media(x[1], "video/mp2t")
        if p == "System/Info/Public": return self.reply({"ServerName": "Eval Server", "Version": "10.11.0", "Id": "eval", "ProductName": "Jellyfin Server"})
        if p == "Users/Public": return self.reply([{"Id": "us-sam", "Name": "sam", "PrimaryImageTag": "1"}, {"Id": "us-kid", "Name": "kid"}])
        if p == "Users/AuthenticateByName":
            if body.get("Pw") == "wrong": return self.reply(b"Invalid username or password", 401)
            return self.reply({"User": {"Id": "us-sam", "Name": body.get("Username"), "PrimaryImageTag": "1"}, "AccessToken": "eval-token", "ServerId": "eval"})
        if p == "UserViews":
            return self.reply({"Items": [{"Id": i, "Name": n, "Type": "CollectionFolder", "CollectionType": c} for i, n, c in VIEWS], "TotalRecordCount": len(VIEWS)})

        if "failhome" in flags and (p in ("UserItems/Resume", "Shows/NextUp", "Items/Latest", "Items")): return self.reply(b"Server is having a bad day", 500)
        if p == "UserItems/Resume": return page([i for i in every if i["UserData"].get("PlaybackPositionTicks")])
        if p == "Shows/NextUp": return page([s.items["ep-12"]])
        if p == "Items/Latest": return self.reply([i for i in every if i["_parent"] == q.get("parentid")][:12])
        if p == "Items": return page(self.query(s, q))
        if x := m(r"Items/([^/]+)/Similar"): return page([i for i in every if i["Type"] == "Movie" and i["Id"] != x[1]][:6])
        if x := m(r"Items/([^/]+)/PlaybackInfo"):
            if "failplay" in flags: return self.reply(b"No compatible stream", 500)
            src = {"Id": x[1], "Container": "mp4", "SupportsDirectPlay": True, "SupportsDirectStream": True, "MediaStreams": []}
            if x[1].startswith("ch-"):
                src = {"Id": x[1], "SupportsDirectPlay": False, "SupportsDirectStream": False, "SupportsTranscoding": True, "IsInfiniteStream": True,
                       "LiveStreamId": "live-" + x[1], "TranscodingUrl": f"/Videos/{x[1]}/master.m3u8?x=1"}
            return self.reply({"MediaSources": [src], "PlaySessionId": "ps-" + x[1]})
        if x := m(r"Items/([^/]+)"): return self.reply(s.items[x[1]]) if x[1] in s.items else self.reply(b"Item not found", 404)
        if m(r"Shows/[^/]+/Seasons"): return page([i for i in every if i["Type"] == "Season"])
        if m(r"Shows/[^/]+/Episodes"):
            eps = [i for i in every if i["Type"] == "Episode" and i["_parent"] == q.get("seasonid", i["_parent"])]
            ids = [i["Id"] for i in eps]
            return page(eps[ids.index(q["startitemid"]):] if q.get("startitemid") in ids else eps)
        if p == "Persons": return page([{"Id": "pe-ada", "Name": "Ada Example", "Type": "Person", "ImageTags": {"Primary": "1"}}] if q.get("searchterm", "").lower() in "ada example" else [])
        if x := m(r"User(Favorite|Played)Items/([^/]+)"):
            on = self.command == "POST"
            i = s.items.get(x[2])
            if i: i["UserData"]["IsFavorite" if x[1].lower() == "favorite" else "Played"] = on
            if i and x[1].lower() == "played": i["UserData"].update(PlaybackPositionTicks=0, PlayedPercentage=0)
            if x[2].startswith("ch-"): s.maps[x[2]] = on
            return self.reply({})

        if p == "LiveTv/Info": return self.reply({"IsEnabled": True, "Services": []})
        if p == "LiveTv/Channels":
            now = datetime.datetime.now(datetime.timezone.utc)
            iso = lambda mins: (now + datetime.timedelta(minutes=mins)).strftime("%Y-%m-%dT%H:%M:%S.0000000Z")
            out = []
            for i, (num, name) in enumerate(CHANNELS if "nochannels" not in flags else []):
                c = {"Id": f"ch-{i}", "Name": name, "Type": "TvChannel", "ChannelNumber": num, "ImageTags": {}, "UserData": {"IsFavorite": s.maps.get(f"ch-{i}", False)}}
                if "noguide" not in flags: c["CurrentProgram"] = {"Id": f"pr-{i}", "Name": ["Morning Show", "Evening News", LONG, "Late Film"][i], "StartDate": iso(-20), "EndDate": iso(40)}
                out.append(c)
            return page(out)
        if p == "Users/Me": return self.reply({"Policy": {"IsAdministrator": "viewer" not in flags}})
        if p == "System/Configuration/livetv": return self.reply({"ListingProviders": s.sources})
        if p == "LiveTv/ListingProviders":
            s.refresh = 2
            if self.command == "DELETE": s.sources = [x for x in s.sources if x["Id"] != q.get("id")]; return self.reply({})
            src = {"Id": f"src{len(s.log)}", "Type": "xmltv", "Path": body["Path"]}; s.sources.append(src); return self.reply(src)
        if p == "LiveTv/ChannelMappingOptions":
            src = next((x for x in s.sources if x["Id"] == q.get("providerid")), None)
            if not src or "bad" in src["Path"]: return self.reply(b"Cannot load feed", 500)
            names = {f["Id"]: f["Name"] for f in FEED}
            pair = lambda i: s.maps.get(f"map{i}", "feed1" if i == 0 else None)
            return self.reply({"TunerChannels": [{"Id": f"map{i}", "Name": n, "ProviderChannelId": pair(i), "ProviderChannelName": names.get(pair(i))} for i, (_, n) in enumerate(CHANNELS)], "ProviderChannels": FEED})
        if p == "LiveTv/ChannelMappings": s.maps[body["TunerChannelId"]] = body["ProviderChannelId"]; s.refresh = 2; return self.reply({})
        if p == "ScheduledTasks":
            s.refresh -= s.refresh > 0
            return self.reply([{"Id": "t1", "Key": "RefreshGuide", "State": "Running" if s.refresh else "Idle", "CurrentProgressPercentage": 50, "LastExecutionResult": {"EndTimeUtc": str(len(s.log)), "Status": "Completed"}}])
        if m(r"(Sessions|ScheduledTasks|LiveStreams|Videos/ActiveEncodings).*"): return self.reply({})
        s.log.append(f"UNHANDLED {self.command} {p}")
        self.reply(b"Not found", 404)

    def query(self, s, q):
        out = [i for i in s.items.values() if i["Type"] in q["includeitemtypes"].split(",")] if "includeitemtypes" in q else list(s.items.values())
        if parent := q.get("parentid"):
            if parent == "pl-road": return [s.items[k] for k in ("tr-02", "tr-broken", "tr-10")]
            if parent == "bx-night": return [s.items[k] for k in ("mv-night", "mv-long")]
            kids = lambda i: i["_parent"] == parent or s.items.get(i["_parent"], {}).get("_parent") == parent
            out = [i for i in out if kids(i)]
        if "searchterm" in q: out = [i for i in out if q["searchterm"].lower() in i["Name"].lower()]
        if "personids" in q: out = [i for i in out if any(x["Id"] == q["personids"] for x in i.get("People", []))]
        f = q.get("filters", "")
        if "IsFavorite" in f: out = [i for i in out if i["UserData"].get("IsFavorite")]
        if "IsUnplayed" in f: out = [i for i in out if not i["UserData"].get("Played")]
        if q.get("imagetypes") == "Backdrop": return [i for i in out if i["BackdropImageTags"]]   # fixed order, not random
        if q.get("sortby") == "SortName": out.sort(key=lambda i: i["Name"], reverse=q.get("sortorder") == "Descending")
        return out

    def report(self, r):
        name = re.sub(r"[^\w-]+", "-", f"{r['config']}--{r['screen']}")
        if shot := r.pop("png", None): open(os.path.join(OUT, name + ".jpg"), "wb").write(base64.b64decode(shot))
        r["image"] = name + ".jpg"
        json.dump(r, open(os.path.join(OUT, name + ".json"), "w"), indent=1)
        self.reply({})


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
