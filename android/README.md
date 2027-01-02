# Pulse 副屏(安卓)

只做配对、取数、常亮;画面在 `app/src/main/assets/panel.html`。设计见 `.scratch/phone-view/spec.md`,决策见 `docs/adr/0014`。

先在仓库根跑一次 `git submodule update --init`(连接库 remote-link)。

```sh
export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
export ANDROID_HOME=~/Library/Android/sdk
./gradlew :app:testDebugUnitTest :app:assembleDebug
~/Library/Android/sdk/platform-tools/adb install -r app/build/outputs/apk/debug/app-debug.apk
```

用法:Mac 上打开 Pulse 设置「通用」→「副屏」,设备上点左上角扫码。点左上角的名字可以切换、添加、删除 Mac。

发版流水线不打这个包。
