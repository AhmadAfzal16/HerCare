package com.hercare.app

import android.content.Context
import android.media.AudioAttributes
import android.media.SoundPool
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException

/** Keeps short bundled cues decoded so a phase change doesn't wait on a media load. */
internal class PracticeAudioBridge(
    private val context: Context,
    messenger: BinaryMessenger,
    private val assetKey: (String) -> String,
) {
    private val channel = MethodChannel(messenger, "hercare.practice/phase_audio")
    private val pool = SoundPool.Builder()
        .setMaxStreams(4)
        .setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build(),
        )
        .build()
    private val samples = mutableMapOf<String, Int>()
    private val loading = mutableMapOf<Int, String>()
    private val waiters = mutableMapOf<String, MutableList<(Boolean) -> Unit>>()
    private val streams = mutableMapOf<Int, Int>()

    init {
        pool.setOnLoadCompleteListener { _, sample, status ->
            val asset = loading.remove(sample) ?: return@setOnLoadCompleteListener
            if (status == 0) samples[asset] = sample
            waiters.remove(asset)?.forEach { it(status == 0) }
        }
        channel.setMethodCallHandler(::handle)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "prepare") {
            val assets = call.argument<List<String>>("assets")?.toSet()
            if (assets == null || assets.size > 52 || assets.any { !assetPath.matches(it) }) {
                result.error("bad_asset", "Only bundled practice cues can be prepared.", null)
                return
            }
            prepare(assets, result)
            return
        }

        val owner = call.argument<Int>("owner")
        if (owner == null) {
            result.error("bad_owner", "Missing audio owner.", null)
            return
        }
        when (call.method) {
            "play" -> {
                val sample = samples[call.argument<String>("asset")]
                stop(owner)
                val stream = sample?.let { pool.play(it, 1f, 1f, 1, 0, 1f) } ?: 0
                if (stream != 0) streams[owner] = stream
                result.success(stream != 0)
            }
            "pause" -> {
                streams[owner]?.let(pool::pause)
                result.success(null)
            }
            "resume" -> {
                streams[owner]?.let(pool::resume)
                result.success(null)
            }
            "stop" -> {
                stop(owner)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun prepare(assets: Set<String>, result: MethodChannel.Result) {
        if (assets.isEmpty()) {
            result.success(true)
            return
        }
        var remaining = assets.size
        var ready = true
        assets.forEach { asset ->
            load(asset) { loaded ->
                ready = ready && loaded
                remaining -= 1
                if (remaining == 0) result.success(ready)
            }
        }
    }

    private fun load(asset: String, done: (Boolean) -> Unit) {
        if (samples.containsKey(asset)) {
            done(true)
            return
        }
        waiters[asset]?.let {
            it.add(done)
            return
        }
        val id = try {
            context.assets.openFd(assetKey(asset)).use { pool.load(it, 1) }
        } catch (_: IOException) {
            0
        }
        if (id == 0) {
            done(false)
            return
        }
        waiters[asset] = mutableListOf(done)
        loading[id] = asset
    }

    private fun stop(owner: Int) {
        streams.remove(owner)?.let(pool::stop)
    }

    fun pause() = pool.autoPause()

    fun dispose() {
        channel.setMethodCallHandler(null)
        pool.setOnLoadCompleteListener(null)
        waiters.values.forEach { callbacks -> callbacks.forEach { it(false) } }
        waiters.clear()
        loading.clear()
        samples.clear()
        streams.clear()
        pool.release()
    }

    private companion object {
        val assetPath = Regex("assets/audio/practice/(en|ur)_[a-z_]+\\.m4a")
    }
}
