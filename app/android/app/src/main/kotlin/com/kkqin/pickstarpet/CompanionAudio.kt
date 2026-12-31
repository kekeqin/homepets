package com.kkqin.pickstarpet

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.SoundPool
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** One local effect voice and one optional Today loop, confined to the main thread. */
internal class CompanionAudio(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "pickstarpet/audio")
    private val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val effects = listOf("progress", "complete", "growth", "pet", "place")
    private var active = false
    private var pool: SoundPool? = null
    private val samples = mutableMapOf<String, Int>()
    private val loaded = mutableSetOf<Int>()
    private var stream = 0
    private var lastEffect = -1000L
    private var music: MediaPlayer? = null
    private var gardenPositionMs = 0
    private var started = false
    private val fade = Handler(Looper.getMainLooper())
    private val musicAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA)
        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
        .build()
    private var focus: AudioManager.OnAudioFocusChangeListener? = null
    private var request: AudioFocusRequest? = null

    private val unplug = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) silence()
        }
    }

    init {
        val filter = IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(unplug, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(unplug, filter)
        }
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "prepare" -> if (call.arguments == true) prepare() else releaseEffects()
                    "play" -> play(call.arguments as? String ?: "")
                    "garden" -> if (call.arguments == true) startMusic() else stopMusic()
                    "resetGarden" -> stopMusic(remember = false)
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            } catch (error: Exception) {
                Log.w(TAG, "Audio unavailable: ${call.method}", error)
                if (call.method == "garden") stopMusic()
                result.error("audio", "本机声音暂不可用", null)
            }
        }
    }

    private fun asset(name: String) = context.assets.openFd(
        FlutterInjector.instance().flutterLoader()
            .getLookupKeyForAsset("assets/audio/companion/$name.wav")
    )

    private fun prepare() {
        if (pool != null) return
        val player = SoundPool.Builder()
            .setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build())
            .setMaxStreams(1)
            .build()
        pool = player
        player.setOnLoadCompleteListener { source, sample, status ->
            if (pool === source && status == 0) loaded.add(sample)
            if (status != 0) Log.w(TAG, "Could not load sample $sample")
        }
        for (name in effects) {
            try {
                asset(name).use { samples[name] = player.load(it, 1) }
            } catch (error: Exception) {
                Log.w(TAG, "Missing effect $name", error)
            }
        }
    }

    private fun play(name: String) {
        if (!active || manager.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        val now = SystemClock.elapsedRealtime()
        // Never interrupt a result with a pet tap, or replay a cold sample later.
        if (name == "pet" && now - lastEffect < 450) return
        val sample = samples[name] ?: return
        if (sample !in loaded) return
        stream = pool?.play(sample, 1f, 1f, 1, 0, 1f) ?: 0
        if (stream != 0) lastEffect = now
    }

    private fun releaseEffects() {
        pool?.release()
        pool = null
        samples.clear()
        loaded.clear()
        stream = 0
        lastEffect = -1000L
    }

    @Suppress("DEPRECATION")
    private fun acquireFocus(player: MediaPlayer): Boolean {
        val listener = AudioManager.OnAudioFocusChangeListener { change ->
            if (music === player && change < 0) stopMusic()
        }
        val gain = AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        val result = if (Build.VERSION.SDK_INT >= 26) {
            val focusRequest = AudioFocusRequest.Builder(gain)
                .setAudioAttributes(musicAttributes)
                .setWillPauseWhenDucked(true)
                .setOnAudioFocusChangeListener(listener)
                .build()
            request = focusRequest
            manager.requestAudioFocus(focusRequest)
        } else {
            manager.requestAudioFocus(listener, AudioManager.STREAM_MUSIC, gain)
        }
        if (result != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return false
        focus = listener
        return true
    }

    private fun startReady(player: MediaPlayer) {
        // A close, route change or interruption can win the race with the seek.
        if (music !== player || started) return
        try {
            if (!active || manager.isMusicActive || !acquireFocus(player)) {
                stopMusic()
                return
            }
            player.setVolume(0f, 0f)
            player.start()
            started = true
            // Re-enter partway through the waveform without a full-volume edge.
            for (step in 1..10) {
                fade.postDelayed({
                    if (music !== player) return@postDelayed
                    val gain = step / 10f
                    try {
                        player.setVolume(gain, gain)
                    } catch (error: IllegalStateException) {
                        Log.w(TAG, "Cannot fade in music", error)
                        stopMusic(remember = false)
                    }
                }, step * 16L)
            }
        } catch (error: RuntimeException) {
            Log.w(TAG, "Cannot start music", error)
            stopMusic(remember = false)
        }
    }

    @Suppress("DEPRECATION")
    private fun startMusic() {
        if (!active || music != null || manager.isMusicActive) return
        val player = MediaPlayer()
        music = player
        player.setAudioAttributes(musicAttributes)
        asset("garden").use { player.setDataSource(it.fileDescriptor, it.startOffset, it.length) }
        player.isLooping = true
        player.setOnErrorListener { source, what, extra ->
            Log.w(TAG, "Music stopped ($what/$extra)")
            if (music === source) stopMusic(remember = false)
            true
        }
        player.setOnSeekCompleteListener { source -> startReady(source) }
        player.setOnPreparedListener { source ->
            if (music !== source) return@setOnPreparedListener
            try {
                val position = gardenPositionMs
                if (position <= 0 || position >= source.duration) {
                    startReady(source)
                } else if (Build.VERSION.SDK_INT >= 26) {
                    source.seekTo(position.toLong(), MediaPlayer.SEEK_CLOSEST)
                } else {
                    source.seekTo(position)
                }
            } catch (error: RuntimeException) {
                Log.w(TAG, "Cannot resume music", error)
                stopMusic(remember = false)
            }
        }
        player.prepareAsync()
    }

    @Suppress("DEPRECATION")
    private fun stopMusic(remember: Boolean = true) {
        if (!remember) gardenPositionMs = 0
        val player = music ?: return
        music = null
        fade.removeCallbacksAndMessages(null)
        if (remember && started) {
            try {
                gardenPositionMs = player.currentPosition.coerceAtLeast(0)
            } catch (error: IllegalStateException) {
                Log.w(TAG, "Cannot read playback position", error)
                gardenPositionMs = 0
            }
        }
        started = false
        player.release()
        val listener = focus
        focus = null
        if (listener != null) {
            if (Build.VERSION.SDK_INT >= 26) {
                request?.let { manager.abandonAudioFocusRequest(it) }
            } else {
                manager.abandonAudioFocus(listener)
            }
        }
        request = null
    }

    private fun silence() {
        if (stream != 0) pool?.stop(stream)
        stream = 0
        stopMusic()
    }

    fun pause() {
        active = false
        silence()
    }

    fun resume() {
        // Starting the loop also requires a fresh, visible Today request from Dart.
        active = true
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        context.unregisterReceiver(unplug)
        pause()
        releaseEffects()
    }

    private companion object {
        const val TAG = "CompanionAudio"
    }
}
