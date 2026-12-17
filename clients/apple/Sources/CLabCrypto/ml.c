// Build the portable FIPS 204 implementation from the digest-pinned source.
#define MLD_CONFIG_PARAMETER_SET 65
#define MLD_CONFIG_NAMESPACE_PREFIX mldsa
#define MLD_CONFIG_NO_RANDOMIZED_API
#include "../../.vendor/mldsa-native-2.1.0/mldsa/mldsa_native.c"
