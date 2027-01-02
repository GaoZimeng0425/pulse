package dev.local.pulsepanel

/** 常亮策略:连续连不上满一分钟就放开,让系统熄屏;连上即恢复 */
data class ScreenPolicy(private val failingSince: Long? = null) {
    fun succeeded() = ScreenPolicy()

    fun failed(now: Long) = ScreenPolicy(failingSince ?: now)

    fun keepOn(now: Long): Boolean = failingSince == null || now - failingSince < RELEASE_AFTER_MS

    private companion object {
        const val RELEASE_AFTER_MS = 60_000L
    }
}
