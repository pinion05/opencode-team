#!/usr/bin/env python3
"""selftest_unit.py — team.sh 의 say/read 메시지 추출 본문(SAY_PY/READ_PY) 유닛 테스트. 모델 호출 없음.
usage: python3 scripts/selftest_unit.py <team.sh 경로>   → PASS/FAIL 줄 출력, 실패 시 exit 1
"""
import contextlib, io, json, re, sys

src = open(sys.argv[1]).read()


def body(name):
    return re.search(r"%s='\n(.*?)\n'\n" % name, src, re.S).group(1)


def run(b, argv, data):
    sys.argv = ["x"] + argv
    sys.stdin = io.StringIO(json.dumps({"data": data}))
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        try:
            exec(b, {"__name__": "x"})
            code = 0
        except SystemExit as e:
            code = e.code
    return code, buf.getvalue()


def base(text):
    return [
        {"time": {"created": 5}, "type": "assistant", "content": [{"type": "text", "text": text}]},
        {"time": {"created": 6}, "type": "idle", "outcome": "succeeded"},
    ]


S, R = body("SAY_PY"), body("READ_PY")
cases = [
    ("say 본문: 텍스트", run(S, ["", "0"], base("hello")), (0, "hello\n")),
    ("say 본문: 폭 없는 공백만 → 텍스트 없음 3", run(S, ["", "0"], base("\u200b")), (3, "")),
    ("say 본문: 공백만 → 텍스트 없음 3", run(S, ["", "0"], base(" \n\t")), (3, "")),
    ("say 본문: 실패 → 1", run(S, ["", "0"], [{"time": {"created": 6}, "type": "idle", "outcome": "failed",
                                               "error": {"type": "x", "message": "m"}}]), (1, "run failed: x: m\n")),
    ("say 본문: 중단 → 2", run(S, ["", "0"], [{"time": {"created": 6}, "type": "idle", "outcome": "interrupted"}]),
     (2, "run interrupted\n")),
    ("say 본문: 앵커 이전 메시지 제외", run(S, ["old", "0"], [
        {"id": "old", "time": {"created": 1}, "type": "assistant", "content": [{"type": "text", "text": "OLD"}]}]
        + base("NEW")), (0, "NEW\n")),
    ("read 본문: 폭 없는 공백만 → 출력 없음", run(R, ["last", "1", "0"], base("\u200b")), (0, "")),
]

fails = 0
for name, got, want in cases:
    ok = got == want
    fails += 0 if ok else 1
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else " — want=%r got=%r" % (want, got)))
sys.exit(1 if fails else 0)
