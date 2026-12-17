#pragma once
#include <stdint.h>

// Fixed-size buffers, only called by the public-fixture Swift wrapper.
int staya_demo_sign(const uint8_t *demo, const uint8_t *hash, uint8_t *pub, uint8_t *signature);
int staya_verify(const uint8_t *pub, const uint8_t *hash, const uint8_t *signature);
