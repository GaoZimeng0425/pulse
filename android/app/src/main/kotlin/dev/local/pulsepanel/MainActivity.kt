package dev.local.pulsepanel

import android.annotation.SuppressLint
import android.app.AlertDialog
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.widget.FrameLayout
import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.EditText
import android.widget.Toast
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import dev.local.remotelink.client.DialException
import dev.local.remotelink.core.Pairing
import dev.local.remotelink.core.PairingCode
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONException
import org.json.JSONObject

/** 副屏本体:原生这层管配对、取数和常亮,画面全在 assets/panel.html */
class MainActivity : ComponentActivity() {
    private val client = SnapshotClient()
    private lateinit var web: WebView
    private var pairings = Pairings()
    private var screen = ScreenPolicy()
    private var pageReady = false
    private var view = JSONObject().put("status", "unpaired")
    private var polling: Job? = null
    private var icons = JSONObject()
    private var details = JSONObject()
    /** 下一次取历史等慢数据的时刻(elapsedRealtime) */
    private var detailsDueAt = 0L
    /** 上一次取图标时榜上的组名;榜单没换就不再取。 */
    private var iconNames = emptySet<String>()

    private val scan = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val code = result.data?.getStringExtra(ScanActivity.EXTRA_CODE) ?: return@registerForActivityResult
        addPairing(code)
    }

    private fun addPairing(code: String): Boolean {
        val outcome = PairingCode.decode(code.trim()) as? PairingCode.Outcome.Ok ?: return false
        change(pairings.add(outcome.pairing))
        return true
    }

    /** 手边没有第二块屏幕可扫时,把配对码那段文字粘进来。 */
    private fun showPaste() {
        val input = EditText(this).apply {
            hint = "粘贴配对码"
            maxLines = 4
        }
        AlertDialog.Builder(this)
            .setTitle("粘贴配对码")
            .setView(input)
            .setNegativeButton("取消", null)
            .setPositiveButton("添加") { _, _ ->
                if (!addPairing(input.text.toString())) {
                    Toast.makeText(this, "这段文字不是配对码", Toast.LENGTH_LONG).show()
                }
            }
            .show()
    }

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pairings = Pairings.load(preferences().getString(KEY, null))
        web = WebView(this)
        // 页面只渲染,不自己联网。
        web.settings.javaScriptEnabled = true
        // 版面按固定字号排,不跟系统字号放大,否则行与行会挤到一起。
        web.settings.textZoom = 100
        web.settings.blockNetworkLoads = true
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(page: WebView?, url: String?) {
                pageReady = true
                render()
                showIcons()
                showDetails()
            }
        }
        web.addJavascriptInterface(Shell(), "Shell")
        web.loadUrl("file:///android_asset/panel.html")
        setContentView(fullScreen(web))
        // 有的系统会在弹窗、旋转、回到前台后把状态栏放回来:只要它可见就再收一次。
        window.decorView.setOnApplyWindowInsetsListener { view, insets ->
            if (android.os.Build.VERSION.SDK_INT >= 30 && insets.isVisible(WindowInsets.Type.statusBars())) {
                view.post { hideSystemBars() }
            }
            view.onApplyWindowInsets(insets)
        }
    }

    /** 内容铺到屏幕四边(含挖孔那一侧);挖孔处用页面底色垫开,不压住读数 */
    private fun fullScreen(content: View): View {
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        if (android.os.Build.VERSION.SDK_INT >= 30) window.setDecorFitsSystemWindows(false)
        return FrameLayout(this).apply {
            setBackgroundColor(Color.rgb(0x1a, 0x1a, 0x1d))
            addView(content)
            setOnApplyWindowInsetsListener { view, insets ->
                val cutout = insets.displayCutout
                view.setPadding(
                    cutout?.safeInsetLeft ?: 0, cutout?.safeInsetTop ?: 0,
                    cutout?.safeInsetRight ?: 0, cutout?.safeInsetBottom ?: 0,
                )
                insets
            }
        }
    }

    override fun onResume() {
        super.onResume()
        window.decorView.post { hideSystemBars() }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        window.decorView.post { hideSystemBars() }
    }

    override fun onStart() {
        super.onStart()
        restart(keepReadings = true)
    }

    override fun onStop() {
        polling?.cancel()
        super.onStop()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars()
    }

    private fun hideSystemBars() {
        // 新接口之外再置一次旧的全屏标志:个别国产系统只认旧的。
        window.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN)
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility =
            View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_LAYOUT_STABLE or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
        if (android.os.Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.apply {
                hide(WindowInsets.Type.systemBars())
                systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        }
    }

    /** 前台才取数:退到后台或熄屏即停(onStop) */
    private fun restart(keepReadings: Boolean = false) {
        polling?.cancel()
        screen = ScreenPolicy()
        // 从后台切回来还是同一台 Mac:上一次的画面留着(标成过时),不清成"正在连接"。
        val previous = view.opt("snapshot").takeIf { keepReadings }
        if (previous == null) {
            icons = JSONObject()
            iconNames = emptySet()
            showIcons()
            details = JSONObject()
            showDetails()
        }
        detailsDueAt = 0L
        keepScreenOn(true)
        view = JSONObject().put("status", if (pairings.current == null) "unpaired" else "connecting")
            .put("snapshot", previous)
        render()
        polling = lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                while (true) {
                    poll()
                    delay(INTERVAL_MS)
                }
            }
        }
    }

    private suspend fun poll() {
        val mac = pairings.current ?: return
        try {
            val reached = client.fetch(mac.pairing)
            val snapshot = JSONObject(reached.value)
            screen = screen.succeeded()
            if (snapshot.optInt("protocolVersion") != PROTOCOL) {
                view = JSONObject().put("status", "upgrade")
            } else {
                var next = pairings.updated(mac.pairing.preferring(reached.endpoint))
                snapshot.optString("instanceID").takeIf { it.isNotEmpty() }?.let {
                    next = next.identified(mac.pairing.token, it)
                }
                if (next != pairings) save(next)
                view = JSONObject().put("status", "ok").put("snapshot", snapshot)
                refreshIcons(next.current?.pairing ?: mac.pairing, snapshot)
                refreshDetails(next.current?.pairing ?: mac.pairing)
            }
        } catch (error: DialException) {
            fail(if (error is DialException.Unauthorized) "unauthorized" else "offline")
        } catch (_: JSONException) {
            fail("offline")
        }
        keepScreenOn(screen.keepOn(SystemClock.elapsedRealtime()))
        render()
    }

    /** 图标只是点缀:取不到就用首字色块,下一轮榜单变了再试 */
    private suspend fun refreshIcons(pairing: Pairing, snapshot: JSONObject) {
        val names = listOf("cpuGroups", "memoryGroups").flatMap { key ->
            val groups = snapshot.optJSONArray(key)
            (0 until (groups?.length() ?: 0)).mapNotNull { groups?.optJSONObject(it) }
                .filter { it.optString("category") == "app" }
                .map { it.optString("name") }
        }.toSet()
        if (iconNames.containsAll(names)) return
        try {
            icons = JSONObject(client.fetch(pairing, SnapshotClient.ICONS).value)
            iconNames = names
            showIcons()
        } catch (error: DialException) {
            Log.w(TAG, "图标没取到", error)
        } catch (error: JSONException) {
            Log.w(TAG, "图标认不出", error)
        }
    }

    /** 历史、日历、项目榜:一分钟一取;Mac 还没算好就下一轮再试 */
    private suspend fun refreshDetails(pairing: Pairing) {
        val now = SystemClock.elapsedRealtime()
        if (now < detailsDueAt) return
        try {
            details = JSONObject(client.fetch(pairing, SnapshotClient.DETAILS).value)
            detailsDueAt = now + DETAILS_INTERVAL_MS
            showDetails()
        } catch (error: DialException) {
            Log.w(TAG, "历史数据没取到", error)
        } catch (error: JSONException) {
            Log.w(TAG, "历史数据认不出", error)
        }
    }

    private fun showDetails() {
        if (pageReady) web.evaluateJavascript("panel.setDetails($details)", null)
    }

    private fun showIcons() {
        if (pageReady) web.evaluateJavascript("panel.setIcons($icons)", null)
    }

    /** 保留上一次的读数,页面标成过时 */
    private fun fail(status: String) {
        screen = screen.failed(SystemClock.elapsedRealtime())
        view = JSONObject().put("status", status).put("snapshot", view.opt("snapshot"))
    }

    private fun render() {
        if (!pageReady) return
        view.put("mac", pairings.current?.pairing?.name ?: "Mac").put("macCount", pairings.items.size)
        web.evaluateJavascript("panel.update($view)", null)
    }

    private fun keepScreenOn(on: Boolean) {
        if (on) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    private fun preferences() = getSharedPreferences("panel", Context.MODE_PRIVATE)

    private fun save(next: Pairings) {
        pairings = next
        preferences().edit().putString(KEY, next.save()).apply()
    }

    private fun change(next: Pairings) {
        save(next)
        restart()
    }

    private fun showMenu() {
        val names = pairings.items.mapIndexed { index, mac ->
            val mark = if (index == pairings.selected) "✓ " else "　 "
            mark + (mac.pairing.name ?: mac.pairing.endpoints.first().host)
        }
        val actions = buildList {
            add("扫码添加 Mac")
            add("粘贴配对码")
            if (pairings.current != null) add("删除当前这台")
        }
        AlertDialog.Builder(this)
            .setTitle("版本 ${packageManager.getPackageInfo(packageName, 0).versionName}")
            .setItems((names + actions).toTypedArray()) { _, which ->
                when {
                    which < names.size -> change(pairings.select(which))
                    which == names.size -> scan.launch(Intent(this, ScanActivity::class.java))
                    which == names.size + 1 -> showPaste()
                    else -> confirmRemoval()
                }
            }
            .show()
    }

    private fun confirmRemoval() {
        AlertDialog.Builder(this)
            .setMessage("删除这台 Mac 的配对?要再看它需要重新扫码。")
            .setNegativeButton("取消", null)
            .setPositiveButton("删除") { _, _ -> change(pairings.removeCurrent()) }
            .show()
    }

    /** 页面只能叫出原生菜单 */
    private inner class Shell {
        @JavascriptInterface
        fun menu() = runOnUiThread { showMenu() }
    }

    private companion object {
        const val TAG = "PulsePanel"
        const val DETAILS_INTERVAL_MS = 60_000L
        const val KEY = "pairings"
        const val PROTOCOL = 1
        const val INTERVAL_MS = 5_000L
    }
}
