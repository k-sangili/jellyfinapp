#!/bin/sh
# Downloads TV listings for your HDHomeRun as an XMLTV file that Jellyfin can import.
# The tuner's access code (DeviceAuth) expires within a day, so it is read afresh on every run.
# A failed run leaves the previous guide file untouched.
#
# Usage: update_guide.sh [--delay SECONDS] OUTPUT.xml [TUNER ...]
#   TUNER    IP address or name of each tuner (default: hdhomerun.local)
#   --delay  wait a random time up to SECONDS first; SiliconDust asks that scheduled
#            downloads don't run at the same time every day
#
# cron, daily between 3 and 7 am:
#   0 3 * * * /path/to/update_guide.sh --delay 14400 /path/to/guide.xml 192.168.1.50
#
# Needs only a POSIX shell and curl. API: https://info.hdhomerun.com/info/dvr:xmltv
set -eu

api=${HDHOMERUN_API:-https://api.hdhomerun.com/api/xmltv}
fail() { echo "update_guide: $*" >&2; exit 1; }
usage() { fail "usage: update_guide.sh [--delay SECONDS] OUTPUT.xml [TUNER ...]"; }

delay=0
if [ "${1:-}" = --delay ]; then
    delay=${2:-}
    case $delay in ''|*[!0-9]*) usage ;; esac
    shift 2
fi
[ $# -ge 1 ] || usage
case $1 in -*|'') usage ;; esac
out=$1; shift
[ $# -gt 0 ] || set -- hdhomerun.local

command -v curl >/dev/null || fail "curl is not installed"
dir=$(dirname "$out")
[ -d "$dir" ] && [ -w "$dir" ] || fail "can't write to folder $dir"

if [ "$delay" -gt 0 ]; then
    sleep "$(awk -v max="$delay" -v pid=$$ 'BEGIN { srand(); srand(srand() + pid); print int(rand() * max) }')"
fi

# Several tuners: the API wants their codes joined together.
auth=
for tuner; do
    info=$(curl -fsS --max-time 15 "http://$tuner/discover.json") || fail "can't reach the tuner at $tuner"
    code=$(printf '%s' "$info" | sed -n 's/.*"DeviceAuth"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
    [ -n "$code" ] || fail "the tuner at $tuner gave no access code; check its internet connection and firmware"
    auth=$auth$code
done

# Same folder as the output, so the final move is atomic.
tmp=$(mktemp "$dir/.guide.XXXXXX")
trap 'rm -f "$tmp"' EXIT
trap 'exit 1' HUP INT TERM

# The code goes in through stdin, so it never shows up in the process list.
printf 'data-urlencode = "DeviceAuth=%s"\n' "$auth" |
    curl -fsS --compressed --get --max-time 600 --retry 2 -K - -o "$tmp" "$api" ||
    fail "the guide download failed; keeping the previous file"

# Accept only a complete XMLTV file with listings in it.
head -c 2000 "$tmp" | grep -q '<tv' && tail -c 200 "$tmp" | grep -q '</tv>' && grep -q '<programme' "$tmp" ||
    fail "the download isn't a complete TV guide; keeping the previous file"

# Jellyfin often runs as another user. NAS folders with ACLs can refuse chmod; the ACL decides there.
chmod 644 "$tmp" 2>/dev/null || echo "update_guide: couldn't set permissions; make sure Jellyfin can read $out" >&2
mv -f "$tmp" "$out"
echo "update_guide: saved $(grep -o '<channel ' "$out" | wc -l | tr -d ' ') channels, $(grep -o '<programme ' "$out" | wc -l | tr -d ' ') programmes to $out"
