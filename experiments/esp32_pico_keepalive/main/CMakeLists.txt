idf_component_register(
    SRCS "main.c"
    INCLUDE_DIRS "."
    REQUIRES zenoh_pico_component nvs_flash esp_wifi esp_netif esp_event esp_timer
)
