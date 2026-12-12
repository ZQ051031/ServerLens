# ServerLens

我自己有几台服务器，有时候就想看一眼哪台掉线了、内存还剩多少，每次都得挨个连 SSH，挺麻烦的。

最开始做的时候，打开就直接进了其中一台的详情。用了一下，感觉还是先把几台放一起比较方便。**平时在 Mac 菜单栏看个大概，想看哪台就点哪台。**

[下载 Mac 版](https://github.com/ZQ051031/ServerLens/releases/latest) · [看一下菜单栏](Docs/menu.png) · [自己编译](#自己编译)

![全部服务器，一台连接异常，一台磁盘快满了](Docs/overview.png)

上面这四台都是示例。比如这里有三台在线，为什么还有两台待查？因为一台连不上，另一台虽然在线，但磁盘已经用了 89%。点一下「待查」就能把这两台单独筛出来。

## 怎么用

Mac 需要 macOS 14 或更新版本，服务器用 Linux，能通过 SSH 密钥登录，装有 `/usr/bin/python3`（3.9 或更新版本）就行。服务器上不用再装一个常驻程序，也不用给面板单独开端口。

1. 在 [Releases](https://github.com/ZQ051031/ServerLens/releases/latest) 下载 `ServerLens-macOS-universal.zip`，解压，把 `ServerLens.app` 拖进「应用程序」。想先看效果的话，第一次打开直接点「查看示例」，不用连自己的服务器。
2. 第一次连这台服务器，先在终端用相同的地址和端口登录，核对好 SSH 主机指纹。回到应用，点「添加服务器」。
3. 填好连接信息，点「测试连接」，成功后再点「添加」。第二台、第三台同理，按 `⌘N` 就可以继续加。

比如你平时是这么连的，下面的域名和用户名换成你自己的。

```sh
ssh -i ~/.ssh/id_ed25519 -p 22 monitor@example.com
```

| 应用里怎么填 | 这个例子填什么 |
| --- | --- |
| 显示名称 | 随便起个自己能认出来的，比如「开发机」 |
| 服务器地址 | `example.com`，也可以填 IPv4 或 IPv6 |
| 端口 | `22` |
| SSH 用户 | `monitor` |
| 密钥文件 | `id_ed25519`，只填文件名，别把私钥内容粘进来 |
| 关注的服务 | 比如 `nginx, docker`，不需要就留空 |

下载版包含 Apple Silicon 和 Intel 两种架构。我在 Apple Silicon 上实际跑过，Intel 还没上机试。安装包用的是本机签名，没有做 Apple 公证。如果 macOS 拦截，建议直接用下面的源码编译。

## 点进去能看到什么

![单台服务器的资源使用率、24 小时趋势和网络速率](Docs/detail.png)

CPU、内存、磁盘、上传和下载速度都能看。曲线可以切换最近 1、6、24 小时，鼠标移上去能看当时的数值。中间重启过，图上也会标出来。

我平时就把窗口关掉，留个菜单栏。默认一分钟刷新一次。想一直看某台的 CPU 或内存，按 `⌘,` 改一下就行。

<img src="Docs/menu.png" alt="菜单栏中切换服务器和查看当前读数" width="340">

- `⌘1` 回到全部服务器，`⌘R` 刷新。应用在前台时按 `⇧⌘M` 也可以打开菜单栏速览。
- 某台暂时不用看了，点卡片右下角的「…」暂停采集。远端服务照常运行。从列表移除也只会删掉这台 Mac 上的连接设置。
- 点窗口左上角的红色按钮以后，菜单栏还在。要完全退出就按 `⌘Q`。

## 有几个地方说一下

**为什么刚打开只有一个点？** 服务器上已有 `sysstat`、能用 `sadf` 读到历史数据的话，会一起显示。没有的话就从这次打开开始画，退出应用后本机的采样不会保留。

**终端能连，应用连不上？** 目前用的是 Mac 自带的 SSH，直连服务器，密钥放在 `~/.ssh/` 里。应用不读取 `~/.ssh/config` 里的别名和跳板机配置，也没有密码登录。密钥有口令的话，先在本机 SSH 代理里解锁。遇到指纹变化，先核对服务器身份。

**服务状态怎么看？** 这里看的是 systemd 单元。只填平时应该一直运行的服务，执行完就退出的任务容易被当成异常。服务在运行，也可能碰到业务请求失败的情况。

**配置存在哪？** 本机的 `~/Library/Application Support/ServerLens Community/servers.json`。应用通过 SSH 发送[采集脚本](Sources/collector.py)，不会把私钥写进配置，也不用注册账号。建议用普通用户连接。提 Issue 的时候别把连接配置、IP 和密钥发上来。

## 自己编译

用 SwiftUI 和 AppKit 写的，装好 Xcode 命令行工具和 Python 3 后，在终端运行下面几行。

```sh
git clone https://github.com/ZQ051031/ServerLens.git
cd ServerLens
bash test.sh
bash build.sh
open build/ServerLens.app
```

默认只编译当前 Mac 的架构。想同时支持 Apple Silicon 和 Intel，可以用 `UNIVERSAL=1 bash build.sh build/ServerLens-universal.app`。构建脚本会保留已有的应用，重复构建时换个输出文件名就行。

[GPL-3.0](LICENSE)
