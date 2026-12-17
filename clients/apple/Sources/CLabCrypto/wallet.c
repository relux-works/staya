#include "CLabCrypto.h"
#include <CommonCrypto/CommonCryptoError.h>
#include <CommonCrypto/CommonKeyDerivation.h>
#include <string.h>
#include "../../.vendor/secp256k1-0.6.0/include/secp256k1.h"

#define MLD_CONFIG_PARAMETER_SET 65
#define MLD_CONFIG_NAMESPACE_PREFIX mldsa
#define MLD_CONFIG_NO_RANDOMIZED_API
#include "../../.vendor/mldsa-native-2.1.0/mldsa/mldsa_native.h"

static const uint8_t context[] = "seallink-v2:ml-dsa-65";

int staya_mldsa65_check(const uint8_t *pk, const uint8_t *msg, const uint8_t *sig) {
    return mldsa_verify(sig, msg, 64, context, sizeof(context) - 1, pk) == 0;
}

// The client provides independent per-signature randomness. The expanded key never crosses the C boundary.
int staya_mldsa65(const uint8_t *seed, const uint8_t *msg, const uint8_t *rnd, uint8_t *pk, uint8_t *sig) {
    uint8_t sk[MLDSA65_SECRETKEYBYTES];
    uint8_t prefix[MLD_DOMAIN_SEPARATION_MAX_BYTES];
    int ok = mldsa_keypair_internal(pk, sk, seed) == 0;
    if (ok && msg) {
        size_t n = mldsa_prepare_domain_separation_prefix(prefix, NULL, 0, context, sizeof(context)-1, MLD_PREHASH_NONE);
        ok = rnd && sig && n &&
            mldsa_signature_internal(sig, msg, 64, prefix, n, rnd, sk, 0) == 0 &&
            staya_mldsa65_check(pk, msg, sig);
    }
    memset_s(sk,sizeof(sk),0,sizeof(sk));
    return ok;
}

// Compressed keys and DER signatures for the native SegWit regtest transaction builder.
int staya_l1(const uint8_t *seed, const uint8_t *digest, uint8_t *pub33, uint8_t *der72) {
    secp256k1_context *ctx = secp256k1_context_create(SECP256K1_CONTEXT_NONE);
    secp256k1_pubkey pk;
    secp256k1_ecdsa_signature sig;
    size_t n = 33, count = 72;
    int ok = secp256k1_ec_pubkey_create(ctx, &pk, seed)
        && secp256k1_ec_pubkey_serialize(ctx, pub33, &n, &pk, SECP256K1_EC_COMPRESSED);
    if (ok && digest) {
        ok = der72 && secp256k1_ecdsa_sign(ctx, &sig, digest, seed, NULL, NULL)
            && secp256k1_ecdsa_verify(ctx, &sig, digest, &pk)
            && secp256k1_ecdsa_signature_serialize_der(ctx, der72, &count, &sig);
    }
    secp256k1_context_destroy(ctx);
    return ok ? (int)(digest ? count : n) : 0;
}

int staya_kdf(const uint8_t *password, size_t length, const uint8_t *salt16, uint8_t *output32) {
    return CCKeyDerivationPBKDF(kCCPBKDF2, (const char *)password, length, salt16, 16,
                                kCCPRFHmacAlgSHA256, 600000, output32, 32) == kCCSuccess;
}
