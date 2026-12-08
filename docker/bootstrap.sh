#!/bin/sh
# 空库初始化：建一个管理员（幂等，可重复执行）。
#
# 生产机首次 `docker compose up -d` 之后跑一次：
#   sh docker/bootstrap.sh
#
# 只建 1 个 admin。其余账号、用户、组、ACL 按需再用 ov 命令添加。
#
# 可用环境变量（默认从仓库根 .env 读取）：
#   OPENVIKING_ROOT_API_KEY  ROOT key，只用于 /api/v1/admin/*（必填）
#   OV_BASE_URL              服务地址，默认 http://127.0.0.1:1933
#   OV_ACCOUNT               账号，默认 default
#   OV_ADMIN_USER            管理员用户，默认 admin
#   OV_KEY_SEED              确定性 seed；真正要创建时才生成并追加到 .env
#
# seed 的用途：user key = base64url(account) + "." + base64url(user) + "." +
# base64url(sha256(user + "\0" + seed))。留着 seed 就能在任何时候离线重算 key，
# 不依赖明文（实例开着 Argon2id，明文只有创建那一次能拿到）。seed 泄露等于该
# 实例所有用户的 key 都可推算，按 root key 的规格保管。
set -eu

REPO_ROOT=$(cd "$(dirname "$0")/.." && pwd)
ENV_FILE="${OV_ENV_FILE:-$REPO_ROOT/.env}"
if [ -f "$ENV_FILE" ]; then
    set -a
    . "$ENV_FILE"
    set +a
fi

BASE_URL="${OV_BASE_URL:-http://127.0.0.1:1933}"
ACCOUNT="${OV_ACCOUNT:-default}"
ADMIN_USER="${OV_ADMIN_USER:-admin}"

if [ -z "${OPENVIKING_ROOT_API_KEY:-}" ]; then
    echo "错误：OPENVIKING_ROOT_API_KEY 为空。" >&2
    echo "  先填 ${ENV_FILE}：OPENVIKING_ROOT_API_KEY=\$(openssl rand -hex 32)" >&2
    exit 1
fi

# 等 /ready 就绪，避免刚 up -d 就建账号打到未初始化状态
i=0
while [ "$i" -lt 60 ]; do
    if curl -fsS -o /dev/null "$BASE_URL/ready" 2>/dev/null; then
        break
    fi
    i=$((i + 1))
    sleep 2
done
if [ "$i" -ge 60 ]; then
    echo "错误：${BASE_URL}/ready 在 120 秒内未就绪，先看 docker compose logs openviking" >&2
    exit 1
fi

# 只在真的要创建时才碰 seed：重复执行不会往 .env 里塞第二个 seed
ensure_seed() {
    SEED="${OV_KEY_SEED:-}"
    if [ -n "$SEED" ]; then
        return 0
    fi
    SEED=$(openssl rand -hex 32)
    if [ -f "$ENV_FILE" ]; then
        printf '\n# bootstrap 生成：用于离线重算管理员 key，勿删勿泄（等同凭据）\nOV_KEY_SEED=%s\n' \
            "$SEED" >>"$ENV_FILE"
        echo "已生成 OV_KEY_SEED 并追加到 ${ENV_FILE}"
    else
        echo "已生成 OV_KEY_SEED（未落盘，请立即自行保存）：$SEED"
    fi
}

auth="-H X-API-Key:$OPENVIKING_ROOT_API_KEY"

code=$(curl -sS -o /dev/null -w '%{http_code}' $auth "$BASE_URL/api/v1/admin/accounts/$ACCOUNT")

if [ "$code" = "404" ]; then
    ensure_seed
    body=$(printf '{"account_id":"%s","admin_user_id":"%s","seed":"%s"}' "$ACCOUNT" "$ADMIN_USER" "$SEED")
    resp=$(curl -sS $auth -H 'Content-Type: application/json' -d "$body" \
        "$BASE_URL/api/v1/admin/accounts")
    action="新建账号与管理员"
elif [ "$code" = "200" ]; then
    ucode=$(curl -sS -o /dev/null -w '%{http_code}' $auth \
        "$BASE_URL/api/v1/admin/accounts/$ACCOUNT/users/$ADMIN_USER")
    if [ "$ucode" = "200" ]; then
        echo "已存在：account=$ACCOUNT user=${ADMIN_USER}，无需重复创建。"
        exit 0
    fi
    ensure_seed
    body=$(printf '{"user_id":"%s","role":"admin","seed":"%s"}' "$ADMIN_USER" "$SEED")
    resp=$(curl -sS $auth -H 'Content-Type: application/json' -d "$body" \
        "$BASE_URL/api/v1/admin/accounts/$ACCOUNT/users")
    action="在已有账号中新建管理员"
else
    echo "错误：查询 account=${ACCOUNT} 返回 HTTP ${code}（401 = root key 不对，503 = 服务未就绪）" >&2
    exit 1
fi

key=$(printf '%s' "$resp" | python3 -c 'import json,sys
d = json.load(sys.stdin)
r = d.get("result") or d
print(r.get("user_key") or "")')

if [ -z "$key" ]; then
    echo "错误：响应里没有 user_key，原始响应如下：" >&2
    printf '%s\n' "$resp" >&2
    exit 1
fi

echo
echo "${action} 完成：account=${ACCOUNT} user=${ADMIN_USER} role=admin"
echo "user key（只显示这一次，写进客户端或 agent vault，不要贴聊天/提交 git）："
echo "  $key"
echo
printf '自检：\n'
printf "  curl -s -o /dev/null -w '%%{http_code}\\\\n' -H 'X-API-Key: <上面这把>' \\\\\n"
printf "    '%s/api/v1/fs/ls?uri=viking://resources'   # 期望 200\n" "$BASE_URL"
