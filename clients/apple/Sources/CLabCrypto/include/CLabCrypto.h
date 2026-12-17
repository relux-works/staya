#pragma once
#include <stdint.h>

// Fixed-size buffers for the disposable regtest wallet and the public-fixture reader.
int staya_demo_sign(const uint8_t *demo, const uint8_t *hash, uint8_t *pub, uint8_t *signature);
int staya_verify(const uint8_t *pub, const uint8_t *hash, const uint8_t *signature);
#include <stddef.h>
int staya_mldsa65(const uint8_t *seed, const uint8_t *digest64, const uint8_t *random32, uint8_t *pk, uint8_t *signature);
int staya_mldsa65_check(const uint8_t *pk, const uint8_t *digest64, const uint8_t *sig);
int staya_l1(const uint8_t *seed, const uint8_t *digest, uint8_t *pub33, uint8_t *der72);
int staya_kdf(const uint8_t *password, size_t length, const uint8_t *salt16, uint8_t *output32);
