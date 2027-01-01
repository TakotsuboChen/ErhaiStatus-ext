/* SPDX-License-Identifier: BSD-2-Clause-Patent */
/* The last check of a problem report, whose lines are chosen so that none should hold a name or an address: those that do are struck
 * out. Plain C11, so that its test runs on any host. */
#ifndef ERHAI_REDACT_H
#define ERHAI_REDACT_H

#include <ctype.h>
#include <stdbool.h>
#include <stddef.h>
#include <string.h>
#include <strings.h>

/* Six pairs of hex digits with ":" or "-" between them; returns the length, or 0. */
static inline size_t erhai_mac_length(const char *s) {
    for (size_t i = 0; i < 17; ++i) {
        if (i % 3 == 2 ? (s[i] != ':' && s[i] != '-') || s[i] != s[2] : !isxdigit((unsigned char)s[i])) return 0;
    }
    return 17;
}

/* Overwrites each of the names where it stands as a word, in any case, each hardware address, and what follows /Users/ or /Volumes/ to the
 * end of the line: a path may hold spaces. */
static inline void erhai_redact(char *text, const char *const *names, size_t count) {
    static const char *const roots[] = { "/Users/", "/Volumes/" };
    bool inWord = false;
    for (char *s = text; *s;) {
        size_t n = 0;
        for (size_t i = 0; i < count; ++i) {
            size_t len = strlen(names[i]);
            if (len <= n || (inWord && isalnum((unsigned char)names[i][0])) || strncasecmp(s, names[i], len) != 0 ||
                (isalnum((unsigned char)names[i][len - 1]) && isalnum((unsigned char)s[len]))) continue;
            n = len;
        }
        if (n == 0) n = erhai_mac_length(s);
        for (size_t i = 0; n == 0 && i < sizeof(roots) / sizeof(roots[0]); ++i) {
            size_t len = strlen(roots[i]);
            if (strncmp(s, roots[i], len) != 0) continue;
            s += len;
            n = strcspn(s, "\n");
        }
        if (n > 0) {
            memset(s, '*', n);
            s += n;
            inWord = false;
            continue;
        }
        if (!*s) break;
        inWord = isalnum((unsigned char)*s) != 0;
        ++s;
    }
}

#endif /* ERHAI_REDACT_H */
