#!/bin/sh
# Builds the Mac app and the web app into release/. Installs and deploys nothing.
set -eu
cd "$(dirname "$0")"
mkdir -p release

app='build/macos/Build/Products/Release/Halo Sync.app'
# Rebuilding over an old copy can leave its signature invalid.
rm -rf "$app"
flutter build macos --release --dart-define=AI_BACKEND_URL=http://127.0.0.1:18080
codesign --verify --deep --strict "$app"
rm -f release/Halo-Mac.zip
ditto -c -k --keepParent "$app" release/Halo-Mac.zip

if command -v npm >/dev/null; then
  (cd web && npm ci --ignore-scripts && npm run build)
  tar -czf release/Halo-Web.tar.gz -C web dist deploy compose.yaml .dockerignore
else
  echo 'Skipped the web app: Node.js is not installed.'
fi
ls -lh release
