# companion_flutter

伴生 App（Flutter，iOS / Android）。代码在 `lib/src`：`screens/`（聊天、商城、胶囊、
签到、遗嘱、游戏、线下活动、个人页、后台入口等）、`payment/`、`voice/`、`chat/`、
`api/`、`auth/`、`services/` 等。

## 运行与构建入口

所有入口都会先 `flutter clean` 并校验源码指纹（`scripts/fresh-build.sh`、
`scripts/flutter_build_guard.py`），保证装到设备上的是当前本地源码。

| 脚本 | 用途 |
|---|---|
| `scripts/run-iphone-simulator.sh`、`run-iphone-device.sh` | iPhone 模拟器 / 真机；`FLAVOR=dev`（默认，`com.bansheng.dev`）或 `prod` |
| `scripts/run-ipad-simulator.sh`、`run-ipad-device.sh` | iPad 模拟器 / 真机 |
| `scripts/run-android-device.sh` | 安卓真机，固定 prod 包名 `com.bansheng.prod` 和 release 签名（微信只认一个包名） |
| `scripts/build-testflight.sh` | iOS 打包上传 TestFlight；未预设 `FLAVOR` 时会询问 |
| `scripts/build-android-apk.sh`、`publish-android-apk.sh` | 安卓 APK 构建与发布（见下） |

## Android APK 发布

```bash
./scripts/build-android-apk.sh && \
./scripts/publish-android-apk.sh
```

默认构建 prod/release，生成 `build/android/bansheng-<版本号+build号>.apk`。
发布脚本上传 APK 和二维码到腾讯服务器数据盘，服务器校验大小和 SHA-256 后切换
`latest.json`（Web 首页读取它显示版本），然后刷新 CDN（`dl.banshengcomp.com`），
并在控制台输出 HTTPS 下载链接及可扫描的二维码。脚本不下载公网 APK，公网下载由发布者手动验证。
签名校验、服务器配置及排障说明见 [Android APK 发布文档](deploy/android-apk-publishing.md)。

## 法律文本

`assets/legal/*.txt` 是 App 内用户协议和隐私政策的原文。修改后在 Companion_web 运行
`python3 scripts/build_legal_pages.py` 重新生成官网页面并提交。
