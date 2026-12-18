# link to ~/.config/fish/conf.d/homebrew.fish

# 这里只保留「让 fish 能找到并运行 brew」所必需的内容。
#
# HOMEBREW_* 的偏好设置不放这里：Homebrew 只从 brew.env 读取它们
# （用户级为 ~/.homebrew/brew.env），写在 shell 配置里会触发警告，
# 且对 GUI 启动的进程、cron 任务不生效。

# 加载 brew 的完整环境：HOMEBREW_PREFIX/CELLAR/REPOSITORY、PATH、MANPATH、INFOPATH。
# 必须带 fish 参数，否则输出的是 bash/zsh 语法，fish 无法执行。
# 内部用 fish_add_path --move，能把 bin 与 sbin 提到 /usr/bin 之前，
# 因此不需要再单独写 fish_add_path。
eval (/opt/homebrew/bin/brew shellenv fish)
