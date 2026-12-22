# OpenCode 共享服务容器 —— 由 GitHub Actions 构建并推送到 GHCR
# 文档: https://opencode.ai/docs/cli/web/ (OpenCode 2)
FROM node:22-bookworm-slim

ARG TARGETARCH=amd64
ARG UIPRO_VERSION=latest
ARG GLAB_VERSION=latest

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    HOME=/root \
    JAVA_HOME=/opt/java \
    MAVEN_HOME=/opt/maven \
    PATH=/opt/java/bin:/opt/maven/bin:/usr/local/bin:$PATH

# 以 root 运行（容器是 opencode 的专用环境，宿主挂载目录无需属主对齐），
# HOME=/root 是挂载点，配置/会话/日志全部落在挂载目录里；
# git/gh/ssh/npm 等工具也直接使用标准主目录凭据路径（~/.gitconfig、~/.ssh、~/.config/gh 等）
# /root 是容器唯一挂载点（可被宿主目录整体覆盖），
# 因此 opencode 二进制与内置默认内容都放在主目录之外（/usr/local/bin、/opt/opencode），
# 由 entrypoint 启动时合并进主目录：只补缺失，不覆盖用户文件
WORKDIR /root

# 基础工具链 + Python(技能脚本/包管理) + 编译与常用开发工具 + 中文字体(fontconfig 体系)
RUN apt-get update && apt-get install -y --no-install-recommends \
        git \
        curl \
        ca-certificates \
        gnupg \
        ripgrep \
        rclone \
        openssh-client \
        procps \
        less \
        jq \
        python3 \
        python3-pip \
        python3-venv \
        build-essential \
        pkg-config \
        cmake \
        libssl-dev \
        wget \
        unzip \
        zip \
        xz-utils \
        file \
        vim \
        nano \
        tmux \
        lsof \
        strace \
        fontconfig \
        fonts-noto-cjk \
        fonts-noto-color-emoji \
    && rm -rf /var/lib/apt/lists/*

# GitHub CLI：官方 apt 源（保证版本正确、与架构无关）
RUN set -eux; \
    install -d -m 755 /etc/apt/keyrings; \
    curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o /etc/apt/keyrings/githubcli-archive-keyring.gpg; \
    chmod 644 /etc/apt/keyrings/githubcli-archive-keyring.gpg; \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends gh; \
    rm -rf /var/lib/apt/lists/*; \
    gh --version

# GitLab CLI (glab)：官方发布包（仅 amd64），下载后先校验 SHA256 再安装到 /usr/local/bin
RUN set -eux; \
    case "${TARGETARCH}" in \
        amd64) glarch=amd64 ;; \
        *) echo "unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    ver="${GLAB_VERSION}"; \
    if [ "${ver}" = "latest" ]; then \
        ver="$(curl -fsSL 'https://gitlab.com/api/v4/projects/gitlab-org%2Fcli/releases?per_page=1' | jq -r '.[0].tag_name')"; \
    fi; \
    ver="${ver#v}"; \
    base="https://gitlab.com/gitlab-org/cli/-/releases/v${ver}/downloads"; \
    curl -fsSL "${base}/glab_${ver}_linux_${glarch}.tar.gz" -o "/tmp/glab_${ver}_linux_${glarch}.tar.gz"; \
    curl -fsSL "${base}/checksums.txt" -o /tmp/glab-checksums.txt; \
    (cd /tmp && grep " glab_${ver}_linux_${glarch}.tar.gz$" glab-checksums.txt | sha256sum -c -); \
    mkdir -p /tmp/glab-extract; \
    tar -xzf "/tmp/glab_${ver}_linux_${glarch}.tar.gz" -C /tmp/glab-extract; \
    install -m 755 /tmp/glab-extract/bin/glab /usr/local/bin/glab; \
    rm -rf /tmp/glab-extract "/tmp/glab_${ver}_linux_${glarch}.tar.gz" /tmp/glab-checksums.txt; \
    glab version

# 中文字体必须真正生效：给简体中文显式优先 Noto Sans CJK SC，并断言匹配结果
# （echo 逐行写文件：Dockerfile 经典 parser 不支持 RUN 内的 shell heredoc，CI 的 buildx 支持，统一用兼容写法）
RUN set -eux; \
    mkdir -p /etc/fonts/conf.d; \
    { \
        echo '<?xml version="1.0"?>'; \
        echo '<!DOCTYPE fontconfig SYSTEM "fonts.dtd">'; \
        echo '<fontconfig>'; \
        echo '  <match target="pattern">'; \
        echo '    <test name="lang" compare="contains"><string>zh</string></test>'; \
        echo '    <edit name="family" mode="prepend" binding="strong"><string>Noto Sans CJK SC</string></edit>'; \
        echo '  </match>'; \
        echo '</fontconfig>'; \
    } > /etc/fonts/conf.d/99-zh-cn-noto.conf; \
    fc-cache -f >/dev/null 2>&1; \
    fc-match sans-serif:lang=zh-cn | grep -qi "Noto Sans CJK SC"

# 登录 shell（bash -l）会经 /etc/profile 重置 PATH，补上开发工具链路径
RUN set -eux; \
    { \
        echo 'export JAVA_HOME=/opt/java'; \
        echo 'export MAVEN_HOME=/opt/maven'; \
        echo 'export PATH="/opt/java/bin:/opt/maven/bin:$PATH"'; \
    } > /etc/profile.d/90-opencode-tools.sh

# Java 21 (Eclipse Temurin)，仅支持 amd64
RUN set -eux; \
    case "${TARGETARCH}" in \
        amd64) jarch=x64 ;; \
        *) echo "unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    mkdir -p /opt/java; \
    curl -fsSL "https://api.adoptium.net/v3/binary/latest/21/ga/linux/${jarch}/jdk/hotspot/normal/eclipse" -o /tmp/jdk.tar.gz; \
    tar -xzf /tmp/jdk.tar.gz -C /opt/java --strip-components=1; \
    rm -f /tmp/jdk.tar.gz; \
    java -version

# Maven（官方 Apache 二进制），仅支持 amd64
RUN set -eux; \
    case "${TARGETARCH}" in \
        amd64) ;; \
        *) echo "unsupported arch: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL https://archive.apache.org/dist/maven/maven-3/3.9.9/binaries/apache-maven-3.9.9-bin.tar.gz -o /tmp/maven.tar.gz; \
    mkdir -p /opt/maven; \
    tar -xzf /tmp/maven.tar.gz -C /opt/maven --strip-components=1; \
    rm -f /tmp/maven.tar.gz; \
    mvn -v

# 安装 OpenCode 2（官方 v2 安装脚本）。注意：默认安装脚本只装 OpenCode 1，
# 远程配对（opencode pair/service）是 OpenCode 2 的命令，必须走 /v2/install。
# 二进制移到 /usr/local/bin（主目录之外，不会被挂载隐藏）
RUN set -eux; \
    curl -fsSL https://opencode.ai/v2/install -o /tmp/v2-install.sh; \
    env SHELL=/bin/bash bash /tmp/v2-install.sh --no-modify-path; \
    install -m 755 /root/.opencode/bin/opencode /usr/local/bin/opencode; \
    rm -rf /root/.opencode /tmp/v2-install.sh; \
    opencode --version

# ui-ux-pro-max 技能：从上游 CLI 构建安装（不依赖本机文件），
# 存 /opt/opencode/skills（主目录之外），由 entrypoint 启动时合并进主目录
RUN set -eux; \
    cd /root; \
    env NPM_CONFIG_CACHE=/tmp/npmcache \
        npx -y "ui-ux-pro-max-cli@${UIPRO_VERSION}" init --ai opencode; \
    src="$(find /root -maxdepth 5 -type d -name ui-ux-pro-max | head -n1)"; \
    test -n "${src}"; \
    install -d -m 755 /opt/opencode/skills; \
    cp -a "${src}" /opt/opencode/skills/ui-ux-pro-max; \
    # 只清理 init 写进主目录的产物，不动其他内容
    rm -rf /root/.opencode /root/.agents /root/.npm /tmp/npmcache; \
    test -f /opt/opencode/skills/ui-ux-pro-max/SKILL.md

# 默认配置：存 /opt/opencode/defaults，由 entrypoint 缺时才合并进主目录
COPY config/ /opt/opencode/defaults/

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 755 /usr/local/bin/entrypoint.sh

# 健康检查：只探端口存活（serve --service 是前台进程，密码持久化在 /root，不写进镜像）
HEALTHCHECK --interval=30s --timeout=10s --start-period=30s --retries=3 \
    CMD bash -c 'exec 3<>/dev/tcp/127.0.0.1/4096'

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
