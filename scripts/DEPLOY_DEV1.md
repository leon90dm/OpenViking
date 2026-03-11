# dev1 部署说明（非 Docker）

目标：在 `dev1:/home/daimao/app/OpenViking` 下部署 OpenViking Server，并给出部署后自检方法。

> 说明：该文档假设你可以在本机执行 `ssh dev1` / `scp` / `rsync`。

---

## 0. 目录约定

- 远程项目目录：`/home/daimao/app/OpenViking`
- 运行时目录（venv/conda/数据/日志/pid）：`/home/daimao/app/OpenViking/.openviking`
- 主配置文件：`/home/daimao/app/OpenViking/ov.conf`
- 一键脚本：`/home/daimao/app/OpenViking/deploy_remote.sh`

---

## 1. 同步文件到 dev1

在本机执行：

```bash
scp /Users/Neo/Opensource/OpenViking/scripts/deploy_remote.sh dev1:/home/daimao/app/OpenViking/deploy_remote.sh
scp /Users/Neo/Opensource/OpenViking/ov.conf dev1:/home/daimao/app/OpenViking/ov.conf
scp /Users/Neo/Opensource/OpenViking/scripts/DEPLOY_DEV1.md dev1:/home/daimao/app/OpenViking/DEPLOY_DEV1.md
ssh dev1 'chmod +x /home/daimao/app/OpenViking/deploy_remote.sh'
```

---

## 2. 修改 ov.conf（强烈建议先检查 3 处）

在 dev1 上编辑：`/home/daimao/app/OpenViking/ov.conf`

1) 对外提供服务时（从 dev1 外部访问），需要：

- `server.host` 改成 `0.0.0.0`
- `server.port` 按需设置（默认 1933）

2) **避免 AGFS 绑定库缺失导致启动失败**（推荐）：

- 设置 `storage.agfs.mode` 为 `"http-client"`

3) `storage.workspace` 如果是相对路径（例如 `./data`），脚本会在启动时 `cd` 到配置文件目录，所以相对路径会以 `ov.conf` 所在目录为基准。

---

## 3. 一键部署并启动

在 dev1 上执行：

```bash
cd /home/daimao/app/OpenViking
./deploy_remote.sh \
  --workdir /home/daimao/app/OpenViking/.openviking \
  --config /home/daimao/app/OpenViking/ov.conf
```

脚本会做：

- 若系统 Python < 3.10：自动安装 Miniconda 到 `.openviking/miniconda`，并创建 Python 3.12 环境 `.openviking/py`
- 安装/升级 `openviking` Python 包
- 打补丁避免 `ResourceContentType.UNKNOWN` 导致向量化崩溃
- 启动 server：日志写入 `.openviking/server.log`，pid 写入 `.openviking/server.pid`

---

## 4. 部署后如何测试服务状态

### 4.1 进程与端口

```bash
cat /home/daimao/app/OpenViking/.openviking/server.pid
ps -p "$(cat /home/daimao/app/OpenViking/.openviking/server.pid)" -o pid,cmd

ss -ltnp 2>/dev/null | grep ':1933' || netstat -ltnp 2>/dev/null | grep ':1933'
```

### 4.2 HTTP 健康检查

```bash
curl -sS http://127.0.0.1:1933/health
curl -sS http://127.0.0.1:1933/ready
```

预期：

- `/health` 返回 `{"status":"ok"}`
- `/ready` 返回 `{"status":"ready", ...}`

### 4.3 OpenAPI

```bash
curl -sS http://127.0.0.1:1933/openapi.json | head
```

---

## 5. 小型端到端功能测试（单文件）

用 README.md 做示例（只索引一个文件）：

```bash
curl -sS -X POST http://127.0.0.1:1933/api/v1/resources \
  -H 'Content-Type: application/json' \
  -d '{"path":"/home/daimao/app/OpenViking/ov.conf","wait":true,"timeout":120,"strict":true}'
```

然后对该资源做一次 search（返回 1~3 条结果即可）：

```bash
curl -sS -X POST http://127.0.0.1:1933/api/v1/search/search \
  -H 'Content-Type: application/json' \
  -d '{"query":"embedding","target_uri":"viking://resources/ov","limit":3}'
```

---

## 6. 常见问题与处理

### 6.1 启动报错：`AGFS binding library not found`

原因：pip 安装的 `openviking` 包通常不自带本机可用的 AGFS 绑定库（`libagfsbinding`）。

推荐方案（无需绑定库）：

1) 在 `ov.conf` 设置：`storage.agfs.mode = "http-client"`
2) 构建并安装 `agfs-server` 可执行文件（见下一节）。

### 6.2 构建 `agfs-server`（无 GitHub 外网也可）

如果 dev1 不能访问 GitHub，可用 rsync 把源码从本机同步过去：

```bash
# 本机执行
ssh dev1 'mkdir -p /home/daimao/app/OpenViking/third_party/agfs/agfs-server /home/daimao/app/OpenViking/third_party/agfs/agfs-sdk/go'
rsync -a --delete /Users/Neo/Opensource/OpenViking/third_party/agfs/agfs-server/ dev1:/home/daimao/app/OpenViking/third_party/agfs/agfs-server/
rsync -a --delete /Users/Neo/Opensource/OpenViking/third_party/agfs/agfs-sdk/go/ dev1:/home/daimao/app/OpenViking/third_party/agfs/agfs-sdk/go/
```

dev1 上编译（建议用国内代理拉依赖）：

```bash
export GOPROXY=https://goproxy.cn,direct
export GOSUMDB=sum.golang.google.cn

cd /home/daimao/app/OpenViking/third_party/agfs/agfs-server
make build
```

把二进制安装到 openviking 包目录（让 `AGFSManager` 能找到 `openviking/bin/agfs-server`）：

```bash
RUNTIME=/home/daimao/app/OpenViking/.openviking
PY=$RUNTIME/py/bin/python
PKG_DIR=$($PY - <<'PY'
import openviking
from pathlib import Path
print(Path(openviking.__file__).resolve().parent)
PY
)
mkdir -p "$PKG_DIR/bin"
cp -f /home/daimao/app/OpenViking/third_party/agfs/agfs-server/build/agfs-server "$PKG_DIR/bin/agfs-server"
chmod +x "$PKG_DIR/bin/agfs-server"
```

然后重新启动服务（见下一节）。

---

## 7. 停止/重启/查看日志

```bash
# 停止
cat /home/daimao/app/OpenViking/.openviking/server.pid | xargs kill

# 重启（再次运行脚本即可）
cd /home/daimao/app/OpenViking
./deploy_remote.sh --workdir /home/daimao/app/OpenViking/.openviking --config /home/daimao/app/OpenViking/ov.conf

# 日志
tail -f /home/daimao/app/OpenViking/.openviking/server.log
```

