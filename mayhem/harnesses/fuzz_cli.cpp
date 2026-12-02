// parakeet-cli subcommands on an untrusted GGUF: the CLI's own main() (examples/cli/main.cpp,
// compiled with -Dmain=parakeet_cli_main) is driven in-process with argv
//   PK_CLI_CMD=info     -> parakeet-cli info <input.gguf>          (cmd_info / cmd_info_bundle)
//   PK_CLI_CMD=quantize -> parakeet-cli quantize <input.gguf> <scratch-out.gguf> q8_0 (cmd_quantize)
#include "common.h"

#ifndef PK_CLI_CMD
#error "define PK_CLI_CMD"
#endif

int parakeet_cli_main(int argc, char** argv);

static std::string g_in, g_out;

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    ggml_log_set(pk_quiet_log, nullptr);
    g_in = pk_scratch(".gguf");
    g_out = pk_scratch(".out.gguf");
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    pk_write(g_in, data, size);
    char prog[] = "parakeet-cli";
    char cmd[] = PK_CLI_CMD;
    char qt[] = "q8_0";
    std::string in = g_in, out = g_out;
    char* argv[6] = {prog, cmd, &in[0], nullptr, nullptr, nullptr};
    int argc = 3;
    if (std::strcmp(cmd, "quantize") == 0) {
        argv[3] = &out[0];
        argv[4] = qt;
        argc = 5;
    }
    (void)parakeet_cli_main(argc, argv);
    return 0;
}
