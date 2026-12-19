#pragma once
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
bool system_on_ac(void);
void pulse(uint64_t sampled, const void *identity, size_t count);
