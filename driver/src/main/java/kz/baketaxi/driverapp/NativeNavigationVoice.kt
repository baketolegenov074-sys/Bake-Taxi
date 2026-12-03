package kz.baketaxi.driverapp

import android.content.Context
import android.speech.tts.TextToSpeech
import android.util.Log
import java.util.ArrayDeque
import java.util.Locale

class NativeNavigationVoice(context: Context, initialLanguage: String = "ru") : TextToSpeech.OnInitListener {
    private var engine: TextToSpeech? = TextToSpeech(context.applicationContext, this)
    private var ready = false
    private var language = if (initialLanguage.startsWith("kk", true)) Locale("kk", "KZ") else Locale("ru", "RU")
    private val pendingSpeech = ArrayDeque<String>()

    override fun onInit(status: Int) {
        ready = status == TextToSpeech.SUCCESS
        if (!ready) {
            Log.w(TAG, "TextToSpeech initialization failed: status=$status")
            return
        }
        val selected = engine?.setLanguage(language) ?: TextToSpeech.LANG_MISSING_DATA
        if (selected < TextToSpeech.LANG_AVAILABLE) {
            Log.w(TAG, "TTS language unavailable: $language; falling back to Russian")
            language = Locale("ru", "RU")
            engine?.setLanguage(language)
        }
        flushPendingSpeech()
    }

    fun setLanguage(code: String): Boolean {
        val requested = if (code.startsWith("kk", true)) Locale("kk", "KZ") else Locale("ru", "RU")
        language = requested
        val tts = engine ?: return false
        if (!ready) return true
        if (tts.isLanguageAvailable(requested) < TextToSpeech.LANG_AVAILABLE) return false
        return tts.setLanguage(requested) >= TextToSpeech.LANG_AVAILABLE
    }

    fun speak(text: String) {
        if (text.isBlank()) return
        if (!ready || engine == null) {
            if (pendingSpeech.size >= MAX_PENDING) pendingSpeech.removeFirst()
            pendingSpeech.addLast(text)
            return
        }
        engine?.speak(text, TextToSpeech.QUEUE_ADD, null, "bake-driver-navigation-\${System.nanoTime()}")
    }

    private fun flushPendingSpeech() {
        while (ready && pendingSpeech.isNotEmpty()) {
            val next = pendingSpeech.removeFirst()
            engine?.speak(next, TextToSpeech.QUEUE_ADD, null, "bake-driver-navigation-\${System.nanoTime()}")
        }
    }

    fun stop() {
        pendingSpeech.clear()
        engine?.stop()
    }

    fun release() {
        pendingSpeech.clear()
        engine?.stop()
        engine?.shutdown()
        engine = null
        ready = false
    }

    companion object {
        private const val TAG = "BAKE_TTS"
        private const val MAX_PENDING = 8
    }
}
