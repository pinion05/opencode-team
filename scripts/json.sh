J_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
J_AWK="$J_DIR/json.awk"
JMARK="${JMARK:-@json:$(head -c 6 /dev/urandom | od -An -tx1 | tr -d ' \n'):}"
jawk()   { LC_ALL=C awk -f "$J_AWK" "$@"; }
jget()   { local sep=$'\n'; if [ "${1:-}" = -s ]; then sep="$2"; shift 2; fi; jawk -v MODE=get -v SEP="$sep" "$@"; }
jlist()  { jawk -v MODE=list "$@"; }
jcount() { jawk -v MODE=count "$@"; }
jhas()   { jawk -v MODE=has "$@"; }
jtype()  { jawk -v MODE=type "$@"; }
jtable() { jawk -v MODE=table "$@"; }
jrows()  { jawk -v MODE=rows "$@"; }
jjson()  { jawk -v MODE=json "$@"; }
jobj()   { jawk -v MODE=obj -- "$JMARK" "$@"; }
jrun()   { local prog="$1"; shift; jawk -f <(printf '%s\n' "$prog") -v MODE=run "$@"; }
