#!/usr/bin/env bash
set -euo pipefail

name="com.knk1313.password_manager"
extension_id="jeglfkeklchemchhlahikbboeepknefa"
repo="$(cd "$(dirname "$0")/.." && pwd)"

pm_path="${1:-}"
if [ -z "$pm_path" ]; then
  if [ -x "$repo/dist/pm" ]; then
    pm_path="$repo/dist/pm"
  else
    pm_path="$(command -v pm || true)"
  fi
fi
if [ -z "$pm_path" ] || [ ! -x "$pm_path" ]; then
  echo "pm が見つからない。scripts/build-app.sh で作るか、pm のパスを引数で渡す" >&2
  exit 1
fi
pm_path="$(cd "$(dirname "$pm_path")" && pwd)/$(basename "$pm_path")"

case "$(uname -s)" in
  Darwin) dir="$HOME/Library/Application Support/Google/Chrome/NativeMessagingHosts" ;;
  *) dir="${XDG_CONFIG_HOME:-$HOME/.config}/google-chrome/NativeMessagingHosts" ;;
esac
if [ -n "${PM_CHROME_HOST_DIR:-}" ]; then
  dir="$PM_CHROME_HOST_DIR"
fi

escaped="$(printf '%s' "$pm_path" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
mkdir -p "$dir"
cat > "$dir/$name.json" <<JSON
{
  "name": "$name",
  "description": "Password Manager",
  "path": "$escaped",
  "type": "stdio",
  "allowed_origins": ["chrome-extension://$extension_id/"]
}
JSON
chmod 644 "$dir/$name.json"
echo "$dir/$name.json を書いた（pm: $pm_path）"
