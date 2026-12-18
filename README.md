<p align="center">
	<strong>🍬欢迎来到Witt的杂货仓库 !</strong>
</p>



## 📝目录

| [Linux(Ubuntu)指导手册](linux/linux-guide.md) | [Manjaro指导手册](linux/manjaro-guide.md) |
| ----------------------------------------- | ------------------------------------- |
| [Windows指导手册](windows/windows-guide.md)   | [跨平台软件手册](cross-platform-software.md) |
| [Mac指导手册](mac/mac-guide.md)               |                                       |

## 软件包

### 1.`open`

### (1).下载安装

> 适合所有发行版Linux、Mac

```shell
wget https://raw.githubusercontent.com/witt-bit/pc-guide/refs/heads/master/linux/scripts/open.sh

chmod +x open.sh
./open.sh
```

### (2).AUR安装

> 适合Arch Linux、Manjaro
> 地址: https://aur.archlinux.org/packages/open

```shell
yay -S open
```

### 2.书签同步

### (1).下载安装

> 适合 macOS，Chrome 是唯一数据源，其余浏览器为同步目标

```shell
cd /Users/you/codes/open-source/pc-guide/cross-platform/bookmarks
chmod +x bookmark-sync.sh
```

### (2).使用

> 同步到本机安装的 Safari、Brave、Microsoft Edge、Chromium、Vivaldi、Opera、
> Chrome Canary、ego lite、Yandex；没装的浏览器自动跳过

```shell
# 看看本机装了哪些浏览器
./bookmark-sync.sh detect

# 全自动同步（有变化且浏览器开着：先退出，写完再打开）
./bookmark-sync.sh

# 只同步指定浏览器
./bookmark-sync.sh --browsers brave,safari
```

### (3).定时同步

> 加到 crontab（每天 10:01 自动同步）

```cron
1 10 * * * /Users/you/codes/open-source/pc-guide/cross-platform/bookmarks/bookmark-sync.sh > /dev/null 2>&1
```

详细说明见 [cross-platform/bookmarks/README.md](cross-platform/bookmarks/README.md)，
产物（备份、日志、状态）都在 `~/.cache/bookmark-sync/`。
