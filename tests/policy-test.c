#include "policy.h"
#include <assert.h>
#include <stdio.h>
#define TEST(x)                                                                                    \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "failed: %s at %d\n", #x, __LINE__);                                   \
            return 1;                                                                              \
        }                                                                                          \
        ++checks;                                                                                  \
    } while (0)
int main(void) {
    int checks = 0;
    const uint8_t a[] = {'A', 0, 0x80, 'B'}, b[] = {0xff, 'c', 'd', 'E', ' '};
    const uint8_t changedCase[] = {'a', 0, 0x80, 'B'}, changedByte[] = {'A', 0, 0x81, 'B'},
                  suffix[] = {'A', 0, 0x80, 'B', ' '};
#define MATCH(i, n) pair_matches(i, n, a, sizeof(a), b, sizeof(b))
    TEST(MATCH(a, sizeof(a)));
    TEST(MATCH(b, sizeof(b)));
    TEST(!MATCH(NULL, 0));
    TEST(!MATCH(NULL, sizeof(a)));
    TEST(!MATCH(a, 0));
    TEST(!MATCH(b, sizeof(b) - 1));
    TEST(!MATCH(a, sizeof(a) - 1));
    TEST(!MATCH(changedCase, sizeof(changedCase)));
    TEST(!MATCH(changedByte, sizeof(changedByte)));
    TEST(!MATCH(suffix, sizeof(suffix)));
    TEST(!MATCH(a, 33));
    TEST(!pair_matches(a, sizeof a, a, sizeof a, a, sizeof a));
    TEST(!pair_matches(a, sizeof a, a, sizeof a, NULL, 0));
    TEST(!pair_matches(a, sizeof a, a, 0, b, sizeof b));
    const uint64_t t = 80 * SEC;
    for (int ac = 0; ac < 2; ac++)
        for (int user = 0; user < 2; user++)
            for (int arm = 0; arm < 2; arm++)
                for (int fresh = 0; fresh < 2; fresh++)
                    for (int safe = 0; safe < 2; safe++)
                        TEST(authorized(ac, user, arm, fresh ? t - 1 : t - LEASE,
                                        safe ? t - 2 : t - LEASE,
                                        t) == (ac && user && arm && fresh && safe));
    TEST(!authorized(1, 1, 1, t + 1, t, t));
    TEST(!authorized(1, 1, 1, t, t + 1, t));
    TEST(!authorized(1, 1, 1, 0, t, t));
    TEST(!authorized(1, 1, 1, t, 0, t));
    TEST(authorized(1, 1, 1, t - LEASE + 1, t - LEASE + 1, t));
    TEST(!recent(t - MAX_TRANSIT, t, MAX_TRANSIT));
    TEST(recent(t - MAX_TRANSIT + 1, t, MAX_TRANSIT));
    printf("Synthetic policy checks passed: %d\n", checks);
    return 0;
}
