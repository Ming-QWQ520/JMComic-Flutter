package com.ming.jmcomic

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.Collections
import java.util.concurrent.Executors

/**
 * 原生图片预加载/解码/乱序还原（v0.1.5）。
 *
 * 为什么用 Kotlin 实现（替代 Dart 侧 _preload）：
 * - 下载、解码、切片重拼、JPEG 编码全部跑在后台线程池，
 *   不占用 Dart UI isolate（Dart 实现的图片重拼 + PNG 编码会
 *   与翻页/滚动争抢主 isolate 时间片，预加载体感"没起作用"）；
 * - 预取结果以解码后的位图字节缓存在原生 LruCache，阅读器
 *   翻页时零解码零重拼直接上屏。
 *
 * 算法与 Dart 侧 Scramble / 官方 2.1.15 完全一致：
 * - 是否乱序：descrambleId >= scrambleId 且非 .gif；
 * - 切片数 r：md5(descrambleId + filename) 末字符 ASCII 码，
 *   id ∈ [268850, 421925] 时 r %= 10；id >= 421926 时 r %= 8；
 *   查表 [2,4,6,8,10,12,14,16,18,20]；
 * - 重拼：按高度垂直等切，源图自底部起的第 c 片画到顶部起的第 c 片，
 *   余数并入第 0 片。
 */
object ImagePreloader {

    /** 图片请求头（与 Dart 侧 JmClient._imgHeaders 一致，防 CDN 拦截）。 */
    private const val UA = "okhttp/3.12.0"

    /** 预取线程池：4 并发下载 + 解码。 */
    private val executor = Executors.newFixedThreadPool(4)

    /** 主线程 Handler：MethodChannel.Result 只能在 platform 线程回调。 */
    private val mainHandler = Handler(Looper.getMainLooper())

    /** 已完成的结果缓存（url → 还原后的 JPEG 字节）。约 64MB。 */
    private val cache: LruCache<String, ByteArray> = object : LruCache<String, ByteArray>(64 * 1024 * 1024) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

    /** 单飞去重：同一 url 只有一个在途任务。 */
    private val inFlight: MutableSet<String> = Collections.synchronizedSet(HashSet<String>())

    /**
     * 获取一张图片（已解码 + 乱序还原 + JPEG 编码）。
     * 命中缓存立即返回；未命中时同步下载处理（阅读器首次进入时使用）。
     */
    fun fetch(url: String, descrambleId: Long, scrambleId: Long): ByteArray? {
        cache.get(url)?.let { return it }
        return try {
            val result = downloadAndProcess(url, descrambleId, scrambleId)
            if (result != null) {
                cache.put(url, result)
            }
            result
        } catch (_: Exception) {
            null
        }
    }

    /**
     * 后台预取一组图片（阅读器翻页/滚动触发）。
     * 立即返回；结果写入 [cache]，后续 fetch 直接命中。
     */
    fun preload(urls: List<String>, descrambleId: Long, scrambleId: Long) {
        for (u in urls) {
            if (cache.get(u) != null) continue
            if (!inFlight.add(u)) continue
            executor.execute {
                try {
                    val result = downloadAndProcess(u, descrambleId, scrambleId)
                    if (result != null) {
                        cache.put(u, result)
                    }
                } catch (_: Exception) {
                    // 单张失败静默：阅读器 fetch 时会走 Dart 兜底下载
                } finally {
                    inFlight.remove(u)
                }
            }
        }
    }

    /** 清空缓存（章节切换时调用，回收内存）。 */
    fun clear() {
        cache.evictAll()
    }

    // ------------------------------------------------------------------
    // 下载 + 处理
    // ------------------------------------------------------------------

    private fun downloadAndProcess(
        url: String,
        descrambleId: Long,
        scrambleId: Long,
    ): ByteArray? {
        val raw = download(url) ?: return null
        // gif 不做乱序还原（与 Dart / 官方一致）
        if (descrambleId < scrambleId || url.contains(".gif", ignoreCase = true)) {
            return raw
        }
        val filename = filenameFromUrl(url)
        val num = segmentCount(descrambleId, filename)
        if (num <= 1) return raw
        val bitmap = decode(raw) ?: return raw
        val fixed = descramble(bitmap, num)
        if (fixed === bitmap) {
            // 无需重拼：回收解码位图后返回原始字节。
            bitmap.recycle()
            return raw
        }
        val out = encodeJpeg(fixed)
        fixed.recycle()
        bitmap.recycle()
        return out
    }

    /** HttpURLConnection 下载（UA 与 Dart 侧一致）。 */
    private fun download(url: String): ByteArray? {
        var conn: HttpURLConnection? = null
        return try {
            conn = URL(url).openConnection() as HttpURLConnection
            conn.connectTimeout = 15000
            conn.readTimeout = 20000
            conn.instanceFollowRedirects = true
            conn.setRequestProperty("User-Agent", UA)
            conn.setRequestProperty("Accept", "image/avif,image/webp,image/apng,image/*,*/*;q=0.8")
            conn.setRequestProperty("Accept-Encoding", "identity")
            if (conn.responseCode != 200) return null
            val bytes = conn.inputStream.use { it.readBytes() }
            // 魔数校验（拦截 200 状态的反爬网页）
            if (bytes.size < 4 || !looksLikeImage(bytes)) null else bytes
        } catch (_: Exception) {
            null
        } finally {
            conn?.disconnect()
        }
    }

    private fun looksLikeImage(b: ByteArray): Boolean {
        if (b.size < 12) return false
        // JPEG
        if (b[0] == 0xFF.toByte() && b[1] == 0xD8.toByte()) return true
        // PNG
        if (b[0] == 0x89.toByte() && b[1] == 0x50.toByte() &&
            b[2] == 0x4E.toByte() && b[3] == 0x47.toByte()
        ) return true
        // GIF
        if (b[0] == 'G'.code.toByte() && b[1] == 'I'.code.toByte() &&
            b[2] == 'F'.code.toByte()
        ) return true
        // WEBP (RIFF....WEBP)
        if (b.size >= 12 && b[0] == 'R'.code.toByte() && b[1] == 'I'.code.toByte() &&
            b[2] == 'F'.code.toByte() && b[3] == 'F'.code.toByte() &&
            b[8] == 'W'.code.toByte() && b[9] == 'E'.code.toByte() &&
            b[10] == 'B'.code.toByte() && b[11] == 'P'.code.toByte()
        ) return true
        // BMP
        if (b[0] == 'B'.code.toByte() && b[1] == 'M'.code.toByte()) return true
        return false
    }

    /** URL → 文件名（不含扩展名，与 Dart Scramble.filenameFromUrl 一致）。 */
    private fun filenameFromUrl(imgUrl: String): String {
        var u = imgUrl
        val qi = u.indexOf('?')
        if (qi >= 0) u = u.substring(0, qi)
        val start = u.lastIndexOf('/') + 1
        var name = if (start > 0) u.substring(start) else u
        val dot = name.lastIndexOf('.')
        if (dot >= 0) name = name.substring(0, dot)
        return name
    }

    /** 切片数（与 Dart Scramble.scrambleNum / 官方 JS 一致）。 */
    private fun segmentCount(id: Long, filename: String): Int {
        val table = intArrayOf(2, 4, 6, 8, 10, 12, 14, 16, 18, 20)
        val sum = md5Hex("$id$filename")
        if (sum.isEmpty()) return 10
        var r = sum.last().code
        if (id in 268850L..421925L) {
            r %= 10
        } else if (id >= 421926L) {
            r %= 8
        }
        return if (r in 0..9) table[r] else 10
    }

    private fun md5Hex(s: String): String {
        return try {
            val md = MessageDigest.getInstance("MD5")
            val d = md.digest(s.toByteArray(Charsets.UTF_8))
            d.joinToString("") { "%02x".format(it) }
        } catch (_: Exception) {
            ""
        }
    }

    private fun decode(bytes: ByteArray): Bitmap? {
        val opts = BitmapFactory.Options().apply {
            // 漫画页无透明通道：RGB_565 减半内存（长图 8000×20000 也不会
            // 在 4 并发下压爆堆），JPEG 输出视觉无损。
            inPreferredConfig = Bitmap.Config.RGB_565
        }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    }

    /**
     * 乱序重拼（与 Dart Scramble.descramble / 官方 canvas 逻辑一致）：
     * 源图自底部起的第 c 片画到顶部起的第 c 片，余数并入第 0 片。
     */
    private fun descramble(src: Bitmap, num: Int): Bitmap {
        val w = src.width
        val h = src.height
        if (h < num || num <= 1) return src
        val out = Bitmap.createBitmap(w, h, Bitmap.Config.RGB_565)
        val canvas = Canvas(out)
        // 对齐 Dart 侧 FilterQuality.none：关闭双线性插值，
        // 逐像素搬移避免切片边缘发虚。
        val paint = Paint().apply { isFilterBitmap = false }
        val rem = h % num
        val base = h / num
        for (c in 0 until num) {
            var sliceH = base
            val srcY = h - base * (c + 1) - rem
            var dstY = base * c
            if (c == 0) {
                sliceH += rem
            } else {
                dstY += rem
            }
            canvas.drawBitmap(
                src,
                Rect(0, srcY, w, srcY + sliceH),
                Rect(0, dstY, w, dstY + sliceH),
                paint,
            )
        }
        return out
    }

    /** 编码为 JPEG（比 PNG 快 5-10 倍，q92 视觉无损）。 */
    private fun encodeJpeg(b: Bitmap): ByteArray? {
        return try {
            val bos = ByteArrayOutputStream()
            b.compress(Bitmap.CompressFormat.JPEG, 92, bos)
            bos.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    // ------------------------------------------------------------------
    // MethodChannel 装配
    // ------------------------------------------------------------------

    fun register(channel: MethodChannel) {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "preload" -> {
                    val urls = call.argument<List<String>>("urls") ?: emptyList()
                    val id = (call.argument<Number>("descrambleId") ?: 0L).toLong()
                    val sid = (call.argument<Number>("scrambleId") ?: 0L).toLong()
                    // 阅读器主线程只做调度，下载在后台线程池。
                    executor.execute { preload(urls, id, sid) }
                    result.success(null)
                }
                "fetch" -> {
                    val url = call.argument<String>("url") ?: ""
                    val id = (call.argument<Number>("descrambleId") ?: 0L).toLong()
                    val sid = (call.argument<Number>("scrambleId") ?: 0L).toLong()
                    // 缓存命中（快路径）在调用线程直接回；未命中转
                    // 后台线程执行，结果通过主线程 Handler 回调。
                    val hit = cache.get(url)
                    if (hit != null) {
                        result.success(hit)
                    } else {
                        executor.execute {
                            val bytes = try {
                                fetch(url, id, sid)
                            } catch (_: Exception) {
                                null
                            }
                            mainHandler.post {
                                try {
                                    result.success(bytes)
                                } catch (_: IllegalStateException) {
                                    // 调用方（阅读器页）已销毁：结果丢弃
                                }
                            }
                        }
                    }
                }
                "clear" -> {
                    clear()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
