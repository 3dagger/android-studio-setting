#!/usr/bin/env bash
# 지금 쓰는 Android Studio 설정 중 files.txt 에 적힌 것만 config/ 로 내보냅니다.
# 사용: ./export.sh [설정 폴더]   (생략하면 가장 최신 AndroidStudio* 폴더)
set -euo pipefail
cd "$(dirname "$0")"
source ./common.sh

usage_error() {
  echo "$1" >&2
  echo "사용: ./export.sh [설정 폴더]   (옵션이 없습니다. 내보낸 결과는 git diff 로 봅니다)" >&2
  exit 2
}

# 옵션을 붙이면(--dry-run 등) 그것을 설정 폴더로 알고 config/ 를 비워 버리지 않고 멈춥니다.
[ $# -le 1 ] || usage_error "설정 폴더는 하나만 줍니다: $*"
case "${1:-}" in -*) usage_error "알 수 없는 옵션입니다: $1" ;; esac

find_sync_mark

# 이 기기 IDE 에 아직 넣지 않은 변경(다른 기기에서 받은 것)이 config/ 에 있으면, 내보내기가 그것을 되돌립니다.
if [ "$(cat "$SYNC_MARK" 2> /dev/null)" != "$(config_digest)" ]; then
  echo "config/ 가 이 기기에서 마지막으로 맞춘 뒤 바뀌었습니다(다른 기기의 변경을 받았거나 이 기기에서 처음 씁니다)." >&2
  echo "./import.sh --dry-run 으로 차이를 보고 ./import.sh 로 넣은 뒤 내보내세요." >&2
  exit 1
fi

src="${1:-$(latest_config_dir)}"
[ -d "$src" ] || usage_error "설정 폴더가 없습니다: $src"
echo "내보내는 곳: $src"

# 지운 설정도 반영되도록 매번 새로 담습니다.
rm -rf config
mkdir -p config
while IFS= read -r path; do
  if [ ! -e "$src/$path" ]; then
    echo "  없음(건너뜀): $path"
    continue
  fi
  mkdir -p "config/$(dirname "$path")"
  cp -R "$src/$path" "config/$path"
done < <(manifest)

if [ -f "$src/studio.vmoptions" ]; then
  grep -v "$TOOLBOX_LINE" "$src/studio.vmoptions" > config/studio.vmoptions || true
fi
find config -name .DS_Store -delete

{
  echo "# export.sh 가 만듭니다. 새 기기에서는 Settings > Plugins > Marketplace 에서 ID 로 찾아 설치합니다."
  list_plugins "$src/plugins"
} > plugins.txt
mark_synced

if found=$(scan_secrets); then
  echo
  echo "⚠ 공개 저장소에 올리면 안 될 수 있는 줄입니다. 커밋 전에 확인하세요:"
  while IFS= read -r line; do echo "  $line"; done <<< "$found"
fi

if found=$(scan_private_words); then
  echo
  echo "⚠ 이 기기의 금지어($PRIVATE_WORDS)가 든 줄입니다. 공개 저장소에 올리지 마세요:"
  while IFS= read -r line; do echo "  $line"; done <<< "$found"
  echo
fi

echo "완료. git status·git diff 로 바뀐 것을 확인한 뒤 커밋하세요."
