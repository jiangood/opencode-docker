# opencode-docker

OpenCode 2 的 Docker 封装：默认以共享服务模式（前台 `opencode serve --service`，端口 `4096`）运行，内置 rclone WebDAV（端口 `4097`）。镜像由 GitHub Actions 构建并推送。

## 内置能力

| 分类 | 内容 |
| --- | --- |
| 运行时 | OpenCode 2、Node 22、Java 21 (Temurin)、Python 3、git、gh、glab、rclone |
| 构建工具 | Maven 3.9、`build-essential`/`cmake`/`pkg-config`/`libssl-dev`、`python3-pip`/`python3-venv` |
| 常用工具 | ripgrep、jq、curl、wget、ssh、unzip/zip/xz、file、vim/nano、tmux、lsof/strace |
| 其他 | Noto CJK/Emoji 中文字体、[ui-ux-pro-max](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill) 技能 |

## 快速开始

容器以 root 运行，`/root` 为唯一挂载点（`$HOME`，代码、配置、凭据和会话数据都在其中）。

```bash
docker run -d --name opencode --restart unless-stopped \
  -v /home/opencode-docker-data:/root \
  -p 4096:4096 \
  -p 4097:4097 \
  ghcr.io/jiangood/opencode-docker:latest
```

国内镜像：

```bash
docker run -d --name opencode --restart unless-stopped \
  -v /home/opencode-docker-data:/root \
  -p 4096:4096 \
  -p 4097:4097 \
  registry.cn-hangzhou.aliyuncs.com/jiangood/opencode-docker:latest
```

> 从旧版本升级：挂载点已由 `/data` 改为 `/root`，把 `-v <宿主目录>:/data` 改成 `-v <宿主目录>:/root` 后重建容器即可。

### 密码

`docker logs -f opencode` 可查看启动日志，日志只显示监听地址和密码来源，不回显密码本身。

1. **环境变量**：`-e OPENCODE_PASSWORD="一个足够长的密码"`，CLI 客户端也读同一个变量。
2. **持久化文件**：未设置环境变量时，首次启动生成随机密码并保存到 `.config/opencode/server-password`（权限 `600`），重建容器后继续复用。宿主可执行 `cat /home/opencode-docker-data/.config/opencode/server-password` 查看。
3. **重置密码**：删除该文件后重启容器会重新生成；或直接设置 `OPENCODE_PASSWORD` 覆盖。

> 共享服务进程的地址和密码取自 `.config/opencode/service.json`（权限 `600`），由 entrypoint 每次启动时同步，不要手动修改该文件来换密码。

### 连接服务

- 浏览器：`http://127.0.0.1:4096`，HTTP Basic 用户名固定 `opencode`，密码为 `OPENCODE_PASSWORD` 或 `server-password` 文件中的值。
- CLI：`OPENCODE_PASSWORD="<密码>" opencode --server http://127.0.0.1:4096`。

### WebDAV

容器启动时后台运行 rclone WebDAV，默认配置：

| 项目 | 默认值 | 环境变量 |
| --- | --- | --- |
| 监听地址 | `0.0.0.0:4097` | `WEBDAV_PORT` |
| 共享目录 | `/root/workspace` | `WEBDAV_ROOT` |
| 用户名 | `opencode` | `WEBDAV_USER` |
| 密码 | 复用 OpenCode 服务密码 | `WEBDAV_PASSWORD` |
| 开关 | 启用 | `WEBDAV_ENABLED=0` 关闭 |

- 客户端地址：`http://127.0.0.1:4097/`（HTTP Basic 认证，密码同上）。
- 默认只共享 `/root/workspace`，不暴露 `.ssh`、`.config/gh` 等凭据目录；确需共享整个主目录可设 `WEBDAV_ROOT=/root`，请自行评估风险。
- 验证：

```bash
curl -u opencode:<密码> -X PROPFIND http://127.0.0.1:4097/ -H 'Depth: 1'   # 期望 207
curl -u opencode:wrong -X PROPFIND http://127.0.0.1:4097/                   # 期望 401
```

### 挂载目录结构

缺失的默认配置、技能与 `workspace/` 会在首次启动时自动补齐，不覆盖已有文件。

```text
/home/opencode-docker-data/
├── workspace/                 # 代码工作区（默认工作目录）
├── .config/opencode/          # OpenCode 配置、技能与服务密码（server-password）
├── .local/share/opencode/     # 会话、数据库、日志
├── .config/gh/hosts.yml       # 可选：gh 凭据
├── .config/glab-cli/          # 可选：glab 配置与凭据
├── .gitconfig                 # 可选：git 身份
├── .git-credentials           # 可选：git 凭据
├── .ssh/                      # 可选：SSH 私钥 / known_hosts
└── .npmrc                     # 可选：npm 源与 token
```

### 远程配对（可选，手动开启）

默认不配对、不暴露公网。需要外网连接时，进入容器执行：

```bash
docker exec -it opencode bash
opencode pair --remote --yes
```

也可在宿主直接执行 `./scripts/pair.sh`。链接一次性、5 分钟内有效，手机 App 扫码或粘贴后会在本地保存配置，可长期使用。

> `opencode pair` 复用容器内正在运行的共享服务（`4096`），不会另起进程；配对后直连端口和隧道指向同一份会话数据。可用 `docker exec opencode opencode service status` 确认服务地址。
>
> 不带 `--remote` 的本地配对链接会列出容器内可用地址（如 `127.0.0.1:4096`、容器 IP）；从宿主或其他机器访问时可加 `--url http://<宿主地址>:4096` 指定链接中的服务地址。

旧镜像或手工改过 `.config/opencode/service.json` 时，配对可能报 `Managed service port 4096 ... already in use by another process`；删除该文件后重启容器即可。

### 凭据

- **gh/git/ssh/npm**：按标准主目录路径放入挂载目录即可（见上方目录结构）；也可运行时传入 `-e GH_TOKEN="$(gh auth token)"`。
- **GitLab**：`glab auth login` 会把配置写到 `~/.config/glab-cli/config.yml`，持久化在挂载目录里；已有配置直接复制进去即可。
- **不要直接挂载宿主机真实的 `/root`**：容器会改动其中配置，且会暴露宿主机 root 的全部凭据。推荐挂载专用目录；确实要复用宿主机凭据时，只读挂载具体文件/目录，例如 `-v /root/.ssh:/root/.ssh:ro -v /root/.gitconfig:/root/.gitconfig:ro`。

## 常用命令

```bash
docker exec -it opencode bash
docker exec opencode opencode --version
docker exec opencode gh --version
docker exec opencode glab version
docker exec opencode rclone version
docker exec opencode curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:4096/api/info   # 401 表示服务在跑（需密码）
docker exec opencode curl -s -o /dev/null -w '%{http_code}\n' -X PROPFIND http://127.0.0.1:4097/    # 401 表示 WebDAV 在跑（需认证）
docker exec opencode mvn -v | head -2
docker exec opencode fc-match sans-serif:lang=zh-cn
docker stop opencode
```

> 共享服务就是容器的主进程：不要在运行中的容器里执行 `opencode service stop/restart/set ...`，这些命令会停掉服务并导致容器退出。需要换地址或密码时，改 `OPENCODE_PASSWORD`（或 `server-password` 文件）后重启容器。

## 构建与仓库结构

- 推送 `main` 由 `.github/workflows/docker.yml` 构建 `linux/amd64` 并推送 `latest` 到 GHCR（配置 `ALIYUN_PASSWORD` 时同步阿里云）；PR 仅构建验证。
- 主要文件：`Dockerfile`、`entrypoint.sh`、`config/opencode.json`、`scripts/pair.sh`。

## 安全提示

- 示例中的端口映射会暴露到宿主所有网卡，请配合防火墙，必要时改用 SSH 隧道或 TLS 反向代理。
- 服务使用 HTTP Basic 认证，明文 HTTP 下可被嗅探，公网暴露不要只依赖密码。
- WebDAV 公网访问请放在 TLS 反向代理之后，建议用 `WEBDAV_PASSWORD` 单独设置密码。
- 远程配对链接勿泄露；仅挂载必要目录，`gh`/git 凭据建议使用最小权限 token。
