package com.xiaozhangwangxue.lexora

import android.media.AudioAttributes
import android.media.MediaPlayer
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
  private var mediaPlayer: MediaPlayer? = null
  private var pendingResult: MethodChannel.Result? = null

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    MethodChannel(
      flutterEngine.dartExecutor.binaryMessenger,
      "lexora/audio-player"
    ).setMethodCallHandler { call, result ->
      when (call.method) {
        "playFile" -> {
          val path = call.argument<String>("path")
          val rate = (call.argument<Double>("rate") ?: 1.0).toFloat().coerceIn(0.5f, 2.0f)
          if (path.isNullOrBlank()) {
            result.error("invalid_args", "Missing audio path", null)
          } else {
            playFile(path, rate, result)
          }
        }
        "stop" -> {
          stopCurrent()
          result.success(null)
        }
        else -> result.notImplemented()
      }
    }
  }

  private fun playFile(path: String, rate: Float, result: MethodChannel.Result) {
    stopCurrent()
    try {
      val player = MediaPlayer()
      player.setAudioAttributes(
        AudioAttributes.Builder()
          .setUsage(AudioAttributes.USAGE_MEDIA)
          .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
          .build()
      )
      player.setDataSource(path)
      player.setOnCompletionListener {
        if (mediaPlayer === player) {
          mediaPlayer = null
        }
        player.release()
        val r = pendingResult
        pendingResult = null
        r?.success(true)
      }
      player.setOnErrorListener { _, what, extra ->
        if (mediaPlayer === player) {
          mediaPlayer = null
        }
        player.release()
        val r = pendingResult
        pendingResult = null
        r?.error("play_error", "MediaPlayer error $what/$extra", null)
        true
      }
      player.prepare()
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
        try {
          player.playbackParams = player.playbackParams.setSpeed(rate)
        } catch (_: Exception) {
          // Fallback to default speed if device audio HAL rejects custom speed.
        }
      }
      mediaPlayer = player
      pendingResult = result
      player.start()
    } catch (e: Exception) {
      result.error("load_failed", e.message, null)
    }
  }

  private fun stopCurrent() {
    mediaPlayer?.let {
      try {
        it.stop()
      } catch (_: Exception) {
      }
      it.release()
    }
    mediaPlayer = null
    val r = pendingResult
    pendingResult = null
    r?.success(true)
  }

  override fun onDestroy() {
    stopCurrent()
    super.onDestroy()
  }
}
