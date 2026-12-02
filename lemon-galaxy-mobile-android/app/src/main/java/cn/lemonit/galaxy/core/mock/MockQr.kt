package cn.lemonit.galaxy.core.mock

import java.net.URLDecoder

/**
 * 模拟内核用的扫码登录二维码解析，规则同内核 galaxy-client/src/qr.rs 的 QrPayload::parse：
 * `lemongalaxy://login?v=1&s=<服务器地址>&t=<票据>&k=<一次性密钥>`，每段都要有 `=`，票据只能是字母数字与 - _（最长 128）。
 * 模拟内核不解密钥，只要求 k 非空。
 */
internal object MockQr {
    const val PREFIX = "lemongalaxy://login?"

    data class Payload(val server: String, val ticket: String)

    fun parse(text: String): Payload? {
        val q = text.trim().takeIf { it.startsWith(PREFIX) }?.removePrefix(PREFIX) ?: return null
        var server: String? = null
        var ticket: String? = null
        var key: String? = null
        for (kv in q.split('&')) {
            val i = kv.indexOf('=')
            if (i < 0) return null
            val v = runCatching { URLDecoder.decode(kv.substring(i + 1), "UTF-8") }.getOrNull() ?: return null
            when (kv.substring(0, i)) {
                "s" -> server = v
                "t" -> ticket = v
                "k" -> key = v
            }
        }
        val t = ticket?.takeIf { it.isNotEmpty() && it.length <= 128 && it.all { c -> c.isLetterOrDigit() && c.code < 128 || c == '-' || c == '_' } }
            ?: return null
        if (server.isNullOrEmpty() || key.isNullOrEmpty()) return null
        return Payload(server, t)
    }
}
