# JMS Flatpak 預先下載更新 · Optional Flatpak downloads

## 繁體中文

在 Linux 主機上用自己的帳號啟用這個選用計時器。預設關閉。計時器只為指定的已安裝 JMS 頻道預先下載檔案，安裝和重新啟動仍由你決定。升級時部分執行環境或語言檔仍可能需要下載。

適用於官方 x86_64 使用者安裝版，需有 Python 3、Flatpak、systemd 使用者工作階段及 NetworkManager。僅在 JMS Flatpak 關閉、NetworkManager 明確標示為不計量的 Wi-Fi 或有線網路時執行。網路費率未知或僅為系統推測時跳過。如果下載中開啟 JMS 或網路條件改變，計時器會在下次檢查時停止下載。

在本目錄執行下方指令。已安裝穩定版時將 `beta` 換成 `stable`。先預覽並確認輸出列出想要的頻道，再啟用。停用時選用相同的頻道名稱。這些操作不切換頻道。

## English

Enable this optional user timer on the Linux host. It defaults to off and downloads only the selected installed JMS branch. You still choose when to install and restart. Installation may need additional runtime or language downloads.

Requires the official x86_64 per-user Flatpak, Python 3, a systemd user session and NetworkManager. The helper skips active JMS Flatpak sessions and requires an explicitly unmetered Wi-Fi or Ethernet connection. A guessed or unknown metering status is insufficient. During a transfer it rechecks these conditions about every ten seconds and stops the download if they change.

Run the commands from this directory. Replace `beta` with `stable` for an existing stable installation. Confirm the preview names the intended branch before enabling the timer. Use the same branch to turn it off. The helper leaves your current branch unchanged.

### 預覽 · Preview

```sh
branch=beta
python3 -I -B jms_prefetch.py "$branch" --dry-run
```

### 啟用 · Enable

```sh
install -Dm644 jms_prefetch.py "$HOME/.local/lib/jms/jms_prefetch.py"
install -Dm644 -t "$HOME/.config/systemd/user" jms-flatpak-prefetch@.service jms-flatpak-prefetch@.timer
systemctl --user daemon-reload
systemctl --user enable --now "jms-flatpak-prefetch@${branch}.timer"
systemctl --user list-timers "jms-flatpak-prefetch@${branch}.timer"
```

### 停用 · Disable

```sh
systemctl --user disable --now "jms-flatpak-prefetch@${branch}.timer"
systemctl --user stop "jms-flatpak-prefetch@${branch}.service"
```

[Flatpak update 檔案下載選項 · Flatpak update options](https://docs.flatpak.org/en/latest/flatpak-command-reference.html#flatpak-update)
