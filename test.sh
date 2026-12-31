#!/usr/bin/env bash
# 임시 폴더에서 export.sh·import.sh 를 돌려 동작을 확인합니다.
# 실제 Android Studio 설정 폴더와 이 저장소의 config/·plugins.txt 는 건드리지 않습니다: 스크립트를 임시 폴더에 복사해 돌리고,
# HOME 은 임시 홈으로, Android Studio 가 켜져 있는지 보는 pgrep 은 가짜로 바꿉니다.
# 사용: ./test.sh
set -euo pipefail
repo=$(cd "$(dirname "$0")" && pwd)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
work="$tmp/work" # 저장소 대역
home="$tmp/home" # 홈 폴더 대역
ide="$tmp/ide/AndroidStudio2026.1.1" # 직접 가리키는 설정 폴더(기본 위치 밖)
stubs="$tmp/stubs"
case "$(uname -s)" in
  Darwin) base="$home/Library/Application Support/Google" ;;
  *) base="$home/.config/Google" ;;
esac
unset XDG_CONFIG_HOME

mkdir -p "$work" "$home" "$stubs"
cp "$repo/common.sh" "$repo/export.sh" "$repo/import.sh" "$work/"
git -C "$work" init -q
cat > "$work/files.txt" <<'MANIFEST'
# 테스트용 목록입니다.
keymaps
templates
options/editor.xml
options/missing.xml
MANIFEST
echo "# 테스트용" > "$work/plugins.txt"

# STUDIO_RUNNING=1 이면 Android Studio 가 켜져 있는 것으로 답합니다.
cat > "$stubs/pgrep" <<'STUB'
#!/usr/bin/env bash
[ "${STUDIO_RUNNING:-0}" = 1 ]
STUB
chmod +x "$stubs/pgrep"
if [ "$(PATH="$stubs:$PATH" command -v pgrep)" != "$stubs/pgrep" ]; then
  echo "가짜 pgrep 이 잡히지 않아 멈춥니다." >&2
  exit 1
fi

failures=0
status=0
out=""
running=0

# 스크립트를 임시 홈에서 돌리고, 종료 코드는 status 에 출력은 out 에 둡니다.
run() {
  local script=$1
  shift
  status=0
  out=$(HOME="$home" PATH="$stubs:$PATH" STUDIO_RUNNING="$running" "$work/$script" "$@" 2>&1) || status=$?
}

# check <설명> <명령…>: 명령이 성공해야 합니다.
check() {
  local name=$1
  shift
  if "$@"; then
    echo "  ok    $name"
  else
    echo "  FAIL  $name"
    # 원인을 볼 수 있게 마지막으로 돌린 스크립트의 종료 코드와 출력을 붙입니다.
    echo "        종료 코드 $status, 출력:"
    while IFS= read -r line; do echo "        | $line"; done <<< "$out"
    failures=$((failures + 1))
  fi
}

exits() { [ "$status" -eq "$1" ]; }
prints() { grep -qF -- "$1" <<< "$out"; }
not() { ! "$@"; }
same() { cmp -s "$1" "$2"; }
same_tree() { diff -r "$1" "$2" > /dev/null; }
has_line() { grep -qxF -- "$1" "$2"; }
# 지금 폴더를 복사해 두고, 나중에 same_tree 로 그대로인지 봅니다.
keep() { rm -rf "$tmp/kept-$1" && cp -R "$2" "$tmp/kept-$1"; }

# 저장소가 가진 설정
mkdir -p "$work/config/keymaps" "$work/config/templates" "$work/config/options"
echo "keymap v2" > "$work/config/keymaps/my.xml"
echo "template" > "$work/config/templates/kotlin.xml"
echo "editor" > "$work/config/options/editor.xml"
echo "-Xmx4096m" > "$work/config/studio.vmoptions"

# 이 기기의 IDE 설정
mkdir -p "$ide/keymaps" "$ide/options" "$ide/plugins/demo/lib" "$tmp/jar/META-INF"
echo "keymap v1" > "$ide/keymaps/my.xml"
echo "old keymap" > "$ide/keymaps/old.xml"
echo "editor" > "$ide/options/editor.xml"
echo "other" > "$ide/options/other.xml"
printf -- '-Xmx2048m\n-Dide.managed.by.toolbox=/toolbox\n' > "$ide/studio.vmoptions"
echo '<idea-plugin><id>com.example.demo</id><name>Demo</name></idea-plugin>' > "$tmp/jar/META-INF/plugin.xml"
(cd "$tmp/jar" && zip -q -r "$ide/plugins/demo/lib/demo.jar" META-INF)
keep config "$work/config"
keep ide "$ide"

echo "이 기기에서 처음 쓸 때"
run export.sh "$ide"
check "넣기 전에는 export 가 멈춥니다" exits 1
check "import 를 먼저 하라고 안내합니다" prints "./import.sh"
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"

echo "잘못 쓴 인자"
run import.sh --dryrun
check "import --dryrun 은 멈춥니다" exits 2
check "사용법을 알립니다" prints "사용: ./import.sh"
run import.sh "$tmp/ide/nothing"
check "없는 설정 폴더는 멈춥니다" exits 2
check "없는 설정 폴더를 만들지 않습니다" not test -e "$tmp/ide/nothing"
run import.sh "$ide" "$tmp/ide"
check "설정 폴더 두 개는 멈춥니다" exits 2
check "멈춘 import 는 설정 폴더를 그대로 둡니다" same_tree "$ide" "$tmp/kept-ide"
run export.sh --dry-run
check "export --dry-run 은 멈춥니다" exits 2
run export.sh "$ide" "$tmp/ide"
check "export 도 설정 폴더 두 개는 멈춥니다" exits 2
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"

echo "미리 보기"
run import.sh "$ide" --dry-run
check "폴더 뒤에 쓴 --dry-run 도 미리 보기입니다" exits 0
check "미리 보기는 설정 폴더를 그대로 둡니다" same_tree "$ide" "$tmp/kept-ide"
run import.sh --dry-run "$ide"
check "import --dry-run 이 끝납니다" exits 0
check "바뀌는 파일을 보여 줍니다" prints "~ keymaps/my.xml"
check "새로 넣는 파일을 보여 줍니다" prints "+ templates/kotlin.xml"
check "지우는 파일을 보여 줍니다" prints "- keymaps/old.xml"
check "vmoptions 차이를 보여 줍니다" prints "~ studio.vmoptions"
check "같은 파일은 보여 주지 않습니다" not prints "options/editor.xml"
check "목록에 없는 파일은 지우지 않습니다" not prints "options/other.xml"
check "미리 보기는 설정 폴더를 그대로 둡니다" same_tree "$ide" "$tmp/kept-ide"
check "미리 보기는 백업을 만들지 않습니다" not test -e "$work/backup"
run export.sh "$ide"
check "미리 보기 뒤에도 export 는 멈춥니다" exits 1

echo "넣기"
run import.sh "$ide"
check "import 가 끝납니다" exits 0
check "바뀐 파일을 넣습니다" same "$ide/keymaps/my.xml" "$work/config/keymaps/my.xml"
check "새 파일을 넣습니다" same "$ide/templates/kotlin.xml" "$work/config/templates/kotlin.xml"
check "저장소에 없는 파일은 지웁니다" not test -e "$ide/keymaps/old.xml"
check "목록에 없는 파일은 건드리지 않습니다" same "$ide/options/other.xml" "$tmp/kept-ide/options/other.xml"
check "vmoptions 에 저장소 값을 넣습니다" has_line "-Xmx4096m" "$ide/studio.vmoptions"
check "vmoptions 의 옛 값은 빠집니다" not has_line "-Xmx2048m" "$ide/studio.vmoptions"
check "vmoptions 의 Toolbox 줄은 남깁니다" has_line "-Dide.managed.by.toolbox=/toolbox" "$ide/studio.vmoptions"
check "임시 파일을 남기지 않습니다" not test -e "$ide/keymaps/my.xml.tmp"
backup=$(find "$work/backup" -mindepth 1 -maxdepth 1 -type d 2> /dev/null | head -1 || true)
check "백업 폴더 이름에 설정 폴더 이름이 들어갑니다" grep -q "AndroidStudio2026.1.1-" <<< "$backup"
check "덮인 파일을 백업합니다" same "$backup/keymaps/my.xml" "$tmp/kept-ide/keymaps/my.xml"
check "지운 파일을 백업합니다" same "$backup/keymaps/old.xml" "$tmp/kept-ide/keymaps/old.xml"
check "바뀌지 않은 파일은 백업하지 않습니다" not test -e "$backup/options/editor.xml"
run import.sh "$ide"
check "다시 넣으면 차이가 없습니다" prints "차이 없음"

echo "Toolbox 없이 설치한 기기에 넣기"
plain="$tmp/ide/AndroidStudio2026.1.2"
mkdir -p "$plain"
echo "-Xmx2048m" > "$plain/studio.vmoptions"
run import.sh "$plain"
check "vmoptions 에 Toolbox 줄이 없어도 import 가 끝납니다" exits 0
check "vmoptions 에 저장소 값을 넣습니다" same "$plain/studio.vmoptions" "$work/config/studio.vmoptions"
check "vmoptions 뒤의 파일도 넣습니다" same "$plain/templates/kotlin.xml" "$work/config/templates/kotlin.xml"
check "임시 파일을 남기지 않습니다" not test -e "$plain/studio.vmoptions.tmp"
check "완료를 알립니다" prints "완료."

echo "넣은 뒤 내보내기"
run export.sh "$ide"
check "넣은 뒤에는 export 가 됩니다" exits 0
check "왕복해도 config/ 가 그대로입니다" same_tree "$work/config" "$tmp/kept-config"
check "vmoptions 의 Toolbox 줄은 담지 않습니다" not grep -q toolbox "$work/config/studio.vmoptions"
check "목록에 없는 파일은 담지 않습니다" not test -e "$work/config/options/other.xml"
check "없는 파일은 건너뛰고 알립니다" prints "없음(건너뜀): options/missing.xml"
check "플러그인 ID 와 이름을 적습니다" has_line "com.example.demo  # Demo" "$work/plugins.txt"
run export.sh "$tmp/ide/nothing"
check "export 도 없는 설정 폴더는 멈춥니다" exits 2
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"
echo "template v2" > "$ide/templates/kotlin.xml"
echo "new keymap" > "$ide/keymaps/new.xml"
rm "$ide/keymaps/my.xml"
run export.sh "$ide"
check "IDE 에서 바꾼 내용을 담습니다" same "$work/config/templates/kotlin.xml" "$ide/templates/kotlin.xml"
check "IDE 에서 새로 만든 파일을 담습니다" same "$work/config/keymaps/new.xml" "$ide/keymaps/new.xml"
check "IDE 에서 지운 파일은 config/ 에서도 빠집니다" not test -e "$work/config/keymaps/my.xml"
run import.sh --dry-run "$ide"
check "내보낸 직후에는 넣을 차이가 없습니다" prints "차이 없음"

echo "올리면 안 되는 흔적"
run export.sh "$ide"
check "흔적이 없으면 경고가 없습니다" not prints "⚠"
cat >> "$ide/options/editor.xml" <<'XML'
<option name="githubToken" value="abc123" />
<option name="emptyToken" value="" />
<option name="fontSize" value="13" />
<template name="input:password" value="&lt;input type=&quot;password&quot;&gt;" />
XML
cat >> "$ide/templates/kotlin.xml" <<'XML'
mac /Users/someone/project
linux /home/someone/project
windows C:\Users\someone\project
api_key = abc
XML
run export.sh "$ide"
check "흔적이 있으면 경고합니다" prints "⚠ 공개 저장소에 올리면 안 될 수 있는 줄입니다"
check "값이 채워진 토큰 옵션을 찾습니다" prints 'config/options/editor.xml:2:<option name="githubToken"'
check "값이 빈 옵션은 잡지 않습니다" not prints "emptyToken"
check "상관없는 옵션은 잡지 않습니다" not prints "fontSize"
check "비밀번호 입력란을 만드는 템플릿은 잡지 않습니다" not prints "input:password"
check "macOS 홈 경로를 찾습니다" prints "config/templates/kotlin.xml:2:mac /Users/someone/project"
check "Linux 홈 경로를 찾습니다" prints "linux /home/someone/project"
check "Windows 홈 경로를 찾습니다" prints 'windows C:\Users\someone\project'
check "키처럼 보이는 줄을 찾습니다" prints "api_key = abc"
check "막지는 않습니다" exits 0
check "끝까지 내보냅니다" prints "완료."
echo "editor" > "$ide/options/editor.xml"
echo "template v2" > "$ide/templates/kotlin.xml"
run export.sh "$ide"
check "흔적을 지우면 경고가 없습니다" not prints "⚠"

echo "이 기기의 금지어"
check "금지어 목록이 없으면 금지어 경고가 없습니다" not prints "금지어"
# 이 기기에만 두는 금지어 목록입니다. 주석·빈 줄·앞뒤 공백이 섞여 있어도 됩니다.
words="$work/.git/android-studio-private-words"
printf '%s\n' "# 회사 이름" "" "   " > "$words"
run export.sh "$ide"
check "주석과 빈 줄뿐인 목록은 아무 줄도 잡지 않습니다" not prints "금지어"
printf '%s\n' "# 회사 이름" "" "  Example Corp  " "pj.nebula" > "$words"
echo "// EXAMPLE corp 내부 템플릿" >> "$ide/templates/kotlin.xml"
echo "// pjXnebula" >> "$ide/templates/kotlin.xml"
run export.sh "$ide"
check "금지어가 든 줄을 경고합니다" prints "금지어"
check "대소문자가 달라도 찾습니다" prints "config/templates/kotlin.xml:2:// EXAMPLE corp 내부 템플릿"
check "적힌 글자 그대로만 찾습니다(. 은 아무 글자가 아닙니다)" not prints "pjXnebula"
check "목록이 어디 있는지 알립니다" prints "$words"
check "막지는 않습니다" exits 0
printf '%s\n' "example.DEMO" > "$words"
run export.sh "$ide"
check "plugins.txt 에서도 찾습니다" prints "plugins.txt:2:com.example.demo"
rm "$words"
echo "template v2" > "$ide/templates/kotlin.xml"
run export.sh "$ide"
check "목록을 지우면 금지어 경고가 없습니다" not prints "금지어"

echo "git 이 저장소를 읽지 못할 때"
echo "template from repo" > "$work/config/templates/kotlin.xml"
keep config "$work/config"
keep ide "$ide"
mv "$work/.git" "$work/.git-off"
run export.sh "$ide"
check ".git 이 없으면 export 는 멈춥니다" exits 1
check "이유를 알립니다" prints "git 이 이 저장소를 읽지 못해 멈춥니다"
check "넣으라는 틀린 안내를 하지 않습니다" not prints "./import.sh"
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"
run import.sh "$ide"
check ".git 이 없으면 import 는 멈춥니다" exits 1
check "이유를 알립니다" prints "git 이 이 저장소를 읽지 못해 멈춥니다"
check "멈춘 import 는 설정 폴더를 그대로 둡니다" same_tree "$ide" "$tmp/kept-ide"
run import.sh --dry-run "$ide"
check "미리 보기는 .git 이 없어도 됩니다" exits 0
check "미리 보기에 차이가 나옵니다" prints "~ templates/kotlin.xml"
mv "$work/.git-off" "$work/.git"
echo "git 이 읽을 수 없는 줄" > "$home/.gitconfig"
run import.sh "$ide"
check "git 설정을 읽을 수 없으면 import 는 멈춥니다" exits 1
check "git 이 한 말을 그대로 보여 줍니다" prints "bad config line"
check "멈춘 import 는 설정 폴더를 그대로 둡니다" same_tree "$ide" "$tmp/kept-ide"
run export.sh "$ide"
check "git 설정을 읽을 수 없으면 export 는 멈춥니다" exits 1
check "멈춘 export 는 config/ 를 그대로 둡니다" same_tree "$work/config" "$tmp/kept-config"
rm "$home/.gitconfig"
run import.sh "$ide"
check "git 이 다시 읽히면 import 가 됩니다" exits 0
check "넣습니다" same "$ide/templates/kotlin.xml" "$work/config/templates/kotlin.xml"

echo "설정 폴더를 생략할 때"
run import.sh --dry-run
check "설정 폴더가 하나도 없으면 멈춥니다" exits 1
check "Android Studio 를 한 번 실행하라고 안내합니다" prints "Android Studio 설정 폴더가 없습니다"
mkdir -p "$base"
cp -R "$ide" "$base/AndroidStudio2025.3.4"
cp -R "$ide" "$base/AndroidStudio2026.2.1"
latest="$base/AndroidStudio2026.2.1"
echo "keymap from repo" > "$work/config/keymaps/new.xml"
keep latest "$latest"
run import.sh --dry-run
check "가장 높은 버전의 폴더를 고릅니다" prints "IDE 설정 폴더: $latest"
running=1
run import.sh
check "Android Studio 가 켜져 있으면 넣지 않고 멈춥니다" exits 1
check "먼저 종료하라고 안내합니다" prints "Android Studio 를 먼저 종료하세요"
check "멈춘 import 는 설정 폴더를 그대로 둡니다" same_tree "$latest" "$tmp/kept-latest"
run import.sh --dry-run
check "켜져 있어도 미리 보기는 됩니다" exits 0
check "미리 보기에 차이가 나옵니다" prints "~ keymaps/new.xml"
running=0
run import.sh
check "꺼져 있으면 넣습니다" exits 0
check "기본 폴더에 넣습니다" same "$latest/keymaps/new.xml" "$work/config/keymaps/new.xml"
check "낮은 버전의 폴더는 건드리지 않습니다" same_tree "$base/AndroidStudio2025.3.4" "$ide"
run export.sh
check "export 도 가장 높은 버전의 폴더에서 내보냅니다" prints "내보내는 곳: $latest"

echo "빠진 플러그인"
run import.sh --dry-run
check "넣을 차이가 없습니다" prints "차이 없음"
check "plugins.txt 의 플러그인이 모두 있으면 빠진 것이 없다고 알립니다" prints "플러그인: 빠진 것 없음"
check "설치된 플러그인은 나열하지 않습니다" not prints "com.example.demo"
# jar 하나로 설치된 플러그인과, 이름이 앞부분만 같은 플러그인을 더합니다.
echo '<idea-plugin><id>com.example.single</id><name>Single</name></idea-plugin>' > "$tmp/jar/META-INF/plugin.xml"
(cd "$tmp/jar" && zip -q -r "$latest/plugins/single.jar" META-INF)
printf '%s\n' "# 테스트용" "com.example.demo  # Demo" "com.example.single  # Single" \
  "com.example.absent  # Absent" "com.example.dem  # Dem" "com.example.bare" > "$work/plugins.txt"
keep latest "$latest"
run import.sh --dry-run
check "넣을 차이가 없어도 빠진 플러그인을 알립니다" prints "빠진 플러그인"
check "빠진 플러그인의 줄을 그대로 보여 줍니다" prints "  com.example.absent  # Absent"
check "ID 가 앞부분만 같으면 빠진 것입니다" prints "  com.example.dem  # Dem"
check "이름 없이 ID 만 적은 줄도 봅니다" prints "  com.example.bare"
check "폴더로 설치된 플러그인은 나열하지 않습니다" not prints "com.example.demo"
check "jar 하나로 설치된 플러그인은 나열하지 않습니다" not prints "com.example.single"
check "주석 줄은 나열하지 않습니다" not prints "테스트용"
check "미리 보기는 설정 폴더를 그대로 둡니다" same_tree "$latest" "$tmp/kept-latest"
run import.sh
check "차이 없이 끝나는 import 도 알립니다" prints "  com.example.absent  # Absent"
echo "template v3" > "$work/config/templates/kotlin.xml"
run import.sh --dry-run
check "차이가 있는 미리 보기도 알립니다" prints "  com.example.absent  # Absent"
run import.sh
check "넣은 뒤에도 알립니다" prints "  com.example.absent  # Absent"
check "넣은 뒤에도 설치된 플러그인은 나열하지 않습니다" not prints "com.example.demo"
check "플러그인을 설치하거나 지우지 않습니다" same_tree "$latest/plugins" "$tmp/kept-latest/plugins"
rm -r "$latest/plugins"
run import.sh --dry-run
check "plugins/ 폴더가 없으면 모두 빠진 것으로 알립니다" prints "  com.example.demo  # Demo"
check "plugins/ 폴더가 없어도 끝납니다" exits 0
echo "# 테스트용" > "$work/plugins.txt"
run import.sh --dry-run
check "plugins.txt 에 적힌 플러그인이 없으면 빠진 것이 없습니다" prints "플러그인: 빠진 것 없음"
rm "$work/plugins.txt"
run import.sh --dry-run
check "plugins.txt 가 없어도 끝납니다" exits 0

echo
if [ "$failures" -gt 0 ]; then
  echo "실패 $failures 건"
  exit 1
fi
echo "모두 통과"
