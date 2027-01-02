# 02: 安卓扫码后在桌上看到 CPU / 内存

Status: ready-for-agent
Blocked by: 01

**What to build:** 仓内 `android/` 薄壳 + 打包在 APK 里的网页。
- 扫码配对(先只存一台);remote-link Kotlin 端挑地址;前台每 5 秒取一次,退到后台即停;前台常亮。
- 网页只渲染:横屏,CPU 与内存两列排行,按屏幕大小决定行数,显示数据时刻;版本认不出时提示升级。
- 构建与安装方式参照 RemoteSync 的 `android/`(命令行 gradle + adb),写进本目录 README;所有等待设上限。

**验收:** 小米 Pad 9 Pro Max 与锤子手机上都能扫码看到数据,读数与 Mac 弹窗一致。版面交给用户看。
