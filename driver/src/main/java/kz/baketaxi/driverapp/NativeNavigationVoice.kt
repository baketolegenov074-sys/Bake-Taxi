package kz.baketaxi.driverapp

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Bundle
import android.speech.tts.TextToSpeech
import android.util.Log
import java.util.ArrayDeque
import java.util.Locale

class NativeNavigationVoice(context: Context, initialLanguage: String = "ru") : TextToSpeech.OnInitListener {
    private val audioManager = context.applicationContext.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val focusListener = AudioManager.OnAudioFocusChangeListener { }
    private var engine: TextToSpeech? = TextToSpeech(context.applicationContext, this)
    private var ready = false
    private var language = Locale("ru", "RU")
    private val pendingSpeech = ArrayDeque<String>()

    override fun onInit(status: Int) {
        ready = status == TextToSpeech.SUCCESS
        if (!ready) {
            Log.e(TAG, "TextToSpeech init failed: $status")
            return
        }
        engine?.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()
        )
        val selected = engine?.setLanguage(Locale("ru", "RU")) ?: TextToSpeech.LANG_MISSING_DATA
        if (selected < TextToSpeech.LANG_AVAILABLE) Log.e(TAG, "Russian TTS voice unavailable: $selected")
        flushPendingSpeech()
        Log.i(TAG, "TTS ready; Russian language result=$selected")
    }

    fun setLanguage(code: String): Boolean {
        val requested = if (code.startsWith("kk", true)) Locale("kk", "KZ") else Locale("ru", "RU")
        val tts = engine ?: return false
        if (!ready) { language = requested; return true }
        if (tts.isLanguageAvailable(requested) < TextToSpeech.LANG_AVAILABLE) return false
        language = requested
        return tts.setLanguage(requested) >= TextToSpeech.LANG_AVAILABLE
    }

    fun speak(text: String) {
        if (text.isBlank()) return
        if (!ready || engine == null) {
            if (pendingSpeech.size >= MAX_PENDING) pendingSpeech.removeFirst()
            pendingSpeech.addLast(text)
            Log.w(TAG, "Queued speech while TTS initializes")
            return
        }
        requestAudioFocus()
        val params = Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, 1.0f) }
        val result = engine?.speak(text, TextToSpeech.QUEUE_ADD, params, "bake-warning-\${System.nanoTime()}")
        Log.i(TAG, "TTS speak result=$result text=$text")
    }

    private fun requestAudioFocus() {
        @Suppress("DEPRECATION")
        val result = audioManager.requestAudioFocus(
            focusListener,
            AudioManager.STREAM_MUSIC,
            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK
        )
        if (result != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) Log.w(TAG, "Audio focus not granted: $result")
    }

    private fun flushPendingSpeech() {
        while (ready && pendingSpeech.isNotEmpty()) speak(pendingSpeech.removeFirst())
    }

    fun stop() {
        pendingSpeech.clear()
        engine?.stop()
        @Suppress("DEPRECATION")
        audioManager.abandonAudioFocus(focusListener)
    }

    fun release() {
        pendingSpeech.clear()
        engine?.stop()
        engine?.shutdown()
        engine = null
        ready = false
        @Suppress("DEPRECATION")
        audioManager.abandonAudioFocus(focusListener)
    }

    companion object {
        private const val TAG = "BAKE_TTS"
        private const val MAX_PENDING = 8
    }
}
