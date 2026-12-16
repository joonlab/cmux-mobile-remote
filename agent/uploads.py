"""폰 → 맥 파일 올리기.

이미지만이 아니라 **모든 파일**을 받는다. 저장 위치는 `CMR_UPLOAD_DIR`(기본 `~/Downloads/cmux-mobile`)이고
**원래 이름 그대로**, 겹치면 `이름 (2).확장자`. 받은 파일은 여기서 지우지 않는다.

폰은 돌려받은 경로를 입력칸에 넣고, 사람이 확인한 뒤 기존 send 로 보낸다. 올리기 자체는 아무것도 보내지 않는다.

막는 것: 이름은 **마지막 조각만** 쓴다(경로 구분자·`..`·제어문자·앞 점 제거 → 폴더 밖으로 못 나간다) ·
         크기 상한(스트리밍으로 디스크에 바로 쓰다 넘으면 지운다) · 반쯤 받은 파일은 `.part` 숨김 이름으로만 존재 ·
         실행 권한은 주지 않는다(0644).
"""
import os
import re
import time
import unicodedata

INBOX = os.environ.get("CMR_UPLOAD_DIR", os.path.expanduser("~/Downloads/cmux-mobile"))
MAX_BYTES = 500 * 1024 * 1024
NAME_MAX = 150


class Rejected(ValueError):
    pass


def clean_name(name):
    """폰이 준 파일 이름 → 안전한 마지막 조각. 비면 시각으로 만든다."""
    n = unicodedata.normalize("NFC", name or "")
    n = n.replace("\\", "/").split("/")[-1]
    n = re.sub(r"[\x00-\x1f\x7f:]", "_", n).strip().lstrip(".").strip()
    if n in ("", ".", ".."):
        n = time.strftime("phone_%Y%m%d_%H%M%S")
    if len(n.encode()) > NAME_MAX:
        stem, ext = os.path.splitext(n)
        ext = ext[:16]
        while len((stem + ext).encode()) > NAME_MAX and stem:
            stem = stem[:-1]
        n = (stem or "file") + ext
    return n


def _final_path(root, name):
    """겹치면 «이름 (2).ext», «이름 (3).ext» … (macOS 다운로드와 같은 규칙). O_EXCL 로 자리를 잡는다."""
    stem, ext = os.path.splitext(name)
    for i in range(1, 1000):
        cand = os.path.join(root, name if i == 1 else f"{stem} ({i}){ext}")
        try:
            fd = os.open(cand, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o644)
            os.close(fd)
            return cand
        except FileExistsError:
            continue
    raise Rejected("같은 이름이 너무 많습니다")


class Writer:
    """스트리밍 저장 — feed(chunk) 를 여러 번, 끝나면 finish() 가 최종 경로를 돌려준다. 실패하면 abort()."""

    def __init__(self, name, root=INBOX, max_bytes=MAX_BYTES):
        self.root, self.max = root, max_bytes
        self.name = clean_name(name)
        os.makedirs(root, exist_ok=True)
        self.tmp = os.path.join(root, f".{self.name}.{os.getpid()}.{time.time_ns()}.part")
        self.f = open(self.tmp, "xb")
        self.n = 0

    def feed(self, chunk):
        self.n += len(chunk)
        if self.n > self.max:
            self.abort()
            raise Rejected(f"너무 큽니다(상한 {self.max // 1024 // 1024}MB)")
        self.f.write(chunk)

    def finish(self):
        self.f.close()
        if self.n == 0:
            os.remove(self.tmp)
            raise Rejected("빈 파일")
        dst = _final_path(self.root, self.name)
        os.replace(self.tmp, dst)            # 자리 잡은 빈 파일을 받은 내용으로 덮는다
        os.chmod(dst, 0o644)
        return dst

    def abort(self):
        try:
            self.f.close()
        finally:
            if os.path.exists(self.tmp):
                os.remove(self.tmp)


def save(root, data, name, max_bytes=MAX_BYTES):
    """한 번에 저장(테스트·작은 파일용)."""
    w = Writer(name, root, max_bytes)
    try:
        w.feed(data)
    except Rejected:
        raise
    except Exception:
        w.abort()
        raise
    return w.finish()
