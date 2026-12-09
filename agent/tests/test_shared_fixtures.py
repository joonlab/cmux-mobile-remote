"""공용 표본(fixtures/shared/)으로 이 저장소의 대화 파서가 기대값을 그대로 내는지.

cmux-mobile-remote 와 fold-claude-history 는 같은 표본·같은 기대값·같은 이 테스트 파일을 가진다
(scripts/check-shared.sh 가 셋 다 같은지 본다). 두 저장소의 transcript.py·resume.py 가 어긋나면
어느 한쪽 테스트가 여기서 깨진다.

표본은 손으로 만든 가상 세션이다(실제 대화·경로 아님). 파서 동작을 일부러 바꿨다면
    python3 agent/tests/test_shared_fixtures.py --write
로 기대값을 다시 만들고, 바뀐 기대값을 diff 로 읽은 뒤 두 저장소에 같이 커밋한다.
"""
import glob
import json
import os
import sys

AGENT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, AGENT)
SHARED = os.path.join(os.path.dirname(AGENT), "fixtures", "shared", "transcript")

import resume  # noqa: E402
import transcript  # noqa: E402


def _cases():
    return sorted(glob.glob(os.path.join(SHARED, "*.jsonl")))


def actual(path, spec):
    """기대값 파일의 cases 하나를 실제로 돌린 결과. paging 은 before 커서를 따라 끝까지 넘긴다."""
    out = {"cwd": resume.session_cwd(path)}
    if spec.get("paging"):
        pages, before = [], None
        for _ in range(50):
            p = transcript.read_page(path, before=before, limit=spec["limit"])
            pages.append({"ids": [it["id"] for it in p["items"]], "before": p["before"]})
            before = p["before"]
            if before is None:
                break
        out["pages"] = pages
    else:
        p = transcript.read_page(path, limit=spec["limit"])
        out["items"] = p["items"]
        out["before"] = p["before"]
    return out


def _load(jsonl):
    with open(jsonl[:-len(".jsonl")] + ".expected.json", encoding="utf-8") as f:
        return json.load(f)


def test_fixtures_exist():
    assert _cases(), f"공용 표본이 없습니다: {SHARED}"


def test_shared_transcript_fixtures():
    for jsonl in _cases():
        exp = _load(jsonl)
        for spec in exp["cases"]:
            got = actual(jsonl, spec)
            want = {k: v for k, v in spec.items() if k not in ("name", "limit", "paging")}
            assert got == want, f"{os.path.basename(jsonl)} · {spec['name']}"


def _write():
    for jsonl in _cases():
        try:
            specs = _load(jsonl)["cases"]
        except FileNotFoundError:
            specs = [{"name": "전체 한 쪽", "limit": 200}, {"name": "5개씩 넘기기", "limit": 5, "paging": True}]
        cases = []
        for spec in specs:
            keep = {k: spec[k] for k in ("name", "limit", "paging") if k in spec}
            cases.append({**keep, **actual(jsonl, keep)})
        with open(jsonl[:-len(".jsonl")] + ".expected.json", "w", encoding="utf-8") as f:
            json.dump({"cases": cases}, f, ensure_ascii=False, indent=1)
            f.write("\n")
        print("썼습니다:", os.path.basename(jsonl))


if __name__ == "__main__" and "--write" in sys.argv:
    _write()
