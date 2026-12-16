"""폰 → 맥 파일 올리기(uploads.py) — 임시 폴더에서만."""
import os
import stat
import sys
import tempfile

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import uploads as up  # noqa: E402


def inside(root, p):
    return os.path.realpath(p).startswith(os.path.realpath(root) + os.sep)


def test_keeps_original_name_and_dedupes_like_macos():
    r = tempfile.mkdtemp()
    a = up.save(r, b"x", "보고서 최종.pdf")
    b = up.save(r, b"y", "보고서 최종.pdf")
    c = up.save(r, b"z", "보고서 최종.pdf")
    assert [os.path.basename(p) for p in (a, b, c)] == ["보고서 최종.pdf", "보고서 최종 (2).pdf", "보고서 최종 (3).pdf"]
    assert open(b, "rb").read() == b"y"
    assert not [n for n in os.listdir(r) if n.endswith(".part")]


@pytest.mark.parametrize("name,want", [
    ("../../etc/passwd", "passwd"), ("/abs/x.txt", "x.txt"), ("a\\..\\b.zip", "b.zip"),
    (".bashrc", "bashrc"), ("..", None), ("", None), ("a\x00b.txt", "a_b.txt"), ("con:tro\nl.md", "con_tro_l.md"),
])
def test_names_cannot_escape(name, want):
    r = tempfile.mkdtemp()
    p = up.save(r, b"x", name)
    assert inside(r, p)
    if want:
        assert os.path.basename(p) == want
    else:
        assert os.path.basename(p).startswith("phone_")


def test_long_name_trimmed_keeps_ext():
    n = up.clean_name("가" * 200 + ".jpeg")
    assert n.endswith(".jpeg") and len(n.encode()) <= up.NAME_MAX


def test_size_cap_leaves_nothing():
    r = tempfile.mkdtemp()
    with pytest.raises(up.Rejected):
        up.save(r, b"x" * 11, "big.bin", max_bytes=10)
    assert os.listdir(r) == []


def test_empty_rejected_and_not_executable():
    r = tempfile.mkdtemp()
    with pytest.raises(up.Rejected):
        up.save(r, b"", "e.txt")
    p = up.save(r, b"#!/bin/sh\n", "run.sh")
    assert not os.stat(p).st_mode & (stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def test_nfd_name_normalized():
    import unicodedata
    p = up.save(tempfile.mkdtemp(), b"x", unicodedata.normalize("NFD", "한글.txt"))
    assert os.path.basename(p) == unicodedata.normalize("NFC", "한글.txt")
