package cn.lemonit.galaxy.app

import cn.lemonit.galaxy.core.bridge.DeviceInfo
import java.util.concurrent.ConcurrentHashMap

/** 临时协助连上的设备（合成 id assist:…）：不在账号设备列表里，但远程桌面、终端、文件要能按 id 找到名称与平台。 */
object AssistPeers {
    const val ID_PREFIX = "assist:"
    private val devices = ConcurrentHashMap<String, DeviceInfo>()

    fun put(d: DeviceInfo) {
        devices[d.id] = d
    }

    fun device(id: String): DeviceInfo? = if (id.startsWith(ID_PREFIX)) devices[id] else null

    fun clear() = devices.clear()
}
