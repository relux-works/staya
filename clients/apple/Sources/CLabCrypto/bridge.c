#include "CLabCrypto.h"
#include "../../.vendor/secp256k1-0.6.0/include/secp256k1_schnorrsig.h"

int staya_demo_sign(const uint8_t *demo, const uint8_t *hash, uint8_t *pub, uint8_t *signature) {
    secp256k1_context *ctx = secp256k1_context_create(SECP256K1_CONTEXT_NONE);
    secp256k1_keypair pair;
    secp256k1_xonly_pubkey point;
    int ok = secp256k1_keypair_create(ctx, &pair, demo)
        && secp256k1_keypair_xonly_pub(ctx, &point, NULL, &pair)
        && secp256k1_xonly_pubkey_serialize(ctx, pub, &point)
        && secp256k1_schnorrsig_sign32(ctx, signature, hash, &pair, NULL);
    secp256k1_context_destroy(ctx);
    return ok;
}

int staya_verify(const uint8_t *pub, const uint8_t *hash, const uint8_t *signature) {
    secp256k1_xonly_pubkey point;
    return secp256k1_xonly_pubkey_parse(secp256k1_context_static, &point, pub)
        && secp256k1_schnorrsig_verify(secp256k1_context_static, signature, hash, 32, &point);
}
