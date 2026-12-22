#include "../feats/webpatch.c"

#include <stdarg.h>
#include <stdio.h>
#include <unistd.h>

int   np_log_level = NP_LVL_WARN;
FILE *np_log_file;

char *np_nativeplatform_javascript(void) {
    return NULL;
}

static int g_failed;
static char g_home[1024];
static char g_featdir[1200];

static void ok(int cond, const char *what) {
    printf("  %s  %s\n", cond ? "ok  " : "FAIL", what);
    if (!cond) g_failed++;
}

static void shout(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    vprintf(fmt, ap);
    va_end(ap);
    putchar('\n');
}

static void write_desc(const char *name, const char *body) {
    char path[2048];
    FILE *f;
    snprintf(path, sizeof(path), "%s/%s", g_featdir, name);
    if (!(f = fopen(path, "w"))) { shout("cannot write %s", path); g_failed++; return; }
    fputs(body, f);
    fclose(f);
}

static void clear_descs(void) {
    char cmd[2600];
    snprintf(cmd, sizeof(cmd), "rm -f '%s'/*.conf", g_featdir);
    if (system(cmd) != 0) { shout("cannot clear %s", g_featdir); g_failed++; }
}

static void make_asset(const char *rel) {
    char path[2048], cmd[2200];
    FILE *f;
    snprintf(path, sizeof(path), "%s/%s", g_home, rel);
    snprintf(cmd, sizeof(cmd), "mkdir -p \"$(dirname '%s')\"", path);
    if (system(cmd) != 0) { shout("cannot make dirs for %s", path); g_failed++; return; }
    if (!(f = fopen(path, "w"))) { shout("cannot write %s", path); g_failed++; return; }
    fclose(f);
}

static void rebuild(void) {
    g_feat_ready_done = 0;
    feat_build();
}

static const char *ready_json(void) { rebuild(); return input_text(IN_READY); }
static const char *feats_json(void) { rebuild(); return input_text(IN_ROWS); }
static const char *refused_json(void) { rebuild(); return input_text(IN_REFUSED); }

int main(void) {
    char tmpl[] = "/tmp/np-featcheck.XXXXXX";
    char cmd[2600];
    char *dir = mkdtemp(tmpl);

    if (!dir) { fputs("cannot make a temp directory\n", stderr); return 2; }
    snprintf(g_home, sizeof(g_home), "%s", dir);
    snprintf(g_featdir, sizeof(g_featdir),
             "%s/" NP_FEAT_DIR, g_home);
    snprintf(cmd, sizeof(cmd), "mkdir -p '%s'", g_featdir);
    if (system(cmd) != 0) { fputs("cannot make the plugins folder\n", stderr); return 2; }
    setenv("HOME", g_home, 1);

    puts("== an empty plugins folder");
    ok(strcmp(feats_json(), "[]") == 0, "renders no rows");
    ok(strcmp(ready_json(), "{}") == 0, "reports no readiness");

    puts("== a plugin with an unmet requires");
    write_desc("10-a.conf",
               "key = NOTPROTON_A\nlabel = Feature A\nsection = dev\n"
               "on = 1\noff = 0\nrequires = assets/a.dylib\n");
    ok(strstr(feats_json(),
              "{k:\"NOTPROTON_A\",l:\"Feature A\",on:\"1\",off:\"0\",dep:\"\",d:\"\"}") != NULL,
       "renders with its label and values");
    ok(strcmp(ready_json(), "{\"NOTPROTON_A\":0}") == 0, "is not ready");

    puts("== once the asset exists");
    make_asset("assets/a.dylib");
    ok(strcmp(ready_json(), "{\"NOTPROTON_A\":1}") == 0, "is ready");

    puts("== repeated requires are any-of");
    clear_descs();
    write_desc("10-b.conf",
               "key = NOTPROTON_B\nlabel = Feature B\nsection = dev\n"
               "requires = assets/missing-one.dylib\nrequires = assets/a.dylib\n");
    ok(strcmp(ready_json(), "{\"NOTPROTON_B\":1}") == 0, "the second entry can satisfy it");

    puts("== a row that requires nothing");
    clear_descs();
    write_desc("10-c.conf", "key = NOTPROTON_C\nlabel = Feature C\nsection = dev\n");
    ok(strcmp(ready_json(), "{\"NOTPROTON_C\":1}") == 0,
       "is always offerable, having nothing that can be missing");
    ok(strstr(feats_json(), "on:\"1\"") != NULL, "defaults its on value to 1");

    puts("== file order decides row order");
    clear_descs();
    write_desc("30-z.conf", "key = NOTPROTON_Z\nlabel = Zed\nsection = dev\n");
    write_desc("10-a.conf", "key = NOTPROTON_A\nlabel = Ay\nsection = dev\n");
    write_desc("20-m.conf", "key = NOTPROTON_M\nlabel = Em\nsection = dev\n");
    {
        const char *j = feats_json();
        const char *a = strstr(j, "NOTPROTON_A");
        const char *m = strstr(j, "NOTPROTON_M");
        const char *z = strstr(j, "NOTPROTON_Z");
        ok(a && m && z && a < m && m < z, "rows follow the sorted file names");
    }

    puts("== rejections");
    clear_descs();
    write_desc("10-ok.conf", "key = NOTPROTON_OK\nlabel = Fine\nsection = dev\n");
    write_desc("20-badsection.conf", "key = NOTPROTON_BAD\nlabel = Bad\nsection = graphics\n");
    write_desc("30-nokey.conf", "label = No key\nsection = dev\n");
    write_desc("40-dup.conf", "key = NOTPROTON_OK\nlabel = Again\nsection = dev\n");
    {
        const char *j = feats_json();
        ok(strstr(j, "NOTPROTON_OK") != NULL, "a good plugin still loads");
        ok(strstr(j, "NOTPROTON_BAD") == NULL, "an unknown section is refused");
        ok(strstr(j, "No key") == NULL, "a plugin with no key is refused");
        ok(strstr(j, "Again") == NULL, "a repeated key is refused");
    }
    clear_descs();
    write_desc("10-evil.conf", "key = NOTPROTON_A:-}$(touch x)${X\nlabel = Evil\n");
    write_desc("20-lower.conf", "key = NOTPROTON_low\nlabel = Lower\n");
    write_desc("30-bare.conf", "key = NOTPROTON_\nlabel = Bare\n");
    write_desc("40-nolabel.conf", "key = NOTPROTON_NOLABEL\n");
    ok(strcmp(feats_json(), "[]") == 0, "a key that is not a NOTPROTON_ name is refused");
    ok(strcmp(ready_json(), "{}") == 0, "and so is a plugin with no label");

    puts("== a repeated field");
    clear_descs();
    write_desc("10-f.conf",
               "key = NOTPROTON_F\nkey = NOTPROTON_G\nlabel = First\nlabel = Second\n"
               "on = 2\non = 3\n");
    ok(strstr(feats_json(), "{k:\"NOTPROTON_F\",l:\"First\",on:\"2\"") != NULL,
       "keeps its first value");

    puts("== limits shared with compat_run.sh");
    clear_descs();
    {
        char body[4096];
        memset(body, 'x', sizeof(body));
        memcpy(body, "key = NOTPROTON_LONG\nlabel = L\n# ", 33);
        memcpy(body + 2100, "\n", 2);
        write_desc("10-line.conf", body);
    }
    write_desc("20-on.conf", "key = NOTPROTON_ON\nlabel = On\non = 0123456789012345678901234567890123\n");
    ok(strcmp(feats_json(), "[]") == 0, "a line or value too long loses the file");
    clear_descs();
    make_asset("assets/fifth.dylib");
    write_desc("10-five.conf",
               "key = NOTPROTON_FIVE\nlabel = Five\nrequires = m1\nrequires = m2\n"
               "requires = m3\nrequires = m4\nrequires = assets/fifth.dylib\n");
    ok(strcmp(ready_json(), "{\"NOTPROTON_FIVE\":0}") == 0, "only the first four requires count");
    clear_descs();
    write_desc("10-vt.conf", "key\v= NOTPROTON_VT\f\nlabel = Vt\n");
    ok(strstr(feats_json(), "k:\"NOTPROTON_VT\"") != NULL, "any blank counts as space");
    clear_descs();
    for (int i = 0; i < NP_FEAT_MAX; i++) {
        char name[32], body[2048], fill[600];
        memset(fill, '"', sizeof(fill));
        snprintf(name, sizeof(name), "%02d.conf", i);
        snprintf(body, sizeof(body),
                 "key = NOTPROTON_%0180d\nlabel = %.190s\ndescription = %.510s\n"
                 "on = %.31s\noff = %.31s\ndepends = %.190s\n",
                 i, fill, fill, fill, fill, fill);
        write_desc(name, body);
    }
    {
        const char *j = feats_json();
        int rows = 0;
        for (const char *p = j; (p = strstr(p, "{k:")); p++) rows++;
        ok(rows == NP_FEAT_MAX, "the most plugins at their longest all render");
    }

    puts("== capacity boundaries 32/33 and 512/513");
    const int sizes[] = {32, 33, 512, 513};
    for (int k = 0; k < 4; k++) {
        clear_descs();
        int count = sizes[k], expected = count > 512 ? 512 : count;
        for (int i = count; i > 0; i--) {
            char name[32], body[128];
            snprintf(name, sizeof(name), "%03d.conf", i);
            snprintf(body, sizeof(body), "key = NOTPROTON_CAP_%03d\nlabel = Row\nsection = dev\n", i);
            write_desc(name, body);
        }
        rebuild();
        const char *rows = input_text(IN_ROWS), *ready = input_text(IN_READY);
        int n = 0;
        for (const char *p = rows; (p = strstr(p, "{k:")); p++) n++;
        printf("  %d files -> %d rows (expected %d)\n", count, n, expected);
        ok(n == expected, "accepted row count");
        for (int i = 1; i <= expected; i++) {
            char key[64], entry[64];
            snprintf(key, sizeof(key), "{k:\"NOTPROTON_CAP_%03d\"", i);
            snprintf(entry, sizeof(entry), "%c\"NOTPROTON_CAP_%03d\":1", i == 1 ? '{' : ',', i);
            if (rows) rows = strstr(rows, key);
            if (ready && !strncmp(ready, entry, strlen(entry))) ready += strlen(entry);
            else ready = NULL;
        }
        ok(rows && !strstr(rows, "NOTPROTON_CAP_513"), "every accepted row in order, no overflow");
        ok(ready && !strcmp(ready, "}"), "exact ordered readiness with no extra keys");
    }

    puts("== app targeting");
    clear_descs();
    {
        char body[4096] = "key=NOTPROTON_TARGET\nlabel=Target\n";
        char expected[2048] = ",ap:[";
        for (unsigned i = 0; i < 128; ++i) {
            unsigned id = i == 127 ? 4294967295U : i + 1;
            snprintf(body + strlen(body), sizeof(body) - strlen(body), "apps=%u\n", id);
            snprintf(expected + strlen(expected), sizeof(expected) - strlen(expected), "%s\"%u\"", i ? "," : "", id);
        }
        strcat(expected, "]");
        write_desc("10-target.conf", body);
        ok(strstr(feats_json(), expected) != NULL, "128 AppIDs serialized in order");
        strcat(body, "apps=129\n");
        write_desc("10-target.conf", body);
        ok(!strcmp(feats_json(), "[]") && strstr(refused_json(), "limit:apps"), "129 targets reject the whole plugin");
        const char *invalid[] = {"", "0", "01", "-1", "1.0", "1 2", "4294967296"};
        for (size_t i = 0; i < sizeof(invalid)/sizeof(*invalid); ++i) {
            snprintf(body, sizeof(body), "key=NOTPROTON_TARGET\nlabel=Target\napps=1\napps=%s\n", invalid[i]);
            write_desc("10-target.conf", body);
            ok(!strcmp(feats_json(), "[]") && strstr(refused_json(), "bad-apps"), "invalid AppID rejects matching row");
        }
    }

    puts("== refusal diagnostics IN_REFUSED");
    clear_descs();
    ok(strcmp(refused_json(), "{e:[],en:0}") == 0,
       "no plugins means an empty refusal list");
    write_desc("80-nokey.conf", "label = NoKey\nsection = dev\n");
    ok(strstr(refused_json(), "missing-key") != NULL,
       "a plugin with no key is reported as missing-key");
    write_desc("81-badname.conf", "key = NOTPROTON_BN\nlabel = L\nsection = dev\nname = bad\x01name\n");
    ok(strstr(refused_json(), "bad-name") != NULL,
       "an invalid name is reported as bad-name");
    write_desc("82-badbe.conf", "key = NOTPROTON_OK\nlabel = L\nsection = dev\n"
                "graphics_backends = moltenvk\n");
    ok(strstr(refused_json(), "moltenvk") != NULL
       || strstr(refused_json(), "graphics_backends") != NULL,
       "the invalid-backend refusal names its reason");
    {
        char longval[2200];
        memset(longval, '-', sizeof(longval) - 1);
        longval[sizeof(longval) - 1] = 0;
        char body[2400];
        snprintf(body, sizeof(body),
                 "key = NOTPROTON_OK2\nlabel = L\nsection = dev\ndescription = %s\n", longval);
        write_desc("83-long.conf", body);
        ok(strstr(refused_json(), "row-too-long") != NULL,
           "a line over 2,046 bytes is reported as row-too-long");
    }
    clear_descs();
    const char *nine[9] = {
        "80-nokey.conf", "81-badname.conf", "82-badbe.conf", "83-long.conf",
        "84-nokey.conf", "85-badname.conf", "86-badbe.conf", "87-long.conf",
        "88-nokey.conf",
    };
    for (int i = 8; i >= 0; i--) {
        switch (i % 4) {
        case 0: write_desc(nine[i], "label = N\nsection = dev\n"); break;
        case 1: write_desc(nine[i], "key = NOTPROTON_BN\nlabel = N\nsection = dev\nname = bad\x01name\n"); break;
        case 2: write_desc(nine[i], "key = NOTPROTON_OK\nlabel = N\nsection = dev\n"
                       "graphics_backends = moltenvk\n"); break;
        default: {
            char lv[2200], bd[2400];
            memset(lv, '-', sizeof(lv) - 1);
            lv[sizeof(lv) - 1] = 0;
            snprintf(bd, sizeof(bd),
                     "key = NOTPROTON_OK\nlabel = N\nsection = dev\ndescription = %s\n", lv);
            write_desc(nine[i], bd);
            break;
        }
        }
    }
    {
        const char *j = refused_json();
        int shown = 0;
        const char *last = j;
        for (const char *p = j; (p = strstr(p, "{s:")); p++) shown++;
        for (int i = 0; i < 8 && last; ++i) last = strstr(last, nine[i]);
        ok(shown == 8, "nine refusals show eight");
        ok(last && strstr(last, "87-long.conf") != NULL,
           "all eight refusals follow filename order");
        ok(!strstr(j, "88-nokey.conf"), "the ninth refusal is omitted");
        ok(strstr(j, "en:9") != NULL, "the total counts all nine");
    }
    clear_descs();
    write_desc("90-good.conf", "key = NOTPROTON_GOOD\nlabel = Good\nsection = dev\non = 1\n");
    write_desc("91-bad.conf", "key = NOTPROTON_BN2\nlabel = Bad\nsection = dev\nname = bad\x01\n");
    ok(strstr(feats_json(), "NOTPROTON_GOOD") != NULL,
       "a valid neighbour stays available beside a refused plugin");

    puts("== processes-restricted plugins");
    {
        const char *scopes[] = {"game.exe\nprocesses = launcher.exe", "My Game.exe", "", "a/b\\c.exe"};
        for (size_t i = 0; i < sizeof(scopes)/sizeof(*scopes); ++i) {
            char body[256];
            clear_descs();
            snprintf(body, sizeof(body), "key=NOTPROTON_PROC\nlabel=Proc\nprocesses = %s\n", scopes[i]);
            write_desc("95-proc.conf", body);
            write_desc("99-free.conf", "key=NOTPROTON_FREE2\nlabel=Free2\n");
            rebuild();
            const char *rows = input_text(IN_ROWS);
            ok(!strstr(rows, "NOTPROTON_PROC") && strstr(rows, "NOTPROTON_FREE2"),
               "only unrestricted neighbour is shown");
            ok(!strcmp(input_text(IN_READY), "{\"NOTPROTON_FREE2\":1}"), "only unrestricted neighbour is ready");
            ok(!strcmp(input_text(IN_REFUSED), "{e:[{s:\"95-proc.conf\",c:\"unsupported-processes\"}],en:1}"),
               "restricted file has exact unsupported-processes diagnostic");
        }
    }

    puts("== a transform");
    rebuild();
    {
        size_t len = 0;
        free(np_webpatch_transform((const uint8_t *)"x", 1, &len, NULL));
    }
    ok(!g_feat_ready_done, "reads the plugins again");

    puts("== plugin names");
    clear_descs();
    write_desc("10.conf", "key=NOTPROTON_VALID\nlabel=Good\nname=1234567890123456789012345678901234567890123456789012345678901234\n");
    write_desc("20.conf", "key=NOTPROTON_BAD1\nlabel=Long\nname=12345678901234567890123456789012345678901234567890123456789012345\n");
    write_desc("30.conf", "key=NOTPROTON_BAD2\nlabel=Control\nname=a\001b\n");
    write_desc("40.conf", "key=NOTPROTON_BAD3\nlabel=Delete\nname=a\177b\n");
    write_desc("50.conf", "key=NOTPROTON_BAD4\nlabel=Empty\nname=   \n");
    write_desc("60.conf", "key=NOTPROTON_BAD5\nlabel=Repeat\nname=One\nname=Two\n");
    ok(strstr(feats_json(), "NOTPROTON_VALID") != NULL, "64-byte name accepted");
    ok(!strstr(feats_json(), "NOTPROTON_BAD"), "oversized, control, empty and repeated names refused");

    puts("== graphics backend restrictions");
    clear_descs();
    write_desc("10-ok.conf", "key=NOTPROTON_GPU\nlabel=GPU\ngraphics_backends=auto\t dxvk\n");
    write_desc("20-dup.conf", "key=NOTPROTON_BAD1\nlabel=dup\ngraphics_backends=dxmt dxmt\n");
    write_desc("30-unknown.conf", "key=NOTPROTON_BAD2\nlabel=unknown\ngraphics_backends=dxmt moltenvk\n");
    write_desc("40-empty.conf", "key=NOTPROTON_BAD3\nlabel=empty\ngraphics_backends=\n");
    write_desc("50-repeat.conf", "key=NOTPROTON_BAD4\nlabel=repeat\ngraphics_backends=dxvk\ngraphics_backends=auto\n");
    ok(strstr(feats_json(), ",gb:\"auto dxvk\"") != NULL, "normalized backend list reaches the panel");
    ok(!strstr(feats_json(), "NOTPROTON_BAD"), "malformed restrictions never render");

    puts("== an optional description");
    clear_descs();
    write_desc("10-d.conf",
               "key = NOTPROTON_D\nlabel = Dee\nsection = dev\n"
               "description = What this does, in a sentence.\n");
    ok(strstr(feats_json(), "d:\"What this does, in a sentence.\"") != NULL,
       "is carried through to the row");
    clear_descs();
    write_desc("10-e.conf", "key = NOTPROTON_E\nlabel = Ee\nsection = dev\n");
    ok(strstr(feats_json(), "d:\"\"") != NULL,
       "is empty when the plugin omits it");

    puts("== a label cannot break the page it renders into");
    clear_descs();
    write_desc("10-q.conf",
               "key = NOTPROTON_Q\nlabel = He said \"go\" \\ onwards\nsection = dev\n");
    ok(strstr(feats_json(), "l:\"He said \\\"go\\\" \\\\ onwards\"") != NULL,
       "quotes and backslashes are escaped");

    puts("== a missing plugins folder");
    snprintf(cmd, sizeof(cmd), "rm -rf '%s'", g_featdir);
    if (system(cmd) != 0) { shout("cannot remove %s", g_featdir); g_failed++; }
    ok(strcmp(feats_json(), "[]") == 0, "renders no rows, since nothing ships by default");
    ok(strcmp(ready_json(), "{}") == 0, "reports no readiness");

    snprintf(cmd, sizeof(cmd), "rm -rf '%s'", g_home);
    if (system(cmd) != 0) shout("note: could not remove %s", g_home);

    if (g_failed) { printf("\n%d failure(s)\n", g_failed); return 1; }
    puts("\n==> featcheck: plugins load, rank, validate and report readiness");
    return 0;
}
