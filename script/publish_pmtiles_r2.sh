#!/usr/bin/env bash
set -euo pipefail

# Sube el archivo amba.pmtiles al bucket público de Cloudflare R2 y configura CORS
# para solicitudes HTTP Range de MapLibre GL JS + PMTiles.
#
# Uso:
#   ./script/publish_pmtiles_r2.sh                  # extrae AMBA desde Protomaps y sube a R2
#   ./script/publish_pmtiles_r2.sh /ruta/amba.pmtiles  # sube un .pmtiles local ya generado
#
# Variables de entorno requeridas (pueden estar en .env):
#   R2_TILES_ACCESS_KEY_ID, R2_TILES_SECRET_ACCESS_KEY, R2_TILES_ENDPOINT
# Opcionales:
#   R2_TILES_BUCKET (default: rutahoy-tiles)
#   R2_TILES_KEY    (default: amba.pmtiles)
#   AMBA_BBOX       (default: -59.15,-35.10,-57.80,-34.15)
#   AMBA_MAXZOOM    (default: 15)

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [ -f "$ROOT_DIR/.env" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    [[ -z "$line" || "$line" =~ ^[[:space:]]*# ]] && continue
    if [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
      key="${BASH_REMATCH[1]}"
      val="${BASH_REMATCH[2]}"
      val="${val%\"}"
      val="${val#\"}"
      val="${val%\'}"
      val="${val#\'}"
      if [ -z "${!key+x}" ]; then
        export "$key=$val"
      fi
    fi
  done < "$ROOT_DIR/.env"
fi

: "${R2_TILES_ACCESS_KEY_ID:?Falta R2_TILES_ACCESS_KEY_ID en .env o entorno}"
: "${R2_TILES_SECRET_ACCESS_KEY:?Falta R2_TILES_SECRET_ACCESS_KEY en .env o entorno}"
: "${R2_TILES_ENDPOINT:?Falta R2_TILES_ENDPOINT en .env o entorno}"

BUCKET="${R2_TILES_BUCKET:-rutahoy-tiles}"
KEY="${R2_TILES_KEY:-amba.pmtiles}"
BBOX="${AMBA_BBOX:--59.15,-35.10,-57.80,-34.15}"
MAXZOOM="${AMBA_MAXZOOM:-15}"

export AWS_ACCESS_KEY_ID="$R2_TILES_ACCESS_KEY_ID"
export AWS_SECRET_ACCESS_KEY="$R2_TILES_SECRET_ACCESS_KEY"
export AWS_DEFAULT_REGION="auto"

command -v aws >/dev/null 2>&1 || { echo "Error: se requiere AWS CLI ('aws') instalado." >&2; exit 1; }

if ! aws s3api head-bucket --endpoint-url "$R2_TILES_ENDPOINT" --bucket "$BUCKET" 2>/dev/null; then
  echo "Creando bucket R2 '$BUCKET'..."
  aws s3api create-bucket --endpoint-url "$R2_TILES_ENDPOINT" --bucket "$BUCKET"
fi

echo "Configurando CORS (GET/HEAD + Range) en '$BUCKET'..."
aws s3api put-bucket-cors \
  --endpoint-url "$R2_TILES_ENDPOINT" \
  --bucket "$BUCKET" \
  --cors-configuration '{
    "CORSRules": [
      {
        "AllowedOrigins": ["*"],
        "AllowedMethods": ["GET", "HEAD"],
        "AllowedHeaders": ["*"],
        "ExposeHeaders": ["ETag", "Content-Range", "Content-Length", "Accept-Ranges"],
        "MaxAgeSeconds": 86400
      }
    ]
  }'

INPUT_FILE="${1:-}"
TMP_DIR=""
cleanup() {
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
}
trap cleanup EXIT

if [ -z "$INPUT_FILE" ]; then
  command -v pmtiles >/dev/null 2>&1 || {
    echo "Error: pasá la ruta a un .pmtiles local o instalá el CLI 'pmtiles' (https://github.com/protomaps/go-pmtiles/releases)." >&2
    exit 1
  }
  TMP_DIR="$(mktemp -d)"
  INPUT_FILE="$TMP_DIR/amba.pmtiles"
  LATEST_KEY="$(curl -fsSL https://build-metadata.protomaps.dev/builds.json | grep -oE '"key":"[0-9]+\.pmtiles"' | tail -n 1 | cut -d'"' -f4)"
  SOURCE_URL="https://build.protomaps.com/${LATEST_KEY}"
  echo "Extrayendo AMBA (${BBOX}, maxzoom ${MAXZOOM}) desde ${SOURCE_URL}..."
  pmtiles extract "$SOURCE_URL" "$INPUT_FILE" --bbox="$BBOX" --maxzoom="$MAXZOOM"
fi

[ -f "$INPUT_FILE" ] || { echo "Error: archivo no encontrado: $INPUT_FILE" >&2; exit 1; }

echo "Subiendo $(du -h "$INPUT_FILE" | cut -f1) a s3://${BUCKET}/${KEY}..."
aws s3 cp "$INPUT_FILE" "s3://${BUCKET}/${KEY}" \
  --endpoint-url "$R2_TILES_ENDPOINT" \
  --content-type "application/vnd.pmtiles" \
  --cache-control "public, max-age=86400"

echo
echo "Listo. Archivo alojado en R2: s3://${BUCKET}/${KEY}"
echo "Si todavía no habilitaste la URL pública r2.dev del bucket '${BUCKET}':"
echo "  1. Cloudflare Dashboard -> R2 -> ${BUCKET} -> Settings -> Public Development URL -> Enable"
echo "  2. Copiá la URL pública https://pub-<id>.r2.dev y configurá en .env:"
echo "     PMTILES_URL=https://pub-<id>.r2.dev/${KEY}"
