# AGENTS.md

本仓库是 OpenCode 2 的 Docker 封装：默认以**共享服务模式**（前台 `opencode serve --service`）运行，宿主通过 `-p` 映射 `4096` 端口访问；这个前台进程同时是 OpenCode 的共享后台服务，容器内 TUI / `pair` / `api` 直接复用，不会再另起实例。同时内置 rclone WebDAV 服务（容器内 `0.0.0.0:4097`，默认共享 `/root/workspace`）。OpenTunnel 远程配对是**可选的手动操作**（进容器执行 `opencode pair --remote`）。镜像由 GitHub Actions 构建推送到 GHCR，本机只负责 `pull` 和运行。

## 项目结构

```
├── Dockerfile              # 全部依赖从上游构建（含中文字体、ui-ux-pro-max、开发工具链）
├── entrypoint.sh           # 合并内置默认 → 后台启动 rclone WebDAV（0.0.0.0:4097）→ 前台启动 opencode serve --service（0.0.0.0:4096）
├── config/
│   └── opencode.json       # 默认配置（构建期存 /opt/opencode/defaults，启动时合并进主目录）
└── scripts/pair.sh         # 按需生成远程配对链接（手动、非默认）
```

## 关键不变量（改 Dockerfile 时必须遵守）

1. **镜像构建不依赖本机文件**：Dockerfile 里所有依赖都从上游安装（apt 官方源、npm 官方包、官方安装脚本、上游 CLI），不要 `COPY` 本机产物（`config/` 目录除外，它是镜像内置默认值）。
2. **仅支持 amd64**：`TARGETARCH` 为 `amd64`。任何按架构选择下载物的逻辑（如 JDK 用 `x64`）遇到非 amd64 架构要显式报错退出。
3. **OpenCode 2 必须走 `/v2/install` 安装**：默认安装脚本只装 OpenCode 1 且显式拒绝 2.x；远程配对（`opencode pair`/`service`/`api`）是 v2 命令。v2 安装脚本在 `set -u` 下无条件读 `$SHELL`，构建时必须显式传 `SHELL=/bin/bash`。装完把二进制移到 `/usr/local/bin/opencode`（主目录之外），不要依赖 `~/.opencode/bin`。
4. **单一挂载点 `/root`**：容器主目录可被宿主目录**整体覆盖**，因此二进制（`/usr/local/bin/opencode`）与内置默认内容（`/opt/opencode/defaults/`、`/opt/opencode/skills/`）都必须在主目录之外，由 entrypoint 启动时合并进主目录——**只补缺失，不覆盖用户文件**。挂载点选 `/root` 是为了让 git/gh/ssh/npm 等直接使用标准主目录凭据路径；README 引导用户挂**专用目录**，不要默认挂宿主机真实的 `/root`。
5. **WORKDIR 是挂载点本身（`/root`）**：宿主目录运行时整体覆盖主目录，WORKDIR 若落在深层路径（如 `.../workspace`）会被宿主目录挂载隐藏。工作区 `workspace/` 由 entrypoint 在主目录内自建。
6. **以 root 运行**：容器是 opencode 的专用环境（不是通用宿主机），直接 root 运行，宿主挂载目录无需属主对齐；`ENV HOME=/root` 让 root 的主目录指向挂载点，配置/会话/日志以及 `~/.gitconfig`、`~/.ssh`、`~/.config/gh` 等凭据全部走标准路径并落在挂载目录里。
7. **中文字体必须真正生效**：`/etc/fonts/conf.d/99-zh-cn-noto.conf` 为 zh 显式优先 Noto Sans CJK SC，且构建时用 `fc-match sans-serif:lang=zh-cn` 断言匹配结果。改字体相关配置后保留/更新该断言。
8. **默认前台共享服务模式**：entrypoint 用 `exec opencode serve --service --hostname 0.0.0.0 --port 4096` 前台运行，容器生命周期即服务生命周期；该进程同时注册为 OpenCode 的共享后台服务（`~/.local/state/opencode/service.json`），容器内的 TUI / `pair` / `api` 自动复用，不会再另起默认 49374 端口的实例。README 示例直接映射 `-p 4096:4096 -p 4097:4097` 到宿主所有网卡。
   - 服务进程的地址和密码取自 `/root/.config/opencode/service.json`（不读 `OPENCODE_PASSWORD`），所以 entrypoint 启动前用 `opencode service set hostname/port/password` 显式同步，否则 `serve --service` 会退回 127.0.0.1:49374 并自行生成密码，导致端口映射失效、客户端用预期密码连不上。
   - 密码优先取 `OPENCODE_PASSWORD`（兼容 `OPENCODE_SERVER_PASSWORD`）；未设置时 entrypoint 在 `/root/.config/opencode/server-password` 生成并复用随机密码（权限 600），保证重建容器后密码不变。`service.json` 每次启动由这三项设置改写（权限 600），不要当作用户可编辑的密码来源。
   - 启动时必须先删除遗留的运行时注册 `/root/.local/state/opencode/service.json`：`docker rm -f`/升级重建时服务没机会清理，文件里记录的 pid 常是旧容器的 `1`，在新容器里 `1` 就是 entrypoint 自己，会让 `opencode service set` 误判服务仍在运行并失败退出。该文件只是运行时注册，服务启动后会重建。
9. **远程配对不是默认行为**：需要 OpenTunnel 时由用户在容器内手动执行 `opencode pair --remote --yes`，配对连的就是上面这个共享服务实例（同一份会话数据，不再另起进程），不要在 entrypoint 里改回启动即自动配对。注意 `opencode service set ...` 会停止正在运行的服务（即容器主进程），用户文档里要避免引导用户在运行中的容器内改服务配置。
10. **镜像不内置浏览器**：Playwright/Chromium 已移除（体积太大），浏览器需求由 OpenCode 桌面版安装的浏览器插件承担，不要再往镜像里加。
11. **GitHub/GitLab CLI 默认内置**：`gh` 走 GitHub 官方 apt 源；`glab` 从 GitLab 官方 releases 下载 amd64 tar.gz，并用同版本 `checksums.txt` 校验 SHA256 后安装到 `/usr/local/bin/glab`（`GLAB_VERSION=latest` 时构建期解析最新 tag，也可用 build-arg 固定版本）。两者都必须在主目录之外，非 amd64 显式报错退出。
12. **WebDAV 默认开启但只共享工作区**：`rclone` 通过 apt 安装，entrypoint 在 `exec opencode` 之前用 `rclone serve webdav` 后台启动，监听 `0.0.0.0:4097`，默认目录 `/root/workspace`（不要默认改成 `/root`，避免暴露 `.ssh`、`.config/gh` 等凭据目录）。密码优先 `WEBDAV_PASSWORD`，否则复用 `OPENCODE_PASSWORD`；支持 `WEBDAV_ENABLED=0` 关闭、`WEBDAV_PORT`/`WEBDAV_ROOT`/`WEBDAV_USER` 覆盖。日志同样不打印密码。

## 工作流

- **修改 → 推送 → CI 构建**：改动推到 GitHub 后，`.github/workflows/docker.yml` 自动构建 `linux/amd64` 并推 `ghcr.io/<owner>/<repo>:latest`（只保留 `latest` 标签）。PR 只构建不推送。
- **阿里云镜像同步**：配置 secret `ALIYUN_PASSWORD` 后同时推 `registry.cn-hangzhou.aliyuncs.com/jiangood/opencode-docker:latest`（账号 `hustme`，参考 docker-admin）；未配置时跳过阿里云，不能因此让 CI 失败。
- **GHCR 推送凭据**：优先用仓库 secret `GHCR_PAT`（`write:packages`），未配置时回退 `GITHUB_TOKEN`（需 `packages: write`）。本仓库的 GHCR package 已由 CI 首次推送创建并关联本仓库，`GITHUB_TOKEN` 可直接推送。改登录逻辑时保留该回退。
- **镜像构建只走 GitHub Actions，禁止本地 `docker build`**：改动推送后由 CI 构建推送，本地只做**运行验证**（从阿里云拉取镜像后 `docker run` + 下面的检查项）。
- **运行验证**（容器起来后）：
  ```bash
  docker logs -f opencode-remote                                  # 监听地址（不打印密码）
  curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:4096/api/info  # 期望 401（服务在跑、需认证）
  docker exec opencode-remote opencode service status             # 期望 http://0.0.0.0:4096（共享服务已注册）
  docker exec opencode-remote opencode --version                  # OpenCode 版本
  docker exec opencode-remote gh --version                        # GitHub CLI
  docker exec opencode-remote glab version                        # GitLab CLI
  docker exec opencode-remote rclone version                      # WebDAV 服务端
  curl -s -o /dev/null -w '%{http_code}\n' -X PROPFIND http://127.0.0.1:4097/  # 期望 401（WebDAV 在跑、需认证）
  docker exec opencode-remote mvn -v | head -2                    # Maven
  docker exec opencode-remote fc-match sans-serif:lang=zh-cn     # 中文字体
  ./scripts/pair.sh                                               # 可选：手动生成配对链接（一次性、5 分钟有效）
  ```

## 约定

- 文档、注释、commit 说明都用**中文**；commit 用 Conventional Commits（type 英文，主题中文，≤50 字）。
- 镜像地址里的 `OWNER` 是占位符，README 引导用户自行替换，不要写死具体用户名。
- 健康检查走 `bash -c 'exec 3<>/dev/tcp/127.0.0.1/4096'` 端口探活：`serve --service` 是前台进程，端口探活最轻量且不需要密码；不要改成 `opencode api`/`service status` 之类会触发客户端发现逻辑的命令。
