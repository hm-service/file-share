#!/usr/bin/env bash
# 契约探针：校验上一轮 F3/F4/F2 的修复、认证/可见范围/签名 URL/i18n 契约。
# 独立实例：临时 DATA_DIR / FILES_DIR + 随机高位端口；结束清理进程与临时目录。
# 只读仓库，不写任何生产文件。PASS 表示「当前行为符合预期/与审查结论一致」。
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
TMP="$(mktemp -d /tmp/fs-contract.XXXXXX)"
BIN="$TMP/app"
PID=""
SESSION_KEY="review_session_signing_key_0123456789"
URL_KEY="review_url_signature_key_0123456789"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); echo "PASS  $*"; }
bad()  { FAIL=$((FAIL + 1)); echo "FAIL  $*"; }
check_eq() { # desc want got
  if [ "$2" = "$3" ]; then ok "$1 :: $3"; else bad "$1 :: want=$2 got=$3"; fi
}
check_contains() { # desc needle haystack
  case "$3" in
    *"$2"*) ok "$1 :: 命中「$2」" ;;
    *) bad "$1 :: 未命中「$2」，实际=「$3」" ;;
  esac
}

cleanup() {
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    kill -INT "$PID" 2>/dev/null
    wait "$PID" 2>/dev/null
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

free_port() {
  python3 - <<'PY'
import socket
s = socket.socket()
s.bind(("127.0.0.1", 0))
print(s.getsockname()[1])
s.close()
PY
}

BASE="http://127.0.0.1:0"   # 由 start_server 覆盖

write_users() { # dir yaml-body
  mkdir -p "$1"
  cat > "$1/users.yaml"
}

wait_ready() {
  for _ in $(seq 1 100); do
    if curl -s -o /dev/null --max-time 1 "$BASE/livez"; then return 0; fi
    sleep 0.05
  done
  echo "服务未就绪，日志："; tail -5 "$TMP/server.log"; return 1
}

start_server() { # data files port
  BASE="http://127.0.0.1:$3"
  env DATA_DIR="$1" FILES_DIR="$2" PORT="$3" HOST=127.0.0.1 \
    SESSION_SIGNING_KEY="$SESSION_KEY" \
    URL_SIGNATURE_KEY="$URL_KEY" \
    "$BIN" >>"$TMP/server.log" 2>&1 &
  PID=$!
  wait_ready
}

stop_server() {
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
    kill -INT "$PID" 2>/dev/null
    wait "$PID" 2>/dev/null
  fi
  PID=""
}

# login user pass → 输出 token（失败输出空）
login() {
  curl -s --max-time 5 -X POST -H 'Content-Type: application/json' \
    -d "{\"username\":\"$1\",\"password\":\"$2\"}" "$BASE/api/auth" \
    | python3 -c 'import json,sys
try: print(json.load(sys.stdin).get("token",""))
except Exception: print("")'
}

status_and_body() { # method url token -> "code\tbody"
  curl -s --max-time 5 -o "$TMP/body" -w '%{http_code}' -X "$1" \
    ${3:+-H "Authorization: Bearer $3"} "$2"
  printf '\t%s' "$(cat "$TMP/body")"
}

echo "== 准备：构建被测二进制 =="
( cd "$REPO" && go build -o "$BIN" . ) || { echo "构建失败"; exit 1; }

echo
echo "== A. 启动校验（上一轮 F3/F4） =="
# A1 DATA_DIR 指向普通文件：应当是清晰的 "is not a directory"，不能出现 %!w(<nil>)
mkdir -p "$TMP/a/files"; : > "$TMP/a/notadir"
OUT=$(DATA_DIR="$TMP/a/notadir" FILES_DIR="$TMP/a/files" PORT=1 HOST=127.0.0.1 \
  SESSION_SIGNING_KEY="$SESSION_KEY" URL_SIGNATURE_KEY="$URL_KEY" \
  "$BIN" 2>&1 | head -1)
check_contains "A1 DATA_DIR 是普通文件时错误文案" "is not a directory" "$OUT"
case "$OUT" in *"%!w"*) bad "A1 错误文案出现 %!w(<nil>)";; *) ok "A1 错误文案没有 %!w(<nil>)";; esac

# A2 DATA_DIR 不存在
OUT=$(DATA_DIR="$TMP/a/missing" FILES_DIR="$TMP/a/files" PORT=1 HOST=127.0.0.1 \
  SESSION_SIGNING_KEY="$SESSION_KEY" URL_SIGNATURE_KEY="$URL_KEY" \
  "$BIN" 2>&1 | head -1)
check_contains "A2 DATA_DIR 不存在时错误文案" "is not usable" "$OUT"

# A3 FILES_DIR 不存在
write_users "$TMP/a/data" <<'EOF'
users:
  - name: admin
    password: admin_password_0123456789
    permissions: [read, fav]
    access: ["/"]
EOF
OUT=$(DATA_DIR="$TMP/a/data" FILES_DIR="$TMP/a/nofiles" PORT=1 HOST=127.0.0.1 \
  SESSION_SIGNING_KEY="$SESSION_KEY" URL_SIGNATURE_KEY="$URL_KEY" \
  "$BIN" 2>&1 | head -1)
check_contains "A3 FILES_DIR 不存在时错误文案" "does not exist" "$OUT"

# A4 fav 不带 read：上一轮 F4 的「拒绝非法状态」
write_users "$TMP/a/data2" <<'EOF'
users:
  - name: admin
    password: admin_password_0123456789
    permissions: [fav]
    access: ["/"]
EOF
OUT=$(DATA_DIR="$TMP/a/data2" FILES_DIR="$TMP/a/files" PORT=1 HOST=127.0.0.1 \
  SESSION_SIGNING_KEY="$SESSION_KEY" URL_SIGNATURE_KEY="$URL_KEY" \
  "$BIN" 2>&1 | head -1)
check_contains "A4 permissions:[fav] 启动被拒绝" "fav requires read" "$OUT"

echo
echo "== B. 正常实例：认证 / 列表 / 可见范围 / i18n =="
mkdir -p "$TMP/b/data" "$TMP/b/files/组A/子" "$TMP/b/files/组B" "$TMP/b/files/空目录"
printf 'doc-a' > "$TMP/b/files/组A/a.txt"
printf 'doc-a2' > "$TMP/b/files/组A/子/a2.txt"
printf 'doc-b' > "$TMP/b/files/组B/b.txt"
printf 'root' > "$TMP/b/files/根文件.txt"
printf 'hidden' > "$TMP/b/files/.隐藏.txt"
write_users "$TMP/b/data" <<'EOF'
users:
  - name: admin
    password: admin_password_0123456789
    permissions: [read, fav]
    access: ["/"]
  - name: viewer
    password: viewer_password_0123456789
    permissions: [read]
    access: ["/组A"]
EOF
PORT=$(free_port)
start_server "$TMP/b/data" "$TMP/b/files" "$PORT" || exit 1

TOKEN=$(login admin admin_password_0123456789)
[ -n "$TOKEN" ] && ok "B1 admin 登录拿到 token" || bad "B1 admin 登录失败"
VIEWER=$(login viewer viewer_password_0123456789)
[ -n "$VIEWER" ] && ok "B2 viewer 登录拿到 token" || bad "B2 viewer 登录失败"

# B3 列表：隐藏文件照常展示、空目录也出现在分组里
LIST=$(curl -s --max-time 5 -H "Authorization: Bearer $TOKEN" "$BASE/api/files")
COUNT=$(printf '%s' "$LIST" | python3 -c 'import json,sys;print(len(json.load(sys.stdin)["files"]))')
check_eq "B3 全量列表文件数（含隐藏文件）" 5 "$COUNT"
HAS_HIDDEN=$(printf '%s' "$LIST" | python3 -c 'import json,sys;print(any(".隐藏.txt"==f["id"] for f in json.load(sys.stdin)["files"]))')
check_eq "B3 隐藏文件出现在列表" True "$HAS_HIDDEN"
HAS_EMPTY=$(printf '%s' "$LIST" | python3 -c 'import json,sys;print(any("空目录"==g["path"] for g in json.load(sys.stdin)["groups"]))')
check_eq "B3 空目录出现在分组" True "$HAS_EMPTY"

# B4 i18n：Accept-Language → Content-Language + Vary
HDR=$(curl -s -D - -o /dev/null -H 'Accept-Language: en-US,en;q=0.9' "$BASE/api/nope")
check_contains "B4 Content-Language 跟随 Accept-Language" "en" "$(printf '%s' "$HDR" | grep -i '^Content-Language:' | tr -d '\r')"
check_contains "B4 Vary 含 Accept-Language" "Accept-Language" "$(printf '%s' "$HDR" | grep -i '^Vary:' | tr -d '\r')"
BODY_EN=$(curl -s -H 'Accept-Language: en-US' "$BASE/api/nope")
check_contains "B4 错误体按 Accept-Language 本地化" "Not found" "$BODY_EN"
BODY_ZH=$(curl -s -H 'Accept-Language: zh-CN' "$BASE/api/nope")
check_contains "B4 中文错误体" "资源不存在" "$BODY_ZH"

# B5 viewer 只能看到 /组A 子树 + 祖先链
VLIST=$(curl -s --max-time 5 -H "Authorization: Bearer $VIEWER" "$BASE/api/files")
VCHECK=$(printf '%s' "$VLIST" | python3 -c '
import json,sys
d=json.load(sys.stdin)
files=sorted(f["id"] for f in d["files"])
groups=sorted(g["path"] for g in d["groups"])
print(files, groups)')
check_eq "B5 viewer 可见文件与分组（含祖先链、不含组B）" "['组A/a.txt', '组A/子/a2.txt'] ['组A', '组A/子']" "$VCHECK"
SIGHT=$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $VIEWER" "$BASE/api/download-url?path=%E7%BB%84B/b.txt")
check_eq "B5 viewer 给不可见文件签下载地址" 404 "$SIGHT"
FAVOUT=$(curl -s -o /dev/null -w '%{http_code}' -X PUT -H "Authorization: Bearer $VIEWER" "$BASE/api/favorites?path=%E7%BB%84A/a.txt")
check_eq "B5 无 fav 权限的 viewer 收藏" 403 "$FAVOUT"

# B6 收藏收藏 → 列表标记 → 取消
curl -s -o /dev/null -X PUT -H "Authorization: Bearer $TOKEN" "$BASE/api/favorites?path=%E7%BB%84A/a.txt"
FAV=$(curl -s -H "Authorization: Bearer $TOKEN" "$BASE/api/files" | python3 -c 'import json,sys;print([f["is_favorite"] for f in json.load(sys.stdin)["files"] if f["id"]=="组A/a.txt"][0])')
check_eq "B6 收藏后列表 is_favorite" True "$FAV"
FAVFILE=$(cat "$TMP/b/data/favorites/admin.json" 2>/dev/null || echo missing)
check_contains "B6 收藏落盘 DATA_DIR/favorites/admin.json" "组A/a.txt" "$FAVFILE"
curl -s -o /dev/null -X DELETE -H "Authorization: Bearer $TOKEN" "$BASE/api/favorites?path=%E7%BB%84A/a.txt"
FAV=$(curl -s -H "Authorization: Bearer $TOKEN" "$BASE/api/files" | python3 -c 'import json,sys;print([f["is_favorite"] for f in json.load(sys.stdin)["files"] if f["id"]=="组A/a.txt"][0])')
check_eq "B6 取消收藏后列表 is_favorite" False "$FAV"

echo
echo "== C. 签名 URL（/api/share、/api/download-url、/s/）：状态码、HEAD、Range、过期 =="
SHARE=$(curl -s -X POST -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"path":"组A/a.txt","ttl":"10m"}' "$BASE/api/share" | python3 -c 'import json,sys;print(json.load(sys.stdin)["url"])')
check_contains "C1 分享 URL 形状" "/s/" "$SHARE"
check_eq "C2 分享链接匿名 GET" 200 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE$SHARE")"
check_eq "C3 分享链接 HEAD" 200 "$(curl -s -o /dev/null -I -w '%{http_code}' "$BASE$SHARE")"
check_eq "C4 Range 请求" 206 "$(curl -s -o /dev/null -w '%{http_code}' -H 'Range: bytes=0-1' "$BASE$SHARE")"
TAMPERED=$(printf '%s' "$SHARE" | sed 's/sig=/sig=x/')
check_eq "C5 篡改签名" 403 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE$TAMPERED")"
check_eq "C6 没有签名" 404 "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/s/%E7%BB%84A/a.txt")"
check_eq "C7 非法 ttl" 400 "$(curl -s -o /dev/null -w '%{http_code}' -X POST -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' -d '{"path":"组A/a.txt","ttl":"5y"}' "$BASE/api/share")"
# C8 用密钥自己签一个已过期的 URL：签名合法、exp 已过 → 401 download.expired
EXPIRED=$(python3 - "$BASE" <<'PY'
import base64, hashlib, hmac, sys
key = b"review_url_signature_key_0123456789"
path = "/s/%E7%BB%84A/a.txt"
exp = 1
sig = base64.urlsafe_b64encode(hmac.new(key, f"v1|GET|{path}|{exp}".encode(), hashlib.sha256).digest()).rstrip(b"=").decode()
print(f"{path}?sig={sig}&exp={exp}")
PY
)
EXPCODE=$(curl -s -o /dev/null -w '%{http_code}' "$BASE$EXPIRED")
check_eq "C8 合法签名但已过期" 401 "$EXPCODE"
check_contains "C8 过期文案按 Accept-Language（默认中文）" "已过期" "$(curl -s "${BASE}${EXPIRED}")"
check_eq "C9 POST /s/ 的 405" 405 "$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE$SHARE")"
ALLOW=$(curl -s -D - -o /dev/null -X POST "$BASE$SHARE" | grep -i '^Allow:' | tr -d '\r')
check_contains "C9 405 的 Allow 头" "GET" "$ALLOW"

stop_server

echo
echo "== D. 并发/边界快速核对 =="
# D1 会话过期与用户被删除：换一份用户表重启，旧 token 失效
write_users "$TMP/b/data" <<'EOF'
users:
  - name: admin
    password: admin_password_0123456789
    permissions: [read, fav]
    access: ["/"]
EOF
PORT=$(free_port)
start_server "$TMP/b/data" "$TMP/b/files" "$PORT" || exit 1
check_eq "D1 删掉 viewer 后旧 token" 401 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $VIEWER" "$BASE/api/files")"
check_eq "D2 旧 admin token（同一把密钥）仍有效" 200 "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer $TOKEN" "$BASE/api/files")"
# D3 请求体上限
BIG=$(python3 -c 'print("a"*70000)')
check_eq "D3 超过 64KiB 的 JSON body" 413 "$(curl -s -o /dev/null -w '%{http_code}' -X POST \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  --data-binary "{\"path\":\"$BIG\"}" "$BASE/api/share")"
stop_server

echo
echo "== 结果：PASS=$PASS FAIL=$FAIL =="
[ "$FAIL" -eq 0 ]
