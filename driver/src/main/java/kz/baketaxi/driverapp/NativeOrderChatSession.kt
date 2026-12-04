package kz.baketaxi.driverapp

import android.app.Activity
import android.app.Dialog
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.view.Gravity
import android.view.inputmethod.EditorInfo
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.WebSocket
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Order-scoped driver chat. The listener remains active while the order is active,
 * even when the chat dialog is closed.
 */
class NativeOrderChatSession(
    private val activity: Activity,
    private val repository: NativeSupabaseRepository,
    val orderId: String,
    private val onPassengerMessage: (JSONObject) -> Unit,
    private val onOpened: () -> Unit
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val messages = mutableListOf<JSONObject>()
    private var socket: WebSocket? = null
    private var heartbeatJob: Job? = null
    private var reconnectJob: Job? = null
    private var dialog: Dialog? = null
    private var messageColumn: LinearLayout? = null
    private var messageScroll: ScrollView? = null
    private var input: EditText? = null
    private var closed = false
    private var joining = false

    val isDialogOpen: Boolean get() = dialog?.isShowing == true

    fun start() {
        scope.launch {
            try {
                val initial = withContext(Dispatchers.IO) { repository.fetchOrderMessages(orderId) }
                for (i in 0 until initial.length()) initial.optJSONObject(i)?.let { addMessage(it, false) }
            } catch (error: Exception) {
                Toast.makeText(activity, error.message ?: "Не удалось загрузить историю чата", Toast.LENGTH_LONG).show()
            }
            connect()
        }
    }

    fun show() {
        if (closed || dialog != null) return
        onOpened()

        // Full-screen chat: the message list owns the flexible space, while
        // the quick replies and composer remain anchored above the IME.
        val root = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
            setPadding(dp(16), dp(8), dp(16), dp(8))
            fitsSystemWindows = true
            clipToPadding = false
        }

        val header = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        header.addView(TextView(activity).apply {
            text = "Чат с пассажиром"
            textSize = 21f
            setTextColor(Color.rgb(16, 39, 69))
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER_VERTICAL
        }, LinearLayout.LayoutParams(0, -1, 1f))
        header.addView(TextView(activity).apply {
            text = "×"
            textSize = 32f
            gravity = Gravity.CENTER
            setTextColor(Color.rgb(55, 65, 75))
            contentDescription = "Закрыть чат"
            isClickable = true
            isFocusable = true
            setOnClickListener { dialog?.dismiss() }
        }, LinearLayout.LayoutParams(dp(48), dp(48)))
        root.addView(header, LinearLayout.LayoutParams(-1, dp(60)))

        messageColumn = LinearLayout(activity).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(4), dp(6), dp(4), dp(6))
        }
        messageScroll = ScrollView(activity).apply {
            isFillViewport = true
            clipToPadding = false
            addView(messageColumn, FrameLayout.LayoutParams(-1, -2))
        }
        root.addView(messageScroll, LinearLayout.LayoutParams(-1, 0, 1f))

        val quickScroll = HorizontalScrollView(activity).apply {
            isHorizontalScrollBarEnabled = false
            clipToPadding = false
            isFillViewport = false
        }
        val quickRow = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        listOf(
            "Я на месте, выходите",
            "Буду через 2 минуты",
            "Подойдите к дороге",
            "Где вы стоите?"
        ).forEach { phrase ->
            quickRow.addView(Button(activity).apply {
                text = phrase
                textSize = 13f
                isAllCaps = false
                minHeight = dp(40)
                minimumHeight = dp(40)
                includeFontPadding = true
                setTextColor(Color.rgb(25, 75, 120))
                background = GradientDrawable().apply {
                    cornerRadius = dp(18).toFloat()
                    setColor(Color.rgb(232, 241, 250))
                }
                setPadding(dp(14), dp(4), dp(14), dp(4))
                setOnClickListener { send(phrase) }
            }, LinearLayout.LayoutParams(-2, dp(48)).apply {
                rightMargin = dp(8)
            })
        }
        quickScroll.addView(quickRow, FrameLayout.LayoutParams(-2, -1))
        root.addView(quickScroll, LinearLayout.LayoutParams(-1, dp(56)))

        val compose = LinearLayout(activity).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(4), 0, 0)
        }
        input = EditText(activity).apply {
            hint = "Сообщение пассажиру"
            setSingleLine(true)
            textSize = 16f
            imeOptions = EditorInfo.IME_ACTION_SEND or EditorInfo.IME_FLAG_NO_EXTRACT_UI
            setPadding(dp(12), 0, dp(8), 0)
            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_SEND) {
                    send(text?.toString().orEmpty())
                    true
                } else false
            }
        }
        compose.addView(input, LinearLayout.LayoutParams(0, dp(52), 1f))
        compose.addView(Button(activity).apply {
            text = "➤ Отправить"
            textSize = 14f
            isAllCaps = false
            minHeight = dp(48)
            minimumHeight = dp(48)
            setTextColor(Color.WHITE)
            background = GradientDrawable().apply {
                cornerRadius = dp(12).toFloat()
                setColor(Color.rgb(25, 111, 190))
            }
            minWidth = 0
            setPadding(dp(14), 0, dp(14), 0)
            setOnClickListener { send(input?.text?.toString().orEmpty()) }
        }, LinearLayout.LayoutParams(dp(132), dp(52)).apply {
            leftMargin = dp(8)
        })
        root.addView(compose, LinearLayout.LayoutParams(-1, dp(60)))

        dialog = Dialog(activity).apply {
            setContentView(root)
            setOnDismissListener {
                messageColumn = null
                messageScroll = null
                input = null
                dialog = null
            }
            show()
            window?.setBackgroundDrawableResource(android.R.color.white)
            window?.setSoftInputMode(
                WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
                    WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN
            )
            window?.setLayout(
                WindowManager.LayoutParams.MATCH_PARENT,
                WindowManager.LayoutParams.MATCH_PARENT
            )
            window?.decorView?.fitsSystemWindows = true
        }
        renderMessages()
    }

    private fun dp(value: Int): Int =
        (value * activity.resources.displayMetrics.density).toInt()

    private fun connect() {
        if (closed || joining || socket != null) return
        joining = true
        scope.launch {
            try {
                val ws = repository.subscribeOrderMessages(
                    orderId,
                    onMessage = { message ->
                        scope.launch {
                            val isNew = addMessage(message, true)
                            if (isNew && message.optString("sender_id") != repository.userId) {
                                onPassengerMessage(message)
                            }
                        }
                    },
                    onStatus = { connected, detail ->
                        scope.launch {
                            if (connected) {
                                joining = false
                            } else if (!closed) {
                                joining = false
                                socket = null
                                scheduleReconnect(detail)
                            }
                        }
                    }
                )
                if (closed) {
                    ws.close(1000, "order closed")
                    return@launch
                }
                socket = ws
                joining = false
                heartbeatJob?.cancel()
                heartbeatJob = scope.launch {
                    while (isActive && socket === ws) {
                        delay(20_000L)
                        if (socket === ws) repository.sendRealtimeHeartbeat(ws)
                    }
                }
            } catch (error: Exception) {
                joining = false
                scheduleReconnect(error.message ?: "Не удалось подключить чат")
            }
        }
    }

    private fun scheduleReconnect(reason: String) {
        if (closed || reconnectJob?.isActive == true) return
        reconnectJob = scope.launch {
            delay(3500L)
            if (!closed) connect()
        }
    }

    private fun addMessage(message: JSONObject, scroll: Boolean): Boolean {
        val id = message.optLong("id", -1L)
        if (id >= 0 && messages.any { it.optLong("id", -2L) == id }) return false
        messages.add(JSONObject(message.toString()))
        messages.sortBy { it.optLong("id", Long.MAX_VALUE) }
        renderMessages(scroll)
        return true
    }

    private fun renderMessages(scroll: Boolean = true) {
        val column = messageColumn ?: return
        column.removeAllViews()
        if (messages.isEmpty()) {
            column.addView(TextView(activity).apply {
                text = "Сообщений пока нет"
                textSize = 13f
                setTextColor(Color.GRAY)
                gravity = Gravity.CENTER
                setPadding(8, 24, 8, 24)
            })
            return
        }
        messages.forEach { message ->
            val mine = message.optString("sender_id") == repository.userId
            val bubble = TextView(activity).apply {
                text = message.optString("body") + "\n" + timeLabel(message.optString("created_at"))
                textSize = 14f
                setTextColor(Color.rgb(25, 40, 55))
                setPadding(12, 8, 12, 7)
                background = GradientDrawable().apply {
                    cornerRadius = 18f
                    setColor(if (mine) Color.rgb(225, 239, 253) else Color.rgb(242, 244, 247))
                }
                maxWidth = (activity.resources.displayMetrics.widthPixels * 0.76f).toInt()
            }
            val row = LinearLayout(activity).apply {
                gravity = if (mine) Gravity.END else Gravity.START
                setPadding(0, 3, 0, 3)
                addView(bubble)
            }
            column.addView(row, LinearLayout.LayoutParams(-1, -2))
        }
        if (scroll) messageScroll?.post { messageScroll?.fullScroll(View.FOCUS_DOWN) }
    }

    private fun timeLabel(value: String): String {
        return try {
            val parser = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss", Locale.US)
            val date: Date = parser.parse(value.take(19)) ?: return ""
            SimpleDateFormat("HH:mm", Locale.getDefault()).format(date)
        } catch (_: Exception) { "" }
    }

    private fun send(raw: String) {
        val body = raw.trim()
        if (body.isEmpty()) return
        if (body.length > 1000) {
            Toast.makeText(activity, "Максимум 1000 символов", Toast.LENGTH_SHORT).show()
            return
        }
        val composeInput = input
        if (composeInput?.text?.toString()?.trim() == body) composeInput.setText("")
        scope.launch {
            try {
                val sent = withContext(Dispatchers.IO) { repository.sendOrderMessage(orderId, body) }
                addMessage(sent, true)
            } catch (error: Exception) {
                if (composeInput != null && composeInput.text.isNullOrEmpty()) composeInput.setText(body)
                Toast.makeText(activity, error.message ?: "Не удалось отправить сообщение", Toast.LENGTH_LONG).show()
            }
        }
    }

    fun close() {
        if (closed) return
        closed = true
        reconnectJob?.cancel()
        heartbeatJob?.cancel()
        socket?.close(1000, "order finished")
        socket = null
        dialog?.dismiss()
        dialog = null
        scope.cancel()
    }
}
