package kz.baketaxi.driverapp

import java.io.IOException

import android.Manifest
import androidx.activity.ComponentActivity
import android.content.pm.PackageManager
import android.content.Intent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.speech.RecognizerIntent
import android.view.inputmethod.InputMethodManager
import android.view.inputmethod.EditorInfo
import android.graphics.Color
import android.graphics.BitmapFactory
import android.net.Uri
import android.provider.MediaStore
import androidx.core.content.FileProvider
import java.io.File
import java.util.UUID
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.media.AudioManager
import android.media.AudioAttributes
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Build
import android.os.Vibrator
import android.os.VibrationEffect
import android.view.Gravity
import android.view.View
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Spinner
import android.widget.AdapterView
import android.widget.Toast
import android.widget.CheckBox
import android.widget.EditText
import android.widget.AutoCompleteTextView
import android.widget.ArrayAdapter
import android.text.Editable
import android.text.TextWatcher
import android.app.AlertDialog
import android.app.Dialog
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import androidx.core.app.NotificationCompat
import android.content.SharedPreferences
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import org.json.JSONObject
import org.json.JSONArray
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import org.maplibre.android.MapLibre
import org.maplibre.android.camera.CameraPosition
import org.maplibre.android.geometry.LatLng
import org.maplibre.android.maps.MapLibreMap
import org.maplibre.android.maps.MapView
import org.maplibre.android.maps.Style
import org.maplibre.android.style.expressions.Expression
import org.maplibre.android.style.layers.CircleLayer
import org.maplibre.android.style.layers.SymbolLayer
import org.maplibre.android.style.layers.Property
import org.maplibre.android.style.layers.PropertyFactory.*
import org.maplibre.android.style.sources.GeoJsonSource
import org.maplibre.geojson.Feature
import org.maplibre.geojson.FeatureCollection
import org.maplibre.geojson.Point

/**
 * Native Android driver application.
 * MapLibre owns map rendering; Android owns the screen and location lifecycle.
 */
class MainActivity : ComponentActivity(), LocationListener {
    private val navy = Color.rgb(16, 39, 69)
    private val gold = Color.rgb(244, 184, 35)
    private val ink = Color.rgb(30, 42, 56)
    private val muted = Color.rgb(105, 116, 128)
    private lateinit var mapView: MapView
    private lateinit var screenRoot: FrameLayout
    private var statusBarInsetPixels = 0
    private var map: MapLibreMap? = null
    private lateinit var mapEngine: MapEngineManager
    private lateinit var gpsLabel: TextView
    private lateinit var navigationLabel: TextView
    private lateinit var navigationCard: LinearLayout
    private lateinit var navigationDistanceLabel: TextView
    private lateinit var navigationNextLabel: TextView
    private lateinit var navigationStreetLabel: TextView
    private lateinit var navigationIconLabel: TextView
    private var navigationVoice: NativeNavigationVoice? = null
    private lateinit var roadWarnings: CityRoadWarnings
    // City warning data is fetched once per app session and reused from local cache.
    private var warningDataStatus: TextView? = null
    private var warningBanner: LinearLayout? = null
    private var warningBannerJob: Job? = null
    private val manualRoadWarningPoints = mutableListOf<RoadWarningPoint>()
    private var manualPointPlacement = false
    private var activeStepIndex = 0
    private var announcedStepStage = -1
    private var previousStepDistance: Float? = null
    private var navigationLanguage = "ru"
    private lateinit var onlineLabel: TextView
    private lateinit var speedLabel: TextView
    private lateinit var speedLimitLabel: TextView
    private lateinit var balanceLabel: TextView
    private var speedLimitKmh: Int = 60
    private var lastSpeedLimitLookupAt: Long = 0L
    private var lastSpeedLimitLookupLocation: Location? = null
    private var speedLimitLookupInProgress: Boolean = false
    private var locationManager: LocationManager? = null
    private val permissionCode = 701
    private val prefs: SharedPreferences by lazy { getSharedPreferences("bake_driver_native", MODE_PRIVATE) }
    private val uiLanguage: String
        get() = prefs.getString("ui_language", "ru") ?: "ru"

    private fun uiText(value: String): String {
        if (uiLanguage != "kk") return value
        kazakhUiText[value]?.let { return it }
        if (value.startsWith("Получен · точность ")) return value.replace("Получен · точность ", "Алынды · дәлдігі ")
        if (value.startsWith("Фото загружено: ")) return value.replace("Фото загружено: ", "Фото жүктелді: ")
        if (value.startsWith("Не удалось отправить: ")) return value.replace("Не удалось отправить: ", "Жіберу сәтсіз аяқталды: ")
        if (value.startsWith("Заказ завершён. Начислено: ")) return value.replace("Заказ завершён. Начислено: ", "Тапсырыс аяқталды. Есептелді: ")
        if (value.startsWith("Заказ завершён. К оплате: ")) return value.replace("Заказ завершён. К оплате: ", "Тапсырыс аяқталды. Төлем сомасы: ")
        if (value.startsWith("⇄  Межгород · ")) return value.replace("⇄  Межгород · ", "⇄  Қалааралық · ")
        return value
    }

    private val kazakhUiText = mapOf(
        "Ожидание координат" to "Координаттар күтілуде",
        "Фотографии одобрены" to "Фотосуреттер мақұлданды",
        "Фотографии отправлены / ожидают проверки" to "Фотосуреттер жіберілді / тексерілуде",
        "Отклонено · требуется повторная подача" to "Қабылданбады · қайта жіберу қажет",
        "Загрузите три обязательные фотографии" to "Міндетті үш фотосуретті жүктеңіз",
        "Водительское удостоверение" to "Жүргізуші куәлігі",
        "Техпаспорт автомобиля" to "Көлік құралының техпаспорті",
        "Автомобиль с государственным номером" to "Мемлекеттік нөмірі бар көлік",
        "ОТПРАВИТЬ 3 ФОТО НА ПРОВЕРКУ" to "3 ФОТОНЫ ТЕКСЕРУГЕ ЖІБЕРУ",
        "ID УЧЁТНОЙ ЗАПИСИ" to "ТІРКЕЛГІ ID",
        "Подключение к Supabase ещё не выполнено" to "Supabase жүйесіне қосылмаған",
        "УПРАВЛЕНИЕ" to "БАСҚАРУ",
        "Статус, GPS и данные учётной записи" to "Күйі, GPS және тіркелгі деректері",
        "Выбор доступных типов заказов" to "Қолжетімді тапсырыс түрлерін таңдау",
        "Ошибка загрузки заказов" to "Тапсырыстарды жүктеу қатесі",
        "Точки: загрузка…" to "Нүктелер: жүктелуде…",
        "Следующий манёвр" to "Келесі бұрылыс",
        "GPS: ожидание координат" to "GPS: координаттар күтілуде",
        "Точка посадки" to "Отырғызу орны",
        "Адрес подачи" to "Алу мекенжайы",
        "Звонить" to "Қоңырау шалу",
        "Чат" to "Чат",
        "Весь маршрут" to "Толық маршрут",
        "На месте" to "Орнында",
        "Обновить заказы" to "Тапсырыстарды жаңарту",
        "Показывать Межгород на главном экране" to "Қалааралықты басты экранда көрсету",
        "Верхние уведомления о заказах Межгорода" to "Қалааралық тапсырыстары туралы жоғарғы хабарландырулар",
        "Фильтр направлений" to "Бағыттар сүзгісі",
        "Обновить список" to "Тізімді жаңарту",
        "ТЕКУЩИЙ БАЛАНС" to "АҒЫМДАҒЫ БАЛАНС",
        "Баланс водителя в тенге" to "Жүргізуші балансы, теңгемен",
        "ФОТОКОНТРОЛЬ АВТО И ДОКУМЕНТОВ" to "КӨЛІК ПЕН ҚҰЖАТТАРДЫ ФОТОБАҚЫЛАУ",
        "Загрузка статуса проверки…" to "Тексеру күйі жүктелуде…",
        "Выйти из аккаунта" to "Тіркелгіден шығу",
        "НАЗАД" to "АРТҚА",
        "Выйти из аккаунта?" to "Тіркелгіден шығасыз ба?",
        "Удалить аккаунт?" to "Тіркелгіні жоясыз ба?",
        "Функция удаления аккаунта ещё не подключена." to "Тіркелгіні жою функциясы әлі қосылмаған.",
        "Язык голосовых подсказок" to "Дауыс нұсқауларының тілі",
        "Поддержка / Помощь" to "Қолдау / Көмек",
        "Фотоконтроль" to "Фотобақылау",
        "Чтобы принимать заказы: Фотоконтроль в процессе" to "Тапсырыс қабылдау үшін: фотобақылау жүріп жатыр",
        "Нет соединения с сервером. Проверьте интернет" to "Сервермен байланыс жоқ. Интернетті тексеріңіз",
        "Свободных заявок пока нет" to "Әзірге бос өтінімдер жоқ",
        "Свободных заказов пока нет" to "Әзірге бос тапсырыстар жоқ",
        "Обновить" to "Жаңарту",
        "ЗАБРОНИРОВАТЬ" to "БРОНДАУ",
        "Забронированных рейсов пока нет" to "Әзірге брондалған рейстер жоқ",
        "Начать поездку / Выехать к пассажиру" to "Сапарды бастау / жолаушыға шығу",
        "Забронируйте рейс «С попутчиками», чтобы искать попутчиков по направлению." to "Бағыт бойынша жолаушыларды іздеу үшін «Жолаушылармен» рейсін брондаңыз.",
        "Все четыре места заняты" to "Төрт орынның барлығы бос емес",
        "Добавить попутчика" to "Жолаушы қосу",
        "Попутчиков по этому направлению пока нет" to "Бұл бағытта әзірге жолсеріктер жоқ",
        "Длина маршрута временно недоступна" to "Маршрут ұзындығы уақытша қолжетімсіз",
        "МАРШРУТ ПОПУТЧИКОВ" to "ЖОЛСЕРІКТЕР МАРШРУТЫ",
        "Финальный маршрут может измениться. Максимум — 4 пассажира и 2 посылки" to "Соңғы маршрут өзгеруі мүмкін. Ең көбі — 4 жолаушы және 2 сәлемдеме",
        "Позвонить" to "Қоңырау шалу",
        "Итоговый доход зависит от количества пассажиров и посылок, которое вы отвезли" to "Жалпы табыс жеткізілген жолаушылар мен сәлемдемелер санына байланысты",
        "★ VIP-ПРИОРИТЕТ" to "★ VIP-БАСЫМДЫҚ",
        "★ VIP-ПРИОРИТЕТ · ПЕРВАЯ ОЧЕРЕДЬ" to "★ VIP-БАСЫМДЫҚ · БІРІНШІ КЕЗЕК",
        "Принять за 15 сек." to "15 секунд ішінде қабылдаңыз",
        "ПРОПУСТИТЬ" to "ӨТКІЗІП ЖІБЕРУ",
        "АКТИВНЫЙ ЗАКАЗ" to "БЕЛСЕНДІ ТАПСЫРЫС",
        "ЗАКАЗ ЗАВЕРШЁН" to "ТАПСЫРЫС АЯҚТАЛДЫ",
        "Отменить заказ?" to "Тапсырыстан бас тартасыз ба?",
        "Подтвердите отмену заказа со стороны водителя." to "Жүргізуші тарапынан тапсырыстан бас тартуды растаңыз.",
        "Заказ отменён" to "Тапсырыс тоқтатылды",
        "Пассажир отменил заказ." to "Жолаушы тапсырыстан бас тартты.",
        "Доступна новая версия Bake Taxi" to "Bake Taxi жаңа нұсқасы қолжетімді",
        "Ссылка обновления пока не настроена" to "Жаңарту сілтемесі әлі бапталмаған",
        "Услуги и тарифы" to "Қызметтер мен тарифтер",
        "Выберите адрес" to "Мекенжайды таңдаңыз",
        "Радиус моего района" to "Менің ауданымның радиусы",
        "Настройки поиска" to "Іздеу параметрлері",
        "Изменить адрес: " to "Мекенжайды өзгерту: ",
        "Проверка GPS…" to "GPS тексерілуде…",
        "GPS / геопозиция" to "GPS / орналасқан жер",
        "Проверка сервера…" to "Сервер тексерілуде…",
        "Связь с сервером" to "Сервермен байланыс",
        "Поиск спутников" to "Спутниктер ізделуде",
        "GPS выключен" to "GPS өшірулі",
        "Сервер доступен" to "Сервер қолжетімді",
        "Нет связи" to "Байланыс жоқ",
        "КАБИНЕТ ВОДИТЕЛЯ" to "ЖҮРГІЗУШІ КАБИНЕТІ",
        "Настройки и управление" to "Баптаулар және басқару",
        "Навигатор по умолчанию" to "Әдепкі навигатор",
        "Сфотографируйте документ целиком. Поместите его внутрь рамки, избегайте теней и бликов. Фото проверяется на резкость и освещение." to "Құжатты толық түсіріңіз. Оны жақтаудың ішіне орналастырып, көлеңке мен жарқылдан аулақ болыңыз. Фото анықтығы мен жарығы бойынша тексеріледі.",
        "Документы относятся к новому автомобилю. Действующая машина не заменится до решения владельца." to "Құжаттар жаңа көлікке қатысты. Иесі шешім қабылдағанша қазіргі көлік ауыстырылмайды.",
        "Причина отклонения: " to "Қабылдамау себебі: ",
        "Документы одобрены. Выход на линию разрешён." to "Құжаттар мақұлданды. Желіге шығуға рұқсат берілді.",
        "Данные нового автомобиля" to "Жаңа көлік деректері",
        "Категория автомобиля" to "Көлік санаты",
        "Фотографии нового автомобиля" to "Жаңа көліктің фотосуреттері",
        "Загрузите все три фото прямо здесь. Старый автомобиль останется активным до одобрения владельца." to "Үш фотосуреттің барлығын осында жүктеңіз. Иесі мақұлдағанша ескі көлік белсенді болып қалады.",
        "Профиль и автомобиль" to "Профиль және көлік",
        "Изменение автомобиля отправляется владельцу на одобрение. До решения активная машина не заменяется." to "Көлікті өзгерту өтінімі иесіне мақұлдауға жіберіледі. Шешім шыққанша белсенді көлік ауыстырылмайды.",
        "Нет разрешения на GPS" to "GPS рұқсаты жоқ",
        "Добавить точку" to "Нүкте қосу",
        "Удалить ручную точку" to "Қолмен қосылған нүктені жою",
        "Вернуться к стрелке и ведению по ходу движения" to "Бағыт көрсеткіші мен қозғалысты бақылауға оралу",
        "Моё местоположение GPS" to "Менің GPS орналасқан жерім",
        "ВЫЙТИ" to "ШЫҒУ",
        "ПОНЯТНО" to "ТҮСІНІКТІ",
        "Закрыть" to "ЖАБУ",
        "Отмена" to "БАС ТАРТУ",
        "Отправить" to "ЖІБЕРУ",
        "Все направления" to "Барлық бағыттар",
        "Сохранить" to "САҚТАУ",
        "НЕТ" to "ЖОҚ",
        "ДА, ОТМЕНИТЬ" to "ИӘ, БАС ТАРТУ",
        "Обновить сейчас" to "Қазір жаңарту",
        "Позже" to "КЕЙІН",
        "Отправить на проверку" to "ТЕКСЕРУГЕ ЖІБЕРУ",
        "СОХРАНИТЬ И ПЕРЕДАТЬ НА ПРОВЕРКУ" to "САҚТАУ ЖӘНЕ ТЕКСЕРУГЕ ЖІБЕРУ",
        "Удерживайте нужное место на карте" to "Картадағы қажетті орынды басып тұрыңыз",
        "Телефон пассажира не указан" to "Жолаушының телефон нөмірі көрсетілмеген",
        "Чат появится после подключения активного заказа" to "Чат белсенді тапсырыс қосылғаннан кейін ашылады",
        "Голосовой ввод недоступен на устройстве" to "Құрылғыда дауыспен енгізу қолжетімсіз",
        "Введите минимум 2 символа" to "Кемінде 2 таңба енгізіңіз",
        "Адрес в Шымкенте не найден" to "Шымкенттен мекенжай табылмады",
        "Ожидание GPS для построения маршрута" to "Маршрут құру үшін GPS күтілуде",
        "Маршрут не найден" to "Маршрут табылмады",
        "Ошибка построения маршрута" to "Маршрут құру қатесі",
        "Навигатор не найден" to "Навигатор табылмады",
        "Маршрут сброшен" to "Маршрут тазартылды",
        "Язык не поддерживается установленным голосом Android" to "Бұл тілді Android орнатылған дауысы қолдамайды",
        "Обращение отправлено" to "Өтініш жіберілді",
        "Маршрут перестроен" to "Маршрут қайта құрылды",
        "Выберите хотя бы одну услугу" to "Кемінде бір қызметті таңдаңыз",
        "Для выхода на линию нужен GPS" to "Желіге шығу үшін GPS қажет",
        "Ожидание точных координат GPS. Повторите выход на линию после получения фикса." to "GPS дәл координаттары күтілуде. Координаттар алынған соң желіге қайта шығыңыз.",
        "Ошибка Supabase" to "Supabase қатесі",
        "Список направлений пока не загружен" to "Бағыттар тізімі әлі жүктелмеді",
        "Ошибка бронирования" to "Брондау қатесі",
        "Маршрут межгорода запущен" to "Қалааралық маршрут басталды",
        "Не удалось начать поездку" to "Сапарды бастау мүмкін болмады",
        "Ошибка добавления" to "Қосу қатесі",
        "Расстояние до подачи уточняется" to "Жолаушыға дейінгі қашықтық анықталуда",
        "Рассчитываем длину маршрута…" to "Маршрут ұзындығы есептелуде…",
        "ОТКУДА" to "ҚАЙДАН",
        "КУДА" to "ҚАЙДА",
        "ПРИНЯТЬ" to "ҚАБЫЛДАУ",
        "Заказ возвращён в поиск" to "Тапсырыс қайта іздеуге жіберілді",
        "Пассажир отменил заказ" to "Жолаушы тапсырыстан бас тартты",
        "Заказ уже принят другим водителем" to "Тапсырысты басқа жүргізуші қабылдап қойды",
        "Не удалось принять заказ" to "Тапсырысты қабылдау мүмкін болмады",
        "Статус заказа не загружен. Обновите заказ." to "Тапсырыс күйі жүктелмеді. Тапсырысты жаңартыңыз.",
        "Активный заказ не найден" to "Белсенді тапсырыс табылмады",
        "Статус заказа обновлён. Нажмите новую кнопку." to "Тапсырыс күйі жаңартылды. Жаңа батырманы басыңыз.",
        "Не удалось изменить статус заказа" to "Тапсырыс күйін өзгерту мүмкін болмады",
        "Ошибка статуса" to "Күй қатесі",
        "Документы на проверке. Ожидайте одобрения администратора Bake Taxi." to "Құжаттар тексерілуде. Bake Taxi әкімшісінің мақұлдауын күтіңіз.",
        "Для выхода на линию заполните автомобиль и отправьте три фото через раздел «Профиль»." to "Желіге шығу үшін көлік деректерін толтырып, «Профиль» бөлімінде үш фото жіберіңіз.",
        "На линии · ожидается точный GPS" to "Желіде · GPS дәл координаттары күтілуде",
        "Не удалось восстановить сессию" to "Сеансты қалпына келтіру мүмкін болмады",
        "Ошибка тарифов" to "Тарифтер қатесі",
        "Данные автомобиля изменились. Повторно выйдите на линию после проверки." to "Көлік деректері өзгерді. Тексеруден кейін желіге қайта шығыңыз.",
        "Документы одобрены. Выход на линию разблокирован." to "Құжаттар мақұлданды. Желіге шығуға рұқсат берілді.",
        "Документы отклонены. Откройте профиль, исправьте фото и отправьте повторно." to "Құжаттар қабылданбады. Профильді ашып, фотоларды түзетіп, қайта жіберіңіз.",
        "Допуск на линию приостановлен до проверки документов." to "Құжаттар тексерілгенше желіге шығу тоқтатылды.",
        "Адрес сохранён" to "Мекенжай сақталды",
        "Не удалось найти адрес" to "Мекенжайды табу мүмкін болмады",
        "Навигатор сохранён" to "Навигатор сақталды",
        "Камера недоступна" to "Камера қолжетімсіз",
        "Загрузите все три фотографии." to "Үш фотосуреттің барлығын жүктеңіз.",
        "Три фотографии отправлены на проверку." to "Үш фотосурет тексеруге жіберілді.",
        "Не удалось отправить документы" to "Құжаттарды жіберу мүмкін болмады",
        "Заявка на автомобиль отправлена владельцу. Активная машина сохранена до одобрения." to "Көлікке өтінім иесіне жіберілді. Мақұлданғанша қазіргі көлік белсенді болып қалады.",
        "Укажите марку, цвет, госномер и год из четырёх цифр (1900–2100)." to "Көліктің маркасын, түсін, нөмірін және төрт таңбалы жылын (1900–2100) көрсетіңіз.",
        "Загрузите в этой форме все три фотографии нового автомобиля." to "Жаңа көліктің үш фотосуретін осы пішінде жүктеңіз.",
        "Заявка с тремя фото отправлена владельцу. Старый автомобиль останется активным до одобрения." to "Үш фотосуреті бар өтінім иесіне жіберілді. Мақұлданғанша ескі көлік белсенді болады.",
        "Данные профиля сохранены." to "Профиль деректері сақталды.",
        "Вы прибыли в пункт назначения" to "Межелі жерге келдіңіз",
        "Отправлено на модерацию" to "Модерацияға жіберілді",
        "Ручных точек пока нет" to "Қолмен қосылған нүктелер әзірге жоқ",
        "Ожидание координат GPS" to "GPS координаттары күтілуде",
        "Цена уточняется" to "Бағасы нақтылануда",
        "до подачи" to "жолаушыға дейін",
        "Длина поездки: " to "Сапар ұзындығы: ",
        "по прямой" to "түзу сызықпен",
        "В заказе нет координат пункта Б" to "Тапсырыста B нүктесінің координаттары жоқ",
        "В заказе нет координат подачи А" to "Тапсырыста A нүктесінің координаттары жоқ",
        "Не удалось построить маршрут заказа" to "Тапсырыс бағытын құру мүмкін болмады",
        "Не удалось отменить заказ" to "Тапсырыстан бас тарту мүмкін болмады",
        "Звук новых заказов включён" to "Жаңа тапсырыстардың дыбысы қосулы",
        "Рейс добавлен в «Мои заказы»" to "Рейс «Менің тапсырыстарым» бөліміне қосылды",
        "Комментарий:" to "Түсініктеме:",
        "Создана:" to "Құрылған уақыты:",
        "МЕСТА:" to "ОРЫНДАР:",
        "Ищем попутчиков." to "Жолсеріктер ізделуде.",
        "Ожидание набора группы: 60:00" to "Топтың жиналуын күту: 60:00",
        "Расстояние:" to "Қашықтық:",
        "Итого:" to "Барлығы:",
        "Мелодия следующего заказа:" to "Келесі тапсырыстың әуені:",
        "Пассажир:" to "Жолаушы:",
        "К оплате:" to "Төлемге:",
        "Не удалось сохранить:" to "Сақтау мүмкін болмады:",
        "Установлена версия" to "Орнатылған нұсқа",
        "Минимальная версия приложения:" to "Қолданбаның ең төменгі нұсқасы:",
        "РАБОЧИЙ ЭКРАН" to "ЖҰМЫС ЭКРАНЫ",
        "Заказы рядом" to "Жақын маңдағы тапсырыстар",
        "Текущий заказ" to "Ағымдағы тапсырыс",
        "Вы на линии · новые заявки поступают автоматически" to "Сіз желідесіз · жаңа өтінімдер автоматты түрде келеді",
        "Выйдите на линию, чтобы получать заказы" to "Тапсырыс алу үшін желіге шығыңыз",
        "Вы не на линии" to "Сіз желіде емессіз",
        "Нажмите «На линию», чтобы начать получать заявки" to "Өтінімдерді алу үшін «Желіге шығу» түймесін басыңыз",
        "МЕЖГОРОД" to "ҚАЛААРАЛЫҚ",
        "Заказы на междугородние поездки" to "Қалааралық сапарларға тапсырыстар",
        "Выберите направления и условия поездки" to "Бағыттар мен сапар шарттарын таңдаңыз",
        "ФИНАНСЫ ВОДИТЕЛЯ" to "ЖҮРГІЗУШІ ҚАРЖЫСЫ",
        "Доходы" to "Кірістер",
        "Статистика появится после подключения финансового API" to "Қаржы API қосылғаннан кейін статистика көрсетіледі",
        "Сегодня" to "Бүгін",
        "Доход за смену — ожидает подключения" to "Ауысым кірісі — қосылуды күтуде",
        "История выплат" to "Төлемдер тарихы",
        "Суммы и даты выплат появятся после подключения" to "Төлем сомалары мен күндері қосылғаннан кейін көрсетіледі",
        "Поездки и километры" to "Сапарлар мен километрлер",
        "Статистика завершённых заказов — ожидает подключения" to "Аяқталған тапсырыстар статистикасы — қосылуды күтуде",
        "АККАУНТ ВОДИТЕЛЯ" to "ЖҮРГІЗУШІ ТІРКЕЛГІСІ",
        "Настройки работы в BAKE Taxi" to "BAKE Taxi жұмыс баптаулары",
        "Статус водителя" to "Жүргізуші күйі",
        "На линии · принимаете заказы" to "Желіде · тапсырыстар қабылдануда",
        "Тарифы не выбраны" to "Тарифтер таңдалмаған",
        "Автомобиль · сменить или зарегистрировать" to "Көлік · ауыстыру немесе тіркеу",
        "Новая машина поступит владельцу на проверку; старая останется активной до решения" to "Жаңа көлік иесіне тексеруге жіберіледі; шешім шыққанша ескі көлік белсенді болады",
        "Служба поддержки" to "Қолдау қызметі",
        "Отправить обращение владельцу" to "Иесіне өтініш жіберу",
        "Оферта водителя" to "Жүргізуші офертасы",
        "Условия использования сервиса" to "Қызметті пайдалану шарттары",
        "Политика конфиденциальности водителя" to "Жүргізушінің құпиялылық саясаты",
        "Геолокация, документы и персональные данные" to "Геолокация, құжаттар және жеке деректер",
        "Политика конфиденциальности" to "Құпиялылық саясаты",
        "Заказы" to "Тапсырыстар",
        "Доход" to "Табыс",
        "Осталось" to "Қалды",
        "Путь" to "Жол",
        "Прибытие" to "Келу",
        "Отменить заказ" to "Тапсырыстан бас тарту",
        "Выбран: " to "Таңдалды: ",
        "Открыть технические данные" to "Техникалық деректерді ашу",
        "Выйти на линию" to "Желіге шығу",
        "Эконом" to "Эконом",
        "Комфорт" to "Комфорт",
        "Комфорт+" to "Комфорт+",
        "Минивэн" to "Шағын автобус",
        "Трезвый водитель" to "Сау жүргізуші",
        "Курьер (Мопед)" to "Курьер (мопед)",
        "Доставка" to "Жеткізу",
        "Грузовой" to "Жүк көлігі",
        "Межгород" to "Қалааралық",
        "Эвакуатор" to "Эвакуатор",
        "Шиномонтаж" to "Шина жөндеу",
        "Городское такси" to "Қалалық такси",
        "Пассажир" to "Жолаушы",
        "Оплата не указана" to "Төлем түрі көрсетілмеген",
        "ЗАБРОНИРОВАНО · ОЖИДАЕТ ВЫЕЗДА" to "БРОНДАЛДЫ · ЖОЛҒА ШЫҒУДЫ КҮТУДЕ",
        "АКТИВНЫЙ РЕЙС" to "БЕЛСЕНДІ САПАР",
        "Сбор попутчиков:" to "Жолсеріктерді жинау:",
        "НОВЫЙ ЗАКАЗ" to "ЖАҢА ТАПСЫРЫС",
        "Обновить фото" to "Фотосуретті жаңарту",
        "Пройти фотоконтроль" to "Фото бақылаудан өту",
        "Фото не принято" to "Фото қабылданбады",
        "Все" to "Барлығы",
        "Откуда" to "Қайдан",
        "Куда" to "Қайда",
        "Выезд: " to "Жолға шығу: ",
        "Ищем попутчиков. Нашли " to "Жолсеріктер ізделуде. Табылды: ",
        "НОВЫЙ ЗАКАЗ · " to "ЖАҢА ТАПСЫРЫС · ",
    )

    private var online = false
    private var presenceSynced = false
    private var verificationStatus = "draft"
    private var pendingVehicleApplicationDraft: JSONObject? = null
    private var ownerAllowedTariffs: Set<String> = emptySet()
    private var lastEligibilityRefreshAt = 0L
    private var approvedVehicleSignature = ""
    private var selectedDocumentSlot: String? = null
    private var pendingDocumentPhotoUri: Uri? = null
    private var documentsDialog: AlertDialog? = null
    private val documentSlots = linkedMapOf(
        "driver_license_front_url" to "Водительское удостоверение",
        "car_reg_front_url" to "Техпаспорт автомобиля",
        "car_photo_url" to "Автомобиль с государственным номером"
    )
    private val documentPaths = mutableMapOf<String,String>()
    private val vehicleApplicationPhotoSlots = linkedSetOf<String>()
    private val vehicleApplicationDocumentButtons = mutableMapOf<String, Button>()
    private val profileDocumentButtons = mutableMapOf<String, Button>()
    private var profileDocumentStatus: TextView? = null
    private var profileDocumentSubmitButton: Button? = null
    private var documentPickerFromDialog = false
    private var profileDocumentsSubmittedOnServer = false
    private var polling = false
    private var locationUpdatesStarted = false
    private var driverServiceStarted = false
    private var followControl: TextView? = null
    private var locationReceiverRegistered = false
    private var notificationPermissionRequested = false
    private val notificationPermissionCode = 702
    private var hasCenteredOnGps = false
    private var hasCenteredOnRoadSnap = false
    private var roadLocateWorkerRunning = false
    private var pendingRoadLocateFix: Location? = null
    private var lastRoadLocateAttemptAt = 0L
    private var markerFilterAnchor: Location? = null
    private var navigator = "bake"
    // Service IDs are the stable backend contract for driver service types.
    private val serviceLabels = linkedMapOf(
        "econom" to "Эконом",
        "comfort" to "Комфорт",
        "comfort_plus" to "Комфорт+",
        "minivan" to "Минивэн",
        "sober_driver" to "Трезвый водитель",
        "moped_courier" to "Курьер (Мопед)",
        "delivery" to "Доставка",
        "freight" to "Грузовой",
        "intercity" to "Межгород",
        "tow_truck" to "Эвакуатор",
        "mobile_tire" to "Шиномонтаж"
    )
    private val legacyServiceByTariff = mapOf(
        "econom" to "cityTaxi", "comfort" to "cityTaxi", "comfort_plus" to "cityTaxi",
        "minivan" to "cityTaxi", "sober_driver" to "cityTaxi",
        "moped_courier" to "parcel", "delivery" to "parcel",
        "freight" to "freight", "intercity" to "intercity",
        "tow_truck" to "towTruck", "mobile_tire" to "mobileTire"
    )
    private val activeTariffs = linkedSetOf<String>()
    private var lastTrafficFix: Location? = null
    private val screenScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private lateinit var repository: NativeSupabaseRepository
    private lateinit var ordersContainer: LinearLayout
    private lateinit var tabContent: LinearLayout
    private lateinit var intercityFeedContainer: LinearLayout
    private lateinit var tabScrollPanel: android.widget.ScrollView
    private lateinit var bottomPanel: LinearLayout
    private lateinit var activeOrderPanel: LinearLayout
    private var activeOrderAddress: String = ""
    private var activeOrderPickupAddress: String = ""
    private var activeOrderDestinationAddress: String = ""
    private lateinit var activeOrderAction: Button
    private lateinit var activeOrderStageIcon: TextView
    private lateinit var activeOrderStageTitle: TextView
    private lateinit var activeOrderStageAddress: TextView
    private lateinit var activeOrderTimeValue: TextView
    private lateinit var activeOrderDistanceValue: TextView
    private lateinit var activeOrderArrivalValue: TextView
    private var activeOrderPhone: String = ""
    private var activeOrderChatButton: Button? = null
    private var activeOrderWaitTimerJob: Job? = null
    private var activeOrderWaitLabel: TextView? = null
    private var orderChatSession: NativeOrderChatSession? = null
    private var unreadPassengerMessages = 0
    private var chatUnreadBadge: TextView? = null
    private var passengerMessageBanner: TextView? = null
    private var passengerMessageBannerJob: Job? = null
    private val passengerMessageTone = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 90)
    private var followGps = true
    private var cameraFollowReturnJob: Job? = null
    private var lastCameraMoveTimerResetAt = 0L
    private var activeSectionDialog: Dialog? = null
    private var compassControl: TextView? = null
    private lateinit var panelToggle: Button
    private lateinit var onlineButton: Button
    private val driverTabButtons = linkedMapOf<String, Button>()
    private val driverTabButtonActions = linkedMapOf<String, String>()
    private val driverTabLabels = linkedMapOf<String, String>()
    private lateinit var driverTabsContainer: LinearLayout
    private var selectedDriverTab = "orders"
    private var intercityRoutes = JSONArray()
    private var intercityOrders = JSONArray()
    private var intercityOrderCount = 0
    private var intercitySubtab = "feed"
    private var intercityDepartureDate = ""
    private var myIntercityOrders = JSONArray()
    private var intercityReminderJob: Job? = null
    private var intercityFeedLoaded = false
    private var intercityFeedRefreshInProgress = false
    private val knownIntercityOrderIds = linkedSetOf<String>()
    private val selectedIntercityFrom = linkedSetOf<String>()
    private val selectedIntercityTo = linkedSetOf<String>()
    private var intercityMainOfferEnabled = false
    private var intercityTopNotificationsEnabled = true
    private val activeServices = linkedSetOf<String>()
    private val navigationManager = NativeNavigationManager(this)
    private val driverLocationReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != DriverForegroundService.ACTION_LOCATION) return
            val location = Location("bake-driver-foreground").apply {
                latitude = intent.getDoubleExtra("latitude", Double.NaN)
                longitude = intent.getDoubleExtra("longitude", Double.NaN)
                accuracy = intent.getFloatExtra("accuracy", 999f)
                speed = intent.getFloatExtra("speed", 0f)
                time = intent.getLongExtra("time", System.currentTimeMillis())
                setElapsedRealtimeNanos(intent.getLongExtra("elapsedRealtimeNanos", android.os.SystemClock.elapsedRealtimeNanos()))
                if (intent.getBooleanExtra("hasBearing", false)) bearing = intent.getFloatExtra("bearing", 0f)
            }
            if (location.latitude.isFinite() && location.longitude.isFinite()) onLocationChanged(location)
        }
    }
    private var lastGpsLocation: Location? = null
    // Only road-correlated coordinates are published to the passenger's order.
    private var lastRoadSnappedLocation: Location? = null
    private var lastDriverLocationSent: Location? = null
    private var selectedRoute: NativeNavigationManager.RouteResult? = null
    private var availableRoutes: List<NativeNavigationManager.RouteResult> = emptyList()
    private var selectedRouteIndex: Int = 0
    private var activeNavigationTarget: LatLng? = null
    private var activeOrderRouteLineSuppressed = false
    private var offRouteFixCount = 0
    private var lastRerouteAt = 0L
    private var rerouteInProgress = false
    private var pendingOrderTarget: LatLng? = null
    private val knownOrderIds = linkedSetOf<String>()
    private var orderFetchInProgress = false
    private var incomingOrderId = ""
    private var incomingOrderPayload: JSONObject? = null
    private var incomingOrderCard: LinearLayout? = null
    private var incomingOrderTimerLabel: TextView? = null
    private var incomingOrderCountdownJob: Job? = null
    private val skippedOrderIds = linkedSetOf<String>()
    private val nearbyTripDistanceCache = mutableMapOf<String, Double>()
    private val nearbyTripDistanceInFlight = linkedSetOf<String>()
    private val nearbyTripDistanceLabels = mutableMapOf<String, TextView>()
    private var hasLoadedAvailableOrders = false
    private var incomingOrderSoundJob: Job? = null
    private var incomingOrderRingtone: Ringtone? = null
    private val orderAlertTone = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 90)
    private val orderAlertVibrator by lazy { getSystemService(VIBRATOR_SERVICE) as Vibrator }
    private val orderAlertAttributes by lazy {
        AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()
    }
    private var orderAlertToggle: TextView? = null
    private var orderAlertEnabled = true
    private lateinit var searchInput: AutoCompleteTextView
    private var mapSearchRow: LinearLayout? = null
    private var searchSuggestionsPanel: LinearLayout? = null
    private var clearSearchButton: TextView? = null
    private var suppressSearchWatcher = false
    private val voiceSearchRequestCode = 731
    private var clearRouteButton: TextView? = null
    private var tripInProgress = false
    private lateinit var routePreviewPanel: LinearLayout
    private lateinit var routePreviewTitle: TextView
    private lateinit var routePreviewMeta: TextView
    private lateinit var routePreviewAction: Button
    private lateinit var routePreviewClose: TextView
    private var routeDestinationLabel = ""
    private var isRoutePreview = false
    private var isGuidanceActive = false
    private var searchSuggestionsJob: Job? = null
    private var addressSearchJob: Job? = null
    private var lastSearchFeedbackAt = 0L
    private var searchSuggestions: List<NativeNavigationManager.Place> = emptyList()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = navy
        window.navigationBarColor = Color.WHITE
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
        MapLibre.getInstance(applicationContext)
        locationManager = getSystemService(LOCATION_SERVICE) as LocationManager
        repository = NativeSupabaseRepository(this)
        online = prefs.getBoolean("online", false)
        orderAlertEnabled = prefs.getBoolean("order_alert_enabled", true)
        val legacyDefaults = setOf("cityTaxi", "intercity", "parcel", "freight", "towTruck", "mobileTire")
        val savedLegacy = prefs.getStringSet("services", legacyDefaults) ?: legacyDefaults
        val defaultTariffs = setOf("econom","comfort","comfort_plus","minivan","sober_driver","moped_courier","delivery","freight","intercity","tow_truck","mobile_tire")
        activeTariffs.addAll((prefs.getStringSet("active_tariffs", emptySet()) ?: emptySet()).filter { serviceLabels.containsKey(it) })
        if (activeTariffs.isEmpty()) {
            if ("cityTaxi" in savedLegacy) activeTariffs.addAll(setOf("econom","comfort","comfort_plus","minivan","sober_driver"))
            if ("parcel" in savedLegacy) activeTariffs.addAll(setOf("moped_courier","delivery"))
            if ("freight" in savedLegacy) activeTariffs.add("freight")
            if ("intercity" in savedLegacy) activeTariffs.add("intercity")
            if ("towTruck" in savedLegacy) activeTariffs.add("tow_truck")
            if ("mobileTire" in savedLegacy) activeTariffs.add("mobile_tire")
            if (activeTariffs.isEmpty()) activeTariffs.addAll(defaultTariffs)
        }
        activeServices.addAll(activeTariffs.mapNotNull { legacyServiceByTariff[it] }.toSet())
        intercityMainOfferEnabled = prefs.getBoolean("intercity_main_offer_enabled", true)
        intercityTopNotificationsEnabled = prefs.getBoolean("intercity_top_notifications_enabled", true)
        selectedIntercityFrom.addAll(prefs.getStringSet("intercity_filter_from", emptySet()) ?: emptySet())
        selectedIntercityTo.addAll(prefs.getStringSet("intercity_filter_to", emptySet()) ?: emptySet())
        navigator = prefs.getString("driver_default_navigator", "bake") ?: "bake"
        navigationLanguage = prefs.getString("navigation_voice_language", "ru") ?: "ru"
        navigationVoice = NativeNavigationVoice(this, "ru")
        roadWarnings = CityRoadWarnings(this)
        loadManualRoadWarningPoints()
        buildScreen(savedInstanceState)
        if (intent?.getBooleanExtra("open_intercity", false) == true) {
            screenRoot.post { selectDriverTab("intercity") }
        }
        screenScope.launch(Dispatchers.IO) { runCatching { navigationManager.initializeValhalla() } }
        requestLocationPermission()
        restoreDriverSession()
        startLifecycleTasks()
        startIntercityReminderLoop()
        checkDriverAppVersion()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.getBooleanExtra("open_intercity", false)) {
            screenRoot.post { selectDriverTab("intercity") }
        }
    }

    private fun buildScreen(savedInstanceState: Bundle?) {
        val root = FrameLayout(this)
        screenRoot = root
        ordersContainer = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        mapView = MapView(this)
        mapView.onCreate(savedInstanceState)
        root.addView(mapView, FrameLayout.LayoutParams(-1, -1))
        mapEngine = MapEngineManager(this, screenScope)
        mapEngine.onAlternativeRouteTap = { routeIndex ->
            availableRoutes.getOrNull(routeIndex)?.let { showRoute(it) }
        }
        mapEngine.initialize(mapView, onLongPress = { point ->
            if (manualPointPlacement) {
                manualPointPlacement = false
                showManualWarningTypePicker(point)
            } else {
                selectDestination(NativeNavigationManager.Place("Точка на карте", point.latitude, point.longitude))
            }
        }, onReady = {
            map = mapEngine.map
            map?.getStyle { style ->
                if (style.getLayer("traffic-yellow-lines") != null) {
                    style.removeLayer("traffic-yellow-lines")
                }
            }
            updateOrderCardCameraPadding()
            map?.uiSettings?.isCompassEnabled = false
            map?.uiSettings?.isAttributionEnabled = true
            setupRoadWarningLayers()
            loadRoadWarningData()
            map?.addOnCameraMoveStartedListener { reason ->
                if (reason == MapLibreMap.OnCameraMoveStartedListener.REASON_API_GESTURE) {
                    followGps = false
                    mapEngine.onUserGesture()
                    followControl?.text = uiText("➤")
                    followControl?.contentDescription = uiText("Вернуться к стрелке и ведению по ходу движения")
                    scheduleCameraFollowReturn()
                }
            }
            map?.addOnCameraMoveListener {
                compassControl?.rotation = -((map?.cameraPosition?.bearing ?: 0.0).toFloat())
                val now = System.currentTimeMillis()
                if (!mapEngine.isFollowMode && now - lastCameraMoveTimerResetAt >= 300L) {
                    lastCameraMoveTimerResetAt = now
                    scheduleCameraFollowReturn()
                }
            }
            if (!hasCenteredOnGps) {
                lastGpsLocation?.let { firstFix ->
                    mapEngine.centerOnGps(LatLng(firstFix.latitude, firstFix.longitude))
                    hasCenteredOnGps = true
                }
            }
        })

        val topHud = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(10), dp(3), dp(10), dp(3))
            background = panel(Color.WHITE, 16)
            elevation = dp(8).toFloat()
        }
        onlineLabel = text("", 11f, muted, true)
        onlineButton = Button(this).apply {
            textSize = 12f
            isAllCaps = false
            minHeight = dp(32)
            minWidth = dp(118)
            setPadding(dp(8), 0, dp(10), 0)
            gravity = Gravity.CENTER_VERTICAL
            setOnClickListener { toggleOnline() }
        }
        topHud.addView(onlineButton, LinearLayout.LayoutParams(0, dp(34), 1f))
        val speedAndLimit = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        speedLabel = text("0 км/ч", 14f, Color.rgb(25, 91, 165), true).apply { gravity = Gravity.CENTER; minWidth = dp(66) }
        speedAndLimit.addView(speedLabel, LinearLayout.LayoutParams(dp(66), dp(34)))
        speedLimitLabel = text("60", 14f, Color.rgb(211, 45, 45), true).apply {
            gravity = Gravity.CENTER
            includeFontPadding = false
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.WHITE)
                setStroke(dp(3), Color.rgb(220, 35, 35))
            }
        }
        speedAndLimit.addView(speedLimitLabel, LinearLayout.LayoutParams(dp(38), dp(38)).apply { leftMargin = dp(4) })
        orderAlertToggle = text("🔊", 21f, navy, true).apply {
            gravity = Gravity.CENTER
            contentDescription = uiText("Звук новых заказов включён")
            isClickable = true
            isFocusable = true
            setPadding(dp(7), 0, dp(3), 0)
            setOnClickListener { toggleOrderAlertSound() }
            setOnLongClickListener {
                toggleOrderAlertMelody()
                true
            }
        }
        topHud.addView(orderAlertToggle, LinearLayout.LayoutParams(dp(40), dp(38)))
        updateOrderAlertToggle()
        topHud.addView(speedAndLimit)
        root.addView(topHud, FrameLayout.LayoutParams(-1, dp(40), Gravity.TOP).apply { setMargins(dp(9), dp(8), dp(9), 0) })
        ViewCompat.setOnApplyWindowInsetsListener(topHud) { view, insets ->
            val statusTop = insets.getInsets(WindowInsetsCompat.Type.statusBars()).top
            (view.layoutParams as? FrameLayout.LayoutParams)?.let { params ->
                params.topMargin = statusTop + dp(8)
                view.layoutParams = params
            }
            insets
        }
        ViewCompat.requestApplyInsets(topHud)
        updateOnlineButton()
        warningDataStatus = text("Точки: загрузка…", 10f, navy, true).apply {
            setPadding(dp(8), dp(4), dp(8), dp(4))
            background = panel(Color.WHITE, 12)
            elevation = dp(7).toFloat()
        }
        root.addView(warningDataStatus, FrameLayout.LayoutParams(-2, dp(26), Gravity.TOP or Gravity.END).apply {
            setMargins(0, dp(49), dp(10), 0)
        })
        warningBanner = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(16), dp(12), dp(16), dp(12))
            background = GradientDrawable().apply {
                setColor(Color.rgb(170, 20, 25))
                cornerRadius = dp(16).toFloat()
                setStroke(dp(2), Color.WHITE)
            }
            elevation = dp(22).toFloat()
            visibility = View.GONE
        }
        root.addView(warningBanner, FrameLayout.LayoutParams(-1, dp(64), Gravity.TOP).apply {
            setMargins(dp(12), dp(170), dp(12), 0)
        })
        searchInput = AutoCompleteTextView(this).apply {
            hint = "Куда едем?"
            isSingleLine = true
            textSize = 14f
            threshold = 2
            setPadding(dp(8), 0, dp(6), 0)
            setBackgroundColor(Color.TRANSPARENT)
        }
        val mapSearchRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(7), 0, dp(7), 0)
            background = panel(Color.WHITE, 15)
            elevation = dp(8).toFloat()
        }
        this.mapSearchRow = mapSearchRow
        val microphoneButton = TextView(this).apply {
            text = uiText("🎤")
            textSize = 20f
            gravity = Gravity.CENTER
            contentDescription = uiText("Голосовой поиск адреса")
            setOnClickListener { startVoiceSearch() }
        }
        mapSearchRow.addView(microphoneButton, LinearLayout.LayoutParams(dp(40), dp(44)))
        mapSearchRow.addView(searchInput, LinearLayout.LayoutParams(0, dp(44), 1f))
        clearSearchButton = TextView(this).apply {
            text = uiText("✕")
            textSize = 19f
            gravity = Gravity.CENTER
            setTextColor(Color.rgb(125, 132, 140))
            contentDescription = uiText("Очистить адрес")
            visibility = View.GONE
            setOnClickListener { clearSearchInput() }
        }
        mapSearchRow.addView(clearSearchButton, LinearLayout.LayoutParams(dp(34), dp(44)))
        mapSearchRow.addView(Button(this).apply {
            text = uiText("НАЙТИ")
            isAllCaps = false
            textSize = 12f
            minWidth = dp(86)
            setPadding(dp(7), 0, dp(7), 0)
            setTextColor(Color.WHITE)
            background = panel(Color.rgb(25, 91, 165), 12)
            setOnClickListener { searchAddress(searchInput.text.toString()) }
        }, LinearLayout.LayoutParams(dp(86), dp(38)))
        searchInput.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) = Unit
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {
                clearSearchButton?.visibility = if (s.isNullOrEmpty()) View.GONE else View.VISIBLE
                if (suppressSearchWatcher) return
                addressSearchJob?.cancel()
                requestAddressSuggestions(s?.toString().orEmpty(), 300L, showMessage = false)
            }
            override fun afterTextChanged(s: Editable?) = Unit
        })
        searchInput.setOnEditorActionListener { _, actionId, event ->
            val enter = event?.keyCode == android.view.KeyEvent.KEYCODE_ENTER &&
                event.action == android.view.KeyEvent.ACTION_UP
            if (actionId == EditorInfo.IME_ACTION_SEARCH || actionId == EditorInfo.IME_ACTION_DONE || enter) {
                searchAddress(searchInput.text.toString())
                hideSearchKeyboard()
                true
            } else false
        }
        root.addView(mapSearchRow, FrameLayout.LayoutParams(-1, dp(48), Gravity.TOP).apply {
            setMargins(dp(10), dp(78), dp(10), 0)
        })
        searchSuggestionsPanel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            background = panel(Color.WHITE, 14)
            elevation = dp(14).toFloat()
            visibility = View.GONE
            clipToOutline = true
        }
        root.addView(searchSuggestionsPanel, FrameLayout.LayoutParams(-1, -2, Gravity.TOP).apply {
            setMargins(dp(10), dp(130), dp(10), 0)
        })
        searchSuggestionsPanel?.elevation = dp(24).toFloat()
        searchSuggestionsPanel?.translationZ = dp(24).toFloat()


        navigationCard = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(9), dp(8), dp(12), dp(8))
            background = panel(Color.rgb(30, 34, 41), 16)
            elevation = dp(12).toFloat()
            visibility = View.GONE
        }
        navigationIconLabel = TextView(this).apply {
            text = uiText("↑")
            textSize = 34f
            gravity = Gravity.CENTER
            includeFontPadding = false
            setTextColor(Color.WHITE)
            background = panel(Color.rgb(25, 105, 190), 10)
        }
        navigationCard.addView(navigationIconLabel, LinearLayout.LayoutParams(dp(54), dp(54)).apply { rightMargin = dp(11) })
        val navigationTextColumn = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER_VERTICAL }
        navigationDistanceLabel = text("—", 25f, Color.WHITE, true).apply { maxLines = 1; includeFontPadding = false }
        navigationStreetLabel = text("Следующий манёвр", 14f, Color.WHITE, true).apply { maxLines = 1; ellipsize = android.text.TextUtils.TruncateAt.END; includeFontPadding = false }
        navigationLabel = text("", 1f, ink, true).apply { visibility = View.GONE }
        navigationNextLabel = text("", 1f, muted, false).apply { visibility = View.GONE }
        navigationTextColumn.addView(navigationDistanceLabel)
        navigationTextColumn.addView(navigationStreetLabel)
        navigationCard.addView(navigationTextColumn, LinearLayout.LayoutParams(0, -2, 1f))
        root.addView(navigationCard, FrameLayout.LayoutParams(dp(278), dp(76), Gravity.TOP or Gravity.START).apply {
            setMargins(dp(10), dp(54), 0, 0)
        })

        // Yandex-style floating map controls: zoom and GPS stay together at
        // the vertical center of the right edge, independent of the bottom sheet.
        val controls = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 0)
            setBackgroundColor(Color.TRANSPARENT)
            elevation = 0f
        }
        fun mapControl(symbol: String, description: String, callback: () -> Unit): TextView =
            action(symbol) { callback() }.apply {
                contentDescription = description
                textSize = 25f
                minWidth = dp(46)
                minHeight = dp(48)
                background = panel(Color.WHITE, 16)
                elevation = 0f
            }
        controls.removeAllViews()
        fun roundControl(symbol:String,description:String,callback:()->Unit):TextView = mapControl(symbol,description,callback).apply { minWidth=dp(48);minHeight=dp(48);background=panel(Color.WHITE,24);elevation=dp(6).toFloat();setPadding(0,0,0,0) }
        val addWarningPointControl = roundControl("⚑", "Добавить точку предупреждения") {
            manualPointPlacement = true
            Toast.makeText(this, uiText("Удерживайте нужное место на карте"), Toast.LENGTH_LONG).show()
        }.apply {
            setOnLongClickListener { showManualWarningPointList(); true }
        }
        controls.addView(addWarningPointControl, LinearLayout.LayoutParams(dp(48), dp(48)).apply { bottomMargin = dp(9) })
        controls.addView(roundControl("+", "Увеличить карту") { followGps = false; mapEngine.setManualCameraMode(); mapEngine.zoomBy(1.0) }, LinearLayout.LayoutParams(dp(48), dp(48)).apply { bottomMargin = dp(9) })
        controls.addView(roundControl("−", "Уменьшить карту") { followGps = false; mapEngine.setManualCameraMode(); mapEngine.zoomBy(-1.0) }, LinearLayout.LayoutParams(dp(48), dp(48)).apply { bottomMargin = dp(9) })
        followControl = roundControl("◎","Моё местоположение GPS"){resumeCourseUp()}
        controls.addView(followControl,LinearLayout.LayoutParams(dp(48),dp(48)).apply{bottomMargin=dp(9)})
        compassControl=roundControl("🧭","Компас: север") { followGps=false;mapEngine.setManualCameraMode();val c=map?.cameraPosition?:return@roundControl;map?.animateCamera(org.maplibre.android.camera.CameraUpdateFactory.newCameraPosition(CameraPosition.Builder().target(c.target).zoom(c.zoom).tilt(c.tilt).bearing(0.0).build()),350) }
        controls.addView(compassControl,LinearLayout.LayoutParams(dp(48),dp(48)))
        clearRouteButton = roundControl("×","Сбросить маршрут"){ clearNavigationRoute() }.apply { visibility = View.GONE }
        controls.addView(clearRouteButton,LinearLayout.LayoutParams(dp(48),dp(48)).apply{topMargin=dp(9)})
        root.addView(controls, FrameLayout.LayoutParams(dp(56), -2, Gravity.END or Gravity.CENTER_VERTICAL).apply {
            rightMargin = dp(10)
        })
        val searchSettingsButton = roundControl("☰", "Настройки поиска") {
            showSearchSettings()
        }.apply {
            textSize = 22f
            contentDescription = uiText("Открыть настройки поиска")
        }
        root.addView(searchSettingsButton, FrameLayout.LayoutParams(dp(48), dp(48), Gravity.END or Gravity.TOP).apply {
            topMargin = dp(136)
            rightMargin = dp(10)
        })

        bottomPanel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(10), dp(5), dp(10), dp(5))
            background = panel(Color.WHITE, 24)
            elevation = dp(18).toFloat()
        }
        gpsLabel = text("GPS: ожидание координат", 9f, muted, false).apply { visibility = View.GONE }
        tabContent = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        tabScrollPanel = android.widget.ScrollView(this).apply {
            isFillViewport = false
            addView(tabContent)
        }
        tabScrollPanel.visibility = View.GONE

        val tabs = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(0, dp(3), 0, 0)
        }
        driverTabsContainer = tabs
        renderDriverTabs(null)
        prefs.getString("driver_ui_layout_cache", null)?.let { cached ->
            runCatching { renderDriverTabs(JSONArray(cached)) }
        }
        bottomPanel.addView(tabs)
        root.addView(bottomPanel, FrameLayout.LayoutParams(-1,dp(62),Gravity.BOTTOM).apply { setMargins(dp(8),0,dp(8),dp(5)) })

        routePreviewPanel = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(6), dp(8), dp(6))
            background = panel(Color.WHITE, 18)
            elevation = dp(16).toFloat()
            visibility = View.GONE
        }
        val previewTextColumn = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
        }
        routePreviewTitle = text("", 15f, navy, true).apply {
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
            includeFontPadding = false
        }
        routePreviewMeta = text("", 12f, muted, false).apply { maxLines = 1 }
        previewTextColumn.addView(routePreviewTitle)
        previewTextColumn.addView(routePreviewMeta)
        routePreviewPanel.addView(previewTextColumn, LinearLayout.LayoutParams(0, -2, 1f).apply { rightMargin = dp(7) })
        routePreviewAction = Button(this).apply {
            text = uiText("ПОЕХАТЬ"); isAllCaps = false; textSize = 12f
            minHeight = dp(56)
            minWidth = 0
            includeFontPadding = false
            setPadding(dp(18), 0, dp(18), 0)
            setTextColor(Color.WHITE)
            background = panel(Color.rgb(25, 105, 190), 13)
            setOnClickListener {
                if (isGuidanceActive) clearNavigationRoute() else startRouteGuidance()
            }
        }
        routePreviewPanel.addView(routePreviewAction, LinearLayout.LayoutParams(-2, dp(56)))
        routePreviewClose = action("×") { clearNavigationRoute() }.apply {
            textSize = 23f; setTextColor(muted); minWidth = dp(34); minHeight = dp(44)
        }
        routePreviewPanel.addView(routePreviewClose, LinearLayout.LayoutParams(dp(34), dp(44)))
        root.addView(routePreviewPanel, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM).apply {
            // Keep the free-route card fully above the bottom navigation tabs.
            setMargins(dp(8), 0, dp(8), dp(75))
        })

        activeOrderPanel = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(13), dp(10), dp(13), dp(10))
            background = panel(Color.WHITE, 20)
            visibility = View.GONE
        }
        val metrics = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER }
        fun metric(label: String): TextView {
            val column = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; gravity = Gravity.CENTER }
            val value = text("—", 20f, navy, true).apply { includeFontPadding = false; gravity = Gravity.CENTER }
            column.addView(value)
            column.addView(text(label, 11f, muted, false).apply { gravity = Gravity.CENTER })
            metrics.addView(column, LinearLayout.LayoutParams(0, -2, 1f))
            return value
        }
        activeOrderTimeValue = metric("Осталось")
        activeOrderDistanceValue = metric("Путь")
        activeOrderArrivalValue = metric("Прибытие")
        activeOrderPanel.addView(metrics, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(10) })
        val stageRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        activeOrderStageIcon = text("А", 18f, Color.WHITE, true).apply {
            gravity = Gravity.CENTER
            background = GradientDrawable().apply { shape = GradientDrawable.OVAL; setColor(Color.rgb(25,105,190)) }
        }
        stageRow.addView(activeOrderStageIcon, LinearLayout.LayoutParams(dp(38), dp(38)).apply { rightMargin = dp(10) })
        val stageText = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        activeOrderStageTitle = text("Точка посадки", 11f, muted, true)
        activeOrderStageAddress = text("Адрес подачи", 16f, navy, true).apply {
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
        }
        stageText.addView(activeOrderStageTitle)
        stageText.addView(activeOrderStageAddress)
        stageRow.addView(stageText, LinearLayout.LayoutParams(0, -2, 1f))
        stageRow.addView(TextView(this).apply {
            text = uiText("⋮"); textSize = 24f; gravity = Gravity.CENTER; setTextColor(muted)
            setOnClickListener {
                AlertDialog.Builder(this@MainActivity).setItems(arrayOf("Отменить заказ")) { _, _ -> confirmCancelOrder() }.show()
            }
        }, LinearLayout.LayoutParams(dp(36), dp(42)))
        activeOrderPanel.addView(stageRow, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(8) })
        val contactRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        contactRow.addView(Button(this).apply {
            text = uiText("Звонить"); isAllCaps = false; textSize = 12f; minHeight = dp(38)
            setTextColor(navy); background = panel(Color.rgb(239,244,250), 12)
            setOnClickListener {
                if (activeOrderPhone.isNotBlank()) startActivity(Intent(Intent.ACTION_DIAL, android.net.Uri.parse("tel:$activeOrderPhone")))
                else Toast.makeText(this@MainActivity, uiText("Телефон пассажира не указан"), Toast.LENGTH_SHORT).show()
            }
        }, LinearLayout.LayoutParams(0, dp(38), 1f).apply { rightMargin = dp(7) })
        val chatButton = Button(this).apply {
            text = uiText("Чат"); isAllCaps = false; textSize = 12f; minHeight = dp(38); minWidth = 0
            setPadding(dp(2), 0, dp(2), 0)
            setTextColor(navy); background = panel(Color.rgb(239,244,250), 12)
            setOnClickListener {
                val session = orderChatSession
                if (session != null) session.show()
                else Toast.makeText(this@MainActivity, uiText("Чат появится после подключения активного заказа"), Toast.LENGTH_SHORT).show()
            }
        }
        activeOrderChatButton = chatButton
        val chatButtonShell = FrameLayout(this)
        chatButtonShell.addView(chatButton, FrameLayout.LayoutParams(-1, -1))
        chatUnreadBadge = TextView(this).apply {
            textSize = 10f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.rgb(220, 35, 45))
                setStroke(dp(1), Color.WHITE)
            }
            visibility = View.GONE
            elevation = dp(5).toFloat()
        }
        chatButtonShell.addView(chatUnreadBadge, FrameLayout.LayoutParams(dp(19), dp(19), Gravity.TOP or Gravity.END).apply {
            rightMargin = dp(2); topMargin = dp(1)
        })
        contactRow.addView(chatButtonShell, LinearLayout.LayoutParams(0, dp(38), 1f).apply { leftMargin = dp(3); rightMargin = dp(3) })
        contactRow.addView(Button(this).apply {
            text = uiText("Весь маршрут"); isAllCaps = false; textSize = 10f; minHeight = dp(38); minWidth = 0
            setPadding(dp(1), 0, dp(1), 0)
            setTextColor(Color.WHITE); background = panel(Color.rgb(30, 34, 41), 12)
            setOnClickListener { showWholeRoute() }
        }, LinearLayout.LayoutParams(0, dp(38), 1f).apply { leftMargin = dp(3) })
        activeOrderPanel.addView(contactRow, LinearLayout.LayoutParams(-1, dp(38)).apply { bottomMargin = dp(8) })
        activeOrderAction = Button(this).apply {
            text = uiText("На месте"); isAllCaps = false; textSize = 17f; minHeight = dp(54)
            tag = "driverArriving"
            isEnabled = true
            isClickable = true
            isFocusable = false
            isFocusableInTouchMode = false
            setTextColor(Color.WHITE)
            background = panel(Color.rgb(25,105,190), 15)
            setOnClickListener { performActiveOrderAction() }
        }
        activeOrderPanel.addView(activeOrderAction, LinearLayout.LayoutParams(-1, dp(54)))
        root.addView(activeOrderPanel, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM).apply {
            setMargins(dp(8), 0, dp(8), dp(12))
        })

        setContentView(root)
        activeOrderPanel.addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
            updateOrderCardCameraPadding()
        }
        mapSearchRow?.elevation = dp(23).toFloat()
        mapSearchRow?.translationZ = dp(23).toFloat()
        routePreviewPanel.elevation = dp(30).toFloat()
        routePreviewPanel.translationZ = dp(30).toFloat()
        navigationCard.elevation = dp(28).toFloat()
        navigationCard.translationZ = dp(28).toFloat()
        searchSuggestionsPanel?.elevation = dp(24).toFloat()
        searchSuggestionsPanel?.translationZ = dp(24).toFloat()
        searchSuggestionsPanel?.let { root.bringChildToFront(it) }
        mapSearchRow?.let { root.bringChildToFront(it) }
        activeOrderPanel.elevation = dp(30).toFloat()
        activeOrderPanel.translationZ = dp(30).toFloat()
        activeOrderAction.elevation = dp(4).toFloat()
        activeOrderAction.translationZ = dp(4).toFloat()
        root.bringChildToFront(activeOrderPanel)
        ViewCompat.setOnApplyWindowInsetsListener(root) { _, windowInsets ->
            val statusBars = windowInsets.getInsets(WindowInsetsCompat.Type.statusBars())
            val navigationBars = windowInsets.getInsets(WindowInsetsCompat.Type.navigationBars())
            statusBarInsetPixels = statusBars.top
            (topHud.layoutParams as FrameLayout.LayoutParams).apply { topMargin = statusBars.top + dp(8) }
                .also { topHud.layoutParams = it }
            (mapSearchRow.layoutParams as FrameLayout.LayoutParams).apply { topMargin = statusBars.top + dp(78) }.also { mapSearchRow.layoutParams = it }
            (searchSuggestionsPanel?.layoutParams as? FrameLayout.LayoutParams)?.apply {
                topMargin = statusBars.top + dp(130)
            }?.also { searchSuggestionsPanel?.layoutParams = it }
            (navigationCard.layoutParams as FrameLayout.LayoutParams).apply { topMargin = statusBars.top + dp(54) }.also { navigationCard.layoutParams = it }
            (searchSettingsButton.layoutParams as FrameLayout.LayoutParams).apply { topMargin = statusBars.top + dp(136) }.also { searchSettingsButton.layoutParams = it }
            (bottomPanel.layoutParams as FrameLayout.LayoutParams).apply { bottomMargin = navigationBars.bottom + dp(5) }.also { bottomPanel.layoutParams = it }
            (routePreviewPanel.layoutParams as FrameLayout.LayoutParams).apply {
                // 62dp tab panel + its bottom inset/margin + an 8dp visual gap.
                bottomMargin = navigationBars.bottom + dp(75)
            }.also { routePreviewPanel.layoutParams = it }
            (activeOrderPanel.layoutParams as FrameLayout.LayoutParams).apply { bottomMargin = navigationBars.bottom + dp(8) }.also { activeOrderPanel.layoutParams = it }
            windowInsets
        }
        ViewCompat.requestApplyInsets(root)
    }

    private fun renderDriverTabs(configured: JSONArray?) {
        if (!::driverTabsContainer.isInitialized) return
        data class TabSpec(val id: String, val label: String, val action: String, val icon: String)
        val defaults = listOf(
            TabSpec("orders", "Заказы", "orders", "▣"),
            TabSpec("money", "Доход", "money", "₸"),
            TabSpec("intercity", "Межгород", "intercity", "⇄"),
            TabSpec("profile", "Профиль", "profile", "●")
        )
        val allowedActions = defaults.map { it.action }.toSet()
        val parsed = mutableListOf<TabSpec>()
        if (configured != null) {
            for (index in 0 until configured.length()) {
                val item = configured.optJSONObject(index) ?: continue
                val action = item.optString("action")
                if (action !in allowedActions || !item.optBoolean("visible", true)) continue
                val id = item.optString("id").ifBlank { "custom_$index" }
                val label = item.optString("label").trim().ifBlank {
                    defaults.first { it.action == action }.label
                }.take(18)
                val icon = item.optString("icon").trim().ifBlank {
                    defaults.first { it.action == action }.icon
                }.take(3)
                parsed.add(TabSpec(id, label, action, icon))
            }
        }
        val specs = if (parsed.isNotEmpty() && parsed.any { it.action == "orders" }) {
            parsed.take(5)
        } else {
            defaults
        }
        driverTabsContainer.removeAllViews()
        driverTabButtons.clear()
        driverTabButtonActions.clear()
        driverTabLabels.clear()
        specs.forEachIndexed { index, spec ->
            val button = Button(this).apply {
                text = if (spec.icon.isBlank()) spec.label else "${spec.icon}  ${spec.label}"
                textSize = 9f
                letterSpacing = 0f
                includeFontPadding = false
                gravity = Gravity.CENTER
                isAllCaps = false
                isSingleLine = true
                maxLines = 1
                minWidth = 0
                minHeight = dp(46)
                setPadding(0, 0, 0, 0)
                elevation = 0f
                setTextColor(navy)
                background = panel(Color.rgb(246, 248, 251), 16)
                setOnClickListener { selectDriverTab(spec.action) }
            }
            driverTabButtons[spec.id] = button
            driverTabButtonActions[spec.id] = spec.action
            driverTabLabels[spec.id] = spec.label
            driverTabsContainer.addView(
                button,
                LinearLayout.LayoutParams(0, dp(52), 1f).apply {
                    if (index < specs.lastIndex) rightMargin = dp(3)
                }
            )
        }
    }

    private fun selectDriverTab(tab: String) {
        selectedDriverTab = tab
        driverTabButtons.forEach { (id, button) ->
            val selected = driverTabButtonActions[id] == selectedDriverTab
            button.background = panel(
                if (selected) Color.rgb(16, 39, 69) else Color.rgb(244, 246, 249), 15
            )
            button.setTextColor(if (selected) Color.WHITE else navy)
        }
        tabContent.removeAllViews()
        tabContent.visibility = View.VISIBLE

        fun heading(kicker: String, title: String, subtitle: String) {
            tabContent.addView(text(kicker, 10f, Color.rgb(125, 137, 151), true).apply {
                maxLines = 2
            })
            tabContent.addView(text(title, 19f, navy, true).apply {
                maxLines = 2
                setPadding(0, dp(2), 0, dp(2))
            })
            tabContent.addView(text(subtitle, 11f, muted, false).apply {
                maxLines = 2
                setPadding(0, 0, 0, dp(9))
            })
        }
        fun card(title: String, subtitle: String, onClick: (() -> Unit)? = null) {
            val item = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(12), dp(9), dp(12), dp(9))
                background = panel(Color.rgb(246, 248, 250), 14)
                if (onClick != null) {
                    isClickable = true
                    isFocusable = true
                    setOnClickListener { onClick() }
                }
            }
            item.addView(text(title, 13f, navy, true))
            item.addView(text(subtitle, 11f, muted, false).apply {
                setPadding(0, dp(2), 0, 0)
            })
            tabContent.addView(item, LinearLayout.LayoutParams(-1, -2).apply {
                bottomMargin = dp(7)
            })
        }
        when (tab) {
            "orders" -> {
                heading("РАБОЧИЙ ЭКРАН", if (currentOrderId.isBlank()) "Заказы рядом" else "Текущий заказ",
                    if (online) "Вы на линии · новые заявки поступают автоматически" else "Выйдите на линию, чтобы получать заказы")
                tabContent.addView(ordersContainer)
                if (currentOrderId.isNotBlank()) {
                    screenScope.launch {
                        repository.activeDriverOrder()?.let { renderActiveOrder(it) }
                    }
                } else if (online) refreshOrders()
                else card("Вы не на линии", "Нажмите «На линию», чтобы начать получать заявки")
                val refresh = Button(this).apply {
                    text = uiText("Обновить заказы")
                    isAllCaps = false
                    setTextColor(navy)
                    background = panel(Color.rgb(235, 240, 246), 13)
                    setOnClickListener { refreshOrders() }
                }
                tabContent.addView(refresh, LinearLayout.LayoutParams(-1, dp(44)))
            }
            "intercity" -> {
                heading("МЕЖГОРОД", "Заказы на междугородние поездки", "Выберите направления и условия поездки")
                val mainSwitch = CheckBox(this).apply {
                    text = uiText("Показывать Межгород на главном экране")
                    isChecked = intercityMainOfferEnabled
                    setTextColor(navy)
                    setOnCheckedChangeListener { _, checked ->
                        intercityMainOfferEnabled = checked
                        prefs.edit().putBoolean("intercity_main_offer_enabled", checked).apply()
                        if (checked && online) refreshIntercityFeed(false)
                    }
                }
                tabContent.addView(mainSwitch)
                val notificationSwitch = CheckBox(this).apply {
                    text = uiText("Верхние уведомления о заказах Межгорода")
                    isChecked = intercityTopNotificationsEnabled
                    setTextColor(navy)
                    setOnCheckedChangeListener { _, checked ->
                        if (checked && Build.VERSION.SDK_INT >= 33 &&
                            ContextCompat.checkSelfPermission(this@MainActivity, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            ActivityCompat.requestPermissions(this@MainActivity, arrayOf(Manifest.permission.POST_NOTIFICATIONS), notificationPermissionCode)
                        }
                        intercityTopNotificationsEnabled = checked
                        prefs.edit().putBoolean("intercity_top_notifications_enabled", checked).apply()
                    }
                }
                tabContent.addView(notificationSwitch)
                val filters = Button(this).apply {
                    text = uiText("Фильтр направлений")
                    isAllCaps = false
                    setTextColor(navy)
                    background = panel(Color.rgb(238, 242, 247), 13)
                    setOnClickListener { showIntercityFilters() }
                }
                tabContent.addView(filters, LinearLayout.LayoutParams(-1, dp(44)).apply { bottomMargin = dp(8) })
                intercityFeedContainer = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
                tabContent.addView(intercityFeedContainer)
                renderIntercityFeed()
                refreshMyIntercityOrders()
                val refresh = Button(this).apply {
                    text = uiText("Обновить список")
                    isAllCaps = false
                    setOnClickListener { refreshIntercityFeed(false) }
                }
                tabContent.addView(refresh, LinearLayout.LayoutParams(-1, dp(44)))
                refreshIntercityFeed(false)
            }
            "money" -> {
                heading("ФИНАНСЫ ВОДИТЕЛЯ", "Доходы", "Статистика появится после подключения финансового API")
                val balance = LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding(dp(15), dp(14), dp(15), dp(14))
                    background = panel(navy, 18)
                }
                balance.addView(text("ТЕКУЩИЙ БАЛАНС", 10f, Color.rgb(210, 220, 231), true))
                balanceLabel = text("0 ₸", 27f, Color.WHITE, true).apply {
                    setPadding(0, dp(4), 0, dp(2))
                }
                balance.addView(balanceLabel)
                refreshDriverBalance()
                balance.addView(text("Баланс водителя в тенге", 11f, Color.rgb(210, 220, 231), false))
                tabContent.addView(balance, LinearLayout.LayoutParams(-1, -2).apply {
                    bottomMargin = dp(9)
                })
                card("Сегодня", "Доход за смену — ожидает подключения")
                card("История выплат", "Суммы и даты выплат появятся после подключения")
                card("Поездки и километры", "Статистика завершённых заказов — ожидает подключения")
            }
            "profile" -> {
                heading("АККАУНТ ВОДИТЕЛЯ", "Профиль", "Настройки работы в BAKE Taxi")
                card("Статус водителя", if (online) "На линии · принимаете заказы" else "Не на линии")
                card("Услуги и тарифы", activeTariffs.mapNotNull { serviceLabels[it]?.let(::uiText) }
                    .ifEmpty { listOf("Тарифы не выбраны") }.joinToString(" · ")) { showServicesDialog() }
                card("Автомобиль · сменить или зарегистрировать", "Новая машина поступит владельцу на проверку; старая останется активной до решения") { editDriverProfile() }
                card("Навигация", "Выбран: " + when (navigator) {
                    "2gis" -> "2ГИС"
                    "yandex" -> "Яндекс Навигатор"
                    "google" -> "Google Карты"
                    else -> "BAKE Навигатор"
                }) { showNavigatorPicker() }
                card("Язык интерфейса", if (uiLanguage == "kk") "Қазақша" else "Русский") {
                    chooseInterfaceLanguage()
                }
                card("Язык голосовых подсказок", if (navigationLanguage == "kk") "Қазақша" else "Русский") {
                    chooseNavigationLanguage(Button(this))
                }
                card("Служба поддержки", "Отправить обращение владельцу") { showDriverSupportDialog() }
                card("Оферта водителя", "Условия использования сервиса") {
                    showDriverLegalDocument("Оферта водителя", "https://baketolegenov074-sys.github.io/Bake/driver-offer.html")
                }
                card("Политика конфиденциальности водителя", "Геолокация, документы и персональные данные") {
                    showDriverLegalDocument("Политика конфиденциальности", "https://baketolegenov074-sys.github.io/Bake/driver-privacy.html")
                }
                val photoSection = LinearLayout(this).apply {
                    orientation = LinearLayout.VERTICAL
                    setPadding(dp(12), dp(10), dp(12), dp(10))
                    background = panel(Color.rgb(246, 248, 250), 14)
                }
                photoSection.addView(text("ФОТОКОНТРОЛЬ АВТО И ДОКУМЕНТОВ", 13f, navy, true))
                profileDocumentStatus = text("Загрузка статуса проверки…", 11f, muted, false).apply {
                    setPadding(0, dp(4), 0, dp(6))
                }
                photoSection.addView(profileDocumentStatus)
                profileDocumentButtons.clear()
                for ((key, label) in documentSlots) {
                    val photoButton = Button(this).apply {
                        isAllCaps = false
                        text = (if (!documentPaths[key].isNullOrBlank() || !prefs.getString("driver_doc_" + key, null).isNullOrBlank()) "✓ " else "＋ ") + label
                        setOnClickListener { openDriverDocumentPicker(key, label) }
                    }
                    profileDocumentButtons[key] = photoButton
                    photoSection.addView(photoButton, LinearLayout.LayoutParams(-1, dp(44)).apply {
                        bottomMargin = dp(4)
                    })
                }
                profileDocumentSubmitButton = Button(this).apply {
                    text = uiText("ОТПРАВИТЬ 3 ФОТО НА ПРОВЕРКУ")
                    isAllCaps = false
                    isEnabled = documentSlots.keys.all { !documentPaths[it].isNullOrBlank() || !prefs.getString("driver_doc_" + it, null).isNullOrBlank() }
                    setOnClickListener { submitDriverDocumentsFromProfile() }
                }
                photoSection.addView(profileDocumentSubmitButton)
                tabContent.addView(photoSection, LinearLayout.LayoutParams(-1, -2).apply {
                    bottomMargin = dp(8)
                })
                updateProfileDocumentControls()
                screenScope.launch {
                    val info = runCatching { repository.driverVerificationInfo() }.getOrNull()
                    if (info != null && selectedDriverTab == "profile") {
                        verificationStatus = info.optString("verification_status", verificationStatus)
                        profileDocumentsSubmittedOnServer = documentSlots.keys.all { key ->
                            info.optString(key).let { it.isNotBlank() && it != "null" }
                        }
                        documentPaths.clear()
                        for (key in documentSlots.keys) {
                            val remotePath = info.optString(key).takeIf { it.isNotBlank() && it != "null" }
                            val localPath = prefs.getString("driver_doc_" + key, null)
                            (remotePath ?: localPath)?.let { documentPaths[key] = it }
                        }
                        profileDocumentStatus?.text = if (profileDocumentsSubmittedOnServer) {
                            driverDocumentStatusText(verificationStatus, info.optString("rejection_reason"))
                        } else {
                            driverDocumentStatusText("draft")
                        }
                        updateProfileDocumentControls()
                    }
                }
                card("Профиль и GPS", "Открыть технические данные") { showProfile() }
                val signOut = Button(this).apply {
                    text = uiText("Выйти из аккаунта")
                    isAllCaps = false
                    setOnClickListener { confirmSignOut() }
                }
                tabContent.addView(signOut, LinearLayout.LayoutParams(-1, dp(44)))
            }
        }
        run {
            val dialogContent = tabContent
            (dialogContent.parent as? android.view.ViewGroup)?.removeView(dialogContent)
            val dialog = Dialog(this)
            val isIntercityFullScreen = tab == "intercity"
            val shell = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                if (isIntercityFullScreen) {
                    setPadding(0, 0, 0, 0)
                    background = android.graphics.drawable.ColorDrawable(Color.WHITE)
                } else {
                    setPadding(dp(12), dp(10), dp(12), dp(10))
                    background = panel(Color.WHITE, 20)
                }
            }
            val header = LinearLayout(this).apply { orientation=LinearLayout.HORIZONTAL;gravity=Gravity.CENTER_VERTICAL }
            header.addView(text(when(tab){"orders"->"Заказы";"money"->"Доход";"intercity"->"Межгород";else->"Профиль"},19f,navy,true),LinearLayout.LayoutParams(0,dp(48),1f))
            header.addView(Button(this).apply { text = uiText("✕");textSize=20f;isAllCaps=false;setTextColor(navy);background=panel(Color.rgb(242,244,247),24);setOnClickListener{dialog.dismiss()} },LinearLayout.LayoutParams(dp(46),dp(46)))
            shell.addView(header)
            val scroll=android.widget.ScrollView(this).apply { isFillViewport=true;addView(dialogContent) }
            shell.addView(scroll,LinearLayout.LayoutParams(-1,0,1f))
            shell.addView(Button(this).apply { text = uiText("НАЗАД");isAllCaps=false;setTextColor(navy);background=panel(Color.rgb(238,241,245),13);setOnClickListener{dialog.dismiss()} },LinearLayout.LayoutParams(-1,dp(44)).apply{topMargin=dp(8)})
            dialog.setContentView(shell)
            activeSectionDialog = dialog
            dialog.setOnDismissListener {
                if (activeSectionDialog === dialog) activeSectionDialog = null
                (ordersContainer.parent as? android.view.ViewGroup)?.removeView(ordersContainer)
                selectedDriverTab = ""
                driverTabButtons.values.forEach { button ->
                    button.background = panel(Color.rgb(246, 248, 251), 16)
                    button.setTextColor(navy)
                }
                val fresh=LinearLayout(this).apply{orientation=LinearLayout.VERTICAL}
                tabContent=fresh
                tabScrollPanel.removeAllViews()
                tabScrollPanel.addView(fresh)
            }
            dialog.show()
            dialog.window?.setBackgroundDrawableResource(android.R.color.transparent)
            if (isIntercityFullScreen) {
                dialog.window?.setLayout(
                    android.view.ViewGroup.LayoutParams.MATCH_PARENT,
                    android.view.ViewGroup.LayoutParams.MATCH_PARENT
                )
            } else {
                dialog.window?.setLayout(
                    (resources.displayMetrics.widthPixels * .94f).toInt(),
                    (resources.displayMetrics.heightPixels * .82f).toInt()
                )
            }
        }
    }

    private fun confirmSignOut() {
        AlertDialog.Builder(this).setTitle(uiText("Выйти из аккаунта?"))
            .setNegativeButton(uiText("ОТМЕНА"), null)
            .setPositiveButton(uiText("ВЫЙТИ")) { _, _ ->
                screenScope.launch {
                    runCatching { repository.setPresence(false, emptySet(), null) }
                    online = false
                    presenceSynced = false
                    polling = false
                    prefs.edit().putBoolean("online", false).apply()
                    updateTripChrome()
                }
            }.show()
    }

    private fun confirmAccountDeletion() {
        AlertDialog.Builder(this).setTitle(uiText("Удалить аккаунт?"))
            .setMessage(uiText("Функция удаления аккаунта ещё не подключена."))
            .setPositiveButton(uiText("ПОНЯТНО"), null).show()
    }

    private fun showSearchFeedback(message: String, force: Boolean = false) {
        val now = android.os.SystemClock.elapsedRealtime()
        if (force || now - lastSearchFeedbackAt >= 2500L) {
            lastSearchFeedbackAt = now
            Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
        }
    }

    private fun requestAddressSuggestions(queryText: String, debounceMs: Long, showMessage: Boolean = false) {
        val query = queryText.trim()
        searchSuggestionsJob?.cancel()
        if (query.length < 2 || isGuidanceActive || currentOrderId.isNotBlank()) {
            hideSearchSuggestions()
            return
        }
        searchSuggestionsJob = screenScope.launch {
            if (debounceMs > 0L) delay(debounceMs)
            try {
                val places = kotlinx.coroutines.withContext(Dispatchers.IO) {
                    navigationManager.search(query).take(6)
                }
                if (searchInput.text.toString().trim() != query ||
                    isGuidanceActive || currentOrderId.isNotBlank()) return@launch
                if (places.isEmpty()) {
                    hideSearchSuggestions()
                    showSearchFeedback("Адрес не найден", force = showMessage)
                    return@launch
                }
                showSearchSuggestions(places)
            } catch (error: Exception) {
                hideSearchSuggestions()
                val message = error.message?.takeIf { it.isNotBlank() } ?: "Ошибка сети геокодера"
                showSearchFeedback(message, force = showMessage)
            }
        }
    }

    private fun showSearchSuggestions(places: List<NativeNavigationManager.Place>) {
        val panelView = searchSuggestionsPanel ?: return
        searchSuggestions = places.take(6)
        panelView.removeAllViews()
        searchSuggestions.forEachIndexed { index, place ->
            val row = TextView(this).apply {
                text = place.label
                textSize = 14f
                setTextColor(ink)
                gravity = Gravity.CENTER_VERTICAL
                maxLines = 2
                setPadding(dp(15), dp(11), dp(15), dp(11))
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    searchSuggestionsJob?.cancel()
                    hideSearchSuggestions()
                    setSearchTextSilently(place.label)
                    hideSearchKeyboard()
                    selectDestination(place)
                }
            }
            panelView.addView(row, LinearLayout.LayoutParams(-1, -2))
            if (index < searchSuggestions.lastIndex) {
                panelView.addView(View(this).apply {
                    setBackgroundColor(Color.rgb(232, 236, 241))
                }, LinearLayout.LayoutParams(-1, dp(1)))
            }
        }
        panelView.visibility = View.VISIBLE
        panelView.bringToFront()
        panelView.elevation = dp(24).toFloat()
        panelView.translationZ = dp(24).toFloat()
    }

    private fun hideSearchSuggestions() {
        searchSuggestions = emptyList()
        searchSuggestionsPanel?.visibility = View.GONE
        searchSuggestionsPanel?.removeAllViews()
    }

    private fun setSearchTextSilently(value: String) {
        suppressSearchWatcher = true
        searchInput.setText(value)
        searchInput.setSelection(searchInput.text.length)
        suppressSearchWatcher = false
        clearSearchButton?.visibility = if (value.isEmpty()) View.GONE else View.VISIBLE
    }

    private fun hideSearchKeyboard() {
        val inputMethod = getSystemService(INPUT_METHOD_SERVICE) as? InputMethodManager
        inputMethod?.hideSoftInputFromWindow(searchInput.windowToken, 0)
        searchInput.clearFocus()
    }

    private fun clearSearchInput() {
        searchSuggestionsJob?.cancel()
        addressSearchJob?.cancel()
        hideSearchSuggestions()
        if (::searchInput.isInitialized) setSearchTextSilently("")
        hideSearchKeyboard()
    }

    private fun startVoiceSearch() {
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "ru-RU")
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_PREFERENCE, "ru-RU")
            putExtra(RecognizerIntent.EXTRA_PROMPT, "Назовите адрес назначения")
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
        }
        try {
            startActivityForResult(intent, voiceSearchRequestCode)
        } catch (_: android.content.ActivityNotFoundException) {
            Toast.makeText(this, uiText("Голосовой ввод недоступен на устройстве"), Toast.LENGTH_SHORT).show()
        }
    }

    @Deprecated("Deprecated by Android; retained for compatibility with the native speech recognizer intent")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 740) {
            val pickerWasFromDialog = documentPickerFromDialog
            documentPickerFromDialog = false
            val uri = pendingDocumentPhotoUri ?: data?.data
            pendingDocumentPhotoUri = null
            val slot = selectedDocumentSlot
            selectedDocumentSlot = null
            if (resultCode == RESULT_OK && uri != null && !slot.isNullOrBlank()) {
                screenScope.launch {
                    try {
                        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                            ?: throw IOException("Не удалось прочитать фотографию")
                        if (bytes.isEmpty() || bytes.size > 12 * 1024 * 1024) throw IOException("Размер фотографии должен быть меньше 12 МБ")
                        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = 4 })
                            ?: throw IOException("Файл не является изображением")
                        val w = bitmap.width
                        val h = bitmap.height
                        if (w < 160 || h < 120) {
                            bitmap.recycle()
                            throw IOException("Низкое разрешение. Сфотографируйте документ заново.")
                        }
                        fun gray(x: Int, y: Int): Double {
                            val pixel = bitmap.getPixel(x, y)
                            return 0.299 * Color.red(pixel) + 0.587 * Color.green(pixel) + 0.114 * Color.blue(pixel)
                        }
                        var brightness = 0.0
                        var clipped = 0
                        var lapSum = 0.0
                        var lapSquared = 0.0
                        var count = 0
                        for (y in 1 until h - 1 step 2) for (x in 1 until w - 1 step 2) {
                            val value = gray(x, y)
                            brightness += value
                            if (value < 8 || value > 247) clipped++
                            val lap = gray(x - 1, y) + gray(x + 1, y) + gray(x, y - 1) + gray(x, y + 1) - 4 * value
                            lapSum += lap
                            lapSquared += lap * lap
                            count++
                        }
                        bitmap.recycle()
                        val average = brightness / count
                        val meanLap = lapSum / count
                        val sharpness = lapSquared / count - meanLap * meanLap
                        if (average < 48 || average > 222 || clipped.toDouble() / count > 0.38 || sharpness < 38) {
                            throw IOException("Фото размытое или слишком тёмное — перейдите в освещённое место и сфотографируйте заново")
                        }
                        val mime = contentResolver.getType(uri) ?: "image/jpeg"
                        if (mime !in setOf("image/jpeg", "image/png", "image/webp")) {
                            throw IOException("Поддерживаются фотографии JPEG, PNG или WEBP.")
                        }
                        val remotePath = repository.uploadDriverDocument(slot.removeSuffix("_url"), bytes, mime)
                        documentPaths[slot] = remotePath
                        prefs.edit().putString("driver_doc_" + slot, remotePath).apply()
                        vehicleApplicationPhotoSlots.add(slot)
                        updateVehicleApplicationDocumentControls()
                        updateProfileDocumentControls()
                        Toast.makeText(this@MainActivity, uiText("Фото загружено: ") + (documentSlots[slot] ?: slot), Toast.LENGTH_SHORT).show()
                        if (pickerWasFromDialog) {
                            documentsDialog?.dismiss()
                            documentsDialog = null
                            showDriverDocumentsDialog()
                        }
                    } catch (error: Exception) {
                        Toast.makeText(this@MainActivity, error.message ?: "Фото не принято", Toast.LENGTH_LONG).show()
                        if (pickerWasFromDialog) {
                            documentsDialog?.dismiss()
                            documentsDialog = null
                            showDriverDocumentsDialog()
                        }
                    }
                }
            }
            return
        }
        if (requestCode != voiceSearchRequestCode || resultCode != RESULT_OK) return
        val spoken = data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)
            ?.firstOrNull()?.trim().orEmpty()
        if (spoken.isBlank()) return
        setSearchTextSilently(spoken)
        requestAddressSuggestions(spoken, 0L)
        hideSearchKeyboard()
    }

    private fun searchAddress(query: String) {
        val clean = query.trim()
        hideSearchKeyboard()
        searchSuggestionsJob?.cancel()
        addressSearchJob?.cancel()
        hideSearchSuggestions()
        if (clean.length < 2) {
            Toast.makeText(this, uiText("Введите минимум 2 символа"), Toast.LENGTH_SHORT).show()
            return
        }

        addressSearchJob = screenScope.launch {
            try {
                val firstMatch = kotlinx.coroutines.withContext(Dispatchers.IO) {
                    navigationManager.search(clean).firstOrNull()
                }
                if (searchInput.text.toString().trim() != clean) return@launch
                if (firstMatch == null) {
                    Toast.makeText(this@MainActivity, uiText("Адрес в Шымкенте не найден"), Toast.LENGTH_LONG).show()
                    return@launch
                }
                setSearchTextSilently(firstMatch.label)
                selectDestination(firstMatch)
            } catch (error: Exception) {
                val message = error.message?.takeIf { it.isNotBlank() } ?: "Ошибка поиска адреса"
                Toast.makeText(this@MainActivity, message, Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun selectDestination(place: NativeNavigationManager.Place) {
        searchSuggestionsJob?.cancel()
        hideSearchSuggestions()
        setSearchTextSilently(place.label)
        hideSearchKeyboard()
        val target = LatLng(place.lat, place.lon)
        if (navigator != "bake") { launchExternalNavigator(place); return }
        routeDestinationLabel = place.label.takeIf { isUsableRouteAddress(it) }.orEmpty()
        resolveRouteDestinationAddress(target)
        isRoutePreview = true
        isGuidanceActive = false
        activeNavigationTarget = target
        offRouteFixCount = 0
        val current = lastGpsLocation
        mapEngine.setDestination(target)
        mapEngine.cameraTo(target, 15.5)
        if (current == null) { Toast.makeText(this, uiText("Ожидание GPS для построения маршрута"), Toast.LENGTH_LONG).show(); return }
        screenScope.launch {
            try {
                val routes = kotlinx.coroutines.withContext(Dispatchers.IO) { navigationManager.buildRoutes(LatLng(current.latitude, current.longitude), target) }
                if (routes.isEmpty()) { Toast.makeText(this@MainActivity, uiText("Маршрут не найден"), Toast.LENGTH_LONG).show(); return@launch }
                availableRoutes = routes
                selectedRouteIndex = 0
                showRoute(routes.first())
            } catch (error: Exception) { Toast.makeText(this@MainActivity, error.message ?: "Ошибка построения маршрута", Toast.LENGTH_LONG).show() }
        }
    }

    private fun launchExternalNavigator(place: NativeNavigationManager.Place) {
        val lat = place.lat
        val lon = place.lon
        val uri = when (navigator) {
            "2gis" -> android.net.Uri.parse("dgis://2gis.ru/routeSearch/rsType/car/to/$lat,$lon")
            "yandex" -> android.net.Uri.parse("yandexnavi://build_route_on_map?lat_to=$lat&lon_to=$lon")
            "google" -> android.net.Uri.parse("google.navigation:q=$lat,$lon&mode=d")
            else -> android.net.Uri.parse("geo:$lat,$lon?q=$lat,$lon(${android.net.Uri.encode(place.label)})")
        }
        val intent = android.content.Intent(android.content.Intent.ACTION_VIEW, uri)
        try {
            startActivity(intent)
        } catch (_: android.content.ActivityNotFoundException) {
            val fallback = android.content.Intent(android.content.Intent.ACTION_VIEW, android.net.Uri.parse("https://www.google.com/maps/dir/?api=1&destination=$lat,$lon&travelmode=driving"))
            try { startActivity(fallback) } catch (_: Exception) { Toast.makeText(this, uiText("Навигатор не найден"), Toast.LENGTH_LONG).show() }
        }
    }
    private fun updateOnlineButton() {
        val active = online
        onlineButton.text = uiText(if (active) "На линии" else "Выйти на линию")
        onlineButton.setTextColor(if (active) Color.rgb(28, 145, 78) else Color.rgb(105, 116, 128))
        onlineButton.background = panel(Color.rgb(246, 248, 250), 15)
        val indicator = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(if (active) Color.rgb(28, 205, 93) else Color.rgb(155, 163, 173))
        }
        indicator.setBounds(0, 0, dp(11), dp(11))
        onlineButton.setCompoundDrawables(indicator, null, null, null)
        onlineButton.compoundDrawablePadding = dp(7)
        onlineLabel.text = if (active) "На линии" else "Выйти на линию"
        onlineLabel.setTextColor(if (active) Color.rgb(28, 145, 78) else muted)
    }

    private fun updateOrderCardCameraPadding() {
        val panel = activeOrderPanel
        val visible = panel.visibility == View.VISIBLE && panel.height > 0
        val layoutParams = panel.layoutParams as? FrameLayout.LayoutParams
        val bottomPadding = if (visible) {
            panel.height + (layoutParams?.bottomMargin ?: dp(8)) + dp(14)
        } else 0
        map?.setPadding(0, 0, 0, bottomPadding)
        if (visible && followGps && (online || isGuidanceActive || currentOrderId.isNotBlank())) {
            lastGpsLocation?.let { location ->
                val snapped = lastRoadSnappedLocation?.takeIf {
                    System.currentTimeMillis() - it.time in 0..2_000L
                }?.let { LatLng(it.latitude, it.longitude) }
                mapEngine.updateCourseUp(location, true, snapped)
            }
        }
    }

    private fun updateTripChrome() {
        mapEngine.setCameraFocusShiftCoefficient(if (isGuidanceActive || currentOrderId.isNotBlank()) 105.0 else 25.0)
        mapSearchRow?.visibility = if (currentOrderId.isNotBlank() || isGuidanceActive) View.GONE else View.VISIBLE
        val isFreeGuidance = currentOrderId.isBlank() && isGuidanceActive
        routePreviewPanel.visibility = if (currentOrderId.isBlank() && (isRoutePreview || isGuidanceActive)) View.VISIBLE else View.GONE
        routePreviewAction.text = if (isGuidanceActive) "ЗАВЕРШИТЬ" else "ПОЕХАТЬ"
        if (isFreeGuidance) {
            // Hide address search and keep turn guidance above the map.
            mapSearchRow?.visibility = View.GONE
            searchSuggestionsPanel?.visibility = View.GONE
            navigationCard.visibility = View.VISIBLE
            navigationCard.bringToFront()
            routePreviewPanel.bringToFront()
        }
        updateOnlineButton()
        clearRouteButton?.visibility = if (selectedRoute != null) View.VISIBLE else View.GONE
        syncDriverForegroundService()
    }

    private fun syncDriverForegroundService() {
        val active = online || isGuidanceActive || currentOrderId.isNotBlank()
        if (active) {
            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (android.os.Build.VERSION.SDK_INT >= 33 &&
                !notificationPermissionRequested &&
                ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) {
                notificationPermissionRequested = true
                ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.POST_NOTIFICATIONS), notificationPermissionCode)
            }
            if (locationUpdatesStarted) {
                locationManager?.removeUpdates(this)
                locationUpdatesStarted = false
            }
            if (hasLocationPermission() && !driverServiceStarted) {
                ContextCompat.startForegroundService(
                    this,
                    Intent(this, DriverForegroundService::class.java).setAction(DriverForegroundService.ACTION_START)
                )
                driverServiceStarted = true
            }
        } else {
            window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (driverServiceStarted) {
                stopService(Intent(this, DriverForegroundService::class.java))
                driverServiceStarted = false
            }
            if (!locationUpdatesStarted && hasLocationPermission()) startLocationUpdates()
        }
    }

    private fun resumeCourseUp() {
        cameraFollowReturnJob?.cancel()
        cameraFollowReturnJob = null
        followGps = true
        followControl?.text = uiText("◎")
        followControl?.contentDescription = uiText("Моё местоположение GPS")
        val location = lastGpsLocation ?: return
        if (online || isGuidanceActive || currentOrderId.isNotBlank()) {
            mapEngine.updateCourseUp(location, true, lastRoadSnappedLocation?.takeIf { System.currentTimeMillis() - it.time <= 2_000L }?.let { LatLng(it.latitude, it.longitude) })
        } else {
            mapEngine.centerOnGps(LatLng(location.latitude, location.longitude))
        }
    }

    private fun showRoute(route: NativeNavigationManager.RouteResult) {
        // Keep route data and order metrics even while the map view is unavailable.
        // MapEngineManager drawing methods are null-safe; route metrics are still updated.
        val points = route.points.map { LatLng(it.latitude(), it.longitude()) }
        if (points.size < 2) return
        selectedRouteIndex = availableRoutes.indexOf(route).takeIf { it >= 0 } ?: 0
        val routeSet = if (availableRoutes.isEmpty()) listOf(route) else availableRoutes
        val selected = routeSet.getOrNull(selectedRouteIndex) ?: route
        val alternativeLabels = routeSet.mapIndexed { index, candidate ->
            if (index == selectedRouteIndex) "" else {
                val distanceDeltaKm = (selected.distanceMeters - candidate.distanceMeters) / 1000.0
                val timeDeltaMin = kotlin.math.round((selected.durationSeconds - candidate.durationSeconds) / 60.0).toInt()
                val distanceText = "%.1f км".format(kotlin.math.abs(distanceDeltaKm))
                val timeText = "${kotlin.math.abs(timeDeltaMin)} мин"
                when {
                    distanceDeltaKm > 0.05 && timeDeltaMin >= 0 -> "короче на $distanceText · быстрее на $timeText"
                    distanceDeltaKm < -0.05 && timeDeltaMin <= 0 -> "длиннее на $distanceText · медленнее на $timeText"
                    distanceDeltaKm > 0.05 -> "короче на $distanceText · $timeText"
                    distanceDeltaKm < -0.05 -> "длиннее на $distanceText · $timeText"
                    timeDeltaMin > 0 -> "быстрее на $timeText"
                    timeDeltaMin < 0 -> "дольше на $timeText"
                    else -> "альтернативный путь"
                }
            }
        }
        mapEngine.setRouteAlternatives(routeSet.map { it.points }, selectedRouteIndex, alternativeLabels)
        selectedRoute = route
        // Valhalla snaps the route to the road; use its final geometry point for the finish pin.
        activeNavigationTarget = points.last()
        mapEngine.setDestination(points.last())
        updateTripChrome()
        offRouteFixCount = 0
        activeStepIndex = route.steps.indexOfFirst { it.maneuverType != "depart" }.let { if (it < 0) 0 else it }
        announcedStepStage = -1
        previousStepDistance = null
        updateActiveOrderMetrics(lastGpsLocation)
        navigationLabel.text = route.steps.getOrNull(activeStepIndex)?.instruction ?: "Следуйте по маршруту"
        if (!isUsableRouteAddress(routeDestinationLabel)) {
            routeDestinationLabel = route.steps.asReversed()
                .firstNotNullOfOrNull { step -> step.roadName.takeIf { isUsableRouteAddress(it) } }
                .orEmpty()
        }
        if (routeDestinationLabel.isBlank()) routeDestinationLabel = "Определяем адрес…"
        routePreviewTitle.text = routeDestinationLabel
        resolveRouteDestinationAddress(points.last())
        routePreviewMeta.text = uiText("%.1f км • %d мин".format(route.distanceMeters / 1000.0, kotlin.math.round(route.durationSeconds / 60.0).toInt()))
        navigationCard.visibility = if (isGuidanceActive || currentOrderId.isNotBlank()) View.VISIBLE else View.GONE
        isRoutePreview = currentOrderId.isBlank() && !isGuidanceActive
        updateTripChrome()
        val currentGps = lastGpsLocation
        if (currentGps != null && (isGuidanceActive || currentOrderId.isNotBlank())) {
            mapEngine.updateCourseUp(currentGps, followGps, lastRoadSnappedLocation?.takeIf { System.currentTimeMillis() - it.time <= 2_000L }?.let { LatLng(it.latitude, it.longitude) })
        } else {
            mapEngine.cameraTo(points.first(), 15.5)
        }
    }
    private fun startRouteGuidance() {
        if (selectedRoute == null) return
        isRoutePreview = false
        isGuidanceActive = true
        followGps = true
        navigationCard.visibility = View.VISIBLE
        updateTripChrome()
        if (currentOrderId.isBlank()) {
            navigationCard.bringToFront()
            routePreviewPanel.bringToFront()
        }
        lastGpsLocation?.let { location ->
            mapEngine.updateCourseUp(location, followGps, lastRoadSnappedLocation?.takeIf { System.currentTimeMillis() - it.time <= 2_000L }?.let { LatLng(it.latitude, it.longitude) })
            updateNavigationGuidance(location)
        }
    }

    private fun clearNavigationRoute() {
        searchSuggestionsJob?.cancel()
        hideSearchSuggestions()
        clearSearchInput()
        navigationVoice?.stop()
        isRoutePreview = false
        isGuidanceActive = false
        routeDestinationLabel = ""
        mapEngine.setRoute(emptyList())
        mapEngine.setDestination(null)
        selectedRoute = null
        availableRoutes = emptyList()
        selectedRouteIndex = 0
        mapEngine.setRouteAlternatives(emptyList(), 0)
        activeNavigationTarget = null
        offRouteFixCount = 0
        rerouteInProgress = false
        activeStepIndex = 0
        announcedStepStage = -1
        previousStepDistance = null
        navigationLabel.text = uiText("")
        navigationCard.visibility = View.GONE
        routePreviewTitle.text = uiText("")
        routePreviewMeta.text = uiText("")
        routePreviewPanel.visibility = View.GONE
        updateTripChrome()
        Toast.makeText(this, uiText("Маршрут сброшен"), Toast.LENGTH_SHORT).show()
    }

    private fun chooseInterfaceLanguage() {
        val choices = arrayOf("Русский", "Қазақша")
        AlertDialog.Builder(this)
            .setTitle(uiText("Выберите язык интерфейса"))
            .setSingleChoiceItems(choices, if (uiLanguage == "kk") 1 else 0) { dialog, which ->
                prefs.edit().putString("ui_language", if (which == 1) "kk" else "ru").apply()
                dialog.dismiss()
                recreate()
            }
            .setNegativeButton(uiText("Закрыть"), null)
            .show()
    }

    private fun chooseNavigationLanguage(button: Button) {
        val labels = arrayOf("Русский", "Қазақша")
        AlertDialog.Builder(this).setTitle(uiText("Язык голосовых подсказок"))
            .setSingleChoiceItems(labels, if (navigationLanguage == "kk") 1 else 0) { dialog, which ->
                val code = if (which == 1) "kk" else "ru"
                val accepted = navigationVoice?.setLanguage(code) ?: false
                if (!accepted) Toast.makeText(this, uiText("Язык не поддерживается установленным голосом Android"), Toast.LENGTH_LONG).show()
                else { navigationLanguage = code; prefs.edit().putString("navigation_voice_language", code).apply(); button.text = if (code == "kk") "ЯЗЫК ГОЛОСА: ҚАЗАҚША" else "ЯЗЫК ГОЛОСА: РУССКИЙ" }
                dialog.dismiss()
            }.setNegativeButton(uiText("Закрыть"), null).show()
    }

    private fun showDriverSupportDialog() {
        val profile = repository.localDriverProfile()
        val message = EditText(this).apply {
            hint = "Опишите проблему или задайте вопрос"
            minLines = 4
            maxLines = 8
        }
        AlertDialog.Builder(this)
            .setTitle(uiText("Поддержка / Помощь"))
            .setView(message)
            .setNegativeButton(uiText("Отмена"), null)
            .setPositiveButton(uiText("Отправить"), null)
            .create().also { dialog ->
                dialog.setOnShowListener {
                    dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                        val body = message.text.toString().trim()
                        if (body.isEmpty()) {
                            message.error = "Введите сообщение"
                            return@setOnClickListener
                        }
                        dialog.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled = false
                        screenScope.launch {
                            try {
                                repository.submitSupportTicket(
                                    profile.optString("driver_name"),
                                    profile.optString("driver_phone"),
                                    body
                                )
                                if (!isFinishing) Toast.makeText(this@MainActivity, uiText("Обращение отправлено"), Toast.LENGTH_LONG).show()
                                dialog.dismiss()
                            } catch (error: Exception) {
                                if (!isFinishing) {
                                    Toast.makeText(this@MainActivity, uiText("Не удалось отправить: ${error.message}"), Toast.LENGTH_LONG).show()
                                    dialog.getButton(AlertDialog.BUTTON_POSITIVE).isEnabled = true
                                }
                            }
                        }
                    }
                }
                dialog.show()
            }
    }

    private fun suppressActiveOrderRouteNearTarget(location: Location) {
        if (currentOrderId.isBlank() || activeOrderRouteLineSuppressed) return
        val target = activeNavigationTarget ?: return
        val destination = Location("active-order-target").apply {
            latitude = target.latitude
            longitude = target.longitude
        }
        if (location.distanceTo(destination) <= 35f) {
            mapEngine.clearRouteLine()
            activeOrderRouteLineSuppressed = true
        }
    }

    private fun updateNavigationGuidance(location: Location) {
        if (!isGuidanceActive && currentOrderId.isBlank()) return
        val route = selectedRoute ?: return
        if (route.steps.isEmpty()) return

        // Progress is monotonic: never jump to a geographically closer later step.
        while (activeStepIndex < route.steps.lastIndex && route.steps[activeStepIndex].maneuverType == "depart") {
            activeStepIndex++
            announcedStepStage = -1
            previousStepDistance = null
        }

        val step = route.steps.getOrNull(activeStepIndex) ?: return
        val target = Location("route-step").apply {
            latitude = step.latitude
            longitude = step.longitude
        }
        val distance = location.distanceTo(target)
        val previous = previousStepDistance
        val passedManeuver = previous != null && previous <= 80f && distance > previous + 12f
        val reachedManeuver = distance <= 35f
        if ((reachedManeuver || passedManeuver) && activeStepIndex < route.steps.lastIndex) {
            activeStepIndex++
            announcedStepStage = -1
            previousStepDistance = null
            updateNavigationGuidance(location)
            return
        }
        previousStepDistance = distance

        val instruction = if (navigationLanguage == "kk") step.instructionKazakh else step.instruction
        navigationLabel.text = instruction
        navigationStreetLabel.text = step.roadName
        navigationIconLabel.text = when {
            step.maneuverType == "roundabout" || step.maneuverType == "rotary" -> "⟳"
            step.maneuverType == "arrive" -> "⚑"
            step.maneuverModifier.contains("uturn") -> "↶"
            step.maneuverModifier.contains("left") -> "↰"
            step.maneuverModifier.contains("right") -> "↱"
            else -> "↑"
        }
        navigationDistanceLabel.text = if (distance >= 1000f) "${"%.1f".format(distance / 1000f)} км" else "${distance.toInt()} м"
        navigationStreetLabel.text = step.roadName.takeIf { it.isNotBlank() } ?: instruction
        updateActiveOrderMetrics(location)
        val nextStep = route.steps.getOrNull(activeStepIndex + 1)
        navigationNextLabel.text = nextStep?.let {
            val nextInstruction = if (navigationLanguage == "kk") it.instructionKazakh else it.instruction
            val nextRoad = it.roadName.takeIf { name -> name.isNotBlank() }?.let { name -> " · $name" }.orEmpty()
            "Далее: $nextInstruction$nextRoad"
        }.orEmpty()
        navigationCard.visibility = View.VISIBLE

        // Announce each threshold once for this step, in approach order.
        val stage = when {
            distance <= 45f -> 3
            distance <= 160f -> 2
            distance <= 500f -> 1
            else -> -1
        }
        if (stage >= 0 && stage > announcedStepStage) {
            val prefix = when (stage) {
                3 -> "Сейчас. "
                2 -> "Через 150 метров. "
                else -> "Через 500 метров. "
            }
            navigationVoice?.speak(prefix + instruction)
            announcedStepStage = stage
        }
    }
    /**
     * Rebuild the active route only after three consecutive reliable GPS fixes
     * confirm that the vehicle has left the route. A cooldown prevents request loops.
     */
    private fun checkOffRouteAndReroute(location: Location) {
        if (!isGuidanceActive && currentOrderId.isBlank()) return
        val route = selectedRoute ?: return
        val target = activeNavigationTarget ?: return
        if (rerouteInProgress || route.points.size < 2) return

        val deviation = NativeRouteMonitor.distanceToRouteMeters(
            location.latitude, location.longitude, route.points
        )
        val thresholdMeters = maxOf(35.0, location.accuracy.toDouble() * 1.5)
        if (deviation <= thresholdMeters) {
            offRouteFixCount = 0
            return
        }

        offRouteFixCount++
        if (offRouteFixCount < 2) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastRerouteAt < 5_000L) return

        offRouteFixCount = 0
        lastRerouteAt = now
        rerouteInProgress = true
        screenScope.launch {
            try {
                val start = LatLng(location.latitude, location.longitude)
                val routes = kotlinx.coroutines.withContext(Dispatchers.IO) {
                    navigationManager.buildRoutes(start, target)
                }
                if (activeNavigationTarget?.latitude != target.latitude ||
                    activeNavigationTarget?.longitude != target.longitude) return@launch
                val replacement = routes.firstOrNull() ?: error("Не удалось перестроить маршрут")
                availableRoutes = routes
                selectedRouteIndex = 0
                showRoute(replacement)
                Toast.makeText(this@MainActivity, uiText("Маршрут перестроен"), Toast.LENGTH_SHORT).show()
            } catch (error: Exception) {
                Toast.makeText(
                    this@MainActivity,
                    error.message ?: "Не удалось перестроить маршрут",
                    Toast.LENGTH_LONG
                ).show()
            } finally {
                rerouteInProgress = false
            }
        }
    }

    private fun scheduleCameraFollowReturn() {
        cameraFollowReturnJob?.cancel()
        if (lastGpsLocation == null) return
        cameraFollowReturnJob = screenScope.launch {
            delay(7_000L)
            if (!isFinishing && !isDestroyed && lastGpsLocation != null) resumeCourseUp()
        }
    }

    private fun showPhotoControlGateDialog(info: JSONObject, hasThreePhotos: Boolean) {
        val approval = info.optString("approval_status", "pending")
        val verification = info.optString("verification_status", verificationStatus)
        val rejected = approval == "rejected" || verification == "rejected"
        val reason = info.optString("rejection_reason")
        val dialog = AlertDialog.Builder(this)
            .setTitle(uiText("Фотоконтроль"))
        if (hasThreePhotos && !rejected) {
            dialog.setMessage(uiText("Чтобы принимать заказы: Фотоконтроль в процессе"))
                .setNegativeButton(uiText("Закрыть"), null)
        } else {
            val message = if (rejected) {
                "Фотоконтроль не пройден. Обновите фотографии." +
                    if (reason.isNotBlank()) "\\nПричина: $reason" else ""
            } else {
                "Чтобы принимать заказы, загрузите фотографии документов и автомобиля."
            }
            dialog.setMessage(message)
                .setPositiveButton(if (rejected) "Обновить фото" else "Пройти фотоконтроль") { _, _ ->
                    showDriverDocumentsDialog()
                }
                .setNegativeButton(uiText("Закрыть"), null)
        }
        dialog.show()
    }

    private fun toggleOnline() {
        if (!online && activeServices.isEmpty()) {
            Toast.makeText(this, uiText("Выберите хотя бы одну услугу"), Toast.LENGTH_LONG).show()
            return
        }
        if (!hasLocationPermission()) {
            requestLocationPermission()
            Toast.makeText(this, uiText("Для выхода на линию нужен GPS"), Toast.LENGTH_LONG).show()
            return
        }
        if (!online) {
            val fix = lastGpsLocation
            val freshGps = fix != null && fix.hasAccuracy() && fix.accuracy <= 35f &&
                System.currentTimeMillis() - fix.time <= 30_000L
            if (!freshGps) {
                startLocationUpdates()
                Toast.makeText(this, uiText("Ожидание точных координат GPS. Повторите выход на линию после получения фикса."), Toast.LENGTH_LONG).show()
                return
            }
        }
        val next = !online
        onlineButton.isEnabled = false
        screenScope.launch {
            try {
                if (next) {
                    val info = repository.driverVerificationInfo()
                    verificationStatus = info.optString("verification_status", "draft")
                    val approvalStatus = info.optString("approval_status", "pending")
                    val hasThreePhotos = listOf(
                        "driver_license_front_url", "car_reg_front_url", "car_photo_url"
                    ).all { key -> info.optString(key).let { it.isNotBlank() && it != "null" } }
                    if (verificationStatus != "approved" || approvalStatus != "approved") {
                        showPhotoControlGateDialog(info, hasThreePhotos)
                        return@launch
                    }
                }
                val fix = if (next) lastRoadSnappedLocation?.let { Location(it) } ?: lastGpsLocation?.let { Location(it) } else null
                repository.setPresence(next, activeServices, fix, activeTariffs)
                online = next
                presenceSynced = next
                prefs.edit().putBoolean("online", online).apply()
                updateTripChrome()
                if (online) { refreshOrders(false); startOrderPolling(); refreshDriverBalance() }
                else { polling = currentOrderId.isNotBlank(); dismissIncomingOrder(false); ordersContainer.removeAllViews() }
            } catch (error: Exception) {
                val info = if (next) runCatching { repository.driverVerificationInfo() }.getOrNull() else null
                if (info != null) {
                    val approvalStatus = info.optString("approval_status", "pending")
                    val status = info.optString("verification_status", "draft")
                    val hasThreePhotos = listOf(
                        "driver_license_front_url", "car_reg_front_url", "car_photo_url"
                    ).all { key -> info.optString(key).let { it.isNotBlank() && it != "null" } }
                    if (approvalStatus != "approved" || status != "approved") {
                        verificationStatus = status
                        showPhotoControlGateDialog(info, hasThreePhotos)
                        return@launch
                    }
                }
                Toast.makeText(this@MainActivity, error.message ?: "Ошибка Supabase", Toast.LENGTH_LONG).show()
            } finally {
                onlineButton.isEnabled = true
            }
        }
    }

    private fun isParcelOrder(order: JSONObject): Boolean =
        order.optString("booking_mode") == "parcel" ||
            order.optString("service") == "parcel" ||
            order.optString("vehicle_class").contains("Посылка", ignoreCase = true)

    private fun normalizeIntercityCity(value: String): String =
        value.trim().lowercase()
            .replace("ё", "е")
            .replace("ғ", "г").replace("қ", "к").replace("ң", "н")
            .replace("ө", "о").replace("ұ", "у").replace("ү", "у").replace("і", "и")
            .replace(Regex("^(городская администрация|администрация города|город|г\\.)\\s*"), "")
            .replace(Regex("[^\\p{L}\\p{N}]"), "")

    private fun intercityOrderMatches(order: JSONObject): Boolean {
        val from = normalizeIntercityCity(order.optString("from_city"))
        val to = normalizeIntercityCity(order.optString("to_city"))
        // Older orders may not contain city columns; keep them visible instead
        // of silently hiding them behind a saved city filter.
        if (selectedIntercityFrom.isNotEmpty() && from.isNotBlank() &&
            selectedIntercityFrom.none { normalizeIntercityCity(it) == from }) return false
        if (selectedIntercityTo.isNotEmpty() && to.isNotBlank() &&
            selectedIntercityTo.none { normalizeIntercityCity(it) == to }) return false
        return true
    }

    private fun refreshIntercityFeed(notifyNew: Boolean) {
        if (intercityFeedRefreshInProgress) return
        intercityFeedRefreshInProgress = true
        screenScope.launch {
            try {
                val routes = repository.intercityRoutes()
                val orders = repository.availableIntercityOrders()
                intercityRoutes = routes
                val filtered = JSONArray()
                for (i in 0 until orders.length()) {
                    val order = orders.optJSONObject(i) ?: continue
                    if (intercityOrderMatches(order)) filtered.put(order)
                }
                val ids = linkedSetOf<String>()
                for (i in 0 until filtered.length()) {
                    val id = filtered.optJSONObject(i)?.optString("id").orEmpty()
                    if (id.isNotBlank()) ids.add(id)
                }
                val canShowIntercityOnMain = online && intercityMainOfferEnabled && currentOrderId.isBlank() && incomingOrderId.isBlank()
                if (intercityFeedLoaded && notifyNew && intercityTopNotificationsEnabled && !canShowIntercityOnMain) {
                    (ids - knownIntercityOrderIds).forEach { id ->
                        val order = (0 until filtered.length()).mapNotNull { filtered.optJSONObject(it) }
                            .firstOrNull { it.optString("id") == id }
                        if (order != null) showIntercityNotification(order)
                    }
                }
                intercityFeedLoaded = true
                knownIntercityOrderIds.clear()
                knownIntercityOrderIds.addAll(ids)
                intercityOrders = filtered
                intercityOrderCount = filtered.length()
                driverTabButtons.forEach { (id, button) ->
                    if (driverTabButtonActions[id] == "intercity") {
                        button.text = uiText("⇄  ${driverTabLabels[id] ?: "Межгород"} · $intercityOrderCount")
                    }
                }
                if (canShowIntercityOnMain) {
                    val first = (0 until filtered.length()).mapNotNull { filtered.optJSONObject(it) }.firstOrNull {
                        val id = it.optString("id")
                        id.isNotBlank() && !skippedOrderIds.contains(id)
                    }
                    if (first != null) showIncomingOrder(first)
                }
                if (selectedDriverTab == "intercity") renderIntercityFeed()
            } catch (_: Exception) {
                if (selectedDriverTab == "intercity") {
                    if (::intercityFeedContainer.isInitialized) {
                        intercityFeedContainer.removeAllViews()
                        intercityFeedContainer.addView(text("Нет соединения с сервером. Проверьте интернет", 13f, muted, false))
                    }
                }
            } finally {
                intercityFeedRefreshInProgress = false
            }
        }
    }

    private fun showIntercityNotification(order: JSONObject) {
        if (!intercityTopNotificationsEnabled) return
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val channelId = "bake_intercity_orders"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel(channelId, "Заказы Межгорода", NotificationManager.IMPORTANCE_HIGH))
        }
        val from = order.optString("from_city").ifBlank { shortOrderAddress(order, "pickup", "pickup_address") }
        val to = order.optString("to_city").ifBlank { shortOrderAddress(order, "destination", "dropoff_address") }
        val price = order.optInt("price_kzt", 0)
        val intent = Intent(this, MainActivity::class.java).apply {
            putExtra("open_intercity", true)
            addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val pending = PendingIntent.getActivity(this, order.optString("id").hashCode(), intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_launcher_driver)
            .setContentTitle("Новый заказ Межгород • нажмите, чтобы открыть")
            .setContentText("$from → $to · $price ₸")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setContentIntent(pending)
            .build()
        manager.notify(order.optString("id").hashCode(), notification)
        runCatching { ToneGenerator(AudioManager.STREAM_NOTIFICATION, 85).startTone(ToneGenerator.TONE_PROP_BEEP, 350) }
    }

    private fun showIntercityFilters() {
        val cities = linkedSetOf<String>()
        for (i in 0 until intercityRoutes.length()) {
            val route = intercityRoutes.optJSONObject(i) ?: continue
            route.optString("from_city").takeIf { it.isNotBlank() }?.let { cities.add(it) }
            route.optString("to_city").takeIf { it.isNotBlank() }?.let { cities.add(it) }
        }
        val values = cities.toList().sorted()
        if (values.isEmpty()) {
            Toast.makeText(this, uiText("Список направлений пока не загружен"), Toast.LENGTH_SHORT).show()
            refreshIntercityFeed(false)
            return
        }
        fun pick(title: String, selected: MutableSet<String>, prefKey: String) {
            val checked = BooleanArray(values.size) { values[it] in selected }
            AlertDialog.Builder(this).setTitle(title)
                .setMultiChoiceItems(values.toTypedArray(), checked) { _, which, isChecked ->
                    if (isChecked) selected.add(values[which]) else selected.remove(values[which])
                }
                .setNeutralButton(uiText("Все направления")) { _, _ -> selected.clear(); prefs.edit().remove(prefKey).apply(); refreshIntercityFeed(false) }
                .setNegativeButton(uiText("Отмена"), null)
                .setPositiveButton(uiText("Сохранить")) { _, _ ->
                    prefs.edit().putStringSet(prefKey, selected.toSet()).apply()
                    refreshIntercityFeed(false)
                }.show()
        }
        AlertDialog.Builder(this).setTitle(uiText("Фильтр направлений"))
            .setItems(arrayOf("Город отправления", "Город назначения", "Сбросить фильтры")) { _, which ->
                when (which) {
                    0 -> pick("Откуда · выберите города", selectedIntercityFrom, "intercity_filter_from")
                    1 -> pick("Куда · выберите города", selectedIntercityTo, "intercity_filter_to")
                    else -> {
                        selectedIntercityFrom.clear(); selectedIntercityTo.clear()
                        prefs.edit().remove("intercity_filter_from").remove("intercity_filter_to").apply()
                        refreshIntercityFeed(false)
                    }
                }
            }.show()
    }

    private fun renderIntercityFeed() {
        if (!::intercityFeedContainer.isInitialized || selectedDriverTab != "intercity") return
        intercityFeedContainer.removeAllViews()
        val filters = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(9),dp(8),dp(9),dp(8)); background = panel(Color.WHITE,15) }
        val filterRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        fun filterButton(label: String, action: () -> Unit): Button = Button(this).apply {
            text=label; textSize=10f; isAllCaps=false; minWidth=0; setPadding(dp(2),0,dp(2),0)
            setTextColor(navy); background=panel(Color.rgb(239,243,248),10); setOnClickListener { action() }
        }
        filterRow.addView(filterButton("Откуда (А)") { showIntercityFilters() }, LinearLayout.LayoutParams(0,dp(40),1f))
        filterRow.addView(filterButton("Куда (Б)") { showIntercityFilters() }, LinearLayout.LayoutParams(0,dp(40),1f).apply { leftMargin=dp(4) })
        filterRow.addView(filterButton(if(intercityDepartureDate.isBlank()) "Дата выезда" else intercityDepartureDate) {
            val c=java.util.Calendar.getInstance()
            android.app.DatePickerDialog(this,{ _,y,mo,d ->
                intercityDepartureDate="%04d-%02d-%02d".format(y,mo+1,d); renderIntercityFeed()
            },c.get(1),c.get(2),c.get(5)).show()
        },LinearLayout.LayoutParams(0,dp(40),1f).apply { leftMargin=dp(4) })
        filterRow.addView(filterButton("Сброс") {
            selectedIntercityFrom.clear(); selectedIntercityTo.clear(); intercityDepartureDate=""
            prefs.edit().remove("intercity_filter_from").remove("intercity_filter_to").apply()
            refreshIntercityFeed(false)
        },LinearLayout.LayoutParams(dp(60),dp(40)).apply { leftMargin=dp(4) })
        filters.addView(filterRow)
        filters.addView(text("А: "+selectedIntercityFrom.ifEmpty { setOf("Все") }.joinToString()+" · Б: "+selectedIntercityTo.ifEmpty { setOf("Все") }.joinToString(),10f,muted,false))
        intercityFeedContainer.addView(filters)
        val tabs=LinearLayout(this).apply { orientation=LinearLayout.HORIZONTAL; setPadding(0,dp(8),0,dp(8)) }
        listOf("feed" to "Лента заказов","rides" to "Попутки","mine" to "Мои заказы").forEach { pair ->
            tabs.addView(Button(this).apply {
                text=pair.second; textSize=10f; isAllCaps=false; minWidth=0; setPadding(dp(2),0,dp(2),0)
                setTextColor(if(intercitySubtab==pair.first) Color.WHITE else navy)
                background=panel(if(intercitySubtab==pair.first) navy else Color.rgb(239,243,248),10)
                setOnClickListener { intercitySubtab=pair.first; if(pair.first!="feed") refreshMyIntercityOrders(); renderIntercityFeed() }
            },LinearLayout.LayoutParams(0,dp(42),1f).apply { rightMargin=dp(3) })
        }
        intercityFeedContainer.addView(tabs)
        when(intercitySubtab) {
            "mine" -> renderMyIntercityOrders()
            "rides" -> renderIntercityCarpoolFeed()
            else -> renderIntercityPublicOrders()
        }
        intercityFeedContainer.addView(Button(this).apply {
            text = uiText("Обновить"); isAllCaps=false; setOnClickListener { refreshIntercityFeed(false); refreshMyIntercityOrders() }
        },LinearLayout.LayoutParams(-1,dp(40)))
    }

    private fun renderIntercityPublicOrders() {
        if(intercityOrders.length()==0) { intercityFeedContainer.addView(text("Свободных заявок пока нет",14f,muted,false)); return }
        for(i in 0 until intercityOrders.length()) {
            val order=intercityOrders.optJSONObject(i) ?: continue
            val id=order.optString("id")
            val departure=order.optString("scheduled_at").ifBlank { order.optString("departure_at") }
            if(intercityDepartureDate.isNotBlank() && !departure.startsWith(intercityDepartureDate)) continue
            val card=LinearLayout(this).apply { orientation=LinearLayout.VERTICAL; setPadding(dp(14),dp(13),dp(14),dp(13)); background=panel(Color.WHITE,16) }
            val top=LinearLayout(this).apply { orientation=LinearLayout.HORIZONTAL; gravity=Gravity.CENTER_VERTICAL }
            top.addView(text("♙",22f,navy,true).apply { gravity=Gravity.CENTER; background=panel(Color.rgb(237,242,248),30) },LinearLayout.LayoutParams(dp(40),dp(40)).apply { rightMargin=dp(8) })
            top.addView(text(order.optString("passenger_name").ifBlank { "Пассажир" },14f,navy,true),LinearLayout.LayoutParams(0,-2,1f))
            top.addView(text(order.optInt("price_kzt").toString()+" ₸",21f,Color.rgb(25,130,80),true))
            card.addView(top)
            card.addView(text("А  "+intercityFullAddress(order,"pickup","pickup_address"),14f,navy,true).apply { setPadding(0,dp(10),0,dp(3)) })
            card.addView(text("Б  "+intercityFullAddress(order,"destination","dropoff_address"),14f,ink,true))
            card.addView(text("Выезд: "+intercityDepartureLabel(order),12f,muted,false).apply { setPadding(0,dp(6),0,dp(4)) })
            order.optString("note").takeIf { it.isNotBlank() && it!="null" }?.let { card.addView(text("Комментарий: "+it,12f,ink,false)) }
            val format=if(isParcelOrder(order)) "Посылка" else if(order.optString("booking_mode")=="salon") "Весь салон" else "С попутчиками"
            card.addView(text(format+" · "+order.optString("payment_method").ifBlank { order.optString("payment_type").ifBlank { "Оплата не указана" } },10f,muted,true).apply { setPadding(0,dp(7),0,dp(2)) })
            card.addView(text("Создана: "+order.optString("created_at"),10f,muted,false))
            if(isVipExclusiveOffer(order)) card.addView(text("★ VIP-ПРИОРИТЕТ",11f,Color.rgb(180,112,0),true))
            card.addView(Button(this).apply {
                text = uiText("ЗАБРОНИРОВАТЬ"); isAllCaps=false; setTextColor(Color.WHITE); background=panel(Color.rgb(25,130,80),12)
                setOnClickListener {
                    isEnabled=false
                    screenScope.launch {
                        try {
                            repository.reserveIntercityOrder(id)
                            intercitySubtab="mine"
                            refreshMyIntercityOrders()
                            refreshIntercityFeed(false)
                            Toast.makeText(this@MainActivity, uiText("Рейс добавлен в «Мои заказы»"),Toast.LENGTH_SHORT).show()
                        } catch(e:Exception) { isEnabled=true; Toast.makeText(this@MainActivity,e.message ?: "Ошибка бронирования",Toast.LENGTH_LONG).show() }
                    }
                }
            },LinearLayout.LayoutParams(-1,dp(46)).apply { topMargin=dp(8) })
            intercityFeedContainer.addView(card,LinearLayout.LayoutParams(-1,-2).apply { bottomMargin=dp(8) })
        }
    }

    private fun parcelScheduleMillis(raw: String): Long? {
        if (raw.isBlank() || raw == "null") return null
        return runCatching { java.time.OffsetDateTime.parse(raw).toInstant().toEpochMilli() }.getOrNull()
            ?: runCatching { java.time.Instant.parse(raw).toEpochMilli() }.getOrNull()
    }

    private fun parcelScheduleLabel(raw: String): String {
        val millis = parcelScheduleMillis(raw) ?: return "не указано"
        return java.text.SimpleDateFormat("dd.MM.yyyy HH:mm", java.util.Locale.getDefault())
            .format(java.util.Date(millis))
    }

    private fun showParcelSchedulePicker(orderId: String, existingRaw: String) {
        val initial = java.util.Calendar.getInstance().apply {
            val existing = parcelScheduleMillis(existingRaw)
            if (existing != null) timeInMillis = existing else add(java.util.Calendar.HOUR_OF_DAY, 1)
        }
        android.app.DatePickerDialog(this, { _, year, month, day ->
            val date = java.util.Calendar.getInstance().apply {
                timeInMillis = initial.timeInMillis
                set(java.util.Calendar.YEAR, year)
                set(java.util.Calendar.MONTH, month)
                set(java.util.Calendar.DAY_OF_MONTH, day)
            }
            android.app.TimePickerDialog(this, { _, hour, minute ->
                date.set(java.util.Calendar.HOUR_OF_DAY, hour)
                date.set(java.util.Calendar.MINUTE, minute)
                date.set(java.util.Calendar.SECOND, 0)
                date.set(java.util.Calendar.MILLISECOND, 0)
                if (date.timeInMillis <= System.currentTimeMillis()) {
                    Toast.makeText(this, uiText("Выберите будущее время забора посылки"), Toast.LENGTH_LONG).show()
                    return@TimePickerDialog
                }
                val agreedAt = java.time.Instant.ofEpochMilli(date.timeInMillis).toString()
                screenScope.launch {
                    try {
                        repository.setParcelSchedule(orderId, agreedAt)
                        myIntercityOrders = repository.myIntercityOrders()
                        checkIntercityDepartureReminder(myIntercityOrders)
                        if (selectedDriverTab == "intercity" && intercitySubtab == "mine") renderIntercityFeed()
                        Toast.makeText(this@MainActivity, uiText("Согласованное время сохранено"), Toast.LENGTH_SHORT).show()
                    } catch (error: Exception) {
                        Toast.makeText(this@MainActivity, error.message ?: "Не удалось сохранить время", Toast.LENGTH_LONG).show()
                    }
                }
            }, date.get(java.util.Calendar.HOUR_OF_DAY), date.get(java.util.Calendar.MINUTE), true).show()
        }, initial.get(java.util.Calendar.YEAR), initial.get(java.util.Calendar.MONTH), initial.get(java.util.Calendar.DAY_OF_MONTH)).apply {
            datePicker.minDate = System.currentTimeMillis()
        }.show()
    }

    private fun refreshMyIntercityOrders() {
        screenScope.launch {
            try {
                myIntercityOrders=repository.myIntercityOrders()
                checkIntercityDepartureReminder(myIntercityOrders)
                if(selectedDriverTab=="intercity" && intercitySubtab=="mine") renderIntercityFeed()
            } catch(_:Exception) { }
        }
    }

    private fun renderMyIntercityOrders() {
        if(myIntercityOrders.length()==0) { intercityFeedContainer.addView(text("Забронированных рейсов пока нет",14f,muted,false)); return }
        for(i in 0 until myIntercityOrders.length()) {
            val order=myIntercityOrders.optJSONObject(i) ?: continue
            val id=order.optString("id"); val status=order.optString("status")
            val card=LinearLayout(this).apply { orientation=LinearLayout.VERTICAL; setPadding(dp(13),dp(12),dp(13),dp(12)); background=panel(Color.WHITE,16) }
            card.addView(text(order.optString("from_city","Откуда")+" → "+order.optString("to_city","Куда"),17f,navy,true))
            card.addView(text("А: "+intercityFullAddress(order,"pickup","pickup_address"),13f,ink,true).apply { setPadding(0,dp(6),0,dp(2)) })
            card.addView(text("Б: "+intercityFullAddress(order,"destination","dropoff_address"),13f,ink,true))
            card.addView(text(intercityDepartureLabel(order)+" · "+order.optInt("price_kzt")+" ₸",12f,muted,false).apply { setPadding(0,dp(5),0,dp(4)) })
            card.addView(text(
                if (isParcelOrder(order) && order.optString("scheduled_at").isBlank()) "ЗАБРОНИРОВАНО · ОЖИДАЕТ СОГЛАСОВАНИЯ ВРЕМЕНИ"
                else if(status=="reserved") "ЗАБРОНИРОВАНО · ОЖИДАЕТ ВЫЕЗДА" else "АКТИВНЫЙ РЕЙС",
                11f,Color.rgb(25,130,80),true
            ))
            if (isParcelOrder(order)) {
                val sender = order.optString("passenger_name").takeIf { it.isNotBlank() && it != "null" }.orEmpty()
                val phone = order.optString("passenger_phone").takeIf { it.isNotBlank() && it != "null" }.orEmpty()
                if (sender.isNotBlank()) card.addView(text("Отправитель: $sender",13f,navy,true).apply { setPadding(0,dp(7),0,dp(2)) })
                if (phone.isNotBlank()) card.addView(Button(this).apply {
                    text = uiText("Позвонить отправителю"); isAllCaps=false
                    setOnClickListener { startActivity(Intent(Intent.ACTION_DIAL,android.net.Uri.parse("tel:$phone"))) }
                },LinearLayout.LayoutParams(-1,dp(42)).apply { topMargin=dp(5) })
                order.optString("note").takeIf { it.isNotBlank() && it != "null" }?.let {
                    card.addView(text(it,12f,ink,false).apply { setPadding(0,dp(5),0,dp(4)) })
                }
                val agreedAt = order.optString("scheduled_at")
                card.addView(text(
                    if (agreedAt.isBlank() || agreedAt == "null") "Согласованное время: не указано"
                    else "Согласованное время: ${parcelScheduleLabel(agreedAt)}",
                    12f,muted,true
                ).apply { setPadding(0,dp(7),0,dp(3)) })
                if (status == "reserved") card.addView(Button(this).apply {
                    text = uiText(if (agreedAt.isBlank() || agreedAt == "null") "Указать время по договорённости" else "Изменить согласованное время")
                    isAllCaps=false
                    setOnClickListener { showParcelSchedulePicker(id, agreedAt) }
                },LinearLayout.LayoutParams(-1,dp(42)).apply { topMargin=dp(4) })
            }
            if (!isParcelOrder(order) && order.optString("booking_mode")!="salon") {
                val people=sharedPassengers(order)
                card.addView(text("МЕСТА: "+people.length().coerceAtMost(4)+" / 4",14f,navy,true).apply { setPadding(0,dp(7),0,dp(3)) })
                val started=prefs.getLong("shared_wait_started_"+id,0L).takeIf { it>0L } ?: System.currentTimeMillis().also { prefs.edit().putLong("shared_wait_started_"+id,it).apply() }
                val elapsed=((System.currentTimeMillis()-started).coerceAtLeast(0L)/1000L)
                card.addView(text("Сбор попутчиков: %02d:%02d".format(elapsed/60L,elapsed%60L),11f,muted,false))
                sharedRouteStops(order).forEach { stop ->
                    card.addView(text(stop.title+": "+stop.address+" · "+stop.distanceLabel+" · "+stop.timeLabel,11f,ink,false).apply { setPadding(0,dp(4),0,0) })
                }
                for(j in 0 until people.length()) {
                    val person=people.optJSONObject(j) ?: continue
                    val phone=person.optString("phone",person.optString("passenger_phone"))
                    card.addView(Button(this).apply {
                        text = uiText("Звонить"); textSize=11f; isAllCaps=false; isEnabled=phone.isNotBlank()
                        setOnClickListener { if(phone.isNotBlank()) startActivity(Intent(Intent.ACTION_DIAL,android.net.Uri.parse("tel:"+phone))) }
                    },LinearLayout.LayoutParams(-1,dp(38)))
                }
            }
            if(status=="reserved") {
                val parcel = isParcelOrder(order)
                val scheduledRaw = order.optString("scheduled_at")
                val scheduledMillis = parcelScheduleMillis(scheduledRaw)
                val canStart = !parcel || (scheduledMillis != null && scheduledMillis <= System.currentTimeMillis())
                val startButton = Button(this).apply {
                    text = uiText(when {
                        !parcel -> "Начать поездку / Выехать к пассажиру"
                        scheduledMillis == null -> "Сначала укажите согласованное время"
                        !canStart -> "Начать заказ в ${parcelScheduleLabel(scheduledRaw)}"
                        else -> "НАЧАТЬ ЗАКАЗ"
                    })
                    textSize=12f; isAllCaps=false; isEnabled=canStart
                    setTextColor(Color.WHITE); background=panel(if(canStart) Color.rgb(25,105,190) else Color.rgb(145,155,166),12)
                    setOnClickListener {
                        if (!canStart) {
                            Toast.makeText(this@MainActivity, uiText("Сначала согласуйте время с отправителем"),Toast.LENGTH_LONG).show()
                            return@setOnClickListener
                        }
                        isEnabled=false
                        screenScope.launch {
                            try {
                                val active=repository.startIntercityOrder(id)
                                currentOrderId=active.optString("id",id)
                                startOrderChatSession(currentOrderId); startOrderPolling(); startDriverLocationUpload(currentOrderId)
                                renderActiveOrder(active); navigateToActiveOrder(active)
                                Toast.makeText(this@MainActivity, uiText(if(parcel) "Заказ начат, маршрут к отправителю построен" else "Маршрут межгорода запущен"),Toast.LENGTH_SHORT).show()
                            } catch(e:Exception) { isEnabled=true; Toast.makeText(this@MainActivity,e.message ?: "Не удалось начать поездку",Toast.LENGTH_LONG).show() }
                        }
                    }
                }
                card.addView(startButton,LinearLayout.LayoutParams(-1,dp(50)).apply { topMargin=dp(8) })
            }
            if(status=="reserved") card.addView(Button(this).apply {
                text = uiText(if (isParcelOrder(order)) "Не договорились — вернуть посылку в ленту" else "Отменить бронь и вернуть заказ в ленту")
                textSize=12f
                isAllCaps=false
                setTextColor(Color.WHITE)
                background=panel(Color.rgb(190,55,55),12)
                setOnClickListener {
                    AlertDialog.Builder(this@MainActivity)
                        .setTitle(if (isParcelOrder(order)) "Не договорились с отправителем?" else "Отменить межгород?")
                        .setMessage(if (isParcelOrder(order)) "Посылка будет освобождена и снова появится в общей ленте водителей." else "Заказ останется у пассажира и снова появится в ленте других водителей. Если это поездка с попутчиками, связанные брони этого водителя тоже вернутся в ленту.")
                        .setNegativeButton("Назад", null)
                        .setPositiveButton("Отменить бронь") { _, _ ->
                            isEnabled=false
                            screenScope.launch {
                                try {
                                    repository.cancelIntercityReservation(id)
                                    intercitySubtab="feed"
                                    refreshMyIntercityOrders()
                                    refreshIntercityFeed(false)
                                    Toast.makeText(this@MainActivity, uiText("Заказ возвращён в общую ленту"), Toast.LENGTH_LONG).show()
                                } catch(e:Exception) {
                                    isEnabled=true
                                    Toast.makeText(this@MainActivity, e.message ?: "Не удалось отменить бронь", Toast.LENGTH_LONG).show()
                                }
                            }
                        }
                        .show()
                }
            },LinearLayout.LayoutParams(-1,dp(44)).apply { topMargin=dp(7) })
            intercityFeedContainer.addView(card,LinearLayout.LayoutParams(-1,-2).apply { bottomMargin=dp(8) })
        }
    }

    private fun renderIntercityCarpoolFeed() {
        val own=(0 until myIntercityOrders.length()).mapNotNull { myIntercityOrders.optJSONObject(it) }.firstOrNull {
            it.optString("status")=="reserved" && !isParcelOrder(it) && it.optString("booking_mode")!="salon"
        }
        if(own==null) { intercityFeedContainer.addView(text("Забронируйте рейс «С попутчиками», чтобы искать попутчиков по направлению.",13f,muted,false)); return }
        if(sharedPassengers(own).length()>=4) { intercityFeedContainer.addView(text("Все четыре места заняты",14f,muted,false)); return }
        screenScope.launch {
            try {
                val rows=repository.availableIntercityOrders()
                val from=normalizeIntercityCity(own.optString("from_city")); val to=normalizeIntercityCity(own.optString("to_city"))
                val matches=(0 until rows.length()).mapNotNull { rows.optJSONObject(it) }.filter {
                    normalizeIntercityCity(it.optString("from_city"))==from && normalizeIntercityCity(it.optString("to_city"))==to && !isParcelOrder(it) && it.optString("booking_mode")!="salon"
                }
                if(selectedDriverTab!="intercity" || intercitySubtab!="rides") return@launch
                matches.forEach { candidate ->
                    val card=LinearLayout(this@MainActivity).apply { orientation=LinearLayout.VERTICAL; setPadding(dp(12),dp(10),dp(12),dp(10)); background=panel(Color.WHITE,14) }
                    card.addView(text(intercityFullAddress(candidate,"pickup","pickup_address")+" → "+intercityFullAddress(candidate,"destination","dropoff_address"),13f,navy,true))
                    card.addView(Button(this@MainActivity).apply {
                        text = uiText("Добавить попутчика"); isAllCaps=false
                        setOnClickListener {
                            isEnabled=false
                            screenScope.launch {
                                try { repository.joinIntercityCarpool(candidate.optString("id")); refreshMyIntercityOrders() }
                                catch(e:Exception) { isEnabled=true; Toast.makeText(this@MainActivity,e.message ?: "Ошибка добавления",Toast.LENGTH_LONG).show() }
                            }
                        }
                    },LinearLayout.LayoutParams(-1,dp(42)))
                    intercityFeedContainer.addView(card,LinearLayout.LayoutParams(-1,-2).apply { topMargin=dp(7) })
                }
                if(matches.isEmpty()) intercityFeedContainer.addView(text("Попутчиков по этому направлению пока нет",13f,muted,false))
            } catch(_:Exception) { }
        }
    }

    private fun startIntercityReminderLoop() {
        intercityReminderJob?.cancel()
        intercityReminderJob=screenScope.launch {
            while(isActive) {
                runCatching {
                    myIntercityOrders = repository.myIntercityOrders()
                    checkIntercityDepartureReminder(myIntercityOrders)
                    if (selectedDriverTab == "intercity" && intercitySubtab == "mine") renderIntercityFeed()
                }
                delay(30_000L)
            }
        }
    }

    private fun checkIntercityDepartureReminder(rows: JSONArray) {
        val now=System.currentTimeMillis()
        for(i in 0 until rows.length()) {
            val order=rows.optJSONObject(i) ?: continue
            if(order.optString("status")!="reserved") continue
            val raw=order.optString("scheduled_at").ifBlank { order.optString("departure_at") }
            val departure=runCatching { java.time.OffsetDateTime.parse(raw).toInstant().toEpochMilli() }.getOrNull()
                ?: runCatching { java.time.Instant.parse(raw).toEpochMilli() }.getOrNull() ?: continue
            val reminder=departure-30L*60_000L
            if(now<reminder || now>=departure) continue
            val id=order.optString("id"); val key="intercity_reminder_sent_"+id
            if(prefs.getBoolean(key,false)) continue
            prefs.edit().putBoolean(key,true).apply()
            val city=order.optString("to_city").ifBlank { shortOrderAddress(order,"destination","dropoff_address") }
            val time=java.text.SimpleDateFormat("HH:mm",java.util.Locale.getDefault()).format(java.util.Date(departure))
            val manager=getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            val channel="bake_intercity_departure"
            if(Build.VERSION.SDK_INT>=Build.VERSION_CODES.O) manager.createNotificationChannel(NotificationChannel(channel,"Напоминания о Межгороде",NotificationManager.IMPORTANCE_HIGH))
            val intent=Intent(this,MainActivity::class.java).apply { putExtra("open_intercity",true); addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP) }
            val pending=PendingIntent.getActivity(this,id.hashCode(),intent,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            manager.notify(("departure_"+id).hashCode(),NotificationCompat.Builder(this,channel)
                .setSmallIcon(R.drawable.ic_launcher_driver)
                .setContentTitle("Пора готовиться к выезду по межгороду в "+city+" ("+time+")")
                .setContentText("Откройте «Мои заказы»").setAutoCancel(true).setContentIntent(pending)
                .setPriority(NotificationCompat.PRIORITY_HIGH).build())
        }
    }

    private fun refreshOrders(showErrors: Boolean = true) {
        if (!online || currentOrderId.isNotBlank() || orderFetchInProgress) return
        orderFetchInProgress = true
        screenScope.launch {
            try {
                val active = repository.activeDriverOrder()
                if (active != null) {
                    currentOrderId = active.optString("id")
                    startOrderChatSession(currentOrderId)
                    startOrderPolling()
                    startDriverLocationUpload(currentOrderId)
                    dismissIncomingOrder(false)
                    renderActiveOrder(active)
                    navigateToActiveOrder(active)
                    return@launch
                }

                val serverOrders = repository.availableOrders(activeServices.filter { it != "intercity" }.toSet())
                val orders = JSONArray()
                for (i in 0 until serverOrders.length()) {
                    val candidate = serverOrders.optJSONObject(i) ?: continue
                    if (isOrderAllowedBySearchSettings(candidate)) orders.put(candidate)
                }
                // The main Orders tab is the common feed: city rides, intercity rides and parcels.
                if ("intercity" in activeServices) {
                    val intercity = repository.availableIntercityOrders()
                    for (i in 0 until intercity.length()) {
                        val candidate = intercity.optJSONObject(i) ?: continue
                        if (intercityOrderMatches(candidate)) orders.put(candidate)
                    }
                }
                val availableIds = linkedSetOf<String>()
                for (i in 0 until orders.length()) {
                    val id = orders.optJSONObject(i)?.optString("id").orEmpty()
                    if (id.isNotBlank()) {
                        availableIds.add(id)
                        knownOrderIds.add(id)
                    }
                }
                while (knownOrderIds.size > 250) knownOrderIds.remove(knownOrderIds.first())

                if (incomingOrderId.isNotBlank() && !availableIds.contains(incomingOrderId)) {
                    dismissIncomingOrder(false)
                }
                if (incomingOrderId.isBlank()) {
                    val nextCityOrder = (0 until orders.length())
                        .asSequence()
                        .mapNotNull { orders.optJSONObject(it) }
                        .firstOrNull {
                            val id = it.optString("id")
                            id.isNotBlank() && !skippedOrderIds.contains(id)
                        }
                    val vipIntercityOrder = if (intercityMainOfferEnabled) {
                        repository.availableIntercityOrders().let { rows ->
                            (0 until rows.length()).mapNotNull { rows.optJSONObject(it) }
                                .firstOrNull { intercityOrderMatches(it) && isVipExclusiveOffer(it) }
                        }
                    } else null
                    val nextOrder = if (vipIntercityOrder != null &&
                        (nextCityOrder == null || !isVipExclusiveOffer(nextCityOrder))) vipIntercityOrder
                        else nextCityOrder
                    if (nextOrder != null) showIncomingOrder(nextOrder)
                }

                ordersContainer.removeAllViews()
                nearbyTripDistanceLabels.clear()
                if (orders.length() == 0) {
                    ordersContainer.addView(text("Свободных заказов пока нет", 14f, muted, false))
                }
                for (i in 0 until orders.length()) {
                    val order = orders.getJSONObject(i)
                    val orderId = order.optString("id")
                    if (orderId.isBlank()) continue
                    val intercityOrder = order.optString("service") == "intercity"
                    val parcelOrder = isParcelOrder(order)
                    val pickupAddress = (if (intercityOrder) intercityFullAddress(order,"pickup","pickup_address")
                        else shortOrderAddress(order, "pickup", "pickup_address"))
                        .ifBlank { "Адрес подачи уточняется" }
                    val destinationAddress = (if (intercityOrder) intercityFullAddress(order,"destination","dropoff_address")
                        else shortOrderAddress(order, "destination", "dropoff_address"))
                        .ifBlank { "Адрес назначения уточняется" }
                    val pickupDistance = if (parcelOrder) null else distanceFromDriverToPickup(order)
                    val tripDistance = if (parcelOrder) null else estimatedTripDistanceKm(order)
                    val price = order.optInt("price_kzt", 0)
                    val card = LinearLayout(this@MainActivity).apply {
                        orientation = LinearLayout.VERTICAL
                        setPadding(dp(14), dp(12), dp(14), dp(12))
                        background = panel(Color.rgb(246, 248, 251), 18)
                    }
                    val tariff = orderTariffLabel(order)
                    card.addView(text(
                        if (price > 0) "$tariff • $price ₸" else "$tariff • Цена уточняется",
                        16f, navy, true
                    ))
                    card.addView(text("Оплата: ${orderPaymentLabel(order)}", 12f, muted, true))
                    if (intercityOrder) {
                        val departure = order.optString("scheduled_at").ifBlank { order.optString("departure_at") }
                        card.addView(text(
                            if (parcelOrder && departure.isBlank()) "Время забора согласуется с отправителем"
                            else "Время: ${intercityDepartureLabel(order)}",
                            12f, muted, true
                        ).apply { setPadding(0, dp(5), 0, 0) })
                    }
                    card.addView(text("ОТКУДА", 10f, muted, true).apply { setPadding(0, dp(7), 0, 0) })
                    card.addView(text(pickupAddress, 14f, ink, true))
                    card.addView(text(
                        pickupDistance?.let { "${formatDistanceKm(it)} до подачи" } ?: "Расстояние до подачи уточняется",
                        12f, Color.rgb(25, 105, 190), true
                    ).apply { setPadding(0, dp(2), 0, dp(5)) })
                    card.addView(text("КУДА", 10f, muted, true))
                    card.addView(text(destinationAddress, 14f, ink, false))
                    val tripLabel = text(
                        nearbyTripDistanceCache[orderId]?.let { "Длина поездки: ${formatDistanceKm(it)}" }
                            ?: tripDistance?.let { "Длина поездки: ~${formatDistanceKm(it)} по прямой" }
                            ?: "Рассчитываем длину маршрута…",
                        12f, muted, false
                    ).apply { setPadding(0, dp(2), 0, dp(8)) }
                    nearbyTripDistanceLabels[orderId] = tripLabel
                    card.addView(tripLabel)
                    if (!parcelOrder) requestNearbyTripDistance(orderId, order)
                    val accept = Button(this@MainActivity).apply {
                        text = uiText(if (intercityOrder) "ПРИНЯТЬ В МОИ ЗАКАЗЫ" else "ПРИНЯТЬ")
                        textSize = 14f
                        isAllCaps = false
                        setTextColor(Color.WHITE)
                        background = panel(Color.rgb(25, 130, 80), 15)
                        setOnClickListener {
                            if (!intercityOrder) {
                                acceptOrder(orderId, this)
                            } else {
                                isEnabled = false
                                screenScope.launch {
                                    try {
                                        repository.reserveIntercityOrder(orderId)
                                        intercitySubtab = "mine"
                                        refreshMyIntercityOrders()
                                        refreshIntercityFeed(false)
                                        refreshOrders(false)
                                        Toast.makeText(this@MainActivity, uiText(if (parcelOrder) "Посылка закреплена. Свяжитесь с отправителем." else "Заказ добавлен в «Мои заказы»"), Toast.LENGTH_LONG).show()
                                    } catch (error: Exception) {
                                        isEnabled = true
                                        Toast.makeText(this@MainActivity, error.message ?: "Не удалось принять заказ", Toast.LENGTH_LONG).show()
                                    }
                                }
                            }
                        }
                    }
                    card.addView(accept, LinearLayout.LayoutParams(-1, dp(46)))
                    val params = LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) }
                    ordersContainer.addView(card, params)
                }
            } catch (error: Exception) {
                if (showErrors) {
                    Toast.makeText(this@MainActivity, error.message ?: "Ошибка загрузки заказов", Toast.LENGTH_LONG).show()
                }
            } finally {
                orderFetchInProgress = false
            }
        }
    }

    private fun refreshDriverBalance() {
        screenScope.launch {
            try {
                val amount = repository.driverBalance()
                if (::balanceLabel.isInitialized) balanceLabel.text = uiText("$amount ₸")
            } catch (_: Exception) {
                // Keep the last displayed balance if the network is temporarily unavailable.
            }
        }
    }

    private fun orderTariffLabel(order: JSONObject): String {
        if (isParcelOrder(order)) return uiText("Посылка · Межгород")
        return uiText(when (orderTariffKey(order)) {
        "economy" -> "Эконом"
        "comfort" -> "Комфорт"
        "comfort_plus" -> "Комфорт+"
        "delivery" -> "Доставка"
        "intercity" -> "Межгород"
        "freight" -> "Грузовой"
        "tow" -> "Эвакуатор"
        "tire" -> "Шиномонтаж"
        else -> serviceLabel(order.optString("service"))
        })
    }

    private fun requestNearbyTripDistance(orderId: String, order: JSONObject) {
        if (nearbyTripDistanceCache.containsKey(orderId) ||
            nearbyTripDistanceInFlight.contains(orderId) ||
            nearbyTripDistanceInFlight.size >= 3) return
        val pickup = orderCoordinates(order, "pickup", "pickup") ?: return
        val destination = orderCoordinates(order, "destination", "dropoff") ?: return
        nearbyTripDistanceInFlight.add(orderId)
        screenScope.launch {
            val distanceKm = try {
                kotlinx.coroutines.withContext(Dispatchers.IO) {
                    navigationManager.buildRoutes(
                        LatLng(pickup.first, pickup.second),
                        LatLng(destination.first, destination.second)
                    ).firstOrNull()?.distanceMeters?.div(1000.0)
                }
            } catch (_: Exception) {
                null
            }
            nearbyTripDistanceInFlight.remove(orderId)
            if (distanceKm != null && distanceKm.isFinite() && distanceKm > 0.0) {
                nearbyTripDistanceCache[orderId] = distanceKm
                while (nearbyTripDistanceCache.size > 250) {
                    nearbyTripDistanceCache.remove(nearbyTripDistanceCache.keys.first())
                }
                nearbyTripDistanceLabels[orderId]?.text = uiText("Длина поездки: ${formatDistanceKm(distanceKm)}")
            } else if (nearbyTripDistanceLabels.containsKey(orderId)) {
                nearbyTripDistanceLabels[orderId]?.text = uiText("Длина маршрута временно недоступна")
            }
        }
    }

    private fun distanceFromDriverToPickup(order: JSONObject): Double? {
        val driver = lastGpsLocation ?: return null
        val pickup = orderCoordinates(order, "pickup", "pickup") ?: return null
        val target = Location("nearby-order-pickup").apply {
            latitude = pickup.first
            longitude = pickup.second
        }
        return (driver.distanceTo(target).toDouble() / 1000.0).takeIf { it.isFinite() && it >= 0.0 }
    }

    private fun estimatedTripDistanceKm(order: JSONObject): Double? {
        val keys = listOf("route_distance_km", "trip_distance_km", "distance_km", "estimated_distance_km")
        for (key in keys) {
            val value = order.optDouble(key, Double.NaN)
            if (value.isFinite() && value > 0.0) return value
        }
        val meters = listOf("route_distance_m", "trip_distance_m", "distance_m", "estimated_distance_m")
        for (key in meters) {
            val value = order.optDouble(key, Double.NaN)
            if (value.isFinite() && value > 0.0) return value / 1000.0
        }
        val pickup = orderCoordinates(order, "pickup", "pickup") ?: return null
        val destination = orderCoordinates(order, "destination", "dropoff") ?: return null
        val start = Location("nearby-order-start").apply { latitude = pickup.first; longitude = pickup.second }
        val end = Location("nearby-order-end").apply { latitude = destination.first; longitude = destination.second }
        return (start.distanceTo(end).toDouble() / 1000.0).takeIf { it.isFinite() && it > 0.0 }
    }

    private fun formatDistanceKm(kilometers: Double): String {
        val digits = if (kilometers < 10.0) 1 else 0
        return java.text.DecimalFormat(if (digits == 1) "0.0" else "0").format(kilometers)
            .replace('.', ',') + " км"
    }

    private fun cleanOrderAddress(raw: String): String {
        var value = raw.trim().replace(Regex("\\s+"), " ")
        val suffix = Regex(
            ",\\s*(?:Абайский\\s+район|Енбекшинский\\s+район|Аль-Фарабийский\\s+район|" +
                "Каратауский\\s+район|Туранский\\s+район|Шымкент|г\\.?\\s*Шымкент|Казахстан)(?:\\s*,.*)?$",
            RegexOption.IGNORE_CASE
        )
        while (suffix.containsMatchIn(value)) value = value.replace(suffix, "").trim().trimEnd(',', ' ')
        return value
    }

    private fun isUsableRouteAddress(value: String): Boolean {
        val normalized = value.trim().lowercase()
        if (normalized.isBlank()) return false
        return normalized !in setOf(
            "улица", "ул.", "street", "road", "дорога", "пункт назначения",
            "адрес подачи", "адрес назначения", "определяем адрес…"
        )
    }

    private fun resolveRouteDestinationAddress(point: LatLng) {
        if (isUsableRouteAddress(routeDestinationLabel)) return
        val requestedLatitude = point.latitude
        val requestedLongitude = point.longitude
        screenScope.launch {
            val resolved = try {
                kotlinx.coroutines.withContext(Dispatchers.IO) {
                    navigationManager.reverseGeocode(requestedLatitude, requestedLongitude)
                }
            } catch (_: Exception) { null }
            if (!isUsableRouteAddress(resolved.orEmpty())) return@launch
            val active = activeNavigationTarget ?: return@launch
            if (kotlin.math.abs(active.latitude - requestedLatitude) > 0.00002 ||
                kotlin.math.abs(active.longitude - requestedLongitude) > 0.00002) return@launch
            routeDestinationLabel = resolved.orEmpty()
            if (::routePreviewTitle.isInitialized) routePreviewTitle.text = routeDestinationLabel
        }
    }

    private fun intercityFullAddress(order: JSONObject, pointKey: String, flatAddressKey: String): String {
        val point = order.optJSONObject(pointKey) ?: JSONObject()
        val direct = shortOrderAddress(order, pointKey, flatAddressKey)
        if (direct.isNotBlank()) return direct
        val street = listOf("street", "street_name", "road", "name")
            .firstNotNullOfOrNull { point.optString(it).takeIf { value -> value.isNotBlank() && value != "null" } }
            .orEmpty()
        val house = listOf("house", "house_number", "building")
            .firstNotNullOfOrNull { point.optString(it).takeIf { value -> value.isNotBlank() && value != "null" } }
            .orEmpty()
        return listOf(street, house).filter { it.isNotBlank() }.joinToString(", ")
            .ifBlank { "Адрес не указан" }
    }

    private fun intercityDepartureLabel(order: JSONObject): String {
        val dateTime = listOf("departure_at", "departure_datetime", "scheduled_at", "trip_at", "start_at", "booking_at")
            .firstNotNullOfOrNull { key -> order.optString(key).takeIf { it.isNotBlank() && it != "null" } }
        val combined = dateTime ?: run {
            val date = order.optString("departure_date")
            val time = order.optString("departure_time")
            listOf(date, time).filter { it.isNotBlank() && it != "null" }.joinToString(" ")
        }
        if (combined.isBlank()) return "Не указано"
        val parsed = runCatching { java.time.Instant.parse(combined) }.getOrNull()
            ?: runCatching { java.time.OffsetDateTime.parse(combined).toInstant() }.getOrNull()
            ?: runCatching { java.time.LocalDateTime.parse(combined.replace(" ", "T")).atZone(java.time.ZoneId.systemDefault()).toInstant() }.getOrNull()
        return parsed?.let {
            java.text.SimpleDateFormat("dd.MM.yyyy · HH:mm", java.util.Locale.getDefault()).format(java.util.Date.from(it))
        } ?: combined
    }

    private fun renderIntercityWaitBanner(order: JSONObject, status: String, card: LinearLayout) {
        val orderId = order.optString("id")
        val sharedBooking = !isParcelOrder(order) && order.optString("booking_mode") != "salon" &&
            (order.optString("booking_mode") == "seats" ||
             order.optBoolean("is_shared", false) ||
             order.optString("service") == "intercity" ||
             order.optString("ride_type") == "shared")
        if (!sharedBooking || orderId.isBlank() || status !in setOf("accepted", "driverArriving", "arrived", "inProgress")) {
            activeOrderWaitTimerJob?.cancel()
            activeOrderWaitTimerJob = null
            activeOrderWaitLabel = null
            return
        }
        val startedKey = "shared_wait_started_$orderId"
        val startedAt = prefs.getLong(startedKey, 0L).takeIf { it > 0L } ?: System.currentTimeMillis().also {
            prefs.edit().putLong(startedKey, it).apply()
        }
        val passengers = sharedPassengers(order)
        val found = passengers.length().coerceAtMost(4)
        val banner = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = panel(Color.rgb(255, 239, 196), 13)
        }
        banner.addView(text("Ищем попутчиков. Нашли $found из 4", 14f, Color.rgb(103, 70, 0), true))
        val countdown = text("Ожидание набора группы: 60:00", 14f, Color.rgb(166, 103, 0), true)
        banner.addView(countdown.apply { setPadding(0, dp(4), 0, 0) })
        card.addView(banner, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        activeOrderWaitLabel = countdown
        activeOrderWaitTimerJob?.cancel()
        activeOrderWaitTimerJob = screenScope.launch {
            while (isActive && currentOrderId == orderId && activeOrderWaitLabel === countdown) {
                val remaining = (60 * 60_000L - (System.currentTimeMillis() - startedAt)).coerceAtLeast(0L)
                countdown.text = uiText("Ожидание набора группы: %02d:%02d").format(remaining / 60_000L, (remaining / 1_000L) % 60L)
                if (remaining == 0L) break
                delay(1_000L)
            }
        }
    }

    private fun sharedPassengers(order: JSONObject): JSONArray {
        return order.optJSONArray("joined_passengers")
            ?: order.optJSONArray("passengers")
            ?: order.optJSONArray("bookings")
            ?: JSONArray()
    }

    private data class SharedRouteStop(
        val title: String,
        val address: String,
        val latitude: Double?,
        val longitude: Double?,
        val timeLabel: String,
        val distanceLabel: String,
        val passengerNumber: Int
    )

    private fun sharedRouteStops(order: JSONObject): List<SharedRouteStop> {
        val stops = order.optJSONArray("stops") ?: JSONArray()
        val result = mutableListOf<SharedRouteStop>()
        fun append(title: String, address: String, coords: Pair<Double, Double>?, time: String, distance: String, number: Int) {
            result += SharedRouteStop(title, address.ifBlank { "Адрес не указан" }, coords?.first, coords?.second, time, distance, number)
        }
        for (i in 0 until stops.length()) {
            val stop = stops.optJSONObject(i) ?: continue
            val type = stop.optString("type", stop.optString("action", "pickup")).lowercase()
            val number = stop.optInt("passenger_number", stop.optInt("passenger_index", i + 1)).coerceAtLeast(1)
            val pickup = type.contains("pickup") || type.contains("boarding") || type.contains("посад") || !(type.contains("dropoff") || type.contains("alight") || type.contains("высад"))
            val point = JSONObject()
                .put("latitude", stop.opt("latitude") ?: stop.opt("lat"))
                .put("longitude", stop.opt("longitude") ?: stop.opt("lng") ?: stop.opt("lon"))
            val coordinates = orderCoordinates(JSONObject().put("point", point), "point", "point")
            val address = stop.optString("address", stop.optString("pickup_address", stop.optString("dropoff_address")))
            val time = listOf("arrival_time", "eta", "time", "scheduled_at").firstNotNullOfOrNull { key ->
                stop.optString(key).takeIf { it.isNotBlank() && it != "null" }
            }.orEmpty()
            val distance = listOf("distance_km", "distance_from_start_km", "leg_distance_km").firstNotNullOfOrNull { key ->
                stop.opt(key)?.toString()?.toDoubleOrNull()?.takeIf { it >= 0 }?.let { "%.1f км".format(it) }
            }.orEmpty()
            append(if (pickup) "Посадка пассажира $number" else "Высадка пассажира $number", address, coordinates, time, distance, number)
        }
        if (result.isEmpty()) {
            val pickup = orderCoordinates(order, "pickup", "pickup")
            val destination = orderCoordinates(order, "destination", "dropoff")
            append("Посадка пассажира 1", shortOrderAddress(order, "pickup", "pickup_address"), pickup,
                order.optString("pickup_eta"), order.optString("pickup_distance_km").takeIf { it.isNotBlank() }?.plus(" км").orEmpty(), 1)
            append("Высадка пассажира 1", shortOrderAddress(order, "destination", "dropoff_address"), destination,
                order.optString("dropoff_eta"), order.optString("route_distance_km").takeIf { it.isNotBlank() }?.plus(" км").orEmpty(), 1)
        }
        return result
    }

    private fun renderSharedRideCard(order: JSONObject, status: String, card: LinearLayout) {
        val isShared = !isParcelOrder(order) && order.optString("booking_mode") != "salon" &&
            (order.optString("booking_mode") == "seats" || order.optBoolean("is_shared", false) ||
             order.optString("service") == "intercity" || order.optString("ride_type") == "shared")
        if (!isShared) {
            mapEngine.setSharedStopMarkers(emptyList())
            return
        }
        val stops = sharedRouteStops(order)
        mapEngine.setSharedStopMarkers(stops.mapIndexedNotNull { index, stop ->
            val lat = stop.latitude ?: return@mapIndexedNotNull null
            val lon = stop.longitude ?: return@mapIndexedNotNull null
            Triple(lat, lon, "♙ ${stop.timeLabel.ifBlank { "—" }} • ${stop.distanceLabel.ifBlank { "—" }}")
        })
        val routeBlock = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(12), dp(12), dp(12))
            background = panel(Color.WHITE, 16)
        }
        routeBlock.addView(text("МАРШРУТ ПОПУТЧИКОВ", 12f, muted, true))
        stops.forEachIndexed { index, stop ->
            val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.TOP }
            val marker = text(if (stop.title.startsWith("Посадка")) "♙" else "⚑", 20f, navy, true).apply {
                gravity = Gravity.CENTER
                background = panel(Color.rgb(239, 244, 250), 12)
            }
            row.addView(marker, LinearLayout.LayoutParams(dp(38), dp(38)).apply { rightMargin = dp(10) })
            val detail = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
            detail.addView(text(stop.title, 13f, navy, true))
            detail.addView(text(stop.address, 13f, ink, false).apply { setPadding(0, dp(2), 0, 0) })
            val meta = listOf(stop.distanceLabel, stop.timeLabel).filter { it.isNotBlank() }.joinToString(" • ").ifBlank { "Расстояние и время уточняются" }
            detail.addView(text(meta, 11f, muted, false).apply { setPadding(0, dp(3), 0, 0) })
            row.addView(detail, LinearLayout.LayoutParams(0, -2, 1f))
            routeBlock.addView(row)
            if (index < stops.lastIndex) routeBlock.addView(View(this).apply { setBackgroundColor(Color.rgb(225, 231, 238)) },
                LinearLayout.LayoutParams(dp(2), dp(12)).apply { leftMargin = dp(18) })
        }
        card.addView(routeBlock, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(9) })
        val info = text("Финальный маршрут может измениться. Максимум — 4 пассажира и 2 посылки", 12f, Color.rgb(105, 75, 15), true).apply {
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = panel(Color.rgb(255, 247, 225), 12)
        }
        card.addView(info, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        val distanceMeters = selectedRoute?.distanceMeters
        val distance = distanceMeters?.takeIf { it > 0 }?.let { "%.1f км".format(it / 1000.0) }
            ?: order.optString("route_distance_km").takeIf { it.isNotBlank() }?.plus(" км") ?: "уточняется"
        val scheduled = order.optString("scheduled_at").takeIf { it.isNotBlank() && it != "null" }
        val windowText = scheduled?.let { raw ->
            runCatching {
                val start = java.time.OffsetDateTime.parse(raw)
                val end = start.plusSeconds((selectedRoute?.durationSeconds ?: 0.0).toLong())
                val formatter = java.time.format.DateTimeFormatter.ofPattern("HH:mm")
                "${start.toLocalDate()} · ${start.format(formatter)} – ${end.format(formatter)}"
            }.getOrNull()
        } ?: "Время поездки уточняется"
        val metrics = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = panel(Color.rgb(242, 246, 250), 12)
        }
        metrics.addView(text(windowText, 13f, navy, true))
        metrics.addView(text("Расстояние: $distance", 13f, ink, true).apply { setPadding(0, dp(4), 0, 0) })
        card.addView(metrics, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        val passengers = sharedPassengers(order)
        for (i in 0 until passengers.length()) {
            val passenger = passengers.optJSONObject(i) ?: continue
            val passengerNumber = passenger.optInt("passenger_number", i + 1)
            val name = passenger.optString("name", passenger.optString("passenger_name", "Пассажир $passengerNumber"))
            val place = passenger.optInt("seat_number", passenger.optInt("seats_count", 1)).coerceAtLeast(1)
            val phone = passenger.optString("phone", passenger.optString("passenger_phone"))
            val passengerCard = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(12), dp(10), dp(12), dp(10))
                background = panel(Color.rgb(247, 249, 252), 13)
            }
            passengerCard.addView(text("$name • $place место", 14f, navy, true))
            passenger.optString("note").takeIf { it.isNotBlank() && it != "null" }?.let {
                passengerCard.addView(text("Комментарий: $it", 12f, ink, false).apply { setPadding(0, dp(4), 0, dp(4)) })
            }
            passengerCard.addView(Button(this).apply {
                text = uiText("Позвонить"); isAllCaps = false; isEnabled = phone.isNotBlank()
                setOnClickListener { if (phone.isNotBlank()) startActivity(Intent(Intent.ACTION_DIAL, android.net.Uri.parse("tel:$phone"))) }
            }, LinearLayout.LayoutParams(-1, dp(42)))
            card.addView(passengerCard, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
        }
        val footer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
            background = panel(Color.rgb(239, 244, 250), 12)
        }
        footer.addView(text("Итоговый доход зависит от количества пассажиров и посылок, которое вы отвезли", 11f, muted, false))
        footer.addView(text("Итого: ${order.optInt("price_kzt", 0)} ₸", 20f, navy, true).apply { setPadding(0, dp(5), 0, 0) })
        card.addView(footer, LinearLayout.LayoutParams(-1, -2).apply { topMargin = dp(8) })
    }

    private fun shortOrderAddress(order: JSONObject, pointKey: String, flatAddressKey: String): String {
        val flat = order.optString(flatAddressKey).takeIf { it.isNotBlank() && it != "null" }.orEmpty()
        val nested = order.optJSONObject(pointKey)?.optString("address")
            ?.takeIf { it.isNotBlank() && it != "null" }.orEmpty()
        return cleanOrderAddress(flat.ifBlank { nested })
    }

    private fun orderCoordinates(order: JSONObject, pointKey: String, prefix: String): Pair<Double, Double>? {
        val point = order.optJSONObject(pointKey) ?: JSONObject()
        fun number(vararg keys: String): Double? {
            for (key in keys) {
                val nested = point.optString(key).toDoubleOrNull()
                if (nested != null && nested.isFinite()) return nested
                val flat = order.optString(key).toDoubleOrNull()
                if (flat != null && flat.isFinite()) return flat
            }
            return null
        }
        val lat = number("latitude", "lat", "${prefix}_latitude", "${prefix}_lat") ?: return null
        val lon = number("longitude", "lon", "lng", "${prefix}_longitude", "${prefix}_lon", "${prefix}_lng") ?: return null
        if (lat !in -90.0..90.0 || lon !in -180.0..180.0) return null
        return lat to lon
    }

    private fun resolveOrderAddressIfMissing(
        order: JSONObject,
        pointKey: String,
        flatAddressKey: String,
        coordinatePrefix: String,
        onResolved: (String) -> Unit
    ) {
        if (shortOrderAddress(order, pointKey, flatAddressKey).isNotBlank()) return
        val coordinates = orderCoordinates(order, pointKey, coordinatePrefix) ?: return
        screenScope.launch {
            val address = try {
                kotlinx.coroutines.withContext(Dispatchers.IO) {
                    navigationManager.reverseGeocode(coordinates.first, coordinates.second)
                }
            } catch (_: Exception) {
                null
            }
            address?.let { cleanOrderAddress(it) }
                ?.takeIf { it.isNotBlank() }
                ?.let(onResolved)
        }
    }

    private fun showIncomingOrder(order: JSONObject) {
        if (!online || currentOrderId.isNotBlank() || incomingOrderId.isNotBlank()) return
        val orderId = order.optString("id")
        if (orderId.isBlank() || skippedOrderIds.contains(orderId) || !isOrderAllowedBySearchSettings(order)) return

        incomingOrderId = orderId
        incomingOrderPayload = order
        val pickup = order.optJSONObject("pickup") ?: JSONObject()
        val destination = order.optJSONObject("destination") ?: JSONObject()
        val pickupAddress = shortOrderAddress(order, "pickup", "pickup_address")
        val destinationAddress = shortOrderAddress(order, "destination", "dropoff_address")
        val price = order.optInt("price_kzt", 0)
        updateActiveOrderAddresses(pickupAddress, destinationAddress)

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(16), dp(18), dp(16))
            background = panel(Color.WHITE, 22)
            elevation = dp(28).toFloat()
        }
        card.addView(text("НОВЫЙ ЗАКАЗ · ${serviceLabel(order.optString("service"))}", 13f, muted, true))
        if (isVipExclusiveOffer(order)) {
            card.addView(text("★ VIP-ПРИОРИТЕТ · ПЕРВАЯ ОЧЕРЕДЬ", 13f, Color.rgb(180, 112, 0), true))
        }
        val pickupAddressLabel = text(pickupAddress.ifBlank { "Адрес подачи не указан" }, 17f, navy, true).apply {
            setPadding(0, dp(10), 0, dp(7))
        }
        val destinationAddressLabel = text(destinationAddress.ifBlank { "Адрес назначения не указан" }, 14f, ink, false)
        card.addView(pickupAddressLabel)
        card.addView(text("↓", 12f, muted, true))
        card.addView(destinationAddressLabel)
        card.addView(text("Оплата: ${orderPaymentLabel(order)}", 12f, muted, true).apply { setPadding(0, dp(7), 0, 0) })
        card.addView(text(if (price > 0) "$price ₸" else "Цена уточняется", 25f, navy, true).apply {
            setPadding(0, dp(12), 0, dp(4))
        })
        val timerLabel = text("Принять за 15 сек.", 14f, Color.rgb(190, 55, 45), true)
        incomingOrderTimerLabel = timerLabel
        card.addView(timerLabel)
        val actions = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(12), 0, 0)
        }
        val skip = Button(this).apply {
            text = uiText("ПРОПУСТИТЬ")
            textSize = 12f
            isAllCaps = false
            setTextColor(navy)
            background = panel(Color.rgb(232, 236, 242), 14)
            setOnClickListener {
                skippedOrderIds.add(orderId)
                if (isVipExclusiveOffer(order)) {
                    screenScope.launch {
                        runCatching { repository.skipExclusiveOrder(orderId) }
                        dismissIncomingOrder(false)
                        refreshOrders(false)
                    }
                } else {
                    dismissIncomingOrder(false)
                    refreshOrders(false)
                }
            }
        }
        val accept = Button(this).apply {
            text = uiText("ПРИНЯТЬ")
            textSize = 15f
            isAllCaps = false
            setTextColor(Color.WHITE)
            background = panel(Color.rgb(25, 130, 80), 15)
            setOnClickListener { acceptOrder(orderId, this) }
        }
        actions.addView(skip, LinearLayout.LayoutParams(0, dp(50), 1f).apply { rightMargin = dp(7) })
        actions.addView(accept, LinearLayout.LayoutParams(0, dp(50), 1f))
        card.addView(actions)
        incomingOrderCard = card
        screenRoot.addView(card, FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM).apply {
            setMargins(dp(12), dp(60), dp(12), dp(82))
        })

        startIncomingOrderSound(orderId)
        resolveOrderAddressIfMissing(order, "pickup", "pickup_address", "pickup") { address ->
            if (incomingOrderId == orderId) pickupAddressLabel.text = address
        }
        resolveOrderAddressIfMissing(order, "destination", "dropoff_address", "dropoff") { address ->
            if (incomingOrderId == orderId) destinationAddressLabel.text = address
        }
        startIncomingOrderCountdown(orderId)
    }

    private fun selectedOrderAlertMelody(): String =
        prefs.getString("order_alert_melody", "Outer Bell")?.takeIf {
            it == "Outer Bell" || it == "Space Bell"
        } ?: "Outer Bell"

    private fun createOrderAlertRingtone(melodyName: String = selectedOrderAlertMelody()): Ringtone? {
        val manager = RingtoneManager(this)
        val wantedName = melodyName.trim().lowercase(java.util.Locale.ROOT)
        val types = intArrayOf(
            RingtoneManager.TYPE_ALARM,
            RingtoneManager.TYPE_NOTIFICATION,
            RingtoneManager.TYPE_RINGTONE
        )
        for (type in types) {
            manager.setType(type)
            val cursor = runCatching { manager.cursor }.getOrNull() ?: continue
            cursor.use {
                val titleColumn = it.getColumnIndex("title")
                while (it.moveToNext()) {
                    val title = if (titleColumn >= 0) it.getString(titleColumn).orEmpty().trim().lowercase(java.util.Locale.ROOT) else ""
                    if (title == wantedName) {
                        val position = it.position
                        val uri = runCatching { manager.getRingtoneUri(position) }.getOrNull() ?: continue
                        val ringtone = runCatching { RingtoneManager.getRingtone(this, uri) }.getOrNull() ?: continue
                        ringtone.audioAttributes = orderAlertAttributes
                        return ringtone
                    }
                }
            }
        }
        val notificationUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        val fallbackUri = notificationUri ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
        val uri = fallbackUri ?: return null
        return runCatching {
            RingtoneManager.getRingtone(this, uri)?.apply { audioAttributes = orderAlertAttributes }
        }.getOrNull()
    }

    private fun toggleOrderAlertMelody() {
        val nextMelody = if (selectedOrderAlertMelody() == "Outer Bell") "Space Bell" else "Outer Bell"
        prefs.edit().putString("order_alert_melody", nextMelody).apply()
        Toast.makeText(this, uiText("Мелодия следующего заказа: $nextMelody"), Toast.LENGTH_SHORT).show()
    }

    private fun startIncomingOrderSound(orderId: String) {
        if (!orderAlertEnabled || orderId.isBlank() || incomingOrderId != orderId || incomingOrderCard == null) return
        if (incomingOrderSoundJob?.isActive == true) return
        incomingOrderSoundJob = screenScope.launch {
            var ringtone: Ringtone? = null
            try {
                ringtone = createOrderAlertRingtone() ?: return@launch
                incomingOrderRingtone = ringtone
                while (isActive && orderAlertEnabled && incomingOrderId == orderId && incomingOrderCard != null) {
                    vibrateForNewOrder()
                    ringtone.play()
                    while (isActive && ringtone.isPlaying && orderAlertEnabled && incomingOrderId == orderId && incomingOrderCard != null) {
                        delay(100L)
                    }
                    if (!isActive || !orderAlertEnabled || incomingOrderId != orderId || incomingOrderCard == null) break
                    delay(1_500L)
                }
            } finally {
                runCatching { ringtone?.stop() }
                if (incomingOrderRingtone === ringtone) incomingOrderRingtone = null
                orderAlertVibrator.cancel()
                incomingOrderSoundJob = null
            }
        }
    }

    private fun vibrateForNewOrder() {
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                orderAlertVibrator.vibrate(VibrationEffect.createOneShot(130L, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                orderAlertVibrator.vibrate(130L)
            }
        }
    }

    private fun stopIncomingOrderSound() {
        incomingOrderSoundJob?.cancel()
        incomingOrderSoundJob = null
        incomingOrderRingtone?.let { runCatching { it.stop() } }
        incomingOrderRingtone = null
        runCatching { orderAlertVibrator.cancel() }
    }

    private fun toggleOrderAlertSound() {
        orderAlertEnabled = !orderAlertEnabled
        prefs.edit().putBoolean("order_alert_enabled", orderAlertEnabled).apply()
        updateOrderAlertToggle()
        if (!orderAlertEnabled) {
            stopIncomingOrderSound()
        }
    }

    private fun updateOrderAlertToggle() {
        orderAlertToggle?.apply {
            text = if (orderAlertEnabled) "🔊" else "🔇"
            alpha = if (orderAlertEnabled) 1f else 0.55f
            contentDescription = if (orderAlertEnabled) "Звук новых заказов включён" else "Звук новых заказов выключен"
        }
    }

    private fun isVipExclusiveOffer(order: JSONObject): Boolean {
        val until = order.optString("exclusive_until")
        return order.optString("exclusive_driver_id").isNotBlank() &&
            runCatching { java.time.Instant.parse(until).isAfter(java.time.Instant.now()) }.getOrDefault(false)
    }

    private fun startIncomingOrderCountdown(orderId: String) {
        incomingOrderCountdownJob?.cancel()
        incomingOrderCountdownJob = screenScope.launch {
            val current = incomingOrderPayload
            val vipSeconds = if (current != null && isVipExclusiveOffer(current)) {
                runCatching {
                    (java.time.Instant.parse(current.optString("exclusive_until")).epochSecond -
                        java.time.Instant.now().epochSecond).toInt().coerceIn(1, 10)
                }.getOrDefault(10)
            } else 15
            for (seconds in vipSeconds downTo 1) {
                if (incomingOrderId != orderId) return@launch
                incomingOrderTimerLabel?.text = if (vipSeconds <= 10 && current != null && isVipExclusiveOffer(current))
                    "VIP-предложение · $seconds сек." else "Принять за $seconds сек."
                delay(1000)
            }
            if (incomingOrderId == orderId) {
                // Popup timeout only hides the overlay; the free order stays in the nearby list.
                dismissIncomingOrder(false)
                refreshOrders(false)
            }
        }
    }

    private fun dismissIncomingOrder(markSkipped: Boolean) {
        stopIncomingOrderSound()
        val id = incomingOrderId
        if (markSkipped && id.isNotBlank()) skippedOrderIds.add(id)
        incomingOrderCountdownJob?.cancel()
        incomingOrderCountdownJob = null
        incomingOrderCard?.let { screenRoot.removeView(it) }
        incomingOrderCard = null
        incomingOrderTimerLabel = null
        incomingOrderPayload = null
        incomingOrderId = ""
    }

    private fun navigateToActiveOrder(order: JSONObject) {
        activeOrderRouteLineSuppressed = false
        isRoutePreview = false
        isGuidanceActive = true
        val status = order.optString("status")
        val isDropoff = status == "driverArriving" || status == "arrived" || status == "inProgress"
        val targetKey = if (isDropoff) "destination" else "pickup"
        val targetCoordinates = orderCoordinates(order, targetKey, if (isDropoff) "dropoff" else "pickup")
        if (targetCoordinates == null) {
            pendingOrderTarget = null
            Toast.makeText(this, if (isDropoff) "В заказе нет координат пункта Б" else "В заказе нет координат подачи А", Toast.LENGTH_LONG).show()
            return
        }
        val target = LatLng(targetCoordinates.first, targetCoordinates.second)
        activeNavigationTarget = target
        routeDestinationLabel = shortOrderAddress(order, targetKey, if (isDropoff) "dropoff_address" else "pickup_address")
            .takeIf { isUsableRouteAddress(it) }.orEmpty().ifBlank { "Определяем адрес…" }
        resolveRouteDestinationAddress(target)
        mapEngine.setDestination(target)
        // After confirming arrival at pickup, keep the destination marker but
        // hide the route until the driver starts the trip.
        if (status == "arrived") {
            mapEngine.clearRouteLine()
            selectedRoute = null
            availableRoutes = emptyList()
            activeOrderRouteLineSuppressed = true
            return
        }
        // Every order leg starts from the driver's latest GPS fix.
        // For a restored order without a fix, fall back to pickup only on the first leg.
        val start = lastGpsLocation?.let { LatLng(it.latitude, it.longitude) }
            ?: if (!isDropoff) null else orderCoordinates(order, "pickup", "pickup")?.let { LatLng(it.first, it.second) }
        if (start == null) {
            pendingOrderTarget = target
            // Start GPS acquisition immediately after accepting/restoring an order.
            // The first valid fix will consume pendingOrderTarget and build the route.
            startLocationUpdates()
            Toast.makeText(this, uiText("Ожидание GPS для построения маршрута"), Toast.LENGTH_SHORT).show()
            return
        }
        pendingOrderTarget = null
        screenScope.launch {
            try {
                val routes = withContext(Dispatchers.IO) { navigationManager.buildRoutes(start, target) }
                val route = routes.firstOrNull() ?: error("Маршрут не найден")
                availableRoutes = routes
                showRoute(route)
                startRouteGuidance()
            } catch (error: Exception) {
                Toast.makeText(this@MainActivity, error.message ?: "Не удалось построить маршрут заказа", Toast.LENGTH_LONG).show()
            }
        }
    }
    private fun updateActiveOrderAddresses(pickupAddress: String? = null, destinationAddress: String? = null) {
        if (pickupAddress != null) activeOrderPickupAddress = pickupAddress
        if (destinationAddress != null) activeOrderDestinationAddress = destinationAddress
        val pickup = activeOrderPickupAddress.takeIf { it.isNotBlank() }?.let { "А: $it" }
        val destination = activeOrderDestinationAddress.takeIf { it.isNotBlank() }?.let { "Б: $it" }
        activeOrderAddress = listOfNotNull(pickup, destination).joinToString(" · ")
    }

    private fun renderActiveOrder(order: JSONObject) {
        ordersContainer.removeAllViews()
        val pickup = order.optJSONObject("pickup") ?: JSONObject()
        val destination = order.optJSONObject("destination") ?: JSONObject()
        val status = order.optString("status")
        val pickupAddress = shortOrderAddress(order, "pickup", "pickup_address")
        val destinationAddress = shortOrderAddress(order, "destination", "dropoff_address")
        val price = order.optInt("price_kzt", 0)

        tripInProgress = status == "inProgress"
        if (status == "completed" || status == "cancelled") {
            isGuidanceActive = false
            isRoutePreview = false
        }
        updateTripChrome()
        activeOrderPanel.visibility = if (status == "completed" || status == "cancelled") View.GONE else View.VISIBLE

        activeOrderPhone = listOf("passenger_phone", "customer_phone", "phone").firstNotNullOfOrNull { key ->
            order.optString(key).takeIf { it.isNotBlank() && it != "null" }
        }.orEmpty()
        activeOrderChatButton?.text = uiText("Чат")
        unreadPassengerMessages = 0
        updateChatUnreadBadge()
        activeOrderStageIcon.text = if (status == "inProgress") "В" else "А"
        val destinationLeg = status == "driverArriving" || status == "arrived" || status == "inProgress"
        activeOrderStageTitle.text = if (destinationLeg) "Пункт назначения" else "Точка посадки"
        activeOrderStageAddress.text = if (destinationLeg) destinationAddress.ifBlank { "Адрес назначения не указан" } else pickupAddress.ifBlank { "Адрес подачи не указан" }
        updateActiveOrderAddresses(pickupAddress, destinationAddress)
        updateActiveOrderMetrics(lastGpsLocation)

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(8), dp(12), dp(8))
            background = panel(Color.rgb(246, 248, 251), 18)
        }
        card.addView(text("АКТИВНЫЙ ЗАКАЗ", 11f, muted, true))
        order.optString("passenger_name").takeIf { it.isNotBlank() && it != "null" }?.let {
            card.addView(text("Пассажир: $it", 13f, navy, true))
        }
        val pickupAddressLabel = text(pickupAddress.ifBlank { "Адрес подачи не указан" }, 13f, navy, true)
        val destinationAddressLabel = text("↓  ${destinationAddress.ifBlank { "Адрес назначения не указан" }}", 12f, ink, false)
        card.addView(pickupAddressLabel)
        card.addView(destinationAddressLabel)
        renderIntercityWaitBanner(order, status, card)
        renderSharedRideCard(order, status, card)
        if (price > 0) card.addView(text("$price ₸", 17f, navy, true))
        resolveOrderAddressIfMissing(order, "pickup", "pickup_address", "pickup") { address ->
            pickupAddressLabel.text = address
            if (order.optString("status") == "accepted") {
                updateActiveOrderAddresses(pickupAddress = address)
            }
        }
        resolveOrderAddressIfMissing(order, "destination", "dropoff_address", "dropoff") { address ->
            destinationAddressLabel.text = uiText("↓  $address")
            if (order.optString("status") == "driverArriving" || order.optString("status") == "arrived" || order.optString("status") == "inProgress") {
                updateActiveOrderAddresses(destinationAddress = address)
            }
        }
        val scrollCard = android.widget.ScrollView(this).apply {
            isFillViewport = false
            addView(card, android.widget.FrameLayout.LayoutParams(-1, -2))
        }
        ordersContainer.addView(scrollCard, LinearLayout.LayoutParams(-1, -2))

        val next = when (status) {
            "accepted" -> "arrived"
            "driverArriving" -> "arrived" // Backward compatibility for orders created by older driver builds.
            "arrived" -> "inProgress"
            "inProgress" -> "completed"
            else -> ""
        }
        if (next.isNotBlank()) {
            activeOrderAction.text = when (next) {
                "arrived" -> "На месте"
                "inProgress" -> "Поехали"
                else -> "Завершить"
            }
            activeOrderAction.tag = next
            activeOrderAction.isEnabled = true
            activeOrderAction.isClickable = true
            // The order action must execute on the first touch, not consume
            // the first tap only to acquire keyboard/touch focus.
            activeOrderAction.isFocusable = false
            activeOrderAction.isFocusableInTouchMode = false
            activeOrderAction.visibility = View.VISIBLE
            // Rebind the action whenever an order state is rendered. The "+" map
            // control has no relationship to this order-status action.
            activeOrderAction.setOnClickListener { performActiveOrderAction() }
            activeOrderPanel.isEnabled = true
            activeOrderPanel.isClickable = true
            activeOrderPanel.visibility = View.VISIBLE
            activeOrderPanel.bringToFront()
        }
        if (status == "completed") {
            ordersContainer.addView(text("ЗАКАЗ ЗАВЕРШЁН", 15f, Color.rgb(35, 145, 85), true))
            ordersContainer.addView(text("К оплате: $price ₸", 18f, navy, true))
        }
    }

    private fun confirmCancelOrder() {
        val orderId = currentOrderId
        if (orderId.isBlank()) return
        AlertDialog.Builder(this).setTitle(uiText("Отменить заказ?"))
            .setMessage(uiText("Подтвердите отмену заказа со стороны водителя."))
            .setNegativeButton(uiText("НЕТ"), null)
            .setPositiveButton(uiText("ДА, ОТМЕНИТЬ")) { _, _ ->
                screenScope.launch {
                    try {
                        val released = repository.cancelOrder(orderId)
                        if (released.optString("status") != "searching" ||
                            !released.isNull("driver_id")) {
                            throw IOException("Сервер не подтвердил возврат заказа в поиск")
                        }
                        if (currentOrderId == orderId) {
                            clearActiveOrderUi()
                            Toast.makeText(this@MainActivity, uiText("Заказ возвращён в поиск"), Toast.LENGTH_LONG).show()
                            if (online) refreshOrders(false)
                        }
                    } catch (error: Exception) {
                        Toast.makeText(this@MainActivity, error.message ?: "Не удалось отменить заказ", Toast.LENGTH_LONG).show()
                    }
                }
            }.show()
    }

    /**
     * Polls the exact assigned order, not just the driver's active-order list.
     * A missing row means the client deleted the order; transport errors are retried.
     */
    private suspend fun pollActiveOrderStatus(orderId: String) {
        try {
            val order = withContext(Dispatchers.IO) { repository.orderById(orderId) }
            if (currentOrderId != orderId) return
            if (order == null) {
                handlePassengerOrderCancellation(orderId)
                return
            }
            val status = order.optString("status").lowercase()
            if (status == "cancelled" || status == "canceled") {
                handlePassengerOrderCancellation(orderId)
            }
        } catch (_: Exception) {
            // Keep the active order on temporary network/auth errors; retry in 3 seconds.
        }
    }

    private fun handlePassengerOrderCancellation(orderId: String) {
        if (currentOrderId != orderId) return
        clearActiveOrderUi()
        orderAlertTone.startTone(ToneGenerator.TONE_PROP_BEEP2, 900)
        navigationVoice?.stop()
        navigationVoice?.speak("Пассажир отменил заказ")
        Toast.makeText(this, uiText("Пассажир отменил заказ"), Toast.LENGTH_LONG).show()
        if (!isFinishing && !isDestroyed) {
            AlertDialog.Builder(this)
                .setTitle(uiText("Заказ отменён"))
                .setMessage(uiText("Пассажир отменил заказ."))
                .setPositiveButton(uiText("ПОНЯТНО"), null)
                .show()
        }
        if (online) refreshOrders(false)
    }

    private fun clearActiveOrderUi() {
        activeOrderWaitTimerJob?.cancel()
        activeOrderWaitTimerJob = null
        activeOrderWaitLabel = null
        prefs.edit().remove("intercity_wait_started_$currentOrderId").apply()
        stopDriverLocationUpload()
        orderChatSession?.close()
        orderChatSession = null
        activeOrderAddress = ""
        activeOrderPickupAddress = ""
        activeOrderDestinationAddress = ""
        currentOrderId = ""
        activeOrderRouteLineSuppressed = false
        pendingOrderTarget = null
        tripInProgress = false
        activeSectionDialog?.dismiss()
        activeOrderPanel.visibility = View.GONE
        ordersContainer.removeAllViews()
        clearNavigationRoute()
        isGuidanceActive = false
        isRoutePreview = false
        updateTripChrome()
    }

    private fun acceptOrder(orderId: String, button: Button) {
        if (currentOrderId.isNotBlank()) return
        button.isEnabled = false
        stopIncomingOrderSound()
        incomingOrderCountdownJob?.cancel()
        screenScope.launch {
            try {
                val latestAvailable = repository.availableOrders(activeServices)
                    .let { rows -> (0 until rows.length()).mapNotNull { rows.optJSONObject(it) } }
                    .firstOrNull { it.optString("id") == orderId }
                if (latestAvailable == null || !isOrderAllowedBySearchSettings(latestAvailable)) {
                    if (incomingOrderId == orderId) dismissIncomingOrder(false)
                    throw IOException("Заказ больше не подходит под выбранные тарифы или режим поиска")
                }
                // Publish locally saved contact and vehicle details before
                // accepting: passenger contact RPC reads them from taxi_drivers.
                repository.syncLocalDriverProfile()
                val order = repository.acceptOrder(orderId)
                if (order.optString("status") != "accepted") {
                    throw IOException("Сервер не подтвердил принятие заказа: ${order.optString("status")}")
                }
                dismissIncomingOrder(false)
                currentOrderId = orderId
                startOrderChatSession(orderId)
                updateActiveOrderAddresses(
                    shortOrderAddress(order, "pickup", "pickup_address"),
                    shortOrderAddress(order, "destination", "dropoff_address")
                )
                startOrderPolling()
                startDriverLocationUpload(orderId)
                activeSectionDialog?.dismiss()
                renderActiveOrder(order)
                navigateToActiveOrder(order)
            } catch (error: Exception) {
                button.isEnabled = true
                if (incomingOrderId == orderId) startIncomingOrderCountdown(orderId)
                val detail = error.message.orEmpty()
                val alreadyTaken = detail.contains("already", ignoreCase = true) ||
                    detail.contains("taken", ignoreCase = true) ||
                    detail.contains("not available", ignoreCase = true) ||
                    detail.contains("не свобод", ignoreCase = true) ||
                    detail.contains("уже принят", ignoreCase = true) ||
                    detail.contains("driver_id", ignoreCase = true)
                if (alreadyTaken) {
                    if (incomingOrderId == orderId) dismissIncomingOrder(false)
                    Toast.makeText(this@MainActivity, uiText("Заказ уже принят другим водителем"), Toast.LENGTH_LONG).show()
                    refreshOrders(false)
                } else {
                    Toast.makeText(this@MainActivity, detail.ifBlank { "Не удалось принять заказ" }, Toast.LENGTH_LONG).show()
                }
            }
        }
    }

    private fun performActiveOrderAction() {
        val displayedNext = activeOrderAction.tag as? String
        if (displayedNext.isNullOrBlank()) {
            Toast.makeText(this, uiText("Статус заказа не загружен. Обновите заказ."), Toast.LENGTH_LONG).show()
            return
        }
        if (currentOrderId.isBlank()) {
            Toast.makeText(this, uiText("Активный заказ не найден"), Toast.LENGTH_LONG).show()
            return
        }
        if (!activeOrderAction.isEnabled) return
        activeOrderAction.isEnabled = false
        screenScope.launch {
            try {
                val orderId = currentOrderId
                // Read the authoritative server state immediately before the transition.
                // A stale screen tag can otherwise send a valid status for the wrong
                // current state and Supabase correctly rejects it with HTTP 403.
                val currentOrder = repository.orderById(orderId)
                    ?: throw IOException("Активный заказ не найден на сервере")
                val currentStatus = currentOrder.optString("status")
                val next = when (currentStatus) {
                    "accepted" -> "arrived"
                    "driverArriving" -> "arrived" // Backward compatibility for older active orders.
                    "arrived" -> "inProgress"
                    "inProgress" -> "completed"
                    else -> throw IOException("Сервер вернул неподдерживаемый статус заказа: $currentStatus")
                }

                if (next != displayedNext) {
                    // The order changed elsewhere (e.g. a delayed update). Refresh the
                    // action and route instead of sending a transition based on stale UI.
                    renderActiveOrder(currentOrder)
                    if (currentStatus == "accepted" || currentStatus == "driverArriving" || currentStatus == "arrived") {
                        navigateToActiveOrder(currentOrder)
                    }
                    Toast.makeText(this@MainActivity, uiText("Статус заказа обновлён. Нажмите новую кнопку."), Toast.LENGTH_LONG).show()
                    return@launch
                }

                val result = repository.updateOrderStatus(orderId, next)
                if (result.optString("status") != next) {
                    throw IOException("Сервер не подтвердил переход заказа в статус $next")
                }

                if (next == "completed") {
                    val amount = result.optInt("price_kzt", 0)
                    stopDriverLocationUpload()
                    orderChatSession?.close()
                    orderChatSession = null
                    prefs.edit().remove("intercity_wait_started_$orderId").apply()
                    activeOrderWaitTimerJob?.cancel()
                    activeOrderWaitTimerJob = null
                    activeOrderWaitLabel = null
                    currentOrderId = ""
                    pendingOrderTarget = null
                    tripInProgress = false
                    activeOrderPanel.visibility = View.GONE
                    ordersContainer.removeAllViews()
                    clearNavigationRoute()
                    refreshDriverBalance()
                    Toast.makeText(this@MainActivity, uiText("Заказ завершён. Начислено: $amount ₸"), Toast.LENGTH_LONG).show()
                    updateTripChrome()
                    if (online) refreshOrders(false)
                } else {
                    renderActiveOrder(result)
                    // "На месте" confirms arrival at A and switches navigation to B.
                    if (next == "arrived") navigateToActiveOrder(result)
                    else if (next == "inProgress") {
                        isGuidanceActive = true
                        followGps = true
                        updateTripChrome()
                        navigateToActiveOrder(result)
                    }
                }
            } catch (error: Exception) {
                activeOrderAction.isEnabled = true
                Toast.makeText(this@MainActivity, error.message ?: "Не удалось изменить статус заказа", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun addStatusButton(label: String, status: String) {
        val button = Button(this).apply {
            text = label
            textSize = 15f
            minHeight = dp(52)
            setTextColor(Color.WHITE)
            background = panel(Color.rgb(25, 105, 190), 16)
            setOnClickListener {
                isEnabled = false
                screenScope.launch {
                    try {
                        val result = repository.updateOrderStatus(currentOrderId, status)
                        if (status == "completed") {
                            val amount = result.optInt("price_kzt", 0)
                            stopDriverLocationUpload()
                            Toast.makeText(this@MainActivity, uiText("Заказ завершён. К оплате: ") + amount + " ₸", Toast.LENGTH_LONG).show()
                            currentOrderId = ""
                            pendingOrderTarget = null
                            tripInProgress = false
                            activeOrderPanel.visibility = View.GONE
                            clearNavigationRoute()
                            refreshOrders()
                        } else {
                            renderActiveOrder(result)
                            navigateToActiveOrder(result)
                        }
                    } catch (error: Exception) {
                        isEnabled = true
                        Toast.makeText(this@MainActivity, error.message ?: "Ошибка статуса", Toast.LENGTH_LONG).show()
                    }
                }
            }
        }
        ordersContainer.addView(button, LinearLayout.LayoutParams(-1, dp(48)).apply {
            topMargin = dp(7)
            bottomMargin = dp(4)
        })
    }

    private var currentOrderId: String = ""

    private suspend fun awaitFreshGpsFix(timeoutMs: Long = 18_000L): Location? {
        val deadline = android.os.SystemClock.elapsedRealtime() + timeoutMs
        while (android.os.SystemClock.elapsedRealtime() < deadline) {
            val fix = lastGpsLocation
            if (fix != null && fix.hasAccuracy() && fix.accuracy <= 35f &&
                System.currentTimeMillis() - fix.time in 0..30_000L) return fix
            delay(250)
        }
        return lastGpsLocation?.takeIf {
            it.hasAccuracy() && it.accuracy <= 35f &&
                System.currentTimeMillis() - it.time in 0..30_000L
        }
    }

    private fun restoreDriverSession() {
        screenScope.launch {
            try {
                repository.ensureAnonymousSession()
                screenScope.launch {
                    val remoteLayout = runCatching { repository.fetchDriverUiLayout() }.getOrNull()
                    if (remoteLayout != null && remoteLayout.length() > 0) {
                        prefs.edit().putString("driver_ui_layout_cache", remoteLayout.toString()).apply()
                        renderDriverTabs(remoteLayout)
                    }
                }
                val driverProfile = runCatching { repository.driverProfile() }.getOrElse { JSONObject() }
                ownerAllowedTariffs = linkedSetOf<String>().apply {
                    val values = driverProfile.optJSONArray("allowed_tariffs") ?: JSONArray()
                    for (i in 0 until values.length()) {
                        val key = values.optString(i)
                        add(if (key == "economy") "econom" else key)
                    }
                }
                approvedVehicleSignature = listOf(
                    driverProfile.optString("vehicle_make"),
                    driverProfile.optString("vehicle_color"),
                    driverProfile.optString("vehicle_plate"),
                    driverProfile.optInt("vehicle_year", 0).toString()
                ).joinToString("|")
                lastEligibilityRefreshAt = System.currentTimeMillis()
                val verification = repository.driverVerificationInfo()
                verificationStatus = verification.optString("verification_status", "draft")
                if (verificationStatus == "pending") {
                    Toast.makeText(this@MainActivity, uiText("Документы на проверке. Ожидайте одобрения администратора Bake Taxi."), Toast.LENGTH_LONG).show()
                } else if (verificationStatus != "approved") {
                    Toast.makeText(this@MainActivity, uiText("Для выхода на линию заполните автомобиль и отправьте три фото через раздел «Профиль»."), Toast.LENGTH_LONG).show()
                }
                refreshDriverBalance()
                // Restore an assigned trip even if Android killed the process while the
                // driver was offline or the online preference was not persisted.
                val activeOrder = repository.activeDriverOrder()
                if (activeOrder != null) {
                    currentOrderId = activeOrder.optString("id")
                    startOrderChatSession(currentOrderId)
                    updateActiveOrderAddresses(
                        shortOrderAddress(activeOrder, "pickup", "pickup_address"),
                        shortOrderAddress(activeOrder, "destination", "dropoff_address")
                    )
                    renderActiveOrder(activeOrder)
                    navigateToActiveOrder(activeOrder)
                    startOrderPolling()
                    startDriverLocationUpload(currentOrderId)
                }
                if (prefs.getBoolean("online", false) && verificationStatus != "approved") {
                    prefs.edit().putBoolean("online", false).apply()
                }
                if (prefs.getBoolean("online", false) && activeServices.isNotEmpty() && verificationStatus == "approved") {
                    online=true;updateTripChrome();startLocationUpdates()
                    val fix=awaitFreshGpsFix()
                    if(fix!=null){repository.setPresence(true,activeServices,fix);presenceSynced=true;startOrderPolling();refreshOrders(false);refreshDriverBalance()}
                    else Toast.makeText(this@MainActivity, uiText("На линии · ожидается точный GPS"),Toast.LENGTH_LONG).show()
                }
            } catch (error: Exception) {
                Toast.makeText(this@MainActivity, error.message ?: "Не удалось восстановить сессию", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun updatePresence(value: Boolean) {
        screenScope.launch {
            try {
                val fix = if (value) lastRoadSnappedLocation?.let { Location(it) } ?: lastGpsLocation?.let { Location(it) } else null
                repository.setPresence(value, activeServices, fix, activeTariffs)
            }
            catch (error: Exception) { Toast.makeText(this@MainActivity, error.message ?: "Ошибка тарифов", Toast.LENGTH_LONG).show() }
        }
    }

    private var uploadingOrderId: String = ""

    private fun startDriverLocationUpload(orderId: String) {
        if (orderId.isBlank() || uploadingOrderId == orderId) return
        uploadingOrderId = orderId
        lastDriverLocationSent = null
    }

    private fun stopDriverLocationUpload() {
        uploadingOrderId = ""
        lastDriverLocationSent = null
    }

    private fun startOrderPolling() {
        polling = true
    }

    /**
     * Keep order polling and active-trip coordinate uploads alive while the
     * foreground location service keeps the driver process running in background.
     * The single screenScope is cancelled only when this Activity is destroyed.
     */

    private fun checkDriverAppVersion() {
        screenScope.launch {
            val settings = runCatching { repository.publicAppSettings() }.getOrNull() ?: return@launch
            val minimum = settings.optString("driver_min_version", "1.0.0")
            val updateUrl = settings.optString("driver_update_url").takeIf { it.startsWith("https://") || it.startsWith("http://") }
            val force = settings.optBoolean("driver_force_update", false)
            val current = runCatching { packageManager.getPackageInfo(packageName, 0).versionName ?: "0.0.0" }.getOrDefault("0.0.0")
            if (compareAppVersions(current, minimum) >= 0) return@launch
            val builder = AlertDialog.Builder(this@MainActivity)
                .setTitle(uiText("Доступна новая версия Bake Taxi"))
                .setMessage(uiText("Установлена версия $current. Минимальная версия приложения: $minimum."))
                .setPositiveButton(uiText("Обновить сейчас")) { _, _ ->
                    if (updateUrl != null) runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(updateUrl))) }
                    else Toast.makeText(this@MainActivity, uiText("Ссылка обновления пока не настроена"), Toast.LENGTH_LONG).show()
                }
            if (!force) builder.setNegativeButton(uiText("Позже"), null)
            builder.create().also { dialog ->
                dialog.setCancelable(!force)
                dialog.setCanceledOnTouchOutside(!force)
                dialog.show()
            }
        }
    }

    private fun compareAppVersions(current: String, minimum: String): Int {
        fun parts(value: String): List<Int> = value.substringBefore("-").split(".").map { it.toIntOrNull() ?: 0 }
        val a = parts(current); val b = parts(minimum)
        for (index in 0 until maxOf(a.size, b.size)) {
            val difference = a.getOrElse(index) { 0 }.compareTo(b.getOrElse(index) { 0 })
            if (difference != 0) return difference
        }
        return 0
    }

    private fun refreshTrafficSegments() {
        screenScope.launch {
            val segments = try {
                repository.fetchTrafficSegments()
            } catch (error: Exception) {
                android.util.Log.e("BakeDriverTraffic", "Traffic segments fetch failed", error)
                return@launch
            }
            mapEngine.setTrafficSegments(segments)
        }
    }

    private fun publishTrafficFix(location: Location) {
        if (!online || !location.speed.isFinite() || location.speed * 3.6f < 12f) return
        val previous = lastTrafficFix
        if (previous == null) { lastTrafficFix = Location(location); return }
        if (System.currentTimeMillis() - previous.time < 10_000L || previous.distanceTo(location) < 25f) return
        lastTrafficFix = Location(location)
        screenScope.launch(Dispatchers.IO) {
            try {
                repository.updateTrafficSegment(previous.latitude, previous.longitude,
                    location.latitude, location.longitude, (location.speed * 3.6f).toDouble())
            } catch (error: Exception) {
                android.util.Log.e("BakeDriverTraffic", "Traffic telemetry upload failed", error)
            }
        }
    }

    private fun startLifecycleTasks() {
        screenScope.launch {
            refreshTrafficSegments()
            while (isActive) {
                delay(60_000L)
                refreshTrafficSegments()
            }
        }
        screenScope.launch {
            while (isActive) {
                delay(4_000L)
                if (!polling || !(online || currentOrderId.isNotBlank())) continue
                val activeId = currentOrderId
                if (activeId.isNotBlank()) {
                    pollActiveOrderStatus(activeId)
                } else if (online) {
                    refreshOrders(false)
                } else {
                    polling = false
                }
            }
        }
        screenScope.launch {
            while (isActive) {
                delay(9_000L)
                refreshIntercityFeed(true)
            }
        }
        screenScope.launch {
            while (isActive) {
                delay(5_000L)
                runCatching {
                    val info = repository.driverVerificationInfo()
                    val now = System.currentTimeMillis()
                    if (now - lastEligibilityRefreshAt >= 15_000L) {
                        val profile = repository.driverProfile()
                        val nextSignature = listOf(
                            profile.optString("vehicle_make"),
                            profile.optString("vehicle_color"),
                            profile.optString("vehicle_plate"),
                            profile.optInt("vehicle_year", 0).toString()
                        ).joinToString("|")
                        ownerAllowedTariffs = linkedSetOf<String>().apply {
                            val values = profile.optJSONArray("allowed_tariffs") ?: JSONArray()
                            for (i in 0 until values.length()) {
                                val key = values.optString(i)
                                add(if (key == "economy") "econom" else key)
                            }
                        }
                        if (approvedVehicleSignature.isNotBlank() &&
                            nextSignature != approvedVehicleSignature && online) {
                            online = false
                            presenceSynced = false
                            prefs.edit().putBoolean("online", false).apply()
                            updateTripChrome()
                            Toast.makeText(this@MainActivity, uiText("Данные автомобиля изменились. Повторно выйдите на линию после проверки."), Toast.LENGTH_LONG).show()
                        }
                        approvedVehicleSignature = nextSignature
                        lastEligibilityRefreshAt = now
                    }
                    val next = info.optString("verification_status", "draft")
                    val previous = verificationStatus
                    verificationStatus = next
                    if (next == "approved" && previous != "approved") {
                        Toast.makeText(this@MainActivity, uiText("Документы одобрены. Выход на линию разблокирован."), Toast.LENGTH_LONG).show()
                    } else if (next == "rejected" && previous != "rejected") {
                        Toast.makeText(this@MainActivity, uiText("Документы отклонены. Откройте профиль, исправьте фото и отправьте повторно."), Toast.LENGTH_LONG).show()
                        showDriverDocumentsDialog()
                    } else if (next != "approved" && online) {
                        online = false
                        presenceSynced = false
                        prefs.edit().putBoolean("online", false).apply()
                        updateTripChrome()
                        Toast.makeText(this@MainActivity, uiText("Допуск на линию приостановлен до проверки документов."), Toast.LENGTH_LONG).show()
                    }
                }
            }
        }
        screenScope.launch {
            while (isActive) {
                delay(3_000L)
                if (!online) continue
                val now = System.currentTimeMillis()
                val fix = lastRoadSnappedLocation?.let { Location(it) }
                    ?.takeIf { now - it.time in 0..12_000L }
                    ?: lastGpsLocation?.let { Location(it) }?.takeIf { now - it.time in 0..15_000L }
                    ?: continue
                try {
                    repository.setPresence(true, activeServices, fix, activeTariffs)
                    presenceSynced = true
                } catch (_: Exception) {
                    // Retry on the next three-second tick; do not interrupt navigation.
                }
            }
        }
        screenScope.launch {
            while (isActive) {
                delay(3_000L)
                val orderId = currentOrderId
                if (orderId.isBlank() || uploadingOrderId != orderId) continue
                val fix = lastRoadSnappedLocation?.let { Location(it) } ?: continue
                if (System.currentTimeMillis() - fix.time !in 0..15_000L) continue
                if (!fix.latitude.isFinite() || !fix.longitude.isFinite() ||
                    fix.latitude !in -90.0..90.0 || fix.longitude !in -180.0..180.0) continue
                val previous = lastDriverLocationSent
                if (previous != null && previous.distanceTo(fix) < 2f) continue
                val bearing = if (fix.hasBearing()) fix.bearing else previous?.bearing ?: 0f
                try {
                    withContext(Dispatchers.IO) {
                        repository.updateDriverLocation(orderId, fix.latitude, fix.longitude, bearing)
                    }
                    if (currentOrderId == orderId && uploadingOrderId == orderId) {
                        lastDriverLocationSent = Location(fix).apply { this.bearing = bearing }
                    }
                } catch (_: Exception) {
                    // Retry on the next 3-second tick, including while backgrounded.
                }
            }
        }
    }

    private fun showServicesDialog() {
        val keys = serviceLabels.keys.toList()
        val labels = keys.map { serviceLabels[it] ?: it }.toTypedArray()
        val checked = BooleanArray(keys.size) { activeTariffs.contains(keys[it]) }
        AlertDialog.Builder(this).setTitle(uiText("Услуги и тарифы"))
            .setMultiChoiceItems(labels, checked) { _, which, isChecked ->
                if (isChecked) activeTariffs.add(keys[which]) else activeTariffs.remove(keys[which])
            }
            .setPositiveButton(uiText("СОХРАНИТЬ")) { _, _ ->
                activeServices.clear()
                activeServices.addAll(activeTariffs.mapNotNull { legacyServiceByTariff[it] }.toSet())
                prefs.edit().putStringSet("active_tariffs", activeTariffs.toSet())
                    .putStringSet("services", activeServices.toSet()).apply()
                if (online) updatePresence(true)
            }
            .setNegativeButton(uiText("ОТМЕНА"), null)
            .show()
    }


    private fun hasSavedSearchPlace(key: String): Boolean =
        prefs.contains("search_${key}_lat") && prefs.contains("search_${key}_lon")

    private fun chooseSearchAddress(title: String, key: String, onSaved: () -> Unit) {
        val addressInput = EditText(this).apply {
            hint = "Введите улицу и номер дома"
            setSingleLine(true)
            setText(prefs.getString("search_${key}_address", ""))
            setSelection(text.length)
        }
        AlertDialog.Builder(this)
            .setTitle(title)
            .setView(addressInput)
            .setNegativeButton(uiText("ОТМЕНА"), null)
            .setPositiveButton(uiText("НАЙТИ")) { _, _ ->
                val query = addressInput.text.toString().trim()
                if (query.length < 2) {
                    Toast.makeText(this, uiText("Введите адрес"), Toast.LENGTH_SHORT).show()
                    return@setPositiveButton
                }
                screenScope.launch {
                    try {
                        val places = withContext(Dispatchers.IO) { navigationManager.search(query).take(8) }
                        if (places.isEmpty()) {
                            Toast.makeText(this@MainActivity, uiText("Адрес не найден"), Toast.LENGTH_LONG).show()
                            return@launch
                        }
                        AlertDialog.Builder(this@MainActivity)
                            .setTitle(uiText("Выберите адрес"))
                            .setItems(places.map { it.label }.toTypedArray()) { _, index ->
                                val place = places[index]
                                prefs.edit()
                                    .putString("search_${key}_address", place.label)
                                    .putString("search_${key}_lat", place.lat.toString())
                                    .putString("search_${key}_lon", place.lon.toString())
                                    .apply()
                                onSaved()
                                Toast.makeText(this@MainActivity, uiText("Адрес сохранён"), Toast.LENGTH_SHORT).show()
                            }
                            .setNegativeButton(uiText("ОТМЕНА"), null)
                            .show()
                    } catch (error: Exception) {
                        Toast.makeText(this@MainActivity, error.message ?: "Не удалось найти адрес", Toast.LENGTH_LONG).show()
                    }
                }
            }
            .show()
    }

    private fun showMyAreaRadiusPicker(onSelected: (Int) -> Unit) {
        val radii = intArrayOf(2, 3, 5)
        val labels = arrayOf("2 км", "3 км", "5 км")
        val current = prefs.getInt("search_my_area_radius_km", 3)
        AlertDialog.Builder(this)
            .setTitle(uiText("Радиус моего района"))
            .setSingleChoiceItems(labels, radii.indexOf(current).coerceAtLeast(0)) { dialog, which ->
                dialog.dismiss()
                onSelected(radii[which])
            }
            .setNegativeButton(uiText("ОТМЕНА"), null)
            .show()
    }

    private fun enabledSearchTariffs(): Set<String> {
        val defaults = setOf("econom","comfort","comfort_plus","minivan","sober_driver","moped_courier","delivery","freight","intercity","tow_truck","mobile_tire")
        return prefs.getStringSet("search_selected_tariffs", defaults)?.toSet() ?: emptySet()
    }

    private fun orderTariffKey(order: JSONObject): String {
        return when (order.optString("service")) {
            "cityTaxi" -> {
                val vehicleClass = order.optString("vehicle_class").trim().lowercase()
                    .replace(Regex("[^a-zа-я0-9+]+"), "")
                when {
                    vehicleClass.contains("трезв") || vehicleClass.contains("sober") -> "sober_driver"
                    vehicleClass.contains("мини") || vehicleClass.contains("minivan") -> "minivan"
                    vehicleClass.contains("comfortplus") || vehicleClass.contains("comfort+") ||
                        vehicleClass.contains("комфорт+") || vehicleClass.contains("business") ||
                        vehicleClass.contains("бизнес") -> "comfort_plus"
                    vehicleClass.contains("comfort") || vehicleClass.contains("комфорт") -> "comfort"
                    else -> "econom"
                }
            }
            "intercity" -> "intercity"
            "parcel" -> if (order.optString("vehicle_class").contains("Мопед", true)) "moped_courier" else "delivery"
            "freight" -> "freight"
            "towTruck" -> "tow_truck"
            "mobileTire" -> "mobile_tire"
            else -> ""
        }
    }

    private fun pointDistanceKm(first: Pair<Double, Double>, second: Pair<Double, Double>): Double {
        val result = FloatArray(1)
        Location.distanceBetween(first.first, first.second, second.first, second.second, result)
        return result[0].toDouble() / 1000.0
    }

    private fun savedSearchPoint(key: String): Pair<Double, Double>? {
        val lat = prefs.getString("search_${key}_lat", null)?.toDoubleOrNull() ?: return null
        val lon = prefs.getString("search_${key}_lon", null)?.toDoubleOrNull() ?: return null
        if (!lat.isFinite() || !lon.isFinite() || lat !in -90.0..90.0 || lon !in -180.0..180.0) return null
        return lat to lon
    }

    private fun isOrderAllowedBySearchSettings(order: JSONObject): Boolean {
        val service = order.optString("service")
        val tariffKey = orderTariffKey(order)
        if (tariffKey.isNotBlank() && tariffKey !in ownerAllowedTariffs) return false
        if (service == "intercity") return intercityOrderMatches(order)
        if (service !in activeServices) return false
        // City orders are shown only when the owner has approved this vehicle's tariff.
        if (service == "cityTaxi") return true
        val mode = prefs.getString("search_mode", "") ?: ""
        if (mode.isBlank()) return true
        val pickup = orderCoordinates(order, "pickup", "pickup") ?: return false
        val destination = orderCoordinates(order, "destination", "dropoff") ?: return false

        return when (mode) {
            "intercity" -> service == "intercity"
            "home" -> {
                val home = savedSearchPoint("home") ?: return false
                pointDistanceKm(destination, home) <= 3.0
            }
            "work" -> {
                val work = savedSearchPoint("work") ?: return false
                val fromPickup = pointDistanceKm(pickup, work)
                val fromDestination = pointDistanceKm(destination, work)
                fromDestination <= 3.0 && fromDestination + 0.05 < fromPickup
            }
            "my_area" -> {
                val driver = lastGpsLocation?.takeIf {
                    it.hasAccuracy() && it.accuracy <= 35f &&
                        System.currentTimeMillis() - it.time in 0..30_000L
                } ?: return false
                val center = driver.latitude to driver.longitude
                val radius = prefs.getInt("search_my_area_radius_km", 3).coerceIn(2, 5).toDouble()
                pointDistanceKm(pickup, center) <= radius && pointDistanceKm(destination, center) <= radius
            }
            else -> true
        }
    }

    private fun showSearchSettings() {
        val dialog = Dialog(this)
        val dialogRoot = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(246, 248, 251))
            setPadding(dp(16), dp(10), dp(16), dp(10))
        }

        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        header.addView(text("Настройки поиска", 21f, navy, true), LinearLayout.LayoutParams(0, dp(54), 1f))
        header.addView(Button(this).apply {
            text = uiText("✕")
            textSize = 20f
            isAllCaps = false
            setTextColor(navy)
            background = panel(Color.WHITE, 24)
            setOnClickListener { dialog.dismiss() }
        }, LinearLayout.LayoutParams(dp(46), dp(46)))
        dialogRoot.addView(header)

        val scroll = android.widget.ScrollView(this).apply {
            isFillViewport = false
            clipToPadding = false
            setPadding(0, 0, 0, dp(28))
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, dp(8), 0, dp(36))
        }
        scroll.addView(content)
        dialogRoot.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1f))

        fun section(title: String) {
            content.addView(text(title, 15f, navy, true).apply {
                setPadding(dp(2), dp(12), dp(2), dp(9))
            })
        }

        fun settingsCard(backgroundColor: Int = Color.WHITE): LinearLayout =
            LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(dp(8), dp(8), dp(8), dp(8))
                background = panel(backgroundColor, 15)
                elevation = dp(2).toFloat()
            }

        section("Режимы и «Мой район»")
        val modeKeys = listOf("home", "work", "my_area", "intercity")
        val modeLabels = listOf("Домой", "По делам", "Мой район", "Межгород")
        var selectedMode = prefs.getString("search_mode", "") ?: ""
        val modeButtons = mutableListOf<Button>()
        fun refreshModeButtons() {
            modeButtons.forEachIndexed { index, button ->
                val active = modeKeys[index] == selectedMode
                button.setTextColor(if (active) navy else ink)
                button.background = panel(if (active) gold else Color.WHITE, 14)
            }
        }
        fun saveMode(mode: String) {
            selectedMode = mode
            prefs.edit().putString("search_mode", mode).apply()
            refreshModeButtons()
            refreshOrders(false)
        }
        for (rowIndex in 0..1) {
            val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            for (column in 0..1) {
                val index = rowIndex * 2 + column
                val button = Button(this).apply {
                    text = modeLabels[index]
                    isAllCaps = false
                    textSize = 13f
                    minHeight = dp(54)
                    setOnClickListener {
                        val key = modeKeys[index]
                        if (selectedMode == key) {
                            saveMode("")
                        } else {
                            when (key) {
                                "home" -> {
                                    if (hasSavedSearchPlace("home")) saveMode("home")
                                    else chooseSearchAddress("Домашний адрес", "home") { saveMode("home") }
                                }
                                "work" -> chooseSearchAddress("Адрес назначения по делам", "work") { saveMode("work") }
                                "my_area" -> showMyAreaRadiusPicker { radius ->
                                    prefs.edit().putInt("search_my_area_radius_km", radius).apply()
                                    saveMode("my_area")
                                }
                                "intercity" -> saveMode("intercity")
                            }
                        }
                    }
                }
                modeButtons.add(button)
                row.addView(button, LinearLayout.LayoutParams(0, dp(58), 1f).apply {
                    if (column == 0) rightMargin = dp(7)
                })
            }
            content.addView(row, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(7) })
        }
        refreshModeButtons()

        val homeAddressButton = Button(this).apply {
            text = uiText("Изменить адрес: ") + (prefs.getString("search_home_address", null) ?: "Домашний адрес не задан")
            isAllCaps = false
            textSize = 12f
            maxLines = 2
            ellipsize = android.text.TextUtils.TruncateAt.END
            setOnClickListener {
                chooseSearchAddress("Домашний адрес", "home") { saveMode("home") }
            }
        }
        content.addView(homeAddressButton, LinearLayout.LayoutParams(-1, dp(64)).apply { bottomMargin = dp(5) })

        section("Тарифы и опции")
        val tariffKeys = serviceLabels.keys.toList()
        val tariffLabels = tariffKeys.map { serviceLabels[it] ?: it }
        val defaultTariffs = tariffKeys.toSet()
        val selectedTariffs = (prefs.getStringSet("search_selected_tariffs", defaultTariffs) ?: emptySet()).toMutableSet()
        val tariffButtons = mutableListOf<Button>()
        fun refreshTariffButtons() {
            tariffButtons.forEachIndexed { index, button ->
                val active = tariffKeys[index] in selectedTariffs
                button.setTextColor(if (active) navy else ink)
                button.background = panel(if (active) gold else Color.WHITE, 15)
            }
        }
        for (rowIndex in 0..5) {
            val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
            for (column in 0..1) {
                val index = rowIndex * 2 + column
                if (index >= tariffKeys.size) continue
                val button = Button(this).apply {
                    text = tariffLabels[index]
                    isAllCaps = false
                    textSize = 12f
                    minHeight = dp(88)
                    setPadding(dp(7), dp(7), dp(7), dp(7))
                    gravity = Gravity.CENTER
                    maxLines = 3
                    setOnClickListener {
                        val key = tariffKeys[index]
                        if (!selectedTariffs.add(key)) selectedTariffs.remove(key)
                        prefs.edit().putStringSet("search_selected_tariffs", selectedTariffs.toSet()).apply()
                        refreshTariffButtons()
                        refreshOrders(false)
                    }
                }
                tariffButtons.add(button)
                row.addView(button, LinearLayout.LayoutParams(0, dp(92), 1f).apply {
                    if (column == 0) rightMargin = dp(7)
                })
            }
            content.addView(row, LinearLayout.LayoutParams(-1, -2).apply { bottomMargin = dp(7) })
        }
        refreshTariffButtons()

        section("Навигатор по умолчанию")
        val navigatorSpinner = Spinner(this).apply {
            adapter = ArrayAdapter(
                this@MainActivity,
                android.R.layout.simple_spinner_dropdown_item,
                listOf("Встроенный BAKE Taxi", "Яндекс Навигатор", "2ГИС")
            )
            background = panel(Color.WHITE, 13)
            setPadding(dp(10), 0, dp(10), 0)
        }
        val navigatorKeys = listOf("bake", "yandex", "2gis")
        navigatorSpinner.setSelection(navigatorKeys.indexOf(navigator).coerceAtLeast(0))
        navigatorSpinner.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
            override fun onNothingSelected(parent: AdapterView<*>?) = Unit
            override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) {
                val selected = navigatorKeys[position]
                if (navigator != selected) {
                    navigator = selected
                    prefs.edit().putString("driver_default_navigator", navigator).apply()
                }
            }
        }
        content.addView(navigatorSpinner, LinearLayout.LayoutParams(-1, dp(52)))

        section("Улучшить геопозицию")
        val statusRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val gpsCard = settingsCard()
        val gpsIcon = text("◎", 20f, Color.rgb(30, 160, 85), true)
        val gpsStatus = text("Проверка GPS…", 12f, muted, true).apply { maxLines = 2; gravity = Gravity.CENTER }
        gpsCard.addView(gpsIcon)
        gpsCard.addView(text("GPS / геопозиция", 12f, navy, true).apply {
            gravity = Gravity.CENTER
            setPadding(0, dp(4), 0, dp(3))
        })
        gpsCard.addView(gpsStatus)
        val serverCard = settingsCard()
        val serverIcon = text(")))", 17f, muted, true)
        val serverStatus = text("Проверка сервера…", 12f, muted, true).apply { maxLines = 2; gravity = Gravity.CENTER }
        serverCard.addView(serverIcon)
        serverCard.addView(text("Связь с сервером", 12f, navy, true).apply {
            gravity = Gravity.CENTER
            setPadding(0, dp(4), 0, dp(3))
        })
        serverCard.addView(serverStatus)
        statusRow.addView(gpsCard, LinearLayout.LayoutParams(0, dp(112), 1f).apply { rightMargin = dp(7) })
        statusRow.addView(serverCard, LinearLayout.LayoutParams(0, dp(112), 1f))
        content.addView(statusRow)

        val gpsEnabled = runCatching {
            locationManager?.isProviderEnabled(LocationManager.GPS_PROVIDER) == true
        }.getOrDefault(false)
        val gpsFix = lastGpsLocation?.takeIf {
            System.currentTimeMillis() - it.time <= 30_000L && it.hasAccuracy() && it.accuracy <= 35f
        }
        when {
            gpsFix != null -> {
                gpsIcon.setTextColor(Color.rgb(30, 160, 85))
                gpsStatus.text = uiText("Активен · точность ${gpsFix.accuracy.toInt()} м")
                gpsStatus.setTextColor(Color.rgb(30, 145, 75))
            }
            gpsEnabled -> {
                gpsIcon.setTextColor(Color.rgb(220, 160, 25))
                gpsStatus.text = uiText("Поиск спутников")
                gpsStatus.setTextColor(Color.rgb(175, 125, 20))
            }
            else -> {
                gpsIcon.setTextColor(Color.rgb(205, 65, 65))
                gpsStatus.text = uiText("GPS выключен")
                gpsStatus.setTextColor(Color.rgb(185, 55, 55))
            }
        }

        screenScope.launch {
            try {
                kotlinx.coroutines.withContext(Dispatchers.IO) { repository.driverBalance() }
                serverIcon.setTextColor(Color.rgb(30, 160, 85))
                serverStatus.text = uiText("Сервер доступен")
                serverStatus.setTextColor(Color.rgb(30, 145, 75))
            } catch (_: Exception) {
                serverIcon.setTextColor(Color.rgb(205, 65, 65))
                serverStatus.text = uiText("Нет связи")
                serverStatus.setTextColor(Color.rgb(185, 55, 55))
            }
        }

        dialog.setContentView(dialogRoot)
        dialog.window?.let { window ->
            window.setBackgroundDrawableResource(android.R.color.transparent)
            window.setLayout(-1, -1)
            window.addFlags(android.view.WindowManager.LayoutParams.FLAG_DIM_BEHIND)
            window.setDimAmount(0.45f)
            WindowCompat.setDecorFitsSystemWindows(window, false)
            window.statusBarColor = Color.TRANSPARENT
            window.navigationBarColor = Color.TRANSPARENT
            ViewCompat.setOnApplyWindowInsetsListener(dialogRoot) { view, insets ->
                val bars = insets.getInsets(
                    WindowInsetsCompat.Type.statusBars() or WindowInsetsCompat.Type.navigationBars()
                )
                view.setPadding(dp(16), bars.top + dp(10), dp(16), bars.bottom + dp(10))
                insets
            }
        }
        dialog.show()
        dialog.window?.setLayout(-1, -1)
        ViewCompat.requestApplyInsets(dialogRoot)
    }

    private fun showDriverSettings() {
        val dialog = android.app.Dialog(this)
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(18), dp(18), dp(18), dp(14))
            background = panel(Color.WHITE, 22)
        }

        content.addView(text("КАБИНЕТ ВОДИТЕЛЯ", 11f, muted, true))
        content.addView(text("Настройки и управление", 21f, navy, true).apply {
            setPadding(0, dp(4), 0, dp(4))
        })
        content.addView(text(
            if (online) "●  Вы на линии" else "○  Не на линии",
            13f, if (online) Color.rgb(35, 145, 85) else muted, true
        ).apply { setPadding(0, 0, 0, dp(14)) })

        fun addSection(title: String) {
            content.addView(text(title, 11f, muted, true).apply {
                setPadding(dp(2), dp(12), 0, dp(6))
            })
        }

        fun addRow(title: String, subtitle: String, onClick: () -> Unit) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(13), dp(11), dp(13), dp(11))
                background = panel(Color.rgb(245, 247, 250), 14)
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    dialog.dismiss()
                    onClick()
                }
            }
            row.addView(text(title, 15f, navy, true))
            row.addView(text(subtitle, 12f, muted, false).apply {
                setPadding(0, dp(3), 0, 0)
            })
            val params = LinearLayout.LayoutParams(-1, -2)
            params.bottomMargin = dp(7)
            content.addView(row, params)
        }

        addSection("УПРАВЛЕНИЕ")
        addRow("Профиль водителя", "Статус, GPS и данные учётной записи") { showProfile() }
        addRow("Услуги и тарифы", "Выбор доступных типов заказов") { showServicesDialog() }
        addRow("Навигатор", "Текущий: " + when (navigator) {
            "2gis" -> "2ГИС"
            "yandex" -> "Яндекс Навигатор"
            "google" -> "Google Карты"
            else -> "BAKE Навигатор"
        }) { showNavigatorPicker() }

        addSection("НАВИГАЦИЯ")
        addRow("Язык голосовых подсказок", if (navigationLanguage == "kk") "Қазақша" else "Русский") {
            chooseNavigationLanguage(Button(this))
        }
        addRow("Сбросить маршрут", "Очистить текущую цель и маршрут") {
            clearNavigationRoute()
        }

        val close = Button(this).apply {
            text = uiText("ЗАКРЫТЬ")
            setTextColor(navy)
            setBackgroundColor(Color.rgb(238, 241, 245))
            setOnClickListener { dialog.dismiss() }
        }
        content.addView(close, LinearLayout.LayoutParams(-1, dp(46)))

        val scroll = android.widget.ScrollView(this).apply {
            isFillViewport = true
            setPadding(dp(8), dp(8), dp(8), dp(8))
            addView(content)
        }
        dialog.setContentView(scroll)
        dialog.show()
        dialog.window?.setBackgroundDrawableResource(android.R.color.transparent)
        dialog.window?.setLayout(
            (resources.displayMetrics.widthPixels * 0.94f).toInt(),
            (resources.displayMetrics.heightPixels * 0.82f).toInt()
        )
    }

    private fun showNavigatorPicker() {
        val keys = listOf("bake", "2gis", "yandex", "google")
        val labels = arrayOf("BAKE Навигатор (встроенный)", "2ГИС", "Яндекс Навигатор", "Google Карты")
        AlertDialog.Builder(this).setTitle(uiText("Навигатор по умолчанию"))
            .setSingleChoiceItems(labels, keys.indexOf(navigator).coerceAtLeast(0)) { dialog, which ->
                navigator = keys[which]
                prefs.edit().putString("driver_default_navigator", navigator).apply()
                dialog.dismiss()
                Toast.makeText(this, uiText("Навигатор сохранён"), Toast.LENGTH_SHORT).show()
            }.setNegativeButton(uiText("Отмена"), null).show()
    }

    private fun openDriverDocumentPicker(key: String, label: String) {
        documentPickerFromDialog = documentsDialog?.isShowing == true
        selectedDocumentSlot = key
        AlertDialog.Builder(this)
            .setTitle(label)
            .setItems(arrayOf("Сфотографировать камерой", "Выбрать готовое фото")) { _, choice ->
                if (choice == 0) {
                    try {
                        val folder = File(cacheDir, "driver-docs").apply { mkdirs() }
                        val photo = File(folder, UUID.randomUUID().toString() + ".jpg")
                        pendingDocumentPhotoUri = FileProvider.getUriForFile(
                            this, packageName + ".fileprovider", photo
                        )
                        val camera = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
                            putExtra(MediaStore.EXTRA_OUTPUT, pendingDocumentPhotoUri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                        }
                        startActivityForResult(camera, 740)
                    } catch (error: Exception) {
                        Toast.makeText(this, error.message ?: "Камера недоступна", Toast.LENGTH_LONG).show()
                    }
                } else {
                    val picker = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "image/*"
                    }
                    startActivityForResult(picker, 740)
                }
            }
            .setNegativeButton(uiText("Отмена"), null)
            .show()
    }

    private fun driverDocumentStatusText(status: String, reason: String = ""): String = when (status) {
        "approved" -> "Фотографии одобрены. Выход на линию разрешён."
        "pending" -> "Три фотографии отправлены. Ожидается проверка владельца."
        "rejected" -> "Фотографии отклонены. Загрузите исправленные фото и отправьте повторно." +
            if (reason.isNotBlank()) "\nПричина: $reason" else ""
        else -> "Добавьте удостоверение, техпаспорт и фото автомобиля с госномером."
    }

    private fun updateVehicleApplicationDocumentControls() {
        for ((key, label) in documentSlots) {
            vehicleApplicationDocumentButtons[key]?.text =
                (if (key in vehicleApplicationPhotoSlots) "✓ " else "＋ ") + label
        }
    }

    private fun updateProfileDocumentControls() {
        for ((key, label) in documentSlots) {
            val hasPhoto = !documentPaths[key].isNullOrBlank() ||
                !prefs.getString("driver_doc_" + key, null).isNullOrBlank()
            profileDocumentButtons[key]?.text = (if (hasPhoto) "✓ " else "＋ ") + uiText(label)
        }
        profileDocumentSubmitButton?.isEnabled = documentSlots.keys.all { key ->
            !documentPaths[key].isNullOrBlank() ||
                !prefs.getString("driver_doc_" + key, null).isNullOrBlank()
        } && (verificationStatus == "draft" || verificationStatus == "rejected" ||
            (verificationStatus == "pending" && !profileDocumentsSubmittedOnServer))
    }

    private fun submitDriverDocumentsFromProfile() {
        val payload = JSONObject()
        for (key in documentSlots.keys) {
            val path = documentPaths[key] ?: prefs.getString("driver_doc_" + key, null)
            if (path.isNullOrBlank()) {
                Toast.makeText(this, uiText("Загрузите все три фотографии."), Toast.LENGTH_LONG).show()
                return
            }
            payload.put(key, path)
        }
        profileDocumentSubmitButton?.isEnabled = false
        screenScope.launch {
            try {
                repository.submitDriverDocuments(payload)
                verificationStatus = "pending"
                profileDocumentsSubmittedOnServer = true
                profileDocumentStatus?.text = driverDocumentStatusText("pending")
                updateProfileDocumentControls()
                Toast.makeText(this@MainActivity, uiText("Три фотографии отправлены на проверку."), Toast.LENGTH_LONG).show()
            } catch (error: Exception) {
                updateProfileDocumentControls()
                Toast.makeText(this@MainActivity, error.message ?: "Не удалось отправить документы", Toast.LENGTH_LONG).show()
            }
        }
    }

    private fun showDriverDocumentsDialog() {
        if (isFinishing || documentsDialog?.isShowing == true) return
        screenScope.launch {
            val info = runCatching { repository.driverVerificationInfo() }.getOrElse { JSONObject() }
            documentPaths.clear()
            if (pendingVehicleApplicationDraft != null) {
                for (key in documentSlots.keys) prefs.edit().remove("driver_doc_" + key).apply()
            } else {
                for (key in documentSlots.keys) {
                    val serverPath = info.optString(key).takeIf { it.isNotBlank() && it != "null" }
                    val localPath = prefs.getString("driver_doc_" + key, null)
                    (serverPath ?: localPath)?.let { documentPaths[key] = it }
                }
            }
            val content = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(18), dp(8), dp(18), dp(8))
            }
            content.addView(TextView(this@MainActivity).apply {
                text = uiText("Сфотографируйте документ целиком. Поместите его внутрь рамки, избегайте теней и бликов. Фото проверяется на резкость и освещение.")
                textSize = 13f
                setTextColor(muted)
            })
            content.addView(TextView(this@MainActivity).apply {
                text = uiText("┌──────────────────────────┐\n│     ДОКУМЕНТ В РАМКЕ     │\n└──────────────────────────┘")
                gravity = Gravity.CENTER
                textSize = 14f
                setTextColor(navy)
                setPadding(0, dp(10), 0, dp(10))
            })
            val buttons = linkedMapOf<String,Button>()
            for ((key, label) in documentSlots) {
                val button = Button(this@MainActivity).apply {
                    isAllCaps = false
                    setOnClickListener { openDriverDocumentPicker(key, label) }
                }
                buttons[key] = button
                content.addView(button)
            }
            fun updateButtons() {
                for ((key, label) in documentSlots) {
                    buttons[key]?.text = (if (documentPaths[key].isNullOrBlank()) "＋ " else "✓ ") + label
                }
            }
            updateButtons()
            val status = info.optString("verification_status", verificationStatus)
            val rejectionReason = info.optString("rejection_reason")
            val isVehicleApplication = pendingVehicleApplicationDraft != null
            val submittedOnServer = documentSlots.keys.all { key ->
                info.optString(key).let { it.isNotBlank() && it != "null" }
            }
            if (isVehicleApplication) {
                content.addView(TextView(this@MainActivity).apply {
                    text = uiText("Документы относятся к новому автомобилю. Действующая машина не заменится до решения владельца.")
                    textSize = 14f
                    setTextColor(Color.rgb(20, 95, 145))
                    setPadding(0, dp(10), 0, dp(4))
                })
            } else if (status == "rejected" && rejectionReason.isNotBlank()) {
                content.addView(TextView(this@MainActivity).apply {
                    text = uiText("Причина отклонения: ") + rejectionReason
                    textSize = 13f
                    setTextColor(Color.rgb(180, 35, 35))
                    setPadding(0, dp(8), 0, dp(8))
                })
            }
            if (status == "pending" && submittedOnServer) {
                content.addView(TextView(this@MainActivity).apply {
                    text = uiText("Документы на проверке. Ожидайте одобрения администратора Bake Taxi.")
                    textSize = 14f
                    setTextColor(Color.rgb(20, 125, 70))
                    setPadding(0, dp(10), 0, dp(4))
                })
            } else if (status == "approved") {
                content.addView(TextView(this@MainActivity).apply {
                    text = uiText("Документы одобрены. Выход на линию разрешён.")
                    textSize = 14f
                    setTextColor(Color.rgb(20, 125, 70))
                    setPadding(0, dp(10), 0, dp(4))
                })
            }
            val dialog = AlertDialog.Builder(this@MainActivity)
                .setTitle(if (isVehicleApplication) "Документы нового автомобиля" else "Документы водителя")
                .setView(content)
                .setNegativeButton(uiText("Закрыть"), null)
                .setPositiveButton(uiText("Отправить на проверку"), null)
                .create()
            documentsDialog = dialog
            dialog.setOnShowListener {
                val submit = dialog.getButton(AlertDialog.BUTTON_POSITIVE)
                val allPhotosReady = documentSlots.keys.all { !documentPaths[it].isNullOrBlank() }
                val canSubmit = isVehicleApplication || status == "draft" || status == "rejected" || (status == "pending" && !submittedOnServer)
                submit.isEnabled = allPhotosReady && canSubmit
                submit.setOnClickListener {
                    if (!documentSlots.keys.all { !documentPaths[it].isNullOrBlank() }) {
                        Toast.makeText(this@MainActivity, uiText("Загрузите все три фотографии."), Toast.LENGTH_LONG).show()
                        return@setOnClickListener
                    }
                    val payload = JSONObject()
                    for (key in documentSlots.keys) payload.put(key, documentPaths[key])
                    screenScope.launch {
                        try {
                            val draft = pendingVehicleApplicationDraft
                            if (draft != null) {
                                repository.submitVehicleApplication(
                                    draft.optString("vehicle_make"),
                                    draft.optString("vehicle_color"),
                                    draft.optString("vehicle_plate"),
                                    draft.optInt("vehicle_year"),
                                    draft.optString("vehicle_category"),
                                    payload
                                )
                                pendingVehicleApplicationDraft = null
                                online = false
                                presenceSynced = false
                                prefs.edit().putBoolean("online", false).apply()
                                updateTripChrome()
                                dialog.dismiss()
                                documentsDialog = null
                                Toast.makeText(this@MainActivity, uiText("Заявка на автомобиль отправлена владельцу. Активная машина сохранена до одобрения."), Toast.LENGTH_LONG).show()
                            } else {
                                repository.submitDriverDocuments(payload)
                                verificationStatus = "pending"
                                dialog.dismiss()
                                documentsDialog = null
                                Toast.makeText(this@MainActivity, uiText("Документы на проверке. Ожидайте одобрения администратора Bake Taxi."), Toast.LENGTH_LONG).show()
                            }
                        } catch (error: Exception) {
                            Toast.makeText(this@MainActivity, error.message ?: "Не удалось отправить документы", Toast.LENGTH_LONG).show()
                        }
                    }
                }
            }
            dialog.show()
        }
    }

    private fun showDriverLegalDocument(title: String, url: String) {
        val dialog = Dialog(this)
        val shell = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(dp(12), dp(10), dp(12), dp(10)); background = panel(Color.WHITE, 20) }
        val header = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL; gravity = Gravity.CENTER_VERTICAL }
        header.addView(text(title, 17f, navy, true), LinearLayout.LayoutParams(0, dp(48), 1f))
        val webView = WebView(this).apply {
            settings.javaScriptEnabled = false
            settings.domStorageEnabled = false
            webViewClient = WebViewClient()
            loadUrl(url)
        }
        header.addView(Button(this).apply { text = uiText("✕"); isAllCaps = false; setOnClickListener { dialog.dismiss() } }, LinearLayout.LayoutParams(dp(46), dp(44)))
        shell.addView(header)
        shell.addView(webView, LinearLayout.LayoutParams(-1, 0, 1f))
        shell.addView(Button(this).apply { text = uiText("НАЗАД"); isAllCaps = false; setOnClickListener { if (webView.canGoBack()) webView.goBack() else dialog.dismiss() } }, LinearLayout.LayoutParams(-1, dp(44)).apply { topMargin = dp(8) })
        dialog.setContentView(shell)
        dialog.setOnDismissListener { webView.stopLoading(); webView.destroy() }
        dialog.show()
        dialog.window?.setBackgroundDrawableResource(android.R.color.transparent)
        dialog.window?.setLayout((resources.displayMetrics.widthPixels * .94f).toInt(), (resources.displayMetrics.heightPixels * .86f).toInt())
    }

    private fun showProfile() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(12), dp(20), dp(8))
        }
        root.addView(text("BAKE TAXI", 21f, navy, true))
        root.addView(Button(this).apply {
            text = "${uiText("Язык интерфейса")}: ${if (uiLanguage == "kk") "Қазақша" else "Русский"}"
            isAllCaps = false
            setOnClickListener { chooseInterfaceLanguage() }
        })
        root.addView(text("Профиль водителя", 14f, muted, false).apply {
            setPadding(0, dp(3), 0, dp(14))
        })
        fun section(title: String, value: String) {
            root.addView(text(title, 12f, muted, true).apply { setPadding(0, dp(9), 0, dp(2)) })
            root.addView(text(value, 15f, ink, false))
        }
        section("СТАТУС", if (online) "На линии" else "Не на линии")
        section("GPS", lastGpsLocation?.let { "Получен · точность %.0f м".format(it.accuracy) } ?: "Ожидание координат")
        section("УСЛУГИ И ТАРИФЫ", activeServices.mapNotNull { serviceLabels[it]?.let(::uiText) }.ifEmpty { listOf("Не выбраны") }.joinToString(", "))
        section("НАВИГАТОР", when (navigator) {
            "2gis" -> "2ГИС"
            "yandex" -> "Яндекс Навигатор"
            "google" -> "Google Карты"
            else -> "BAKE Навигатор"
        })
        section("ФОТОКОНТРОЛЬ И ДОПУСК", when (verificationStatus) {
            "approved" -> "Фотографии одобрены"
            "pending" -> "Фотографии отправлены / ожидают проверки"
            "rejected" -> "Отклонено · требуется повторная подача"
            else -> "Загрузите три обязательные фотографии"
        })
        for ((key, label) in documentSlots) {
            val hasPhoto = !prefs.getString("driver_doc_" + key, null).isNullOrBlank()
            root.addView(Button(this).apply {
                text = (if (hasPhoto) "✓ " else "＋ ") + label
                isAllCaps = false
                setOnClickListener { openDriverDocumentPicker(key, label) }
            })
        }
        root.addView(Button(this).apply {
            text = uiText("ОТПРАВИТЬ 3 ФОТО НА ПРОВЕРКУ")
            isAllCaps = false
            setOnClickListener { showDriverDocumentsDialog() }
        })
        section("ID УЧЁТНОЙ ЗАПИСИ", repository.userId ?: "Подключение к Supabase ещё не выполнено")
        val scroll = android.widget.ScrollView(this).apply { addView(root) }
        AlertDialog.Builder(this).setTitle(uiText("Профиль"))
            .setView(scroll)
            .setNeutralButton(uiText("УСЛУГИ")) { _, _ -> showServicesDialog() }
            .setPositiveButton(uiText("НАВИГАТОР")) { _, _ -> showNavigatorPicker() }
            .setNegativeButton(uiText("ЗАКРЫТЬ"), null)
            .show()
    }
    private fun editDriverProfile() {
        screenScope.launch {
            val profile = try {
                repository.driverProfile()
            } catch (_: Exception) {
                repository.localDriverProfile()
            }
            vehicleApplicationPhotoSlots.clear()
            vehicleApplicationDocumentButtons.clear()
            fun field(hintText: String, value: String): EditText = EditText(this@MainActivity).apply {
                hint = hintText
                setSingleLine(true)
                setText(value)
                textSize = 15f
            }
            fun value(key: String): String {
                val raw = profile.opt(key)
                return if (raw == null || raw == JSONObject.NULL || raw.toString() == "null") "" else raw.toString()
            }
            val name = field("Имя водителя", value("driver_name"))
            val phone = field("Номер телефона (+7...)", value("driver_phone"))
            val make = field("Марка и модель автомобиля", value("vehicle_make"))
            val color = field("Цвет автомобиля", value("vehicle_color"))
            val plate = field("Госномер автомобиля", value("vehicle_plate"))
            val year = field("Год выпуска (например, 2018)", value("vehicle_year").takeUnless { it == "0" } ?: "").apply {
                inputType = android.text.InputType.TYPE_CLASS_NUMBER
                filters = arrayOf(android.text.InputFilter.LengthFilter(4))
            }
            val categories = listOf("Легковой автомобиль", "Минивэн", "Грузовой автомобиль", "Мопед / мотокурьер", "Эвакуатор")
            val categoryCodes = listOf("passenger", "minivan", "cargo", "moped", "tow_truck")
            val category = Spinner(this@MainActivity).apply {
                adapter = ArrayAdapter(this@MainActivity, android.R.layout.simple_spinner_dropdown_item, categories)
                setSelection(categoryCodes.indexOf(value("vehicle_category")).takeIf { it >= 0 } ?: 0)
            }
            val content = LinearLayout(this@MainActivity).apply {
                orientation = LinearLayout.VERTICAL
                setPadding(dp(18), dp(8), dp(18), dp(4))
                addView(name); addView(phone)
                addView(TextView(this@MainActivity).apply {
                    text = uiText("Данные нового автомобиля")
                    textSize = 13f
                    setTextColor(muted)
                    setPadding(0, dp(12), 0, dp(2))
                })
                addView(make); addView(color); addView(plate); addView(year)
                addView(TextView(this@MainActivity).apply {
                    text = uiText("Категория автомобиля")
                    textSize = 12f
                    setTextColor(muted)
                })
                addView(category)
                addView(TextView(this@MainActivity).apply {
                    text = uiText("Фотографии нового автомобиля")
                    textSize = 13f
                    setTextColor(muted)
                    setPadding(0, dp(14), 0, dp(4))
                })
                addView(TextView(this@MainActivity).apply {
                    text = uiText("Загрузите все три фото прямо здесь. Старый автомобиль останется активным до одобрения владельца.")
                    textSize = 12f
                    setTextColor(muted)
                })
                for ((key, label) in documentSlots) {
                    val photoButton = Button(this@MainActivity).apply {
                        isAllCaps = false
                        setOnClickListener { openDriverDocumentPicker(key, label) }
                    }
                    vehicleApplicationDocumentButtons[key] = photoButton
                    addView(photoButton)
                }
                updateVehicleApplicationDocumentControls()
            }
            val dialog = AlertDialog.Builder(this@MainActivity)
                .setTitle(uiText("Профиль и автомобиль"))
                .setMessage(uiText("Изменение автомобиля отправляется владельцу на одобрение. До решения активная машина не заменяется."))
                .setView(android.widget.ScrollView(this@MainActivity).apply { addView(content) })
                .setNegativeButton(uiText("ОТМЕНА"), null)
                .setPositiveButton(uiText("СОХРАНИТЬ И ПЕРЕДАТЬ НА ПРОВЕРКУ"), null)
                .create()
            dialog.setOnShowListener {
                dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener {
                    val profileName = name.text.toString()
                    val profilePhone = phone.text.toString()
                    val newMake = make.text.toString().trim()
                    val newColor = color.text.toString().trim()
                    val newPlate = plate.text.toString().trim()
                    val yearText = year.text.toString().trim()
                    val newYear = yearText.toIntOrNull()
                    val newCategory = categoryCodes.getOrElse(category.selectedItemPosition) { "passenger" }
                    val changedVehicle = newMake != value("vehicle_make") ||
                        newColor != value("vehicle_color") ||
                        newPlate != value("vehicle_plate") ||
                        yearText != value("vehicle_year").takeUnless { it == "0" }.orEmpty() ||
                        newCategory != value("vehicle_category").ifBlank { "passenger" }
                    if (changedVehicle && (newMake.isBlank() || newColor.isBlank() || newPlate.isBlank() ||
                        yearText.length != 4 || newYear == null || newYear !in 1900..2100)) {
                        Toast.makeText(this@MainActivity, uiText("Укажите марку, цвет, госномер и год из четырёх цифр (1900–2100)."), Toast.LENGTH_LONG).show()
                        return@setOnClickListener
                    }
                    if (changedVehicle && !documentSlots.keys.all { it in vehicleApplicationPhotoSlots && !documentPaths[it].isNullOrBlank() }) {
                        Toast.makeText(this@MainActivity, uiText("Загрузите в этой форме все три фотографии нового автомобиля."), Toast.LENGTH_LONG).show()
                        return@setOnClickListener
                    }
                    val oldMake = value("vehicle_make")
                    val oldColor = value("vehicle_color")
                    val oldPlate = value("vehicle_plate")
                    repository.saveLocalDriverProfile(profileName, profilePhone, oldMake, oldColor, oldPlate)
                    screenScope.launch {
                        try {
                            repository.saveDriverProfile(profileName, profilePhone, oldMake, oldColor, oldPlate)
                            if (changedVehicle) {
                                val payload = JSONObject()
                                for (key in documentSlots.keys) payload.put(key, documentPaths[key])
                                repository.submitVehicleApplication(newMake, newColor, newPlate, newYear!!, newCategory, payload)
                                online = false
                                presenceSynced = false
                                prefs.edit().putBoolean("online", false).apply()
                                updateTripChrome()
                                dialog.dismiss()
                                Toast.makeText(this@MainActivity, uiText("Заявка с тремя фото отправлена владельцу. Старый автомобиль останется активным до одобрения."), Toast.LENGTH_LONG).show()
                            } else {
                                dialog.dismiss()
                                Toast.makeText(this@MainActivity, uiText("Данные профиля сохранены."), Toast.LENGTH_SHORT).show()
                            }
                        } catch (error: Exception) {
                            Toast.makeText(this@MainActivity, uiText("Не удалось сохранить: ") + (error.message ?: "Supabase"), Toast.LENGTH_LONG).show()
                        }
                    }
                }
            }
            dialog.show()
        }
    }

    private fun startOrderChatSession(orderId: String) {
        if (orderId.isBlank() || orderChatSession?.orderId == orderId) return
        orderChatSession?.close()
        orderChatSession = NativeOrderChatSession(
            this,
            repository,
            orderId,
            onPassengerMessage = { message ->
                if (message.optString("sender_id") != repository.userId) {
                    val session = orderChatSession
                    if (session?.isDialogOpen != true) {
                        unreadPassengerMessages++
                        updateChatUnreadBadge()
                        passengerMessageTone.startTone(ToneGenerator.TONE_PROP_BEEP2, 180)
                        showPassengerMessageBanner(message.optString("body"))
                    }
                }
            },
            onOpened = {
                unreadPassengerMessages = 0
                updateChatUnreadBadge()
            }
        ).also { it.start() }
    }

    private fun updateChatUnreadBadge() {
        val count = unreadPassengerMessages
        chatUnreadBadge?.apply {
            text = if (count > 9) "9+" else count.toString()
            visibility = if (count > 0) View.VISIBLE else View.GONE
        }
    }

    private fun showPassengerMessageBanner(rawBody: String) {
        val body = rawBody.trim().ifBlank { "Новое сообщение" }.take(150)
        passengerMessageBannerJob?.cancel()
        val banner = passengerMessageBanner ?: TextView(this).also { view ->
            view.apply {
                textSize = 15f
                setTextColor(Color.WHITE)
                gravity = Gravity.CENTER_VERTICAL
                maxLines = 2
                ellipsize = android.text.TextUtils.TruncateAt.END
                setPadding(dp(16), dp(12), dp(16), dp(12))
                background = GradientDrawable().apply {
                    cornerRadius = dp(14).toFloat()
                    setColor(Color.rgb(22, 91, 160))
                    setStroke(dp(1), Color.WHITE)
                }
                elevation = dp(24).toFloat()
                isClickable = true
                isFocusable = true
                setOnClickListener {
                    passengerMessageBannerJob?.cancel()
                    passengerMessageBanner?.visibility = View.GONE
                    orderChatSession?.show()
                }
            }
            passengerMessageBanner = view
            screenRoot.addView(view, FrameLayout.LayoutParams(-1, dp(64), Gravity.TOP).apply {
                setMargins(dp(12), statusBarInsetPixels + dp(56), dp(12), 0)
            })
        }
        banner.text = uiText("Пассажир: $body")
        banner.visibility = View.VISIBLE
        banner.bringToFront()
        passengerMessageBannerJob = screenScope.launch {
            delay(5_000L)
            banner.visibility = View.GONE
        }
    }

    private fun orderPaymentLabel(order: JSONObject): String = when (
        order.optString("payment_method").ifBlank { order.optString("payment_type") }
    ) {
        "cash", "Наличные" -> "Наличные"
        "card", "Карта" -> "Карта"
        "transfer", "Перевод" -> "Перевод"
        else -> "Не указан"
    }

    private fun serviceLabel(service: String) = uiText(when (service) {
        "cityTaxi" -> "Городское такси"
        "intercity" -> "Межгород"
        "parcel" -> "Доставка"
        "freight" -> "Грузовой"
        "towTruck" -> "Эвакуатор"
        "mobileTire" -> "Шиномонтаж"
        else -> service
    })

    private fun action(label: String, callback: () -> Unit): TextView =
        text(label, 24f, navy, true).apply {
            gravity = Gravity.CENTER
            minWidth = dp(38)
            minHeight = dp(42)
            setOnClickListener { callback() }
        }

    private fun text(value: String, size: Float, color: Int, bold: Boolean) =
        TextView(this).apply {
            text = uiText(value)
            textSize = size
            setTextColor(color)
            if (bold) setTypeface(typeface, Typeface.BOLD)
        }

    private fun panel(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = dp(radius).toFloat()
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    private fun hasLocationPermission() =
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
        ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun requestLocationPermission() {
        if (!hasLocationPermission()) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
                permissionCode
            )
        } else startLocationUpdates()
    }

    private fun startLocationUpdates() {
        if (online || isGuidanceActive || currentOrderId.isNotBlank()) {
            syncDriverForegroundService()
            return
        }
        if (locationUpdatesStarted) return
        try {
            val manager = locationManager ?: return
            if (ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED &&
                ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) return
            // Use satellite GPS only; NETWORK_PROVIDER can report 50-200 m offsets.
            if (!manager.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                gpsLabel.text = uiText("Ожидание спутников GPS")
                return
            }
            manager.requestLocationUpdates(LocationManager.GPS_PROVIDER, 500L, 0f, this)
            manager.getLastKnownLocation(LocationManager.GPS_PROVIDER)?.let { cached ->
                if (cached.hasAccuracy() && cached.accuracy <= 35f &&
                    System.currentTimeMillis() - cached.time <= 30_000L) onLocationChanged(cached)
            }
            locationUpdatesStarted = true
        } catch (_: SecurityException) {
            gpsLabel.text = uiText("Нет разрешения на GPS")
        }
    }

    override fun onLocationChanged(location: Location) {
        // Reject weak, stale and out-of-order fixes instead of moving the driver marker
        // to a coarse network position.
        if (!location.hasAccuracy() || location.accuracy > 35f) return
        if (System.currentTimeMillis() - location.time > 30_000L) return
        val previous = lastGpsLocation
        if (previous != null && location.elapsedRealtimeNanos <= previous.elapsedRealtimeNanos) return
        val manualWarnings = synchronized(manualRoadWarningPoints) { manualRoadWarningPoints.toList() }
        roadWarnings.check(location, manualWarnings)?.let { showRoadWarning(it) }
        lastGpsLocation = Location(location)
        publishTrafficFix(location)
        if (online && !presenceSynced) {
            presenceSynced = true
            screenScope.launch {
                try { repository.setPresence(true, activeServices, activeTariffs = activeTariffs); startOrderPolling(); refreshOrders(false) }
                catch (_: Exception) { presenceSynced = false }
            }
        }
        updateSpeedLimit(location)
        updateNavigationGuidance(location)
        suppressActiveOrderRouteNearTarget(location)
        if (isGuidanceActive && currentOrderId.isBlank()) {
            val destination = activeNavigationTarget
            if (destination != null) {
                val finish = Location("route-finish").apply {
                    latitude = destination.latitude
                    longitude = destination.longitude
                }
                if (location.distanceTo(finish) <= 30f) {
                    clearNavigationRoute()
                    Toast.makeText(this, uiText("Вы прибыли в пункт назначения"), Toast.LENGTH_LONG).show()
                }
            }
        }
        // Marker coordinates are committed only after Valhalla correlation.
        // At a standstill, ignore GPS jitter under 6 metres and preserve heading.
        val markerAnchor = markerFilterAnchor
        val markerMovement = markerAnchor?.distanceTo(location) ?: Float.MAX_VALUE
        val shouldUpdateMarker = location.speed >= 1.1f || markerAnchor == null || markerMovement >= 6f
        if (shouldUpdateMarker) {
            markerFilterAnchor = Location(location)
            requestValhallaRoadSnap(location)
        }
        if (isGuidanceActive || currentOrderId.isNotBlank() || (online && followGps)) {
            mapEngine.updateCourseUp(location, followGps, lastRoadSnappedLocation?.takeIf { System.currentTimeMillis() - it.time <= 2_000L }?.let { LatLng(it.latitude, it.longitude) })
        }
        if (!activeOrderRouteLineSuppressed &&
            !(location.speed < 0.833f && markerMovement < 2f)) {
            checkOffRouteAndReroute(location)
        }
        pendingOrderTarget?.let { target ->
            pendingOrderTarget = null
            screenScope.launch {
                try {
                    val routes = withContext(Dispatchers.IO) { navigationManager.buildRoutes(LatLng(location.latitude, location.longitude), target) }
                    val route = routes.firstOrNull() ?: error("Маршрут не найден")
                    availableRoutes = routes
                    showRoute(route)
                    startRouteGuidance()
                } catch (error: Exception) {
                    Toast.makeText(this@MainActivity, error.message ?: "Не удалось построить маршрут к заказу", Toast.LENGTH_LONG).show()
                }
            }
        }
        if (!hasCenteredOnGps && followGps) {
            if (online || isGuidanceActive || currentOrderId.isNotBlank()) {
                mapEngine.updateCourseUp(location, true, lastRoadSnappedLocation?.takeIf { System.currentTimeMillis() - it.time <= 2_000L }?.let { LatLng(it.latitude, it.longitude) })
            } else {
                mapEngine.centerOnGps(LatLng(location.latitude, location.longitude))
            }
            hasCenteredOnGps = true
        }
    }

    private fun setupRoadWarningLayers() {
        map?.getStyle { style ->
            if (style.getSource("city-warning-cameras") == null) style.addSource(GeoJsonSource("city-warning-cameras"))
            if (style.getSource("city-warning-signals") == null) style.addSource(GeoJsonSource("city-warning-signals"))
            if (style.getSource("city-warning-crossings") == null) style.addSource(GeoJsonSource("city-warning-crossings"))
            if (style.getSource("city-warning-speeds") == null) style.addSource(GeoJsonSource("city-warning-speeds"))
            if (style.getLayer("city-warning-camera-circles") == null) style.addLayer(CircleLayer("city-warning-camera-circles", "city-warning-cameras").withProperties(
                circleColor(Color.rgb(205, 0, 0)), circleRadius(10f), circleStrokeColor(Color.WHITE), circleStrokeWidth(2.5f)))
            if (style.getLayer("city-warning-camera-labels") == null) style.addLayer(SymbolLayer("city-warning-camera-labels", "city-warning-cameras").withProperties(
                textField(Expression.get("label")), textSize(10f), textColor(Color.WHITE), textHaloColor(Color.rgb(120, 0, 0)),
                textHaloWidth(2f), textOffset(arrayOf(0f, 1.4f)), textAllowOverlap(true), textIgnorePlacement(true)))
            if (style.getLayer("city-warning-signal-circles") == null) style.addLayer(CircleLayer("city-warning-signal-circles", "city-warning-signals").withProperties(
                circleColor(Color.rgb(210, 35, 35)), circleRadius(8f), circleStrokeColor(Color.WHITE), circleStrokeWidth(2.5f)))
            if (style.getLayer("city-warning-signal-labels") == null) style.addLayer(SymbolLayer("city-warning-signal-labels", "city-warning-signals").withProperties(
                textField("🚦"), textSize(17f), textColor(Color.WHITE), textHaloColor(Color.WHITE), textHaloWidth(1f),
                textAllowOverlap(true), textIgnorePlacement(true)))
            if (style.getLayer("city-warning-crossing-circles") == null) style.addLayer(CircleLayer("city-warning-crossing-circles", "city-warning-crossings").withProperties(
                circleColor(Color.rgb(255, 143, 0)), circleRadius(9f), circleStrokeColor(Color.WHITE), circleStrokeWidth(2f)))
            if (style.getLayer("city-warning-crossing-labels") == null) style.addLayer(SymbolLayer("city-warning-crossing-labels", "city-warning-crossings").withProperties(
                textField("🚸"), textSize(17f), textColor(Color.WHITE), textHaloColor(Color.WHITE), textHaloWidth(1f),
                textAllowOverlap(true), textIgnorePlacement(true)))
            if (style.getLayer("city-warning-speed-circles") == null) style.addLayer(CircleLayer("city-warning-speed-circles", "city-warning-speeds").withProperties(
                circleColor(Color.WHITE), circleRadius(12f), circleStrokeColor(Color.rgb(205, 0, 0)), circleStrokeWidth(3f)))
            if (style.getLayer("city-warning-speed-labels") == null) style.addLayer(SymbolLayer("city-warning-speed-labels", "city-warning-speeds").withProperties(
                textField(Expression.get("label")), textSize(12f), textColor(Color.rgb(160, 0, 0)), textHaloColor(Color.WHITE),
                textHaloWidth(1f), textAllowOverlap(true), textIgnorePlacement(true)))
            renderRoadWarningPoints(roadWarnings.cachedPoints())
        }
    }

    private var roadWarningRenderJob: Job? = null

    private fun renderRoadWarningPoints(points: List<RoadWarningPoint>) {
        // Merge locally placed driver markers with downloaded OSM warning points.
        val visiblePoints = (points + synchronized(manualRoadWarningPoints) { manualRoadWarningPoints.toList() })
            .distinctBy { it.id }
        // Build GeoJSON away from the UI thread; only update MapLibre sources on Main.
        roadWarningRenderJob?.cancel()
        roadWarningRenderJob = screenScope.launch(Dispatchers.Default) {
            val renderPoints = visiblePoints
            fun features(type: RoadWarningType) = FeatureCollection.fromFeatures(
                renderPoints.asSequence().filter { it.type == type }.map { point ->
                    Feature.fromGeometry(Point.fromLngLat(point.longitude, point.latitude)).apply {
                        addStringProperty("label", point.label)
                    }
                }.toList()
            )
            val cameras = features(RoadWarningType.CAMERA)
            val signals = features(RoadWarningType.TRAFFIC_SIGNAL)
            val crossings = features(RoadWarningType.CROSSING)
            val speeds = FeatureCollection.fromFeatures(
                renderPoints.asSequence().filter {
                    it.type == RoadWarningType.SPEED_40 || it.type == RoadWarningType.SPEED_50 || it.type == RoadWarningType.SPEED_60
                }.map { point ->
                    Feature.fromGeometry(Point.fromLngLat(point.longitude, point.latitude)).apply {
                        addStringProperty("label", point.label)
                    }
                }.toList()
            )
            withContext(Dispatchers.Main) {
                map?.getStyle { style ->
                    style.getSourceAs<GeoJsonSource>("city-warning-cameras")?.setGeoJson(cameras)
                    style.getSourceAs<GeoJsonSource>("city-warning-signals")?.setGeoJson(signals)
                    style.getSourceAs<GeoJsonSource>("city-warning-crossings")?.setGeoJson(crossings)
                    style.getSourceAs<GeoJsonSource>("city-warning-speeds")?.setGeoJson(speeds)
                }
            }
        }
    }

    private fun loadRoadWarningData() {
        // Local legacy submissions may have been pending; never display them as approved.
        synchronized(manualRoadWarningPoints) { manualRoadWarningPoints.clear() }
        renderRoadWarningPoints(roadWarnings.cachedPoints())
        screenScope.launch {
            try {
                val approved = repository.fetchApprovedMapPoints()
                val serverPoints = buildList {
                    for (i in 0 until approved.length()) {
                        val row = approved.optJSONObject(i) ?: continue
                        val type = when (row.optString("category")) {
                            "speed_camera", "sergek_camera", "camera" -> RoadWarningType.CAMERA
                            "speed_limit_40", "speed_40" -> RoadWarningType.SPEED_40
                            "speed_limit_50", "speed_50" -> RoadWarningType.SPEED_50
                            "speed_limit_60", "speed_60" -> RoadWarningType.SPEED_60
                            "traffic_light", "traffic_signal" -> RoadWarningType.TRAFFIC_SIGNAL
                            "crosswalk", "pedestrian_crossing", "crossing", "speed_bump",
                            "police", "road_works", "no_turn" -> RoadWarningType.CROSSING
                            else -> null
                        } ?: continue
                        add(RoadWarningPoint(
                            "server:" + row.optString("id"),
                            row.optDouble("latitude"),
                            row.optDouble("longitude"),
                            type,
                            row.optString("title").ifBlank { type.name }
                        ))
                    }
                }
                synchronized(manualRoadWarningPoints) {
                    manualRoadWarningPoints.clear()
                    manualRoadWarningPoints.addAll(serverPoints)
                }
                renderRoadWarningPoints(roadWarnings.cachedPoints())
                warningDataStatus?.text = uiText("Одобренных меток: ${serverPoints.size}")
            } catch (error: Exception) {
                android.util.Log.w("BAKE_ROAD_WARNINGS", "Approved map points unavailable", error)
            }
            roadWarnings.loadOnce { points, source ->
                renderRoadWarningPoints(points)
                warningDataStatus?.text = uiText("Точек: ${points.size} · $source")
                android.util.Log.i("BAKE_ROAD_WARNINGS", "UI received ${points.size} points from $source")
            }
        }
    }

    private fun loadManualRoadWarningPoints() {
        val raw = prefs.getString("manual_road_warnings", null) ?: return
        runCatching {
            val array = JSONArray(raw)
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                val type = runCatching { RoadWarningType.valueOf(item.optString("type")) }.getOrNull() ?: continue
                manualRoadWarningPoints.add(RoadWarningPoint(
                    item.optString("id"), item.optDouble("lat"), item.optDouble("lon"), type,
                    item.optString("label")
                ))
            }
        }
    }

    private fun saveManualRoadWarningPoints() {
        val array = JSONArray()
        synchronized(manualRoadWarningPoints) {
            manualRoadWarningPoints.forEach { point ->
                array.put(JSONObject().put("id", point.id).put("lat", point.latitude)
                    .put("lon", point.longitude).put("type", point.type.name).put("label", point.label))
            }
        }
        prefs.edit().putString("manual_road_warnings", array.toString()).apply()
    }

    private fun showManualWarningTypePicker(point: LatLng) {
        val labels = arrayOf("Камера", "Знак 40", "Знак 50", "Знак 60", "Светофор", "Пешеходный переход")
        val types = arrayOf(RoadWarningType.CAMERA, RoadWarningType.SPEED_40, RoadWarningType.SPEED_50,
            RoadWarningType.SPEED_60, RoadWarningType.TRAFFIC_SIGNAL, RoadWarningType.CROSSING)
        AlertDialog.Builder(this).setTitle(uiText("Добавить точку")).setItems(labels) { _, which ->
            val type = types[which]
            val label = when (type) {
                RoadWarningType.CAMERA -> "КАМЕРА"
                RoadWarningType.SPEED_40 -> "40"
                RoadWarningType.SPEED_50 -> "50"
                RoadWarningType.SPEED_60 -> "60"
                RoadWarningType.TRAFFIC_SIGNAL -> "СВЕТОФОР"
                RoadWarningType.CROSSING -> "ПЕРЕХОД"
            }
            screenScope.launch {
                try {
                    repository.submitDriverMapPoint(type.name.lowercase(), label, point.latitude, point.longitude)
                    Toast.makeText(this@MainActivity, uiText("Отправлено на модерацию"), Toast.LENGTH_LONG).show()
                } catch (error: Exception) {
                    Toast.makeText(this@MainActivity, uiText("Не удалось отправить: ${error.message}"), Toast.LENGTH_LONG).show()
                }
            }
        }.setNegativeButton(uiText("Отмена"), null).show()
    }

    private fun showManualWarningPointList() {
        val snapshot = synchronized(manualRoadWarningPoints) { manualRoadWarningPoints.toList() }
        if (snapshot.isEmpty()) {
            Toast.makeText(this, uiText("Ручных точек пока нет"), Toast.LENGTH_SHORT).show()
            return
        }
        val labels = snapshot.map { "${it.label} · %.5f, %.5f".format(it.latitude, it.longitude) }.toTypedArray()
        AlertDialog.Builder(this).setTitle(uiText("Удалить ручную точку")).setItems(labels) { _, which ->
            synchronized(manualRoadWarningPoints) { manualRoadWarningPoints.removeAll { it.id == snapshot[which].id } }
            saveManualRoadWarningPoints()
            renderRoadWarningPoints(roadWarnings.cachedPoints())
        }.setNegativeButton(uiText("Закрыть"), null).show()
    }

    private fun updateActiveOrderMetrics(location: Location?) {
        val route = selectedRoute ?: return
        if (currentOrderId.isBlank()) return
        val remainingDistance = if (route.steps.isNotEmpty()) {
            route.steps.drop(activeStepIndex.coerceIn(0, route.steps.size)).sumOf { it.distanceMeters }.coerceAtLeast(0.0)
        } else route.distanceMeters.coerceAtLeast(0.0)
        val remainingSeconds = if (route.steps.isNotEmpty() && route.distanceMeters > 0.0) {
            route.durationSeconds * (remainingDistance / route.distanceMeters).coerceIn(0.0, 1.0)
        } else route.durationSeconds.coerceAtLeast(0.0)
        activeOrderTimeValue.text = uiText("${kotlin.math.ceil(remainingSeconds / 60.0).toInt().coerceAtLeast(0)} мин")
        activeOrderDistanceValue.text = if (remainingDistance >= 1000.0) "${"%.1f".format(remainingDistance / 1000.0)} км" else "${remainingDistance.toInt()} м"
        activeOrderArrivalValue.text = java.text.SimpleDateFormat("HH:mm", java.util.Locale.getDefault())
            .format(java.util.Date(System.currentTimeMillis() + (remainingSeconds * 1000).toLong()))
    }

    private fun showWholeRoute() {
        val points = selectedRoute?.points ?: return
        if (points.size < 2) return
        val bounds = org.maplibre.android.geometry.LatLngBounds.Builder()
        points.forEach { bounds.include(LatLng(it.latitude(), it.longitude())) }
        followGps = false
        mapEngine.setManualCameraMode()
        map?.animateCamera(org.maplibre.android.camera.CameraUpdateFactory.newLatLngBounds(bounds.build(), dp(90)), 650)
        scheduleCameraFollowReturn()
    }

    private fun showRoadWarning(event: RoadWarningEvent) {
        val (icon, phrase, title) = when (event.type) {
            RoadWarningType.CAMERA -> Triple("📷", "Впереди камера", "ВПЕРЕДИ КАМЕРА")
            RoadWarningType.TRAFFIC_SIGNAL -> Triple("🚦", "Впереди светофор", "СВЕТОФОР")
            RoadWarningType.SPEED_40 -> Triple("40", "Ограничение скорости сорок", "ОГРАНИЧЕНИЕ СКОРОСТИ 40")
            RoadWarningType.SPEED_50 -> Triple("50", "Ограничение скорости пятьдесят", "ОГРАНИЧЕНИЕ СКОРОСТИ 50")
            RoadWarningType.SPEED_60 -> Triple("60", "Ограничение скорости шестьдесят", "ОГРАНИЧЕНИЕ СКОРОСТИ 60")
            RoadWarningType.CROSSING -> Triple("🚸", "Пешеходный переход", "ПЕШЕХОДНЫЙ ПЕРЕХОД")
        }
        navigationVoice?.speak(phrase)
        warningBannerJob?.cancel()
        warningBanner?.let { banner ->
            banner.removeAllViews()
            banner.addView(text(icon, 25f, Color.WHITE, true).apply { gravity = Gravity.CENTER }, LinearLayout.LayoutParams(dp(48), -1))
            banner.addView(text(title, 17f, Color.WHITE, true).apply { gravity = Gravity.CENTER_VERTICAL; maxLines = 2 }, LinearLayout.LayoutParams(0, -1, 1f))
            banner.visibility = View.VISIBLE
            banner.bringToFront()
        }
        warningBannerJob = screenScope.launch {
            delay(5_000L)
            warningBanner?.visibility = View.GONE
        }
        android.util.Log.i("BAKE_ROAD_WARNINGS", "Alert ${event.type} ${event.id} at ${event.distanceMeters}m")
    }

    private fun updateSpeedLimit(location: Location) {
        val now = android.os.SystemClock.elapsedRealtime()
        val previous = lastSpeedLimitLookupLocation
        val movedMeters = previous?.distanceTo(location) ?: Float.MAX_VALUE
        if (!speedLimitLookupInProgress &&
            (lastSpeedLimitLookupAt == 0L || now - lastSpeedLimitLookupAt >= 20_000L || movedMeters >= 100f)
        ) {
            speedLimitLookupInProgress = true
            lastSpeedLimitLookupAt = now
            lastSpeedLimitLookupLocation = Location(location)
            screenScope.launch {
                val detectedLimit = try {
                    kotlinx.coroutines.withContext(Dispatchers.IO) {
                        navigationManager.fetchSpeedLimit(location.latitude, location.longitude)
                    }
                } catch (_: Exception) {
                    null
                }
                speedLimitKmh = detectedLimit?.takeIf { it in 10..150 } ?: 60
                speedLimitLookupInProgress = false
                lastGpsLocation?.let { updateSpeedViews(it) }
            }
        }
        updateSpeedViews(location)
    }

    private fun updateSpeedViews(location: Location) {
        val currentSpeedKmh = (location.speed * 3.6f).toInt().coerceAtLeast(0)
        speedLabel.text = uiText("$currentSpeedKmh км/ч")
        speedLabel.setTextColor(
            if (currentSpeedKmh > speedLimitKmh) Color.rgb(210, 35, 35)
            else Color.rgb(25, 91, 165)
        )
        speedLimitLabel.text = speedLimitKmh.toString()
    }

    /**
     * Do not render raw GPS before correlation. Use raw coordinates only when
     * Valhalla fails, and only if the failed request still belongs to newest fix.
     */
    private fun requestValhallaRoadSnap(location: Location) {
        pendingRoadLocateFix = Location(location)
        if (roadLocateWorkerRunning) return
        roadLocateWorkerRunning = true
        screenScope.launch {
            try {
                while (true) {
                    val fix = pendingRoadLocateFix ?: break
                    pendingRoadLocateFix = null
                    val waitMs = 750L - (android.os.SystemClock.elapsedRealtime() - lastRoadLocateAttemptAt)
                    if (waitMs > 0L) delay(waitMs)
                    lastRoadLocateAttemptAt = android.os.SystemClock.elapsedRealtime()
                    val snapped = kotlinx.coroutines.withContext(Dispatchers.IO) {
                        navigationManager.locateRoad(fix.latitude, fix.longitude)
                    }
                    // Compare with the last marker-eligible fix, not every raw GPS tick;
                    // ignored stationary jitter must not invalidate an in-flight locate result.
                    val latestMarkerFix = markerFilterAnchor
                    if (latestMarkerFix != null && latestMarkerFix.elapsedRealtimeNanos == fix.elapsedRealtimeNanos) {
                        if (snapped != null) {
                            lastRoadSnappedLocation = Location(fix).apply {
                                latitude = snapped.latitude
                                longitude = snapped.longitude
                                if (snapped.heading.isFinite()) {
                                    bearing = ((snapped.heading % 360f) + 360f) % 360f
                                }
                            }
                            mapEngine.updateRealLocation(fix, snapped)
                            if (!hasCenteredOnGps && followGps) {
                                if (online || isGuidanceActive || currentOrderId.isNotBlank()) {
                                    mapEngine.updateCourseUp(fix, true, LatLng(snapped.latitude, snapped.longitude))
                                } else {
                                    mapEngine.centerOnGps(LatLng(snapped.latitude, snapped.longitude))
                                }
                                hasCenteredOnGps = true
                            }
                        } else {
                            // Keep the last road-correlated point briefly if Valhalla misses one fix.
                            // This prevents a single locate miss from pulling the vehicle arrow off-road.
                            val recentRoadSnap = lastRoadSnappedLocation?.takeIf {
                                System.currentTimeMillis() - it.time in 0..2_500L
                            }
                            if (recentRoadSnap != null) {
                                mapEngine.updateCourseUp(
                                    fix,
                                    followGps,
                                    LatLng(recentRoadSnap.latitude, recentRoadSnap.longitude)
                                )
                            } else {
                                lastRoadSnappedLocation = null
                                mapEngine.updateRealLocation(fix)
                                if (!hasCenteredOnGps && followGps) {
                                    if (online || isGuidanceActive || currentOrderId.isNotBlank()) {
                                        mapEngine.updateCourseUp(fix, true)
                                    } else {
                                        mapEngine.centerOnGps(LatLng(fix.latitude, fix.longitude))
                                    }
                                    hasCenteredOnGps = true
                                }
                            }
                        }
                    }
                }
            } finally {
                roadLocateWorkerRunning = false
                val latestPending = pendingRoadLocateFix
                if (latestPending != null) requestValhallaRoadSnap(latestPending)
            }
        }
    }

    private fun moveToLastLocation() {
        try {
            val manager = locationManager ?: return
            if (!hasLocationPermission()) { requestLocationPermission(); return }
            val last = manager.getLastKnownLocation(LocationManager.GPS_PROVIDER)
            if (last == null || !last.hasAccuracy() || last.accuracy > 35f || System.currentTimeMillis() - last.time > 30_000L) {
                Toast.makeText(this, uiText("Ожидание координат GPS"), Toast.LENGTH_SHORT).show()
            } else {
                followGps=true
                lastGpsLocation=Location(last)
                updateSpeedLimit(last)
                markerFilterAnchor = Location(last)
                requestValhallaRoadSnap(last)
                mapEngine.centerOnGps(LatLng(last.latitude, last.longitude))
                hasCenteredOnGps = true
            }
        } catch (_: SecurityException) { }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionCode && grantResults.any { it == PackageManager.PERMISSION_GRANTED }) {
            startLocationUpdates()
            syncDriverForegroundService()
        }
    }

    override fun onStart() {
        super.onStart()
        mapView.onStart()
        if (!locationReceiverRegistered) {
            ContextCompat.registerReceiver(this, driverLocationReceiver, IntentFilter(DriverForegroundService.ACTION_LOCATION), ContextCompat.RECEIVER_NOT_EXPORTED)
            locationReceiverRegistered = true
        }
        if (hasLocationPermission()) startLocationUpdates()
    }
    override fun onResume() { super.onResume(); mapView.onResume() }
    override fun onPause() { mapView.onPause(); super.onPause() }
    override fun onStop() {
        mapView.onStop()
        val backgroundWorkRequired = online || isGuidanceActive || currentOrderId.isNotBlank()
        if (backgroundWorkRequired) {
            // Keep the foreground GPS service and its receiver alive when the
            // driver locks the phone or switches to another application.
            syncDriverForegroundService()
        } else {
            if (driverServiceStarted) {
                stopService(Intent(this, DriverForegroundService::class.java))
                driverServiceStarted = false
            }
            locationManager?.removeUpdates(this)
            locationUpdatesStarted = false
            if (locationReceiverRegistered) {
                unregisterReceiver(driverLocationReceiver)
                locationReceiverRegistered = false
            }
        }
        super.onStop()
    }
    override fun onSaveInstanceState(outState: Bundle) { super.onSaveInstanceState(outState); mapView.onSaveInstanceState(outState) }
    override fun onLowMemory() { super.onLowMemory(); mapView.onLowMemory() }
    override fun onDestroy() { polling = false; stopDriverLocationUpload(); orderChatSession?.close(); orderChatSession = null; dismissIncomingOrder(false); navigationVoice?.release(); navigationVoice = null; navigationManager.close(); if (::mapEngine.isInitialized) mapEngine.dispose(); screenScope.cancel(); locationManager?.removeUpdates(this); locationUpdatesStarted = false; if (locationReceiverRegistered) unregisterReceiver(driverLocationReceiver); if (!(online || isGuidanceActive || currentOrderId.isNotBlank())) stopService(Intent(this, DriverForegroundService::class.java)); passengerMessageTone.release(); passengerMessageBannerJob?.cancel(); mapView.onDestroy(); super.onDestroy() }
}
