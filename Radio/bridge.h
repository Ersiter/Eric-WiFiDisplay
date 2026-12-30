#pragma once
#include <stdint.h>
#include <stddef.h>
int shared_freq(void);
int select_sink(const uint8_t *);
int send_payload(int, const uint8_t *, size_t, int, int);
void bridge_receive(int, const uint8_t *, size_t, const uint8_t *);
void radio_error(void);
