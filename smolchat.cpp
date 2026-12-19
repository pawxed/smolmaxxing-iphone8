// smolchat: a small interactive chat on top of the llama.cpp C API, for devices with
// very little RAM. Based on llama.cpp's examples/simple-chat, plus: a repeat penalty,
// a thread count that defaults to the iPad Air's two cores, recovery when the context
// fills up, and a speed line after every reply.
//
// The whole history is re-rendered every turn and compared with what the model has
// already evaluated, so only the new tokens are decoded. When the history no longer
// fits, the oldest turns are dropped. With --serve it also answers a chat page over
// HTTP (see web.h), so it can be used from Safari.

#include "llama.h"
#include "gguf.h"

#include "web.h"

#include <unistd.h>
#if defined(__APPLE__)
#include <pthread/qos.h>
#endif

#include <algorithm>
#include <atomic>
#include <memory>
#include <clocale>
#include <cstdio>
#include <cmath>
#include <cstdlib>
#include <random>
#include <cstring>
#include <iostream>
#include <string>
#include <vector>

struct options {
    std::string model;
    std::string system_prompt;
    int      n_threads      = 2;
    int      n_threads_batch = 0;     // 0 = same as n_threads; the prompt wants more threads than generation
    int      n_ctx          = 1024;
    int      n_ubatch       = 512;
    int      n_predict      = 400;
    int      repeat_last    = 256;   // repeat penalty settings from smolmaxxing EXPERIMENT.md
    float    repeat_penalty = 1.15f;
    float    temp           = 0.7f;
    uint32_t seed           = LLAMA_DEFAULT_SEED;
    bool     no_think       = false;
    int      n_experts      = 0;      // mixture of experts: experts used per token (0 = the model's own)
    int      n_gpu_layers   = 0;      // layers on the Metal GPU (0 = CPU only)
    int      spec           = 0;      // speculative decoding: draft up to N tokens by prompt lookup
    int         port = 0;           // 0 = terminal chat
    std::string host = "127.0.0.1";
};

struct message {
    std::string role;
    std::string content;
};

static const char * const EMPTY_THINK = "<think>\n\n</think>\n\n";

// Drops reasoning from the token stream when --no-think is set, in case the
// model reasons anyway. Handles tags split across tokens, and a template that
// already opened the block (so only the closing tag appears).
struct think_filter {
    bool in_think  = false;
    bool seen_open = false;
    bool emitted   = false;
    std::string pending;
    std::string visible;

    bool feed(const char * p, size_t n, const piece_fn & out) {
        pending.append(p, n);
        return drain(out, false);
    }
    bool finish(const piece_fn & out) {
        return drain(out, true);
    }

private:
    static const std::string & open_tag()  { static const std::string t = std::string("<") + "think" + ">";  return t; }
    static const std::string & close_tag() { static const std::string t = std::string("<") + "/think" + ">"; return t; }

    static size_t partial_suffix(const std::string & buf, const std::string & tag) {
        const size_t max = std::min(buf.size(), tag.size() - 1);
        for (size_t k = max; k > 0; k--) {
            if (buf.compare(buf.size() - k, k, tag, 0, k) == 0) {
                return k;
            }
        }
        return 0;
    }
    bool forward(const std::string & s, const piece_fn & out) {
        if (s.empty()) {
            return true;
        }
        visible += s;
        emitted = true;
        return out(s.data(), s.size());
    }
    bool drain(const piece_fn & out, bool end) {
        while (!pending.empty()) {
            if (!in_think) {
                const size_t io = pending.find(open_tag());
                const size_t ic = pending.find(close_tag());
                // the template opened the block, so reasoning came before any tag
                if (ic != std::string::npos && !seen_open && !emitted &&
                    (io == std::string::npos || ic < io)) {
                    pending.erase(0, ic + close_tag().size());
                    continue;
                }
                if (io != std::string::npos) {
                    if (!forward(pending.substr(0, io), out)) {
                        return false;
                    }
                    pending.erase(0, io + open_tag().size());
                    in_think  = true;
                    seen_open = true;
                    continue;
                }
                const size_t keep = end ? 0 : partial_suffix(pending, open_tag());
                const std::string text = pending.substr(0, pending.size() - keep);
                if (!forward(text, out)) {
                    return false;
                }
                pending.erase(0, pending.size() - keep);
                return true;
            }
            const size_t ic = pending.find(close_tag());
            if (ic != std::string::npos) {
                pending.erase(0, ic + close_tag().size());
                in_think = false;
                continue;
            }
            const size_t keep = end ? 0 : partial_suffix(pending, close_tag());
            pending.erase(0, pending.size() - keep);
            return true;
        }
        return true;
    }
};

static void usage(const char * name) {
    printf("usage: %s -m model.gguf [options]\n"
           "  -t N                threads (default 2)\n"
           "  -tb N               threads for reading the prompt (default: same as -t; 4 to 6 uses the\n"
           "                      efficiency cores, which pay off on prompt processing but not on generation)\n"
           "  -c N                context size in tokens (default 1024)\n"
           "  -b N                tokens evaluated at once; lower it to save memory (default 512)\n"
           "  -n N                maximum tokens per reply (default 400)\n"
           "  -s TEXT             system prompt\n"
           "  --temp X            temperature (default 0.7)\n"
           "  --repeat-penalty X  repeat penalty, 1.0 turns it off (default 1.15)\n"
           "  --repeat-last N     tokens the penalty looks back over (default 256)\n"
           "  --seed N            sampling seed\n"
           "  --experts N         mixture-of-experts models: use N experts per token (fewer is faster, lower quality)\n"
           "  -ngl N              layers to run on the Metal GPU (default 0; the expert pager and the\n"
           "                      1-bit kernels always run on the CPU)\n"
           "  --spec N            speculative decoding: draft up to N tokens by looking the last\n"
           "                      words up in the context (0 = off; needs a plain KV cache)\n"
           "  --no-think          skip the reasoning block on models that have one\n"
           "  --serve PORT        serve a chat page over HTTP instead of the terminal chat\n"
           "  --host ADDRESS      address to listen on (default 127.0.0.1; there is no login,\n"
           "                      so anything else exposes the chat to the network)\n"
           "\nIn the chat: /reset clears the conversation, /quit exits.\n", name);
}

static bool parse_args(int argc, char ** argv, options & o) {
    for (int i = 1; i < argc; i++) {
        const std::string a = argv[i];
        if (a == "--no-think") {
            o.no_think = true;
            continue;
        }
        if (i + 1 >= argc) {
            return false;
        }
        const char * v = argv[++i];
        if      (a == "-m")               { o.model = v; }
        else if (a == "-s")               { o.system_prompt = v; }
        else if (a == "-t")               { o.n_threads = atoi(v); }
        else if (a == "-tb")              { o.n_threads_batch = atoi(v); }
        else if (a == "-c")               { o.n_ctx = atoi(v); }
        else if (a == "-b")               { o.n_ubatch = atoi(v); }
        else if (a == "-n")               { o.n_predict = atoi(v); }
        else if (a == "--temp")           { o.temp = (float) atof(v); }
        else if (a == "--repeat-penalty") { o.repeat_penalty = (float) atof(v); }
        else if (a == "--repeat-last")    { o.repeat_last = atoi(v); }
        else if (a == "--experts")        { o.n_experts = atoi(v); }
        else if (a == "-ngl")             { o.n_gpu_layers = atoi(v); }
        else if (a == "--spec")           { o.spec = atoi(v); }
        else if (a == "--seed")           { o.seed = (uint32_t) strtoul(v, nullptr, 10); }
        else if (a == "--serve")          { o.port = atoi(v); }
        else if (a == "--host")           { o.host = v; }
        else                              { return false; }
    }
    return !o.model.empty() && o.n_threads > 0 && o.n_threads_batch >= 0 && o.n_ctx > 0 && o.n_ubatch > 0 && o.n_predict > 0;
}

// returns false if the model's chat template is not one llama.cpp can apply
static bool render(const char * tmpl, const std::vector<message> & history, std::string & out) {
    std::vector<llama_chat_message> msgs;
    msgs.reserve(history.size());
    for (const auto & m : history) {
        msgs.push_back({ m.role.c_str(), m.content.c_str() });
    }
    std::vector<char> buf(4096);
    int n = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(), true, buf.data(), buf.size());
    if (n > (int) buf.size()) {
        buf.resize(n);
        n = llama_chat_apply_template(tmpl, msgs.data(), msgs.size(), true, buf.data(), buf.size());
    }
    if (n < 0) {
        return false;
    }
    out.assign(buf.data(), n);
    return true;
}

static std::vector<llama_token> tokenize(const llama_vocab * vocab, const std::string & text) {
    const int n = -llama_tokenize(vocab, text.c_str(), text.size(), nullptr, 0, true, true);
    std::vector<llama_token> tokens(n);
    if (llama_tokenize(vocab, text.c_str(), text.size(), tokens.data(), tokens.size(), true, true) < 0) {
        tokens.clear();
    }
    return tokens;
}

// Repeat penalty, top-40, min-p 0.05, temperature and a weighted draw: the steps of llama.cpp's sampler chain, without
// copying and sorting the whole vocabulary on every token (about 3 ms per token on the A7 with a 151k vocabulary).
struct fast_sampler {
    float penalty, temp;
    size_t window;
    std::mt19937 rng;
    std::vector<llama_token> recent;
    size_t next = 0;

    fast_sampler(float penalty, int window, float temp, uint32_t seed)
        : penalty(penalty), temp(temp), window((size_t) std::max(window, 0)),
          rng(seed == LLAMA_DEFAULT_SEED ? std::random_device{}() : seed) {}

    void reset() { recent.clear(); next = 0; }

    void accept(llama_token id) {
        if (window == 0) {
            return;
        }
        if (recent.size() < window) {
            recent.push_back(id);
        } else {
            recent[next] = id;
            next = (next + 1) % window;
        }
    }

    llama_token sample(llama_context * ctx, int n_vocab) { return sample_at(ctx, n_vocab, -1); }
    llama_token sample_at(llama_context * ctx, int n_vocab, int row) {
        float * logits = llama_get_logits_ith(ctx, row);
        if (penalty != 1.0f) {
            std::vector<llama_token> ids(recent);
            std::sort(ids.begin(), ids.end());
            ids.erase(std::unique(ids.begin(), ids.end()), ids.end());
            for (const llama_token t : ids) {
                logits[t] = logits[t] <= 0.0f ? logits[t] * penalty : logits[t] / penalty;
            }
        }

        struct cand { float logit; llama_token id; };
        const auto worse = [](const cand & a, const cand & b) { return a.logit > b.logit; };
        const int k = std::min(40, n_vocab);
        cand top[40];
        for (int i = 0; i < k; i++) {
            top[i] = { logits[i], i };
        }
        std::make_heap(top, top + k, worse);
        for (int i = k; i < n_vocab; i++) {
            if (logits[i] > top[0].logit) {
                std::pop_heap(top, top + k, worse);
                top[k - 1] = { logits[i], i };
                std::push_heap(top, top + k, worse);
            }
        }

        const cand best = *std::max_element(top, top + k, [](const cand & a, const cand & b) { return a.logit < b.logit; });
        llama_token chosen = best.id;
        if (temp > 0.0f) {
            const float cut = best.logit + std::log(0.05f);
            float probs[40];
            float sum = 0.0f;
            for (int i = 0; i < k; i++) {
                probs[i] = top[i].logit >= cut ? std::exp((top[i].logit - best.logit) / temp) : 0.0f;
                sum += probs[i];
            }
            float r = std::uniform_real_distribution<float>(0.0f, sum)(rng);
            for (int i = 0; i < k; i++) {
                if (probs[i] > 0.0f) {
                    chosen = top[i].id;
                    r -= probs[i];
                    if (r <= 0.0f) {
                        break;
                    }
                }
            }
        }
        accept(chosen);
        return chosen;
    }
};

// evaluate tokens at consecutive positions from pos_0, keeping logits for the last one only
static bool decode(llama_context * ctx, llama_batch_ext * batch, const llama_token * tokens, int n, llama_pos pos_0) {
    llama_batch_ext_clear(batch);
    for (int i = 0; i < n; i++) {
        const int32_t idx = llama_batch_ext_add_token(batch, 0, tokens[i]);
        const llama_pos pos = pos_0 + i;
        llama_batch_ext_set_pos(batch, idx, &pos);
    }
    llama_batch_ext_set_output_logits(batch, n - 1, true);
    return llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) == 0;
}

// like decode(), but keeps the logits of every position, for verifying a draft
static bool decode_all(llama_context * ctx, llama_batch_ext * batch, const llama_token * tokens, int n, llama_pos pos_0) {
    llama_batch_ext_clear(batch);
    for (int i = 0; i < n; i++) {
        const int32_t idx = llama_batch_ext_add_token(batch, 0, tokens[i]);
        const llama_pos pos = pos_0 + i;
        llama_batch_ext_set_pos(batch, idx, &pos);
        llama_batch_ext_set_output_logits(batch, idx, true);
    }
    return llama_process(ctx, LLAMA_PROCESS_TYPE_DECODE, batch) == 0;
}

// The continuation of the last ngram the last time it appeared in the context:
// the draft for speculative decoding (prompt lookup). Searches the last window
// tokens, newest occurrence first.
static std::vector<llama_token> spec_lookup(const std::vector<llama_token> & toks, int ngram, int max_draft, size_t window) {
    std::vector<llama_token> draft;
    if (max_draft <= 0 || ngram <= 0 || toks.size() < (size_t) ngram + 2) {
        return draft;
    }
    const size_t end   = toks.size();
    const size_t begin = end > window ? end - window : 0;
    const size_t last  = end - ngram;
    for (size_t start = last - 1; ; start--) {
        bool match = true;
        for (int j = 0; j < ngram; j++) {
            if (toks[start + j] != toks[last + j]) { match = false; break; }
        }
        if (match) {
            for (size_t p = start + ngram; p < end && (int) draft.size() < max_draft; p++) {
                draft.push_back(toks[p]);
            }
            break;
        }
        if (start == begin) {
            break;
        }
    }
    return draft;
}

// Stop request from the app (Stop / Switch model): aborts generation through
// the context abort callback and ends the HTTP loop, so main() returns and the
// model can be unloaded and another one loaded in the same process.
static std::atomic<bool> g_engine_stop{ false };
extern "C" void smolchat_request_stop() {
    g_engine_stop = true;
    smolchat_http_stop();
}

// One loaded model with its conversation state, shared by the terminal chat,
// the HTTP server, and the app's direct C API.
struct agent_engine {
    options o;
    llama_model * model = nullptr;
    const llama_vocab * vocab = nullptr;
    const char * tmpl = nullptr;
    llama_context * ctx = nullptr;
    int n_ctx = 0;
    int n_vocab = 0;
    std::unique_ptr<fast_sampler> smpl;
    llama_batch_ext * batch = nullptr;
    llama_memory_t mem = nullptr;
    std::vector<llama_model_kv_override> kvo;
    std::vector<message> history;
    size_t first_turn = 0;
    std::vector<llama_token> evaluated; // exactly what the model's memory holds
    int reserve = 0;

    bool init(const options & opts, std::string & error) {
        o = opts;

        // The pager's own experiments found these free (no quality change); keep
        // whatever the user already set in the environment. GGML_MOE_PAGER only
        // takes effect on files whose experts come last, so it is safe by default.
        setenv("GGML_MOE_PAGER", "1", 0);
        setenv("GGML_MOE_PREFETCH", "1", 0);
        setenv("GGML_MOE_LFU", "0.95", 0);

        llama_log_set([](enum ggml_log_level level, const char * text, void *) {
            if (level >= GGML_LOG_LEVEL_ERROR) {
                fprintf(stderr, "%s", text);
            }
        }, nullptr);

        llama_backend_init();

        llama_model_params model_params = llama_model_default_params();
        model_params.n_gpu_layers = o.n_gpu_layers;
        if (o.n_experts > 0) {
            // override <arch>.expert_used_count; the expert pager's prefetch reads GGML_MOE_USED
            std::string arch;
            gguf_init_params gp = { /*.no_alloc =*/ true, /*.ctx =*/ nullptr };
            if (gguf_context * g = gguf_init_from_file(o.model.c_str(), gp)) {
                const int64_t k = gguf_find_key(g, "general.architecture");
                if (k >= 0) { arch = gguf_get_val_str(g, k); }
                gguf_free(g);
            }
            llama_model_kv_override ov = {};
            ov.tag = LLAMA_KV_OVERRIDE_TYPE_INT;
            snprintf(ov.key, sizeof(ov.key), "%s.expert_used_count", arch.c_str());
            ov.val_i64 = o.n_experts;
            kvo.push_back(ov);
            kvo.push_back({});
            model_params.kv_overrides = kvo.data();
            setenv("GGML_MOE_USED", std::to_string(o.n_experts).c_str(), 0);
        }
        model = llama_model_load_from_file(o.model.c_str(), model_params);
        if (!model) {
            error = "unable to load " + o.model;
            shutdown();
            return false;
        }
        vocab = llama_model_get_vocab(model);
        tmpl = llama_model_chat_template(model, nullptr);

        llama_context_params ctx_params = llama_context_default_params();
        ctx_params.n_ctx           = o.n_ctx;
        ctx_params.n_batch         = o.n_ctx;
        ctx_params.n_ubatch        = std::min(o.n_ubatch, o.n_ctx);
        ctx_params.n_threads       = o.n_threads;
        ctx_params.n_threads_batch = o.n_threads_batch > 0 ? o.n_threads_batch : o.n_threads;
        ctx_params.abort_callback = [](void *) { return g_engine_stop.load(); };
        ctx = llama_init_from_model(model, ctx_params);
        if (!ctx) {
            error = "failed to create the context";
            shutdown();
            return false;
        }
        n_ctx = (int) llama_n_ctx(ctx);

        smpl = std::make_unique<fast_sampler>(o.repeat_penalty, o.repeat_last, o.temp, o.seed);
        n_vocab = llama_vocab_n_tokens(vocab);

        batch = llama_batch_ext_init(ctx);
        mem = llama_get_memory(ctx);

        if (!o.system_prompt.empty()) {
            history.push_back({ "system", o.system_prompt });
        }
        first_turn = history.size();
        reserve = std::min(o.n_predict, n_ctx / 4); // room kept free for the reply
        return true;
    }

    void shutdown() {
        if (batch) { llama_batch_ext_free(batch); batch = nullptr; }
        if (ctx)   { llama_free(ctx);            ctx = nullptr; }
        if (model) { llama_model_free(model);    model = nullptr; }
        smpl.reset();
        llama_backend_free();
    }

    void reset_chat() {
        history.resize(first_turn);
        evaluated.clear();
        if (mem) {
            llama_memory_clear(mem, true);
        }
    }

    // one user message, one reply. emit receives the text as it is generated and returns
    // false to stop early. stats receives the speed line, or the reason the turn failed.
    bool turn(const std::string & user, const piece_fn & emit, std::string & stats);
};

bool agent_engine::turn(const std::string & user, const piece_fn & emit, std::string & stats) {
        history.push_back({ "user", user });

        // render the conversation, dropping the oldest turns until it fits
        std::string prompt;
        std::vector<llama_token> tokens;
        size_t dropped = 0;
        while (true) {
            if (!render(tmpl, history, prompt)) {
                stats = "this model's chat template is not supported";
                history.pop_back();
                return false;
            }
            if (o.no_think) {
                prompt += EMPTY_THINK;
            }
            tokens = tokenize(vocab, prompt);
            if (tokens.empty()) {
                stats = "failed to tokenize the conversation";
                history.pop_back();
                return false;
            }
            if ((int) tokens.size() + reserve <= n_ctx) {
                break;
            }
            if (history.size() <= first_turn + 1) {
                stats = "that message is too long for a context of " + std::to_string(n_ctx) + " tokens";
                history.pop_back();
                return false;
            }
            history.erase(history.begin() + first_turn, history.begin() + first_turn + 2);
            dropped += 2;
        }

        // keep whatever is already evaluated, always re-evaluating at least one token
        size_t keep = 0;
        while (keep < evaluated.size() && keep < tokens.size() && evaluated[keep] == tokens[keep]) {
            keep++;
        }
        if (keep == tokens.size()) {
            keep--;
        }
        if (keep < evaluated.size() && !llama_memory_seq_rm(mem, 0, keep, -1)) {
            // some architectures keep recurrent state and cannot rewind partway
            llama_memory_clear(mem, true);
            keep = 0;
        }

        const int64_t t_start = llama_time_us();
        if (!decode(ctx, batch, tokens.data() + keep, (int) (tokens.size() - keep), (llama_pos) keep)) {
            stats = "failed to evaluate the prompt";
            history.pop_back();
            evaluated.clear();
            llama_memory_clear(mem, true);
            return false;
        }
        const int64_t t_prompt = llama_time_us();
        const size_t n_prompt = tokens.size() - keep;
        evaluated = tokens;

        smpl->reset();

        std::string response;
        think_filter think;
        // with --no-think, hide reasoning from the user even if the model emits it
        const piece_fn visible_emit = o.no_think
            ? piece_fn([&](const char * p, size_t n) { return think.feed(p, n, emit); })
            : emit;
        int n_generated = 0;
        int64_t t_sample = 0, t_decode = 0;
        const char * stop = "";

        // Speculative decoding by prompt lookup: find the last ngram earlier in
        // the context, draft what followed it, and verify the whole draft in one
        // batch. Every token kept is exactly what the sampler would have drawn,
        // so this changes speed, not the output.
        bool spec_enabled = o.spec > 0 && !llama_model_is_hybrid(model);
        if (o.spec > 0 && !spec_enabled) {
            fprintf(stderr, "note: speculative decoding needs a model with a plain KV cache; keeping it off\n");
        }
        int spec_misses = 0, n_spec_accepted = 0;
        std::vector<llama_token> ready;   // tokens sampled ahead of the loop
        size_t n_ready_decoded = 0;       // how many at the front are already in the KV cache
        const auto speculate = [&]() {
            const int room = n_ctx - 1 - (int) evaluated.size();
            if (evaluated.size() < 8 || room < 2) {
                return;
            }
            const std::vector<llama_token> draft = spec_lookup(evaluated, 3, std::min(o.spec, room), 192);
            if (draft.empty()) {
                return;
            }
            const size_t start = evaluated.size();

            const int64_t ts0 = llama_time_us();
            const llama_token first = smpl->sample(ctx, n_vocab);
            t_sample += llama_time_us() - ts0;
            if (llama_vocab_is_eog(vocab, first) || first != draft[0]) {
                ready.push_back(first);
                return;
            }
            const int64_t td = llama_time_us();
            const bool ok = decode_all(ctx, batch, draft.data(), (int) draft.size(), (llama_pos) start);
            t_decode += llama_time_us() - td;
            if (!ok) {
                ready.push_back(first);
                return;
            }

            size_t accepted = 1;
            bool complete = true;
            for (size_t i = 1; i < draft.size(); i++) {
                const int64_t tsi = llama_time_us();
                const llama_token t = smpl->sample_at(ctx, n_vocab, (int) i - 1);
                t_sample += llama_time_us() - tsi;
                if (t == draft[i] && !llama_vocab_is_eog(vocab, t)) {
                    accepted++;
                    continue;
                }
                complete = false;
                for (size_t j = 0; j < accepted; j++) {
                    ready.push_back(draft[j]);
                }
                ready.push_back(t);
                break;
            }
            if (complete) {
                for (size_t j = 0; j < draft.size(); j++) {
                    ready.push_back(draft[j]);
                }
                const int64_t tsl = llama_time_us();
                ready.push_back(smpl->sample_at(ctx, n_vocab, (int) draft.size() - 1));
                t_sample += llama_time_us() - tsl;
            }
            n_ready_decoded = ready.size() - 1;   // all but the last are in the KV cache
            n_spec_accepted += (int) accepted - 1;
            spec_misses = accepted > 1 ? 0 : spec_misses + 1;
            if (spec_misses >= 3) {
                spec_enabled = false;
            }
            if (!complete && !llama_memory_seq_rm(mem, 0, (llama_pos) (start + accepted), -1)) {
                // cannot happen with a plain KV cache; drop the cache instead of
                // letting it get out of step with the tokens
                llama_memory_clear(mem, true);
                evaluated.clear();
                n_ready_decoded = 0;
            }
        };

        while (true) {
            bool decoded_already = false;
            llama_token id;
            if (!ready.empty()) {
                id = ready.front();
                ready.erase(ready.begin());
                if (n_ready_decoded > 0) {
                    n_ready_decoded--;
                    decoded_already = true;
                }
            } else {
                const int64_t t_s0 = llama_time_us();
                id = smpl->sample(ctx, n_vocab);
                t_sample += llama_time_us() - t_s0;
            }
            if (llama_vocab_is_eog(vocab, id)) {
                break;
            }
            char buf[256];
            const int n = llama_token_to_piece(vocab, id, buf, sizeof(buf), 0, false);
            n_generated++;
            if (n > 0) {
                response.append(buf, n);
                if (!visible_emit(buf, n)) {
                    stop = ", stopped";
                    break;
                }
            }

            if (n_generated >= o.n_predict) {
                stop = ", stopped at the reply limit";
                break;
            }
            if ((int) evaluated.size() + 1 >= n_ctx) {
                stop = ", stopped because the context is full";
                break;
            }
            if (decoded_already) {
                evaluated.push_back(id);
                continue;
            }
            const int64_t t_d0 = llama_time_us();
            const bool decoded = decode(ctx, batch, &id, 1, (llama_pos) evaluated.size());
            t_decode += llama_time_us() - t_d0;
            if (!decoded) {
                stop = ", stopped by a decode error";
                break;
            }
            evaluated.push_back(id);
            if (spec_enabled && ready.empty()) {
                speculate();
            }
        }
        // a stopped turn can leave verified draft tokens in the cache
        if (llama_memory_seq_pos_max(mem, 0) + 1 > (llama_pos) evaluated.size()) {
            llama_memory_seq_rm(mem, 0, (llama_pos) evaluated.size(), -1);
        }
        if (o.no_think && std::strcmp(stop, ", stopped") != 0) {
            think.finish(emit);
        }
        const int64_t t_end = llama_time_us();

        const double s_prompt = (t_prompt - t_start) / 1e6;
        const double s_gen    = (t_end - t_prompt) / 1e6;
        char line[160];
        snprintf(line, sizeof(line), "%d tok, %.2f tok/s; prompt %zu tok, %.2f tok/s%s",
                 n_generated, s_gen > 0 ? n_generated / s_gen : 0.0,
                 n_prompt, s_prompt > 0 ? n_prompt / s_prompt : 0.0, stop);
        stats = line;
        if (getenv("SMOLCHAT_PROF")) {
            fprintf(stderr, "[prof] sampling %.2f, decode %.2f, total %.2f ms/token\n",
                    n_generated ? t_sample / 1e3 / n_generated : 0.0, n_generated ? t_decode / 1e3 / n_generated : 0.0, n_generated ? (t_end - t_prompt) / 1e3 / n_generated : 0.0);
        }
        if (dropped > 0) {
            stats += "; context full, dropped the " + std::to_string(dropped) + " oldest messages";
        }
        if (o.spec > 0) {
            stats += "; spec " + std::to_string(n_spec_accepted) + " draft tokens accepted";
        }

        // keep the empty reasoning block in the history so the next turn's tokens line up
        const std::string reply = o.no_think ? think.visible : response;
        history.push_back({ "assistant", (o.no_think ? std::string(EMPTY_THINK) : std::string()) + reply });
        return true;
}

// Direct in-process API for the iOS app: no HTTP server, no loopback socket.
// smolchat_engine_chat runs one turn on the calling thread; the piece callback
// fires per generated piece; smolchat_request_stop() aborts generation.
extern "C" {

static void smolchat_qos_interactive() {
#if defined(__APPLE__)
    // mirror main(): without this the calling thread (and the ggml/pager worker
    // threads it spawns) inherits default QoS and lands on the E-cores
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#endif
}

void * smolchat_engine_new(int argc, char ** argv, char * errbuf, int errlen) {
    smolchat_qos_interactive();
    options o;
    if (!parse_args(argc, argv, o)) {
        if (errbuf && errlen > 0) {
            snprintf(errbuf, errlen, "bad arguments");
        }
        return nullptr;
    }
    g_engine_stop = false;
    auto * eng = new agent_engine();
    std::string error;
    if (!eng->init(o, error)) {
        if (errbuf && errlen > 0) {
            snprintf(errbuf, errlen, "%s", error.c_str());
        }
        delete eng;
        return nullptr;
    }
    return eng;
}

int smolchat_engine_chat(void * eng_, const char * prompt, void (*cb)(const char *, int, void *), void * cctx,
                         char * statsbuf, int statslen) {
    smolchat_qos_interactive();
    auto * eng = static_cast<agent_engine *>(eng_);
    if (!eng || !prompt) {
        return 0;
    }
    g_engine_stop = false;
    std::string stats;
    const piece_fn emit = [cb, cctx](const char * p, size_t n) {
        if (cb) {
            cb(p, (int) n, cctx);
        }
        return !g_engine_stop.load();
    };
    const bool ok = eng->turn(prompt, emit, stats);
    if (statsbuf && statslen > 0) {
        snprintf(statsbuf, statslen, "%s", stats.c_str());
    }
    return ok ? 1 : 0;
}

void smolchat_engine_reset(void * eng_) {
    auto * eng = static_cast<agent_engine *>(eng_);
    if (eng) {
        eng->reset_chat();
    }
}

void smolchat_engine_free(void * eng_) {
    auto * eng = static_cast<agent_engine *>(eng_);
    if (eng) {
        eng->shutdown();
        delete eng;
    }
}

} // extern "C"

#if defined(SMOLCHAT_APP)
extern "C" int smolchat_main(int argc, char ** argv) {
#else
int main(int argc, char ** argv) {
#endif
    g_engine_stop = false;
#if defined(__APPLE__)
    // Ask the scheduler for the performance cores: a background shell or daemon
    // otherwise gets a low QoS and is parked on the efficiency cores.
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
#endif
    std::setlocale(LC_NUMERIC, "C");

    options o;
    if (!parse_args(argc, argv, o)) {
        usage(argv[0]);
        return 1;
    }

    const bool tty = isatty(STDOUT_FILENO);
    const char * c_user  = tty ? "\033[32m" : "";
    const char * c_model = tty ? "\033[33m" : "";
    const char * c_stats = tty ? "\033[90m" : "";
    const char * c_reset = tty ? "\033[0m"  : "";

    agent_engine eng;
    std::string error;
    if (!eng.init(o, error)) {
        fprintf(stderr, "error: %s\n", error.c_str());
        return 1;
    }

    if (o.port > 0) {
        const int rc = serve_http(o.host, o.port,
            [&eng](const std::string & u, const piece_fn & e, std::string & s) { return eng.turn(u, e, s); },
            [&eng]() { eng.reset_chat(); });
        eng.shutdown();
        return rc;
    }

    printf("smolchat ready. /reset clears the conversation, /quit exits.\n");

    while (true) {
        printf("%s> %s", c_user, c_reset);
        fflush(stdout);

        std::string user;
        if (!std::getline(std::cin, user) || user == "/quit" || user == "/exit") {
            break;
        }
        if (user.empty()) {
            continue;
        }
        if (user == "/reset") {
            eng.reset_chat();
            printf("%s[conversation cleared]%s\n", c_stats, c_reset);
            continue;
        }

        printf("%s", c_model);
        std::string stats;
        const bool ok = eng.turn(user, [](const char * p, size_t n) {
            fwrite(p, 1, n, stdout);
            fflush(stdout);
            return true;
        }, stats);
        if (ok) {
            printf("%s\n%s[%s]%s\n", c_reset, c_stats, stats.c_str(), c_reset);
        } else {
            printf("%s", c_reset);
            fprintf(stderr, "error: %s\n", stats.c_str());
        }
    }

    eng.shutdown();
    return 0;
}
