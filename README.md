# wemate P4

**Coming soon.**

2.8 英寸 480×480 圆屏 · 特斯拉蓝牙仪表

![wemate P4 爆炸图](images/exploded.jpg)

![同一块运动表盘，三种屏幕](images/compare.png)

<p align="center"><img src="images/dial.png" alt="运动表盘" width="420"></p>

## Wemate App（iOS）

手机通过蓝牙连接 P4 仪表：

- **设置**：通过蓝牙修改表盘、屏幕方向和亮度、数据来源、VIN、主副表和调试选项。第一次连接时，仪表屏幕上会显示 6 位配对码，在 App 里输入一次就行。
- **升级**：在线检查更新（用手机的网络下载，再经蓝牙传给仪表），也可以选本地的 `.wmfw` 文件（包括自己编译的固件，只校验完整性）。当服务器不可用或尚未发布时，从 GitHub Releases 的 p4.json 检查更新。主程序与恢复程序分别检查更新，V0.6 和 V1.1 共用 P4 升级包，不动 C5。仪表卡在升级模式（`WeMate-XXXX-UPD`）时也能直接连上去重刷。

源码在 `App/`，用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 生成工程：

```sh
xcodegen generate
bash Scripts/build_ipa.sh   # 出未签名 ipa
```

推送到 `main` 后 GitHub Actions 会自动编译，在 Actions 页面下载 `Wemate_v<版本>.ipa`，用自签工具安装。版本号在 `App/Info.plist` 的 `CFBundleShortVersionString`。图标由 `Tools/make_icon.py` 生成。
