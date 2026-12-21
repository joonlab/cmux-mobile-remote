#!/usr/bin/env bash
# 두 저장소(cmux-mobile-remote · fold-claude-history)가 나눠 쓰는 파일이 서로 같은지 검사한다.
#
#   scripts/check-shared.sh <형제 저장소 경로>
#   예) cmux-mobile-remote 에서:  scripts/check-shared.sh ../fold-claude-history
#
# 비교 대상: scripts/shared-files.txt 에 적힌 파일 + fixtures/shared/ 아래 모든 파일(양쪽 합집합).
# 어긋난 파일이 하나라도 있으면 diff 를 보여 주고 1 로 끝난다. 한쪽에만 있는 파일도 어긋남으로 센다.
# 고칠 때는 맞는 쪽을 정해 그 파일을 다른 쪽에 복사하고, 두 저장소에 같이 커밋한다.
set -u

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ $# -ne 1 ]; then
  echo "사용법: $0 <형제 저장소 경로>" >&2
  exit 2
fi
if [ ! -d "$1" ]; then
  echo "형제 저장소가 없습니다: $1" >&2
  exit 2
fi
other="$(cd "$1" && pwd)"
if [ "$here" = "$other" ]; then
  echo "같은 저장소를 비교하려 했습니다: $here" >&2
  exit 2
fi
list="$here/scripts/shared-files.txt"
if [ ! -f "$list" ]; then
  echo "목록이 없습니다: $list" >&2
  exit 2
fi

files="$(
  {
    grep -v '^[[:space:]]*#' "$list" | sed 's/[[:space:]]*$//' | grep -v '^$'
    for root in "$here" "$other"; do
      if [ -d "$root/fixtures/shared" ]; then
        (cd "$root" && find fixtures/shared -type f ! -name '.DS_Store')
      fi
    done
  } | LC_ALL=C sort -u
)"

bad=0
n=0
while IFS= read -r f; do
  [ -z "$f" ] && continue
  n=$((n + 1))
  a="$here/$f"
  b="$other/$f"
  if [ ! -f "$a" ] || [ ! -f "$b" ]; then
    [ -f "$a" ] || echo "✗ 이쪽에 없음: $f"
    [ -f "$b" ] || echo "✗ 형제에 없음: $f"
    bad=$((bad + 1))
    continue
  fi
  if ! cmp -s "$a" "$b"; then
    echo "✗ 다름: $f"
    diff -u --label "이쪽/$f" --label "형제/$f" "$a" "$b" | head -n 80
    bad=$((bad + 1))
  fi
done <<< "$files"

if [ "$bad" -ne 0 ]; then
  echo "공용 파일 ${n}개 중 ${bad}개가 어긋났습니다(이쪽: $here · 형제: $other)" >&2
  exit 1
fi
echo "공용 파일 ${n}개가 모두 같습니다"
