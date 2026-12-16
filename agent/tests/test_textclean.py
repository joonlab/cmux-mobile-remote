"""textclean.py(transcript 가 쓰는 정규식)가 원본 cmux-state-dashboard nav.py 와 같은지.

vendor/cmux-dash 가 없으면(기록 앱 저장소처럼) 건너뛴다. 있으면 패턴·플래그가 하나라도 다르면 실패한다.
"""
import os
import re
import sys

import pytest

AGENT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, AGENT)
NAV = os.path.join(os.path.dirname(AGENT), "vendor", "cmux-dash", "nav.py")


@pytest.mark.skipif(not os.path.isfile(NAV), reason="vendor/cmux-dash 없음")
def test_textclean_matches_vendor_nav():
    import textclean
    src = open(NAV, encoding="utf-8").read()
    for name in ("_SKIP", "_SYSREM", "_HOOK_TAIL", "_LINE_NOISE"):
        m = re.search(rf"^{name} = re\.compile\((r\".*?\"), (re\.\w+)\)$", src, re.M)
        assert m, f"nav.py 에서 {name} 을 못 찾았습니다"
        pat = eval(m.group(1))                                       # noqa: S307 — 원본 소스의 r"..." 리터럴
        flags = getattr(re, m.group(2).split(".")[1])
        mine = getattr(textclean, name)
        assert (mine.pattern, mine.flags & ~re.UNICODE) == (pat, flags & ~re.UNICODE), name
