# json.awk — JSON 파서·직렬화기. POSIX awk 만 쓴다(gawk 전용 기능 없음: strtonum·patsplit·RT·gensub·3인자 match 등 금지).
# 반드시 LC_ALL=C 로 실행(바이트 단위 처리가 전제다. 감싸는 scripts/json.sh 가 설정한다).
# 단독 사용법(실제로는 scripts/json.sh 의 jget/jlist/jcount/jhas/jtype/jtable/jrows/jjson/jobj/jrun 을 쓴다):
#   awk -f json.awk -v mode=get  '.data.id' '.data.0.content[].text'   # 스칼라 값을 원문 그대로(문자열은 디코딩). -v sep=' ' 로 한 줄 결합
#   awk -f json.awk -v mode=list '.data[].id'                          # 매치마다 한 줄
#   awk -f json.awk -v mode=count|has|type '.data'                     # 원소 수 · 존재 여부(exit 0/1) · 타입
#   awk -f json.awk -v mode=table                                    # 모든 스칼라: 경로<TAB>타입<TAB>값(제어문자 이스케이프)
#   awk -f json.awk -v mode=json  '.data.content.0.state.input'        # 그 하위 트리의 json.dumps 모양 직렬화
#   awk -f json.awk -v mode=rows  '.data' time.created type outcome    # 배열의 원소마다 한 줄: 고른 부분 경로들의 값을 TAB 으로 이은 표(awk 후처리용)
#   awk -f json.awk -v mode=obj "$JMARK" k=v 'model='"$JMARK"'{"id":"m"}'   # "key=value" 인자 → JSON 객체. JMARK 로 시작하는 값은 원본 JSON
#   awk -f json.awk -f <(로직 awk) -v MODE=run 인자…                  # run: stdin 을 파싱만 하고 로직의 BEGIN 이 트리와 인자 A[1..] 를 읽는다
# 종료 코드: 0 성공 · 1 입력 없음(조용히) 또는 경로 없음 · 2 JSON 오류(stderr 한 줄).
# 트리(로직 프로그램이 읽는다): 노드 id 별로 NT[id] 타입(object|array|string|number|boolean|null) · NV[id] 스칼라값(문자열은 디코딩,
#   숫자는 리터럴 그대로 — 큰 정수도 정밀도 손실 없음) · NN[id] 자식 수 · NK[id,i] 객체의 i번째 키 · NC[id,i] i번째 자식 id(1 ≤ i ≤ NN)
#   · ROOT 루트 id · A[1..NARGS] 인자. 중복 키는 마지막 값(python 과 같다). \uXXXX 는 서러게이트 쌍을 포함해 UTF-8 바이트로 디코딩한다.
# (KI[노드,키] 는 자식 노드 id 를 바로 가진다 — mawk 에서 SUBSEP 복합 키의 get/set 은 정수 키의 5배라 조회를 한 번으로 줄인다. 정수 키는 작게: mawk 는 키 크기만큼 평탄화한다)
# 로직 프로그램용: jp(path) 노드 id(-1=없음) · jc1(노드,키) 키로 자식 찾기 · pyget(노드) python 의 print(d.get(k)) 모양(None) · truthy(노드)
#   python 진리값 · jstate(세션노드) running/idle · jser(노드) json.dumps 모양 직렬화 · cut8(s,n) 문자 수 슬라이스 · fmt(s,w) %-ws(문자 폭)
#   · stripws(s) python str.strip · vis(s) 텍스트가 보이는지 · sval(노드,기본값) · num(노드)
# 바이트급 정규식은 리터럴로 쓰지 않는다 — 괄호 식 안의 \ddd 는 구현마다 다르다(busybox awk 가 거절). sprintf("%c") 로 만든 문자열을 정규식으로 쓴다.

function ch(n) { return sprintf("%c", n) }

# ── 조각 누적기: 큰 문자열을 `s = s x` 로 이어 붙이면 O(n²) 이다. 8KB 마다 조각으로 떼어 두고 마지막에 짝지어 병합한다 ──
function pb(x) { AB = AB x; if (length(AB) >= 8192) { AP[++ANP] = AB; AB = "" } }
function pbget(   m, i, j, r) {
    r = AB; AB = ""
    if (ANP == 0) return r
    AP[++ANP] = r; m = ANP
    while (m > 1) {
        j = 0
        for (i = 1; i < m; i += 2) AP[++j] = AP[i] AP[i + 1]
        if (m % 2 == 1) AP[++j] = AP[m]
        m = j
    }
    ANP = 0; r = AP[1]; delete AP
    return r
}
function joinp(P, nP, tail,   m, i, j) {   # 지역 배열용(중첩 호출돼도 누적기가 섞이지 않게)
    if (nP == 0) return tail
    P[++nP] = tail; m = nP
    while (m > 1) {
        j = 0
        for (i = 1; i < m; i += 2) P[++j] = P[i] P[i + 1]
        if (m % 2 == 1) P[++j] = P[m]
        m = j
    }
    return P[1]
}

# ── 문자열 이스케이프(python json.dumps(ensure_ascii=False) 와 같은 규칙): \ " 제어문자(\n \t \r \b \f 그 외 \u00XX 소문자) ──
# q=1 이면 큰따옴표도 이스케이프. UTF-8 은 그대로 통과. 조각 단위로 찾아 한 글자씩 돌지 않는다.
function nextspec(chunk,   r, q, b, l) {   # chunk 안 첫 특수문자(" \ 제어문자)의 위치, 없으면 0. 제어문자 검색은 " \ 앞의 순수 구간만(짧다)
    q = index(chunk, "\""); b = index(chunk, "\\")
    r = (q && b) ? (q < b ? q : b) : (q ? q : b)
    l = r ? r - 1 : length(chunk)
    if (l && match(substr(chunk, 1, l), RX_CTRL)) return RSTART
    return r
}
function jesc(s, q,   P, nP, out, p, l, chunk, r, c) {
    nP = 0; out = ""; p = 1; l = length(s)
    while (p <= l) {
        chunk = substr(s, p, CH)
        r = nextspec(chunk)
        if (r) {
            if (r > 1) out = out substr(chunk, 1, r - 1)
            c = substr(chunk, r, 1)
            if (c == "\\") out = out "\\\\"
            else if (c == "\"") out = out (q ? "\\\"" : "\"")
            else if (c == "\n") out = out "\\n"
            else if (c == "\t") out = out "\\t"
            else if (c == "\r") out = out "\\r"
            else if (c == "\b") out = out "\\b"
            else if (c == "\f") out = out "\\f"
            else out = out sprintf("\\u%04x", index(BYTES, c))
            p += r
        } else { out = out chunk; p += length(chunk) }
        if (length(out) >= 8192) { P[++nP] = out; out = "" }
    }
    return joinp(P, nP, out)
}

# ── 직렬화: python json.dumps 기본 모양(구분자 ", " · ": ") ──
function jser(id) { AB = ""; ANP = 0; _ser(id); return pbget() }
function _ser(id,   i) {
    if (NT[id] == "object") {
        pb("{")
        for (i = 1; i <= NN[id]; i++) { if (i > 1) pb(", "); pb("\"" jesc(NK[id, i], 1) "\": "); _ser(NC[id, i]) }
        pb("}")
    } else if (NT[id] == "array") {
        pb("[")
        for (i = 1; i <= NN[id]; i++) { if (i > 1) pb(", "); _ser(NC[id, i]) }
        pb("]")
    } else if (NT[id] == "string") pb("\"" jesc(NV[id], 1) "\"")
    else pb(NV[id])
}

# ── 파서: 토크나이저는 substr(s, i, 1)(mawk/gawk 모두 O(1)) 로 걷고, 긴 토큰은 1KB 조각씩 찾아 건너뛴다 ──
# 문자열 안의 원본 제어문자(줄바꿈 포함)는 JSON 규격상 금지다 → 토큰이 줄을 넘지 않는다 → 입력을 한 번에 붙잡을 필요가 없다(getline 으로 한 줄씩).
function peek(   c) {   # 다음 비공백 문자로 이동해 그 문자. EOF 면 ""
    while (1) {
        if (JPOS > JLEN) {
            if (JFROM || (getline JLINE) <= 0) return ""
            JPOS = 1; JLEN = length(JLINE); JLNO++
        }
        c = substr(JLINE, JPOS, 1)
        if (c == " " || c == "\t" || c == "\r" || c == "\n") { JPOS++; continue }
        return c
    }
}
function fail(msg) { printf "json: %d행 %d열: %s\n", JLNO, JPOS, msg > "/dev/stderr"; exit 2 }
function hex4(   h, i, c, v) {   # JPOS 의 4자리 16진수 → 수. 아니면 -1
    h = tolower(substr(JLINE, JPOS, 4))
    if (length(h) < 4) return -1
    v = 0
    for (i = 1; i <= 4; i++) { c = index(HEX, substr(h, i, 1)); if (!c) return -1; v = v * 16 + c - 1 }
    return v
}
function utf8(cp) {   # 코드포인트 → UTF-8 바이트열 (LC_ALL=C 라 sprintf("%c") 는 1바이트)
    if (cp < 128) return ch(cp)
    if (cp < 2048) return ch(int(cp / 64) + 192) ch(cp % 64 + 128)
    if (cp < 65536) return ch(int(cp / 4096) + 224) ch(int(cp / 64) % 64 + 128) ch(cp % 64 + 128)
    return ch(int(cp / 262144) + 240) ch(int(cp / 4096) % 64 + 128) ch(int(cp / 64) % 64 + 128) ch(cp % 64 + 128)
}
function node(t, v) { NID++; NT[NID] = t; NV[NID] = v; NN[NID] = 0; return NID }
function put(o, k, v,   old, i) {   # 객체에 멤버 추가. 중복 키는 마지막 값이 이긴다(python 과 같다) — 처음 나온 자리의 노드를 새 값으로 덮어쓴다
    if ((o SUBSEP k) in KI) {
        old = KI[o, k]
        for (i = 1; i <= NN[old]; i++) delete KI[old, NK[old, i]]
        NT[old] = NT[v]; NV[old] = NV[v]; NN[old] = NN[v]
        for (i = 1; i <= NN[v]; i++) { NK[old, i] = NK[v, i]; NC[old, i] = NC[v, i]; KI[old, NK[v, i]] = NC[v, i] }
    } else { NN[o]++; KI[o, k] = v; NK[o, NN[o]] = k; NC[o, NN[o]] = v }
}
function scan_string(   start, chunk, r, c, cp, lo) {   # JPOS = 여는 따옴표. 디코딩한 문자열 값
    start = JPOS; JPOS++
    AB = ""; ANP = 0
    while (1) {
        if (JPOS > JLEN) fail("문자열이 닫히지 않았다")
        chunk = substr(JLINE, JPOS, CH)
        r = nextspec(chunk)
        if (!r) { pb(chunk); JPOS += length(chunk); continue }   # 순수한 영역: 통째로
        if (r > 1) pb(substr(chunk, 1, r - 1))
        c = substr(chunk, r, 1); JPOS += r
        if (c == "\"") break
        if (c == "\\") {
            if (JPOS > JLEN) fail("이스케이프가 잘렸다")
            c = substr(JLINE, JPOS, 1)
            if (c == "\"" || c == "\\" || c == "/") { pb(c); JPOS++ }
            else if (c == "n") { pb("\n"); JPOS++ }
            else if (c == "t") { pb("\t"); JPOS++ }
            else if (c == "r") { pb("\r"); JPOS++ }
            else if (c == "b") { pb("\b"); JPOS++ }
            else if (c == "f") { pb("\f"); JPOS++ }
            else if (c == "u") {
                JPOS++; cp = hex4()
                if (cp < 0) fail("\\u 뒤에 4자리 16진수가 없다")
                JPOS += 4
                if (cp >= 55296 && cp <= 56319) {   # 상위 서러게이트: 바로 뒤의 하위 서러게이트와 짝지어 코드포인트를 만든다. 짝이 없으면 U+FFFD
                    lo = -1
                    if (substr(JLINE, JPOS, 2) == "\\u") {
                        JPOS += 2; lo = hex4()
                        if (lo < 0) fail("\\u 뒤에 4자리 16진수가 없다")
                        JPOS += 4
                    }
                    cp = (lo >= 56320 && lo <= 57343) ? 65536 + (cp - 55296) * 1024 + lo - 56320 : 65533
                } else if (cp >= 56320 && cp <= 57343) cp = 65533   # 홀로 온 하위 서러게이트
                pb(utf8(cp))
            } else fail("올바르지 않은 이스케이프 \\" c)
        } else fail("문자열 안에 제어문자가 그대로 있다(이스케이프해야 한다)")
    }
    return pbget()
}
function scan_number(   chunk) {
    chunk = substr(JLINE, JPOS, 64)
    if (!match(chunk, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) fail("값이 시작되는 곳이 아니다")
    if (RLENGTH == 64) { chunk = substr(JLINE, JPOS, 8192); match(chunk, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) }   # 64자리 넘는 큰 수
    JPOS += RLENGTH
    return substr(chunk, 1, RLENGTH)
}
function parse_value(depth,   c, o, k) {   # 재귀 하강. 노드 id
    c = peek()
    if (c == "") fail("값이 없다(입력이 갑자기 끝난다)")
    if (depth > MAXD) fail("중첩이 너무 깊다(" MAXD ")")
    if (c == "{") {
        JPOS++; o = node("object")
        if (peek() == "}") { JPOS++; return o }
        while (1) {
            if (peek() != "\"") fail("객체의 키는 문자열이어야 한다")
            k = scan_string()
            if (peek() != ":") fail("키 뒤에 ':' 가 없다")
            JPOS++
            put(o, k, parse_value(depth + 1))
            c = peek()
            if (c == ",") { JPOS++; continue }
            if (c == "}") { JPOS++; return o }
            fail("',' 나 '}' 이 와야 하는데 '" (c == "" ? "EOF" : c) "'")
        }
    }
    if (c == "[") {
        JPOS++; o = node("array")
        if (peek() == "]") { JPOS++; return o }
        while (1) {
            NN[o]++; NC[o, NN[o]] = parse_value(depth + 1)
            c = peek()
            if (c == ",") { JPOS++; continue }
            if (c == "]") { JPOS++; return o }
            fail("',' 나 ']' 이 와야 하는데 '" (c == "" ? "EOF" : c) "'")
        }
    }
    if (c == "\"") return node("string", scan_string())
    if (c == "-" || (c >= "0" && c <= "9")) return node("number", scan_number())
    if (substr(JLINE, JPOS, 4) == "true") { JPOS += 4; return node("boolean", "true") }
    if (substr(JLINE, JPOS, 5) == "false") { JPOS += 5; return node("boolean", "false") }
    if (substr(JLINE, JPOS, 4) == "null") { JPOS += 4; return node("null", "null") }
    fail("예상 밖의 입력 '" c "'")
}

# ── 경로: .a.b.0.c (앞의 '.' 생략 가능) · [] 또는 a[] 는 그 아래 전부(배열 원소·객체 값) · a[2] 나 숫자 세그먼트는 배열 첨자(0 기준) ──
# 매치를 M[1..NM] 에 문서 순서로. 키 이름에 '.' 이 있는 객체는 경로로 못 찾는다(로직은 jc1 로 직접 탄다).
function resolve(path) { return resolve_at(ROOT, path) }
function resolve_at(node0, path,   seg, ns, i, s, n, m, k, t, j, sfx) {
    ns = split(path, seg, ".")
    n = 1; Q1[1] = node0
    for (i = 1; i <= ns; i++) {
        s = seg[i]; sfx = ""
        if (s == "[]") { s = ""; sfx = "[]" }
        else if (s ~ /\[\]$/) { s = substr(s, 1, length(s) - 2); sfx = "[]" }
        else if (match(s, /\[[0-9]+\]$/)) { sfx = substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, 1, RSTART - 1) }   # "a[2]"
        if (s != "") {   # 이름(또는 배열 첨자)으로 찾기
            j = 0; delete Q2
            for (m = 1; m <= n; m++) {
                k = Q1[m]
                if (NT[k] == "array") { if (s ~ /^[0-9]+$/ && s + 1 <= NN[k]) Q2[++j] = NC[k, s + 1] }
                else if (NT[k] == "object" && (k SUBSEP s) in KI) Q2[++j] = KI[k, s]
            }
            n = j; delete Q1
            for (k = 1; k <= n; k++) Q1[k] = Q2[k]
        }
        if (sfx != "") {   # [] : 그 아래 전부(배열 원소·객체 값) · [N] : N 번째 원소
            j = 0; delete Q2
            for (m = 1; m <= n; m++) {
                k = Q1[m]
                if (sfx == "[]") { if (NT[k] == "array" || NT[k] == "object") for (t = 1; t <= NN[k]; t++) Q2[++j] = NC[k, t] }
                else if (NT[k] == "array" && sfx + 1 <= NN[k]) Q2[++j] = NC[k, sfx + 1]
            }
            n = j; delete Q1
            for (k = 1; k <= n; k++) Q1[k] = Q2[k]
        }
    }
    NM = n
    for (k = 1; k <= n; k++) M[k] = Q1[k]
    return n ? Q1[1] : -1
}
function jp(path) { return resolve(path) }   # 첫 매치 노드 id, 없으면 -1 (매치 전체는 M[1..NM])
function jc1(n, k) { if (n >= 0 && NT[n] == "object" && (n SUBSEP k) in KI) return KI[n, k]; return -1 }   # 키 → 자식 노드 id
function walk_table(n, path,   i, p) {   # 모든 스칼라: 경로<TAB>타입<TAB>값
    if (NT[n] == "object" || NT[n] == "array") {
        for (i = 1; i <= NN[n]; i++) { p = (NT[n] == "object" ? "." NK[n, i] : "." i - 1); walk_table(NC[n, i], path p) }
    } else print path "\t" NT[n] "\t" jesc(NV[n], 0)
}

# ── 로직 프로그램용 도우미 (python 본문의 관용구를 그대로 옮기기 위한 것) ──
function pyget(n) {   # python 의 print(d.get("k")): 없음·null → None, bool → True/False, 숫자는 리터럴, 문자열은 값
    if (n < 0 || NT[n] == "null") return "None"
    if (NT[n] == "boolean") return (NV[n] == "true" ? "True" : "False")
    return NV[n]
}
function sval(n, d) { return (n < 0 || NT[n] == "null") ? d : NV[n] }   # python 의 (d.get("k") or "") 느낌
function truthy(n) {   # python 진리값: 0·""·null·빈 컨테이너·없음 은 거짓
    if (n < 0 || NT[n] == "null") return 0
    if (NT[n] == "number") return (NV[n] + 0) != 0
    if (NT[n] == "string") return NV[n] != ""
    if (NT[n] == "boolean") return NV[n] == "true"
    return NN[n] > 0
}
function num(n) { return (n >= 0 && NT[n] == "number") ? NV[n] + 0 : 0 }
function jstate(d,   b, i) {   # 세션 .data 노드 → time.busy > time.idle 이면 "running", 아니면 "idle"
    b = jc1(jc1(d, "time"), "busy"); i = jc1(jc1(d, "time"), "idle")
    return (truthy(b) && (!truthy(i) || num(b) > num(i))) ? "running" : "idle"
}
function cut8(s, n,   i, c, k) {   # 파이썬 s[:n] — 문자 수(바이트 수가 아니다)
    for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (c < ch(128) || c > ch(191)) if (++k > n) return substr(s, 1, i - 1) }
    return s
}
function ulen(s,   i, c, k) { for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (c < ch(128) || c > ch(191)) k++ } return k }
function fmt(s, w,   n) { n = w - ulen(s); return n > 0 ? s sprintf("%" n "s", "") : s }   # 파이썬 "%-ws" — 문자 폭
function stripws(s,   n, k, c) {   # python str.strip(): ASCII 공백·\x1c-\x1f + 유니코드 공백(U+0085 U+00A0 U+1680 U+2000-200A U+2028/9 U+202F U+205F U+3000)
    sub(RX_LEAD, "", s)
    n = length(s)
    while (n > 0) {   # 꼬리는 64바이트 창 안에서만 본다(긴 문자열 전체를 $ 앵커로 검색하지 않는다). 창 = s[k..n]
        k = n > 64 ? n - 63 : 1
        while (k > 1 && (c = substr(s, k, 1)) >= ch(128) && c <= ch(191)) k--   # 창 시작을 UTF-8 문자 경계로
        if (!match(substr(s, k, n - k + 1), RX_TRAIL)) break
        n -= RLENGTH
    }
    return substr(s, 1, n)
}
function vis(s) {   # 보이지 않는 문자(폭 없는 공백·BOM·워드조이너)만 있는 답은 텍스트가 아니다
    gsub(RX_INV, "", s)
    return stripws(s) != ""
}

# ── 1단계 BEGIN: 모드별 준비. obj 는 stdin 을 안 읽는다. 그 외는 stdin 전체를 파싱해 트리를 만든다 ──
BEGIN {
    CH = 1024; HEX = "0123456789abcdef"; MAXD = 10000
    for (i = 1; i <= 255; i++) BYTES = BYTES ch(i)
    RX_CTRL = "[" ch(1) "-" ch(31) "]"
    ws = "[" ch(32) ch(9) ch(10) ch(11) ch(12) ch(13) ch(28) "-" ch(37) "]"
    mb = ch(194) ch(133) "|" ch(194) ch(160) "|" ch(225) ch(154) ch(128) "|" ch(227) ch(128) ch(128) "|" ch(226) ch(128) "[" ch(128) "-" ch(138) ch(168) ch(169) ch(175) "]" "|" ch(226) ch(129) ch(159)
    RX_LEAD = "^(" ws "|" mb ")+"; RX_TRAIL = "(" ws "|" mb ")+$"
    RX_INV = ch(226) ch(128) ch(139) "|" ch(226) ch(128) ch(140) "|" ch(226) ch(128) ch(141) "|" ch(239) ch(187) ch(191) "|" ch(226) ch(129) ch(160)
    if (SEP == "") SEP = "\n"
    if (MODE == "obj") { write_obj(); exit }
    NARGS = 0
    for (i = 1; i < ARGC; i++) A[++NARGS] = ARGV[i]
    ARGC = 1   # 인자를 입력 파일로 여기지 않게(로직 BEGIN 이 exit 안 해도 메인 루프는 빈 stdin 만 본다)
    JPOS = 1; JLEN = 0; JLNO = 0
    if (peek() == "") exit 1   # 빈 입력·공백만: 조용히 1 (파이프 리더 계약)
    ROOT = parse_value(0)
    if (peek() != "") fail("값 뒤에 추가 내용이 있다(여러 문서는 한 줄에 하나씩 따로 파싱한다)")
}

# ── 2단계 BEGIN: 범용 모드. MODE 가 비어 있으면(로직 결합) 아무것도 안 한다 — exit 하면 뒤에 이어 붙은 로직 BEGIN 까지 끊긴다 ──
BEGIN {
    if (MODE == "" || MODE == "run") {
        NARGS = NARGS   # 로직 결합: 트리는 1단계에서 끝남. 로직 BEGIN 이 이어서 실행된다
    } else if (MODE == "has") { resolve(A[1]); exit(NM > 0 ? 0 : 1) }
    else if (MODE == "get" || MODE == "list") {
        out = ""
        for (i = 1; i <= NARGS; i++) {
            resolve(A[i])
            if (NM == 0) { printf "json: 경로 없음: %s\n", A[i] > "/dev/stderr"; exit 1 }
            for (k = 1; k <= NM; k++) { if (MODE == "get") out = out (out == "" ? "" : SEP) NV[M[k]]; else print NV[M[k]] }
        }
        if (MODE == "get") print out
        exit 0
    } else if (MODE == "count") { if (resolve(A[1]) < 0 || !(NT[M[1]] == "array" || NT[M[1]] == "object")) exit 1; print NN[M[1]]; exit 0 }
    else if (MODE == "type") { if (resolve(A[1]) < 0) exit 1; print NT[M[1]]; exit 0 }
    else if (MODE == "table") { walk_table(resolve(A[1]) < 0 ? ROOT : M[1], ""); exit 0 }
    else if (MODE == "rows") {   # jrows <배열 경로> <부분 경로…> — 원소마다 한 줄, 값은 TAB 구분(table 과 같은 이스케이프). 없는 값은 빈 칸, null 은 "null"
        if (resolve(A[1]) < 0) exit 1
        nE = NM; for (r = 1; r <= NM; r++) E[r] = M[r]   # 아래 resolve_at 이 M[] 을 덮어쓰니 원소 목록을 먼저 떼어 둔다
        for (r = 1; r <= nE; r++) {
            if (NT[E[r]] != "array") continue
            for (i = 1; i <= NN[E[r]]; i++) {
                line = ""
                for (c = 2; c <= NARGS; c++) { v = resolve_at(NC[E[r], i], A[c]); line = line (c > 2 ? "\t" : "") (v < 0 ? "" : jesc(NV[v], 0)) }
                print line
            }
        }
        exit 0
    }
    else if (MODE == "json") { if (resolve(A[1]) < 0) exit 1; print jser(M[1]); exit 0 }
    else { printf "json: unknown mode %s\n", MODE > "/dev/stderr"; exit 2 }
}

# ── 쓰기: "key=value" 인자 → 객체. 값이 프로세스별 토큰(ARGV[1])으로 시작하면 원본 JSON(검증만 하고 그대로 이어 붙인다) ──
function write_obj(   mark, out, i, a, k, v, first) {
    mark = ARGV[1]; out = "{"; first = 1
    for (i = 2; i < ARGC; i++) {
        a = ARGV[i]
        if (a == "") continue
        k = a; sub(/=.*$/, "", k); v = substr(a, length(k) + 2)
        out = out (first ? "" : ", ") "\"" jesc(k, 1) "\": "
        if (index(v, mark) == 1) out = out raw_json(substr(v, length(mark) + 1))
        else out = out "\"" jesc(v, 1) "\""
        first = 0
    }
    print out "}"
}
function raw_json(s,   id) {   # 조각이 올바른 JSON 값 하나인지 확인하고 원문을 돌려준다
    JLINE = s; JPOS = 1; JLEN = length(s); JFROM = 1; JLNO = 1
    id = parse_value(0)
    if (peek() != "") fail("원본 JSON 조각 뒤에 추가 내용이 있다")
    return s
}
