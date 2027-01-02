package dev.local.pulsepanel

import dev.local.remotelink.client.Dialer
import dev.local.remotelink.client.Reached
import dev.local.remotelink.core.Endpoint
import dev.local.remotelink.core.LinkRejectedException
import dev.local.remotelink.core.LinkRejection
import dev.local.remotelink.core.Pairing
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible

/** 取一次快照。GET 没有副作用,几个地址可以同时试 */
class SnapshotClient(private val dialer: Dialer = Dialer()) {
    suspend fun fetch(pairing: Pairing, path: String = SNAPSHOT): Reached<String> =
        dialer.firstReachable(pairing.endpoints) { endpoint ->
            runInterruptible(Dispatchers.IO) { get(endpoint, pairing.token, path) }
        }

    private fun get(endpoint: Endpoint, token: String, path: String): String {
        // 直连,不走系统代理:代理到不了对端。
        val connection = URL("http://$endpoint$path").openConnection(Proxy.NO_PROXY) as HttpURLConnection
        try {
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            connection.setRequestProperty("Authorization", "Bearer $token")
            return when (val status = connection.responseCode) {
                200 -> connection.inputStream.use { input ->
                    val body = ByteArrayOutputStream()
                    val chunk = ByteArray(8192)
                    while (true) {
                        val count = input.read(chunk)
                        if (count < 0) break
                        body.write(chunk, 0, count)
                        if (body.size() > MAX_BODY) throw IOException("回应过大")
                    }
                    body.toString("UTF-8")
                }
                401 -> throw LinkRejectedException(LinkRejection.Unauthorized)
                403 -> throw LinkRejectedException(LinkRejection.ForbiddenSource)
                else -> throw IOException("HTTP $status")
            }
        } finally {
            connection.disconnect()
        }
    }

    companion object {
        const val SNAPSHOT = "/v1/snapshot"
        const val ICONS = "/v1/icons"
        const val DETAILS = "/v1/details"

        private const val TIMEOUT_MS = 4_000
        private const val MAX_BODY = 512 * 1024
    }
}
