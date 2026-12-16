"""작업 확인(P4, 2026-10-09) — 세션 작업 폴더의 git 변경·파일 트리·파일 내용. **읽기 전용.**

울타리: 모든 경로는 그 탭의 cwd(root) 안이어야 한다. realpath 로 풀어 비교하므로 `..`·절대경로·
        root 밖을 가리키는 심볼릭 링크는 전부 거부된다(Fence). root 자체가 없거나 홈 최상위면 거부.
비밀: `.env`·키·토큰·인증서·데이터베이스·키체인 파일과 `.git/config`·`.git/credentials` 처럼 경로로 정하는 파일은
      목록에는 보이되(secret=True) 내용·diff 는 내주지 않는다 — 폰 화면·셀룰러로 새지 않게.
      이름 규칙은 SECRET_GLOBS(파일 이름), 경로 규칙은 SECRET_PATH_GLOBS(root 기준 경로, 어느 깊이든). 대소문자 무시.
      링크는 링크 이름과 실제 대상 둘 다 본다.
git: 항상 `git -C root` + `--no-optional-locks`(읽기만 해도 index.lock 을 잡지 않게) + 시간 제한.
"""
import fnmatch
import os
import re
import subprocess

TEXT_MAX = 512 * 1024          # 내용 보기 상한(넘으면 앞부분만 + truncated)
RAW_MAX = 20 * 1024 * 1024     # 이미지 등 원본 상한
DIFF_MAX = 400 * 1024
LIST_MAX = 2000
SECRET_GLOBS = (
    # 환경 변수·설정
    ".env", ".env.*", "*.env", ".envrc", ".netrc", "_netrc", ".npmrc", ".pypirc", ".pgpass", ".htpasswd",
    ".git-credentials", ".my.cnf",
    # 키·인증서
    "*.pem", "*.key", "*.p12", "*.pfx", "*.p8", "*.ppk", "*.keystore", "*.jks", "*.mobileprovision",
    "id_rsa*", "id_dsa*", "id_ed25519*", "id_ecdsa*",
    # 토큰·비밀이 이름에 든 것(tokenizer.py 같은 것도 걸린다 — 보이는 쪽보다 막는 쪽을 택한다)
    "*token*", "*secret*", "credentials*", "*credential*.json", "service-account*.json",
    # 데이터베이스·키체인·비밀번호 금고
    "*.sqlite", "*.sqlite3", "*.sqlite-*", "*.sqlite3-*", "*.db", "*.db-*", "*.keychain*", "*.kdbx",
    "*.ovpn",
)
# root 기준 경로(소문자, / 구분)로 정하는 비밀. 앞에 «*/» 를 붙인 꼴도 함께 본다 → 하위 폴더의 같은 경로도 걸린다
SECRET_PATH_GLOBS = (
    ".git/config", ".git/credentials", ".git/modules/*/config",
    ".ssh/*", ".aws/*", ".gnupg/*", ".docker/config.json", ".kube/config", ".config/gh/hosts.yml",
)
HOME = os.path.realpath(os.path.expanduser("~"))


class Fence(ValueError):
    """root 밖이거나 열 수 없는 경로."""


def is_secret(name):
    """파일 이름만으로 보는 비밀 판정(SECRET_GLOBS)."""
    n = name.lower()
    return any(fnmatch.fnmatch(n, g) for g in SECRET_GLOBS)


def is_secret_path(rel):
    """root 기준 경로로 보는 비밀 판정 — 이름 규칙(SECRET_GLOBS) + 경로 규칙(SECRET_PATH_GLOBS)."""
    r = (rel or "").replace(os.sep, "/").lower()
    while r.startswith("./"):
        r = r[2:]
    r = r.strip("/")
    if not r:
        return False
    if is_secret(r.rsplit("/", 1)[-1]):
        return True
    return any(fnmatch.fnmatch(r, g) or fnmatch.fnmatch(r, "*/" + g) for g in SECRET_PATH_GLOBS)


def _secret_target(root, rel, p):
    """요청한 경로(rel)와 realpath 로 푼 실제 대상(p) 중 하나라도 비밀이면 True."""
    return is_secret_path(rel) or is_secret_path(os.path.relpath(p, root))


def check_root(cwd):
    if not cwd:
        raise Fence("이 세션의 작업 폴더를 모릅니다")
    r = os.path.realpath(cwd)
    if not os.path.isdir(r):
        raise Fence(f"작업 폴더가 없습니다: {cwd}")
    if r in ("/", HOME):
        raise Fence("작업 폴더가 홈·루트라 파일 보기를 막았습니다(범위가 너무 넓다)")
    return r


def resolve(root, rel):
    """root 안의 실제 경로. 밖이면 Fence."""
    rel = (rel or "").lstrip("/")
    p = os.path.realpath(os.path.join(root, rel))
    if p != root and not p.startswith(root + os.sep):
        raise Fence(f"작업 폴더 밖입니다: {rel}")
    return p


def list_dir(root, rel=""):
    p = resolve(root, rel)
    if not os.path.isdir(p):
        raise Fence(f"폴더가 아닙니다: {rel}")
    rel_clean = os.path.relpath(p, root)
    out = []
    with os.scandir(p) as it:
        for e in it:
            try:
                st = e.stat(follow_symlinks=False)
                is_link = e.is_symlink()
                is_dir = e.is_dir(follow_symlinks=True) if is_link else e.is_dir(follow_symlinks=False)
                if is_link:                                   # 밖을 가리키는 링크는 보여 주되 «밖» 표시
                    try:
                        resolve(root, os.path.relpath(e.path, root))
                        outside = False
                    except Fence:
                        outside = True
                else:
                    outside = False
            except OSError:
                continue
            out.append({"name": e.name, "dir": is_dir, "size": None if is_dir else st.st_size,
                        "mtime": st.st_mtime, "link": is_link, "outside": outside,
                        "secret": is_secret_path(os.path.join(rel_clean, e.name))})
    out.sort(key=lambda x: (not x["dir"], x["name"].lower()))
    return {"path": "" if rel_clean == "." else rel_clean, "entries": out[:LIST_MAX], "truncated": len(out) > LIST_MAX}


def read_text(root, rel):
    p = resolve(root, rel)
    if not os.path.isfile(p):
        raise Fence(f"파일이 아닙니다: {rel}")
    if _secret_target(root, rel, p):
        raise Fence("비밀 파일(.env·키·토큰·DB·.git/config 등)은 폰으로 내용을 보내지 않습니다")
    size = os.path.getsize(p)
    with open(p, "rb") as f:
        head = f.read(TEXT_MAX)
    if b"\0" in head[:8192]:
        return {"path": rel, "size": size, "binary": True, "text": None, "truncated": False}
    return {"path": rel, "size": size, "binary": False, "text": head.decode("utf-8", "replace"),
            "truncated": size > TEXT_MAX}


def raw_path(root, rel):
    p = resolve(root, rel)
    if not os.path.isfile(p):
        raise Fence(f"파일이 아닙니다: {rel}")
    if _secret_target(root, rel, p):
        raise Fence("비밀 파일은 내주지 않습니다")
    if os.path.getsize(p) > RAW_MAX:
        raise Fence("너무 큰 파일입니다")
    return p


def _git(root, *args, timeout=8):
    r = subprocess.run(["git", "--no-optional-locks", "-C", root, *args], capture_output=True, timeout=timeout,
                       env={**os.environ, "GIT_OPTIONAL_LOCKS": "0", "LC_ALL": "C"})
    return r.returncode, r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")


def git_top(root):
    """cwd 가 속한 저장소 최상위(git 경로의 기준). 저장소가 아니면 None. 최상위가 홈·루트면 Fence(범위가 너무 넓다)."""
    code, top, _ = _git(root, "rev-parse", "--show-toplevel")
    if code != 0:
        return None
    t = os.path.realpath(top.strip())
    if t in ("/", HOME):
        raise Fence("저장소 최상위가 홈·루트라 git 보기를 막았습니다")
    return t


def git_status(root):
    top = git_top(root)
    if not top:
        return {"repo": False}
    code, out, err = _git(top, "status", "--porcelain=v1", "--branch", "-z")
    if code != 0:
        return {"repo": True, "error": err.strip()[:300]}
    parts = out.split("\0")
    branch = parts[0][3:] if parts and parts[0].startswith("## ") else None
    files, i = [], 1
    while i < len(parts):
        e = parts[i]
        if len(e) < 4:
            i += 1
            continue
        x, y, path = e[0], e[1], e[3:]
        orig = None
        if x in "RC":                                   # 이름 바꿈은 다음 칸이 옛 이름
            orig = parts[i + 1] if i + 1 < len(parts) else None
            i += 1
        files.append({"path": path, "x": x, "y": y, "orig": orig})
        i += 1
    _, stat, _ = _git(top, "diff", "--shortstat", "HEAD")
    # 경로는 저장소 최상위 기준이다(cwd 가 하위 폴더여도). diff 도 같은 기준으로 부른다.
    return {"repo": True, "top": top, "cwdRel": os.path.relpath(root, top), "branch": branch, "files": files,
            "shortstat": stat.strip() or None}


def git_diff(root, rel=None, staged=False):
    """rel(저장소 최상위 기준)이 있으면 그 파일만. 추적 안 되는 새 파일은 내용 전체를 «새 파일»로."""
    top = git_top(root)
    if not top:
        raise Fence("git 저장소가 아닙니다")
    root = top                                          # 이하 울타리·git 모두 저장소 최상위 기준
    if rel:
        p = resolve(root, rel)                          # 울타리
        if _secret_target(root, rel, p):
            raise Fence("비밀 파일의 변경 내용은 보내지 않습니다")
    args = ["diff", "--no-color", "--no-ext-diff"] + (["--cached"] if staged else []) + (["--", rel] if rel else [])
    code, out, err = _git(root, *args, timeout=15)
    if code != 0:
        raise Fence(err.strip()[:300] or "git diff 실패")
    if rel and not out:
        c2, _, _ = _git(root, "ls-files", "--error-unmatch", "--", rel)
        if c2 != 0:                                     # 새 파일
            t = read_text(root, rel)
            body = "(바이너리)" if t["binary"] else t["text"]
            out = f"새 파일 {rel}\n" + "".join("+" + ln + "\n" for ln in (body or "").splitlines())
    if not rel:                                          # 전체 diff 에선 비밀 파일 덩어리를 걷어 낸다
        out = _drop_secret_hunks(out)
    return {"path": rel, "staged": staged, "diff": out[:DIFF_MAX], "truncated": len(out) > DIFF_MAX}


# 경로에 빈칸·특수 문자가 있으면 git 이 «"a/…" "b/…"» 처럼 따옴표로 감싼다
_DIFF_HEAD = re.compile(r'^diff --git "?a/(.*?)"? "?b/(.*?)"?$')


def _drop_secret_hunks(diff):
    keep, skip = [], False
    for ln in diff.splitlines(keepends=True):
        if ln.startswith("diff --git "):
            # «diff --git a/<옛 경로> b/<새 경로>» — 두 경로 중 하나라도 비밀이면 덩어리째 뺀다
            m = _DIFF_HEAD.match(ln.rstrip("\n"))
            paths = [x for x in (m.groups() if m else ()) if x] or [ln.rsplit("/", 1)[-1].strip()]
            skip = any(is_secret_path(x) for x in paths)
            if skip:
                keep.append(f"(비밀 파일 {paths[-1]} 변경은 생략)\n")
        if not skip:
            keep.append(ln)
    return "".join(keep)
