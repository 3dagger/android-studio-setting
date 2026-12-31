#!/usr/bin/env bash
# config/ 의 설정을 Android Studio 설정 폴더에 맞춥니다. files.txt 범위에서 저장소에 없는 파일은 지웁니다.
# 덮이거나 지워지는 파일은 backup/ 에 먼저 둡니다.
# 사용: ./import.sh [--dry-run] [설정 폴더]   (생략하면 가장 최신 AndroidStudio* 폴더)
#   --dry-run: 아무것도 바꾸지 않고 바뀔 파일과 차이만 보여 줍니다. Android Studio 가 켜져 있어도 됩니다.
# 끝에 plugins.txt 에 있는데 이 설정 폴더에 설치되지 않은 플러그인을 알립니다(--dry-run 에도). 설치는 직접 합니다.
# 넣을 때는 Android Studio 를 끈 상태여야 합니다 — 켜져 있으면 종료할 때 메모리의 설정으로 다시 덮어씁니다.
set -euo pipefail
cd "$(dirname "$0")"
source ./common.sh

usage_error() {
  echo "$1" >&2
  echo "사용: ./import.sh [--dry-run] [설정 폴더]" >&2
  exit 2
}

# 인자는 순서와 상관없이 받습니다. 옵션을 잘못 쓰면(--dryrun 등) 그것을 설정 폴더로 알고 넣어 버리지 않고 멈춥니다.
dry_run=false
dst=""
for arg in "$@"; do
  case "$arg" in
    --dry-run) dry_run=true ;;
    -*) usage_error "알 수 없는 옵션입니다: $arg" ;;
    *)
      [ -z "$dst" ] || usage_error "설정 폴더는 하나만 줍니다: $dst, $arg"
      dst="$arg"
      ;;
  esac
done
[ -n "$dst" ] || dst=$(latest_config_dir)
[ -d "$dst" ] || usage_error "설정 폴더가 없습니다: $dst"
if ! $dry_run; then
  # 미리 보기는 아무것도 남기지 않으므로 git 이 저장소를 읽지 못해도 됩니다.
  find_sync_mark
  case "$dst" in
    "$(config_base)"/*)
      if studio_running; then
        echo "Android Studio 를 먼저 종료하세요." >&2
        exit 1
      fi
      ;;
  esac
fi
echo "IDE 설정 폴더: $dst"

# 비교할 IDE 쪽 내용입니다. vmoptions 는 그 기기의 Toolbox 줄을 빼고 봅니다.
current() {
  if [ "$1" = studio.vmoptions ]; then
    grep -v "$TOOLBOX_LINE" "$dst/$1" || true
  else
    cat "$dst/$1"
  fi
}

# 한 줄에 하나씩 "+ 경로"(새로 넣음), "~ 경로"(바뀜), "- 경로"(지움)입니다.
changes() {
  (cd config && find . -type f ! -name .DS_Store | sed 's|^\./||' | LC_ALL=C sort) | while IFS= read -r f; do
    if [ ! -e "$dst/$f" ]; then
      echo "+ $f"
    elif ! cmp -s <(current "$f") "config/$f"; then
      echo "~ $f"
    fi
  done
  manifest | while IFS= read -r path; do
    [ -e "$dst/$path" ] || continue
    (cd "$dst" && find "$path" -type f ! -name .DS_Store)
  done | LC_ALL=C sort | while IFS= read -r f; do
    [ -e "config/$f" ] || echo "- $f"
  done
}

# 플러그인은 바이너리라 옮기지 않습니다. 설정이 같아도 플러그인은 빠져 있을 수 있으니 끝날 때마다 알립니다.
report_plugins() {
  local missing line
  missing=$(missing_plugins "$dst")
  echo
  if [ -z "$missing" ]; then
    echo "플러그인: 빠진 것 없음"
    return 0
  fi
  echo "빠진 플러그인 — Settings > Plugins > Marketplace 에서 ID 로 찾아 설치하세요:"
  while IFS= read -r line; do echo "  $line"; done <<< "$missing"
}

list=$(changes)
if [ -z "$list" ]; then
  echo "차이 없음"
  $dry_run || mark_synced
  report_plugins
  exit 0
fi
echo "$list"

if $dry_run; then
  echo "$list" | while read -r op f; do
    [ "$op" = "~" ] || continue
    diff -u -L "IDE: $f" -L "저장소: $f" <(current "$f") "config/$f" || true
  done
  report_plugins
  exit 0
fi

backup="$PWD/backup/$(basename "$dst")-$(date +%Y%m%d-%H%M%S)"
echo "$list" | while read -r op f; do
  if [ -e "$dst/$f" ]; then
    mkdir -p "$backup/$(dirname "$f")"
    cp -p "$dst/$f" "$backup/$f"
  fi
  if [ "$op" = - ]; then
    rm "$dst/$f"
  else
    mkdir -p "$dst/$(dirname "$f")"
    # 그 기기의 Toolbox 줄은 남깁니다. Toolbox 없이 설치한 기기에는 그 줄이 없어 grep 이 실패하지만, 멈추지 않고 이어 갑니다.
    {
      if [ "$f" = studio.vmoptions ] && [ -f "$dst/$f" ]; then grep "$TOOLBOX_LINE" "$dst/$f" || true; fi
      cat "config/$f"
    } > "$dst/$f.tmp"
    mv "$dst/$f.tmp" "$dst/$f"
  fi
done
mark_synced

[ -d "$backup" ] && echo "덮이거나 지운 파일 백업: $backup"
echo "완료."
report_plugins
