# Windows 原生依賴分發材料

## 目前的建置與發行流程

Windows MPV 編譯與執行以同一個 MSYS2 UCRT64 套件為準。請使用 CMake 3.19 以上版本，以支援讀取 JSON。正式建置使用 `scripts/build_jms_windows.ps1 -NativeMaterials <材料目錄>`。本機直接使用 Flutter 建置時，亦可設定 `JMS_WINDOWS_NATIVE_MATERIALS` 指向已備妥的材料目錄。若未指定本機目錄，外掛會從 [MSYS2 UCRT64](https://repo.msys2.org/mingw/ucrt64/) 下載以 SHA-256 固定的 107 個套件，約 176 MB。ANGLE 另行取得，首次建置仍可能需要網路。

| 項目 | 檔案或 SHA-256 |
|---|---|
| MSYS2 套件 | `mingw-w64-ucrt-x86_64-mpv-0.41.0-8-any.pkg.tar.zst` |
| 套件 SHA-256 | `aca9ce7359c63caa33612d160edad059fd931e1c434a87d6ca01f5af015cac76` |
| `libmpv-2.dll` | `d5e3557e2875d868e1f8cc803912889fc2e9c49d12d7f6595e414acd32359394` |
| 對應來源 | [mingw-w64-mpv-0.41.0-8.src.tar.zst](https://repo.msys2.org/mingw/sources/mingw-w64-mpv-0.41.0-8.src.tar.zst) |
| 來源 SHA-256 | `fa594a8e13fa22300435925ebe57eca1c2a4015b68f00bf506c99fd6a6aff1a4` |

`vendor/media_kit_libs_windows_video` 呼叫 `scripts/jms_windows_mpv.cmake`，依 `config/jms_windows_native.json` 核對整包 SHA-256，再從同一份套件提取 `ucrt64/include/mpv/` 下的四份標頭、`ucrt64/lib/libmpv.dll.a` 與 `ucrt64/bin/libmpv-2.dll`。這個步驟也備妥 MSYS2 的執行階段 DLL，包括 Vulkan 載入器。打包時 `scripts/stage_jms_windows_native.py` 再檢查原生套件、其中的 DLL、匯入相依關係、對應來源和授權，將核對過的 DLL 放入發行目錄。這些雜湊可驗證現有檔案，無法據此保證從來源重建的位元組完全一致。

## MDK 排除

Windows 不再註冊 fvp，僅提供 MPV。舊 MDK 偏好保留，但執行時改用 MPV。
Android 仍保留 MPV 與 Native；這不是新增 Windows Native 播放器。
打包會拒絕 MDK、fvp、MDK FFmpeg 與 libass 獨立 DLL，避免增量建置留下的檔案混入。

## 舊 20260531 預建套件的歷史紀錄

- media_kit_libs_windows_video 1.0.11，鎖定 media-kit revision `cb56b5a6149f1e51086eba473c7e48041c54ab12`。
- 舊版 Windows 編譯材料取自 [DonutWare 20260531 release](https://github.com/DonutWare/mpv-winbuild-cmake/releases/tag/20260531)，檔案 `mpv-dev-x86_64-20260531-git-13a3e3a.7z`。
- 實際 libmpv 回報 MPV `v0.41.0-697-g13a3e3ad0`、FFmpeg `N-124693-gfd9e4fa08`。
- 已取得 MPV `13a3e3ad0e7d21c0db7c85aab3c8f63b47f784d4` 與 FFmpeg `fd9e4fa0813d65bdc04b98043437c3d2b2380dde` 官方來源封存。
- 建置 recipe tag 對應 `5efd298cb51513c2410e4e9029b5e56b83c2aaac`；已保存同版腳本與補丁。

封存 SHA-256：

| 材料 | SHA-256 |
|---|---|
| MPV source | `9a4d356f4c476cc8f26a9d989ea7d1e680157f74a2dae5473f9e9832e809cc97` |
| FFmpeg source | `2c201db7d4c5586131b7621c200c821b4781688b3c1cdf934a75c092f40ce859` |
| Windows recipe | `4f0418959e38abc53af611af90e021d873247dd061995b8af62a7d836dc9d8ac` |

## 舊 20260531 預建套件尚缺的對應材料

該 recipe 的 libass、FFmpeg、MPV ExternalProject 使用 Git repository，未固定 GIT_TAG。
工作流程建置前執行 update，且使用浮動工具鏈映像；不能把今天的分支內容當成既有 DLL 的對應來源。
Release 未提供完整依賴來源包；可查的 20260531 workflow run `26713208608` 未留下可下載 artifact。

仍需該二進位的相依元件版本清單、適用修改與完整相應來源及 notices；尤其是靜態鏈入的依賴。
不能沿用 Android 的原生依賴稽核取代 Windows 材料。
若無法向二進位提供者取得，替代方案是以完整鎖定來源重新建置 Windows libmpv，另行驗證 ABI、解碼與字幕功能。
目前取得兩個主要元件來源及 recipe，不等於所有分發要求已齊備。

## 本機驗證界線

`scripts/check_jms_windows_mpv.py` 使用實際 libmpv 載入合法 H.264／內封 ASS 素材，確認版本與選中軌道。
此無視窗測試不能證明 GPU 輸出、ASS 動畫視覺結果或實體螢幕閃黑已解決。
