package dev.local.pulsepanel

import dev.local.remotelink.core.Pairing
import dev.local.remotelink.core.PairingCode
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/** 配过对的一台 Mac。instanceId 要取到过一次数据才知道 */
data class PairedMac(val pairing: Pairing, val instanceId: String? = null)

data class Pairings(val items: List<PairedMac> = emptyList(), val selected: Int = 0) {
    val current: PairedMac? get() = items.getOrNull(selected)

    /** 同一个令牌是同一台,换掉原记录;否则新增。加进来的即选中 */
    fun add(pairing: Pairing): Pairings {
        val kept = items.filterNot { it.pairing.token == pairing.token }
        return Pairings(kept + PairedMac(pairing), kept.size)
    }

    /** 对方报了实例标识:同一台 Mac 的旧记录(换过令牌)删掉 */
    fun identified(token: String, instanceId: String): Pairings {
        val kept = items
            .filterNot { it.instanceId == instanceId && it.pairing.token != token }
            .map { if (it.pairing.token == token) it.copy(instanceId = instanceId) else it }
        return keepingSelection(kept)
    }

    /** 记下这次连上的地址,下次先试它 */
    fun updated(pairing: Pairing): Pairings =
        copy(items = items.map { if (it.pairing.token == pairing.token) it.copy(pairing = pairing) else it })

    fun select(index: Int): Pairings = if (index in items.indices) copy(selected = index) else this

    fun removeCurrent(): Pairings = Pairings(items.filterIndexed { index, _ -> index != selected }, 0)

    private fun keepingSelection(next: List<PairedMac>): Pairings {
        val token = current?.pairing?.token
        return Pairings(next, next.indexOfFirst { it.pairing.token == token }.coerceAtLeast(0))
    }

    fun save(): String = buildJsonObject {
        put("selected", selected)
        put(
            "items",
            buildJsonArray {
                items.forEach { mac ->
                    add(
                        buildJsonObject {
                            put("code", PairingCode.encode(mac.pairing))
                            mac.instanceId?.let { put("instanceId", it) }
                        },
                    )
                }
            },
        )
    }.toString()

    companion object {
        /** 读不懂就当一台都没配,重新扫码即可 */
        fun load(text: String?): Pairings = try {
            val root = Json.parseToJsonElement(text.orEmpty()).jsonObject
            val items = root.getValue("items").jsonArray.mapNotNull { mac(it.jsonObject) }
            Pairings(items).select(root.getValue("selected").jsonPrimitive.int)
        } catch (_: IllegalArgumentException) {
            Pairings()
        } catch (_: NoSuchElementException) {
            Pairings()
        }

        private fun mac(entry: JsonObject): PairedMac? {
            val code = entry["code"]?.jsonPrimitive?.content ?: return null
            val outcome = PairingCode.decode(code) as? PairingCode.Outcome.Ok ?: return null
            return PairedMac(outcome.pairing, entry["instanceId"]?.jsonPrimitive?.content)
        }
    }
}
