#!/usr/bin/env bash
set -euo pipefail

# OpenViking 一键部署（非 Docker）
# - 安装/检查 Python3
# - 创建 venv 并安装 openviking
# - 写入 ov.conf（从环境变量读取模型与密钥）
# - 对已安装的 openviking 做必要的兼容补丁
# - 启动 openviking-server（后台运行，输出日志到文件）

usage() {
  cat <<'EOF'
用法：
  ./deploy_remote.sh [--host 0.0.0.0] [--port 1933] [--workdir ~/.openviking] [--config /path/to/ov.conf] [--no-start]

必需环境变量（建议在远程机先 export）：
  OPENVIKING_API_KEY           OpenAI 兼容服务 API Key（embedding + VLM 通用）
  OPENVIKING_API_BASE          OpenAI 兼容服务 Base URL（例如 http://dev1.bytedance.net:8000/v1）

可选环境变量：
  OPENVIKING_EMBED_MODEL       embedding 模型名（默认 bge-m3:latest）
  OPENVIKING_EMBED_DIM         embedding 维度（默认 1024）
  OPENVIKING_VLM_MODEL         VLM 模型名（默认 gemini-3-pro）

示例：
  export OPENVIKING_API_KEY='***'
  export OPENVIKING_API_BASE='http://dev1.bytedance.net:8000/v1'
  bash deploy_remote.sh --host 0.0.0.0 --port 1933

  # 使用已有 ov.conf（例如从本地拷贝到远程）
  bash deploy_remote.sh --workdir /home/daimao/app/OpenViking/.openviking --config /home/daimao/app/OpenViking/ov.conf

停止：
  cat ~/.openviking/server.pid | xargs kill
查看日志：
  tail -f ~/.openviking/server.log
EOF
}

HOST="127.0.0.1"
PORT="1933"
WORKDIR="$HOME/.openviking"
NO_START=0
EXTERNAL_CONFIG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="$2"; shift 2;;
    --port) PORT="$2"; shift 2;;
    --workdir) WORKDIR="$2"; shift 2;;
    --config) EXTERNAL_CONFIG="$2"; shift 2;;
    --no-start) NO_START=1; shift 1;;
    -h|--help) usage; exit 0;;
    *) echo "未知参数：$1"; usage; exit 2;;
  esac
done

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "缺少命令：$1"; exit 1; }
}

python_ge_310() {
  python3 - <<'PY'
import sys
ok = (sys.version_info.major, sys.version_info.minor) >= (3, 10)
print('1' if ok else '0')
PY
}

ensure_python() {
  if command -v python3 >/dev/null 2>&1; then
    return
  fi
  echo "未找到 python3，尝试安装..."
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y python3 python3-venv python3-pip
  elif command -v yum >/dev/null 2>&1; then
    sudo yum install -y python3 python3-pip || sudo yum install -y python39 python39-pip
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y python3 python3-pip
  else
    echo "无法自动安装 python3（未检测到 apt/yum/dnf），请手动安装 python3 + pip 后重试。"
    exit 1
  fi
}

ensure_python_venv_support() {
  # Some minimal Python installs (often on Debian/Ubuntu) ship without ensurepip,
  # causing `python3 -m venv` to fail. Detect and install the right package.
  if python3 - <<'PY' >/dev/null 2>&1
import importlib
importlib.import_module('ensurepip')
PY
  then
    return
  fi

  echo "检测到当前 python3 缺少 ensurepip/venv 支持，尝试安装 python3-venv..."
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y python3-venv python3-pip
  elif command -v yum >/dev/null 2>&1; then
    sudo yum install -y python3-venv python3-pip || true
  elif command -v dnf >/dev/null 2>&1; then
    sudo dnf install -y python3-venv python3-pip || true
  else
    echo "无法自动安装 python3-venv（未检测到 apt/yum/dnf）。请手动安装后重试：python3-venv / python3-pip"
    exit 1
  fi
}

ensure_miniconda_python() {
  # Install a self-contained Python>=3.10 via Miniconda for older distros (e.g., Debian 10).
  need_cmd uname
  local arch
  arch="$(uname -m)"
  if [[ "$arch" != "x86_64" ]]; then
    echo "当前架构 $arch 暂不支持自动安装 Miniconda（仅支持 x86_64）。"
    exit 1
  fi

  local conda_root="$WORKDIR/miniconda"
  local conda_bin="$conda_root/bin/conda"
  local env_prefix="$WORKDIR/py"

  if [[ ! -x "$conda_bin" ]]; then
    echo "Python 版本过低，准备安装 Miniconda 到：$conda_root" >&2
    local installer="$WORKDIR/miniconda.sh"
    local url="https://repo.anaconda.com/miniconda/Miniconda3-latest-Linux-x86_64.sh"

    if command -v curl >/dev/null 2>&1; then
      curl -fsSL "$url" -o "$installer"
    elif command -v wget >/dev/null 2>&1; then
      wget -qO "$installer" "$url"
    else
      echo "缺少下载工具 curl/wget，无法下载 Miniconda。"
      exit 1
    fi

    bash "$installer" -b -p "$conda_root" >&2
  fi

  if [[ ! -x "$env_prefix/bin/python" ]]; then
    echo "创建 Python 环境（prefix）：$env_prefix" >&2
    "$conda_bin" create -y -p "$env_prefix" python=3.12 pip >/dev/null
  fi

  echo "$env_prefix/bin/python"
}

ensure_env() {
  : "${OPENVIKING_API_KEY:?请先设置环境变量 OPENVIKING_API_KEY}"
  : "${OPENVIKING_API_BASE:?请先设置环境变量 OPENVIKING_API_BASE}"
}

mkdir -p "$WORKDIR"

ensure_python
need_cmd python3

PY_BIN="python3"
PIP_BIN="python3 -m pip"
SERVER_BIN=""

if [[ "$(python_ge_310)" != "1" ]]; then
  PY_BIN="$(ensure_miniconda_python)"
  PIP_BIN="$PY_BIN -m pip"
  SERVER_BIN="$(dirname "$PY_BIN")/openviking-server"
else
  ensure_python_venv_support
fi

if [[ "$NO_START" -eq 0 ]] && [[ -z "$EXTERNAL_CONFIG" ]]; then
  ensure_env
fi

EMBED_MODEL="${OPENVIKING_EMBED_MODEL:-bge-m3:latest}"
EMBED_DIM="${OPENVIKING_EMBED_DIM:-1024}"
VLM_MODEL="${OPENVIKING_VLM_MODEL:-gemini-3-pro}"

CONF_FILE="$WORKDIR/ov.conf"
LOG_FILE="$WORKDIR/server.log"
PID_FILE="$WORKDIR/server.pid"

VENV_DIR="$WORKDIR/venv"

if [[ "$PY_BIN" == "python3" ]]; then
  if [[ ! -d "$VENV_DIR" ]]; then
    echo "创建虚拟环境：$VENV_DIR"
    python3 -m venv "$VENV_DIR"
  fi
  PY_BIN="$VENV_DIR/bin/python"
  PIP_BIN="$VENV_DIR/bin/pip"
  SERVER_BIN="$VENV_DIR/bin/openviking-server"
fi

$PIP_BIN install --upgrade pip setuptools wheel >/dev/null

echo "安装/升级 openviking..."
$PIP_BIN install -U openviking >/dev/null

if [[ -n "$EXTERNAL_CONFIG" ]]; then
  if [[ ! -f "$EXTERNAL_CONFIG" ]]; then
    echo "未找到 --config 指定的文件：$EXTERNAL_CONFIG"
    exit 1
  fi
  CONF_FILE="$EXTERNAL_CONFIG"
  echo "使用外部配置：$CONF_FILE"
elif [[ "$NO_START" -eq 0 ]]; then
  echo "写入配置：$CONF_FILE"
  cat >"$CONF_FILE" <<EOF
{
  "server": {
    "host": "${HOST}",
    "port": ${PORT},
    "root_api_key": null,
    "cors_origins": ["*"]
  },
  "storage": {
    "workspace": "${WORKDIR}/data",
    "vectordb": {
      "name": "context",
      "backend": "local",
      "project": "default",
      "volcengine": {"region": "cn-beijing", "ak": null, "sk": null}
    },
    "agfs": {"port": 1833, "log_level": "warn", "backend": "local", "timeout": 10, "retry_times": 3, "s3": {"bucket": null, "region": null, "access_key": null, "secret_key": null, "endpoint": null, "prefix": "", "use_ssl": true}}
  },
  "embedding": {
    "dense": {
      "model": "${EMBED_MODEL}",
      "api_key": "${OPENVIKING_API_KEY}",
      "api_base": "${OPENVIKING_API_BASE}",
      "dimension": ${EMBED_DIM},
      "provider": "openai",
      "input": "text"
    }
  },
  "vlm": {
    "model": "${VLM_MODEL}",
    "api_key": "${OPENVIKING_API_KEY}",
    "api_base": "${OPENVIKING_API_BASE}",
    "temperature": 0.0,
    "max_retries": 2,
    "provider": "openai",
    "thinking": false
  },
  "rerank": {"ak": null, "sk": null, "host": "api-vikingdb.vikingdb.cn-beijing.volces.com", "model_name": "doubao-seed-rerank", "model_version": "251028", "threshold": 0.1},
  "auto_generate_l0": true,
  "auto_generate_l1": true,
  "default_search_mode": "thinking",
  "default_search_limit": 3,
  "enable_memory_decay": true,
  "memory_decay_check_interval": 3600,
  "log": {"level": "INFO", "format": "%(asctime)s - %(name)s - %(levelname)s - %(message)s", "output": "stdout", "rotation": true, "rotation_days": 3, "rotation_interval": "midnight"}
}
EOF
else
  echo "--no-start：跳过配置写入（缺少 OPENVIKING_API_KEY / OPENVIKING_API_BASE 时可用于只做安装准备）"
fi

echo "应用兼容补丁（避免 ResourceContentType.UNKNOWN 崩溃）..."
$PY_BIN - <<'PY'
import io
import os
import re
import sys

try:
    import openviking.utils.embedding_utils as eu
except Exception as e:
    print(f"导入 openviking 失败：{e}")
    sys.exit(1)

path = eu.__file__
with open(path, 'r', encoding='utf-8') as f:
    s = f.read()

# 1) 如果仍然有 UNKNOWN，替换为 BINARY
s2 = s.replace('ResourceContentType.UNKNOWN', 'ResourceContentType.BINARY')

# 2) 如果存在 return ResourceContentType.BINARY 则不重复处理
if s2 != s:
    with open(path, 'w', encoding='utf-8') as f:
        f.write(s2)
    print(f"patched: {path}")
else:
    print(f"skip patch (already ok): {path}")
PY

if [[ "$NO_START" -eq 1 ]]; then
  echo "已完成安装准备（未启动服务：--no-start）。"
  echo "下一步：在同一台机器设置环境变量后重新运行（不带 --no-start）即可写入配置并启动服务。"
  exit 0
fi

if [[ -f "$PID_FILE" ]]; then
  OLD_PID="$(cat "$PID_FILE" || true)"
  if [[ -n "$OLD_PID" ]] && kill -0 "$OLD_PID" >/dev/null 2>&1; then
    echo "检测到旧进程 ${OLD_PID}，先停止..."
    kill "$OLD_PID" || true
    sleep 1
  fi
fi

echo "启动 openviking-server（后台）：http://${HOST}:${PORT}"
(
  # 让 ov.conf 内的相对路径（如 storage.workspace: ./data）相对于配置文件所在目录解析
  cd "$(dirname "$CONF_FILE")"
  nohup "$SERVER_BIN" --config "$CONF_FILE" >"$LOG_FILE" 2>&1 &
  echo $! >"$PID_FILE"
)

echo "PID: $(cat "$PID_FILE")"
echo "日志: $LOG_FILE"
