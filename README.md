# Tailscale DERP 一键部署说明

> 配套脚本：`tailscale_derp_oneclick.sh`

这份文档不再讲“手动一行一行安装”。

推荐做法只有一种：直接运行仓库里的 `tailscale_derp_oneclick.sh`，脚本会按顺序询问你需要填写的信息，然后自动完成部署。

---

## 这份脚本能做什么

运行后，脚本会自动完成下面这些事情：

1. 检查系统环境是否满足要求
2. 安装依赖包
3. 安装或更新 Go
4. 下载 `derper` 源码
5. 自动修改源码里的证书主机名检查
6. 编译 `derper`
7. 生成自签证书
8. 写入 `systemd` 服务并启动
9. 可选自动放行 `ufw` 端口
10. 生成可直接粘贴到 Tailscale ACL 的 `derpMap` 配置片段

运行过程中，终端会实时显示：

- 当前正在做什么
- 总共几步
- 还剩几步
- 当前进度百分比

示例：

```text
[3/10 | 30% | 剩余 7 步] 正在执行：安装或复用 Go
```

---

## 使用前准备

你需要准备：

- 一台 Ubuntu / Debian 服务器
- 服务器有公网 IPv4
- 你能使用 `root` 执行命令
- 你已经有 Tailscale 账号
- 你有一台装好了 Tailscale 的客户端用于测试

> 说明：脚本依赖 `systemd` 和 `apt-get`，所以不适用于 CentOS、Alpine、OpenWrt 这类环境。

---

## 你运行脚本前需要知道的几个值

脚本会在开始前逐项询问你，最常用的是下面这些：

| 项目 | 你该填什么 | 默认值 |
| --- | --- | --- |
| 服务器公网 IP | 服务器真实公网 IPv4 | 无 |
| DERP 假域名 | 自签证书使用的名字，不要求真实解析 | `derp.myself.com` |
| DERP 端口 | DERP 中继端口 | `33445` |
| 状态页端口 | 浏览器检查服务是否正常的端口 | `33446` |
| 区域 ID | DERP 区域编号，不和已有冲突即可 | `901` |
| 区域代码 | 区域短名称 | `Myself` |
| 区域名称 | 后台显示的区域名 | `Myself Derper` |
| 节点名称 | 当前节点名称 | `901a` |

如果你不确定，大多数场景直接按默认值回车即可。

---

## 如何运行

### 1. 给脚本执行权限

```bash
chmod +x tailscale_derp_oneclick.sh
```

### 2. 以 root 身份运行

```bash
sudo ./tailscale_derp_oneclick.sh
```

如果你已经是 `root`，也可以直接：

```bash
./tailscale_derp_oneclick.sh
```

---

## 脚本运行流程

脚本会按这个顺序工作：

### 第 1 阶段：先提问，不立刻改系统

脚本会先问你：

- 服务器公网 IP
- 假域名
- DERP 端口
- 状态页端口
- 区域 ID / 名称 / 节点名
- 是否保留官方 DERP 兜底
- 是否自动配置 `ufw`
- 是否自动安装或更新 Go

这一步只是收集信息，**还不会真正开始部署**。

### 第 2 阶段：展示配置摘要

脚本会把你刚才填写的内容再列出来给你看，例如：

```text
配置摘要
- 公网 IPv4: 1.2.3.4
- DERP 主机名: derp.myself.com
- DERP 端口: 33445
- 状态页端口: 33446
```

### 第 3 阶段：最后确认是否开始

脚本会再问一次是否开始，例如：

```text
是否现在开始部署？ [y/N]
```

只有你确认后，脚本才会真正修改系统。

---

## 运行完成后你会得到什么

脚本成功后，会得到这些结果：

### 1. DERP 服务已经运行起来

脚本会自动写入并启动：

- `/etc/systemd/system/derp.service`

### 2. DERP 程序和证书文件已经生成

默认位置：

- `/etc/derp/derper`
- `/etc/derp/<你的假域名>.crt`
- `/etc/derp/<你的假域名>.key`

### 3. 会生成一份 ACL 配置片段

默认位置：

- `/root/tailscale_derp_acl_snippet.json`

这份文件要复制到 Tailscale 管理后台的 Access Controls 中。

### 4. 会生成部署日志

日志文件会保存在脚本所在目录，文件名类似：

- `tailscale_derp_install_20260314_120000.log`

如果部署中途报错，优先看这个日志。

---

## 运行完脚本后，你还需要手动做什么

脚本跑完不代表全部结束，通常还要手动完成下面 3 件事：

### 1. 去云平台安全组放行端口

需要放行：

- `DERP 端口 / TCP`
- `DERP 端口 / UDP`
- `状态页端口 / TCP`

如果你用的是默认值，就是：

- `33445/tcp`
- `33445/udp`
- `33446/tcp`

> 注意：脚本最多只能帮你处理服务器本机的 `ufw`，不能替你操作阿里云、腾讯云、AWS、Oracle Cloud 的控制台。

### 2. 把 ACL 片段粘贴到 Tailscale 后台

打开 Tailscale 管理后台：

- `Access Controls`

然后把下面文件中的内容复制进去：

- `/root/tailscale_derp_acl_snippet.json`

保存后等待客户端同步。

### 3. 在客户端验证

在任意一台 Tailscale 客户端执行：

```bash
tailscale netcheck
```

如果能看到你自建的 DERP 区域，说明配置已经生效。

---

## 如何判断已经成功

至少检查这 3 项：

### 1. 服务状态正常

```bash
systemctl status derp --no-pager
```

看到：

```text
active (running)
```

### 2. 状态页可以打开

浏览器访问：

```text
http://你的服务器公网IP:状态页端口/
```

如果你用默认值，就是：

```text
http://你的服务器公网IP:33446/
```

### 3. `tailscale netcheck` 能看到自建节点

```bash
tailscale netcheck
```

---

## 常见问题

### 1. 脚本提示必须用 root 运行

解决方法：

```bash
sudo ./tailscale_derp_oneclick.sh
```

### 2. 脚本提示只支持 Ubuntu / Debian

原因：

- 当前系统没有 `apt-get`
- 或者不是 Debian 系发行版

这份脚本就是按 Ubuntu / Debian 写的，需要换对应系统再执行。

### 3. 脚本提示端口已被占用

说明你填的端口已经被别的程序使用。

解决方法：

- 换一个新的 DERP 端口
- 或换一个新的状态页端口

不要让两个端口相同。

### 4. 脚本跑完了，但浏览器打不开状态页

优先检查：

1. 云平台安全组有没有放行
2. 本机防火墙有没有放行
3. 服务是否真的启动成功

可执行：

```bash
systemctl status derp --no-pager
journalctl -u derp -n 50 --no-pager
```

### 5. `tailscale netcheck` 看不到自建 DERP

优先检查：

1. 你有没有把 `/root/tailscale_derp_acl_snippet.json` 正确粘贴到后台
2. ACL 是否成功保存
3. 文件里的公网 IP 是否正确
4. 云平台安全组是否放行了 DERP 端口的 TCP 和 UDP
5. 客户端是否已经重新同步配置

可以在客户端重连后再试一次：

```bash
tailscale down
tailscale up
tailscale netcheck
```

### 6. 你想保留官方 DERP 做兜底

脚本运行时会问你是否保留官方 DERP。

- 选“是”：你的节点不可用时，还能退回官方 DERP
- 选“否”：只使用你自己的 DERP

一般更推荐选“是”，稳定性更好。

---

## 最简操作清单

如果你只想看最短版，就按这个顺序做：

```bash
chmod +x tailscale_derp_oneclick.sh
sudo ./tailscale_derp_oneclick.sh
```

然后：

1. 按提示填写参数
2. 确认开始部署
3. 去云平台安全组放行端口
4. 把 `/root/tailscale_derp_acl_snippet.json` 粘贴到 Tailscale ACL
5. 在客户端执行 `tailscale netcheck`

做到这里，基本就完成了。
