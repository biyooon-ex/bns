// zenoh-pico だけで（AtomVM なしで）Zenoh のセッションを開き、keep-alive が
// 送られるかを確かめる。keep-alive が送られていれば、ルーターは 10 秒の lease
// 切れでセッションを閉じないはず。
//
// - DO_GET が 0: 開いたあと何も通信しない（設計メモ 2.3 の 4 回目）。
// - DO_GET が 1: esp32_zid_check の get しないモードと同じく、`@/*/router` を
//   1 回 get してから IDLE_MS の間何もしない、を繰り返す（7 回目）。
//   AtomVM + zenohex_pico では、get のあと keep-alive が止まった（6 回目）。
//   7 回目では、開いた直後の get のあとだけ止まった。8 回目は FIRST_GET_DELAY_MS
//   だけ待ってから 1 回目の get をし、「開いた直後」が条件かを確かめる。
//   9 回目は、受信の時間切れを足した zenoh-pico（CMakeLists.txt の
//   PATCHED_ZENOH_PICO）で、いちばん切れやすい「開いた直後の get」から始め、
//   20 秒おきに get して、切れなくなったかを確かめる。
// - 12 回目は、受信の時間切れの修正の代わりに upstream の PR #1361 の差分全体
//   （patches/pr1361_espidf_tcp_timeouts.patch）を当てて、同じ動きを確かめる。
//   途中で zenohd を起動し直し、つなぎ直しと、そのときに CPU を取られないかも見る。
// - 11 回目は、UUID の読み違いも直した zenoh-pico（patches/uuid_standard_format.patch）
//   で、ZID を標準の 8-4-4-4-12 の形で与え、ルーター上で期待どおりに見えるかを
//   確かめる。
//
// - Wi-Fi の SSID とパスワードは、AtomVM が使う NVS（名前空間 "atomvm"、キー
//   "sta_ssid" / "sta_psk"）から読む。CoreS3 にはすでに入っているので、
//   ソースにパスワードを書かなくてよい。
// - ZID は SESSION_ZID で与える。10 回目までは、zenoh-pico の UUID の読み違いを
//   打ち消す形（8-4-4-2-14）で与え、ルーター上で 1111...1111（32 桁）に見えるように
//   していた。

#include <esp_event.h>
#include <esp_log.h>
#include <esp_netif.h>
#include <esp_system.h>
#include <esp_timer.h>
#include <esp_wifi.h>
#include <freertos/FreeRTOS.h>
#include <freertos/event_groups.h>
#include <freertos/semphr.h>
#include <freertos/task.h>
#include <nvs.h>
#include <nvs_flash.h>
#include <stdio.h>
#include <string.h>
#include <zenoh-pico.h>

// 接続先の zenohd（esp32_zid_check と同じ Mac）
#define ROUTER "tcp/192.168.10.110:7447"

// 標準の 8-4-4-4-12 の形（11 回目）。UUID の読み違いを直した zenoh-pico なら、
// ルーターからは SESSION_ZID_ON_ROUTER に見える（バイトを逆順に並べた 16 進）。
// 直していなければ efcdab8967450301efcdab8967452301 に見える（10 バイト目が 0x03）。
// 10 回目までは "11111111-1111-1111-11-11111111111111"（ルーターでは 1 が 32 個）。
#define SESSION_ZID "01234567-89ab-cdef-0123-456789abcdef"
#define SESSION_ZID_ON_ROUTER "efcdab8967452301efcdab8967452301"

// 1: get してから待つ、を繰り返す。0: 開いたあと何もしない
#define DO_GET 1
#define GET_SELECTOR "@/*/router"
#define GET_TIMEOUT_MS 2000
// 開いてから 1 回目の get までに何もしない時間（7・9 回目は 0、8 回目は 30000）
#define FIRST_GET_DELAY_MS 0
// get と get の間に何もしない時間（8 回目までは 60000）
#define IDLE_MS 20000

// 何も通信しない間、この間隔で生きていることを表示する
#define REPORT_INTERVAL_MS 5000

#define WIFI_CONNECTED_BIT BIT0

static const char *TAG = "keepalive";
static EventGroupHandle_t s_wifi_events;

static double uptime_s(void) { return (double)esp_timer_get_time() / 1e6; }

// AtomVM が esp:nvs_set_binary/3 で書いた blob を、終端の 0 を付けて読む
static bool read_nvs_string(nvs_handle_t nvs, const char *key, char *buf, size_t buf_size) {
    size_t len = 0;
    if (nvs_get_blob(nvs, key, NULL, &len) != ESP_OK || len >= buf_size) {
        return false;
    }
    if (nvs_get_blob(nvs, key, buf, &len) != ESP_OK) {
        return false;
    }
    buf[len] = '\0';
    return true;
}

static void wifi_event_handler(void *arg, esp_event_base_t base, int32_t id, void *data) {
    if (base == WIFI_EVENT && id == WIFI_EVENT_STA_START) {
        esp_wifi_connect();
    } else if (base == WIFI_EVENT && id == WIFI_EVENT_STA_DISCONNECTED) {
        // AP に一時的に断られることがあるので、つながるまでやり直す
        ESP_LOGI(TAG, "WiFi disconnected, reconnecting");
        vTaskDelay(pdMS_TO_TICKS(2000));
        esp_wifi_connect();
    } else if (base == IP_EVENT && id == IP_EVENT_STA_GOT_IP) {
        ip_event_got_ip_t *event = (ip_event_got_ip_t *)data;
        ESP_LOGI(TAG, "got ip " IPSTR, IP2STR(&event->ip_info.ip));
        xEventGroupSetBits(s_wifi_events, WIFI_CONNECTED_BIT);
    }
}

static void wifi_connect(const char *ssid, const char *psk) {
    s_wifi_events = xEventGroupCreate();
    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());
    esp_netif_create_default_wifi_sta();

    wifi_init_config_t init = WIFI_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_wifi_init(&init));
    ESP_ERROR_CHECK(esp_event_handler_instance_register(WIFI_EVENT, ESP_EVENT_ANY_ID, &wifi_event_handler, NULL, NULL));
    ESP_ERROR_CHECK(esp_event_handler_instance_register(IP_EVENT, IP_EVENT_STA_GOT_IP, &wifi_event_handler, NULL, NULL));

    wifi_config_t config = {0};
    strlcpy((char *)config.sta.ssid, ssid, sizeof(config.sta.ssid));
    strlcpy((char *)config.sta.password, psk, sizeof(config.sta.password));
    ESP_ERROR_CHECK(esp_wifi_set_mode(WIFI_MODE_STA));
    ESP_ERROR_CHECK(esp_wifi_set_config(WIFI_IF_STA, &config));
    ESP_ERROR_CHECK(esp_wifi_start());

    xEventGroupWaitBits(s_wifi_events, WIFI_CONNECTED_BIT, pdFALSE, pdFALSE, portMAX_DELAY);
}

// --- get（zenohex_pico の ESP32 版と同じく、返事をコールバックで受けて完了を待つ）---

static SemaphoreHandle_t s_get_done;
static volatile int s_reply_count;
static volatile size_t s_reply_bytes;

static void reply_handler(z_loaned_reply_t *reply, void *arg) {
    (void)arg;
    if (z_reply_is_ok(reply)) {
        s_reply_bytes += z_bytes_len(z_sample_payload(z_reply_ok(reply)));
    }
    s_reply_count++;
}

// 返事が出そろうか時間切れになると呼ばれる
static void reply_dropper(void *arg) {
    (void)arg;
    xSemaphoreGive(s_get_done);
}

static void do_get(const z_loaned_session_t *s) {
    s_reply_count = 0;
    s_reply_bytes = 0;

    z_view_keyexpr_t ke;
    z_view_keyexpr_from_str_unchecked(&ke, GET_SELECTOR);
    z_get_options_t opts;
    z_get_options_default(&opts);
    opts.timeout_ms = GET_TIMEOUT_MS;

    z_owned_closure_reply_t callback;
    z_closure(&callback, reply_handler, reply_dropper, NULL);

    int64_t started = esp_timer_get_time();
    z_result_t ret = z_get(s, z_loan(ke), "", z_move(callback), &opts);
    if (ret < 0) {
        printf("[%.1f s] get failed to send: %d\n", uptime_s(), (int)ret);
        return;
    }
    // 時間切れより少し長く待つ
    bool done = xSemaphoreTake(s_get_done, pdMS_TO_TICKS(GET_TIMEOUT_MS + 1000)) == pdTRUE;
    printf("[%.1f s] get %s in %lld ms: %d replies, %u bytes\n", uptime_s(), done ? "done" : "NOT DONE",
           (long long)((esp_timer_get_time() - started) / 1000), s_reply_count, (unsigned)s_reply_bytes);
}

// 何もしない間、REPORT_INTERVAL_MS ごとに表示する。この表示のタスク（優先度 1）が
// zenoh-pico の executor（優先度 configMAX_PRIORITIES/2）に CPU を取られると、
// 表示の間隔が延びる。延びたら LATE と出す（12 回目。ルーターの再起動のとき）。
static void idle(int64_t ms) {
    int64_t deadline = esp_timer_get_time() + ms * 1000;
    while (esp_timer_get_time() < deadline) {
        int64_t before = esp_timer_get_time();
        vTaskDelay(pdMS_TO_TICKS(REPORT_INTERVAL_MS));
        int64_t late_ms = (esp_timer_get_time() - before) / 1000 - REPORT_INTERVAL_MS;
        printf("[%.1f s] idle, free heap %u B%s", uptime_s(), (unsigned)esp_get_free_heap_size(),
               late_ms > 100 ? "" : "\n");
        if (late_ms > 100) {
            printf(", LATE by %lld ms\n", (long long)late_ms);
        }
    }
}

static void halt(const char *why) {
    ESP_LOGE(TAG, "%s", why);
    while (1) {
        vTaskDelay(pdMS_TO_TICKS(10000));
    }
}

void app_main(void) {
    printf("=== zenoh-pico keep-alive check (no AtomVM), router %s ===\n", ROUTER);

    // NVS は消さない（AtomVM の Wi-Fi 設定が入っている）
    if (nvs_flash_init() != ESP_OK) {
        halt("nvs_flash_init failed (NVS is not erased on purpose)");
    }

    char ssid[33];
    char psk[65];
    nvs_handle_t nvs;
    if (nvs_open("atomvm", NVS_READONLY, &nvs) != ESP_OK || !read_nvs_string(nvs, "sta_ssid", ssid, sizeof(ssid)) ||
        !read_nvs_string(nvs, "sta_psk", psk, sizeof(psk))) {
        halt("cannot read Wi-Fi settings from NVS (namespace atomvm, keys sta_ssid / sta_psk)");
    }
    nvs_close(nvs);

    printf("[%.1f s] connecting to WiFi %s\n", uptime_s(), ssid);
    wifi_connect(ssid, psk);
    printf("[%.1f s] WiFi ready\n", uptime_s());

    z_owned_config_t config;
    z_config_default(&config);
    zp_config_insert(z_loan_mut(config), Z_CONFIG_MODE_KEY, "client");
    zp_config_insert(z_loan_mut(config), Z_CONFIG_CONNECT_KEY, ROUTER);
    zp_config_insert(z_loan_mut(config), Z_CONFIG_SESSION_ZID_KEY, SESSION_ZID);

    // zenohex_pico の ESP32 版と同じく、オプションは NULL（既定）で開く
    z_owned_session_t s;
    int64_t open_started = esp_timer_get_time();
    z_result_t ret = z_open(&s, z_move(config), NULL);
    long long open_ms = (long long)((esp_timer_get_time() - open_started) / 1000);
    if (ret < 0) {
        printf("[%.1f s] z_open failed after %lld ms: %d\n", uptime_s(), open_ms, (int)ret);
        halt("cannot open session");
    }
    printf("[%.1f s] session open in %lld ms with ZID %s, expected on router: %s\n", uptime_s(), open_ms,
           SESSION_ZID, SESSION_ZID_ON_ROUTER);

#if DO_GET
    s_get_done = xSemaphoreCreateBinary();
    if (FIRST_GET_DELAY_MS > 0) {
        printf("--- before round 1: no Zenoh calls for %d s\n", FIRST_GET_DELAY_MS / 1000);
        idle(FIRST_GET_DELAY_MS);
    }
    for (int round = 1;; round++) {
        printf("--- round %d: get %s, then no Zenoh calls for %d s\n", round, GET_SELECTOR, IDLE_MS / 1000);
        do_get(z_loan(s));
        idle(IDLE_MS);
    }
#else
    printf("Now idle: no put/get from here. Watch the router (README).\n");
    while (1) {
        idle(REPORT_INTERVAL_MS);
    }
#endif
}
