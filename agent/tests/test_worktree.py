"""작업 확인(worktree.py) — 임시 git 저장소에서만. 울타리(path traversal)가 핵심."""
import os
import subprocess
import sys
import tempfile

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import worktree as wt  # noqa: E402


def repo():
    r = os.path.realpath(tempfile.mkdtemp(prefix="cmr-wt-"))
    run = lambda *a: subprocess.run(["git", "-C", r, *a], check=True, capture_output=True)  # noqa: E731
    run("init", "-q")
    run("config", "user.email", "t@t"); run("config", "user.name", "t")
    os.makedirs(os.path.join(r, "sub"))
    open(os.path.join(r, "a.txt"), "w").write("one\n")
    open(os.path.join(r, "sub", "b.py"), "w").write("x = 1\n")
    open(os.path.join(r, ".env"), "w").write("KEY=secret\n")
    run("add", "-A"); run("add", "-f", ".env")      # 전역 gitignore 가 .env 를 무시해도 «커밋된 .env» 경우를 재현
    run("commit", "-qm", "init")
    return r


@pytest.mark.parametrize("rel", ["../", "../../etc/passwd", "/etc/passwd", "sub/../../x", "sub/../.."])
def test_fence_rejects_outside(rel):
    r = repo()
    with pytest.raises(wt.Fence):
        wt.resolve(r, rel) if not rel.startswith("/") else wt.read_text(r, "../" * 20 + rel.lstrip("/"))


def test_absolute_rel_is_treated_inside():
    r = repo()
    # «/a.txt» 는 root 기준으로 읽힌다(절대경로로 밖을 못 연다)
    assert wt.read_text(r, "/a.txt")["text"] == "one\n"


def test_symlink_outside_is_fenced():
    r = repo()
    os.symlink("/etc", os.path.join(r, "etc_link"))
    with pytest.raises(wt.Fence):
        wt.list_dir(r, "etc_link")
    ent = {e["name"]: e for e in wt.list_dir(r)["entries"]}
    assert ent["etc_link"]["outside"] and ent["etc_link"]["link"]


def test_list_and_secret():
    r = repo()
    ent = {e["name"]: e for e in wt.list_dir(r)["entries"]}
    assert ent["sub"]["dir"] and ent[".env"]["secret"] and not ent["a.txt"]["secret"]
    with pytest.raises(wt.Fence):
        wt.read_text(r, ".env")
    with pytest.raises(wt.Fence):
        wt.raw_path(r, ".env")


def test_git_status_and_diff_from_subdir():
    r = repo()
    open(os.path.join(r, "a.txt"), "w").write("two\n")
    open(os.path.join(r, "new.md"), "w").write("hello\n")
    open(os.path.join(r, ".env"), "w").write("KEY=changed\n")
    sub = os.path.join(r, "sub")
    st = wt.git_status(sub)                                # cwd 가 하위 폴더여도 저장소 기준 경로
    paths = {f["path"]: (f["x"], f["y"]) for f in st["files"]}
    assert paths["a.txt"] == (" ", "M") and paths["new.md"] == ("?", "?") and st["cwdRel"] == "sub"
    d = wt.git_diff(sub, "a.txt")["diff"]
    assert "-one" in d and "+two" in d
    assert "+hello" in wt.git_diff(sub, "new.md")["diff"]
    whole = wt.git_diff(sub)["diff"]
    assert "KEY=changed" not in whole and "비밀 파일" in whole
    with pytest.raises(wt.Fence):
        wt.git_diff(sub, ".env")


def test_not_repo_and_bad_roots():
    d = os.path.realpath(tempfile.mkdtemp())
    assert wt.git_status(d) == {"repo": False}
    for bad in (None, "/", os.path.expanduser("~"), "/nonexistent-cmr"):
        with pytest.raises(wt.Fence):
            wt.check_root(bad)


def test_binary_detected():
    r = repo()
    open(os.path.join(r, "img.bin"), "wb").write(b"\x89PNG\0\0\0")
    assert wt.read_text(r, "img.bin")["binary"]


# ── 비밀 파일 규칙 보강(12-16) ──────────────────────────────────────────────────


@pytest.mark.parametrize("rel", [
    ".git/config", ".git/credentials", "sub/.git/config", ".git/modules/lib/config", ".git-credentials",
    "app.sqlite", "data/app.sqlite3", "cache.db", "cache.db-wal", "login.keychain-db", "work.keychain",
    "id_rsa", "id_rsa.pub", "certs/server.pem", "cert.p12", ".netrc", ".npmrc", ".pypirc",
    "api_token.txt", "GITHUB_TOKEN", "client_secret.json", "my-secret.yaml", "AuthKey_ABC.p8",
    ".ssh/config", "home/.aws/credentials", ".kube/config", ".docker/config.json",
])
def test_secret_paths(rel):
    assert wt.is_secret_path(rel), rel


@pytest.mark.parametrize("rel", ["a.txt", "sub/b.py", ".git/HEAD", ".gitignore", "README.md", "config.py",
                                 "docs/database.md", "src/dbutil.py", ""])
def test_not_secret_paths(rel):
    assert not wt.is_secret_path(rel), rel


def test_git_config_and_db_are_listed_but_not_served():
    r = repo()
    open(os.path.join(r, "app.sqlite"), "wb").write(b"SQLite format 3\0")
    open(os.path.join(r, "notes_token.txt"), "w").write("abc\n")
    ent = {e["name"]: e for e in wt.list_dir(r, ".git")["entries"]}
    assert ent["config"]["secret"] and not ent["HEAD"]["secret"]
    top = {e["name"]: e for e in wt.list_dir(r)["entries"]}
    assert top["app.sqlite"]["secret"] and top["notes_token.txt"]["secret"] and not top["a.txt"]["secret"]
    for rel in (".git/config", "app.sqlite", "notes_token.txt", "./.git/config", "sub/../.git/config"):
        with pytest.raises(wt.Fence):
            wt.read_text(r, rel)
        with pytest.raises(wt.Fence):
            wt.raw_path(r, rel)
    assert wt.read_text(r, ".git/HEAD")["text"].startswith("ref:")


def test_symlink_to_secret_is_blocked():
    r = repo()
    os.symlink(".env", os.path.join(r, "harmless.txt"))          # 이름은 평범해도 대상이 비밀이면 막는다
    os.symlink(os.path.join(".git", "config"), os.path.join(r, "gitcfg"))
    for rel in ("harmless.txt", "gitcfg"):
        with pytest.raises(wt.Fence):
            wt.read_text(r, rel)


def test_whole_diff_drops_new_secret_kinds():
    r = repo()
    run = lambda *a: subprocess.run(["git", "-C", r, *a], check=True, capture_output=True)  # noqa: E731
    open(os.path.join(r, "state.db"), "w").write("v1\n")
    open(os.path.join(r, "my token.txt"), "w").write("t1\n")      # 빈칸이 든 경로
    open(os.path.join(r, "한글_secret.txt"), "w").write("k1\n")   # 한글 → git 이 경로를 따옴표·8진수로 감싼다
    run("add", "-A"); run("add", "-f", "state.db", "my token.txt", "한글_secret.txt"); run("commit", "-qm", "db")
    open(os.path.join(r, "state.db"), "w").write("v2-changed\n")
    open(os.path.join(r, "my token.txt"), "w").write("t2-changed\n")
    open(os.path.join(r, "한글_secret.txt"), "w").write("k2-changed\n")
    open(os.path.join(r, "a.txt"), "w").write("visible\n")
    whole = wt.git_diff(r)["diff"]
    assert "v2-changed" not in whole and "t2-changed" not in whole and "k2-changed" not in whole
    assert "+visible" in whole
    with pytest.raises(wt.Fence):
        wt.git_diff(r, "state.db")


@pytest.mark.parametrize("rel", [".", "sub"])
def test_folder_diff_also_drops_secret_hunks(rel):
    # rel 이 폴더면 git diff -- <폴더> 가 그 아래 비밀 파일 변경까지 내준다 → 전체 diff 와 같이 걸러야 한다
    r = repo()
    run = lambda *a: subprocess.run(["git", "-C", r, *a], check=True, capture_output=True)  # noqa: E731
    open(os.path.join(r, "sub", ".env"), "w").write("A=1\n")
    run("add", "-f", "sub/.env"); run("commit", "-qm", "sub env")
    open(os.path.join(r, ".env"), "w").write("KEY=leaked-root\n")
    open(os.path.join(r, "sub", ".env"), "w").write("A=leaked-sub\n")
    open(os.path.join(r, "sub", "b.py"), "w").write("x = 2\n")
    out = wt.git_diff(r, rel)["diff"]
    assert "leaked-root" not in out and "leaked-sub" not in out
    assert "+x = 2" in out
