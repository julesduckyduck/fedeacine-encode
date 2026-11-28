#!/bin/bash
# Codifica un master a HLS cifrado (AES-128, 720p) y lo sube a R2.
# El master se lee directo desde R2 (no cabe en el disco del runner).
set -euo pipefail

[[ "$SLUG" =~ ^[a-z0-9-]+$ ]] || { echo "slug inválido"; exit 1; }

export AWS_ACCESS_KEY_ID="$R2_ACCESS_KEY_ID"
export AWS_SECRET_ACCESS_KEY="$R2_SECRET_ACCESS_KEY"
export AWS_DEFAULT_REGION=auto
export AWS_REQUEST_CHECKSUM_CALCULATION=when_required
export AWS_RESPONSE_CHECKSUM_VALIDATION=when_required
EP="https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com"

SRC="$(aws s3 presign "s3://$R2_MASTERS_BUCKET/$SOURCE" --endpoint-url "$EP" --expires-in 21600)"
echo "::add-mask::$SRC"

# Clave de esta película: 16 bytes de HMAC-SHA256(maestra, "slug:1").
# Debe coincidir con la función SQL video_key.
mkdir -p out
printf '%s' "$SLUG:1" | openssl dgst -sha256 -hmac "$VIDEO_MASTER_KEY" -binary | head -c 16 > key.bin
printf 'fedeacine-key://%s\nkey.bin\n' "$SLUG" > keyinfo.txt

START=$(date +%s)
ffmpeg -nostdin -hide_banner -loglevel warning -stats -i "$SRC" \
  -map 0:v:0 -map '0:a:0?' \
  -vf "scale=-2:'min(720,ih)',format=yuv420p" \
  -c:v libx264 -preset veryfast -crf 22 -profile:v high -sc_threshold 0 \
  -force_key_frames "expr:gte(t,n_forced*6)" \
  -c:a aac -b:a 128k -ac 2 \
  -f hls -hls_time 6 -hls_playlist_type vod -hls_flags independent_segments \
  -hls_segment_filename "out/seg_%05d.ts" \
  -hls_key_info_file keyinfo.txt out/index.m3u8
echo "codificación: $(( $(date +%s) - START )) s · salida: $(du -sh out | cut -f1)"

aws s3 sync out "s3://$R2_BUCKET/video/$SLUG/" --endpoint-url "$EP" --delete --only-show-errors
echo "listo: video/$SLUG/index.m3u8"
