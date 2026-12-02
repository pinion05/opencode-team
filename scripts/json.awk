
function ch(n) { return sprintf("%c", n) }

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
function joinp(P, nP, tail,   m, i, j) {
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

function nextspec(chunk,   r, q, b, l) {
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

function peek(   c) {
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
function hex4(   h, i, c, v) {
    h = tolower(substr(JLINE, JPOS, 4))
    if (length(h) < 4) return -1
    v = 0
    for (i = 1; i <= 4; i++) { c = index(HEX, substr(h, i, 1)); if (!c) return -1; v = v * 16 + c - 1 }
    return v
}
function utf8(cp) {
    if (cp < 128) return ch(cp)
    if (cp < 2048) return ch(int(cp / 64) + 192) ch(cp % 64 + 128)
    if (cp < 65536) return ch(int(cp / 4096) + 224) ch(int(cp / 64) % 64 + 128) ch(cp % 64 + 128)
    return ch(int(cp / 262144) + 240) ch(int(cp / 4096) % 64 + 128) ch(int(cp / 64) % 64 + 128) ch(cp % 64 + 128)
}
function node(t, v) { NID++; NT[NID] = t; NV[NID] = v; NN[NID] = 0; return NID }
function put(o, k, v,   old, i) {
    if ((o SUBSEP k) in KI) {
        old = KI[o, k]
        for (i = 1; i <= NN[old]; i++) delete KI[old, NK[old, i]]
        NT[old] = NT[v]; NV[old] = NV[v]; NN[old] = NN[v]
        for (i = 1; i <= NN[v]; i++) { NK[old, i] = NK[v, i]; NC[old, i] = NC[v, i]; KI[old, NK[v, i]] = NC[v, i] }
    } else { NN[o]++; KI[o, k] = v; NK[o, NN[o]] = k; NC[o, NN[o]] = v }
}
function scan_string(   start, chunk, r, c, cp, lo) {
    start = JPOS; JPOS++
    AB = ""; ANP = 0
    while (1) {
        if (JPOS > JLEN) fail("문자열이 닫히지 않았다")
        chunk = substr(JLINE, JPOS, CH)
        r = nextspec(chunk)
        if (!r) { pb(chunk); JPOS += length(chunk); continue }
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
                if (cp >= 55296 && cp <= 56319) {
                    lo = -1
                    if (substr(JLINE, JPOS, 2) == "\\u") {
                        JPOS += 2; lo = hex4()
                        if (lo < 0) fail("\\u 뒤에 4자리 16진수가 없다")
                        JPOS += 4
                    }
                    cp = (lo >= 56320 && lo <= 57343) ? 65536 + (cp - 55296) * 1024 + lo - 56320 : 65533
                } else if (cp >= 56320 && cp <= 57343) cp = 65533
                pb(utf8(cp))
            } else fail("올바르지 않은 이스케이프 \\" c)
        } else fail("문자열 안에 제어문자가 그대로 있다(이스케이프해야 한다)")
    }
    return pbget()
}
function scan_number(   chunk) {
    chunk = substr(JLINE, JPOS, 64)
    if (!match(chunk, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/)) fail("값이 시작되는 곳이 아니다")
    if (RLENGTH == 64) { chunk = substr(JLINE, JPOS, 8192); match(chunk, /^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?/) }
    JPOS += RLENGTH
    return substr(chunk, 1, RLENGTH)
}
function parse_value(depth,   c, o, k) {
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

function resolve(path) { return resolve_at(ROOT, path) }
function resolve_at(node0, path,   seg, ns, i, s, n, m, k, t, j, sfx) {
    ns = split(path, seg, ".")
    n = 1; Q1[1] = node0
    for (i = 1; i <= ns; i++) {
        s = seg[i]; sfx = ""
        if (s == "[]") { s = ""; sfx = "[]" }
        else if (s ~ /\[\]$/) { s = substr(s, 1, length(s) - 2); sfx = "[]" }
        else if (match(s, /\[[0-9]+\]$/)) { sfx = substr(s, RSTART + 1, RLENGTH - 2); s = substr(s, 1, RSTART - 1) }
        if (s != "") {
            j = 0; delete Q2
            for (m = 1; m <= n; m++) {
                k = Q1[m]
                if (NT[k] == "array") { if (s ~ /^[0-9]+$/ && s + 1 <= NN[k]) Q2[++j] = NC[k, s + 1] }
                else if (NT[k] == "object" && (k SUBSEP s) in KI) Q2[++j] = KI[k, s]
            }
            n = j; delete Q1
            for (k = 1; k <= n; k++) Q1[k] = Q2[k]
        }
        if (sfx != "") {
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
function jp(path) { return resolve(path) }
function jc1(n, k) { if (n >= 0 && NT[n] == "object" && (n SUBSEP k) in KI) return KI[n, k]; return -1 }
function walk_table(n, path,   i, p) {
    if (NT[n] == "object" || NT[n] == "array") {
        for (i = 1; i <= NN[n]; i++) { p = (NT[n] == "object" ? "." NK[n, i] : "." i - 1); walk_table(NC[n, i], path p) }
    } else print path "\t" NT[n] "\t" jesc(NV[n], 0)
}

function pyget(n) {
    if (n < 0 || NT[n] == "null") return "None"
    if (NT[n] == "boolean") return (NV[n] == "true" ? "True" : "False")
    return NV[n]
}
function sval(n, d) { return (n < 0 || NT[n] == "null") ? d : NV[n] }
function truthy(n) {
    if (n < 0 || NT[n] == "null") return 0
    if (NT[n] == "number") return (NV[n] + 0) != 0
    if (NT[n] == "string") return NV[n] != ""
    if (NT[n] == "boolean") return NV[n] == "true"
    return NN[n] > 0
}
function num(n) { return (n >= 0 && NT[n] == "number") ? NV[n] + 0 : 0 }
function jstate(d,   b, i) {
    b = jc1(jc1(d, "time"), "busy"); i = jc1(jc1(d, "time"), "idle")
    return (truthy(b) && (!truthy(i) || num(b) > num(i))) ? "running" : "idle"
}
function cut8(s, n,   i, c, k) {
    for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (c < ch(128) || c > ch(191)) if (++k > n) return substr(s, 1, i - 1) }
    return s
}
function ulen(s,   i, c, k) { for (i = 1; i <= length(s); i++) { c = substr(s, i, 1); if (c < ch(128) || c > ch(191)) k++ } return k }
function fmt(s, w,   n) { n = w - ulen(s); return n > 0 ? s sprintf("%" n "s", "") : s }
function stripws(s,   n, k, c) {
    sub(RX_LEAD, "", s)
    n = length(s)
    while (n > 0) {
        k = n > 64 ? n - 63 : 1
        while (k > 1 && (c = substr(s, k, 1)) >= ch(128) && c <= ch(191)) k--
        if (!match(substr(s, k, n - k + 1), RX_TRAIL)) break
        n -= RLENGTH
    }
    return substr(s, 1, n)
}
function vis(s) {
    gsub(RX_INV, "", s)
    return stripws(s) != ""
}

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
    ARGC = 1
    JPOS = 1; JLEN = 0; JLNO = 0
    if (peek() == "") exit 1
    ROOT = parse_value(0)
    if (peek() != "") fail("값 뒤에 추가 내용이 있다(여러 문서는 한 줄에 하나씩 따로 파싱한다)")
}

BEGIN {
    if (MODE == "" || MODE == "run") {
        NARGS = NARGS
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
    else if (MODE == "rows") {
        if (resolve(A[1]) < 0) exit 1
        nE = NM; for (r = 1; r <= NM; r++) E[r] = M[r]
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

function write_obj(   mark, out, i, a, k, v, first) {
    mark = ARGV[1]; out = "{"; first = 1
    for (i = 2; i < ARGC; i++) {
        a = ARGV[i]
        if (a == "") continue
        k = a; sub(/=.*$/, "", k); v = substr(a, length(k) + 2)
        out = out (first ? "" : ", ") "\"" jesc(k, 1) "\": "
        if (index(substr(v, 2), mark)) { printf "json: 값 중간에 JMARK 가 있다 — 중첩 마커는 지원하지 않는다(안쪽부터 jobj 로 조립해 통째로 넘길 것)\n" > "/dev/stderr"; exit 2 }
        if (index(v, mark) == 1) out = out raw_json(substr(v, length(mark) + 1))
        else out = out "\"" jesc(v, 1) "\""
        first = 0
    }
    print out "}"
}
function raw_json(s,   id) {
    JLINE = s; JPOS = 1; JLEN = length(s); JFROM = 1; JLNO = 1
    id = parse_value(0)
    if (peek() != "") fail("원본 JSON 조각 뒤에 추가 내용이 있다")
    return s
}
