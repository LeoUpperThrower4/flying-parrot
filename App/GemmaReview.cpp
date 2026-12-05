// One local request. stdin/stdout are private pipes, never files, logs or argv.
// A separate process keeps the two engines' ggml/Metal runtimes isolated and
// lets key-up or Esc interrupt even model loading.
#include "llama.h"
#include <algorithm>
#include <iostream>
#include <iterator>
#include <memory>
#include <string>
#include <vector>

int main(int argc, char **argv) {
    if (argc != 3) return 1;
    std::string prompt(std::istreambuf_iterator<char>(std::cin), {});
    llama_backend_init();
    std::unique_ptr<llama_model, decltype(&llama_model_free)> model(
        llama_model_load_from_file(argv[1], llama_model_default_params()), llama_model_free);
    if (!model) return 2;
    if (std::string(argv[2]) == "--check") return 0;
    const int limit = std::max(64, std::atoi(argv[2]));
    const auto vocab = llama_model_get_vocab(model.get());
    const int n = -llama_tokenize(vocab, prompt.data(), prompt.size(), nullptr, 0, true, true);
    if (n <= 0 || n > llama_model_n_ctx_train(model.get()) - limit) return 3;
    std::vector<llama_token> tokens(n);
    if (llama_tokenize(vocab, prompt.data(), prompt.size(), tokens.data(), n, true, true) != n) return 3;
    auto params = llama_context_default_params();
    params.n_ctx = n + limit; params.n_batch = 512;
    std::unique_ptr<llama_context, decltype(&llama_free)> ctx(llama_init_from_model(model.get(), params), llama_free);
    if (!ctx) return 4;
    for (int pos = 0; pos < n; pos += params.n_batch) {
        int count = std::min(n - pos, int(params.n_batch));
        if (llama_decode(ctx.get(), llama_batch_get_one(tokens.data() + pos, count))) return 5;
    }
    std::unique_ptr<llama_sampler, decltype(&llama_sampler_free)> sampler(llama_sampler_init_greedy(), llama_sampler_free);
    std::string result;
    for (int i = 0; i < limit; ++i) {
        auto token = llama_sampler_sample(sampler.get(), ctx.get(), -1);
        if (llama_vocab_is_eog(vocab, token)) {
            std::cout << result;
            return result.empty() ? 6 : 0;
        }
        char piece[512];
        int bytes = llama_token_to_piece(vocab, token, piece, sizeof(piece), 0, false);
        if (bytes <= 0) return 6;
        result.append(piece, bytes);
        if (llama_decode(ctx.get(), llama_batch_get_one(&token, 1))) return 5;
    }
    return 6; // Never insert a truncated answer.
}
