// Shared helpers for the parakeet.cpp fuzz harnesses: every public entry point
// takes a file path, so each input is written to one per-process scratch file.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <unistd.h>
#include <limits.h>
#include "ggml.h"

static void pk_quiet_log(enum ggml_log_level, const char*, void*) {}

// mkstemp under $TMPDIR (fallback /tmp); the same path is overwritten per input.
static std::string pk_scratch(const char* suffix) {
    const char* t = getenv("TMPDIR");
    std::string tmpl = std::string(t && *t ? t : "/tmp") + "/pkfuzz-XXXXXX" + suffix;
    std::string buf = tmpl;
    int fd = mkstemps(&buf[0], (int)strlen(suffix));
    if (fd < 0) abort();
    close(fd);
    return buf;
}

static void pk_write(const std::string& path, const uint8_t* d, size_t n) {
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) abort();
    if (n && fwrite(d, 1, n, f) != n) abort();
    fclose(f);
}

// Models are committed under mayhem/models; the binaries live in the repo root.
static std::string pk_model_path(const char* name) {
    char exe[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", exe, sizeof(exe) - 1);
    if (n <= 0) abort();
    exe[n] = 0;
    std::string dir(exe);
    dir = dir.substr(0, dir.rfind('/'));
    return dir + "/mayhem/models/" + name;
}
