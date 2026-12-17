#!/usr/bin/env bash
# Sets up the Edgegap side of the GodotSteam Server sample through the Edgegap API:
#   registry (idempotent) -> short-lived credentials -> docker push -> app (idempotent) -> app version.
# Reads EDGEGAP_API_TOKEN (keep the "token " prefix). Prints the application and version at the end.
#
# Usage: ./scripts/edgegap-setup.sh            (builds ./Dockerfile from build/, pushes, creates the version)
# Export the server first: godot --headless --export-release "Edgegap Linux Server"
#   IMAGE              use this local image instead of building ./Dockerfile
#   EDGEGAP_APP        application name (default: godotsteam-server)
#   EDGEGAP_VERSION    version name and image tag (default: UTC timestamp YYYYMMDD-HHMM)
set -euo pipefail
cd "$(dirname "$0")/.."

: "${EDGEGAP_API_TOKEN:?Set EDGEGAP_API_TOKEN (the value starts with 'token ')}"
API="${EDGEGAP_API_URL:-https://api.edgegap.com}"
APP="${EDGEGAP_APP:-godotsteam-server}"
VERSION="${EDGEGAP_VERSION:-$(date -u +%Y%m%d-%H%M)}"
IMAGE="${IMAGE:-}"
ICON="iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

api() { # method path [body]
  local m="$1" p="$2" b="${3:-}"
  if [ -n "$b" ]; then
    curl -sS -X "$m" "$API$p" -H "Authorization: $EDGEGAP_API_TOKEN" -H "Content-Type: application/json" -d "$b" -w '\n%{http_code}'
  else
    curl -sS -X "$m" "$API$p" -H "Authorization: $EDGEGAP_API_TOKEN" -w '\n%{http_code}'
  fi
}
field() { sed -n "s/.*\"$1\" *: *\"\([^\"]*\)\".*/\1/p" | head -n1; }

# 1. Registry (POST is idempotent, no body)
out=$(api POST /v3/container-registry); code=${out##*$'\n'}; body=${out%$'\n'*}
[[ "$code" == 2* ]] || { echo "Registry failed: HTTP $code $body" >&2; exit 1; }
REG_HOST=$(echo "$body" | field registry_host); REG_PROJECT=$(echo "$body" | field project)
echo "Registry: $REG_HOST/$REG_PROJECT"

# 2. App (409 = already exists)
out=$(api POST /v1/app "{\"name\":\"$APP\",\"is_active\":true,\"image\":\"$ICON\"}"); code=${out##*$'\n'}
[[ "$code" == 2* || "$code" == 409 ]] || { echo "App failed: HTTP $code ${out%$'\n'*}" >&2; exit 1; }
echo "App: $APP"

# 3. Build the game server image
if [ -z "$IMAGE" ]; then
  IMAGE="godotsteam-server:$VERSION"
  [ -f build/edgegap-linux-server.x86_64 ] || { echo "Export the server first: godot --headless --export-release \"Edgegap Linux Server\"" >&2; exit 1; }
  docker build --platform linux/amd64 -t "$IMAGE" .
fi

# 4. Short-lived credentials, deleted when the script exits
out=$(api POST /v3/container-registry/short-lived-credentials '{"label":"godotsteam-setup"}'); code=${out##*$'\n'}; body=${out%$'\n'*}
[[ "$code" == 2* ]] || { echo "Credentials failed: HTTP $code" >&2; exit 1; }
CRED_ID=$(echo "$body" | field id); CRED_USER=$(echo "$body" | field username); CRED_SECRET=$(echo "$body" | field secret)
cleanup() { api DELETE "/v3/container-registry/short-lived-credentials/$CRED_ID" >/dev/null || true; docker logout "$REG_HOST" >/dev/null 2>&1 || true; }
trap cleanup EXIT

# 5. Login + push (a fresh credential can be refused on the first try, so retry)
REMOTE="$REG_HOST/$REG_PROJECT/$APP:$VERSION"
docker tag "$IMAGE" "$REMOTE"
for i in 1 2 3 4; do
  if echo "$CRED_SECRET" | docker login "$REG_HOST" --username "$CRED_USER" --password-stdin >/dev/null && docker push "$REMOTE"; then ok=1; break; fi
  echo "Push attempt $i failed, retrying..." >&2; sleep 5
done
[ "${ok:-}" = 1 ] || { echo "Push failed" >&2; exit 1; }

# 6. App version: 0.5 vCPU, 512 MB, UDP 7777 gameport + UDP 27015 queryport, 30 minutes max
out=$(api POST "/v1/app/$APP/version" "{\"name\":\"$VERSION\",\"is_active\":true,\"docker_repository\":\"$REG_HOST\",\"registry_profile\":\"Edgegap\",\"docker_image\":\"$REG_PROJECT/$APP\",\"docker_tag\":\"$VERSION\",\"req_cpu\":512,\"req_memory\":512,\"req_video\":0,\"max_duration\":30,\"ports\":[{\"port\":7777,\"protocol\":\"UDP\",\"to_check\":false,\"tls_upgrade\":false,\"name\":\"gameport\"},{\"port\":27015,\"protocol\":\"UDP\",\"to_check\":false,\"tls_upgrade\":false,\"name\":\"queryport\"}]}"); code=${out##*$'\n'}
[[ "$code" == 2* ]] || { echo "Version failed: HTTP $code ${out%$'\n'*}" >&2; exit 1; }
echo "Version: $VERSION"

cat <<OUT

Deploy it:  application "$APP", version "$VERSION" (POST /v1/deploy), then connect a client to the host and the external gameport.
OUT
