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
