#include "LocalWhisper.h"
#include <cstdio>
#include <vector>
int main(int argc, char **argv) {
    void *model = local_voice_create(".build/ggml-base-q5_1.bin");
    if (!model) return 1;
    std::vector<float> samples(16000*3,0);
    char out[1024] = {};
    int count = local_voice_read(model,samples.data(),samples.size(),out,sizeof(out));
    std::printf("Offline recognizer on silence: %d bytes\n",count);
    if (count != 0) return 2;
    if (argc == 2) {
        FILE *input = std::fopen(argv[1],"rb");
        if (!input) return 3;
        samples.resize(16000*12);
        size_t n = std::fread(samples.data(),sizeof(float),samples.size(),input);
        std::fclose(input);
        count = local_voice_read(model,samples.data(),n,out,sizeof(out));
        if (count <= 0) return 4;
        std::printf("Synthetic Polish voice: %.*s\n",count,out);
    }
    local_voice_free(model);
}
