#!/bin/bash
# Runs the iPhone UI eval against a pretend Jellyfin server and writes build/ui-eval/report.html.
#   scripts/ui_eval.sh                       everything
#   scripts/ui_eval.sh MusicTests            one class; or MusicTests/testQueue for one test
# EVAL_DEVICE picks the simulator (default "Lumijelly 15 Pro"); EVAL_WORKERS how many run at once (default 1; more needs over 8 GB of memory).
# Needs Xcode, ffmpeg and python3.
set -uo pipefail
cd "$(dirname "$0")/.."
DEVICE="${EVAL_DEVICE:-Lumijelly 15 Pro}"; WORKERS="${EVAL_WORKERS:-1}"; PORT=8899
OUT=build/ui-eval; MEDIA=$OUT/media
mkdir -p "$MEDIA"; rm -rf "$OUT/screens" "$OUT/result.xcresult"; mkdir -p "$OUT/screens"

if [ ! -f "$MEDIA/live.m3u8" ]; then
  ff() { ffmpeg -v error -y "$@"; }
  ff -f lavfi -i testsrc2=s=640x360:r=24:d=60 -f lavfi -i sine=f=330:d=60 -c:v libx264 -preset veryfast -b:v 300k -pix_fmt yuv420p -c:a aac -movflags +faststart "$MEDIA/clip.mp4" &&
  ff -f lavfi -i sine=f=220:d=60 -c:a aac -b:a 64k -movflags +faststart "$MEDIA/track.m4a" &&
  ff -i "$MEDIA/clip.mp4" -c:v libx264 -g 48 -c:a aac -f hls -hls_time 2 -hls_list_size 0 -hls_segment_filename "$MEDIA/live%d.ts" "$MEDIA/live.m3u8" || exit 1
fi

python3 evals/ios/mock_server.py $PORT "$MEDIA" "$OUT/screens" & SERVER=$!
trap 'kill $SERVER 2>/dev/null' EXIT
for _ in 1 2 3 4 5 6 7 8 9 10; do curl -sf "http://127.0.0.1:$PORT/_up" >/dev/null && break; sleep 0.3; done
kill -0 $SERVER 2>/dev/null || { echo "The pretend server didn't start (is port $PORT in use?)"; exit 1; }

START=$(date "+%Y-%m-%d %H:%M:%S")
PARALLEL=YES; [ "$WORKERS" = 1 ] && PARALLEL=NO   # one at a time skips cloning the simulator
ONLY=(); for t in "$@"; do ONLY+=("-only-testing:JellyfinPhoneUITests/$t"); done
caffeinate -i xcodebuild test -project Jellyfin.xcodeproj -scheme LumijellyEval -destination "platform=iOS Simulator,name=$DEVICE" \
  -derivedDataPath "$OUT/dd" -resultBundlePath "$OUT/result.xcresult" -collect-test-diagnostics never -retry-tests-on-failure -test-iterations 2 \
  -parallel-testing-enabled $PARALLEL -parallel-testing-worker-count "$WORKERS" ${ONLY[@]+"${ONLY[@]}"} >"$OUT/log.txt" 2>&1
CODE=$?
python3 evals/ios/report.py "$OUT" || CODE=1
if grep -q "LockScreenTests" "$OUT/log.txt"; then
  xcrun simctl boot "$DEVICE" 2>/dev/null
  xcrun simctl spawn "$DEVICE" log show --start "$START" --style compact --predicate 'process == "mediaremoted" AND (eventMessage CONTAINS "setting supportedCommands" OR eventMessage CONTAINS "setting nowPlayingItem from")' 2>/dev/null |
    python3 evals/ios/lockscreen.py || CODE=1
fi
exit $CODE
