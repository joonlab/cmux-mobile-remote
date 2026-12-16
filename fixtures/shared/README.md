# 공용 표본

cmux-mobile-remote 와 fold-claude-history 가 똑같이 가지는 테스트 표본입니다.

- `transcript/*.jsonl`: 손으로 만든 가상 Claude Code 세션 기록입니다. 실제 대화나 경로가 아닙니다.
- `transcript/*.expected.json`: 그 기록을 `agent/transcript.py` 의 `read_page` 와 `agent/resume.py` 의 `session_cwd` 로 읽었을 때 나와야 하는 값입니다.

두 저장소의 `agent/tests/test_shared_fixtures.py` 가 자기 저장소의 파서로 같은 기대값을 내는지 봅니다. 표본·기대값·코드가 두 저장소에서 같은지는 `scripts/check-shared.sh <형제 저장소 경로>` 로 확인합니다.

파서 동작을 일부러 바꿨다면 기대값을 다시 만듭니다.

```bash
python3 agent/tests/test_shared_fixtures.py --write
git diff fixtures/shared        # 바뀐 기대값을 읽고 맞는지 확인
```

그다음 바뀐 파일을 형제 저장소에 복사하고 두 저장소에 같이 커밋합니다.
