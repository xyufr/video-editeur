#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/dist/VideoEditeur.app/Contents/MacOS/VideoEditeur"
if [ ! -x "$APP" ]; then ./scripts/build-app.sh; fi
CHECK_DIR="$(mktemp -d /tmp/video-editeur-smoke.XXXXXX)"
ffmpeg -hide_banner -loglevel error -y -f lavfi -i testsrc2=size=640x360:rate=24:duration=3 -f lavfi -i sine=frequency=440:duration=3 -c:v libx264 -pix_fmt yuv420p -c:a aac "$CHECK_DIR/横屏 sample.mp4"
ffmpeg -hide_banner -loglevel error -y -f lavfi -i testsrc2=size=360x640:rate=30:duration=3 -c:v libx264 -pix_fmt yuv420p "$CHECK_DIR/portrait.mp4"
ffmpeg -hide_banner -loglevel error -y -display_rotation 90 -i "$CHECK_DIR/横屏 sample.mp4" -c copy "$CHECK_DIR/rotated.mp4"
"$APP" --smoke-export "$CHECK_DIR/横屏 sample.mp4" "$CHECK_DIR/landscape-out.mp4"
"$APP" --smoke-export "$CHECK_DIR/portrait.mp4" "$CHECK_DIR/portrait-out.mp4"
"$APP" --smoke-export "$CHECK_DIR/rotated.mp4" "$CHECK_DIR/rotated-out.mp4"
ffmpeg -hide_banner -loglevel error -y -f lavfi -i color=c=orange:size=600x900 -frames:v 1 "$CHECK_DIR/cover.png"
"$APP" --smoke-cover "$CHECK_DIR/横屏 sample.mp4" "$CHECK_DIR/cover-out.mp4"
"$APP" --smoke-cover "$CHECK_DIR/横屏 sample.mp4" "$CHECK_DIR/cover-image-out.mp4" "$CHECK_DIR/cover.png"
"$APP" --replace-cover "$CHECK_DIR/横屏 sample.mp4" "$CHECK_DIR/cover-only.mp4" "$CHECK_DIR/cover.png" --keep-video
"$APP" --replace-cover "$CHECK_DIR/横屏 sample.mp4" "$CHECK_DIR/cover-photo.mp4" "$CHECK_DIR/cover.png"
same() { [ "$(ffmpeg -loglevel error -i "$CHECK_DIR/横屏 sample.mp4" -map 0:$2 -c copy -f md5 -)" = "$(ffmpeg -loglevel error -i "$1" -map 0:$2 -c copy -f md5 -)" ]; }
same "$CHECK_DIR/cover-only.mp4" v:0 && same "$CHECK_DIR/cover-only.mp4" a:0 || { echo "keep-video rewrite changed a stream"; exit 1; }
same "$CHECK_DIR/cover-photo.mp4" a:0 || { echo "cover photo changed the audio"; exit 1; }
! same "$CHECK_DIR/cover-photo.mp4" v:0 || { echo "cover photo kept the old picture"; exit 1; }
# Middle of the 640×360 picture is the orange cover (the 600×900 image is fitted with black bars at the sides).
python3 - "$CHECK_DIR/cover-photo.mp4" <<'PY'
import subprocess, sys
rgb=subprocess.check_output(['ffmpeg','-loglevel','error','-ss','2','-i',sys.argv[1],'-map','0:v:0','-frames:v','1','-vf','crop=2:2:320:180','-f','rawvideo','-pix_fmt','rgb24','-'])
assert rgb[0]>200 and 120<rgb[1]<200 and rgb[2]<60, list(rgb)
rgb=subprocess.check_output(['ffmpeg','-loglevel','error','-ss','2','-i',sys.argv[1],'-map','0:v:0','-frames:v','1','-vf','crop=2:2:4:180','-f','rawvideo','-pix_fmt','rgb24','-'])
assert max(rgb)<30, list(rgb)
PY
echo 'PASS cover photo replaces the picture, keeps audio packets; keep-video rewrite keeps both'
"$APP" --smoke-export-srt "$CHECK_DIR/横屏 sample.mp4" "$CHECK_DIR/srt-out.mp4"
"$APP" --smoke-services "$CHECK_DIR/横屏 sample.mp4" "$CHECK_DIR/services"
python3 - "$CHECK_DIR" <<'PY'
import json, subprocess, sys
from pathlib import Path
for name,width,height,audio in [('landscape',640,360,True),('portrait',360,640,False),('rotated',360,640,True)]:
    path=Path(sys.argv[1])/(name+'-out.mp4')
    data=json.loads(subprocess.check_output(['ffprobe','-v','error','-show_streams','-of','json',str(path)]))
    streams=data['streams']; video=next(x for x in streams if x['codec_type']=='video')
    assert (video['width'],video['height'],video['codec_name'])==(width,height,'h264'),video
    assert abs(float(video['duration'])-3)<0.05,video
    tracks=[x for x in streams if x['codec_type']=='audio']
    assert bool(tracks)==audio
    if audio: assert tracks[0]['codec_name']=='aac'
    print('PASS',name,'codec, dimensions, duration, audio')
print('Artifacts:',sys.argv[1])
PY
