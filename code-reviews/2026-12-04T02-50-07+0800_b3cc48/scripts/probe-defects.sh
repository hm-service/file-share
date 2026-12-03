#!/usr/bin/env bash
# 缺陷复现探针：本轮 REVIEW.md 里 F1–F6 的可重现证据。
# 独立实例（临时 DATA_DIR / FILES_DIR、随机高位端口），结束清理进程与临时目录；
# 只读仓库，不写任何生产文件。PASS = 复现成功（与审查记录中的「实际结果」一致）。
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
TMP="$(mktemp -d /tmp/fs-defects.XXXXXX)"
BIN="$TMP/app"
PID=""
BASE=""
PASS=0
FAIL=0
SESSION_KEY="review_session_signing_key_0123456789"
URL_KEY="review_url_signature_key_0123456789"

ok()  { PASS=$((PASS + 1)); echo "PASS  $*"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL  $*"; }
check_eq() { if [ "$2" = "$3" ]; then ok "$1 :: $3"; else bad "$1 :: want=$2 got=$3"; fi; }
check_contains() { case "$3" in *"$2"*) ok "$1 :: 命中「$2」";; *) bad "$1 :: 未命中「$2」，实际=「$3」";; esac; }
check_ge() { if [ "$3" -ge "$2" ] 2>/dev/null; then ok "$1 :: $3 >= $2"; else bad "$1 :: want>=$2 got=$3"; fi; }

cleanup() {
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then kill -INT "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; fi
  rm -rf "$TMP"
}
trap cleanup EXIT

free_port() {
  python3 - <<'PY'
import socket
s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()
PY
}

wait_ready() {
  for _ in $(seq 1 100); do
    if curl -s -o /dev/null --max-time 1 "$BASE/livez"; then return 0; fi
    sleep 0.05
  done
  echo "服务未就绪："; tail -3 "$TMP/server.log"; return 1
}

start_server() { # data files port [extra env k=v ...]
  local data="$1" files="$2" port="$3"; shift 3
  BASE="http://127.0.0.1:$port"
  env "$@" DATA_DIR="$data" FILES_DIR="$files" PORT="$port" HOST=127.0.0.1 \
    SESSION_SIGNING_KEY="$SESSION_KEY" URL_SIGNATURE_KEY="$URL_KEY" \
    "$BIN" >>"$TMP/server.log" 2>&1 &
  PID=$!
  wait_ready
}

start_server_limited() { # data files port nofile [extra env k=v ...]
  local data="$1" files="$2" port="$3" nofile="$4"; shift 4
  BASE="http://127.0.0.1:$port"
  ( ulimit -n "$nofile"; exec env "$@" DATA_DIR="$data" FILES_DIR="$files" PORT="$port" HOST=127.0.0.1 \
      SESSION_SIGNING_KEY="$SESSION_KEY" URL_SIGNATURE_KEY="$URL_KEY" \
      "$BIN" ) >>"$TMP/server.log" 2>&1 &
  PID=$!
  wait_ready
}

stop_server() {
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then kill -INT "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; fi
  PID=""
}

write_users() { mkdir -p "$1"; cat > "$1/users.yaml"; }

login() {
  curl -s --max-time 5 -X POST -H 'Content-Type: application/json' \
    -d "{\"username\":\"$1\",\"password\":\"$2\"}" "$BASE/api/auth" \
    | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("token",""))
except Exception: print("")'
}

favorite_flags() { # token → "[True, False, ...]"
  curl -s --max-time 5 -H "Authorization: Bearer $1" "$BASE/api/files" \
    | python3 -c 'import json,sys;print([f["is_favorite"] for f in json.load(sys.stdin)["files"]])'
}

echo "== 准备：构建被测二进制 =="
( cd "$REPO" && go build -o "$BIN" . ) || { echo "构建失败"; exit 1; }

# 公共测试数据：一个小的可下载文件
setup_basic() { # dir
  local d="$1"
  mkdir -p "$d/data" "$d/files/sub"
  printf 'hello world' > "$d/files/sub/a.txt"
  write_users "$d/data" <<'EOF'
users:
  - name: admin
    password: admin_password_0123456789
    permissions: [read, fav]
    access: ["/"]
EOF
}
setup_basic "$TMP/basic"

echo
echo "== 缺陷1（REVIEW F1）. /api/share 与 /api/download-url 每次请求泄漏一个文件句柄（openFile 返回值未 Close） =="
PORT=$(free_port)
start_server "$TMP/basic/data" "$TMP/basic/files" "$PORT" || exit 1
TOKEN=$(login admin admin_password_0123456789)
PID_START=$PID
FD_BEFORE=$(ls "/proc/$PID/fd" | wc -l)
curl -s -o /dev/null -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"path":"sub/a.txt","ttl":"10m"}' "$BASE/api/share"
LEAKED=$(ls -l "/proc/$PID/fd" 2>/dev/null | grep -c "$TMP/basic/files/sub/a.txt")
check_ge "缺陷1 一次 /api/share 后在进程 fd 表里看到被打开的目标文件" 1 "$LEAKED"
for _ in $(seq 1 300); do
  curl -s -o /dev/null -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
    -d '{"path":"sub/a.txt","ttl":"10m"}' "$BASE/api/share"
done
FD_AFTER=$(ls "/proc/$PID/fd" | wc -l)
echo "      单请求泄漏可见；300 次串行请求后 fd：$FD_BEFORE -> $FD_AFTER（GC 会关掉一部分，但增长可见）"
check_ge "缺陷1 300 次串行请求后 fd 数增长" $((FD_BEFORE + 1)) "$FD_AFTER"
stop_server

# 低 ulimit + 并发爆发：泄漏的句柄会先把进程的 fd 配额吃光，业务请求 500、accept 也开始失败
PORT=$(free_port)
start_server_limited "$TMP/basic/data" "$TMP/basic/files" "$PORT" 48 || exit 1
TOKEN=$(login admin admin_password_0123456789)
seq 1 200 | xargs -P 200 -I{} curl -s -o /dev/null -w '%{http_code}\n' \
  -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"path":"sub/a.txt","ttl":"10m"}' "$BASE/api/share" > "$TMP/codes.txt"
NON200=$(grep -vc '^200$' "$TMP/codes.txt" || true)
echo "      ulimit -n 48 + 200 并发：状态码分布 $(sort "$TMP/codes.txt" | uniq -c | tr '\n' ' ')"
check_ge "缺陷1 并发爆发下出现非 200 响应" 1 "$NON200"
ENFILE=$(grep -c "too many open files" "$TMP/server.log" || true)
check_ge "缺陷1 服务日志出现 too many open files" 1 "$ENFILE"
stop_server

echo
echo "== 缺陷2（REVIEW F2）. FILES_DIR 里单个目录不可读 → 整个 /api/files 500，而 /api/storage 仍报 healthy:true =="
rm -rf "$TMP/unread"; setup_basic "$TMP/unread"; mkdir -p "$TMP/unread/files/secret"; printf 'x' > "$TMP/unread/files/secret/s.txt"
chmod 000 "$TMP/unread/files/secret"
PORT=$(free_port)
start_server "$TMP/unread/data" "$TMP/unread/files" "$PORT" || exit 1
TOKEN=$(login admin admin_password_0123456789)
LIST_CODE=$(curl -s -o "$TMP/list.body" -w '%{http_code}' -H "Authorization: Bearer $TOKEN" "$BASE/api/files")
check_eq "缺陷2 一个子目录不可读时 /api/files" 500 "$LIST_CODE"
STORAGE=$(curl -s -H "Authorization: Bearer $TOKEN" "$BASE/api/storage")
check_contains "缺陷2 同一时刻 /api/storage 仍报 healthy" '"healthy":true' "$STORAGE"
chmod 755 "$TMP/unread/files/secret"
check_eq "缺陷2 目录权限恢复后 /api/files" 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $TOKEN" "$BASE/api/files")"
stop_server

echo
echo "== 缺陷3（REVIEW F5）. 收藏写盘失败：接口回 500，但内存态已翻转；列表显示已收藏，重启后丢失 =="
rm -rf "$TMP/fav"; setup_basic "$TMP/fav"
PORT=$(free_port)
start_server "$TMP/fav/data" "$TMP/fav/files" "$PORT" || exit 1
TOKEN=$(login admin admin_password_0123456789)
chmod 500 "$TMP/fav/data/favorites"
FAV_CODE=$(curl -s -o "$TMP/fav.body" -w '%{http_code}' -X PUT -H "Authorization: Bearer $TOKEN" \
  "$BASE/api/favorites?path=sub%2Fa.txt")
check_eq "缺陷3 收藏目录只读时 PUT /api/favorites" 500 "$FAV_CODE"
check_contains "缺陷3 错误文案" "保存收藏失败" "$(cat "$TMP/fav.body")"
check_eq "缺陷3 随后列表被内存态翻成已收藏" "[True]" "$(favorite_flags "$TOKEN")"
[ -e "$TMP/fav/data/favorites/admin.json" ] && bad "缺陷3 收藏文件意外落盘" || ok "缺陷3 收藏文件没有落盘"
chmod 700 "$TMP/fav/data/favorites"
stop_server
PORT=$(free_port)
start_server "$TMP/fav/data" "$TMP/fav/files" "$PORT" || exit 1
TOKEN=$(login admin admin_password_0123456789)
check_eq "缺陷3 重启后收藏回到未收藏（未持久化）" "[False]" "$(favorite_flags "$TOKEN")"
stop_server

echo
echo "== 缺陷4（REVIEW F4）. 旧布局 DATA_DIR 被静默忽略：favorites.json / blobs/ 不读、不提示（升级路径无文档） =="
rm -rf "$TMP/upgrade"; mkdir -p "$TMP/upgrade/data/favorites" "$TMP/upgrade/files/sub" "$TMP/upgrade/data/blobs"
printf 'hello' > "$TMP/upgrade/files/sub/a.txt"
printf '{"paths":["sub/a.txt"]}' > "$TMP/upgrade/data/favorites.json"
printf 'old-blob' > "$TMP/upgrade/data/blobs/deadbeef"
write_users "$TMP/upgrade/data" <<'EOF'
users:
  - name: admin
    password: admin_password_0123456789
    permissions: [read, fav]
    access: ["/"]
EOF
PORT=$(free_port)
LOG_MARK=$(wc -l < "$TMP/server.log")
start_server "$TMP/upgrade/data" "$TMP/upgrade/files" "$PORT" || exit 1
TOKEN=$(login admin admin_password_0123456789)
check_eq "缺陷4 旧 favorites.json 的收藏没有出现在列表" "[False]" "$(favorite_flags "$TOKEN")"
check_eq "缺陷4 旧 favorites.json 仍原样躺在 DATA_DIR（未被读取/迁移）" "yes" "$([ -e "$TMP/upgrade/data/favorites.json" ] && echo yes)"
HINT=$(tail -n +$((LOG_MARK + 1)) "$TMP/server.log" | grep -ciE 'favorites\.json|legacy|blobs|旧布局' || true)
check_eq "缺陷4 启动日志里没有任何旧布局提示" 0 "$HINT"
stop_server

echo
echo "== 缺陷5（REVIEW F3）. 慢速下载占满静态闸门 → 页面/静态资源整体排队（/livez、/api 不受影响） =="
rm -rf "$TMP/slow"; setup_basic "$TMP/slow"
head -c 8000000 /dev/zero > "$TMP/slow/files/big.bin"
PORT=$(free_port)
start_server "$TMP/slow/data" "$TMP/slow/files" "$PORT" MAX_STATIC_CONCURRENCY=2 || exit 1
TOKEN=$(login admin admin_password_0123456789)
HOME_BEFORE=$(curl -s -o /dev/null --max-time 2 -w '%{http_code}' "$BASE/")
check_eq "缺陷5 基线：页面可打开" 200 "$HOME_BEFORE"
URL=$(curl -s -H "Authorization: Bearer $TOKEN" "$BASE/api/download-url?path=big.bin" \
  | python3 -c 'import json,sys;print(json.load(sys.stdin)["url"])')
python3 - "$BASE" "$URL" <<'PY' &
import socket, sys, time, urllib.parse
base, url = sys.argv[1], sys.argv[2]
u = urllib.parse.urlsplit(base)
socks = []
for _ in range(2):
    s = socket.create_connection((u.hostname, u.port))
    s.sendall(f"GET {url} HTTP/1.1\r\nHost: {u.hostname}:{u.port}\r\n\r\n".encode())
    socks.append(s)
time.sleep(8)
for s in socks:
    s.close()
PY
SLOW=$!
sleep 1
HOME_CODE=$(curl -s -o /dev/null --max-time 3 -w '%{http_code}' "$BASE/")
LIVEZ=$(curl -s -o /dev/null --max-time 2 -w '%{http_code}' "$BASE/livez")
APICODE=$(curl -s -o /dev/null --max-time 3 -w '%{http_code}' -H "Authorization: Bearer $TOKEN" "$BASE/api/files")
echo "      2 个慢速 /s 下载占用静态闸门时：页面=$HOME_CODE（超时为 000） livez=$LIVEZ api/files=$APICODE"
check_eq "缺陷5 慢速下载占满静态闸门时页面请求超时" 000 "$HOME_CODE"
check_eq "缺陷5 /livez 不受影响" 200 "$LIVEZ"
check_eq "缺陷5 /api/files 不受影响" 200 "$APICODE"
wait $SLOW 2>/dev/null
sleep 0.5
check_eq "缺陷5 慢速连接释放后页面恢复" 200 "$(curl -s -o /dev/null --max-time 3 -w '%{http_code}' "$BASE/")"
stop_server

echo
echo "== 缺陷6（REVIEW F10）. 扫描结果与路由/路径校验不一致：列表里可见但永远打不开 / 下载不了的条目 =="
rm -rf "$TMP/edge"; mkdir -p "$TMP/edge/data" "$TMP/edge/files/auth" "$TMP/edge/files/assets" \
  "$TMP/edge/files/报告.html" "$TMP/edge/files/normal" "$TMP/edge/files/api" "$TMP/edge/files/s" \
  "$TMP/edge/files/livez" "$TMP/edge/files/readyz" "$TMP/edge/files/favicon.svg"
for d in auth assets 报告.html normal api s livez readyz favicon.svg; do printf 'x' > "$TMP/edge/files/$d/x.txt"; done
printf 'backslash' > "$TMP/edge/files/a\\b.txt"
write_users "$TMP/edge/data" <<'EOF'
users:
  - name: admin
    password: admin_password_0123456789
    permissions: [read, fav]
    access: ["/"]
EOF
PORT=$(free_port)
start_server "$TMP/edge/data" "$TMP/edge/files" "$PORT" || exit 1
TOKEN=$(login admin admin_password_0123456789)
LIST=$(curl -s -H "Authorization: Bearer $TOKEN" "$BASE/api/files")
EDGE_GROUPS=$(printf '%s' "$LIST" | python3 -c 'import json,sys;print(sorted(g["path"] for g in json.load(sys.stdin)["groups"]))')
echo "      列表里的分组：$EDGE_GROUPS"
check_contains "缺陷6 目录 auth 出现在列表" "auth" "$EDGE_GROUPS"
check_contains "缺陷6 目录 报告.html 出现在列表" "报告.html" "$EDGE_GROUPS"
AUTH_BODY=$(curl -s --max-time 3 "$BASE/auth" | head -c 40 | tr -d '\n')
check_contains "缺陷6 /auth 被登录页抢占（不是目录 auth 的页面）" "doctype" "$AUTH_BODY"
check_eq "缺陷6 目录 assets → 404" 404 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/assets")"
check_eq "缺陷6 目录 livez 被探针占用（空响应体）" 0 "$(curl -s --max-time 3 "$BASE/livez" | wc -c | tr -d ' ')"
check_eq "缺陷6 目录 readyz 被探针占用（空响应体）" 0 "$(curl -s --max-time 3 "$BASE/readyz" | wc -c | tr -d ' ')"
check_eq "缺陷6 目录 favicon.svg 被静态文件占用" "image/svg+xml" "$(curl -s -o /dev/null -w '%{content_type}' "$BASE/favicon.svg")"
check_eq "缺陷6 目录 api 被接口路由占用（307 到 /api/）" 307 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api")"
check_eq "缺陷6 目录 s 被下载路由占用（307 到 /s/）" 307 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/s")"
check_eq "缺陷6 目录 报告.html → 404" 404 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/%E6%8A%A5%E5%91%8A.html")"
BACKSLASH_ID=$(printf '%s' "$LIST" | python3 -c 'import json,sys;print([f["id"] for f in json.load(sys.stdin)["files"] if "\\" in f["id"]][0])')
echo "      列表里的反斜杠文件名：$BACKSLASH_ID"
DL=$(curl -s -o "$TMP/bs.body" -w '%{http_code}' -H "Authorization: Bearer $TOKEN" \
  --get --data-urlencode "path=$BACKSLASH_ID" "$BASE/api/download-url")
check_eq "缺陷6 反斜杠文件的下载地址" 400 "$DL"
check_contains "缺陷6 反斜杠文件下载错误文案" "文件路径无效" "$(cat "$TMP/bs.body")"
stop_server

echo
echo "== 缺陷7（REVIEW F6）. 并发 /readyz 互相删除固定名探针文件，间歇 503 =="
PORT=$(free_port)
start_server "$TMP/basic/data" "$TMP/basic/files" "$PORT" || exit 1
ROUND_BAD=0
for _ in $(seq 1 3); do
  LOG_READY=$(wc -l < "$TMP/server.log")
  seq 1 20 | xargs -P 20 -I{} curl -s -o /dev/null -w '%{http_code}\n' "$BASE/readyz" > "$TMP/readyz.txt"
  BAD=$(grep -vc '^200$' "$TMP/readyz.txt" || true)
  echo "      20 并发的状态码分布：$(sort "$TMP/readyz.txt" | uniq -c | tr '\n' ' ')"
  ROUND_BAD=$((ROUND_BAD + BAD))
  tail -n +$((LOG_READY + 1)) "$TMP/server.log" | grep -c 'remove data dir probe' > /dev/null
done
check_ge "缺陷7 并发 /readyz 出现非 200（探针文件互删竞态）" 1 "$ROUND_BAD"
HINT_READY=$(grep -c 'remove data dir probe' "$TMP/server.log" || true)
check_ge "缺陷7 日志出现 remove data dir probe 失败" 1 "$HINT_READY"
stop_server

echo
echo "== 结果：PASS=$PASS FAIL=$FAIL =="
[ "$FAIL" -eq 0 ]
