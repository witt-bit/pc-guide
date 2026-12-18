# Chrome 书签同步到其他浏览器

把 Chrome 的书签同步到本机安装的其他浏览器，配合 crontab 定时自动执行。

Chrome 是唯一数据源，其他浏览器都是同步目标：Brave、Microsoft Edge、Chromium、
Vivaldi、Opera、Chrome Canary、ego lite、Yandex、Safari。

每次运行都会自动探测本机装了哪些浏览器，只处理「已安装 + 有 profile 目录」的目标，
没装的浏览器自动跳过，不需要维护配置。浏览器还没生成过 `Bookmarks` 文件（从没存过
书签）时会按 Chrome 书签新建一份。

## 文件

| 文件 | 作用 |
| --- | --- |
| `bookmark-sync.sh` | 唯一入口。bash 包装层（参数、日志、通知）+ 内嵌的 Python 主程序，单文件自包含 |

Python 主程序以 heredoc 形式内嵌在 `bookmark-sync.sh` 末尾，运行时直接交给
`/usr/bin/python3` 执行，不落地临时文件，所以对外只需要这一个文件——crontab
直接指向仓库里的它即可，不需要部署副本或软链接。

早期只支持 Safari 的两个脚本（`chrome_to_safari.py`、`chrome-to-safari-bookmarks.sh`）
已被取代，旧版文件与它留下的 `.chrome_bookmarks.sha256`、`.sync_count` 状态文件均已删除；
旧备份 `backup/Bookmarks.plist.*` 仍能被 `restore` 识别。中间产物全部在
`~/.cache/bookmark-sync/`，部署目录 `~/.scripts/auto-scripts/` 里已不再放书签相关文件。

修改脚本时的注意点：`bookmark-sync.sh` 里的 Python 载荷用 `<<'BOOKMARK_SYNC_PY'`
heredoc 包裹（带引号的终止符，不做变量展开），所以 Python 代码里不能出现单独一行的
`BOOKMARK_SYNC_PY`；整个文件仍然只能用一个 bash 语法检查通过，改完记得跑：

```bash
bash -n bookmark-sync.sh && ./bookmark-sync.sh detect
```

## 快速开始

```bash
# 1. 看看本机装了哪些浏览器
./bookmark-sync.sh detect

# 2. 同步（有变化且浏览器开着：先退出，同步完再打开）
./bookmark-sync.sh
```

不用部署。直接把 crontab 指向仓库里的这个文件就行：

```cron
# 每天 10:01 同步书签；无变化时直接退出，有变化且浏览器开着就退出后同步再打开
1 10 * * * /Users/you/codes/open-source/pc-guide/cross-platform/bookmarks/bookmark-sync.sh > /dev/null 2>&1
```

脚本会自己解析软链接（真用软链接也能找到真实路径），但推荐直接写绝对路径。

## 用法

```bash
./bookmark-sync.sh                    # 全自动同步（cron 用这个）
./bookmark-sync.sh --browsers brave       # 只同步 Brave
./bookmark-sync.sh --browsers brave safari edge   # 只同步这三个
./bookmark-sync.sh --browsers brave,safari        # 逗号写法也行
./bookmark-sync.sh --browsers brave --browsers safari # 重复写也行
./bookmark-sync.sh --bar-only         # 只同步书签栏，不动「其他书签」
./bookmark-sync.sh --no-quit          # 浏览器在运行时跳过，而不是退出重开
./bookmark-sync.sh --keep-logs 7      # 日志只保留 7 个（一天一个文件）
./bookmark-sync.sh --keep-backups 10  # 每个浏览器只保留 10 份备份
./bookmark-sync.sh detect             # 打印探测结果
./bookmark-sync.sh config             # 打印生效的配置与路径
./bookmark-sync.sh restore            # 从最近一次备份恢复
```

可选的浏览器 key（`detect` 会列出本机实际可用的）：`safari`、`brave`、`edge`、
`chromium`、`vivaldi`、`opera`、`chrome_canary`、`ego_lite`、`yandex`。写错会报错并提示可用列表，退出码 `1`。

也可以直接调 Python 主程序（调试时方便，参数完全一样）。因为它是内嵌的，用管道把
文件里的载荷喂给 python 即可：

```bash
sed -n "/<<'BOOKMARK_SYNC_PY'\$/,/^BOOKMARK_SYNC_PY\$/p" bookmark-sync.sh \
  | sed '1d;$d' | /usr/bin/python3 - detect --json
```

日常还是建议走 `./bookmark-sync.sh`，日志和通知才会记录。

## crontab

```bash
crontab -e
```

```cron
# 每天 10:01 同步书签；无变化时直接退出，有变化且浏览器开着就退出后同步再打开
1 10 * * * /Users/you/codes/open-source/pc-guide/cross-platform/bookmarks/bookmark-sync.sh > /dev/null 2>&1
```

不用把脚本复制到 `~/.scripts/auto-scripts/`，直接指向仓库里的路径即可——单文件自包含，
没有相对路径依赖。

脚本自己的产物全部放在缓存目录 `~/.cache/bookmark-sync/`，和部署目录分开。删掉整个
目录也没关系——书签本身在浏览器里，下次运行会自动重建需要的子目录：

```
~/.cache/bookmark-sync/
├── logs/bookmark_sync_YYYYMMDD.log     # 一天一个，默认保留 30 个
├── backup/<浏览器>/<文件>.<profile>.<时间戳>
└── last_sync.json                      # 上次同步结果，仅供查看
```

### 保留策略

日志条数和备份份数都可以调，默认都是 30。

```bash
./bookmark-sync.sh --keep-logs 7 --keep-backups 10

# crontab 里直接用参数
1 10 * * * /Users/you/codes/open-source/pc-guide/cross-platform/bookmarks/bookmark-sync.sh --keep-logs 7 --keep-backups 10 > /dev/null 2>&1
```

- `--keep-logs N`：日志文件保留 N 个，默认 30。
- `--keep-backups N`：每个浏览器每个 profile 保留 N 份备份，默认 30。
- 设成 `0` 表示不清理、全部保留；非法值忽略（日志侧）或报错（Python 侧 `type=int`）。
- 注意日志是**一天一个文件**，所以 `--keep-logs 30` 约等于 30 天，但不是按日期算的，
  而是按文件个数算的。

### 配置

不想每次都写参数，可以把配置写在 `~/.config/bookmark-sync/config` 里，格式是
`KEY=VALUE`，`#` 开头是注释，支持 `~` 展开：

```ini
# 产物目录，默认 ~/.cache/bookmark-sync
CACHE_DIR=~/.cache/bookmark-sync
KEEP_BACKUPS=10
KEEP_LOGS=14
# 等待浏览器退出的秒数，默认 20
QUIT_TIMEOUT=20
# Chrome 用哪个 profile，默认 Default
CHROME_PROFILE=Default
```

优先级：命令行参数 > 环境变量 `BOOKMARK_SYNC_<KEY>` > 配置文件 > 内置默认值。
跑 `./bookmark-sync.sh config` 可以看到当前实际生效的值和配置文件路径。

默认路径约定：日志、备份、状态文件都在 `~/.cache/bookmark-sync/` 下，配置在
`~/.config/bookmark-sync/config`，两者都跟部署目录（`~/.scripts/auto-scripts/`）无关。

### 权限

cron 需要在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」里勾选 `/usr/sbin/cron`，
否则读不到 Safari 与 Chrome 的书签文件（会报 `Operation not permitted`）。

## 行为说明

- **只同步书签栏和「其他书签」两栏**，`synced`（移动设备书签）不动。
- **先比对再动手**：开跑先算一次「有没有差异」，完全一致时直接退出，连正在运行的
  浏览器都不会被打扰（cron 每天跑也不会有闪退感）。
- **内容一致就跳过**，不会无谓改写文件；退出码 `0` 表示无变化，`2` 表示有更新，
  `1` 表示失败。
- **写入前按目标 + profile 备份**，默认保留最近 30 份（`--keep-backups` 可改），位置
  `~/.cache/bookmark-sync/backup/<浏览器>/`，可用 `restore` 回滚。
- **多 profile 全部覆盖**：Chromium 系会遍历 `Default`、`Profile 1`……每个带
  `Preferences` 或 `Bookmarks` 的 profile 目录都会同步，扩展目录不会被误认。
- **书签文件缺失自动新建**：profile 存在但没有 `Bookmarks` 时，按 Chrome 书签生成
  一份符合 Chromium 结构的文件（含 `synced` 根节点），浏览器启动后能正常读取。
- **guid 保持不变**，重复同步不会让书签变成「新书签」。
- **纯自动，不需要人工确认**：先比对，无差异直接退出；有差异时目标浏览器在运行就
  先优雅退出、写入、再重新打开；不在运行就直接写入。Chromium 系退出时会把内存里的
  书签写回磁盘，所以运行中不能直接改文件。想避免自动关浏览器，用 `--no-quit`
  让它在运行时跳过。

## 支持的浏览器

| 浏览器 | 数据位置 |
| --- | --- |
| Brave | `~/Library/Application Support/BraveSoftware/Brave-Browser/<profile>/Bookmarks` |
| Microsoft Edge | `~/Library/Application Support/Microsoft Edge/<profile>/Bookmarks` |
| Chromium | `~/Library/Application Support/Chromium/<profile>/Bookmarks` |
| Vivaldi | `~/Library/Application Support/Vivaldi/<profile>/Bookmarks` |
| Opera | `~/Library/Application Support/com.operasoftware.Opera/Bookmarks` |
| Chrome Canary | `~/Library/Application Support/Google/Chrome Canary/<profile>/Bookmarks` |
| ego lite | `~/Library/Application Support/Citro Labs/ego lite/<profile>/Bookmarks` |
| Yandex | `~/Library/Application Support/Yandex/YandexBrowser/<profile>/Bookmarks` |
| Safari | `~/Library/Safari/Bookmarks.plist` |

暂不支持（`detect` 会提示原因）：

- **Arc**：书签存在 `StorableSidebar.json`，格式与 Chromium 不同。
- **Firefox**：书签在 `places.sqlite`，需要单独实现。

## 已知限制

- 只做单向同步：Chrome → 其他浏览器。在 Brave 里加的书签下次同步会被 Chrome 覆盖。
- Chrome 登录账号后，书签会存在 `AccountBookmarks` 而不是 `Bookmarks`，脚本会按
  `Bookmarks` → `AccountBookmarks` → `Bookmarks.bak` 的顺序自动取第一个可用的。
- Safari 只写书签栏（`BookmarksBar`），Safari 自己加进书签栏的条目也会被覆盖。
- Chromium 系写入时把 `checksum` 置空，浏览器启动后会自行重算。实测 Brave /
  Chrome 都能正常接受外部写入，不回滚、不损坏，guid 也会保留。
- Safari 写入后会 `killall cfprefsd`，否则书签栏可能显示旧内容。

## 测试（不碰真实浏览器数据）

几个环境变量可以把路径整体重定向到临时目录，用假数据验证：

```bash
mkdir -p /tmp/fh/apps
BOOKMARK_SYNC_HOME=/tmp/fh \
BOOKMARK_SYNC_APP_DIRS=/tmp/fh/apps \
BOOKMARK_SYNC_CACHE_DIR=/tmp/fh/.cache/bookmark-sync \
BOOKMARK_SYNC_CONFIG_DIR=/tmp/fh/.config/bookmark-sync \
./bookmark-sync.sh
```

- `BOOKMARK_SYNC_HOME`：家目录，浏览器书签路径都基于它。
- `BOOKMARK_SYNC_APP_DIRS`：冒号分隔的 `.app` 搜索目录。
- `BOOKMARK_SYNC_CACHE_DIR`：备份、日志、状态文件的根目录。
- `BOOKMARK_SYNC_CONFIG_DIR`：配置文件目录，默认 `~/.config/bookmark-sync`。
- `BOOKMARK_SYNC_QUIT_TIMEOUT`：等待浏览器退出的秒数，默认 20。
- `BOOKMARK_SYNC_PYTHON`：用哪个 python3，默认 `/usr/bin/python3`。
