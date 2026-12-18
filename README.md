<p align="center">
	<strong>🍬欢迎来到Witt的杂货仓库 !</strong>
</p>



## 📝目录

| [Linux(Ubuntu)指导手册](linux/linux-guide.md) | [Manjaro指导手册](linux/manjaro-guide.md) |
| ----------------------------------------- | ------------------------------------- |
| [Windows指导手册](windows/windows-guide.md)   | [跨平台软件手册](cross-platform-software.md) |
| [Mac指导手册](mac/mac-guide.md)               | [书签同步](cross-platform/bookmarks/README.md) |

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

## 书签同步

把 Chrome 的书签单向同步到本机安装的其他浏览器（Safari、Brave、Microsoft Edge、
Chromium、Vivaldi、Opera、Chrome Canary、ego lite），配合 crontab 每天自动跑。

- 单文件脚本：[cross-platform/bookmarks/bookmark-sync.sh](cross-platform/bookmarks/bookmark-sync.sh)
- 详细说明：[cross-platform/bookmarks/README.md](cross-platform/bookmarks/README.md)

```shell
# 看看本机装了哪些浏览器
./bookmark-sync.sh detect

# 全自动同步（有变化且浏览器开着：先退出，写完再打开）
./bookmark-sync.sh

# 只同步指定浏览器
./bookmark-sync.sh --browsers brave,safari
```

加到 crontab（每天 10:01 自动同步）：

```cron
1 10 * * * /Users/you/codes/open-source/pc-guide/cross-platform/bookmarks/bookmark-sync.sh > /dev/null 2>&1
```

Chrome 是唯一数据源，其余浏览器都是同步目标；每次运行自动探测本机浏览器，
没装的自动跳过。产物（备份、日志、状态）都在 `~/.cache/bookmark-sync/`。
