# export.sh·import.sh 가 함께 씁니다.

# Toolbox 가 studio.vmoptions 에 넣는 기기별 줄(-Dide.managed.by.toolbox=…, -Dtoolbox.notification.…)입니다.
TOOLBOX_LINE='toolbox'

config_base() {
  case "$(uname -s)" in
    Darwin) echo "$HOME/Library/Application Support/Google" ;;
    Linux) echo "${XDG_CONFIG_HOME:-$HOME/.config}/Google" ;;
    *) echo "지원하지 않는 OS 입니다: $(uname -s)" >&2; return 1 ;;
  esac
}

# 버전마다 폴더가 따로 생기므로(AndroidStudio2026.2.1 …) 가장 높은 버전을 고릅니다.
latest_config_dir() {
  local dir
  dir=$(ls -d "$(config_base)"/AndroidStudio[0-9]* 2>/dev/null | sort -V | tail -1)
  if [ -z "$dir" ]; then
    echo "Android Studio 설정 폴더가 없습니다. Android Studio 를 한 번 실행했다가 종료하세요." >&2
    return 1
  fi
  echo "$dir"
}

studio_running() {
  pgrep -f 'Contents/MacOS/studio|/bin/studio' > /dev/null
}

manifest() {
  grep -v -e '^#' -e '^[[:space:]]*$' files.txt
}

# 이 기기의 IDE 와 마지막으로 맞춘(import·export) config/ 의 지문을 .git 안에 둡니다. 기기마다 따로이고 커밋되지 않습니다.
# 둘 곳을 SYNC_MARK 에 정합니다. git 이 저장소를 읽지 못하면(.git 없이 받은 폴더, 읽을 수 없는 ~/.gitconfig) 둘 곳이 없으니,
# 무엇이든 바꾸기 전에 불러 여기서 멈춥니다.
find_sync_mark() {
  local dir
  if ! dir=$(git rev-parse --absolute-git-dir 2>&1); then
    echo "git 이 이 저장소를 읽지 못해 멈춥니다. 아무것도 바꾸지 않았습니다." >&2
    echo "  $dir" >&2
    echo "git clone 으로 받은 폴더인지, git 설정이 올바른지(git config --global --list) 확인하세요." >&2
    return 1
  fi
  SYNC_MARK="$dir/android-studio-sync"
  PRIVATE_WORDS="$dir/android-studio-private-words"
}

config_digest() {
  (cd config && find . -type f ! -name .DS_Store | LC_ALL=C sort | while IFS= read -r f; do shasum "$f"; done) | shasum | cut -d ' ' -f 1
}

mark_synced() {
  config_digest > "$SYNC_MARK"
}

# 공개 저장소에 올리면 안 되는 흔적을 찾습니다. 맞는 줄을 출력하고, 있으면 0 을 돌려줍니다.
# IDE 설정은 <option name="…" value="…"/> 꼴이라, 이름이 토큰·비밀번호처럼 보이고 값이 채워진 줄도 봅니다.
scan_secrets() {
  grep -rnEi \
    -e '(token|secret|password|passwd|api[_-]?key)[[:space:]]*[=:]' \
    -e '<option[[:space:]]+name="[^"]*(token|secret|password|passwd|api[_-]?key)[^"]*"[[:space:]]+value="[^"]' \
    -e 'email[[:space:]]*=' \
    -e '/Users/' \
    -e '/home/' \
    -e '[A-Za-z]:[\\/]Users[\\/]' \
    -e '-----BEGIN' \
    -e 'gh[pousr]_[A-Za-z0-9]{20,}' \
    -e 'AKIA[0-9A-Z]{16}' \
    config plugins.txt
}

# 이 기기에만 두는 금지어 목록(PRIVATE_WORDS)입니다. .git 안이라 커밋되지 않습니다.
# 회사·사내 프로젝트 이름처럼, 공개 저장소의 검사 규칙에는 적을 수 없는 말을 한 줄에 하나씩 적습니다.
# # 으로 시작하는 줄과 빈 줄은 건너뛰고, 앞뒤 공백은 뗍니다.
private_words() {
  [ -f "$PRIVATE_WORDS" ] || return 0
  sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$PRIVATE_WORDS" | grep -v -e '^#' -e '^$' || true
}

# 금지어가 든 줄을 찾습니다. 적힌 글자 그대로, 대소문자는 가리지 않습니다. 맞는 줄을 출력하고, 있으면 0 을 돌려줍니다.
scan_private_words() {
  local words
  words=$(private_words)
  [ -n "$words" ] || return 1
  grep -rnFi -e "$words" config plugins.txt
}

# plugins/ 에서 마켓플레이스 ID 와 이름을 뽑습니다. 플러그인은 폴더(lib/*.jar)이거나 jar 하나입니다.
list_plugins() {
  local p jar
  for p in "$1"/*; do
    for jar in "$p" "$p"/lib/*.jar; do
      plugin_line "$jar" && break
    done
  done
  return 0
}

# plugins.txt 에 적혀 있는데 설정 폴더($1)의 plugins/ 에 없는 플러그인 줄을 그대로 출력합니다.
# ID 는 줄에서 # 앞까지입니다. plugins.txt 가 없거나 적힌 플러그인이 없으면 아무것도 출력하지 않습니다.
missing_plugins() {
  local installed line id
  [ -f plugins.txt ] || return 0
  installed=$(list_plugins "$1/plugins" | sed 's/[[:space:]]*#.*//')
  { grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' plugins.txt || true; } | while IFS= read -r line; do
    id=${line%%#*}
    id=${id%"${id##*[![:space:]]}"} # 끝의 공백을 뗍니다
    grep -qxF -- "$id" <<< "$installed" || echo "$line"
  done
}

plugin_line() {
  local xml
  [ -f "$1" ] || return 1
  xml=$(unzip -p "$1" META-INF/plugin.xml 2> /dev/null) || return 1
  [ -n "$xml" ] || return 1
  printf '%s  # %s\n' \
    "$(sed -n 's:.*<id>\(.*\)</id>.*:\1:p' <<< "$xml" | head -1)" \
    "$(sed -n 's:.*<name>\(.*\)</name>.*:\1:p' <<< "$xml" | head -1)"
}
