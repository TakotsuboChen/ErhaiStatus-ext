// SPDX-License-Identifier: BSD-2-Clause-Patent
#include "Redact.h"
#include <assert.h>
#include <stdio.h>

static const char *const kNames[] = { "ann", "Ann Lee", "Ann\u2019s Tablet", "Ann's Tablet", "小安", "li", "C02XK1ABCDEF" };

static void check(const char *in, const char *want) {
    char text[256];
    assert(strlen(in) < sizeof(text) && strlen(in) == strlen(want));
    strcpy(text, in);
    erhai_redact(text, kNames, sizeof(kNames) / sizeof(kNames[0]));
    if (strcmp(text, want) != 0) {
        fprintf(stderr, "in:   %s\ngot:  %s\nwant: %s\n", in, text, want);
        assert(!"redaction");
    }
}

static void same(const char *text) { check(text, text); }

int main(void) {
    // The names as words, the longest first, in any case; a name without spaces around it in Chinese.
    check("login of Ann Lee (ann) on ann's tablet", "login of ******* (***) on ************");
    check("on Ann\u2019s Tablet", "on **************");
    check("ann-ipad ann_x xann annex LI link", "***-ipad ***_x xann annex ** link");
    check("你好小安的平板", "你好******的平板");
    check("board C02XK1ABCDEF", "board ************");

    // Paths hold spaces, so all of the line after them goes.
    check("open /Users/bob/My Letter.txt: 2\nnext", "open /Users/********************\nnext");
    check("file:///Volumes/BOB/x.dmg", "file:///Volumes/*********");
    same("/System/Library/CoreServices /Users/");

    check("peer:a2:1b:0c:4d:5e:6F, 02-11-22-33-44-55", "peer:*****************, *****************");
    check("00:11:22:33:44:55:66:77", "*****************:66:77");
    check("MACa2:1b:0c:4d:5e:6Fen0", "MAC*****************en0");

    // What the drivers' lines are made of stays.
    same("2026-12-31 10:53:00.123456 (Sm8750Wifi) level 6: a name of 8 byte(s), channel 36 (5180 MHz) signal -52 dBm");
    same("SourcePDOs=[0801912c,0002d12c] a2:1b:3c:..:6f 0000:01:00.0 60:00:1a");
    same("panic(cpu 3 caller 0xfffffe00281a3c44): \"data abort\" @Sm8750Dpu.cpp:412");
    same("");
    puts("redact_test: passed");
    return 0;
}
