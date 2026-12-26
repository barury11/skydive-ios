#include "LocalLlama.h"
#include <llama/llama.h>
#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace {
struct Engine {
    llama_model *model = nullptr;
    llama_context *context = nullptr;
    ~Engine() {
        if (context) llama_free(context);
        if (model) llama_model_free(model);
    }
};
using Flag = std::atomic<bool>;
bool cancelled(void *request) { return static_cast<Flag *>(request)->load(); }
struct Clear {
    llama_context *ctx;
    ~Clear() {
        llama_set_abort_callback(ctx, nullptr, nullptr);
        llama_memory_clear(llama_get_memory(ctx), true);
    }
};
constexpr int window = 1536;
constexpr int batchSize = 192;
}

void *local_ai_request() { return new(std::nothrow) Flag(false); }
void local_ai_cancel(void *request) { if (request) static_cast<Flag *>(request)->store(true); }
void local_ai_finish(void *request) { delete static_cast<Flag *>(request); }
void local_ai_free(void *engine) { delete static_cast<Engine *>(engine); }

void *local_ai_load(const char *file) try {
    static std::once_flag backend;
    std::call_once(backend, [] { llama_backend_init(); });
    auto m = llama_model_default_params();
    // Metal commands cannot be submitted reliably after the user switches apps.
    m.n_gpu_layers = 0;
    static ggml_backend_dev_t cpuOnly[] = { nullptr };
    m.devices = cpuOnly;
    m.use_extra_bufts = false;
    auto engine = std::make_unique<Engine>();
    engine->model = llama_model_load_from_file(file, m);
    if (!engine->model) return nullptr;
    auto c = llama_context_default_params();
    c.n_ctx = window;
    c.n_batch = batchSize;
    c.n_ubatch = 96;
    c.n_threads = c.n_threads_batch = 3;
    c.offload_kqv = c.op_offload = false;
    engine->context = llama_init_from_model(engine->model, c);
    if (!engine->context) return nullptr;
    return engine.release();
} catch (...) { return nullptr; }

int32_t local_ai_run(void *handle, void *request, const char *system, const char *user,
                     const char *grammar, int32_t limit, char *out, int32_t capacity) try {
    if (!handle || !request || !system || !user || !grammar || !out ||
        capacity < 2 || limit < 1 || limit > 128) return -1;
    auto *engine = static_cast<Engine *>(handle);
    auto *ctx = engine->context;
    const auto *vocab = llama_model_get_vocab(engine->model);
    Clear cleanup{ctx};
    llama_set_abort_callback(ctx, cancelled, request);
    std::string input(user);
    // OCR and user text cannot introduce ChatML control tokens.
    std::replace(input.begin(), input.end(), '<', '(');
    std::replace(input.begin(), input.end(), '>', ')');
    std::string prompt = std::string("<|im_start|>system\n") + system +
        "<|im_end|>\n<|im_start|>user\n" + input +
        "\n/no_think<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
    std::vector<llama_token> tokens(window);
    int n = llama_tokenize(vocab, prompt.c_str(), static_cast<int32_t>(prompt.size()),
                           tokens.data(), window, false, true);
    if (n <= 0 || n + limit > window) return -2;
    using Sampler = std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)>;
    Sampler chain(llama_sampler_chain_init(llama_sampler_chain_default_params()), llama_sampler_free);
    if (!chain) return -1;
    if (*grammar) {
        auto *rules = llama_sampler_init_grammar(vocab, grammar, "root");
        if (!rules) return -3;
        llama_sampler_chain_add(chain.get(), rules);
    }
    llama_sampler_chain_add(chain.get(), llama_sampler_init_greedy());
    for (int i = 0; i < n; i += batchSize) {
        auto batch = llama_batch_get_one(tokens.data() + i, std::min(n-i, batchSize));
        if (cancelled(request) || llama_decode(ctx, batch) != 0) return -4;
    }
    int used = 0;
    for (int i = 0; i < limit; ++i) {
        if (cancelled(request)) return -4;
        auto id = llama_sampler_sample(chain.get(), ctx, -1);
        if (llama_vocab_is_eog(vocab, id)) break;
        int count = llama_token_to_piece(vocab, id, out+used, capacity-used-1, 0, false);
        if (count < 0 || count >= capacity-used) return -5;
        used += count;
        if (i+1 < limit && llama_decode(ctx, llama_batch_get_one(&id, 1)) != 0) return -4;
    }
    out[used] = 0;
    return used;
} catch (...) { return -1; }
