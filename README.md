# caddybuild
caddy build auto

[caddyserver/caddy](https://github.com/caddyserver/caddy)

## 一键安装（Linux）

安装自编译版 Caddy v2.11.9（含 `klzgrad/forwardproxy` 的 naive 分支 + sing-quic BBRv1 拥塞控制）。

```shell
curl -fsSL https://raw.githubusercontent.com/nova-boop/caddybuild/main/install.sh | bash -s -- install
```

国内网络走镜像（下载失败会自动回退直连）：

```shell
curl -fsSL https://raw.githubusercontent.com/nova-boop/caddybuild/main/install.sh | bash -s -- install -m https://ghproxy.net/
```

离线安装（把二进制拷到目标机）：

```shell
bash install.sh install -f ./caddy_linux_amd64
```

### 子命令

| 命令 | 说明 |
|---|---|
| `install` | 安装并设置开机自启（默认子命令） |
| `upgrade` | 升级到 `--version` 指定的版本 |
| `uninstall` | 卸载，加 `--purge` 连数据目录和服务账号一起删 |
| `enable` / `disable` | 开启 / 关闭开机自启 |
| `start` / `stop` / `restart` | 启停 |
| `status` | 运行状态（版本、服务状态、监听端口） |
| `logs` | 跟踪日志 |

### 选项

| 选项 | 说明 |
|---|---|
| `-v, --version <tag>` | release 标签，默认 `caddy-v2.11.9-naive` |
| `-u, --url <url>` | 直接指定下载地址 |
| `-f, --from-file <path>` | 从本地文件安装 |
| `-m, --mirror <prefix>` | 下载镜像前缀，如 `https://ghproxy.net/` |
| `--no-start` | 安装完不启动 |
| `--force` | 覆盖已有 Caddyfile（默认备份） |
| `--purge` | `uninstall` 时一并删除数据目录和服务账号 |

### 目录布局

```text
/opt/caddy/
├── config/      # Caddyfile
├── data/        # 自动证书、应用数据
└── log/         # 日志
/usr/local/bin/caddy
```

### 兼容范围

- **init**：systemd（Debian / Ubuntu / RHEL / Fedora / Arch / openSUSE）、OpenRC（Alpine）
- **架构**：x86_64 → amd64、aarch64 → arm64、armv7l → arm
- 二进制为静态链接，Alpine（musl）等无 glibc 的系统可直接运行

### 修改配置

```shell
vi /opt/caddy/config/Caddyfile
bash install.sh restart        # 或 systemctl reload caddy
```

默认配置只启用 HTTP `:80` 的静态站点和 gzip/zstd 压缩。改 HTTPS 站点、开启前向代理等示例都写在
`/opt/caddy/config/Caddyfile` 的注释里 —— 注意本编译版**没有** brotli 编码器，`encode` 不能写 `br`。

```text
export GOOS=linux GOARCH=amd64
xcaddy build v2.8.4 \
              --with github.com/WeidiDeng/caddy-cloudflare-ip \
              --with github.com/mholt/caddy-grpc-web \
              --with github.com/greenpau/caddy-git@v1.0.9 \
              --with github.com/mholt/caddy-webdav \
              --with github.com/WingLim/caddy-webhook@v1.0.8 \
              --with github.com/mholt/caddy-ratelimit \
              --with github.com/caddyserver/ntlm-transport@v0.1.2 \
              --with github.com/lolPants/caddy-requestid@v1.1.2 \
              --with github.com/sjtug/caddy2-filter \
              --with github.com/chukmunnlee/caddy-openapi@v0.11.0 \
              --with github.com/ggicci/caddy-jwt@v0.12.0 \
              --with github.com/caddy-dns/cloudflare \
              --with github.com/libdns/cloudflare@v0.1.2 \
              --with github.com/caddy-dns/route53@v1.5.1 \
              --with github.com/caddy-dns/duckdns@v0.4.0 \
              --with github.com/caddy-dns/dnspod@v0.0.4 \
              --with github.com/caddy-dns/digitalocean \
              --with github.com/caddy-dns/alidns@v1.0.23 \
              --with github.com/caddy-dns/godaddy@v1.0.3 \
              --with github.com/caddy-dns/vultr \
              --with github.com/caddy-dns/googleclouddns@v1.0.4 \
              --with github.com/caddy-dns/ovh@v0.0.3 \
              --with github.com/caddy-dns/metaname@v0.2.0 \
              --with github.com/caddy-dns/ddnss \
              --with github.com/caddy-dns/dinahosting \
              --with github.com/caddy-dns/powerdns@v1.0.1 \
              --with github.com/caddy-dns/tencentcloud@v0.2.1 \
              --with github.com/aksdb/caddy-cgi/v2@v2.2.5 \
              --with github.com/mholt/caddy-l4 \
              --with github.com/caddyserver/replace-response \
              --with github.com/caddyserver/forwardproxy@caddy2=github.com/klzgrad/forwardproxy@naive \
--output ./caddy_linux_amd64
```

Build setp 
```shell

  apt install curl wget vim -y
  
  wget https://golang.org/dl/go1.24.0.linux-amd64.tar.gz
  tar -C /usr/local -xzf go1.24.0.linux-amd64.tar.gz
  export PATH=$PATH:/usr/local/go/bin
  source ~/.bashrc
  go version
  
  
  https://github.com/caddyserver/xcaddy/releases/download/v0.4.4/xcaddy_0.4.4_linux_amd64.deb
  dpkg -i  xcaddy_0.4.4_linux_amd64.deb
  
  
  # query build-info version
  # go list -m -versions github.com/aksdb/caddy-cgi/v2
  
  
  export build_version=v2.8.4
  export build_config=" --with github.com/WeidiDeng/caddy-cloudflare-ip \
  --with github.com/mholt/caddy-grpc-web \
  --with github.com/greenpau/caddy-git@v1.0.9 \
  --with github.com/mholt/caddy-webdav \
  --with github.com/WingLim/caddy-webhook@v1.0.8 \
  --with github.com/mholt/caddy-ratelimit \
  --with github.com/caddyserver/ntlm-transport@v0.1.2 \
  --with github.com/lolPants/caddy-requestid@v1.1.2 \
  --with github.com/sjtug/caddy2-filter \
  --with github.com/chukmunnlee/caddy-openapi@v0.11.0 \
  --with github.com/ggicci/caddy-jwt@v0.12.0 \
  --with github.com/caddy-dns/cloudflare \
  --with github.com/libdns/cloudflare@v0.1.2 \
  --with github.com/caddy-dns/route53@v1.5.1 \
  --with github.com/caddy-dns/duckdns@v0.4.0 \
  --with github.com/caddy-dns/dnspod@v0.0.4 \
  --with github.com/caddy-dns/digitalocean \
  --with github.com/caddy-dns/alidns@v1.0.23 \
  --with github.com/caddy-dns/godaddy@v1.0.3 \
  --with github.com/caddy-dns/vultr \
  --with github.com/caddy-dns/googleclouddns@v1.0.4 \
  --with github.com/caddy-dns/ovh@v0.0.3 \
  --with github.com/caddy-dns/metaname@v0.2.0 \
  --with github.com/caddy-dns/ddnss \
  --with github.com/caddy-dns/dinahosting \
  --with github.com/caddy-dns/powerdns@v1.0.1 \
  --with github.com/caddy-dns/tencentcloud@v0.2.1 \
  --with github.com/aksdb/caddy-cgi/v2@v2.2.5 \
  --with github.com/mholt/caddy-l4 \
  --with github.com/caddyserver/replace-response \
  --with github.com/caddyserver/forwardproxy@caddy2=github.com/klzgrad/forwardproxy@naive  "
  
  # run build
  export GOOS=linux GOARCH=amd64
  xcaddy build $build_version $build_config --output ./caddy_linux_amd64
  
  export GOOS=linux GOARCH=arm64
  xcaddy build $build_version $build_config --output ./caddy_linux_arm64
  
  export GOOS=linux GOARCH=arm;
  xcaddy build $build_version $build_config --output ./caddy_linux_arm
  
  
  export GOOS=android GOARCH=arm
  xcaddy build $build_version $build_config --output ./caddy_android_arm
  
  export GOOS=darwin GOARCH=amd64
  xcaddy build $build_version $build_config --output ./caddy_darwin_amd64
  
  export GOOS=windows GOARCH=amd64
  xcaddy build $build_version $build_config --output ./caddy_windows_amd64.exe
```
