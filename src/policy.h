#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#define SEC UINT64_C(1000000000)
#define LEASE (SEC * 4)
#define MAX_TRANSIT (SEC * 2)
static inline bool recent(uint64_t t, uint64_t now, uint64_t max) {
    return t && t <= now && (now - t) < max;
}
static inline bool pair_matches(const void *identity, size_t count, const void *a, size_t na,
                                const void *b, size_t nb) {
    if (!identity || !count || count > 32 || !a || !b || !na || !nb || na > 32 || nb > 32)
        return false;
    if (na == nb && !memcmp(a, b, na)) return false;
    return (na == count && !memcmp(a, identity, count)) ||
           (nb == count && !memcmp(b, identity, count));
}
static inline bool authorized(bool ac, bool console, bool enabled, uint64_t sample,
                              uint64_t acknowledged, uint64_t now) {
    return ac && console && enabled && recent(sample, now, LEASE) &&
           recent(acknowledged, now, LEASE);
}
