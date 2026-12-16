/*
  طارد الجرذان بالأمواج فوق الصوتية — ESP32
  -------------------------------------------
  يتصل بشبكة Wi-Fi، ويستقبل أمر الطرد من الحاسوب عبر HTTP،
  ثم يشغّل مرسل الأمواج لمدة محددة (10 ثوانٍ افتراضياً) مع تغيير التردد
  باستمرار لمنع تعوّد القوارض، ويتوقف تلقائياً بعدها.

  التوصيل (مرسل الأمواج موصول مباشرة بدون دارة تقوية):
    طرف المرسل الأول  ← GPIO 25  (يفضّل عبر مقاومة 100 أوم)
    طرف المرسل الثاني ← GND

  الأوامر (من الحاسوب أو من المتصفح):
    http://192.168.137.130/repel            تشغيل لمدة 10 ثوانٍ
    http://192.168.137.130/repel?seconds=20 تشغيل لمدة محددة (1 إلى 60 ثانية)
    http://192.168.137.130/stop             إيقاف فوري
    http://192.168.137.130/status           حالة الجهاز
    http://192.168.137.130/test             نغمة مسموعة لثانيتين لفحص التوصيل

  ومن نافذة Serial Monitor (115200): r تشغيل، s إيقاف، t نغمة فحص.

  اللوحة: ESP32 Dev Module — حزمة esp32 الإصدار 3.x
*/

#include <WiFi.h>
#include <WebServer.h>

// ===== إعدادات الشبكة =====
const char* WIFI_SSID = "tester";
const char* WIFI_PASSWORD = "12340000";

// عنوان ثابت كما في مخطط الشبكة. إذا كانت شبكتكم مختلفة غيّروه،
// أو اجعلوا USE_STATIC_IP = false ليأخذ الجهاز عنواناً تلقائياً.
const bool USE_STATIC_IP = true;
IPAddress LOCAL_IP(192, 168, 137, 131);
IPAddress GATEWAY(192, 168, 137, 1);
IPAddress SUBNET(255, 255, 255, 0);

// ===== إعدادات الأمواج =====
const int TRANSDUCER_PIN = 25;
const uint8_t PWM_RESOLUTION = 8;   // 8 بت: الدورة الكاملة = 256
const uint32_t DUTY_HALF = 128;     // موجة مربعة: نصف الدورة مرتفع ونصفها منخفض

// ترددات حول 40kHz لأن معظم مرسلات الأمواج الصغيرة مصممة عليه.
// إذا كان عندكم مرسل واسع النطاق يمكن توسيع المدى (مثلاً 25000 إلى 60000).
const uint32_t FREQUENCIES[] = {38000, 39000, 40000, 41000, 42000, 41000, 40000, 39000};
const size_t FREQUENCY_COUNT = sizeof(FREQUENCIES) / sizeof(FREQUENCIES[0]);
const unsigned long HOP_MS = 250;           // مدة البقاء على كل تردد
const unsigned long DEFAULT_SECONDS = 10;   // مدة البث بعد كل رصد
const unsigned long MAX_SECONDS = 60;
const uint32_t TEST_TONE_HZ = 4000;         // نغمة مسموعة لفحص التوصيل فقط

WebServer server(80);

bool emitting = false;
bool testTone = false;
unsigned long startedAt = 0;
unsigned long durationMs = 0;
unsigned long lastHopAt = 0;
size_t frequencyIndex = 0;
uint32_t currentFrequency = 0;
bool serverStarted = false;

void setFrequency(uint32_t hz) {
  ledcChangeFrequency(TRANSDUCER_PIN, hz, PWM_RESOLUTION);
  ledcWrite(TRANSDUCER_PIN, DUTY_HALF);
  currentFrequency = hz;
}

void startEmission(unsigned long seconds, bool audible) {
  testTone = audible;
  frequencyIndex = 0;
  setFrequency(audible ? TEST_TONE_HZ : FREQUENCIES[0]);
  emitting = true;
  startedAt = millis();
  lastHopAt = startedAt;
  durationMs = seconds * 1000UL;
  Serial.printf("بدء البث: %lu ثانية%s\n", seconds, audible ? " (نغمة فحص)" : "");
}

void stopEmission() {
  ledcWrite(TRANSDUCER_PIN, 0);
  if (emitting) {
    Serial.println("توقف البث");
  }
  emitting = false;
  testTone = false;
  currentFrequency = 0;
}

void updateEmission() {
  if (!emitting) {
    return;
  }
  unsigned long now = millis();
  if (now - startedAt >= durationMs) {
    stopEmission();
    return;
  }
  if (!testTone && now - lastHopAt >= HOP_MS) {
    lastHopAt = now;
    frequencyIndex = (frequencyIndex + 1) % FREQUENCY_COUNT;
    setFrequency(FREQUENCIES[frequencyIndex]);
  }
}

void sendStatus() {
  unsigned long remaining = 0;
  if (emitting) {
    unsigned long elapsed = millis() - startedAt;
    remaining = elapsed < durationMs ? (durationMs - elapsed + 999) / 1000 : 0;
  }
  String body = "{";
  body += "\"device\":\"esp32-repeller\",";
  body += "\"active\":" + String(emitting ? "true" : "false") + ",";
  body += "\"remaining_s\":" + String(remaining) + ",";
  body += "\"frequency_hz\":" + String(currentFrequency) + ",";
  body += "\"ip\":\"" + WiFi.localIP().toString() + "\"";
  body += "}";
  server.send(200, "application/json", body);
}

void handleRepel() {
  unsigned long seconds = DEFAULT_SECONDS;
  if (server.hasArg("seconds")) {
    long requested = server.arg("seconds").toInt();
    if (requested < 1 || requested > (long)MAX_SECONDS) {
      server.send(400, "application/json", "{\"error\":\"seconds must be between 1 and 60\"}");
      return;
    }
    seconds = requested;
  }
  startEmission(seconds, false);
  sendStatus();
}

void handleStop() {
  stopEmission();
  sendStatus();
}

void handleTest() {
  startEmission(2, true);
  sendStatus();
}

void handleSerial() {
  while (Serial.available()) {
    char command = Serial.read();
    if (command == 'r') {
      startEmission(DEFAULT_SECONDS, false);
    } else if (command == 's') {
      stopEmission();
    } else if (command == 't') {
      startEmission(2, true);
    }
  }
}

void handleWifi() {
  bool connected = WiFi.status() == WL_CONNECTED;
  if (connected && !serverStarted) {
    server.begin();
    serverStarted = true;
    Serial.print("متصل بالشبكة. العنوان: ");
    Serial.println(WiFi.localIP());
  }
  if (!connected && serverStarted) {
    serverStarted = false;
    Serial.println("انقطع الاتصال بالشبكة، جارٍ إعادة المحاولة...");
  }
}

void setup() {
  Serial.begin(115200);
  delay(200);

  if (!ledcAttach(TRANSDUCER_PIN, FREQUENCIES[0], PWM_RESOLUTION)) {
    Serial.println("تعذّر تهيئة PWM على المنفذ المحدد");
  }
  ledcWrite(TRANSDUCER_PIN, 0);

  WiFi.mode(WIFI_STA);
  WiFi.setSleep(false);
  WiFi.setAutoReconnect(true);
  // if (USE_STATIC_IP && !WiFi.config(LOCAL_IP, GATEWAY, SUBNET)) {
  //   Serial.println("تعذّر ضبط العنوان الثابت، سيُستخدم عنوان تلقائي");
  // }
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD);
  Serial.printf("جارٍ الاتصال بشبكة %s...\n", WIFI_SSID);

  server.on("/repel", HTTP_ANY, handleRepel);
  server.on("/stop", HTTP_ANY, handleStop);
  server.on("/status", HTTP_GET, sendStatus);
  server.on("/test", HTTP_ANY, handleTest);
  server.onNotFound([]() {
    server.send(404, "application/json", "{\"error\":\"use /repel, /stop, /status or /test\"}");
  });
}

void loop() {
  handleWifi();
  if (serverStarted) {
    server.handleClient();
  }
  handleSerial();
  updateEmission();
}
